// SPDX-License-Identifier: AGPL-3.0-only
// Windows Xbox köprüsünün (windows/xbox-bridge/bridge.cjs) oturum kapatma sırası (#1876). Köprü gerçek süreç olarak
// açılır; giriş paketleri ve fetch sahtedir. node --test scripts/xbox-bridge-close.test.js
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn } = require('node:child_process');
const readline = require('node:readline');

const bridgePath = path.join(__dirname, '..', 'windows', 'xbox-bridge', 'bridge.cjs');
// İstekler stderr'e yazılır. FAIL_DELETE: bu kimliğin DELETE isteği 500 döner.
const stub = `
const Module = require('node:module');
const load = Module._load;
Module._load = function (name, ...rest) {
  if (name === 'xal-node') return { TokenStore: class { getUserToken() { return { data: {} }; } loadJson() {} },
    Msal: class {
      async getGssvToken() { return { data: { Token: 't' } }; }
      async getStreamToken() { return { data: { gsToken: 'g', offeringSettings: { regions: [{ isDefault: true, baseUri: 'https://xbox.test' }] } } }; }
    } };
  if (name === 'xbox-webapi') return { default: class {} };
  if (name === 'ip-address') return { Address6: class {} };
  return load.call(this, name, ...rest);
};
let opened = 0;
global.fetch = async (url, options) => {
  const target = new URL(url).pathname.replace('/v5/sessions/home/', '');
  process.stderr.write(options.method + ' ' + target + '\\n');
  const failed = options.method === 'DELETE' && target === process.env.FAIL_DELETE;
  const body = target === 'play' ? JSON.stringify({ sessionPath: 'v5/sessions/home/new' + ++opened }) : '';
  return { ok: !failed, status: failed ? 500 : 200, text: async () => body };
};
`;

async function withBridge(env, run) {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'xbox-bridge-'));
  const stubPath = path.join(folder, 'stub.cjs');
  fs.writeFileSync(stubPath, stub);
  const child = spawn(process.execPath, ['-r', stubPath, bridgePath], { env: { ...process.env, ...env } });
  const requests = [];
  readline.createInterface({ input: child.stderr }).on('line', line => requests.push(line));
  const waiting = new Map();
  readline.createInterface({ input: child.stdout }).on('line', line => {
    const message = JSON.parse(line);
    waiting.get(message.id)(message);
  });
  let id = 0;
  const call = (command, args) => new Promise(resolve => {
    waiting.set(++id, resolve);
    child.stdin.write(JSON.stringify({ id, command, args }) + '\n');
  });
  try { await run(call, requests); } finally {
    child.kill();
    fs.rmSync(folder, { recursive: true, force: true });
  }
}

test('önceki çalıştırmadan kalan oturum play isteğinden önce kapatılır', () => withBridge({}, async (call, requests) => {
  const { value } = await call('start', { consoleId: 'c', leftoverSessionId: 'old' });
  assert.equal(value.sessionId, 'new1');
  assert.equal(value.closedStale, true);
  assert.deepEqual(requests, ['DELETE old', 'POST play']);
}));

test('kalan oturum yoksa DELETE gitmez', () => withBridge({}, async (call, requests) => {
  const { value } = await call('start', { consoleId: 'c', leftoverSessionId: null });
  assert.equal(value.closedStale, undefined);
  assert.deepEqual(requests, ['POST play']);
}));

test('kapatılamayan kalan oturum yenisini engellemez ve sonraki başlangıçta yinelenmez', () =>
  withBridge({ FAIL_DELETE: 'old' }, async (call, requests) => {
    const { value } = await call('start', { consoleId: 'c', leftoverSessionId: 'old' });
    assert.equal(value.sessionId, 'new1');
    assert.equal(value.closedStale, false);
    await call('stop');
    await call('start', { consoleId: 'c', leftoverSessionId: null });
    assert.deepEqual(requests, ['DELETE old', 'DELETE old', 'DELETE old', 'POST play', 'DELETE new1', 'POST play']);
  }));

test('kapanışta açık oturum kapatılır ve sonucu bildirilir', () => withBridge({}, async (call, requests) => {
  await call('start', { consoleId: 'c' });
  assert.deepEqual((await call('shutdown')).value, { sessions: 1, closed: 1 });
  assert.deepEqual((await call('shutdown')).value, { sessions: 0, closed: 0 });
  assert.deepEqual(requests, ['POST play', 'DELETE new1']);
}));
