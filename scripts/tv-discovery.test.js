// SPDX-License-Identifier: AGPL-3.0-only
// TV uygulamasının (tv-webos/app.js) altyazı kaynağını ağda bulma davranışı. Sayfa sahte TV, sahte ağ ve sahte saatle
// Node'da çalıştırılır. Çalıştırma: node --test scripts/tv-discovery.test.js
'use strict';

const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const root = path.join(__dirname, '..', 'tv-webos');
const sources = ['i18n.js', 'app.js'].map((name) => ({
  name,
  code: fs.readFileSync(path.join(root, name), 'utf8')
}));

// Sahte saat: zamanlayıcılar yalnız advance() ile ilerler.
function makeClock() {
  let now = 1000000;
  let seq = 0;
  const timers = new Map();
  function add(fn, ms, repeat) {
    const id = ++seq;
    timers.set(id, { fn, at: now + Math.max(0, ms || 0), every: repeat ? Math.max(1, ms || 0) : 0 });
    return id;
  }
  return {
    now: () => now,
    setTimeout: (fn, ms) => add(fn, ms, false),
    setInterval: (fn, ms) => add(fn, ms, true),
    clearTimeout: (id) => { timers.delete(id); },
    advance(ms) {
      const end = now + ms;
      for (;;) {
        let nextId = null, next = null;
        for (const [id, t] of timers) if (t.at <= end && (!next || t.at < next.at)) { next = t; nextId = id; }
        if (!next) break;
        now = next.at;
        if (next.every) next.at += next.every; else timers.delete(nextId);
        next.fn();
      }
      now = end;
    }
  };
}

function element() {
  const el = {
    className: '', textContent: '', innerHTML: '', style: {}, offsetHeight: 0,
    classList: { add() {}, remove() {}, contains: () => false, toggle() {} },
    children: [],
    appendChild(child) { el.children.push(child); },
    removeChild(child) { el.children = el.children.filter((c) => c !== child); },
    addEventListener() {}, setAttribute() {}, getAttribute: () => null,
    getBoundingClientRect: () => ({ top: 0, bottom: 0, left: 0, right: 0, width: 0, height: 0 })
  };
  return el;
}

// alive: CouchSubs'ın çalıştığı adresler ("http://ip:8787"). localIp: TV'nin söylediği kendi adresi (yoksa null).
// consolePort: platform.findConsolePort'un yanıtı ([port, ad, bağlı HDMI sayısı]); savedHdmi: kayıtlı giriş.
// resolution: verilirse platform videoResolution bildirir (Samsung gibi); her çağrıda bu değer callback'e gelir.
// closeWhenHidden: platform arka planda bağlantıyı bırakmak istiyor mu (Samsung gibi).
// panelTips: panel ipucunun önceki açılışlarda kaç kez gösterildiği.
// hello: adrese göre /hello yanıtındaki kimlik ve bağlı TV sayısı ({ id, tvs }); verilmeyen adres eski sürüm gibi yalnız
// {"app":"couchsubs"} döner. savedId: TV'nin kayıtlı CouchSubs kimliği. params: başlatma parametreleri.
// auth: sunucunun eşleştirme durumu; storedKeys/identities: TV'de kayıtlı anahtarlar ve sunucu kimlikleri.
// noPicture: görüntü vermeyen girişler; noPictureHelp: görüntü gelmezse app.js kutuyu açar (LG, Samsung gibi);
// labels: platform.inputLabel'ın verdiği giriş adları. reconnectOnRelaunch: yeniden açılışta bağlantı yeniden kurulur (Samsung).
function startTv({ saved, alive, localIp, localMask, hasLocalAddress, consolePort, savedHdmi, resolution, closeWhenHidden, reconnectOnRelaunch, panelTips, hello, savedId, params,
                   auth = null, storedKeys = null, identities = null, noPicture = [], noPictureHelp = false, labels = null,
                   subtitleBand = 0, inputs = null, sourceSwitchMenu = null, storage: seeded = null }) {
  const clock = makeClock();
  const storage = new Map();
  if (saved) storage.set('couchsubs.server', saved);
  if (savedId) storage.set('couchsubs.serverId', savedId);
  if (savedHdmi) storage.set('couchsubs.hdmi', String(savedHdmi));
  if (panelTips !== undefined) storage.set('couchsubs.panelTips', String(panelTips));
  if (storedKeys) storage.set('couchsubs.keys', JSON.stringify(storedKeys));
  if (identities) storage.set('couchsubs.server-identities', JSON.stringify(identities));
  // seeded: TV'nin localStorage'ında önceki açılışlardan kalanlar (anahtar 'couchsubs.' önekiyle).
  if (seeded) for (const [k, v] of seeded) storage.set(k, v);
  const documentListeners = {};
  const requests = [];
  const elements = new Map();
  // index.html'de gizli başlayan öğeler.
  for (const id of ['panel-tip', 'source-tip', 'no-picture']) elements.set(id, Object.assign(element(), { className: 'hidden' }));
  let exits = 0;
  const shownPorts = [];
  const opened = [];
  const streams = [];
  let relaunchCallback = null;

  class FakeEventSource {
    constructor(url) {
      // Bildirilen HDMI girişi (?hdmi=2) ayrı tutulur; adres karşılaştırmaları onsuz yapılır.
      const parsed = new URL(url);
      this.hdmi = parsed.searchParams.get('hdmi');
      // TV uygulamasının sürümü (?v=0.9.69) de ayrı tutulur (GitHub #884, #891).
      this.version = parsed.searchParams.get('v');
      parsed.searchParams.delete('hdmi');
      parsed.searchParams.delete('v');
      url = parsed.toString().replace(/\/events\?$/, '/events');
      this.url = url;
      this.readyState = 0;
      this.closed = false;
      this.listeners = {};
      opened.push(url);
      streams.push(this);
      this.attempt();
    }
    attempt() {
      clock.setTimeout(() => {
        if (this.closed) return;
        const target = new URL(this.url);
        if (alive.has(target.origin) && (!auth || target.searchParams.get('k') === auth.key)) {
          this.readyState = 1;
          if (this.onopen) this.onopen({});
        } else {
          // Tarayıcı kendisi birkaç saniyede bir yeniden dener; her denemede onerror gelir.
          this.readyState = 0;
          if (this.onerror) this.onerror({});
          clock.setTimeout(() => this.attempt(), 3000);
        }
      }, 50);
    }
    addEventListener(name, fn) { (this.listeners[name] = this.listeners[name] || []).push(fn); }
    close() { this.closed = true; this.readyState = 2; }
  }

  const probes = [];
  class FakeXHR {
    open(method, url) { this.url = url; this.method = method; requests.push({ method, url }); }
    send() {
      probes.push(this.url);
      const target = new URL(this.url);
      const base = target.origin;
      // auth.unanswered: telefon eşleştirme isteğine yanıt vermiyor (/hello yanıt verir; #1058).
      const unanswered = auth && auth.unanswered && target.pathname === '/pair' && this.method === 'POST';
      if (alive.has(base) && !unanswered) {
        clock.setTimeout(() => {
          this.status = 200;
          let data = Object.assign({ app: 'couchsubs' }, (hello || {})[base]);
          if (auth && target.pathname === '/hello') data = Object.assign(data, { auth: 1, id: auth.id });
          if (auth && target.pathname === '/pair') {
            if (this.method === 'POST') {
              if (auth.reject) { this.status = 409; data = {}; }
              else data = { id: 'abcdefghijklmnopqrstuv', code: '123456' };
            } else if (target.searchParams.has('validate')) data = { state: target.searchParams.get('k') === auth.key ? 'valid' : 'expired' };
            else if (auth.rejected) data = { state: 'expired', rejected: true };
            else if (auth.expired) data = { state: 'expired' };
            else data = auth.approved ? { state: 'approved', key: auth.key } : { state: 'pending' };
          }
          this.responseText = JSON.stringify(data);
          this.onload();
        }, 20);
      } else {
        clock.setTimeout(() => this.ontimeout(), this.timeout || 1200);
      }
    }
  }

  const platform = {
    backKey: 461,
    init() {},
    exit() { exits++; },
    launchParams: () => params || null,
    onRelaunch(cb) { relaunchCallback = cb; },
    // TV görüntüyü kısa süre sonra verir (Samsung TVWindow'un yanıtı gibi).
    showHdmi(port, host, onStatus) {
      shownPorts.push(port);
      if (noPicture.indexOf(port) < 0) clock.setTimeout(() => onStatus('playing'), 30);
    },
    findConsolePort(cb) { clock.setTimeout(() => cb.apply(null, consolePort || [1, 'PS5']), 20); }
  };
  let resolutionCallback = null;
  if (resolution !== undefined) {
    platform.videoResolution = (cb) => { resolutionCallback = cb; clock.setTimeout(() => cb(resolution), 5); };
  }
  if (hasLocalAddress) platform.localAddress = (cb) => clock.setTimeout(() => cb(localIp || null, localMask || null), 10);
  if (closeWhenHidden) platform.closeWhenHidden = true;
  if (reconnectOnRelaunch) platform.reconnectOnRelaunch = true;
  if (noPictureHelp) platform.noPictureHelp = true;
  if (labels) platform.inputLabel = (port) => labels[port] || '';
  if (subtitleBand) platform.subtitleBand = subtitleBand;
  // sourceSwitchMenu: Samsung gibi kaynak ipucu gösteren platform ('old' | 'new' | 'both').
  if (sourceSwitchMenu) { platform.sourceSwitchTip = true; platform.sourceSwitchMenu = sourceSwitchMenu; }
  // inputs: platform.inputStatus'un yanıtı (LG giriş listesi; dizi ya da her soruda çağrılan işlev).
  if (inputs) platform.inputStatus = (cb) => clock.setTimeout(() => cb(typeof inputs === 'function' ? inputs() : inputs), 10);

  const document = {
    hidden: false,
    documentElement: { clientHeight: 1080, clientWidth: 1920 },
    getElementById(id) {
      if (!elements.has(id)) elements.set(id, element());
      return elements.get(id);
    },
    querySelectorAll: () => [],
    createElement: element,
    createTextNode: () => ({}),
    addEventListener(name, fn) { (documentListeners[name] = documentListeners[name] || []).push(fn); }
  };

  const FakeDate = class extends Date {};
  FakeDate.now = clock.now;

  const window = {
    COUCHSUBS_CONFIG: {},
    COUCHSUBS_PLATFORM: platform,
    EventSource: FakeEventSource,
    localStorage: {
      getItem: (k) => (storage.has(k) ? storage.get(k) : null),
      setItem: (k, v) => storage.set(k, String(v))
    },
    innerWidth: 1920,
    innerHeight: 1080,
    getComputedStyle: () => ({ visibility: 'visible', fontSize: '40px' })
  };
  const context = {
    window, document, navigator: { language: 'tr-TR' },
    XMLHttpRequest: FakeXHR, EventSource: FakeEventSource, Date: FakeDate, Math, JSON, String, Number, Object, Array,
    setTimeout: clock.setTimeout, clearTimeout: clock.clearTimeout,
    setInterval: clock.setInterval, clearInterval: clock.clearTimeout
  };
  window.window = window;
  window.document = document;
  vm.createContext(context);
  // Sayfadaki betikler window'un özelliklerine çıplak adla da erişir (window.t gibi atamalar dahil).
  context.window = new Proxy(window, {
    set(target, key, value) { target[key] = value; context[key] = value; return true; }
  });
  for (const s of sources) vm.runInContext(s.code, context, { filename: s.name });

  return {
    clock,
    document,
    saved: () => storage.get('couchsubs.server'),
    requests,
    storage,
    failStream: () => streams[streams.length - 1].onerror({}),
    lastOpened: () => opened[opened.length - 1],
    // Son açılan akışın bildirdiği HDMI girişi (yoksa null).
    lastHdmi: () => streams[streams.length - 1].hdmi,
    // Son açılan akışın bildirdiği TV uygulaması sürümü (?v=).
    lastVersion: () => streams[streams.length - 1].version,
    streamCount: () => streams.length,
    // Açık akış arka planda kopar ve tarayıcı yeniden denemeye düşer (readyState 0) ya da tümüyle kapanır (2).
    dropStream(state) { const s = streams[streams.length - 1]; s.readyState = state; if (s.onerror) s.onerror({}); },
    element: (id) => document.getElementById(id),
    // Açık bağlantıya bilgisayardan olay gelir.
    emit(name, data) {
      const source = streams[streams.length - 1];
      for (const fn of source.listeners[name] || []) fn({ data: JSON.stringify(data) });
    },
    server: () => elements.get('st-server') && elements.get('st-server').textContent,
    savedHdmi: () => storage.get('couchsubs.hdmi'),
    // platform.showHdmi'ye sırayla verilen girişler.
    shownPorts: () => shownPorts.slice(),
    stored: (key) => storage.get('couchsubs.' + key),
    // Sorulan /hello adresleri (tarama ve kimlik sorusu).
    probed: () => probes.slice(),
    exits: () => exits,
    pickServer: (found, savedId, current) => window.__pickServer(found, savedId, current),
    subnetsFor: (ip, mask) => Array.from(window.__subnetsFor(ip, mask)),
    // Bilgisayar açık uygulamayı yeniden açar (Samsung DEEP_LINK, parametreler PAYLOAD'da).
    relaunch(params) { relaunchCallback(params); },
    // Açık (kapatılmamış) bağlantılar.
    openStreams: () => streams.filter((s) => !s.closed),
    // i. açılan akış (kapatılmış olsa da): tarayıcının sırada beklettiği geç geri çağrılar bunun üzerinden verilir.
    stream(i) {
      const s = streams[i];
      return {
        url: s.url,
        closed: () => s.closed,
        open: () => { if (s.onopen) s.onopen({}); },
        fail: () => { if (s.onerror) s.onerror({}); },
        emit(name, data) { for (const fn of s.listeners[name] || []) fn({ data: name === 'ping' ? '' : JSON.stringify(data) }); }
      };
    },
    // TV uygulamayı arka plana atar ya da öne getirir.
    setHidden(hidden) {
      document.hidden = hidden;
      for (const fn of documentListeners.visibilitychange || []) fn({});
    },
    // Android TV: Activity onStop/onStart (document.hidden değişmeden; tv-android/platform.js __onBackground).
    pageHidden(hidden) { window.__pageHidden(hidden); },
    // TV çözünürlük değişikliği bildirir (Samsung addVideoResolutionChangeListener).
    changeResolution(info) { resolutionCallback(info); },
    // Kumanda tuşu.
    key(keyCode) {
      for (const fn of documentListeners.keydown || []) fn({ keyCode, preventDefault() {} });
    }
  };
}

