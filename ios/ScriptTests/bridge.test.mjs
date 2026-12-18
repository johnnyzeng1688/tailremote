// Runs bridge.js outside iOS: node --test ios/ScriptTests/*.test.mjs
import assert from 'node:assert/strict';
import fs from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';
import { inputSender } from '../../web/input-sender.js';

const source = fs.readFileSync(new URL('../TailRemoteViewer/Resources/bridge.js', import.meta.url), 'utf8');

function channel() {
  const sent = [];
  const listeners = {};
  return {
    readyState: 'open', bufferedAmount: 0, sent,
    send: (d) => sent.push(typeof d === 'string' ? d : Array.from(new Uint8Array(d.buffer ?? d, d.byteOffset ?? 0, d.byteLength))),
    addEventListener: (type, fn) => (listeners[type] ??= []).push(fn),
    fire: (type) => listeners[type]?.forEach((fn) => fn()),
  };
}

function load({ fetch = async () => new Response('{}'), auth, config } = {}) {
  const posted = [];
  const asked = [];
  class Navigator {}
  class Storage { getItem() { return null; } }
  const context = {
    TextEncoder, Response, setTimeout, console, Navigator, navigator: new Navigator(),
    location: { pathname: '/display/2' },
    history: { pushState(a, b, path) { context.location.pathname = path; } },
    PopStateEvent: class { constructor(type) { this.type = type; } },
    document: { readyState: 'complete', getElementById: () => null, head: { appendChild() {} }, createElement: () => ({}) },
    Storage, localStorage: new Storage(),
    RTCPeerConnection: class { createDataChannel() { return channel(); } },
    dispatchEvent: () => {}, fetch, __trNativeConfig: config,
    webkit: { messageHandlers: {
      trNative: { postMessage: (m) => posted.push(JSON.parse(JSON.stringify(m))) },
      trAuth: { postMessage: async (m) => { asked.push({ ...m }); return auth?.(m) ?? null; } },
    } },
  };
  context.window = context;
  vm.runInNewContext(source, context);
  return { context, posted, asked };
}

/** A host that accepts one token, with the cookie held in `signedIn`. */
function host(token) {
  const state = { signedIn: false, tried: [], calls: 0 };
  state.fetch = async (path, init) => {
    state.calls++;
    if (path === '/api/auth') {
      const given = JSON.parse(init.body).token;
      state.tried.push(given);
      state.signedIn = given === token;
      return new Response(state.signedIn ? '{"ok":true}' : '{"error":"Incorrect passcode."}', { status: state.signedIn ? 200 : 401 });
    }
    return new Response('{}', { status: state.signedIn ? 200 : 401 });
  };
  return state;
}

test('keys and text match web/input-sender.js byte for byte', () => {
  const { context, posted } = load();
  const native = new context.RTCPeerConnection().createDataChannel('input');
  native.fire('open');
  assert.deepEqual(posted.at(-1), { type: 'channel', open: true });
  const web = channel();
  const send = inputSender(web, null);
  for (const [action, code, modifiers, repeat] of [['down', 'MetaLeft', 8, false], ['down', 'KeyC', 8, false], ['up', 'KeyC', 8, false], ['down', 'ArrowLeft', 0, true]]) {
    send({ type: 'key', action, code, modifiers, repeat });
    context.__trNative.key(code, action === 'down', modifiers, repeat);
  }
  send({ type: 'text', text: 'héllo 你好' });
  context.__trNative.text('héllo 你好');
  assert.deepEqual(native.sent, web.sent);
});

test('a 401 signs in with the saved token once and repeats the request', async () => {
  const server = host('GOOD');
  const { context } = load({ fetch: server.fetch, auth: (m) => (m.type === 'next' ? 'GOOD' : null) });
  const responses = await Promise.all([context.fetch('/api/status'), context.fetch('/api/offer', { method: 'POST', body: '{}' })]);
  assert.deepEqual(responses.map((r) => r.status), [200, 200]);
  assert.deepEqual(server.tried, ['GOOD']);
});

