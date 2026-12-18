// SPDX-License-Identifier: AGPL-3.0-only
// "Örtsün": Türkçe kutu oyundaki İngilizce altyazıyı her zaman tamamen örter mi, yazı boyu sabit kalıyor mu? X'te bildirildi:
// kısa çeviride kutu İngilizce altyazıdan dar kalıyor, kenarlarda "You s" ve "s car?" görünüyordu. TV sayfası
// (tv-webos/index.html; Samsung ve Android TV de aynı sayfayı kullanır) ve OBS katmanı (core/.../obs-overlay.html) gerçek
// Chromium'da açılır; oyun görüntüsü yerine beyaz zemin, İngilizce altyazının yerinde (iki satırlık kutu) kırmızı bir dikdörtgen
// durur. Ekran görüntüsünde tek bir kırmızı piksel kalmamalı. Yazı boyu hep seçilen boyda kalmalı: sığmayan satır küçülmez, daha çok
// satıra bölünür (X, beta.89: "Örtsün" + "Yazı kadar"da boy satırdan satıra değişiyordu).
// node --test scripts/tv-cover-pixels.test.js — tarayıcı yolu: COUCHSUBS_TEST_BROWSER; ağ ve uygulama bağlantısı yok.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const zlib = require('node:zlib');
const { spawnSync } = require('node:child_process');
const { pathToFileURL } = require('node:url');