test('LG: kayıtlı adres yanıt vermezse aynı ağda yeni kaynak bulunur, kayıt güncellenir', () => {
  // webOS'ta TV kendi adresini söyleyemese de kayıtlı adresin ağı taranır.
  const tv = startTv({
    saved: 'http://192.168.1.109:8787',
    alive: new Set(['http://192.168.1.42:8787']),
    hasLocalAddress: true,
    localIp: null
  });
  tv.clock.advance(60000);
  assert.strictEqual(tv.lastOpened(), 'http://192.168.1.42:8787/events');
  assert.strictEqual(tv.saved(), 'http://192.168.1.42:8787');
  assert.strictEqual(tv.server(), 'http://192.168.1.42:8787');
});

// #884, #891: LG'de geliştirici modu kapalıyken ya da anahtar bu bilgisayarda değilken CouchSubs TV'deki sürümü
// okuyamıyor, TV uygulaması eski kalıyor ve hiç uyarı çıkmıyordu. TV sürümünü altyazı akışıyla kendisi bildirir.
test('altyazı akışı TV uygulamasının sürümünü (appinfo.json ile aynı) bildirir', () => {
  const tv = startTv({
    saved: 'http://192.168.1.42:8787',
    alive: new Set(['http://192.168.1.42:8787']),
    hasLocalAddress: true,
    localIp: null
  });
  tv.clock.advance(5000);
  assert.strictEqual(tv.lastOpened(), 'http://192.168.1.42:8787/events');
  const appinfo = JSON.parse(fs.readFileSync(path.join(root, 'appinfo.json'), 'utf8'));
  assert.strictEqual(tv.lastVersion(), appinfo.version);
  const tizen = fs.readFileSync(path.join(root, '..', 'tv-tizen', 'config.xml'), 'utf8');
  assert.ok(tizen.includes('version="' + appinfo.version + '"'), 'tv-tizen/config.xml sürümü');
  const gradle = fs.readFileSync(path.join(root, '..', 'tv-android', 'app', 'build.gradle'), 'utf8');
  assert.ok(gradle.includes("versionName '" + appinfo.version + "'"), 'tv-android versionName');
});

test('platform adres söyleyemiyorsa (localAddress yok) da kayıtlı adresin ağı taranır', () => {
  const tv = startTv({
    saved: 'http://192.168.1.109:8787',
    alive: new Set(['http://192.168.1.7:8787']),
    hasLocalAddress: false
  });
  tv.clock.advance(60000);
  assert.strictEqual(tv.saved(), 'http://192.168.1.7:8787');
});

// #469, #484: telefondan kurulan TV'de kayıtlı adres yoktur; TV kendi adresini de söyleyemezse eskiden hiçbir adres
// denenmiyor, TV "Ağda CouchSubs aranıyor…" ekranında kalıyordu.
test('kayıtlı adres yok ve TV adresini söyleyemiyorsa yaygın ev ağları taranır, telefon bulunur', () => {
  const phone = 'http://192.168.0.34:8787';
  const tv = startTv({
    alive: new Set([phone]), hello: { [phone]: { id: 'phone', tvs: 0 } },
    hasLocalAddress: true, localIp: null
  });
  tv.clock.advance(60000);
  assert.strictEqual(tv.lastOpened(), phone + '/events');
  assert.strictEqual(tv.saved(), phone);
  assert.strictEqual(tv.stored('serverId'), 'phone');
});

test('platform adres sormayı hiç bilmiyorsa (localAddress yok) ve kayıt yoksa da ev ağları taranır', () => {
  const phone = 'http://10.0.0.12:8787';
  const tv = startTv({ alive: new Set([phone]), hasLocalAddress: false });
  tv.clock.advance(90000);
  assert.strictEqual(tv.saved(), phone);
});

test('tahminli taramada CouchSubs bulunan ağda durulur, sonraki ağlar denenmez', () => {
  const phone = 'http://192.168.1.77:8787';
  const later = 'http://192.168.0.5:8787';
  const tv = startTv({ alive: new Set([phone, later]), hasLocalAddress: true, localIp: null });
  tv.clock.advance(60000);
  assert.strictEqual(tv.lastOpened(), phone + '/events');
  assert.ok(!tv.probed().some((url) => url.startsWith('http://192.168.0.')));
});

test('tahminli tarama sürerken telefon adresini başlatma parametresiyle verirse ona bağlı kalınır', () => {
  const phone = 'http://192.168.100.9:8787';
  const other = 'http://192.168.100.20:8787';
  const tv = startTv({
    alive: new Set([phone, other]), hello: { [phone]: { id: 'phone', tvs: 0 }, [other]: { id: 'other', tvs: 0 } },
    hasLocalAddress: true, localIp: null
  });
  tv.clock.advance(5000);
  tv.relaunch(JSON.stringify({ server: phone }));
  tv.clock.advance(180000);
  assert.strictEqual(tv.lastOpened(), phone + '/events');
  assert.strictEqual(tv.stored('serverId'), 'phone');
});

test('sürekli bağlantı hatası taramayı ertelemez (zamanlayıcı her hatada baştan kurulmaz)', () => {
  const tv = startTv({
    saved: 'http://192.168.1.109:8787',
    alive: new Set(['http://192.168.1.200:8787']),
    hasLocalAddress: true,
    localIp: '192.168.1.30'
  });
  // Üç hata ~6 sn, tarama ~3 sn sonra başlar; 254 adresin taranması ~13 sn sürer.
  tv.clock.advance(30000);
  assert.strictEqual(tv.saved(), 'http://192.168.1.200:8787');
});

test('kayıtlı adres ilk hatada yanıt vermezse arama hemen başlar (üç hata beklenmez)', () => {
  const tv = startTv({
    saved: 'http://192.168.1.109:8787',
    alive: new Set(['http://192.168.1.7:8787']),
    hasLocalAddress: true,
    localIp: '192.168.1.30'
  });
  // İlk hata ~1,3 sn, tarama 3 sn sonra başlar, 254 adres ~13 sn sürer. Üç hata beklenseydi tarama ~10 sn'de başlar,
  // kayıt 19. saniyede henüz değişmemiş olurdu.
  tv.clock.advance(19000);
  assert.strictEqual(tv.saved(), 'http://192.168.1.7:8787');
});

test('tarama aralığı TV\'nin ağ maskesine göre: /24 ve dar tek blok, /23 ve /22 bütün ağ, daha genişi en çok /22', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']) });
  assert.deepStrictEqual(tv.subnetsFor('192.168.5.20', null), ['192.168.5']);
  assert.deepStrictEqual(tv.subnetsFor('192.168.5.20', '255.255.255.0'), ['192.168.5']);
  assert.deepStrictEqual(tv.subnetsFor('192.168.5.20', 25), ['192.168.5']);
  assert.deepStrictEqual(tv.subnetsFor('192.168.5.20', '255.255.254.0'), ['192.168.5', '192.168.4']);
  assert.deepStrictEqual(tv.subnetsFor('192.168.5.20', 22), ['192.168.5', '192.168.4', '192.168.6', '192.168.7']);
  assert.deepStrictEqual(tv.subnetsFor('10.0.9.2', '255.255.0.0'), ['10.0.9', '10.0.8', '10.0.10', '10.0.11']);
  assert.deepStrictEqual(tv.subnetsFor('10.0.9.2', '/8'), ['10.0.9', '10.0.8', '10.0.10', '10.0.11']);
  assert.deepStrictEqual(tv.subnetsFor('10.0.9.2', 'çöp'), ['10.0.9']);
  assert.deepStrictEqual(tv.subnetsFor('10.0.9.2', '255.0.255.0'), ['10.0.9']);
  assert.deepStrictEqual(tv.subnetsFor(null, 22), []);
});

test('/22 ağda gönderici TV\'nin /24\'ü dışındaki blokta da bulunur', () => {
  const tv = startTv({
    saved: 'http://192.168.4.109:8787',
    alive: new Set(['http://192.168.6.40:8787']),
    hasLocalAddress: true,
    localIp: '192.168.4.30',
    localMask: '255.255.252.0'
  });
  tv.clock.advance(60000);
  assert.strictEqual(tv.saved(), 'http://192.168.6.40:8787');
  // Ağın dışına (/22'den sonrası) sorulmaz.
  assert.ok(!tv.probed().some((url) => url.indexOf('192.168.8.') >= 0));
});

// #1709 (Samsung Q70, Mac, TP-Link Deco 192.168.68.0/22): TV uygulaması yeniden kurulunca kayıtlı adres ve kimlik
// yoktu; TV /22'nin dört bloğunu (1016 adres, ~50 sn) bitirmeden seçim yapmıyordu. Bilgisayar 20-45 sn'de bir "açık ama
// bağlanmadı" diye uygulamayı kapatıp açtığı için TV hiç bağlanamıyor, bekleme ekranında kalıyordu.
test('ilk açılışta (kimlik yok) /22 ağda CouchSubs TV\'nin bloğunda bulununca öteki bloklar beklenmez', () => {
  const mac = 'http://192.168.68.102:8787';
  const tv = startTv({
    alive: new Set([mac]), hello: { [mac]: { id: 'id-mac', tvs: 0, live: 1 } },
    hasLocalAddress: true, localIp: '192.168.68.109', localMask: '255.255.252.0'
  });
  tv.clock.advance(20000);
  assert.strictEqual(tv.lastOpened(), mac + '/events');
  assert.strictEqual(tv.saved(), mac);
  assert.strictEqual(tv.stored('serverId'), 'id-mac');
  assert.ok(!tv.probed().some((url) => /192\.168\.(69|70|71)\./.test(url)), 'öteki /24 bloklarına sorulmadı');
});

// #1709 (tangoren, Mac): Mac'te başka bir uygulama 8787'yi tutuyordu (python3 -m http.server 8787); CouchSubs başka
// porta geçiyor, adres verilmeden açılan Samsung TV ağı yalnız 8787'de aradığı için onu hiç bulamıyordu. CouchSubs artık
// sabit yedek portlara (8790, 8791) geçiyor, TV 8787'de bulamayınca kendi bloğunda onları da soruyor.
test('8787 başka uygulamadayken yedek portta (8790, 8791) dinleyen CouchSubs da bulunur', () => {
  for (const port of [8790, 8791]) {
    const mac = 'http://192.168.68.102:' + port;
    const tv = startTv({
      alive: new Set([mac]), hello: { [mac]: { id: 'id-mac', tvs: 0, live: 1 } },
      hasLocalAddress: true, localIp: '192.168.68.109', localMask: '255.255.255.0'
    });
    tv.clock.advance(90000);
    assert.strictEqual(tv.lastOpened(), mac + '/events');
    assert.strictEqual(tv.saved(), mac);
    assert.strictEqual(tv.stored('serverId'), 'id-mac');
  }
});

