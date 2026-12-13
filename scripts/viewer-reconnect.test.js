// SPDX-License-Identifier: AGPL-3.0-only
// OBS katmanı (obs-overlay.html) ve ikinci ekran sayfası (second-screen.html) altyazı akışı tamamen kapanınca yeniden
// bağlanır (CS-JVARMM). EventSource ağ kopmasında kendisi yeniden dener; sunucu HTTP hatası verince (uygulama kapanıp
// açılırken) bağlantıyı kapatır (readyState 2) ve bir daha denemez. Sayfaların bağlanma bölümü sahte EventSource ve sahte
// zamanlayıcıyla çalıştırılır. node --test scripts/viewer-reconnect.test.js — tarayıcı, ağ yok.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const resources = path.join(__dirname, '..', 'core', 'Sources', 'CouchSubsCore', 'Resources');

/** Sayfadaki yeniden bağlanma bölümü: "var retryMs" satırından "connect();" çağrısına dek. */
function connectBlock(file) {
  const source = fs.readFileSync(path.join(resources, file), 'utf8');
  const start = source.indexOf('  var retryMs');
  const end = source.indexOf('\n  connect();\n', start);
  assert.ok(start > 0 && end > start, file + ': yeniden bağlanma bölümü bulunamadı');
  return source.slice(start, end + '\n  connect();\n'.length);
}

function run(file) {
  const made = [], timers = [];
  function EventSource(url) {
    this.url = url; this.readyState = 0; this.closed = false; this.listeners = {};
    this.addEventListener = (name, fn) => { this.listeners[name] = fn; };
    this.close = () => { this.closed = true; this.readyState = 2; };
    made.push(this);
  }
  const context = {
    EventSource, made, timers,
    setTimeout: (fn, ms) => { timers.push({ fn, ms }); return timers.length; },
    url: '/events?viewer=obs&k=a', key: 'a', everOpen: false,
    TEXTS: { offline: 'x' }, showHint() {}, setStatus() {}, hide() {}, clearRegions() {},
  };
  vm.createContext(context);
  vm.runInContext(connectBlock(file), context);
  return context;
}

for (const file of ['obs-overlay.html', 'second-screen.html']) {
  test(`${file}: kapanan akış artan arayla yeniden açılır, açılınca ara sıfırlanır`, () => {
    const page = run(file);
    assert.equal(page.made.length, 1);
    // Ağ kopması (readyState 0, EventSource kendisi yeniden dener): yeni bağlantı açılmaz.
    page.made[0].onerror();
    assert.equal(page.timers.length, 0);
    // Sunucu HTTP hatası verdi: EventSource kapandı, 2 sn sonra yeniden.
    page.made[0].readyState = 2;
    page.made[0].onerror();
    page.made[0].onerror();
    assert.equal(page.timers.length, 1, 'aynı kapanış için tek zamanlayıcı');
    assert.equal(page.timers[0].ms, 2000);
    page.timers[0].fn();
    assert.equal(page.made.length, 2);
    page.made[1].readyState = 2;
    page.made[1].onerror();
    assert.equal(page.timers[1].ms, 4000);
    page.timers[1].fn();
    // Açılınca ara sıfırlanır.
    page.made[2].onopen();
    page.made[2].readyState = 2;
    page.made[2].onerror();
    assert.equal(page.timers[2].ms, 2000);
    // Yeni bağlantı aynı adresle ve olay dinleyicileriyle.
    assert.equal(page.made[2].url, page.made[0].url);
    assert.ok(page.made[2].listeners.subtitle, 'subtitle dinleyicisi');
  });

  test(`${file}: ara 30 sn'yi geçmez`, () => {
    const page = run(file);
    for (let i = 0; i < 8; i++) {
      const events = page.made[page.made.length - 1];
      events.readyState = 2;
      events.onerror();
      page.timers[page.timers.length - 1].fn();
    }
    assert.deepEqual(page.timers.map(t => t.ms), [2000, 4000, 8000, 16000, 30000, 30000, 30000, 30000]);
  });
}
