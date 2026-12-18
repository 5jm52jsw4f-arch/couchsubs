// SPDX-License-Identifier: AGPL-3.0-only
// OBS katmanının (core/Sources/CouchSubsCore/Resources/obs-overlay.html) gerçek Chromium yerleşimi.
// node --test scripts/obs-overlay.test.js — tarayıcı yolu: COUCHSUBS_TEST_BROWSER; ağ ve uygulama bağlantısı yok
// (EventSource sahte, olaylar test içinden verilir).
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { pathToFileURL } = require('node:url');
const overlay = path.join(__dirname, '..', 'core', 'Sources', 'CouchSubsCore', 'Resources', 'obs-overlay.html');
const browser = [process.env.COUCHSUBS_TEST_BROWSER, process.env.CHROME_BIN,
  'C:/Program Files/Google/Chrome/Application/chrome.exe',
  'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
  '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser',
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'].find(p => p && fs.existsSync(p));

// İki satıra bölünen (satır başına ~42 karakter) uzun çeviri; uygulamanın kendi penceresinde de iki satırdır.
const LONG = 'Bu bölgedeki bütün gizli belgeleri bulmadan güvenli bölgeye kesinlikle geri dönme.';
const box = (center, top = .85) => ({ left: center - .2, top, right: center + .2, bottom: top + .04 });
const cases = {
  fixed: { text: LONG },
  coverCenter: { text: LONG, box: box(.5) },
  coverRight: { text: LONG, box: box(.75) },
  above: { text: LONG, box: box(.5), placement: 'above' },
  coverBand: { text: LONG, box: box(.5), band: true },
  // Canlı yayında görüldü: İngilizce satır geniş (ekranın %60'ı), çeviri 42 karakterle iki dar satıra bölününce kutu
  // yazıdan her yanda ~%20 genişti. Örtüde de kutu yazıya oturmalı (çeviri örtü genişliğinde tek satır).
  // Metin her yazı tipinde (Linux'taki geniş yazı tiplerinde de) tek satıra sığacak uzunlukta.
  coverFit: { text: 'Yerel bağımlılar katalitik konvertör bulabilir.',
    box: { left: .2, top: .85, right: .8, bottom: .89 }, fit: true },
  fixedFit: { text: 'Yerel bağımlılar ona katalitik konvertörü eksik bir araba bulabilirler.', placement: 'fixed', fit: true },
};

function render(width, height) {
  const source = fs.readFileSync(overlay, 'utf8');
  // Sahte EventSource: katman bağlanınca dinleyiciler kaydedilir, test olayları kendisi verir.
  const stub = `<script>
    window.__listeners = {};
    window.EventSource = function () { this.addEventListener = function (n, f) { window.__listeners[n] = f; }; };
    function fire(name, data) {
      var fn = window.__listeners[name];
      // Dinlenmeyen olay sessizce yutulmaz: katman o olayı hiç bilmiyorsa test bunu görsün.
      if (!fn) { (window.__missing = window.__missing || []).push(name); return; }
      fn({ data: JSON.stringify(data) });
    }
  </script>`;
  const probe = `<pre id="result"></pre><script>
    var cases = ${JSON.stringify(cases)}, result = {};
    function measure() {
      var el = document.getElementById('line'), cs = getComputedStyle(el), b = el.getBoundingClientRect();
      var inner = el.clientHeight - parseFloat(cs.paddingTop) - parseFloat(cs.paddingBottom);
      var range = document.createRange(); range.selectNodeContents(el);
      var rects = Array.from(range.getClientRects());
      var textWidth = Math.max.apply(null, rects.map(function (r) { return r.right; })) -
        Math.min.apply(null, rects.map(function (r) { return r.left; }));
      return { lines: Math.round(inner / parseFloat(cs.lineHeight)), wrapped: el.textContent.split('\\n').length,
        left: b.left, right: b.right, width: b.width, textWidth: textWidth,
        padding: parseFloat(cs.paddingLeft) + parseFloat(cs.paddingRight) };
    }
    for (var key in cases) {
      var c = cases[key];
      fire('style', { fontSize: 48, placement: c.placement || 'cover', backgroundShape: c.band ? 'band' : 'box' });
      fire('subtitle', { text: c.text, duration: 8000, box: c.box });
      result[key] = measure();
    }
    var box = {left:.43,top:.42,right:.52,bottom:.45};
    var reply = {text:'Yanıt', box:box, line:.025, surface:{background:'#2575a4',foreground:'#ffffff'}};
    var next = {text:'Git', box:{left:.49,top:.52,right:.52,bottom:.55}, line:.025,
      surface:{background:['#ff0000'],foreground:'#ffffff'}};
    fire('region', {id:'mission', text:'Görev', box:box, blocks:[reply]});
    fire('region', {id:'game-phone', text:'Yanıt / Git', box:box, blocks:[reply,next]});
    fire('style', {fontSize:48, backgroundShape:'band'});
    var regions = document.getElementById('regions');
    result.phone = Array.from(regions.querySelectorAll('.phone')).map(function(el) {
      var b = el.getBoundingClientRect(), cs = getComputedStyle(el);
      return {text:el.textContent, left:b.left, top:b.top, bottom:b.bottom,
        width:b.width, background:cs.backgroundColor, color:cs.color};
    });
    result.mission = regions.querySelector('.region').textContent;
    fire('region', {id:'game-phone', text:'Eski olay', box:box});
    result.legacy = regions.lastElementChild.className + ' ' + regions.lastElementChild.textContent;
    fire('region', {id:'game-phone', text:''});
    result.afterPhone = regions.textContent;
    // Görev kutusu altyazıyı kendi yerinden kaydırır (üst üste binmesin); telefon katman sırasını ayrı sına.
    fire('style', {fontSize:48, placement:'cover', backgroundShape:'box'});
    fire('subtitle', {text:'Konuşma sürüyor.', duration:8000, box:box});
    var lineBox = document.getElementById('line').getBoundingClientRect();
    var missionBox = regions.querySelector('.region').getBoundingClientRect();
    result.apart = lineBox.bottom <= missionBox.top || lineBox.top >= missionBox.bottom;
    fire('region', {id:'mission', text:''});
    fire('subtitle', {text:'Konuşma sürüyor.', duration:8000, box:box});
    var line = document.getElementById('line');
    // Saydam yayında tıklama kapalıdır. Yalnız testte metinleri hedeflenebilir yapıp gerçek çizim sırasını oku.
    line.style.pointerEvents = 'auto';
    function layers() {
      regions.querySelectorAll('.phone, .region').forEach(function(el) { el.style.pointerEvents = 'auto'; });
      return document.elementsFromPoint(innerWidth * .475, innerHeight * .435)
        .filter(function(el) { return el === line || el.matches('#regions .phone, #regions .region'); })
        .map(function(el) { return el.textContent; });
    }
    fire('region', {id:'game-phone', text:'Yanıt', box:box, blocks:[reply]});
    result.phoneLayers = layers();
    fire('region', {id:'game-phone', text:'Eski telefon', box:box});
    result.legacyLayers = layers();
    fire('region', {id:'game-phone', text:''});
    result.closedLayers = layers();
    // Oyunun hazır alanı (#856): özgün görünüşlü bloklar kendi yerinde, özgün renginde çizilir; tek siyah kutu değil.
    fire('region', {id:'preset-help', text:'ADA RÜYALARI', box:box, blocks:[{text:'ADA RÜYALARI', box:box, line:.025,
      surface:{background:'#0e1f55',foreground:'#ffffff'}, style:{align:'left',bold:true,condensed:true,upper:true}}]});
    var preset = document.querySelector('#regions .phone.auto');
    result.preset = preset ? preset.textContent + ' ' + getComputedStyle(preset).backgroundColor : 'yok';
    fire('region', {id:'preset-help', text:''});
    // Görev satırı (gta6-854-gorev-3 karesinin okumasından): altyazı ve örtüsü görev satırının üstünde kalır (X, beta.100–104).
    var eng = {left:.2975,top:.8395,right:.8209,bottom:.9334}, obj = {left:.4749,top:.9422,right:.6371,bottom:.9682};
    var two = 'Biri özgür kalmaya çok sevinmiş, değil mi? Hadi bakalım, sürat teknesine binelim artık.';
    function lineBottom() { var b = document.getElementById('line').getBoundingClientRect(); return {top:b.top, bottom:b.bottom}; }
    fire('style', {fontSize:48, placement:'cover', backgroundShape:'box'});
    fire('subtitle', {text:two, duration:8000, box:eng});
    result.objectiveOld = lineBottom();
    fire('subtitle', {text:two, duration:8000, box:eng, keep:obj});
    result.objectiveKeep = lineBottom();
    fire('objective', {});
    result.objectiveGone = lineBottom();
    fire('objective', {box:obj});
    result.objectiveEvent = lineBottom();
    result.objectiveLimit = obj.top * innerHeight;
    result.englishTop = eng.top * innerHeight;
    fire('objective', {});
    // Köşe (#1613): "square" gelince altyazı, ek alan ve hazır alan kutuları köşesiz; telefon balonu ve eski ayar yuvarlak.
    function corners() {
      var phone = document.querySelector('#regions .phone:not(.auto)');
      return { line: getComputedStyle(document.getElementById('line')).borderTopLeftRadius,
        region: getComputedStyle(document.querySelector('#regions .region')).borderTopLeftRadius,
        preset: getComputedStyle(document.querySelector('#regions .phone.auto')).borderTopLeftRadius,
        phone: phone ? getComputedStyle(phone).borderTopLeftRadius : 'yok' };
    }
    fire('region', {id:'mission', text:'Görev', box:box});
    fire('region', {id:'game-phone', text:'Yanıt', box:box, blocks:[reply]});
    fire('region', {id:'preset-help', text:'ADA', box:box, blocks:[{text:'ADA', box:box, line:.025,
      surface:{background:'#0e1f55',foreground:'#ffffff'}, style:{align:'left'}}]});
    fire('style', {fontSize:48, placement:'cover', backgroundShape:'box'});
    result.cornersOld = corners();
    fire('style', {fontSize:48, placement:'cover', backgroundShape:'box', corners:'square'});
    result.cornersSquare = corners();
    fire('style', {fontSize:48, placement:'cover', backgroundShape:'box', corners:'round'});
    result.cornersRound = corners();
    // "Sıkı örtü" (style.tightCover): örtüde dikey iç boşluk yok, yanlarda 0.3em, satır 1.0; varsayılan olağan boşluk.
    function pad() {
      var cs = getComputedStyle(document.getElementById('line'));
      return { top: parseFloat(cs.paddingTop), left: parseFloat(cs.paddingLeft), line: parseFloat(cs.lineHeight),
        font: parseFloat(cs.fontSize) };
    }
    var shortEng = {left:.4,top:.9,right:.6,bottom:.92};
    fire('subtitle', {text:'Tamam.', duration:8000, box:shortEng});
    result.padNormal = pad();
    fire('style', {fontSize:48, placement:'cover', backgroundShape:'box', tightCover:true});
    fire('subtitle', {text:'Tamam.', duration:8000, box:shortEng});
    result.padTight = pad();
    fire('style', {fontSize:48, placement:'cover', backgroundShape:'box'});
    fire('region', {id:'mission', text:''});
    fire('region', {id:'game-phone', text:''});
    fire('region', {id:'preset-help', text:''});
    // region-sync: yeniden bağlanan izleyiciye gönderici o an gösterdiği alanların kimliklerini yollar;
    // listede olmayan alan kaldırılır (TV: syncRegions). OBS bu olayı hiç dinlemiyordu.
    // Altyazı yerleşimi yatay da kayabildiği için (avoidPhone dx) sol kenar da ölçülür.
    function lineRect() {
      var b = document.getElementById('line').getBoundingClientRect();
      return { left: b.left, top: b.top, bottom: b.bottom };
    }
    fire('style', {fontSize:48, placement:'cover', backgroundShape:'box'});
    fire('subtitle', {text:'Konuşma sürüyor.', duration:8000, box:box});
    result.syncLinePlain = lineRect();
    fire('region', {id:'mission', text:'Görev', box:box});
    fire('region', {id:'preset-help', text:'ADA', box:box});
    result.syncBefore = regions.textContent;
    // Kısmi liste: yalnız listede olmayan alan kalkar, listedeki kalır.
    fire('region-sync', {ids:['preset-help']});
    result.syncPartial = regions.textContent;
    // Telefon alanı listede yokken kalkar; altyazı eski yerine döner.
    fire('region', {id:'game-phone', text:'Yanıt', box:box, blocks:[reply]});
    result.syncLineWithPhone = lineRect();
    fire('region-sync', {ids:['preset-help']});
    result.syncPhoneGone = regions.textContent;
    result.syncLineBack = lineRect();
    // Boş liste: bütün alanlar kalkar.
    fire('region-sync', {ids:[]});
    result.syncEmpty = regions.textContent;
    // Eksik/geçersiz liste TV gibi boş liste sayılır: çökmez, alanları temizler.
    fire('region', {id:'mission', text:'Görev', box:box});
    result.syncInvalidBefore = regions.textContent;
    fire('region-sync', {});
    fire('region', {id:'mission', text:'Görev', box:box});
    fire('region-sync', {ids:'değil'});
    result.syncInvalid = regions.textContent;
    // keep: gönderici 5 sn'de bir aynı alanı keep:true ile yeniliyor (SubtitleServer.Kept). TV'de aynı alan yeniden
    // çizilmez (tv-webos/app.js showRegion: couchsubsRaw + keep → erken dön); OBS her olayda DOM'u yeniden kuruyordu.
    // Ölçüm düğüm kimliğiyle: ilk çizimden sonra düğüme damga konur; keep yeniden kurarsa damga kaybolur.
    try {
      fire('region', {id:'auto-keep', text:'ADA', box:box, blocks:[reply]});
      var keepBox = document.getElementById('regions');
      var keptNode = keepBox.children[keepBox.children.length - 1];
      keptNode.dataset.probe = 'ilk';
      result.keepChildren = keptNode.children.length;
      result.keepText = keptNode.textContent;
      var keptChild = keptNode.children[0];
      fire('region', {id:'auto-keep', text:'ADA', box:box, blocks:[reply], keep:true});
      var keptNode2 = keepBox.children[keepBox.children.length - 1];
      result.keepSameNode = keptNode === keptNode2 && keptNode2.dataset.probe === 'ilk';
      result.keepSameChild = keptChild === keptNode2.children[0];
      // İçerik gerçekten değişirse keep olsa bile yeniden çizilir.
      var other = {}; for (var k in reply) other[k] = reply[k];
      other.text = 'Yeni yanıt';
      fire('region', {id:'auto-keep', text:'ADA 2', box:box, blocks:[other], keep:true});
      var keptNode3 = keepBox.children[keepBox.children.length - 1];
      result.keepChanged = keptNode3 ? keptNode3.textContent : null;
      result.keepChangedRebuilt = keptNode3 !== keptNode;
      fire('region', {id:'auto-keep', text:''});
    } catch (err) { result.keepError = String(err && err.message || err); }
    fire('region', {id:'mission', text:''});
    result.missingEvents = window.__missing || [];
    result.viewport = { width: innerWidth, height: innerHeight };
    document.getElementById('result').textContent = btoa(unescape(encodeURIComponent(JSON.stringify(result))));
  </script>`;
  const html = source.replace('<head>', '<head>' + stub).replace('</body>', probe + '</body>');
  assert.ok(html.includes('window.__listeners') && html.includes('id="result"'), 'katman sayfası beklenen biçimde değil');
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'couchsubs-obs-test-'));
  try {
    // Pencere çerçevesi yerine tam hedef çözünürlükte bir iframe (OBS tarayıcı kaynağının boyu).
    const encoded = Buffer.from(html, 'utf8').toString('base64');
    const page = `<!doctype html><iframe id="frame" style="border:0;width:${width}px;height:${height}px"></iframe>
      <pre id="result"></pre><script>
      var frame = document.getElementById('frame');
      frame.contentDocument.open();
      frame.contentDocument.write(decodeURIComponent(escape(atob('${encoded}'))));
      frame.contentDocument.close();
      document.getElementById('result').textContent = frame.contentDocument.getElementById('result').textContent;
      </script>`;
    const file = path.join(temp, 'test.html'); fs.writeFileSync(file, page);
    const run = spawnSync(browser, ['--headless=new', '--disable-gpu', '--disable-background-networking',
      '--no-first-run', '--no-default-browser-check', '--hide-scrollbars', '--force-device-scale-factor=1',
      '--window-size=' + width + ',' + height, ...(process.platform === 'linux' ? ['--no-sandbox'] : []),
      '--user-data-dir=' + path.join(temp, 'profile'), '--dump-dom', pathToFileURL(file).href],
      { encoding: 'utf8', timeout: 30000, maxBuffer: 2 * 1024 * 1024, windowsHide: true });
    assert.equal(run.status, 0, String(run.error || run.stderr));
    const match = run.stdout.match(/<pre id="result">([A-Za-z0-9+/=]+)<\/pre>/);
    assert.ok(match, 'Tarayıcı ölçüm üretmedi: ' + run.stdout.slice(-1000));
    return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'));
  } finally {
    assert.equal(path.dirname(temp), path.resolve(os.tmpdir()));
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
}