test('8787\'de CouchSubs bulununca yedek portlar sorulmaz; tahminli ağlarda yedek port taranmaz', () => {
  const mac = 'http://192.168.68.102:8787';
  const tv = startTv({
    alive: new Set([mac]), hello: { [mac]: { id: 'id-mac', tvs: 0, live: 1 } },
    hasLocalAddress: true, localIp: '192.168.68.109', localMask: '255.255.255.0'
  });
  tv.clock.advance(20000);
  assert.strictEqual(tv.lastOpened(), mac + '/events');
  assert.ok(!tv.probed().some((url) => /:879[01]\//.test(url)), 'yedek portlar sorulmadı');

  const guessed = startTv({ alive: new Set(), hasLocalAddress: true, localIp: null });
  guessed.clock.advance(60000);
  assert.ok(!guessed.probed().some((url) => /:879[01]\//.test(url)), 'tahminli ağda yedek port sorulmadı');
});

test('kayıtlı kimlik varken TV\'nin bloğunda yalnız yabancı CouchSubs bulunursa öteki bloklar da taranır', () => {
  const foreign = 'http://192.168.68.20:8787';
  const own = 'http://192.168.70.40:8787';
  const tv = startTv({
    saved: 'http://192.168.68.200:8787', savedId: 'id-own',
    alive: new Set([foreign, own]), hello: { [foreign]: { id: 'id-x', tvs: 1, live: 1 }, [own]: { id: 'id-own', tvs: 0, live: 1 } },
    hasLocalAddress: true, localIp: '192.168.68.109', localMask: '255.255.252.0'
  });
  tv.clock.advance(90000);
  assert.strictEqual(tv.lastOpened(), own + '/events');
  assert.strictEqual(tv.saved(), own);
});

test('TV başka ağa geçtiyse TV\'nin kendi ağı taranır', () => {
  const tv = startTv({
    saved: 'http://192.168.1.109:8787',
    alive: new Set(['http://10.0.0.7:8787']),
    hasLocalAddress: true,
    localIp: '10.0.0.5'
  });
  tv.clock.advance(60000);
  assert.strictEqual(tv.saved(), 'http://10.0.0.7:8787');
});

test('kayıtlı adres çalışıyorsa tarama yapılmaz ve kayıt değişmez', () => {
  const tv = startTv({
    saved: 'http://192.168.1.109:8787',
    alive: new Set(['http://192.168.1.109:8787', 'http://192.168.1.2:8787']),
    hasLocalAddress: true,
    localIp: '192.168.1.30'
  });
  tv.clock.advance(120000);
  assert.strictEqual(tv.lastOpened(), 'http://192.168.1.109:8787/events');
  assert.strictEqual(tv.saved(), 'http://192.168.1.109:8787');
});

// GitHub #425: aynı ağda iki CouchSubs (iki bilgisayar/telefon) varken TV ilk yanıt verene bağlanıyordu.
const A = 'http://192.168.1.20:8787';
const B = 'http://192.168.1.50:8787';

test('iki CouchSubs varken kayıtlı kimlik ilk bulunandan önce gelir', () => {
  const tv = startTv({
    saved: 'http://192.168.1.109:8787', savedId: 'id-b',
    alive: new Set([A, B]), hello: { [A]: { id: 'id-a', tvs: 0 }, [B]: { id: 'id-b', tvs: 0 } },
    hasLocalAddress: true, localIp: '192.168.1.30'
  });
  tv.clock.advance(60000);
  assert.strictEqual(tv.lastOpened(), B + '/events');
  assert.strictEqual(tv.saved(), B);
});

test('ilk kez açılan TV, başka TV\'ye hizmet eden CouchSubs yerine boşta olana bağlanır ve kimliğini kaydeder', () => {
  const tv = startTv({
    alive: new Set([A, B]), hello: { [A]: { id: 'id-a', tvs: 1 }, [B]: { id: 'id-b', tvs: 0 } },
    hasLocalAddress: true, localIp: '192.168.1.30'
  });
  tv.clock.advance(60000);
  assert.strictEqual(tv.lastOpened(), B + '/events');
  assert.strictEqual(tv.stored('serverId'), 'id-b');
});

test('kendi CouchSubs\'ı kapalıyken başka TV\'ye hizmet eden CouchSubs\'a geçilmez', () => {
  const tv = startTv({
    saved: 'http://192.168.1.109:8787', savedId: 'id-b',
    alive: new Set([A]), hello: { [A]: { id: 'id-a', tvs: 1 } },
    hasLocalAddress: true, localIp: '192.168.1.30'
  });
  tv.clock.advance(120000);
  assert.ok(!tv.openStreams().some((s) => s.url === A + '/events'));
  assert.strictEqual(tv.saved(), 'http://192.168.1.109:8787');
  assert.strictEqual(tv.stored('serverId'), 'id-b');
});

test('kayıtlı kimlik varken iki yabancı CouchSubs arasından tahminle seçilmez', () => {
  const tv = startTv({
    saved: 'http://192.168.1.109:8787', savedId: 'id-c',
    alive: new Set([A, B]), hello: { [A]: { id: 'id-a', tvs: 0 }, [B]: { id: 'id-b', tvs: 0 } },
    hasLocalAddress: true, localIp: '192.168.1.30'
  });
  tv.clock.advance(120000);
  assert.strictEqual(tv.saved(), 'http://192.168.1.109:8787');
});

// Tarama yalnız 8787'yi sorar; bilgisayar başka porttaysa (8787 doluydu) açılıştaki tek yanıtsız /hello TV'yi hiç
// bağlanmadan bırakıyordu (beta.119 sürüm testinde Windows'ta yük altında görüldü). Verilen adres yeniden sorulur.
test('başlatma parametresindeki adresin ilk /hello\'su yanıtsız kalırsa aynı adres yeniden sorulur (8787 dışı port)', () => {
  const server = 'http://192.168.1.20:50123';
  const alive = new Set();
  const tv = startTv({ params: { server }, alive, hasLocalAddress: true, localIp: '192.168.1.30' });
  tv.clock.advance(3000);
  assert.strictEqual(tv.streamCount(), 0);
  alive.add(server);
  tv.clock.advance(12000);
  assert.strictEqual(tv.lastOpened(), server + '/events');
  assert.strictEqual(tv.openStreams().length, 1);
  // TV'nin ağı bilinmiyorsa da (tahmin edilen ağlar dakikalarca taranır) beklenmez.
  const alive2 = new Set();
  const tv2 = startTv({ params: { server }, alive: alive2, hasLocalAddress: false });
  tv2.clock.advance(3000);
  alive2.add(server);
  tv2.clock.advance(12000);
  assert.strictEqual(tv2.lastOpened(), server + '/events');
});

test('yanıt vermeyen adres bırakılıp taramada bulunan yeni adrese geçilince eski adres yeniden sorulmaz', () => {
  const moved = 'http://192.168.1.42:8787';
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set([moved]), hasLocalAddress: true, localIp: '192.168.1.30' });
  tv.clock.advance(60000);
  assert.strictEqual(tv.lastOpened(), moved + '/events');
  const before = tv.probed().filter((url) => url.startsWith('http://192.168.1.109:8787/hello')).length;
  tv.clock.advance(60000);
  assert.strictEqual(tv.probed().filter((url) => url.startsWith('http://192.168.1.109:8787/hello')).length, before);
  assert.strictEqual(tv.lastOpened(), moved + '/events');
});

test('bilgisayarın başlatma parametresiyle verdiği CouchSubs\'ın kimliği kaydedilir', () => {
  const tv = startTv({
    savedId: 'id-a', params: { server: B },
    alive: new Set([A, B]), hello: { [A]: { id: 'id-a', tvs: 0 }, [B]: { id: 'id-b', tvs: 0 } },
    hasLocalAddress: true, localIp: '192.168.1.30'
  });
  tv.clock.advance(5000);
  assert.strictEqual(tv.lastOpened(), B + '/events');
  assert.strictEqual(tv.stored('serverId'), 'id-b');
  tv.clock.advance(120000);
  assert.strictEqual(tv.lastOpened(), B + '/events');
});

test('kendi CouchSubs\'ı kapalıyken boştaki tek CouchSubs kullanılır, kendisi yeni adreste dönünce ona geçilir', () => {
  const C = 'http://192.168.1.31:8787';
  const back = 'http://192.168.1.60:8787';
  const alive = new Set([C]);
  const tv = startTv({
    saved: 'http://192.168.1.109:8787', savedId: 'id-b',
    alive, hello: { [C]: { id: 'id-c', tvs: 0 }, [back]: { id: 'id-b', tvs: 0 } },
    hasLocalAddress: true, localIp: '192.168.1.30'
  });
  tv.clock.advance(60000);
  assert.strictEqual(tv.lastOpened(), C + '/events');
  // Kayıtlı kimlik değişmez: telefonla bilgisayar arasında geçen kullanıcıda da kendi bilgisayarı tercih edilir.
  assert.strictEqual(tv.stored('serverId'), 'id-b');
  alive.add(back);
  tv.clock.advance(120000);
  assert.strictEqual(tv.lastOpened(), back + '/events');
  assert.strictEqual(tv.saved(), back);
});

// X (beta.79): TV "bağlı" ama altyazı gelmiyor. Kayıtlı CouchSubs (bilgisayar) açık ama boşta, çeviri telefondan:
// TV eskiden kayıtlı kimliğe bağlı kalıyordu. /hello "live" ile çeviren CouchSubs'a geçilir, kendisi çevirince dönülür.
test('kayıtlı CouchSubs boştayken çeviren CouchSubs\'a geçilir, kayıtlı çevirmeye başlayınca ona dönülür', () => {
  const hello = { [A]: { id: 'id-a', tvs: 0, live: 1 }, [B]: { id: 'id-b', tvs: 0, live: 0 } };
  const tv = startTv({
    saved: B, savedId: 'id-b', alive: new Set([A, B]), hello,
    hasLocalAddress: true, localIp: '192.168.1.30'
  });
  tv.clock.advance(1000);
  assert.strictEqual(tv.lastOpened(), B + '/events');
  tv.clock.advance(60000);
  assert.strictEqual(tv.lastOpened(), A + '/events');
  // Kayıtlı kimlik değişmez: kendi CouchSubs'ı çevirmeye başlayınca ona dönülür.
  assert.strictEqual(tv.stored('serverId'), 'id-b');
  hello[A] = { id: 'id-a', tvs: 1, live: 1 };
  tv.clock.advance(120000);
  assert.strictEqual(tv.lastOpened(), A + '/events');
  hello[B] = { id: 'id-b', tvs: 0, live: 1 };
  tv.clock.advance(120000);
  assert.strictEqual(tv.lastOpened(), B + '/events');
});

test('çeviren ama başka TV\'ye hizmet eden CouchSubs\'a geçilmez; kayıtlı ve çeviren CouchSubs\'ta kalınır', () => {
  const pick = startTv({ alive: new Set(), hasLocalAddress: false }).pickServer;
  const idleSaved = { address: B, id: 'id-b', tvs: 1, live: 0 };
  assert.strictEqual(pick([{ address: A, id: 'id-a', tvs: 1, live: 1 }, idleSaved], 'id-b', B), idleSaved);
  assert.strictEqual(pick([{ address: A, id: 'id-a', tvs: 0, live: 1 }, idleSaved], 'id-b', B).address, A);
  // Şu an bağlı olunan çeviren CouchSubs (tvs bizi de sayar) seçili kalır.
  assert.strictEqual(pick([{ address: A, id: 'id-a', tvs: 1, live: 1 }, idleSaved], 'id-b', A).address, A);
  // İki yabancı çeviren CouchSubs arasından tahminle seçilmez: kayıtlı olanda kalınır.
  assert.strictEqual(pick([{ address: A, id: 'id-a', tvs: 0, live: 1 }, { address: 'http://192.168.1.70:8787', id: 'id-c', tvs: 0, live: 1 }, idleSaved], 'id-b', B), idleSaved);
  // Kayıtlı CouchSubs çeviriyorsa başkasına bakılmaz.
  assert.strictEqual(pick([{ address: A, id: 'id-a', tvs: 0, live: 1 }, { address: B, id: 'id-b', tvs: 1, live: 1 }], 'id-b', B).address, B);
});

test('kimlik vermeyen eski CouchSubs sürümleri eskisi gibi bulunur', () => {
  const pick = startTv({ alive: new Set(), hasLocalAddress: false }).pickServer;
  assert.strictEqual(pick([{ address: A, id: null, tvs: null }], 'id-b').address, A);
  assert.strictEqual(pick([{ address: A, id: null, tvs: null }, { address: B, id: null, tvs: null }], null).address, A);
  assert.strictEqual(pick([], null), null);
});

// Ek alanlar: bilgisayar köşedeki yazıların (görev, telefon) çevirisini "region" olayıyla gönderir.
test('ek alanın çevirisi kendi yerinde küçük kutuda görünür, boş metin ve region-clear kaldırır', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']), hasLocalAddress: false });
  tv.clock.advance(1000);
  const host = tv.element('regions');
  tv.emit('region', { id: 'q', text: 'Demirciyi bul', box: { left: 0.7, top: 0.05, right: 0.95, bottom: 0.1 }, line: 0.03 });
  assert.strictEqual(host.children.length, 1);
  assert.strictEqual(host.className, '');
  const box = host.children[0];
  assert.strictEqual(box.textContent, 'Demirciyi bul');
  // Sağ üstteki yazı: kutu sağa ve üste yaslanır.
  assert.ok(box.style.right.endsWith('%') && box.style.left === '');
  assert.ok(box.style.top.endsWith('%') && box.style.bottom === '');
  // Aynı alanın yeni çevirisi yeni kutu açmaz.
  tv.emit('region', { id: 'q', text: 'Ahıra git', box: { left: 0.7, top: 0.05, right: 0.95, bottom: 0.1 } });
  assert.strictEqual(host.children.length, 1);
  assert.strictEqual(host.children[0].textContent, 'Ahıra git');
  tv.emit('region', { id: 'p', text: 'Neredesin?', box: { left: 0.05, top: 0.7, right: 0.3, bottom: 0.8 } });
  assert.strictEqual(host.children.length, 2);
  assert.ok(host.children[1].style.left.endsWith('%') && host.children[1].style.bottom.endsWith('%'));
  tv.emit('region', { id: 'q', text: '' });
  assert.deepStrictEqual(host.children.map((c) => c.textContent), ['Neredesin?']);
  tv.emit('region-clear', {});
  assert.strictEqual(host.children.length, 0);
  assert.strictEqual(host.className, 'hidden');
});

// Alanda ayrı duran yazı grupları (başlık, ayrı sütundaki hedef) "blocks" ile kendi yerleriyle gelir; alt alta tek
// kutuda değil, her biri kendi İngilizce yazısının üstünde gösterilir.
test('ek alanın blokları kendi yerlerinde gösterilir, bloksuz olaya dönünce tek kutu kalır', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']), hasLocalAddress: false });
  tv.clock.advance(1000);
  const host = tv.element('regions');
  const blocks = [
    { text: 'Demirciyi bul', box: { left: 0.7, top: 0.05, right: 0.95, bottom: 0.08 }, line: 0.03 },
    { text: 'Ahıra git', box: { left: 0.55, top: 0.2, right: 0.65, bottom: 0.23 }, line: 0.03 }
  ];
  tv.emit('region', { id: 'q', text: 'Demirciyi bul\nAhıra git', box: { left: 0.55, top: 0.05, right: 0.95, bottom: 0.23 }, blocks });
  assert.strictEqual(host.children.length, 1);
  assert.strictEqual(host.className, '');
  const group = host.children[0];
  assert.strictEqual(group.className, 'region-blocks');
  assert.deepStrictEqual(group.children.map((c) => c.textContent), ['Demirciyi bul', 'Ahıra git']);
  // Her blok kendi yazısının sol üstünde (pay 0.004), birleşik kutunun köşesinde değil.
  assert.strictEqual(group.children[0].style.left, (0.696 * 100) + '%');
  assert.strictEqual(group.children[1].style.left, (0.546 * 100) + '%');
  assert.strictEqual(group.children[1].style.top, (0.196 * 100) + '%');
  // Aynı alanın yeni blokları eskilerin yerine geçer, birikmez.
  tv.emit('region', { id: 'q', text: 'Ahıra git', box: blocks[1].box, blocks: [blocks[1]] });
  assert.strictEqual(host.children.length, 1);
  assert.deepStrictEqual(host.children[0].children.map((c) => c.textContent), ['Ahıra git']);
  // Bloksuz olay (tek grup ya da eski bilgisayar) eski tek kutuya döner.
  tv.emit('region', { id: 'q', text: 'Köprüyü geç', box: { left: 0.7, top: 0.05, right: 0.95, bottom: 0.1 } });
  assert.strictEqual(host.children.length, 1);
  assert.strictEqual(host.children[0].className, 'region');
  assert.strictEqual(host.children[0].textContent, 'Köprüyü geç');
  tv.emit('region', { id: 'q', text: 'Demirciyi bul\nAhıra git', box: blocks[0].box, blocks });
  tv.emit('region', { id: 'q', text: '' });
  assert.strictEqual(host.children.length, 0);
});