test('a refused token is tried once and the 401 reaches the page', async () => {
  const server = host('NEW');
  const { context, asked } = load({ fetch: server.fetch, auth: (m) => (m.type === 'next' ? 'OLD' : null) });
  assert.equal((await context.fetch('/api/status')).status, 401);
  assert.deepEqual(server.tried, ['OLD']);
  assert.deepEqual(asked.at(-1), { type: 'result', token: 'OLD', status: 401 });
});

test('a cookie that never sticks does not loop', async () => {
  let calls = 0;
  const fetch = async (path) => { calls++; return new Response('{}', { status: path === '/api/auth' ? 200 : 401 }); };
  const { context } = load({ fetch, auth: (m) => (m.type === 'next' ? 'GOOD' : null) });
  assert.equal((await context.fetch('/api/status')).status, 401);
  assert.equal(calls, 3);
});

test('without a saved token the page gets its 401', async () => {
  const server = host('GOOD');
  const { context } = load({ fetch: server.fetch });
  assert.equal((await context.fetch('/api/status')).status, 401);
  assert.equal(server.calls, 1);
});

test('a token typed into the page is reported only if accepted', async () => {
  const server = host('GOOD');
  const { context, asked } = load({ fetch: server.fetch, config: { authErrors: { 401: '不正确' } } });
  const submit = (token) => context.fetch('/api/auth', { method: 'POST', body: JSON.stringify({ token }) });
  const refused = await submit('BAD');
  assert.equal(refused.status, 401);
  assert.equal((await refused.json()).error, '不正确');
  assert.deepEqual(asked, []);
  assert.equal((await submit('GOOD')).status, 200);
  assert.deepEqual(asked, [{ type: 'typed', token: 'GOOD' }]);
});

test('page language follows the app, using the bundled translations', () => {
  const { context } = load({
    config: { language: 'zh-CN', packName: 'zh-Hans', pack: { 'conn.connect': '连接' } },
  });
  assert.equal(context.navigator.language, 'zh-CN');
  assert.deepEqual([...context.navigator.languages], ['zh-CN']);
  assert.equal(context.__trNativeConfig, undefined);
  // Same key format as storageKey() in web/i18n.js.
  assert.match(fs.readFileSync(new URL('../../web/i18n.js', import.meta.url), 'utf8'), /STORAGE_PREFIX = 'tailremote\.i18n\.'/);
  assert.equal(context.localStorage.getItem('tailremote.i18n.zh-Hans.abc'), '{"conn.connect":"连接"}');
  assert.equal(context.localStorage.getItem('tailremote.lastDisplay'), null);
});

test('every localized string exists in both languages with the same placeholders', () => {
  const root = new URL('../TailRemoteViewer/', import.meta.url);
  const table = (lang) => new Map([...fs.readFileSync(new URL(`Localization/${lang}.lproj/Localizable.strings`, root), 'utf8')
    .matchAll(/^"(.+?)" = "(.*)";$/gm)].map((m) => [m[1], m[2]]));
  const zh = table('zh-Hans');
  const en = table('en');
  assert.deepEqual([...zh.keys()], [...en.keys()]);
  const slots = (s) => (s.match(/%[@a-z]+/g) ?? []).join();
  for (const [key, text] of zh) assert.equal(slots(text), slots(en.get(key)), key);
  const code = fs.readdirSync(root, { recursive: true }).filter((f) => f.endsWith('.swift'))
    .map((f) => fs.readFileSync(new URL(f, root), 'utf8')).join('\n');
  const used = new Set([...code.matchAll(/"((?:hosts|language|common|scan|viewer|displays|error|auth|key|modifier)\.[A-Za-z0-9.]+)"/g)].map((m) => m[1]));
  assert.deepEqual([...used].filter((k) => !zh.has(k)), []);
  assert.deepEqual([...zh.keys()].filter((k) => !used.has(k)), []);
});