const tvRoot = path.join(__dirname, '..', 'tv-webos');
const obsPage = path.join(__dirname, '..', 'core', 'Sources', 'CouchSubsCore', 'Resources', 'obs-overlay.html');
const browser = [process.env.COUCHSUBS_TEST_BROWSER, process.env.CHROME_BIN,
  'C:/Program Files/Google/Chrome/Application/chrome.exe',
  'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
  '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser',
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'].find(p => p && fs.existsSync(p));

// İki satırlık İngilizce altyazı ("You stole it? / Your mom's car?") ekranın ortasında, altta.
const ENGLISH = { left: 0.3, top: 0.8, right: 0.7, bottom: 0.9 };
const SHORT = 'Çaldın mı?';
const MEDIUM = 'Çaldın mı? Annenin arabası demiştin hani?';
const LONG = 'Annenin arabası demiştin hani, unuttun mu yoksa bu kadar çabuk? Ben her şeyi hatırlıyorum: gece yarısı ' +
  'garajdan çıkardık, farları kapalı sürdük, köşedeki benzinciye kadar kimse fark etmedi. Şimdi de bana bilmiyorum mu ' +
  'diyorsun? Polis kapıya gelince ne diyeceğiz, onu söyle bana hemen şimdi.';

// Chromium'un ekran görüntüsü: 8 bit RGB/RGBA, taramasız PNG.
function decodePng(buffer) {
  let at = 8, width = 0, height = 0, type = 0;
  const data = [];
  while (at < buffer.length) {
    const length = buffer.readUInt32BE(at);
    const name = buffer.toString('ascii', at + 4, at + 8);
    const body = buffer.subarray(at + 8, at + 8 + length);
    if (name === 'IHDR') {
      width = body.readUInt32BE(0);
      height = body.readUInt32BE(4);
      assert.equal(body[8], 8, 'PNG bit derinliği');
      type = body[9];
      assert.equal(body[12], 0, 'taramalı PNG');
    } else if (name === 'IDAT') data.push(body);
    at += 12 + length;
  }
  const channels = type === 6 ? 4 : type === 2 ? 3 : 0;
  assert.ok(channels, 'PNG renk türü ' + type);
  const raw = zlib.inflateSync(Buffer.concat(data));
  const stride = width * channels;
  const out = Buffer.alloc(height * stride);
  for (let y = 0; y < height; y++) {
    const filter = raw[y * (stride + 1)];
    for (let x = 0; x < stride; x++) {
      const value = raw[y * (stride + 1) + 1 + x];
      const left = x >= channels ? out[y * stride + x - channels] : 0;
      const up = y ? out[(y - 1) * stride + x] : 0;
      const corner = y && x >= channels ? out[(y - 1) * stride + x - channels] : 0;
      let add = 0;
      if (filter === 1) add = left;
      else if (filter === 2) add = up;
      else if (filter === 3) add = (left + up) >> 1;
      else if (filter === 4) {
        const p = left + up - corner, pa = Math.abs(p - left), pb = Math.abs(p - up), pc = Math.abs(p - corner);
        add = pa <= pb && pa <= pc ? left : pb <= pc ? up : corner;
      }
      out[y * stride + x] = (value + add) & 255;
    }
  }
  return { width, height, channels, pixels: out };
}

// Görünen kırmızı (İngilizce altyazı) piksel sayısı.
function redPixels(image) {
  let red = 0;
  const { width, height, channels, pixels } = image;
  for (let i = 0; i < width * height * channels; i += channels) {
    if (pixels[i] > 200 && pixels[i + 1] < 40 && pixels[i + 2] < 40) red++;
  }
  return red;
}

// Görünen yeşil (altyazının altındaki görev satırı) piksel sayısı.
function greenPixels(image) {
  let green = 0;
  const { width, height, channels, pixels } = image;
  for (let i = 0; i < width * height * channels; i += channels) {
    if (pixels[i + 1] > 180 && pixels[i] < 40 && pixels[i + 2] < 40) green++;
  }
  return green;
}

// ratio: cihaz piksel oranı (4K TV'de WebView sayfayı 1920×1080 CSS pikseliyle, 2 kat yoğunlukla çizer).
function run(args, temp, ratio) {
  const result = spawnSync(browser, ['--headless=new', '--disable-gpu', '--disable-background-networking', '--no-first-run',
    // LCD (alt piksel) yazı yumuşatması Linux'ta beyaz harflerin kenarına kırmızı saçak koyar; İngilizce altyazı sanılmasın.
    '--no-default-browser-check', '--hide-scrollbars', '--force-device-scale-factor=' + (ratio || 1), '--window-size=1920,1080',
    '--disable-lcd-text',
    ...(process.platform === 'linux' ? ['--no-sandbox'] : []), '--user-data-dir=' + path.join(temp, 'profile'), ...args],
  { encoding: 'utf8', timeout: 60000, maxBuffer: 4 * 1024 * 1024, windowsHide: true });
  assert.equal(result.status, 0, String(result.error || result.stderr));
  return result.stdout;
}

function result(stdout) {
  const match = stdout.match(/<pre id="result">([A-Za-z0-9+/=]+)<\/pre>/);
  assert.ok(match, 'Tarayıcı ölçüm üretmedi: ' + stdout.slice(-800));
  return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'));
}

// --- TV sayfası ---

// Sahte platform ve bağlantı (tv-overlay-brightness.test.js ile aynı): TV'ye ya da ağa çıkılmaz.
const TV_PRELUDE = `
window.COUCHSUBS_PLATFORM = {
  backKey: 461, init: function () {}, onRelaunch: function () {}, exit: function () {},
  launchParams: function () { return { server: 'http://192.0.2.1:47123' }; },
  showHdmi: function (port, host, onStatus) { onStatus('playing'); },
  findConsolePort: function (callback) { callback(1, 'PS5'); },
  localAddress: function (callback) { callback(null); }
};
window.XMLHttpRequest = function () { this.status = 0; this.responseText = ''; };
XMLHttpRequest.prototype.open = function () {};
XMLHttpRequest.prototype.send = function () {
  var xhr = this;
  setTimeout(function () {
    xhr.status = 200;
    xhr.responseText = JSON.stringify({ app: 'couchsubs', auth: 0, id: 'test' });
    if (xhr.onload) xhr.onload();
  }, 10);
};
window.EventSource = function () {
  var es = this;
  this.readyState = 1;
  this.listeners = {};
  window.__stream = this;
  setTimeout(function () { if (es.onopen) es.onopen(); }, 10);
};
EventSource.prototype.addEventListener = function (name, fn) { (this.listeners[name] = this.listeners[name] || []).push(fn); };
EventSource.prototype.close = function () { this.readyState = 2; };
window.__send = function (name, data) {
  var list = (window.__stream && window.__stream.listeners[name]) || [];
  for (var i = 0; i < list.length; i++) list[i]({ data: JSON.stringify(data) });
};
`;

function tvStyle(placement, fontSize, background) {
  return { fontSize: fontSize || 46, placement, background: background === undefined ? 100 : background, backgroundShape: 'box',
    stackPrevious: false };
}

function boxStyle(box) {
  return `left:${box.left * 100}%;top:${box.top * 100}%;width:${(box.right - box.left) * 100}%;height:${(box.bottom - box.top) * 100}%`;
}

// Olaylar bilgi paneli ve ipuçları kapandıktan sonra (30. sn) gelir; ekran görüntüsü 31. sn'de alınır.
// scene: { english, objective } — İngilizce satırın (kırmızı) ve altındaki görev satırının (yeşil) yeri.
function tvPage(temp, events, scene) {
  const english = boxStyle((scene && scene.english) || ENGLISH);
  const objective = scene && scene.objective
    ? `<div style="position:absolute;background:#0c0;${boxStyle(scene.objective)}"></div>` : '';
  for (const file of fs.readdirSync(tvRoot)) {
    if (/\.(js|css|png)$/.test(file) && file !== 'platform.js') fs.copyFileSync(path.join(tvRoot, file), path.join(temp, file));
  }
  fs.writeFileSync(path.join(temp, 'platform.js'), TV_PRELUDE);
  let html = fs.readFileSync(path.join(tvRoot, 'index.html'), 'utf8');
  html = html.replace('</head>', '<style>#video-host { background: #fff; }</style></head>');
  html = html.replace('<div id="video-host"></div>', `<div id="video-host"><div style="position:absolute;background:#f00;${english}"></div>${objective}</div>`);
  html = html.replace('<script src="app.js"></script>', `<script src="app.js"></script><script>setTimeout(function () {
    ${events}
  }, 30000);</script>`);
  fs.writeFileSync(path.join(temp, 'index.html'), html);
  return pathToFileURL(path.join(temp, 'index.html')).href;
}

function tvShot(events) {
  return tvColors(events).red;
}

// Ekran görüntüsündeki kırmızı (İngilizce altyazı) ve yeşil (görev satırı) piksel sayıları.
function tvColors(events, scene) {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-cover-pixels-'));
  try {
    const shot = path.join(temp, 'shot.png');
    // TV ekranı gibi sabit 1920×1080 bir görünüm: başsız Chromium ekran görüntüsünü alırken pencereyi yeniden boyutlandırır,
    // sayfa doğrudan açılınca yerleşimden sonra görünümün yüksekliği değişiyordu (gerçek TV'de değişmez).
    const page = path.join(temp, 'frame.html');
    fs.writeFileSync(page, `<!doctype html><style>html,body{margin:0;overflow:hidden}</style>
      <iframe src="${tvPage(temp, events, scene)}" style="border:0;width:1920px;height:1080px"></iframe>`);
    run(['--virtual-time-budget=31000', '--screenshot=' + shot, pathToFileURL(page).href], temp, scene && scene.ratio);
    const image = decodePng(fs.readFileSync(shot));
    return { red: redPixels(image), green: greenPixels(image) };
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
}

function tvFonts() {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-cover-fonts-'));
  try {
    const send = (text, box) => `__send('subtitle', ${JSON.stringify({ text, duration: 8000, box })}); fonts.push(font());`;
    const events = `var fonts = [];
      function font() { return parseFloat(getComputedStyle(document.getElementById('subtitle-text')).fontSize); }
      __send('style', ${JSON.stringify(tvStyle('cover'))});
      ${send(SHORT, ENGLISH)} ${send(MEDIUM, ENGLISH)} ${send(LONG, ENGLISH)} ${send(SHORT, ENGLISH)} ${send(MEDIUM)}
      __send('style', ${JSON.stringify(tvStyle('cover', 52))});
      ${send(SHORT, ENGLISH)}
      var pre = document.createElement('pre'); pre.id = 'result';
      pre.textContent = btoa(JSON.stringify(fonts)); document.body.appendChild(pre);`;
    return result(run(['--virtual-time-budget=31000', '--dump-dom', tvPage(temp, events)], temp));
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
}

// --- OBS katmanı ---

// OBS sayfası saydam bir iframe'de, İngilizce altyazının (kırmızı) üstünde; EventSource sahte, olaylar sayfanın içinden.
function obsRun(events, mode) {
  const stub = `<script>
    window.__listeners = {};
    window.EventSource = function () { this.addEventListener = function (n, f) { window.__listeners[n] = f; }; };
    function fire(name, data) { window.__listeners[name]({ data: JSON.stringify(data) }); }
  </script>`;
  const probe = `<pre id="result"></pre><script>
    var fonts = [];
    function font() { return parseFloat(getComputedStyle(document.getElementById('line')).fontSize); }
    ${events}
    document.getElementById('result').textContent = btoa(JSON.stringify(fonts));
  </script>`;
  // Ekran görüntüsü yerleşimi ölçer, belirme geçişini (0,15 sn) beklemez.
  const still = '<style>#line { transition: none !important; }</style>';
  const html = fs.readFileSync(obsPage, 'utf8').replace('<head>', '<head>' + stub + still).replace('</body>', probe + '</body>');
  // Piksel olarak, iframe'in (1920×1080) koordinatlarında: dış sayfanın görünümü (Linux'ta) 1080'den farklı olabiliyor.
  const english = `left:${Math.round(ENGLISH.left * 1920)}px;top:${Math.round(ENGLISH.top * 1080)}px;` +
    `width:${Math.round((ENGLISH.right - ENGLISH.left) * 1920)}px;height:${Math.round((ENGLISH.bottom - ENGLISH.top) * 1080)}px`;
  const encoded = Buffer.from(html, 'utf8').toString('base64');
  const page = `<!doctype html><style>html,body{margin:0;background:#fff;overflow:hidden}</style>
    <div style="position:absolute;background:#f00;${english}"></div>
    <iframe id="frame" style="position:absolute;left:0;top:0;border:0;width:1920px;height:1080px;background:transparent" allowtransparency="true"></iframe>
    <pre id="result"></pre><script>
    var frame = document.getElementById('frame');
    frame.contentDocument.open();
    frame.contentDocument.write(decodeURIComponent(escape(atob('${encoded}'))));
    frame.contentDocument.close();
    document.getElementById('result').textContent = frame.contentDocument.getElementById('result').textContent;
    </script>`;
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-cover-obs-'));
  try {
    const file = path.join(temp, 'test.html');
    fs.writeFileSync(file, page);
    if (mode === 'shot') {
      const shot = path.join(temp, 'shot.png');
      run(['--virtual-time-budget=2000', '--screenshot=' + shot, pathToFileURL(file).href], temp);
      return redPixels(decodePng(fs.readFileSync(shot)));
    }
    return result(run(['--dump-dom', pathToFileURL(file).href], temp));
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
}

const obsStyle = (placement, fontSize, background) => ({ fontSize: fontSize || 48, placement,
  background: background === undefined ? 100 : background, backgroundShape: 'box' });
const obsSend = (text, box) => `fire('subtitle', ${JSON.stringify({ text, duration: 60000, box })}); fonts.push(font());`;

if (process.env.CI) assert.ok(browser, 'CI: gerçek yerleşim testi için Chrome/Edge gerekli');
const skip = !browser && 'Chrome/Edge bulunamadı';

test('TV: kısa çeviri iki satırlık İngilizce altyazıyı tamamen örter (ekran görüntüsünde kırmızı yok)', { skip }, (t) => {
  const style = (placement) => `__send('style', ${JSON.stringify(tvStyle(placement))});`;
  const subtitle = (text, box) => `__send('subtitle', ${JSON.stringify({ text, duration: 8000, box })});`;
  const scenes = {
    short: style('cover') + subtitle(SHORT, ENGLISH),
    medium: style('cover') + subtitle(MEDIUM, ENGLISH),
    // Yeri gelmeyen satır son bilinen yeri örter.
    noBox: style('cover') + subtitle(SHORT, ENGLISH) + subtitle(MEDIUM),
    // Denetim: "Altında" seçiliyken İngilizce altyazı görünür; test kırmızıyı gerçekten görüyor.
    below: style('below') + subtitle(SHORT, ENGLISH),
  };
  const red = {};
  for (const [name, events] of Object.entries(scenes)) red[name] = tvShot(events);
  t.diagnostic(JSON.stringify(red));
  assert.ok(red.below > 10000, 'denetim sahnesinde İngilizce altyazı görünmeli: ' + JSON.stringify(red));
  assert.equal(red.short, 0, JSON.stringify(red));
  assert.equal(red.medium, 0, JSON.stringify(red));
  assert.equal(red.noBox, 0, JSON.stringify(red));
});

// X'te bildirildi (MertTurna19, TV): "Altyazının üstünü örtsün"de Türkçe zeminsiz/ince çiziliyor, İngilizce satır altından
// görünüyordu. Örtü "Zemin koyuluğu"nu izliyordu (#225); varsayılan %72'de ve kaydırıcı düşükken yarı saydamdı. Örtü her
// koyulukta (ve lacivert gibi renkli zeminde) tam opak olmalı; "Altında" (denetim) koyuluğu aynen kullanır.
test('TV: örtü her zemin koyuluğunda tam opak, İngilizce altyazı hiç görünmez (MertTurna19)', { skip }, (t) => {
  const subtitle = (text, box) => `__send('subtitle', ${JSON.stringify({ text, duration: 8000, box })});`;
  const red = {};
  for (const background of [1, 30, 72]) {
    const style = Object.assign(tvStyle('cover', 46, background), { backgroundColor: '#0E1A30' });
    red['cover' + background] = tvShot(`__send('style', ${JSON.stringify(style)});` + subtitle(SHORT, ENGLISH));
    red['medium' + background] = tvShot(`__send('style', ${JSON.stringify(style)});` + subtitle(MEDIUM, ENGLISH));
  }
  red.below = tvShot(`__send('style', ${JSON.stringify(tvStyle('below', 46, 30))});` + subtitle(SHORT, ENGLISH));
  t.diagnostic(JSON.stringify(red));
  assert.ok(red.below > 10000, 'denetim sahnesinde İngilizce altyazı görünmeli: ' + JSON.stringify(red));
  for (const [name, count] of Object.entries(red)) if (name !== 'below') assert.equal(count, 0, name + ': ' + JSON.stringify(red));
});

// Yeri hiç gelmeyen satır (telefondaki "Test" yazısı, PS5 ana ekranı): "Örtsün"de yazının kendi zemini de tam opak;
// başka yerleşimde koyuluk aynen geçerli.
test('TV: "Örtsün"de yeri bilinmeyen test yazısının zemini tam opak, başka yerleşimde koyuluk geçerli', { skip }, () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-cover-test-text-'));
  try {
    const events = `var out = {};
      function bg() { return getComputedStyle(document.getElementById('subtitle-text')).backgroundColor; }
      __send('style', ${JSON.stringify(tvStyle('cover', 46, 30))});
      __send('subtitle', ${JSON.stringify({ text: SHORT, duration: 8000 })}); out.cover = bg();
      out.thin = document.body.className.indexOf('thin-bg') >= 0;
      __send('style', ${JSON.stringify(tvStyle('fixed', 46, 30))});
      __send('subtitle', ${JSON.stringify({ text: MEDIUM, duration: 8000 })}); out.fixed = bg();
      var pre = document.createElement('pre'); pre.id = 'result';
      pre.textContent = btoa(JSON.stringify(out)); document.body.appendChild(pre);`;
    const m = result(run(['--virtual-time-budget=31000', '--dump-dom', tvPage(temp, events)], temp));
    assert.equal(m.cover, 'rgb(0, 0, 0)', JSON.stringify(m));
    assert.equal(m.thin, false, JSON.stringify(m));
    assert.equal(m.fixed, 'rgba(0, 0, 0, 0.3)', JSON.stringify(m));
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
});

// X (beta.105): "Zeminsiz" seçen kullanıcı "Örtsün"de (varsayılan yerleşim) gri/siyah kutu görüyordu; #1378 örtüyü koyuluk
// 0'da da tam opak yapmıştı. "Zeminsiz" her yerleşimde zeminsiz: örtü çizilmez, yazının kendi zemini saydam, kontur eklenir.
test('TV: "Zeminsiz"de "Örtsün" kutu çizmez, yazı konturlu', { skip }, (t) => {
  const subtitle = (text, box) => `__send('subtitle', ${JSON.stringify({ text, duration: 8000, box })});`;
  const style = Object.assign(tvStyle('cover', 46, 0), { backgroundColor: '#2B2D33' });
  const red = tvShot(`__send('style', ${JSON.stringify(style)});` + subtitle(SHORT, ENGLISH));
  const below = tvShot(`__send('style', ${JSON.stringify(tvStyle('below', 46, 0))});` + subtitle(SHORT, ENGLISH));
  t.diagnostic(JSON.stringify({ red, below }));
  // Örtü yokken İngilizce (kırmızı) görünür; yalnız Türkçe yazının harfleri bir kısmını kapatır.
  assert.ok(red > below * 0.5, 'zeminsizde örtü çizilmemeli: ' + JSON.stringify({ red, below }));
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-cover-clear-'));
  try {
    const events = `var out = {};
      function bg(id) { return getComputedStyle(document.getElementById(id)).backgroundColor; }
      __send('style', ${JSON.stringify(style)});
      __send('subtitle', ${JSON.stringify({ text: SHORT, duration: 8000, box: ENGLISH })});
      out.cover = bg('subtitle-cover'); out.text = bg('subtitle-text');
      __send('subtitle', ${JSON.stringify({ text: MEDIUM, duration: 8000 })}); out.noBox = bg('subtitle-text');
      out.thin = document.body.className.indexOf('thin-bg') >= 0;
      var pre = document.createElement('pre'); pre.id = 'result';
      pre.textContent = btoa(JSON.stringify(out)); document.body.appendChild(pre);`;
    const m = result(run(['--virtual-time-budget=31000', '--dump-dom', tvPage(temp, events)], temp));
    assert.equal(m.cover, 'rgba(0, 0, 0, 0)', JSON.stringify(m));
    assert.equal(m.text, 'rgba(0, 0, 0, 0)', JSON.stringify(m));
    assert.equal(m.noBox, 'rgba(0, 0, 0, 0)', JSON.stringify(m));
    assert.equal(m.thin, true, JSON.stringify(m));
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
});

// X (beta.105, @2zzvlrr): "Örtsün" kullanmayan, zemini "Zeminsiz" olan kullanıcı TV'de altyazının arkasında koyu zemin görüyordu.
// "Altında", "Üstünde", "Sabit" ve bantta koyuluk 0 ile hiçbir altyazı kutusu (güncel ve önceki satırlar) zemin çizmez.
test('TV: "Zeminsiz"de her yerleşimde altyazı kutuları saydam', { skip }, () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-clear-all-'));
  try {
    const ids = ['subtitle', 'subtitle-text', 'subtitle-prev', 'subtitle-prev-text', 'subtitle-prev2', 'subtitle-prev2-text'];
    const scenes = [];
    for (const placement of ['below', 'above', 'fixed', 'cover']) {
      for (const shape of ['box', 'band']) {
        scenes.push({ name: placement + '-' + shape, style: Object.assign(tvStyle(placement, 46, 0),
          { backgroundShape: shape, backgroundColor: '#2B2D33', stackPrevious: true }) });
      }
    }
    const events = `var out = {};
      function bgs() { var r = {}; ${JSON.stringify(ids)}.forEach(function (id) {
        var el = document.getElementById(id); if (el) r[id] = getComputedStyle(el).backgroundColor; }); return r; }
      ${scenes.map((scene) => `__send('style', ${JSON.stringify(scene.style)});
      __send('subtitle', ${JSON.stringify({ text: 'Lucia: ' + SHORT, duration: 8000, box: ENGLISH })});
      __send('subtitle', ${JSON.stringify({ text: 'Jason: ' + MEDIUM, duration: 8000, box: ENGLISH })});
      __send('subtitle', ${JSON.stringify({ text: SHORT, duration: 8000 })});
      out[${JSON.stringify(scene.name)}] = bgs();`).join('\n')}
      var pre = document.createElement('pre'); pre.id = 'result';
      pre.textContent = btoa(JSON.stringify(out)); document.body.appendChild(pre);`;
    const m = result(run(['--virtual-time-budget=31000', '--dump-dom', tvPage(temp, events)], temp));
    for (const [name, colors] of Object.entries(m)) {
      for (const [id, color] of Object.entries(colors)) {
        assert.ok(/rgba\(\d+, \d+, \d+, 0\)|transparent/.test(color), name + ' ' + id + ': ' + color + ' ' + JSON.stringify(m));
      }
    }
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
});

// #1613: "Köşe: Köşeli" (style.corners = 'square') altyazı kutusunu, önceki satırları, örtüyü ve bizim çizdiğimiz ekran yazısı
// ve ek alan kutularını düz dikdörtgen çizer. GTA 6 telefonunun balonu oyunun şeklini taklit eder, yuvarlak kalır. Alanı
// göndermeyen eski bilgisayar ve "round" yuvarlak.
test('TV: Köşeli seçilince altyazı, örtü ve ekran yazısı kutuları köşesiz; telefon balonu yuvarlak', { skip }, () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-corners-'));
  try {
    const screenItem = { text: 'Görevi tamamla', box: { left: .1, top: .05, right: .4, bottom: .09 }, line: .03 };
    const phone = { text: 'Neredesin?', box: { left: .62, top: .4, right: .76, bottom: .44 }, line: .025,
      surface: { background: '#2575A4', foreground: '#FFFFFF' } };
    const scene = (corners) => `__send('style', ${JSON.stringify(Object.assign(tvStyle('cover'), { stackPrevious: true },
      corners ? { corners } : {}))});
      __send('subtitle', ${JSON.stringify({ text: 'Lucia: ' + SHORT, duration: 8000, box: ENGLISH })});
      __send('subtitle', ${JSON.stringify({ text: 'Jason: ' + MEDIUM, duration: 8000, box: ENGLISH })});
      __send('screen', ${JSON.stringify({ items: [screenItem], duration: 20000 })});
      __send('region', ${JSON.stringify({ id: 'q', text: 'Demirciyi bul', box: { left: .7, top: .05, right: .95, bottom: .09 } })});
      __send('region', ${JSON.stringify({ id: 'game-phone', text: 'Neredesin?', box: phone.box, blocks: [phone] })});`;
    const events = `var out = {};
      function radius(selector) { var el = document.querySelector(selector);
        return el ? getComputedStyle(el).borderTopLeftRadius : 'yok'; }
      function measure() { return { text: radius('#subtitle-text'), prev: radius('#subtitle-prev-text'),
        cover: radius('#subtitle-cover'), screen: radius('#screen .item'), region: radius('#regions .region'),
        phone: radius('#regions .region-blocks .item.phone'), square: document.body.className.indexOf('square') >= 0 }; }
      ${scene(null)} out.old = measure();
      ${scene('square')} out.square = measure();
      ${scene('round')} out.round = measure();
      var pre = document.createElement('pre'); pre.id = 'result';
      pre.textContent = btoa(JSON.stringify(out)); document.body.appendChild(pre);`;
    const m = result(run(['--virtual-time-budget=31000', '--dump-dom', tvPage(temp, events)], temp));
    const detail = JSON.stringify(m);
    for (const key of ['text', 'prev', 'cover', 'screen', 'region']) {
      assert.notEqual(m.old[key], 'yok', key + ' ' + detail);
      assert.notEqual(m.old[key], '0px', key + ' ' + detail);
      assert.equal(m.square[key], '0px', key + ' ' + detail);
      assert.equal(m.round[key], m.old[key], key + ' ' + detail);
    }
    assert.equal(m.square.square, true, detail);
    assert.equal(m.round.square, false, detail);
    assert.notEqual(m.square.phone, 'yok', detail);
    assert.notEqual(m.square.phone, '0px', 'telefon balonu oyunun şeklini korumalı: ' + detail);
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
});

test('TV: örtüde yazı boyu sabit, uzun satırda da küçülmez', { skip }, () => {
  const fonts = tvFonts();
  // Seçilen boy 46: 3 satıra sığmayan satır da 46 (daha çok satıra bölünür); boy ayarı değişince yeni boy.
  assert.deepEqual(fonts, [46, 46, 46, 46, 46, 52], JSON.stringify(fonts));
});

test('OBS: kısa çeviri iki satırlık İngilizce altyazıyı tamamen örter (ekran görüntüsünde kırmızı yok)', { skip }, (t) => {
  const style = (placement) => `fire('style', ${JSON.stringify(obsStyle(placement))});`;
  const red = {
    short: obsRun(style('cover') + obsSend(SHORT, ENGLISH), 'shot'),
    medium: obsRun(style('cover') + obsSend(MEDIUM, ENGLISH), 'shot'),
    noBox: obsRun(style('cover') + obsSend(SHORT, ENGLISH) + obsSend(MEDIUM), 'shot'),
    below: obsRun(style('below') + obsSend(SHORT, ENGLISH), 'shot'),
  };
  t.diagnostic(JSON.stringify(red));
  assert.ok(red.below > 10000, 'denetim sahnesinde İngilizce altyazı görünmeli: ' + JSON.stringify(red));
  assert.equal(red.short, 0, JSON.stringify(red));
  assert.equal(red.medium, 0, JSON.stringify(red));
  assert.equal(red.noBox, 0, JSON.stringify(red));
});

test('OBS: örtü her zemin koyuluğunda tam opak, İngilizce altyazı hiç görünmez (MertTurna19)', { skip }, (t) => {
  const red = {};
  for (const background of [1, 30, 72]) {
    const style = `fire('style', ${JSON.stringify(Object.assign(obsStyle('cover', 48, background), { backgroundColor: '#0E1A30' }))});`;
    red['cover' + background] = obsRun(style + obsSend(SHORT, ENGLISH), 'shot');
  }
  red.below = obsRun(`fire('style', ${JSON.stringify(obsStyle('below', 48, 30))});` + obsSend(SHORT, ENGLISH), 'shot');
  t.diagnostic(JSON.stringify(red));
  assert.ok(red.below > 10000, 'denetim sahnesinde İngilizce altyazı görünmeli: ' + JSON.stringify(red));
  for (const [name, count] of Object.entries(red)) if (name !== 'below') assert.equal(count, 0, name + ': ' + JSON.stringify(red));
});

test('OBS: "Zeminsiz"de "Örtsün" kutu çizmez (X, beta.105)', { skip }, (t) => {
  const style = `fire('style', ${JSON.stringify(Object.assign(obsStyle('cover', 48, 0), { backgroundColor: '#2B2D33' }))});`;
  const red = obsRun(style + obsSend(SHORT, ENGLISH), 'shot');
  const noBox = obsRun(style + obsSend(SHORT, ENGLISH) + obsSend(MEDIUM), 'shot');
  const below = obsRun(`fire('style', ${JSON.stringify(obsStyle('below', 48, 0))});` + obsSend(SHORT, ENGLISH), 'shot');
  t.diagnostic(JSON.stringify({ red, noBox, below }));
  assert.ok(red > below * 0.5, 'zeminsizde örtü çizilmemeli: ' + JSON.stringify({ red, noBox, below }));
  assert.ok(noBox > below * 0.5, 'zeminsizde örtü çizilmemeli: ' + JSON.stringify({ red, noBox, below }));
});

test('OBS: örtüde yazı boyu sabit, uzun satırda da küçülmez', { skip }, () => {
  const style = (size) => `fire('style', ${JSON.stringify(obsStyle('cover', size))});`;
  const fonts = obsRun(style() + obsSend(SHORT, ENGLISH) + obsSend(MEDIUM, ENGLISH) + obsSend(LONG, ENGLISH) +
    obsSend(SHORT, ENGLISH) + obsSend(MEDIUM) + style(54) + obsSend(SHORT, ENGLISH));
  // Seçilen boy 48 (1080p'de piksel): 3 satıra sığmayan satır da 48; boy ayarı değişince yeni boy.
  assert.deepEqual(fonts, [48, 48, 48, 48, 48, 54], JSON.stringify(fonts));
});

// X'te bildirildi (beta.89, TCL Android TV): "Üstünde" seçiliyken Türkçe satır İngilizce satırın üstüne biniyordu. Yeri
// gelmeyen satır sabit yüksekliğe (alttan %7) iniyor, alttaki İngilizce altyazıyı örtüyordu; katmanda (Android TV) büyütülmüş
// kutu TV resmi büyütmeyince İngilizce satırın içine düşüyordu. "Üstünde"de İngilizce altyazı (kırmızı) hiç örtülmemeli.
test('TV: "Üstünde" çeviri İngilizce altyazının üstünde ayrı durur (çakışma yok)', { skip }, (t) => {
  const style = (placement) => `__send('style', ${JSON.stringify(tvStyle(placement))});`;
  const subtitle = (text, box) => `__send('subtitle', ${JSON.stringify({ text, duration: 8000, box })});`;
  const overlay = 'document.body.className += " overlay";';
  const red = {
    below: tvShot(style('below') + subtitle(SHORT, ENGLISH)),
    above: tvShot(style('above') + subtitle(MEDIUM, ENGLISH)),
    // Yeri gelmeyen satır son bilinen yerin üstünde kalır.
    noBox: tvShot(style('above') + subtitle(SHORT, ENGLISH) + subtitle(MEDIUM)),
    overlay: tvShot(overlay + style('above') + subtitle(MEDIUM, ENGLISH)),
    long: tvShot(style('above') + subtitle(LONG, ENGLISH)),
  };
  t.diagnostic(JSON.stringify(red));
  assert.ok(red.below > 10000, 'denetim sahnesinde İngilizce altyazı görünmeli: ' + JSON.stringify(red));
  for (const name of ['above', 'noBox', 'overlay', 'long']) assert.equal(red[name], red.below, name + ': ' + JSON.stringify(red));
});

// "Üstünde": çevirinin kutusu (zemini) ile İngilizce satırın üst kenarı arasında boşluk kalır. beta.88'de 1080'de ~12 piksel
// (ekranın %1,2'si) idi; zemin İngilizce yazıya değiyormuş gibi görünüyordu (X, beta.90). Şimdi en az iki katı, çakışma yok.
test('TV: "Üstünde" çevirinin zemini ile İngilizce satır arasında boşluk var (beta.88 boşluğunun en az iki katı)', { skip }, () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-above-gap-'));
  try {
    const events = `__send('style', ${JSON.stringify(tvStyle('above'))});
      __send('subtitle', ${JSON.stringify({ text: MEDIUM, duration: 8000, box: ENGLISH })});
      var r = document.getElementById('subtitle-text').getBoundingClientRect();
      var pre = document.createElement('pre'); pre.id = 'result';
      pre.textContent = btoa(JSON.stringify({ bottom: r.bottom, height: innerHeight }));
      document.body.appendChild(pre);`;
    const m = result(run(['--virtual-time-budget=31000', '--dump-dom', tvPage(temp, events)], temp));
    const gap = ENGLISH.top * m.height - m.bottom;
    const beta88 = m.height * 0.012;
    assert.ok(gap >= 2 * beta88 - 1, 'boşluk ' + gap + ' px, beta.88: ' + beta88 + ' px');
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
});

// "Örtsün" + "Yazı kadar": 3 satıra sığmayan uzun çeviri de seçilen boyda, daha çok satıra bölünür ve İngilizceyi örter.
test('TV: örtüde uzun çeviri küçülmeden bölünür, İngilizce altyazı yine görünmez', { skip }, () => {
  const red = tvShot(`__send('style', ${JSON.stringify(tvStyle('cover'))});` +
    `__send('subtitle', ${JSON.stringify({ text: LONG, duration: 8000, box: ENGLISH })});`);
  assert.equal(red, 0);
});

// Kullanıcı bildirimi (Android TV, GTA 6): "Altyazının üstünü örtsün"de kutu İngilizce altyazının altına iniyor, altındaki
// görev satırının ("Follow Jason", "Leave the area") bir kısmını örtüyordu. Çeviri İngilizce satırın ortasına konuyor, 0.24em
// iç boşluk ve 1.25 satır yüksekliğiyle ~80 piksel tutan kutu 47 piksellik satırdan iki yana taşıyordu; örtüye her yana
// %1,2 (katmanda %2,2) pay ekleniyordu. Gerçek GTA 6 karesindeki yerler (testdata/frames: gta6-01, gta6-20).
const GTA_LINE = { left: 0.303, top: 0.88, right: 0.697, bottom: 0.924 };
const GTA_OBJECTIVE = { left: 0.44, top: 0.941, right: 0.56, bottom: 0.979 };
const GTA_SHORT = 'Lucia: Bir bardak buzlu su daha alabilir miyim lütfen?';
const GTA_LONG = GTA_SHORT + ' Bugün çok sıcak, hiç dayanamıyorum artık.';

test('TV: örtü görev satırına inmez; sığmayan çeviriyle yalnız yukarı büyür (1080 ve 4K)', { skip }, (t) => {
  const scene = { english: GTA_LINE, objective: GTA_OBJECTIVE };
  const show = (font, text, tight) => `__send('style', ${JSON.stringify(Object.assign(tvStyle('cover', font), tight ? { tightCover: true } : {}))});` +
    `__send('subtitle', ${JSON.stringify({ text, duration: 8000, box: GTA_LINE })});`;
  // Denetim: altyazı yokken görev satırının tamamı görünür, İngilizce satır da.
  const bare = tvColors(`__send('style', ${JSON.stringify(tvStyle('cover'))});`, scene);
  const bare4k = tvColors(`__send('style', ${JSON.stringify(tvStyle('cover'))});`, Object.assign({ ratio: 2 }, scene));
  const shots = {
    // En küçük konuşma boyu (20 istenir, sayfa yüksekliğinin %2,2'sine, 24 piksele çıkar).
    min: tvColors(show(20, GTA_SHORT), scene),
    normal: tvColors(show(46, GTA_SHORT), scene),
    big: tvColors(show(52, GTA_SHORT), scene),
    twoLines: tvColors(show(46, GTA_LONG), scene),
    tightMin: tvColors(show(20, GTA_SHORT, true), scene),
    tightTwoLines: tvColors(show(46, GTA_LONG, true), scene),
  };
  const shots4k = { normal: tvColors(show(46, GTA_SHORT), Object.assign({ ratio: 2 }, scene)),
    twoLines: tvColors(show(46, GTA_LONG), Object.assign({ ratio: 2 }, scene)) };
  t.diagnostic(JSON.stringify({ bare, bare4k, shots, shots4k }));
  assert.ok(bare.red > 10000 && bare.green > 5000, 'denetim: ' + JSON.stringify(bare));
  for (const [name, shot] of Object.entries(shots)) {
    assert.equal(shot.red, 0, name + ': İngilizce görünüyor ' + JSON.stringify(shot));
    assert.equal(shot.green, bare.green, name + ': görev satırı örtüldü ' + JSON.stringify(shot));
  }
  for (const [name, shot] of Object.entries(shots4k)) {
    assert.equal(shot.red, 0, '4K ' + name + ': İngilizce görünüyor ' + JSON.stringify(shot));
    assert.equal(shot.green, bare4k.green, '4K ' + name + ': görev satırı örtüldü ' + JSON.stringify(shot));
  }
});

test('TV: en küçük boyda örtü İngilizce satırın kutusundan (ve küçük payından) büyük değil', { skip }, () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-cover-tight-'));
  try {
    const rect = `(function () { var r = document.getElementById('subtitle-cover').getBoundingClientRect();
      return { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: innerWidth, height: innerHeight }; })()`;
    const send = (font, text) => `__send('style', ${JSON.stringify(tvStyle('cover', font))});
      __send('subtitle', ${JSON.stringify({ text, duration: 8000, box: GTA_LINE })});`;
    const events = `var out = {};
      ${send(20, GTA_SHORT)} out.min = ${rect};
      ${send(46, GTA_LONG)} out.grown = ${rect};
      var pre = document.createElement('pre'); pre.id = 'result';
      pre.textContent = btoa(JSON.stringify(out)); document.body.appendChild(pre);`;
    const m = result(run(['--virtual-time-budget=31000', '--dump-dom', tvPage(temp, events, { english: GTA_LINE })], temp));
    const { width, height } = m.min;
    // Pay: üstte yüksekliğin %1'i, altta %0,8'i, yanlarda genişliğin %1,2'si (app.js COVER_PAD_*); yuvarlama için 1 piksel.
    const padTop = 0.01 * height + 1, padY = 0.008 * height + 1, padX = 0.012 * width + 1;
    const line = { left: GTA_LINE.left * width, top: GTA_LINE.top * height, right: GTA_LINE.right * width, bottom: GTA_LINE.bottom * height };
    assert.ok(m.min.top >= line.top - padTop && m.min.bottom <= line.bottom + padY, 'dikey: ' + JSON.stringify({ line, cover: m.min }));
    assert.ok(m.min.left >= line.left - padX && m.min.right <= line.right + padX, 'yatay: ' + JSON.stringify({ line, cover: m.min }));
    // İki satırlık çeviri: alt kenar yerinde kalır, örtü yukarı büyür.
    assert.ok(m.grown.bottom <= line.bottom + padY, 'alt kenar: ' + JSON.stringify({ line, cover: m.grown }));
    assert.ok(m.grown.top < line.top - padTop, 'yukarı büyümeli: ' + JSON.stringify({ line, cover: m.grown }));
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
});

// Sinan Bey (TV 0.9.144): "Örtsün"de görünen kutu Türkçeye yapışıktı; #1720 örtüde yazının iç boşluğunu kaldırmış, satır
// yüksekliğini 1.0 yapmıştı, üstteki önceki satırlar ise olağan boşluğunu koruyordu. Varsayılan: örtüde de olağan boşluk
// (0.24em 0.5em, satır 1.25); kutu büyürse yalnız yukarı, alt kenar İngilizce satırın (ve küçük payının) altına inmez.
// "Sıkı örtü" (style.tightCover) eski sıkı görünüm: dikey boşluk yok, yanlarda 0.3em, satır 1.0.
test('TV: örtüde yazının çevresinde olağan iç boşluk var, alt kenar inmez; "Sıkı örtü" boşluksuz', { skip }, () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-cover-pad-'));
  try {
    const measure = `(function () {
      var text = document.getElementById('subtitle-text'), cover = document.getElementById('subtitle-cover');
      var cs = getComputedStyle(text), t = text.getBoundingClientRect(), c = cover.getBoundingClientRect();
      var range = document.createRange(); range.selectNodeContents(text); var g = range.getBoundingClientRect();
      return { padTop: parseFloat(cs.paddingTop), padLeft: parseFloat(cs.paddingLeft), lineHeight: parseFloat(cs.lineHeight),
        font: parseFloat(cs.fontSize), text: { top: t.top, bottom: t.bottom, left: t.left, right: t.right },
        glyphs: { top: g.top, bottom: g.bottom, left: g.left, right: g.right },
        cover: { top: c.top, bottom: c.bottom, left: c.left, right: c.right }, height: innerHeight, width: innerWidth };
    })()`;
    const send = (font, text, extra) => `__send('style', ${JSON.stringify(Object.assign(tvStyle('cover', font), extra || {}))});
      __send('subtitle', ${JSON.stringify({ text, duration: 8000, box: GTA_LINE })});`;
    const events = `var out = {};
      ${send(46, GTA_SHORT)} out.normal = ${measure};
      ${send(46, GTA_LONG)} out.twoLines = ${measure};
      ${send(20, GTA_SHORT)} out.min = ${measure};
      ${send(46, GTA_SHORT, { tightCover: true })} out.tight = ${measure};
      ${send(46, GTA_SHORT, { tightCover: false })} out.back = ${measure};
      var pre = document.createElement('pre'); pre.id = 'result';
      pre.textContent = btoa(JSON.stringify(out)); document.body.appendChild(pre);`;
    const m = result(run(['--virtual-time-budget=31000', '--dump-dom', tvPage(temp, events, { english: GTA_LINE })], temp));
    const info = JSON.stringify(m);
    const bottomLimit = (x) => GTA_LINE.bottom * x.height + 0.003 * x.height + 1;
    for (const name of ['normal', 'twoLines', 'min', 'back']) {
      const x = m[name];
      assert.ok(Math.abs(x.padTop - 0.24 * x.font) < 0.6 && Math.abs(x.padLeft - 0.5 * x.font) < 0.6, name + ' iç boşluk: ' + info);
      assert.ok(Math.abs(x.lineHeight - 1.25 * x.font) < 0.6, name + ' satır yüksekliği: ' + info);
      // Görünen kutu (örtü) yazının kutusunu (iç boşluk dahil) kaplar: yazı kenara değmez.
      assert.ok(x.cover.top <= x.text.top + 1 && x.cover.bottom >= x.text.bottom - 1, name + ' örtü yazıyı kaplamalı: ' + info);
      assert.ok(x.cover.bottom <= bottomLimit(x), name + ' alt kenar indi: ' + info);
      assert.ok(x.cover.top <= GTA_LINE.top * x.height, name + ' İngilizce satırın üstü açık: ' + info);
    }
    // Yazı örtüye sığmayınca kutu yalnız yukarı büyür: alt kenar yerinde.
    assert.ok(m.twoLines.cover.top < m.normal.cover.top - 20, 'iki satır yukarı büyümeli: ' + info);
    assert.ok(Math.abs(m.twoLines.cover.bottom - m.normal.cover.bottom) <= 1, 'alt kenar oynadı: ' + info);
    // Varsayılanda harflerin üstünde ve altında en az 0.2em zemin kalır.
    assert.ok(m.normal.glyphs.top - m.normal.cover.top >= 0.2 * m.normal.font, 'üstte boşluk yok: ' + info);
    assert.ok(m.normal.cover.bottom - m.normal.glyphs.bottom >= 0.2 * m.normal.font, 'altta boşluk yok: ' + info);
    // "Sıkı örtü": boşluksuz, satır 1.0, kutu İngilizce satıra oturur.
    assert.ok(m.tight.padTop === 0 && Math.abs(m.tight.padLeft - 0.3 * m.tight.font) < 0.6, 'sıkı iç boşluk: ' + info);
    assert.ok(Math.abs(m.tight.lineHeight - m.tight.font) < 0.6, 'sıkı satır yüksekliği: ' + info);
    assert.ok(m.tight.cover.bottom <= bottomLimit(m.tight), 'sıkı alt kenar: ' + info);
    assert.ok(m.tight.cover.bottom - m.tight.cover.top < m.normal.cover.bottom - m.normal.cover.top, 'sıkı kutu küçük olmalı: ' + info);
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
});

// TV'de kayıt (GTA 6, Android TV katmanı): bilgisayar ekrandaki satırı yeniden okuyup aynı çeviriyi "replace" ile gönderiyor;
// okumaya bir kırıntı karışınca ("But you know what? Since I like you, ne") kutu 0,894-0,918'den 0,823-0,922'ye çıkıyor,
// örtü ~1 sn 57 pikselden 139-156 piksele büyüyüp görev satırına iniyordu. Aynı çeviride örtü büyümez; küçülebilir.
// Çeviri değişirse (yeni satır) yeni kutu her zaman geçerlidir.
test('TV: aynı çeviriyle gelen yeniden okuma (replace ile ya da işaretsiz) örtüyü büyütmez, yeni satır büyütür', { skip }, () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-cover-reread-'));
  try {
    const line = { left: 0.336, top: 0.894, right: 0.664, bottom: 0.918 };
    const noisy = { left: 0.316, top: 0.8226, right: 0.684, bottom: 0.9222 };
    const tight = { left: 0.34, top: 0.896, right: 0.66, bottom: 0.917 };
    const text = 'Ama biliyor musun? Seni sevdiğimden,';
    const rect = `(function () { var r = document.getElementById('subtitle-cover').getBoundingClientRect();
      return { top: r.top, bottom: r.bottom, left: r.left, right: r.right }; })()`;
    const send = (data) => `__send('subtitle', ${JSON.stringify(Object.assign({ duration: 8000 }, data))});`;
    const events = `var out = {};
      __send('style', ${JSON.stringify(tvStyle('cover', 20))});
      ${send({ text, box: line })} out.first = ${rect};
      ${send({ text, box: noisy, replace: true })} out.reread = ${rect};
      ${send({ text, box: tight, replace: true })} out.shrunk = ${rect};
      ${send({ text, box: noisy })} out.plainReread = ${rect};
      ${send({ text: 'Başka bir satır.', box: noisy })} out.next = ${rect};
      document.body.className += ' overlay';
      ${send({ text, box: line })} out.overlayFirst = ${rect};
      ${send({ text, box: noisy, replace: true })} out.overlayReread = ${rect};
      var pre = document.createElement('pre'); pre.id = 'result';
      pre.textContent = btoa(JSON.stringify(out)); document.body.appendChild(pre);`;
    const m = result(run(['--virtual-time-budget=31000', '--dump-dom', tvPage(temp, events, { english: line })], temp));
    assert.deepEqual(m.reread, m.first, 'kırıntılı yeniden okuma örtüyü büyüttü: ' + JSON.stringify(m));
    assert.deepEqual(m.overlayReread, m.overlayFirst, 'katmanda kırıntılı yeniden okuma örtüyü büyüttü: ' + JSON.stringify(m));
    // Aynı çeviri "replace" işareti olmadan (yeni satır diye) gelse de örtü büyümez ("...a ghost. the day. He's like").
    assert.deepEqual(m.plainReread, m.shrunk, 'işaretsiz yeniden okuma örtüyü büyüttü: ' + JSON.stringify(m));
    assert.ok(m.shrunk.bottom - m.shrunk.top <= m.first.bottom - m.first.top, 'küçülmeli: ' + JSON.stringify(m));
    assert.ok(m.next.top < m.first.top - 50, 'yeni satırın büyük kutusu örtülmeli: ' + JSON.stringify(m));
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
});

// Ayarlar › "TV görüntüyü büyütüyor mu": "TV'de test et" (zoom-test) örtüyü saydam yapıp satırın iki olası yerini çerçeveler;
// seçilen değer (style.overlayZoom) katmanda örtüyü tek yere indirir.
test('TV: büyütme denemesi iki çerçeve çizer ve süresi bitince kalkar; "büyütmüyor" seçilince katmanda örtü satır boyunda', { skip }, () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-zoom-test-'));
  try {
    const line = { left: 0.36, top: 0.88, right: 0.64, bottom: 0.903 };
    const rect = (id) => `(function () { var el = document.getElementById('${id}'); if (!el || el.style.display === 'none') return null;
      var r = el.getBoundingClientRect(); return { top: r.top, bottom: r.bottom, left: r.left, right: r.right,
      opacity: getComputedStyle(el).opacity }; })()`;
    const send = (style) => `__send('style', ${JSON.stringify(Object.assign(tvStyle('cover', 20), style))});
      __send('subtitle', ${JSON.stringify({ text: 'Kısa.', duration: 60000, box: line })});`;
    const events = `var out = { h: document.documentElement.clientHeight, w: document.documentElement.clientWidth };
      document.body.className += ' overlay';
      ${send({})} out.auto = ${rect('subtitle-cover')};
      __send('zoom-test', { duration: 5000 });
      out.raw = ${rect('zoom-test-raw')}; out.zoomed = ${rect('zoom-test-zoomed')}; out.testCover = ${rect('subtitle-cover')};
      out.legend = !!document.getElementById('zoom-test-legend');
      ${send({ overlayZoom: 'none', tightCover: true })} out.none = ${rect('subtitle-cover')};
      setTimeout(function () {
        out.after = ${rect('zoom-test-raw')}; out.afterCover = ${rect('subtitle-cover')};
        var pre = document.createElement('pre'); pre.id = 'result';
        pre.textContent = btoa(JSON.stringify(out)); document.body.appendChild(pre);
      }, 5500);`;
    const m = result(run(['--virtual-time-budget=37000', '--dump-dom', tvPage(temp, events, { english: line })], temp));
    const info = JSON.stringify(m);
    const h = m.h, w = m.w;
    // Kırmızı çerçeve karedeki yer, yeşil %5 büyütülmüş yer; deneme sürerken örtü saydam.
    assert.ok(Math.abs(m.raw.top - line.top * h) <= 1 && Math.abs(m.raw.bottom - line.bottom * h) <= 1, info);
    assert.ok(Math.abs(m.zoomed.bottom - (0.5 + (line.bottom - 0.5) * 1.05) * h) <= 1, info);
    assert.equal(m.testCover.opacity, '0', info);
    assert.ok(m.legend, info);
    // Bilinmezken örtü büyütülmüş yere de iner; "büyütmüyor"da (ve "Sıkı örtü"de) yalnız satır ve 3 piksellik pay.
    assert.ok(m.auto.bottom > line.bottom * h + 15, info);
    assert.ok(m.none.bottom <= line.bottom * h + 0.003 * h + 1 && m.none.top >= line.top * h - 0.003 * h - 1, info);
    assert.ok(m.none.left >= line.left * w - 0.006 * w - 1 || m.none.right - m.none.left > (line.right - line.left) * w, info);
    // Süre bitince çerçeveler kalkar, örtü yine opak.
    assert.equal(m.after, null, info);
    assert.equal(m.afterCover.opacity, '1', info);
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
});

// TCL 4K Android TV katmanı, GTA 6 (iki kayıt): 420 yeni satırın 171'inde yeni İngilizce satırın kutusu önceki örtünün
// dışındaydı; örtü çeviri gelene kadar eski kutuda kalıyor, geniş yeni satır yan başına çoğunlukla 40-160 piksel
// görünüyordu. Bilgisayar yeni satırın yerini çeviriyi beklemeden gönderir ("subtitle-box"); örtü eski Türkçeyle birlikte
// yeni satıra büyür (çeviri 500 ms içinde gelmediyse, #1717), görev satırına inmez. Çeviri gelince yeni kutuya oturur.
test('TV: yeni satırın yeri gelince örtü çeviri gecikirse büyür, İngilizce yanlardan görünmez, görev satırı açık', { skip }, (t) => {
  const narrow = { left: 0.42, top: 0.88, right: 0.58, bottom: 0.924 };
  const scene = { english: GTA_LINE, objective: GTA_OBJECTIVE };
  const overlayScene = Object.assign({ ratio: 2 }, scene);
  const style = (extra) => `__send('style', ${JSON.stringify(Object.assign(tvStyle('cover', 20), extra || {}))});`;
  // Bilgisayar görev satırının yerini her altyazıyla gönderir ("keep").
  const old = `__send('subtitle', ${JSON.stringify({ text: 'Tamam.', duration: 8000, box: narrow, keep: GTA_OBJECTIVE })});`;
  const grow = (box) => `__send('subtitle-box', ${JSON.stringify({ box })});`;
  const overlay = 'document.body.className += " overlay";';
  const bare = tvColors(style(), scene);
  const bare4k = tvColors(style(), overlayScene);
  const shots = {
    // Denetim: olay yokken örtü eski (dar) satırda kalır, yeni satır yanlardan görünür.
    waiting: tvColors(style() + old, scene),
    grown: tvColors(style() + old + grow(GTA_LINE), scene),
    // Görev satırına uzanan (yanlış okunmuş) kutu: örtü görev satırına inmez.
    tooTall: tvColors(style() + old + grow({ left: GTA_LINE.left, top: GTA_LINE.top, right: GTA_LINE.right, bottom: 0.97 }), scene),
    // Çeviri gelince yeni kutuya oturur.
    translated: tvColors(style() + old + grow(GTA_LINE) +
      `__send('subtitle', ${JSON.stringify({ text: 'Bir bardak su daha.', duration: 8000, box: GTA_LINE, keep: GTA_OBJECTIVE })});`, scene),
    // Katman (4K, "TV görüntüyü büyütmüyor").
    overlay: tvColors(overlay + style({ overlayZoom: 'none' }) + old + grow(GTA_LINE), overlayScene),
  };
  t.diagnostic(JSON.stringify({ bare, bare4k, shots }));
  assert.ok(bare.red > 10000 && bare.green > 5000, 'denetim: ' + JSON.stringify(bare));
  assert.ok(shots.waiting.red > 1000, 'denetim: eski örtü yeni satırı örtmemeli ' + JSON.stringify(shots.waiting));
  for (const name of ['grown', 'tooTall', 'translated']) {
    assert.equal(shots[name].red, 0, name + ': İngilizce görünüyor ' + JSON.stringify(shots[name]));
    assert.equal(shots[name].green, bare.green, name + ': görev satırı örtüldü ' + JSON.stringify(shots[name]));
  }
  assert.equal(shots.overlay.red, 0, 'katman: İngilizce görünüyor ' + JSON.stringify(shots.overlay));
  assert.equal(shots.overlay.green, bare4k.green, 'katman: görev satırı örtüldü ' + JSON.stringify(shots.overlay));
});

// Olay altyazı yokken, başka yerleşimde ve görev paneli gibi çok parçalı yazıda örtüyü değiştirmez; aynı çeviriyle gelen
// yeniden okuma denetimi (sameLineBox) olaydan sonra da geçerli.
test('TV: yeni satırın yeri yalnız "Örtsün"de gösterilen altyazının örtüsünü büyütür', { skip }, () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-cover-newline-'));
  try {
    const narrow = { left: 0.42, top: 0.88, right: 0.58, bottom: 0.924 };
    const rect = `(function () { var c = document.getElementById('subtitle-cover');
      if (c.className === 'hidden') return null; var r = c.getBoundingClientRect();
      return { top: r.top, bottom: r.bottom, left: r.left, right: r.right }; })()`;
    const box = () => `(function () { var s = document.getElementById('subtitle').getBoundingClientRect();
      return { top: Math.round(s.top), bottom: Math.round(s.bottom) }; })()`;
    const send = (data) => `__send('subtitle', ${JSON.stringify(Object.assign({ duration: 8000 }, data))});`;
    const grow = `__send('subtitle-box', ${JSON.stringify({ box: GTA_LINE })});`;
    // Örtü yeni satıra ancak çeviri 500 ms içinde gelmezse büyür (#1717): adımlar arasında 600 ms beklenir.
    const events = `var out = {};
      var steps = [
        function () { __send('style', ${JSON.stringify(tvStyle('cover', 20))}); ${grow} },
        function () { out.empty = ${rect}; ${send({ text: 'Tamam.', box: narrow })} out.first = ${rect}; ${grow} out.early = ${rect}; },
        function () { out.grown = ${rect}; ${grow} },
        function () { out.again = ${rect}; ${send({ text: 'Tamam.', box: narrow })} out.sameText = ${rect}; },
        // Çeviri 500 ms içinde geldi: araya boş büyümüş örtü girmez, örtü doğrudan yeni satırın kutusuna oturur.
        function () { ${grow} },
        function () { out.quickBefore = ${rect}; },
        function () { ${send({ text: 'Bir bardak su daha.', box: GTA_LINE })} out.quick = ${rect}; },
        function () { out.quickAfter = ${rect};
          __send('style', ${JSON.stringify(tvStyle('above', 20))});
          ${send({ text: 'Başka.', box: narrow })} out.aboveBefore = ${box()}; ${grow} },
        function () { out.aboveAfter = ${box()};
          var pre = document.createElement('pre'); pre.id = 'result';
          pre.textContent = btoa(JSON.stringify(out)); document.body.appendChild(pre); }
      ];
      var delays = [0, 600, 600, 600, 600, 300, 100, 600, 600];
      (function next(i) { if (i < steps.length) setTimeout(function () { steps[i](); next(i + 1); }, delays[i]); })(0);`;
    const m = result(run(['--virtual-time-budget=36000', '--dump-dom', tvPage(temp, events, { english: GTA_LINE })], temp));
    const info = JSON.stringify(m);
    assert.equal(m.empty, null, 'altyazı yokken örtü çizilmemeli: ' + info);
    assert.deepEqual(m.early, m.first, 'örtü yeni satıra hemen büyümemeli (500 ms beklenir): ' + info);
    assert.ok(m.grown.left < m.first.left - 100 && m.grown.right > m.first.right + 100, 'yanlara büyümeli: ' + info);
    assert.ok(Math.abs(m.grown.bottom - m.first.bottom) <= 1, 'alt kenar yerinde: ' + info);
    assert.deepEqual(m.again, m.grown, 'aynı kutu yeniden gelince değişmemeli: ' + info);
    // Yeni satırın çevirisi eskisiyle aynı çıktı: örtü yeni satırın kutusuna oturur.
    assert.deepEqual(m.sameText, m.first, 'aynı çeviri yeni kutuya oturmalı: ' + info);
    assert.deepEqual(m.quickBefore, m.first, 'çeviri beklenirken 300. ms\'de örtü büyümemeli: ' + info);
    assert.ok(m.quick.left < m.first.left - 100, 'çeviri yeni kutuya oturmalı: ' + info);
    assert.deepEqual(m.quickAfter, m.quick, 'çeviriden sonra bekleyen büyüme çalışmamalı: ' + info);
    assert.deepEqual(m.aboveAfter, m.aboveBefore, '"Üstünde" yerleşimi değişmemeli: ' + info);
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
});