test('yeri bilinmeyen ya da bozuk ek alan olayı bir şey göstermez', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']), hasLocalAddress: false });
  tv.clock.advance(1000);
  tv.emit('region', { id: 'q', text: 'Merhaba' });
  tv.emit('region', { text: 'Kimliksiz', box: { left: 0.1, top: 0.1, right: 0.2, bottom: 0.2 } });
  assert.strictEqual(tv.element('regions').children.length, 0);
});

// #360: Samsung girişteki cihazın adını vermez; birden çok HDMI bağlıyken TV'nin o anki girişi seçiliyordu ve bilgisayar
// da TV'ye bağlıyken uygulama Xbox yerine bilgisayarın ekranını gösteriyordu.
const tr = { title: 'Konsol hangi HDMI girişinde?' };

test('birden çok HDMI bağlıyken tahmin edilen giriş kullanıcıya sorulur, görüntü gelince kutu kapanmaz', () => {
  const tv = startTv({ alive: new Set(), hasLocalAddress: false, consolePort: [2, 'HDMI 2', 2] });
  tv.clock.advance(1000);
  assert.strictEqual(tv.element('no-picture').className, '');
  assert.strictEqual(tv.element('no-picture-title').textContent, tr.title);
  assert.match(tv.element('no-picture-text').textContent, /HDMI 2 açıldı/);
  // "Hâlâ siyah mı" açıklaması bu kutuda gösterilmez.
  assert.strictEqual(tv.element('no-picture-help').style.display, 'none');
  // Açık olandan sonraki giriş (HDMI 3) seçili gelir; Tamam ile seçilir ve kaydedilir.
  tv.element('source-tip').className = 'hidden';
  tv.key(13);
  assert.strictEqual(tv.savedHdmi(), '3');
  assert.strictEqual(tv.element('no-picture').className, 'hidden');
});

test('birden çok HDMI bağlı ve konsol bulunamadıysa da giriş sorulur', () => {
  const tv = startTv({ alive: new Set(), hasLocalAddress: false, consolePort: [null, null, 3] });
  tv.clock.advance(1000);
  assert.strictEqual(tv.element('no-picture').className, '');
  assert.strictEqual(tv.element('no-picture-title').textContent, tr.title);
});

test('tek HDMI bağlıyken ya da platform sayı bildirmezken giriş sorulmaz', () => {
  for (const consolePort of [[1, 'HDMI 1', 1], [3, 'PS5']]) {
    const tv = startTv({ alive: new Set(), hasLocalAddress: false, consolePort });
    tv.clock.advance(1000);
    assert.notStrictEqual(tv.element('no-picture').className, '');
  }
});

test('kayıtlı giriş varsa konsol aranmaz, giriş sorulmaz', () => {
  const tv = startTv({ alive: new Set(), hasLocalAddress: false, consolePort: [2, 'HDMI 2', 2], savedHdmi: 3 });
  tv.clock.advance(1000);
  assert.notStrictEqual(tv.element('no-picture').className, '');
});

test('0 tuşu kaydı unutup konsolu yeniden arar; birden çok HDMI bağlıysa giriş sorulur', () => {
  const tv = startTv({ alive: new Set(), hasLocalAddress: false, consolePort: [2, 'HDMI 2', 2], savedHdmi: 3 });
  tv.clock.advance(1000);
  tv.key(48);
  tv.clock.advance(1000);
  assert.strictEqual(tv.element('no-picture').className, '');
  // Sayı tuşuyla seçim kutuyu kapatır.
  tv.key(50);
  assert.strictEqual(tv.savedHdmi(), '2');
  assert.strictEqual(tv.element('no-picture').className, 'hidden');
});

// Samsung uygulama içinde PS5 görüntüsünü 1080p'ye düşürüyor mu: panel TV'nin bildirdiği çözünürlüğü gösterir.
test('Samsung: panelde HDMI görüntüsünün çözünürlüğü ve yenileme hızı görünür, değişince güncellenir', () => {
  const tv = startTv({ alive: new Set(), hasLocalAddress: false, savedHdmi: 1,
    resolution: { width: 3840, height: 2160, frequency: 60, aspectRatio: '16x9' } });
  tv.clock.advance(1000);
  assert.strictEqual(tv.element('row-resolution').style.display, '');
  assert.strictEqual(tv.element('st-resolution').textContent, '3840×2160 · 60 Hz');
  tv.changeResolution({ width: 1920, height: 1080, frequency: 59.94 });
  assert.strictEqual(tv.element('st-resolution').textContent, '1920×1080 · 59.94 Hz');
  tv.changeResolution({ width: 1920, height: 1080 });
  assert.strictEqual(tv.element('st-resolution').textContent, '1920×1080');
});

test('çözünürlük bildirmeyen ya da hata veren platformda satır gizli kalır', () => {
  for (const resolution of [undefined, null, { width: 0, height: 0, frequency: 0 }]) {
    const tv = startTv({ alive: new Set(), hasLocalAddress: false, savedHdmi: 1, resolution });
    tv.clock.advance(1000);
    assert.notStrictEqual(tv.element('row-resolution').style.display, '');
  }
});

// Samsung arka plana attığı uygulamanın bağlantısını açık tutuyordu; bilgisayar TV uygulamasını bağlı sanıp yeniden
// açmıyor, altyazı ekrana gelmiyordu.
test('Samsung: arka plana düşen uygulama bağlantıyı kapatır, yeniden bağlanmaz; öne gelince bağlanır', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']),
    hasLocalAddress: false, closeWhenHidden: true });
  tv.clock.advance(1000);
  assert.strictEqual(tv.openStreams().length, 1);
  tv.emit('subtitle', { text: 'Merhaba', duration: 60000 });
  assert.strictEqual(tv.element('subtitle').className, '');
  tv.setHidden(true);
  assert.strictEqual(tv.openStreams().length, 0);
  assert.strictEqual(tv.element('subtitle').className, 'hidden');
  // Bağlantı bekçisi ve tarama arka plandayken yeniden bağlanmaz.
  tv.clock.advance(120000);
  assert.strictEqual(tv.openStreams().length, 0);
  tv.setHidden(false);
  tv.clock.advance(1000);
  assert.strictEqual(tv.openStreams().length, 1);
  assert.strictEqual(tv.lastOpened(), 'http://192.168.1.109:8787/events');
});

// #1248 (Samsung 2020): bilgisayar akışı "alındı gelmedi" diye kapatmıştı, TV bağlantıyı açık görüp "Bağlı" diyordu.
// Bilgisayar uygulamayı sdb ile öne getirdi (was_execute "resumed", parametresiz appcontrol): bağlantı yeniden kurulur.
test('Samsung: parametresiz yeniden açılışta açık görünen bağlantı da yeniden kurulur', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']),
    hasLocalAddress: false, closeWhenHidden: true, reconnectOnRelaunch: true });
  tv.clock.advance(1000);
  const count = tv.streamCount();
  assert.strictEqual(tv.openStreams().length, 1);
  tv.relaunch(null);
  tv.clock.advance(150);
  assert.strictEqual(tv.streamCount(), count + 1, 'yeniden açılışta bağlantı kurulmadı');
  assert.strictEqual(tv.openStreams().length, 1);
  assert.strictEqual(tv.lastOpened(), 'http://192.168.1.109:8787/events');
  // Arka plandayken gelen açılışa dokunulmaz (öne gelince visibilitychange kurar).
  tv.setHidden(true);
  tv.relaunch(null);
  tv.clock.advance(150);
  assert.strictEqual(tv.openStreams().length, 0);
});

test('Samsung: öne gelişin visibilitychange\'i gelmese de yeniden açılış arka planda bırakılan bağlantıyı kurar', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']),
    hasLocalAddress: false, closeWhenHidden: true, reconnectOnRelaunch: true });
  tv.clock.advance(1000);
  tv.setHidden(true);
  assert.strictEqual(tv.openStreams().length, 0);
  // TV sayfayı görünür yaptı ama olay göndermedi; bilgisayar uygulamayı yeniden açtı.
  tv.document.hidden = false;
  tv.relaunch(null);
  tv.clock.advance(150);
  assert.strictEqual(tv.openStreams().length, 1);
});

test('LG: yeniden açılışta açık bağlantıya dokunulmaz (reconnectOnRelaunch yalnız Samsung)', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']), hasLocalAddress: false });
  tv.clock.advance(1000);
  const count = tv.streamCount();
  tv.relaunch(null);
  tv.clock.advance(150);
  assert.strictEqual(tv.streamCount(), count);
});