if (process.env.CI) assert.ok(browser, 'CI: gerçek yerleşim testi için Chrome/Edge gerekli');
// OBS'te tarayıcı kaynağının olağan boyları.
for (const [width, height] of [[1920, 1080], [1280, 720]]) {
  test('OBS katmanı: ' + width + '×' + height, { skip: !browser && 'Chrome/Edge bulunamadı' }, async t => {
    const r = render(width, height);
    assert.deepEqual(r.viewport, { width, height });
    for (const key of Object.keys(cases).filter(key => !cases[key].fit)) {
      await t.test(key + ': uygulamanın böldüğü satır sayısı korunur', () => {
        // Çeviri 2 satıra bölünür; tarayıcı kutuyu daraltıp bir kez daha bölerse OBS'te 3-4 satır olurdu.
        assert.equal(r[key].wrapped, 2, JSON.stringify(r[key]));
        assert.equal(r[key].lines, 2, JSON.stringify(r[key]));
      });
    }
    await t.test('arka plan yalnız yazıyı kaplar (örtüde de iki yanda boş siyah alan kalmaz)', () => {
      for (const key of ['fixedFit', 'coverCenter', 'above']) {
        const empty = r[key].width - r[key].padding - r[key].textWidth;
        assert.ok(empty <= 4, key + ' ' + JSON.stringify(r[key]));
      }
      // Örtüde kutu en az İngilizce satır kadar geniştir; ondan fazlası yalnız yazı kadardır.
      const cover = .6 * width;
      assert.ok(r.coverFit.width - r.coverFit.padding <= Math.max(cover, r.coverFit.textWidth) + 4, JSON.stringify(r.coverFit));
      assert.equal(r.coverFit.lines, 1, JSON.stringify(r.coverFit));
      // Örtü yine İngilizce satırı kaplar.
      assert.ok(r.coverFit.left <= .2 * width + 1 && r.coverFit.right >= .8 * width - 1, JSON.stringify(r.coverFit));
    });
    await t.test('örtü kutusu ekranın dışına taşmaz', () => {
      for (const key of ['coverCenter', 'coverRight']) {
        assert.ok(r[key].left >= -1 && r[key].right <= width + 1, key + ' ' + JSON.stringify(r[key]));
      }
    });
    await t.test('telefon mesajları kendi yerinde kalır; eski ve normal olaylar çalışır', () => {
      const [reply, next] = r.phone;
      assert.equal(reply.text, 'Yanıt');
      assert.equal(reply.background, 'rgb(37, 117, 164)');
      assert.equal(reply.color, 'rgb(255, 255, 255)');
      assert.equal(next.text, 'Git');
      assert.equal(next.background, 'rgb(36, 39, 42)');
      assert.ok(Math.abs(next.left - .489 * width) < 1);
      assert.ok(Math.abs(next.width - .032 * width) < 1);
      assert.ok(reply.bottom <= next.top);
      assert.equal(r.mission, 'Görev');
      assert.equal(r.apart, true, 'görev kutusu ile altyazı üst üste binmemeli');
      assert.equal(r.legacy, 'region Eski olay');
      assert.equal(r.afterPhone, 'Görev');
      assert.equal(r.preset, 'ADA RÜYALARI rgb(14, 31, 85)');
    });
    await t.test('Köşe: Köşeli altyazı, ek alan ve hazır alan kutularını düz çizer; telefon balonu ve eski ayar yuvarlak (#1613)', () => {
      const detail = JSON.stringify({ old: r.cornersOld, square: r.cornersSquare, round: r.cornersRound });
      for (const key of ['line', 'region', 'preset']) {
        assert.notEqual(r.cornersOld[key], '0px', key + ' ' + detail);
        assert.equal(r.cornersSquare[key], '0px', key + ' ' + detail);
        assert.equal(r.cornersRound[key], r.cornersOld[key], key + ' ' + detail);
      }
      assert.notEqual(r.cornersSquare.phone, 'yok', detail);
      assert.notEqual(r.cornersSquare.phone, '0px', 'telefon balonu oyunun şeklini korumalı: ' + detail);
      const pads = JSON.stringify({ normal: r.padNormal, tight: r.padTight });
      assert.ok(r.padNormal.top >= 0.25 * r.padNormal.font - 0.6 && Math.abs(r.padNormal.left - 0.6 * r.padNormal.font) < 0.6, pads);
      assert.ok(r.padTight.top === 0 && Math.abs(r.padTight.left - 0.3 * r.padTight.font) < 0.6, pads);
      assert.ok(Math.abs(r.padTight.line - r.padTight.font) < 0.6, pads);
    });
    await t.test('altyazı görev satırını örtmez; yer kalkınca yerine döner (TV 0.9.120 ile aynı)', () => {
      const detail = JSON.stringify({ old: r.objectiveOld, keep: r.objectiveKeep, gone: r.objectiveGone, event: r.objectiveEvent,
        limit: r.objectiveLimit });
      assert.ok(r.objectiveOld.bottom > r.objectiveLimit, 'düzeltmeden önceki örtüşme yok: ' + detail);
      assert.ok(r.objectiveKeep.bottom <= r.objectiveLimit, detail);
      assert.ok(r.objectiveEvent.bottom <= r.objectiveLimit, detail);
      assert.ok(r.objectiveKeep.top <= r.englishTop + 1, 'örtü İngilizceyi açıkta bıraktı: ' + detail);
      assert.ok(Math.abs(r.objectiveGone.bottom - r.objectiveOld.bottom) <= 1, detail);
    });
    await t.test('altyazı telefonun çevirisinin üstüne binmez, telefon kalkınca yerine döner', () => {
      // Görev kutusu kaldırıldı (altyazıyı kaydırmasın). Önceden telefon altyazının altında kalıp okunmuyordu (X, beta.79);
      // artık altyazı telefonun yanına kayar (avoidPhone): telefonun yerinde yalnız telefonun çevirisi görünür.
      assert.deepEqual(r.phoneLayers, ['Yanıt']);
      assert.deepEqual(r.legacyLayers, ['Eski telefon']);
      assert.deepEqual(r.closedLayers, ['Konuşma sürüyor.']);
    });
    await t.test('region-sync: listede olmayan alan kalkar, listedeki kalır (TV ile aynı)', () => {
      const detail = JSON.stringify({ before: r.syncBefore, partial: r.syncPartial,
        phoneGone: r.syncPhoneGone, empty: r.syncEmpty, invalid: r.syncInvalid,
        missing: r.missingEvents, plain: r.syncLinePlain, withPhone: r.syncLineWithPhone, back: r.syncLineBack });
      // Katman bu olayı hiç dinlemiyorsa ölçüm sessizce yanlış olur; önce onu yakala.
      assert.deepEqual(r.missingEvents, [], 'dinlenmeyen olay: ' + detail);
      assert.ok(r.syncBefore.includes('Görev') && r.syncBefore.includes('ADA'), 'hazırlık: ' + detail);
      // Kısmi liste: görev listede yok, kalkar; hazır alan listede, kalır.
      assert.equal(r.syncPartial, 'ADA', detail);
      // Telefon alanı listede yokken kalkar; altyazı eski (telefonsuz) yerine döner.
      assert.equal(r.syncPhoneGone, 'ADA', detail);
      // Önce altyazının telefon yüzünden gerçekten kaydığını doğrula: yoksa "geri döndü" iddiası boşta geçer.
      assert.ok(Math.abs(r.syncLineWithPhone.left - r.syncLinePlain.left) > 10 ||
        Math.abs(r.syncLineWithPhone.bottom - r.syncLinePlain.bottom) > 1,
        'altyazı telefon alanı yüzünden kaymalı: ' + detail);
      assert.ok(Math.abs(r.syncLineBack.left - r.syncLinePlain.left) <= 1 &&
        Math.abs(r.syncLineBack.bottom - r.syncLinePlain.bottom) <= 1,
        'altyazı telefon kalkınca yerine dönmeli: ' + detail);
      // Boş liste: bütün alanlar kalkar (TV ile aynı).
      assert.equal(r.syncEmpty, '', detail);
      // Eksik/geçersiz liste: TV gibi boş liste sayılır, dolu alanları temizler ve sayfa çökmez.
      assert.equal(r.syncInvalidBefore, 'Görev', detail);
      assert.equal(r.syncInvalid, '', detail);
    });
    await t.test('keep: aynı alan yeniden çizilmez, yalnız ömrü uzar; içerik değişirse çizilir', () => {
      const detail = JSON.stringify({ children: r.keepChildren, text: r.keepText, same: r.keepSameNode,
        sameChild: r.keepSameChild, changed: r.keepChanged, rebuilt: r.keepChangedRebuilt });
      // Gönderici 5 sn'de bir aynı alanı keep:true ile yeniliyor (SubtitleServer.Kept). Yeniden çizim OBS yayınında
      // kırpışma/reflow demek; TV bunu erken dönüşle karşılıyor (tv-webos/app.js showRegion).
      assert.ok(r.keepChildren > 0, 'hazırlık: alan çizilmedi ' + detail);
      assert.equal(r.keepSameNode, true, 'keep aynı düğümü korumalı ' + detail);
      assert.equal(r.keepSameChild, true, 'keep alt düğümleri korumalı ' + detail);
      assert.equal(r.keepText, 'Yanıt', detail);
      // İçerik değişince keep olsa bile yeniden çizilir.
      assert.ok(r.keepChanged.indexOf('Yeni yanıt') >= 0, 'değişen içerik çizilmeli ' + detail);
    });
  });
}
