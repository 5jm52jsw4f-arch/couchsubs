// SPDX-License-Identifier: AGPL-3.0-only
// Google Play'den kurulan Android TV uygulaması (22 Ara, TV 0.9.149): altyazı akışına bağlanırken store=play bildirir;
// telefon/bilgisayar eski Play kopyası için "TV'deki Play Store'dan güncelleyin" der, onun üstüne APK kurmayı denemez. TV'nin
// panelindeki "TV uygulaması eski" notu da Play Store'u gösterir. ADB ile kurulan APK (Katman modlu) store göndermez.
// Android TV sayfası (scripts/tv-live-page.js) gerçek ağla sahte bir CouchSubs sunucusuna karşı çalışır.
// Çalıştırma: node --test scripts/tv-play-store.test.js
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { startPage } = require('./tv-live-page');

const ID = '0f8e7d6c-1111-2222-3333-444455556677';
const KEY = 'abcdefghijklmnopqrstuv';

function couchsubs() {
  const urls = [];
  const streams = [];
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://x');
    if (url.pathname === '/hello') return res.end(JSON.stringify({ app: 'couchsubs', auth: 1, id: ID, tvs: streams.length }));
    if (url.pathname === '/pair' && url.searchParams.get('validate') === '1') {
      return res.end(JSON.stringify({ state: url.searchParams.get('k') === KEY ? 'valid' : 'expired' }));
    }
    if (url.pathname === '/events' && url.searchParams.get('k') === KEY) {
      urls.push(url);
      res.writeHead(200, { 'Content-Type': 'text/event-stream; charset=utf-8' });
      // Bilgisayardaki TV paketi daha yeni: TV'nin paneli "TV uygulaması eski" der.
      res.write('retry: 2000\n\nevent: link\ndata: ' + JSON.stringify({ latest: '9.9.9' }) + '\n\n');
      streams.push(res);
      req.on('close', () => streams.splice(streams.indexOf(res), 1));
      return undefined;
    }
    res.statusCode = 404;
    return res.end();
  });
  return new Promise((resolve) => server.listen(0, '127.0.0.1', () => resolve({
    address: 'http://127.0.0.1:' + server.address().port,
    urls,
    close() { for (const res of streams) res.destroy(); server.close(); }
  })));
}

async function until(condition, what, ms = 5000) {
  const deadline = Date.now() + ms;
  while (!condition()) {
    if (Date.now() > deadline) throw new Error(what + ' zamanında olmadı');
    await new Promise((r) => setTimeout(r, 20));
  }
}

function pageFor(address, installSource) {
  const keys = {};
  keys[address] = KEY;
  const identities = {};
  identities[ID] = KEY;
  return startPage({
    params: null, android8: true, port: 2, installSource,
    storage: { 'couchsubs.server': address, 'couchsubs.keys': JSON.stringify(keys),
      'couchsubs.server-identities': JSON.stringify(identities) }
  });
}

for (const [source, play] of [['play', true], ['', false]]) {
  test('Play\'den kurulan uygulama store=play bildirir, APK bildirmez (' + (play ? 'Play' : 'APK') + ')', async () => {
    const server = await couchsubs();
    const page = pageFor(server.address, source);
    try {
      await until(() => server.urls.length > 0, 'altyazı akışı');
      assert.equal(server.urls[0].searchParams.get('store'), play ? 'play' : null);
      assert.ok(server.urls[0].searchParams.get('v'));
      // Panelde sürüm satırı: Play kopyası Play Store'u, APK telefon/bilgisayardaki düğmeyi gösterir.
      await until(() => /9\.9\.9/.test(page.element('app-version').textContent), 'eski sürüm notu');
      const note = page.element('app-version').textContent;
      if (play) assert.match(note, /Play Store/);
      else assert.match(note, /TV uygulamasını güncelle/);
    } finally {
      page.close();
      server.close();
    }
  });
}