// X (TCL Q6C Google TV): PS5 60 Hz'e geçince TV kendi HDMI oynatıcısını öne çekiyor, CouchSubs arka planda kalıyordu;
// bağlantı açık kaldığı için telefon "TV bağlı" görüyor, deneme yazısı bile görünmeyen sayfaya gidiyordu.
test('Android TV uygulama içi: Activity arka plana düşünce bağlantı bırakılır, öne gelince kurulur', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']),
    hasLocalAddress: false, closeWhenHidden: true });
  tv.clock.advance(1000);
  assert.strictEqual(tv.openStreams().length, 1);
  tv.pageHidden(true);
  assert.strictEqual(tv.openStreams().length, 0);
  // Telefon adresi bildirse de (AddressReceiver) arka plandayken bağlanılmaz.
  tv.relaunch({ server: 'http://192.168.1.109:8787' });
  tv.clock.advance(60000);
  assert.strictEqual(tv.openStreams().length, 0);
  tv.pageHidden(false);
  tv.clock.advance(1000);
  assert.strictEqual(tv.openStreams().length, 1);
});

test('arka plandayken yeni adres gelirse öne gelince o adrese bağlanılır', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787',
    alive: new Set(['http://192.168.1.109:8787', 'http://192.168.1.39:8787']), hasLocalAddress: false, closeWhenHidden: true });
  tv.clock.advance(1000);
  tv.setHidden(true);
  // Bilgisayar uygulamayı yeni adresle açar; açılış olayı öne gelmeden önce gelebilir.
  tv.relaunch({ server: 'http://192.168.1.39:8787' });
  assert.strictEqual(tv.openStreams().length, 0);
  tv.setHidden(false);
  tv.clock.advance(1000);
  assert.strictEqual(tv.openStreams().length, 1);
  assert.strictEqual(tv.lastOpened(), 'http://192.168.1.39:8787/events');
  assert.strictEqual(tv.saved(), 'http://192.168.1.39:8787');
});

test('closeWhenHidden istemeyen platformda (LG, Android TV) arka plan bağlantıyı kapatmaz', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']), hasLocalAddress: false });
  tv.clock.advance(1000);
  tv.setHidden(true);
  tv.clock.advance(60000);
  assert.strictEqual(tv.openStreams().length, 1);
  tv.setHidden(false);
  assert.strictEqual(tv.openStreams().length, 1);
});

// tv-tizen/platform.js: TVWindow API'si sahte tizen nesnesiyle çalıştırılır.
function tizenPlatform(tvwindow) {
  const context = { window: {}, tizen: { tvwindow }, JSON };
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'tv-tizen', 'platform.js'), 'utf8'), context);
  return context.window.COUCHSUBS_PLATFORM;
}

test('Tizen: getVideoResolution değeri iletilir, değişiklik dinleyicisi bir kez kurulur', () => {
  let listeners = 0, change = null;
  const platform = tizenPlatform({
    getVideoResolution(ok) { ok({ width: 1920, height: 1080, frequency: 60 }); },
    addVideoResolutionChangeListener(fn) { listeners++; change = fn; return listeners; }
  });
  const seen = [];
  platform.videoResolution((info) => seen.push(info && info.width));
  platform.videoResolution((info) => seen.push(info && info.width));
  change({ width: 3840, height: 2160, frequency: 60 });
  assert.deepStrictEqual(seen, [1920, 1920, 3840]);
  assert.strictEqual(listeners, 1);
});

test('Tizen: TVWindow API yoksa ya da hata verirse çözünürlük null gelir, hata fırlatılmaz', () => {
  for (const tvwindow of [{}, { getVideoResolution(ok, fail) { fail(new Error('x')); } }]) {
    const seen = [];
    tizenPlatform(tvwindow).videoResolution((info) => seen.push(info));
    assert.deepStrictEqual(seen, [null]);
  }
});

test('panel kendiliğinden kapanınca ilk açılışta "Tamam: panel" ipucu çıkar; Tamam paneli açar', () => {
  const tv = startTv({ saved: 'http://192.168.1.42:8787', alive: new Set(['http://192.168.1.42:8787']) });
  tv.clock.advance(1000);
  assert.strictEqual(tv.element('panel').className, '');
  assert.strictEqual(tv.element('panel-tip').className, 'hidden');
  tv.clock.advance(8000);
  assert.strictEqual(tv.element('panel').className, 'hidden');
  assert.strictEqual(tv.element('panel-tip').className, '');
  assert.strictEqual(tv.stored('panelTips'), '1');
  tv.key(13);
  assert.strictEqual(tv.element('panel-tip').className, 'hidden');
  assert.strictEqual(tv.element('panel').className, '');
});

test('panel ipucu kendiliğinden kapanır, aynı açılışta bir daha çıkmaz', () => {
  const tv = startTv({ saved: 'http://192.168.1.42:8787', alive: new Set(['http://192.168.1.42:8787']) });
  tv.clock.advance(9000);
  assert.strictEqual(tv.element('panel-tip').className, '');
  tv.clock.advance(16000);
  assert.strictEqual(tv.element('panel-tip').className, 'hidden');
  tv.key(48); // 0: panel yeniden 8 sn açılır
  tv.clock.advance(9000);
  assert.strictEqual(tv.element('panel').className, 'hidden');
  assert.strictEqual(tv.element('panel-tip').className, 'hidden');
  assert.strictEqual(tv.stored('panelTips'), '1');
});

test('Geri yalnız panel ipucunu kapatır, uygulamadan çıkmaz', () => {
  const tv = startTv({ saved: 'http://192.168.1.42:8787', alive: new Set(['http://192.168.1.42:8787']) });
  tv.clock.advance(9000);
  tv.key(461);
  assert.strictEqual(tv.element('panel-tip').className, 'hidden');
  assert.strictEqual(tv.exits(), 0);
});

test('panel ipucu üç açılıştan sonra gösterilmez', () => {
  const tv = startTv({ saved: 'http://192.168.1.42:8787', alive: new Set(['http://192.168.1.42:8787']), panelTips: 3 });
  tv.clock.advance(9000);
  assert.strictEqual(tv.element('panel').className, 'hidden');
  assert.strictEqual(tv.element('panel-tip').className, 'hidden');
  assert.strictEqual(tv.stored('panelTips'), '3');
});

// webOS'ta TV'nin kendi adresi (#469): yeni webOS'un hizmeti yanıt vermezse eski webOS'unki (com.palm) sorulur.
function webosAddress(answers) {
  const clock = makeClock();
  const asked = [];
  class PalmServiceBridge {
    call(uri) {
      asked.push(uri);
      const reply = answers[uri];
      if (reply !== undefined) clock.setTimeout(() => this.onservicecallback(JSON.stringify(reply)), 50);
    }
  }
  const window = {};
  const context = { window, document: {}, PalmServiceBridge, setTimeout: clock.setTimeout, clearTimeout: clock.clearTimeout, JSON };
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(path.join(root, 'platform.js'), 'utf8'), context, { filename: 'platform.js' });
  let result = 'yanıt yok';
  window.COUCHSUBS_PLATFORM.localAddress((ip) => { result = ip; });
  clock.advance(3000);
  return { result, asked };
}

const NEW_CM = 'luna://com.webos.service.connectionmanager/getStatus';
const OLD_CM = 'luna://com.palm.connectionmanager/getStatus';

test('webOS: yeni connectionmanager adres verirse eski sorulmaz (kablolu önce)', () => {
  const { result, asked } = webosAddress({
    [NEW_CM]: { wired: { state: 'connected', ipAddress: '192.168.1.5' }, wifi: { state: 'connected', ipAddress: '192.168.1.6' } }
  });
  assert.strictEqual(result, '192.168.1.5');
  assert.deepStrictEqual(asked, [NEW_CM]);
});

test('webOS: yeni hizmet hata dönerse ya da yanıtsız kalırsa eski webOS\'un com.palm.connectionmanager\'ı sorulur', () => {
  const failed = webosAddress({
    [NEW_CM]: { returnValue: false, errorText: 'Unknown method' },
    [OLD_CM]: { wired: { state: 'disconnected' }, wifi: { state: 'connected', ipAddress: '192.168.0.12' } }
  });
  assert.strictEqual(failed.result, '192.168.0.12');
  assert.deepStrictEqual(failed.asked, [NEW_CM, OLD_CM]);
  const silent = webosAddress({ [OLD_CM]: { wifi: { state: 'connected', ipAddress: '10.0.0.8' } } });
  assert.strictEqual(silent.result, '10.0.0.8');
});

test('webOS: ağ maskesi de verilir (app.js /22\'ye kadar tarar)', () => {
  const clock = makeClock();
  class PalmServiceBridge {
    call() { clock.setTimeout(() => this.onservicecallback(JSON.stringify({ wifi: { state: 'connected', ipAddress: '10.1.2.3', netmask: '255.255.252.0' } })), 50); }
  }
  const window = {};
  const context = { window, document: {}, PalmServiceBridge, setTimeout: clock.setTimeout, clearTimeout: clock.clearTimeout, JSON };
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(path.join(root, 'platform.js'), 'utf8'), context, { filename: 'platform.js' });
  let got = null;
  window.COUCHSUBS_PLATFORM.localAddress((ip, mask) => { got = [ip, mask]; });
  clock.advance(3000);
  assert.deepStrictEqual(got, ['10.1.2.3', '255.255.252.0']);
});

test('webOS: iki hizmet de adres vermezse null, 3 sn içinde', () => {
  assert.strictEqual(webosAddress({}).result, null);
  assert.strictEqual(webosAddress({ [NEW_CM]: {}, [OLD_CM]: { returnValue: false } }).result, null);
});

const secureAddress = 'http://192.168.1.42:8787';
const secureKey = 'ABCDEFGHIJKLMNOPQRSTUV';
const secureId = 'ABCDEF0123456789ABCDEF0123456789';
test('yeni sunucu: insan onayından önce SSE açılmaz; kod ve uzun istek sırrı ayrıdır', () => {
  const auth = { key: secureKey, id: secureId, approved: false };
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]), auth });
  tv.clock.advance(1000);
  assert.strictEqual(tv.lastOpened(), undefined);
  assert.match(tv.element('pairing').textContent, /123456/);
  assert(!tv.element('pairing').textContent.includes('abcdefghijklmnopqrstuv'));
  auth.approved = true;
  tv.clock.advance(2000);
  assert.strictEqual(tv.lastOpened(), secureAddress + '/events?k=' + secureKey);
  assert(!tv.element('pairing').textContent.includes(secureKey));
});
test('reddedilen/süresi dolan istek anahtarsız SSE ye düşmez', () => {
  const auth = { key: secureKey, id: secureId, expired: true };
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]), auth });
  tv.clock.advance(5000);
  assert.strictEqual(tv.lastOpened(), undefined);
});
test('kayıtlı anahtar önce doğrulanır; yenilenmişse yeniden insan onayı istenir', () => {
  const auth = { key: secureKey, id: secureId };
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]), auth,
    storedKeys: { [secureAddress]: 'oldoldoldoldoldoldoldo1' } });
  tv.clock.advance(1000);
  assert.strictEqual(tv.lastOpened(), undefined);
  assert(tv.requests.some(r => r.method === 'POST'));
});
test('sunucu adresi değişse de aynı anahtar kimliğiyle tekrar onay gerekmez', () => {
  const auth = { key: secureKey, id: secureId };
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]), auth,
    identities: { [secureId]: secureKey } });
  tv.clock.advance(1000);
  assert.strictEqual(tv.lastOpened(), secureAddress + '/events?k=' + secureKey);
  assert(!tv.requests.some(r => r.method === 'POST'));
});
test('eşleşmiş TV anahtarlı bağlantıda ek alan bloklarını kendi yerlerinde gösterir', () => {
  const auth = { key: secureKey, id: secureId };
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]), auth, identities: { [secureId]: secureKey } });
  tv.clock.advance(1000);
  assert.strictEqual(tv.lastOpened(), secureAddress + '/events?k=' + secureKey);
  const blocks = [
    { text: 'Demirciyi bul', box: { left: 0.7, top: 0.05, right: 0.95, bottom: 0.08 }, line: 0.03 },
    { text: 'Ahıra git', box: { left: 0.55, top: 0.2, right: 0.65, bottom: 0.23 }, line: 0.03 }
  ];
  tv.emit('region', { id: 'q', text: 'Demirciyi bul\nAhıra git', box: { left: 0.55, top: 0.05, right: 0.95, bottom: 0.23 }, blocks });
  const group = tv.element('regions').children[0];
  assert.strictEqual(group.className, 'region-blocks');
  assert.deepStrictEqual(group.children.map((c) => c.textContent), ['Demirciyi bul', 'Ahıra git']);
});
test('anahtar yenilenince yanlış anahtarla sonsuz yeniden deneme yerine eşleştirme açılır', () => {
  const auth = { key: secureKey, id: secureId };
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]), auth, storedKeys: { [secureAddress]: secureKey } });
  tv.clock.advance(1000);
  auth.key = 'ZYXWVUTSRQPONMLKJIHGFE'; auth.id = '123456789ABCDEF0123456789ABCDEF0';
  tv.failStream();
  tv.clock.advance(6000);
  assert(tv.requests.some(r => r.method === 'POST'));
  assert.match(tv.element('pairing').textContent, /123456/);
});


