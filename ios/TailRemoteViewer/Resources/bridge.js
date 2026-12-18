// TailRemote iOS bridge. Injected by the native app into the host's own viewer page
// at document start (before app.js runs). It does not change how the page works; it
// only observes the WebRTC data channel the page opens and gives the native keyboard
// a way to send input on it, using the same wire format as web/input-sender.js.
(() => {
  if (window.__trNative) return;

  const BIN_KEY_DOWN = 0x05;
  const BIN_KEY_UP = 0x06;
  const encoder = new TextEncoder();
  const inputChannels = [];

  // Set by the native app just before this script: page language, bundled translations.
  const config = window.__trNativeConfig || {};
  delete window.__trNativeConfig;

  // The page picks its language from navigator.languages (web/i18n.js). Show it the app's.
  if (config.language) {
    for (const [name, value] of [['language', config.language], ['languages', Object.freeze([config.language])]]) {
      try {
        Object.defineProperty(Navigator.prototype, name, { configurable: true, get: () => value });
      } catch {}
    }
  }

  const nativeFetch = window.fetch.bind(window);
  const PACK_WAIT_MS = 1500;
  let authRun = null;
  let authGeneration = 0;

  function askNative(message) {
    try {
      const handler = window.webkit?.messageHandlers?.trAuth;
      return handler ? Promise.resolve(handler.postMessage(message)).catch(() => null) : Promise.resolve(null);
    } catch {
      return Promise.resolve(null);
    }
  }

  // Signs in with the token the app remembers for this host. The app never offers a
  // refused token again; the bound here is only a backstop.
  async function signIn() {
    let token = await askNative({ type: 'next' });
    for (let attempt = 0; attempt < 2 && typeof token === 'string' && token; attempt++) {
      let status = 0;
      try {
        const response = await nativeFetch('/api/auth', {
          method: 'POST',
          cache: 'no-store',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ token }),
        });
        status = response.status;
      } catch {}
      const next = await askNative({ type: 'result', token, status });
      if (status >= 200 && status < 300) {
        authGeneration++;
        return true;
      }
      token = next;
    }
    return false;
  }

  // The page's own token form: remember a token the host accepted, and translate the
  // host's English error for one it did not.
  async function pageSignIn(input, init) {
    const response = await nativeFetch(input, init);
    if (response.ok) {
      authGeneration++;
      try {
        const { token } = JSON.parse(init.body);
        if (typeof token === 'string' && token) askNative({ type: 'typed', token });
      } catch {}
      return response;
    }
    const error = config.authErrors?.[response.status];
    if (!error) return response;
    return new Response(JSON.stringify({ error, authRequired: true }), {
      status: response.status,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  // Translations normally come from a CDN that matches the host's version. Fall back to
  // the copy in the app when the phone can't reach it, e.g. on a LAN without internet.
  function fetchPack(input, init) {
    const bundled = () => new Response(JSON.stringify(config.pack), { headers: { 'Content-Type': 'application/json' } });
    const remote = nativeFetch(input, init).then((r) => (r.ok ? r : bundled()), bundled);
    return Promise.race([remote, new Promise((resolve) => setTimeout(() => resolve(bundled()), PACK_WAIT_MS))]);
  }

  window.fetch = async function (input, init) {
    if (typeof input !== 'string') return nativeFetch(input, init);
    if (config.pack && config.packName && input.split('?')[0].endsWith('/' + config.packName + '.json')) {
      return fetchPack(input, init);
    }
    if (!input.startsWith('/api/')) return nativeFetch(input, init);
    if (input === '/api/auth') return pageSignIn(input, init);
    const generation = authGeneration;
    const response = await nativeFetch(input, init);
    if (response.status !== 401) return response;
    if (authGeneration === generation) {
      authRun ??= signIn().finally(() => { authRun = null; });
      if (!(await authRun)) return response;
    }
    return nativeFetch(input, init); // once; a second 401 goes to the page
  };

  function post(message) {
    try {
      window.webkit?.messageHandlers?.trNative?.postMessage(message);
    } catch {}
  }

  function openInputChannel() {
    for (let i = inputChannels.length - 1; i >= 0; i--) {
      if (inputChannels[i].readyState === 'open') return inputChannels[i];
    }
    return null;
  }

  function notifyChannel() {
    post({ type: 'channel', open: Boolean(openInputChannel()) });
  }

  // The page creates its reliable channel with pc.createDataChannel('input') and the
  // lossy pointer channel as 'mouse' (web/session.js). Keep a reference to 'input'.
  const proto = window.RTCPeerConnection && window.RTCPeerConnection.prototype;
  if (proto && typeof proto.createDataChannel === 'function') {
    const original = proto.createDataChannel;
    proto.createDataChannel = function (label, options) {
      const channel = original.apply(this, arguments);
      if (label === 'input') {
        inputChannels.push(channel);
        channel.addEventListener('open', notifyChannel);
        channel.addEventListener('close', () => {
          const index = inputChannels.indexOf(channel);
          if (index >= 0) inputChannels.splice(index, 1);
          notifyChannel();
        });
      }
      return channel;
    };
  }

  // Binary key frame, identical to sendKey() in web/input-sender.js:
  // [0]=0x05 down / 0x06 up, [1]=modifiers (1 Shift, 2 Ctrl, 4 Alt, 8 Meta, 16 CapsLock),
  // [2]=repeat, [3]=byte length of code, [4...]=UTF-8 DOM KeyboardEvent.code.
  function key(code, down, modifiers, repeat) {
    const channel = openInputChannel();
    if (!channel || typeof code !== 'string') return false;
    const bytes = encoder.encode(code);
    if (bytes.length === 0 || bytes.length > 255) return false;
    const frame = new Uint8Array(4 + bytes.length);
    frame[0] = down ? BIN_KEY_DOWN : BIN_KEY_UP;
    frame[1] = (modifiers || 0) & 0xff;
    frame[2] = repeat ? 1 : 0;
    frame[3] = bytes.length;
    frame.set(bytes, 4);
    channel.send(frame);
    return true;
  }

  // Unicode text, identical to the soft-keyboard path in web/input-touch.js
  // ({ type: 'text', text } JSON, at most 1024 UTF-16 units per message).
  function text(value) {
    const channel = openInputChannel();
    if (!channel || typeof value !== 'string' || !value) return false;
    let chunk = '';
    for (const character of value) {
      if (chunk.length + character.length > 1024) {
        channel.send(JSON.stringify({ type: 'text', text: chunk }));
        chunk = '';
      }
      chunk += character;
    }
    if (chunk) channel.send(JSON.stringify({ type: 'text', text: chunk }));
    return true;
  }

  function currentDisplayId() {
    const parts = location.pathname.split('/');
    if (parts[1] === 'display') return decodeURIComponent(parts[2] || '');
    try {
      return localStorage.getItem('tailremote.lastDisplay');
    } catch {
      return null;
    }
  }

  async function status() {
    const response = await window.fetch('/api/status', { cache: 'no-store' });
    if (!response.ok) throw new Error('status ' + response.status);
    const data = await response.json();
    const displays = Array.isArray(data.displays) ? data.displays : [];
    return {
      name: String(data.name || ''),
      platform: String(data.platform || ''),
      current: currentDisplayId() || '',
      displays: displays.map((d) => ({
        id: String(d.id),
        name: String(d.name || d.id),
        width: Number(d.width) || 0,
        height: Number(d.height) || 0,
        primary: Boolean(d.primary),
        isVirtual: Boolean(d.isVirtual),
      })),
    };
  }

  // Same route the page itself uses (app.js listens for popstate and reloads the
  // selection from /display/<id>, switching the running session when it can).
  function selectDisplay(id) {
    const path = '/display/' + encodeURIComponent(id);
    if (location.pathname === path) return true;
    history.pushState(null, '', path);
    window.dispatchEvent(new PopStateEvent('popstate'));
    return true;
  }

  // The native app provides its own keyboard button, so hide the page's one,
  // which cannot reliably raise the iOS keyboard.
  function installStyle() {
    if (document.getElementById('trNativeStyle')) return;
    const style = document.createElement('style');
    style.id = 'trNativeStyle';
    style.textContent = '#dockKeyboard{display:none!important}';
    (document.head || document.documentElement).appendChild(style);
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', installStyle, { once: true });
  } else {
    installStyle();
  }

  window.__trNative = {
    key,
    text,
    status,
    selectDisplay,
    currentDisplayId,
    isReady: () => Boolean(openInputChannel()),
  };
  post({ type: 'bridge' });
})();