test('discovery does not restart pairing while waiting for human approval', () => {
  const auth = { key: secureKey, id: secureId, approved: false };
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]), auth });
  tv.clock.advance(90000);
  assert.strictEqual(tv.lastOpened(), undefined);
  assert.strictEqual(tv.requests.filter(r => r.method === 'POST').length, 1);
  auth.approved = true;
  tv.clock.advance(2000);
  assert.strictEqual(tv.lastOpened(), secureAddress + '/events?k=' + secureKey);
});

// GitHub #737: istek telefonda düştü (çeviri durdurulup başlatıldı, iki dakikada onaylanmadı). Eskiden TV "Eşleştirme
// tamamlanmadı, Tamam'a basın"da kalıyor, yeni istek göndermiyordu; telefonda onay penceresi hiç çıkmıyordu.
test('süresi dolan ya da düşen eşleştirme isteği kendiliğinden yeniden gönderilir, onaylanınca bağlanır', () => {
  const auth = { key: secureKey, id: secureId, expired: true };
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]), auth });
  tv.clock.advance(1000);
  assert.doesNotMatch(tv.element('pairing').textContent, /Tamam/);
  tv.clock.advance(4000);
  assert(tv.requests.filter(r => r.method === 'POST').length >= 2);
  auth.expired = false; auth.approved = true;
  tv.clock.advance(5000);
  assert.strictEqual(tv.lastOpened(), secureAddress + '/events?k=' + secureKey);
});

test('reddedilen eşleştirme kendiliğinden yeniden başlamaz, Tamam ile yeniden istenir', () => {
  const auth = { key: secureKey, id: secureId, rejected: true };
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]), auth });
  tv.clock.advance(5000);
  assert.match(tv.element('pairing').textContent, /Tamam/);
  tv.clock.advance(60000);
  assert.strictEqual(tv.requests.filter(r => r.method === 'POST').length, 1);
  auth.rejected = false; auth.approved = true;
  // Gerçek sayfada kaynak ipucu ve görüntü yok ekranı başta gizlidir.
  tv.element('source-tip').className = 'hidden';
  tv.element('no-picture').className = 'hidden';
  tv.key(13);
  tv.clock.advance(2000);
  assert.strictEqual(tv.requests.filter(r => r.method === 'POST').length, 2);
  assert.strictEqual(tv.lastOpened(), secureAddress + '/events?k=' + secureKey);
});

// X @Eaglaris (20 Kas): çeviri sürmeden "TV'de test et"e basılınca sunucu eşleştirmeyi 409 ile reddediyordu; TV
// "Eşleştirme tamamlanmadı, Tamam'a basın" yazıyor, Tamam da aynı 409'a çıkıyordu. TV ne yapılacağını söyler, kendisi
// birkaç saniyede bir yeniden dener; bilgisayar onay penceresini açınca kod çıkar ve onayla bağlanır.
test('eşleştirmeye kapalı sunucu (409): yönlendirme gösterilir, kendiliğinden yeniden denenir, pencere açılınca kod çıkar', () => {
  const auth = { key: secureKey, id: secureId, reject: true };
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]), auth });
  tv.clock.advance(1000);
  assert.match(tv.element('pairing').textContent, /Çeviriyi başlat/);
  assert.doesNotMatch(tv.element('pairing').textContent, /Tamam/);
  assert.strictEqual(tv.lastOpened(), undefined);
  tv.clock.advance(6000);
  assert(tv.requests.filter(r => r.method === 'POST').length >= 2);
  assert.match(tv.element('pairing').textContent, /Çeviriyi başlat/);
  auth.reject = false;
  tv.clock.advance(6000);
  assert.match(tv.element('pairing').textContent, /123456/);
  auth.approved = true;
  tv.clock.advance(2000);
  assert.strictEqual(tv.lastOpened(), secureAddress + '/events?k=' + secureKey);
});

// GitHub #1058 (LG UK6470 + iPhone): eşleştirme isteği yanıtsız kalınca TV sessizce yeniden deniyor, bu arada kod
// olmadan "Bu kodu telefon/bilgisayarda karşılaştırıp onaylayın" yazıyordu. Kod gelmeden o yazı çıkmaz; yanıtsız
// denemeler sürerse ne yapılacağı ve nedeni görünür; istek ulaşınca kod çıkar, onayla bağlanır.
test('eşleştirme isteği yanıtsızken kodsuz "bu kodu karşılaştırın" yazılmaz; yönerge çıkar, yanıt gelince kod görünür', () => {
  const auth = { key: secureKey, id: secureId, unanswered: true };
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]), auth });
  const seen = [];
  for (let i = 0; i < 400; i++) {
    tv.clock.advance(50);
    seen.push(tv.element('pairing').textContent);
  }
  for (const text of seen) {
    if (/karşılaştırıp/.test(text)) assert.match(text, /[0-9]{6}/, 'kodsuz karşılaştırma yazısı: ' + text);
  }
  assert(seen.some((text) => /isteniyor/.test(text)));
  assert.match(tv.element('pairing').textContent, /yanıt vermiyor/);
  assert.match(tv.element('pairing').textContent, /pair 0/);
  assert(tv.requests.filter(r => r.method === 'POST').length >= 2);
  assert.strictEqual(tv.lastOpened(), undefined);
  auth.unanswered = false;
  tv.clock.advance(12000);
  assert.match(tv.element('pairing').textContent, /123456/);
  assert.match(tv.element('pairing').textContent, /karşılaştırıp/);
  auth.approved = true;
  tv.clock.advance(2000);
  assert.strictEqual(tv.lastOpened(), secureAddress + '/events?k=' + secureKey);
  assert.strictEqual(tv.element('pairing').className, 'hidden');
});

test('süresi dolan kodun yerine yenisi istenirken yönerge değil "kod isteniyor" yazar', () => {
  const auth = { key: secureKey, id: secureId, expired: true };
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]), auth });
  tv.clock.advance(1000);
  assert.match(tv.element('pairing').textContent, /isteniyor/);
  assert.doesNotMatch(tv.element('pairing').textContent, /karşılaştırıp|yanıt vermiyor/);
});

test('eski sunucu (auth bildirmeyen, ör. Android telefon beta.62): yeni TV eşleştirme istemeden anahtarsız bağlanır', () => {
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]) });
  tv.clock.advance(1000);
  assert.strictEqual(tv.lastOpened(), secureAddress + '/events');
  assert(!tv.requests.some(r => r.method === 'POST'));
});

// X @Eaglaris (beta.56, Android TV): TV'de 6 haneli kod hiç görünmedi, bilgisayarda onaylayınca bağlandı. Kod bekleme
// kutusunun (#waiting) içindeydi: katman modunda o kutu hep gizli, panel açılınca da gizleniyor ve adres bilindiği için
// geri gelmiyordu. Kod artık kendi katmanında, panelin ve kutuların üstünde; onay gelene kadar görünür.
test('eşleştirme kodu panel açılıp kapansa da onaya kadar görünür kalır, onayla kalkar', () => {
  const auth = { key: secureKey, id: secureId, approved: false };
  const tv = startTv({ saved: secureAddress, alive: new Set([secureAddress]), auth });
  tv.clock.advance(1000);
  assert.match(tv.element('pairing').textContent, /123456/);
  assert.strictEqual(tv.element('pairing').className, '');
  tv.element('source-tip').className = 'hidden';
  tv.element('no-picture').className = 'hidden';
  // Panel kendiliğinden kapanır, yeşil tuşla açılıp kapanır: bekleme kutusu gizli kalsa da kod görünür.
  tv.clock.advance(10000);
  tv.key(404);
  tv.key(404);
  assert.strictEqual(tv.element('waiting').className, 'hidden');
  assert.strictEqual(tv.element('pairing').className, '');
  assert.match(tv.element('pairing').textContent, /123456/);
  auth.approved = true;
  tv.clock.advance(2000);
  assert.strictEqual(tv.lastOpened(), secureAddress + '/events?k=' + secureKey);
  assert.strictEqual(tv.element('pairing').className, 'hidden');
  assert.strictEqual(tv.element('pairing').textContent, '');
});

test('eşleştirme kodu bekleme kutusunun dışında, panelin üstünde ve katman modunda gizlenmiyor', () => {
  const html = fs.readFileSync(path.join(root, 'index.html'), 'utf8');
  const waiting = html.slice(html.indexOf('<div id="waiting"'), html.indexOf('</div></div>', html.indexOf('<div id="waiting"')));
  assert(html.includes('<div id="pairing"'));
  assert(!waiting.includes('id="pairing"'), 'kod bekleme kutusunun içinde');
  const css = fs.readFileSync(path.join(root, 'style.css'), 'utf8');
  const zIndex = (selector) => Number(new RegExp(selector + '\\s*\\{[^}]*z-index:\\s*(\\d+)').exec(css)[1]);
  assert(zIndex('#pairing') > zIndex('#panel'));
  assert(zIndex('#pairing') > zIndex('#no-picture'));
  const android = fs.readFileSync(path.join(__dirname, '..', 'tv-android', 'platform.js'), 'utf8');
  const hidden = /style\.textContent = '([^']*)display: none/.exec(android)[1];
  assert(!hidden.includes('#pairing'), 'katman modu kodu gizliyor');
  assert(hidden.includes('#waiting'));
});

// X (Kas 2026, LG): PS tuşu TV'yi PS5'in girişine geçiriyor; uygulama arka plana düşüp 1 sn siyah ekrandan sonra çeviri
// gelmiyordu. Bilgisayar/telefon bekçisi uygulamayı geri getirince bağlantı hemen yeniden kurulmalı ve son satır çizilmeli.
test('LG: altyazı akışı gösterilen HDMI girişini bildirir; giriş değişince akış yeni girişle yeniden açılır', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']), hasLocalAddress: false,
    savedHdmi: 2 });
  tv.clock.advance(1000);
  assert.strictEqual(tv.lastOpened(), 'http://192.168.1.109:8787/events');
  assert.strictEqual(tv.lastHdmi(), '2');
  const before = tv.streamCount();
  tv.key(51); // 3: kullanıcı girişi değiştirdi
  tv.clock.advance(1000);
  assert.strictEqual(tv.streamCount(), before + 1);
  assert.strictEqual(tv.lastHdmi(), '3');
  assert.strictEqual(tv.openStreams().length, 1);
  tv.key(51); // aynı giriş yeniden seçildi: akış yeniden açılmaz
  tv.clock.advance(1000);
  assert.strictEqual(tv.streamCount(), before + 1);
});

test('LG: arka planda kopan bağlantı uygulama öne gelince beklemeden kurulur, süresi dolmamış son satır yeniden çizilir', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']), hasLocalAddress: false,
    savedHdmi: 2 });
  tv.clock.advance(1000);
  tv.emit('subtitle', { text: 'Seni bekliyordum.', duration: 6000 });
  assert.strictEqual(tv.element('subtitle').className, '');
  // PS tuşu: TV girişe geçti, uygulama arka planda; bağlantı koptu ve tarayıcı yeniden denemede bekliyor.
  tv.setHidden(true);
  tv.dropStream(0);
  tv.clock.advance(800);
  const before = tv.streamCount();
  // Bekçi uygulamayı geri getirdi (≤ 2 sn): eskiden 5 sn'lik yeniden deneme beklenirdi.
  tv.setHidden(false);
  tv.clock.advance(150);
  assert.strictEqual(tv.streamCount(), before + 1, 'öne gelince bağlantı hemen kurulmadı');
  assert.strictEqual(tv.openStreams().length, 1);
  assert.strictEqual(tv.lastHdmi(), '2');
  assert.strictEqual(tv.element('subtitle').className, '');
  assert.strictEqual(tv.element('subtitle-text').textContent, 'Seni bekliyordum.');
});

test('LG: bekçi uygulamayı yeniden açınca kapanmış bağlantı hemen kurulur; açık bağlantıya dokunulmaz', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']), hasLocalAddress: false,
    savedHdmi: 1 });
  tv.clock.advance(1000);
  const count = tv.streamCount();
  tv.relaunch({ server: 'http://192.168.1.109:8787' });
  tv.clock.advance(150);
  assert.strictEqual(tv.streamCount(), count, 'açık bağlantı yeniden kuruldu');
  tv.dropStream(2);
  tv.relaunch({ server: 'http://192.168.1.109:8787' });
  tv.clock.advance(150);
  assert.strictEqual(tv.streamCount(), count + 1);
  assert.strictEqual(tv.openStreams().length, 1);
});

test('"temizle" gelen ya da süresi dolan satır öne gelişte yeniden çizilmez', () => {
  const tv = startTv({ saved: 'http://192.168.1.109:8787', alive: new Set(['http://192.168.1.109:8787']), hasLocalAddress: false,
    closeWhenHidden: true });
  tv.clock.advance(1000);
  tv.emit('subtitle', { text: 'Kısa satır.', duration: 3000 });
  tv.setHidden(true);
  tv.clock.advance(4000);
  tv.setHidden(false);
  tv.clock.advance(1000);
  assert.strictEqual(tv.element('subtitle').className, 'hidden');
  tv.emit('subtitle', { text: 'Uzun satır.', duration: 60000 });
  tv.emit('clear', {});
  tv.clock.advance(6000);
  tv.setHidden(true);
  tv.setHidden(false);
  tv.clock.advance(1000);
  assert.strictEqual(tv.element('subtitle').className, 'hidden');
});

// 0.9.54, LG OLED C2 (PS5 soundbar üzerinden): otomatik seçilen girişte görüntü gelmezse TV'nin giriş listesindeki
// sıradaki aday denenir, saklanmaz; elle seçimde denenmez. Bilgi panelinde giriş adı ve elle seçim görünür.
test('LG: otomatik seçilen girişte görüntü gelmezse sıradaki aday denenir; elle seçim saklanır ve panelde görünür', () => {
  const tv = startTv({ alive: new Set(), hasLocalAddress: false, consolePort: [3, 'PS5', undefined, [3, 2]],
    noPicture: [3], noPictureHelp: true, labels: { 2: 'Soundbar', 3: 'PS5' } });
  tv.clock.advance(1000);
  assert.match(tv.element('st-hdmi').textContent, /^3 — PS5 \(otomatik\)$/);
  // HDMI 3'te 10 sn görüntü yok: HDMI 2 denenir, kutu açılmaz, saklanmaz.
  tv.clock.advance(10000);
  assert.strictEqual(tv.shownPorts().at(-1), 2);
  assert.match(tv.element('st-hdmi').textContent, /^2 — Soundbar \(önceki girişte görüntü yok, bu deneniyor\)$/);
  assert.notStrictEqual(tv.element('no-picture').className, '');
  assert.strictEqual(tv.savedHdmi(), undefined);
  // Sayı tuşuyla elle seçim: saklanır, panelde "elle seçildi".
  tv.key(51);
  assert.strictEqual(tv.savedHdmi(), '3');
  assert.match(tv.element('st-hdmi').textContent, /^3 — PS5 \(elle seçildi, hatırlanır\)$/);
  // Elle seçilen girişte görüntü gelmezse başka giriş denenmez, giriş kutusu açılır.
  tv.clock.advance(11000);
  assert.strictEqual(tv.shownPorts().at(-1), 3);
  assert.strictEqual(tv.element('no-picture').className, '');
});

test('LG: adaylar tükenince giriş kutusu açılır', () => {
  const tv = startTv({ alive: new Set(), hasLocalAddress: false, consolePort: [3, 'PS5', undefined, [3, 2]],
    noPicture: [2, 3], noPictureHelp: true });
  tv.clock.advance(1000);
  tv.clock.advance(10000);
  assert.strictEqual(tv.shownPorts().at(-1), 2);
  assert.notStrictEqual(tv.element('no-picture').className, '');
  tv.clock.advance(10500);
  assert.strictEqual(tv.element('no-picture').className, '');
  assert.match(tv.element('no-picture-text').textContent, /HDMI 2/);
});

// #1598 (LG OLED C6) ve X'te bir LG: PS5 HDMI 1'deyken TV uygulaması kayıtlı HDMI 2'yi açıyordu; webOS boş girişte de
// "ready" bildirdiğinden görüntü gelmiş sayılıyor, ekran siyah kalıyor, TV HDMI 1'e dönüp uygulama 10-12 sn'de bir
// kapanıp açılıyordu. Kayıtlı girişte konsol yoksa uygulama doğru girişe kendisi geçer, kaydeder ve kısa not gösterer.
const inputsOf = (...list) => list.map(([port, signal, isConsole]) => ({ port, label: 'HDMI ' + port, signal, console: !!isConsole }));
const tvLines = (tv) => JSON.parse(tv.stored('tvlog') || '[]').map((l) => l.m);

test('LG #1598: kayıtlı girişte sinyal yok, konsol başka girişte sinyalliyse oraya geçilir, kaydedilir, not çıkar', () => {
  const tv = startTv({ alive: new Set(), hasLocalAddress: false, savedHdmi: 2, noPictureHelp: true,
    inputs: inputsOf([1, true, true], [2, false], [3, false]) });
  tv.clock.advance(1000);
  assert.deepStrictEqual(tv.shownPorts(), [2]);
  tv.clock.advance(3000);
  assert.deepStrictEqual(tv.shownPorts(), [2, 1]);
  assert.strictEqual(tv.savedHdmi(), '1');
  assert.strictEqual(tv.element('input-note').className, '');
  assert.match(tv.element('input-note-title').textContent, /HDMI 2/);
  assert.match(tv.element('input-note-text').textContent, /HDMI 1 açıldı/);
  assert.match(tv.element('st-hdmi').textContent, /^1 \(konsol bu girişte bulundu, hatırlanır\)$/);
  const lines = tvLines(tv);
  assert.ok(lines.includes('hdmi inputs 1+c 2- 3- (showing 2, timer)'), JSON.stringify(lines));
  assert.ok(lines.includes('hdmi moved 2>1 (no signal)'), JSON.stringify(lines));
  // Not kendiliğinden kapanır; doğru girişte bir daha geçilmez.
  tv.clock.advance(200000);
  assert.strictEqual(tv.element('input-note').className, 'hidden');
  assert.deepStrictEqual(tv.shownPorts(), [2, 1]);
});

test('LG #1598: gösterilen giriş konsol değilken konsol başka girişte sinyalliyse oraya geçilir', () => {
  const tv = startTv({ alive: new Set(), hasLocalAddress: false, savedHdmi: 2,
    inputs: inputsOf([1, true, true], [2, true]) });
  tv.clock.advance(5000);
  assert.deepStrictEqual(tv.shownPorts(), [2, 1]);
  assert.ok(tvLines(tv).includes('hdmi moved 2>1 (console elsewhere)'));
});

test('LG #1598: dinlenmedeki konsolun girişinden ya da tanınmayan sinyalsiz girişten kanıtsız çıkılmaz', () => {
  // Kayıtlı HDMI 2'deki PS5 dinlenmede (tanınıyor, sinyalsiz), HDMI 1'de uydu alıcısı: geçilmez.
  const asleep = startTv({ alive: new Set(), hasLocalAddress: false, savedHdmi: 2,
    inputs: inputsOf([1, true], [2, false, true]) });
  asleep.clock.advance(200000);
  assert.deepStrictEqual(asleep.shownPorts(), [2]);
  // Kayıtlı girişte sinyal yok ama başka girişteki cihaz konsol olarak tanınmıyor: tek başına geçilmez.
  const unknown = startTv({ alive: new Set(), hasLocalAddress: false, savedHdmi: 2, inputs: inputsOf([1, true], [2, false]) });
  unknown.clock.advance(200000);
  assert.deepStrictEqual(unknown.shownPorts(), [2]);
  // Sinyalli konsol gösteriliyorsa başka sinyalli cihaz için geçilmez.
  const right = startTv({ alive: new Set(), hasLocalAddress: false, savedHdmi: 1, inputs: inputsOf([1, true, true], [2, true]) });
  right.clock.advance(200000);
  assert.deepStrictEqual(right.shownPorts(), [1]);
});

test('LG #1598: bekçi TV\'nin başka girişe geçtiğini bildirince (seenInput) doğru girişe geçilir', () => {
  // Kayıtlı HDMI 2 sinyalsiz, HDMI 1'deki cihaz tanınmıyor: bekçinin bir kez görmesi yeter.
  const empty = startTv({ alive: new Set(), hasLocalAddress: false, savedHdmi: 2, inputs: inputsOf([1, true], [2, false]) });
  empty.clock.advance(5000);
  empty.relaunch({ seenInput: 1 });
  empty.clock.advance(100);
  assert.deepStrictEqual(empty.shownPorts(), [2, 1]);
  assert.strictEqual(empty.savedHdmi(), '1');
  assert.ok(tvLines(empty).includes('hdmi seen 1 (showing 2)'));
  // İki girişte de sinyal var, hiçbiri tanınmıyor: bir kez görülmesi (kullanıcı da geçmiş olabilir) yetmez, iki kez yeter.
  const both = startTv({ alive: new Set(), hasLocalAddress: false, savedHdmi: 2, inputs: inputsOf([1, true], [2, true]) });
  both.clock.advance(5000);
  both.relaunch({ seenInput: '1' });
  both.clock.advance(100);
  assert.deepStrictEqual(both.shownPorts(), [2]);
  both.clock.advance(15000);
  both.relaunch({ seenInput: '1' });
  both.clock.advance(100);
  assert.deepStrictEqual(both.shownPorts(), [2, 1]);
  assert.ok(tvLines(both).includes('hdmi moved 2>1 (tv went there)'));
  // Giriş listesi okunamayan TV'de de (Tizen) iki görülme yeter; gösterilen girişe dönüş (PS tuşu) sayılmaz.
  const plain = startTv({ alive: new Set(), hasLocalAddress: false, savedHdmi: 2 });
  plain.clock.advance(1000);
  plain.relaunch({ seenInput: 2 });
  plain.relaunch({ seenInput: 3 });
  assert.deepStrictEqual(plain.shownPorts(), [2]);
  plain.relaunch({ seenInput: 3 });
  assert.deepStrictEqual(plain.shownPorts(), [2, 3]);
});

test('LG #1598: sinyalli konsol gösterilirken bekçi başka girişi iki kez görse de geçilmez', () => {
  const tv = startTv({ alive: new Set(), hasLocalAddress: false, savedHdmi: 1, inputs: inputsOf([1, true, true], [3, true]) });
  tv.clock.advance(5000);
  tv.relaunch({ seenInput: 3 });
  tv.relaunch({ seenInput: 3 });
  tv.clock.advance(1000);
  assert.deepStrictEqual(tv.shownPorts(), [1]);
});

test('LG #1598: bekçinin gördüğü giriş iki dakikada unutulur; uygulama yeniden başlasa da sayılır', () => {
  const first = startTv({ alive: new Set(), hasLocalAddress: false, savedHdmi: 2, inputs: inputsOf([1, true], [2, true]) });
  first.clock.advance(1000);
  first.relaunch({ seenInput: 1 });
  first.clock.advance(130000);
  first.relaunch({ seenInput: 1 });
  first.clock.advance(100);
  assert.deepStrictEqual(first.shownPorts(), [2]);
});

test('LG #1598: kullanıcı bırakılan girişi kumandayla yeniden seçerse oradan bir daha kendiliğinden çıkılmaz; 0 unutur', () => {
  const tv = startTv({ alive: new Set(), hasLocalAddress: false, savedHdmi: 2, inputs: inputsOf([1, true, true], [2, false]) });
  tv.clock.advance(5000);
  assert.deepStrictEqual(tv.shownPorts(), [2, 1]);
  tv.key(50);
  assert.strictEqual(tv.savedHdmi(), '2');
  tv.setHidden(true);
  tv.setHidden(false);
  tv.clock.advance(200000);
  assert.deepStrictEqual(tv.shownPorts(), [2, 1, 2]);
  // Elle seçilen başka giriş bu korumayı almaz: ilk denetimde (30 sn sessizlikten sonra) konsola dönülür.
  tv.key(51);
  tv.clock.advance(200000);
  assert.deepStrictEqual(tv.shownPorts(), [2, 1, 2, 3, 1]);
});

// #761: Tizen 2.3'te HDMI penceresi sayfanın önünde, ekranın üst %75'inde; çeviri alttaki şeritte kalmalı.
test('Tizen 2.3 şeridi: kumandayla altyazı şeridin dışına çıkmaz; şeritsiz platformda yukarı çıkar', () => {
  const press = (tv) => { for (let i = 0; i < 12; i++) tv.key(38); return parseFloat(tv.element('subtitle').style.bottom); };
  const band = startTv({ alive: new Set(), subtitleBand: 25 });
  assert.ok(press(band) <= 10, band.element('subtitle').style.bottom);
  const free = startTv({ alive: new Set() });
  assert.ok(press(free) > 30, free.element('subtitle').style.bottom);
});

// PR #971'de anlatılan hata: TV başka bilgisayara/telefona geçince eski akış kapatılıyor, ama tarayıcının sırada beklettiği
// geri çağrılar yine geliyordu. Eski akışın geç hatası o anki bağlantı numarasını okuyup 5 sn sonra eski adrese yeniden
// bağlanıyor, geç gelen altyazısı yeni bilgisayarın altyazısının üstüne yazılıyordu.
test('kapatılan eski akıştan geç gelen hata, ping ve olaylar yok sayılır; TV yeni kaynakta kalır', () => {
  const oldServer = 'http://192.168.1.109:8787';
  const newServer = 'http://192.168.1.39:8787';
  const tv = startTv({ saved: oldServer, alive: new Set([oldServer, newServer]), hasLocalAddress: false });
  tv.clock.advance(1000);
  assert.strictEqual(tv.lastOpened(), oldServer + '/events');
  const first = tv.streamCount() - 1;
  tv.relaunch({ server: newServer });
  tv.clock.advance(1000);
  assert.strictEqual(tv.lastOpened(), newServer + '/events');
  assert.ok(tv.stream(first).closed(), 'eski akış kapatılmadı');
  tv.emit('subtitle', { text: 'Yeni kaynağın satırı.', duration: 8000 });
  const opened = tv.streamCount();

  const stale = tv.stream(first);
  stale.fail();
  stale.emit('subtitle', { text: 'Eski kaynağın satırı.', duration: 8000 });
  stale.emit('clear', {});
  stale.emit('ping');
  stale.open();
  assert.strictEqual(tv.element('subtitle-text').textContent, 'Yeni kaynağın satırı.');
  assert.strictEqual(tv.element('subtitle').className, '');
  assert.notStrictEqual(tv.element('st-conn').textContent, '', 'bağlantı durumu boş');
  tv.clock.advance(6000);
  // Eski adrese yeniden bağlanılmadı; yeni akış açık kaldı.
  assert.strictEqual(tv.streamCount(), opened, 'eski akışın geç hatası yeniden bağlantı kurdu');
  assert.strictEqual(tv.lastOpened(), newServer + '/events');
  assert.strictEqual(tv.openStreams().length, 1);
  assert.strictEqual(tv.server(), newServer);
  assert.strictEqual(tv.saved(), newServer);

  // Güncel akışın hatası yine yeniden bağlanır (koruma yalnız eski akışları susturur).
  tv.failStream();
  tv.clock.advance(6000);
  assert.ok(tv.streamCount() > opened, 'güncel akışın hatası yeniden bağlanmadı');
  assert.strictEqual(tv.lastOpened(), newServer + '/events');
});

// Beta-106/107 (X, 28 Kas): "bağlantı 3 dakikada bir kopuyor, TV bağlı görünüyor ama çeviri gelmiyor". Uzun oturum: ping
// (15 sn) ve alındı akarken TV 30 dk boyunca bağlantıyı yenilemez; ping kesilince TV yeniden bağlanır ve kopmanın nedeni,
// akışın ne kadar açık kaldığı ve ne kadar sessiz kaldığı bilgisayarın/telefonun günlüğüne gider (/tvlog).
// Bu sahte sayfada window.XMLHttpRequest yok: satırlar gönderilmeyip TV'de bekler (localStorage "tvlog", bağlanınca gider).
function tvLogLines(tv) {
  return JSON.parse(tv.stored('tvlog') || '[]').map((item) => item.m);
}

test('uzun oturum: ping ve alındı akarken 30 dk yeniden bağlanılmaz; ping kesilince kopma nedeni günlüğe gider', () => {
  const server = 'http://192.168.1.39:8787';
  const tv = startTv({ saved: server, alive: new Set([server]), hasLocalAddress: false });
  tv.clock.advance(1000);
  assert.strictEqual(tv.lastOpened(), server + '/events');
  const opened = tv.streamCount();
  tv.emit('link', { id: 'abc123' });
  for (let second = 0; second < 30 * 60; second += 15) {
    tv.emit('ping');
    tv.clock.advance(15000);
  }
  assert.strictEqual(tv.streamCount(), opened, '30 dk içinde bağlantı yenilendi');
  assert.ok(tv.requests.filter((r) => r.url.indexOf('/ack?c=abc123') >= 0).length >= 100, 'alındı gitmedi');
  assert.deepStrictEqual(tvLogLines(tv).filter((m) => /link drop/.test(m)), []);

  // Bilgisayar/telefon susar (ping gelmez): TV ~45-55 sn sonra yeniden bağlanır, nedeni günlükte.
  tv.clock.advance(60000);
  assert.ok(tv.streamCount() > opened, 'susan bağlantı yenilenmedi');
  tv.clock.advance(15000);
  const drops = tvLogLines(tv).filter((m) => /link drop/.test(m));
  assert.strictEqual(drops.length, 1, JSON.stringify(tvLogLines(tv)));
  assert.match(drops[0], /^link drop \(no ping; open 18\d\ds, quiet [45]\ds\)$/);
});

test('akış hata verince TV kopma nedenini ve akışın ne kadar açık kaldığını günlüğe yazar', () => {
  const server = 'http://192.168.1.39:8787';
  const tv = startTv({ saved: server, alive: new Set([server]), hasLocalAddress: false });
  tv.clock.advance(1000);
  tv.clock.advance(200000);
  tv.failStream();
  tv.clock.advance(20000);
  assert.ok(tvLogLines(tv).some((m) => /^link drop \(stream error rs\d; open 20\ds, quiet \d+s\)$/.test(m)),
    JSON.stringify(tvLogLines(tv)));
});

// #1757 (TV uygulaması 0.9.141): Android TV altyazı akışını saniyede ~20 kez açıp kapatıyordu (karşı tarafta her bağlantı
// "TV kapattı" ile bitiyor, TV'de "link drop" yok). 5 sn'de 3'ten çok akış açılacaksa sıradaki artan beklemeyle ertelenir,
// günlüğe "link storm (N bağlantı/5 sn, açan yol: <yol>, bekleme S sn)" yazılır; uzun açık kalan akış beklemeyi sıfırlar.
function stormTv() {
  const tv = startTv({
    saved: 'http://192.168.1.42:8787',
    alive: new Set(['http://192.168.1.42:8787']),
    hasLocalAddress: true,
    localIp: null,
    reconnectOnRelaunch: true
  });
  tv.clock.advance(5000);
  return tv;
}
function stormBurst(tv, times) {
  for (let i = 0; i < times; i++) { tv.relaunch({}); tv.clock.advance(50); }
}
const stormLines = (tv) => JSON.parse(tv.stored('tvlog') || '[]').map((item) => item.m).filter((m) => /^link storm/.test(m));

test('bağlantı fırtınası: 5 sn içinde 3\'ten çok akış açılmaz, sıradaki ertelenip tek akış açılır, günlüğe yol yazılır', () => {
  const tv = stormTv();
  const before = tv.streamCount();
  stormBurst(tv, 20);
  assert.ok(tv.streamCount() - before <= 3, 'fırtınada açılan akış: ' + (tv.streamCount() - before));
  assert.deepStrictEqual(stormLines(tv), ['link storm (4 bağlantı/5 sn, açan yol: relaunch, bekleme 1 sn)']);
  const during = tv.streamCount();
  tv.clock.advance(1500);
  // Ertelenen istekler tek akışa toplanır; açık akış tektir.
  assert.strictEqual(tv.streamCount(), during + 1);
  assert.strictEqual(tv.openStreams().length, 1);
  assert.strictEqual(tv.lastOpened(), 'http://192.168.1.42:8787/events');
});

test('bağlantı fırtınası: olağan yeniden bağlanma (5 sn\'de bir) yavaşlamaz, günlüğe fırtına yazılmaz', () => {
  const tv = stormTv();
  const before = tv.streamCount();
  for (let i = 0; i < 10; i++) {
    tv.failStream();
    tv.clock.advance(5200);
  }
  assert.strictEqual(tv.streamCount() - before, 10);
  assert.deepStrictEqual(stormLines(tv), []);
});

test('bağlantı fırtınası: bekleme her fırtınada artar, uzun açık kalan akış onu sıfırlar', () => {
  const tv = stormTv();
  stormBurst(tv, 6);
  tv.clock.advance(16000);
  stormBurst(tv, 6);
  tv.clock.advance(5000);
  // Akış 30 sn'den uzun açık kalır, ping gelir: bekleme sıfırlanır.
  tv.clock.advance(31000);
  tv.emit('ping');
  tv.clock.advance(16000);
  stormBurst(tv, 6);
  assert.deepStrictEqual(stormLines(tv).map((m) => m.replace(/^.*bekleme (\d+) sn.*$/, '$1')), ['1', '2', '1']);
  tv.clock.advance(3000);
  assert.strictEqual(tv.openStreams().length, 1);
});

// CS-NP2RR2 (Samsung Tizen 3.0, 2017): TV, uygulama açıldıktan ~2 sn sonra PS5 girişine geçiyordu; ipucu yalnız o 2 sn
// görünüyordu ve yeni TV'lerin menü yolunu söylüyordu. İki dakikada iki hemen düşüşten sonra sonraki açılışta HDMI, ipucu
// okunana dek (en çok 20 sn) açılmaz; menü yolu TV'nin sürümüne göre; Tamam HDMI'yı hemen açar.
test('Samsung kendiliğinden konsol girişine geçiyorsa ipucu okunana dek HDMI açılmaz', () => {
  const first = startTv({ saved: 'http://192.168.1.42:8787', alive: new Set(['http://192.168.1.42:8787']), sourceSwitchMenu: 'old' });
  first.clock.advance(2000);
  first.setHidden(true);
  first.clock.advance(5000);
  first.setHidden(false);
  first.clock.advance(1500);
  first.setHidden(true);
  assert.ok(first.stored('sourceSwitchLoop'), 'döngü notu');
  // Sahte saat her açılışta aynı andan başlar: not bir önceki açılıştan (geçmişte) kalmış gibi yazılır.
  first.storage.set('couchsubs.sourceSwitchLoop', String(999000));

  // Sonraki açılış (TV uygulamayı yeniden başlatır): HDMI tutulur, ipucu eski TV'nin menü yoluyla görünür.
  const tv = startTv({ saved: 'http://192.168.1.42:8787', alive: new Set(['http://192.168.1.42:8787']), sourceSwitchMenu: 'old',
    storage: first.storage });
  tv.clock.advance(1000);
  assert.deepStrictEqual(tv.shownPorts(), []);
  assert.strictEqual(tv.element('source-tip').className, '');
  assert.match(tv.element('source-tip-hint').textContent, /Ayarlar › Genel › Harici Cihaz Yöneticisi/);
  tv.clock.advance(10000);
  assert.deepStrictEqual(tv.shownPorts(), []);
  // Tamam: ipucu kapanır, HDMI hemen açılır, not silinir.
  tv.key(13);
  assert.strictEqual(tv.element('source-tip').className, 'hidden');
  tv.clock.advance(1000);
  assert.ok(tv.shownPorts().length > 0, 'HDMI açıldı');
  assert.ok(!tv.stored('sourceSwitchLoop'));

  // Not yoksa HDMI hemen açılır.
  const calm = startTv({ saved: 'http://192.168.1.42:8787', alive: new Set(['http://192.168.1.42:8787']), sourceSwitchMenu: 'new',
    storage: tv.storage });
  calm.clock.advance(1000);
  assert.ok(calm.shownPorts().length > 0);
});

test('ipucu okunmazsa HDMI en çok 20 sn tutulur; yeni ve ara sürümün menü yolu', () => {
  const seeded = new Map([['couchsubs.sourceSwitchLoop', String(999000)], ['couchsubs.sourceSwitch', String(999000)]]);
  const tv = startTv({ saved: 'http://192.168.1.42:8787', alive: new Set(['http://192.168.1.42:8787']), sourceSwitchMenu: 'both',
    storage: seeded });
  tv.clock.advance(1000);
  assert.match(tv.element('source-tip-hint').textContent, /eski TV'lerde Ayarlar › Genel, yenilerde Ayarlar › Tüm Ayarlar › Bağlantı/);
  assert.deepStrictEqual(tv.shownPorts(), []);
  tv.clock.advance(20000);
  assert.ok(tv.shownPorts().length > 0, 'süre dolunca HDMI açıldı');
  // İpucu 30 sn'ye dek ekranda kalır.
  assert.strictEqual(tv.element('source-tip').className, '');

  const fresh = startTv({ saved: 'http://192.168.1.42:8787', alive: new Set(['http://192.168.1.42:8787']), sourceSwitchMenu: 'new',
    storage: new Map([['couchsubs.sourceSwitch', String(999000)]]) });
  fresh.clock.advance(1000);
  assert.match(fresh.element('source-tip-hint').textContent, /Tüm Ayarlar › Bağlantı › Harici Cihaz Yöneticisi/);
  // Yalnız tek kaynak notu (döngü değil): HDMI tutulmaz.
  assert.ok(fresh.shownPorts().length > 0);
});
