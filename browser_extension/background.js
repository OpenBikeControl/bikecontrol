// Carries a page's virtual BikeControl devices to the BikeControl app over
// loopback WebSockets (see lib/bluetooth/devices/openbikecontrol/obc_browser_emulator.dart).
//
// One port per page (bridge.js); one WebSocket per connected virtual device,
// keyed by the page's connection id.

const BIKECONTROL_URL = 'ws://127.0.0.1:36880';
const PROBE_TIMEOUT_MS = 1500;
// A WebSocket message every 20 s keeps an MV3 service worker alive.
const KEEPALIVE_MS = 20000;

function probe() {
  return new Promise((resolve) => {
    let settled = false;
    const done = (result) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      try { ws.close(); } catch (_) {}
      resolve(result);
    };
    const ws = new WebSocket(`${BIKECONTROL_URL}?probe=1`);
    const timer = setTimeout(() => done({ ok: false }), PROBE_TIMEOUT_MS);
    ws.onmessage = (event) => {
      try {
        done({ ok: true, hello: JSON.parse(event.data) });
      } catch (_) {
        done({ ok: true, hello: { devices: [] } });
      }
    };
    ws.onerror = () => done({ ok: false });
    ws.onclose = () => done({ ok: false });
  });
}

chrome.runtime.onConnect.addListener((port) => {
  if (port.name !== 'bikecontrol') return;
  const sockets = new Map(); // conn -> { ws, keepAlive }

  const post = (message) => {
    try { port.postMessage(message); } catch (_) {}
  };

  const close = (conn) => {
    const entry = sockets.get(conn);
    if (!entry) return;
    sockets.delete(conn);
    clearInterval(entry.keepAlive);
    entry.ws.onclose = null;
    try { entry.ws.close(); } catch (_) {}
  };

  port.onMessage.addListener(async (message) => {
    switch (message.op) {
      case 'probe': {
        post({ op: 'probe', id: message.id, ...(await probe()) });
        break;
      }
      case 'connect': {
        const { conn, target } = message;
        close(conn);
        const socket = new WebSocket(`${BIKECONTROL_URL}?target=${encodeURIComponent(target)}`);
        socket.binaryType = 'arraybuffer';
        const entry = { ws: socket, keepAlive: null };
        sockets.set(conn, entry);
        let opened = false;
        socket.onopen = () => {
          opened = true;
          entry.keepAlive = setInterval(() => {
            if (socket.readyState === WebSocket.OPEN) socket.send('ping');
          }, KEEPALIVE_MS);
          post({ op: 'connect', id: message.id, ok: true });
        };
        socket.onmessage = (event) => {
          if (typeof event.data === 'string') return; // hello
          post({ op: 'data', conn, data: Array.from(new Uint8Array(event.data)) });
        };
        socket.onerror = () => {};
        socket.onclose = (event) => {
          if (sockets.get(conn) !== entry) return;
          close(conn);
          if (opened) {
            post({ op: 'closed', conn });
          } else {
            const error = event.reason || 'BikeControl is not running on this computer';
            post({ op: 'connect', id: message.id, ok: false, error });
          }
        };
        break;
      }
      case 'write': {
        const entry = sockets.get(message.conn);
        if (entry && entry.ws.readyState === WebSocket.OPEN) {
          entry.ws.send(new Uint8Array(message.data));
          if (message.id !== undefined) post({ op: 'write', id: message.id, ok: true });
        } else if (message.id !== undefined) {
          post({ op: 'write', id: message.id, ok: false, error: 'GATT Server is disconnected.' });
        }
        break;
      }
      case 'disconnect': {
        close(message.conn);
        break;
      }
    }
  });

  port.onDisconnect.addListener(() => {
    for (const conn of [...sockets.keys()]) close(conn);
  });
});

// --- popup: status and "use BikeControl on this site" ----------------------

const siteScriptId = (origin) => `site:${origin}`;

async function registeredSites() {
  const scripts = await chrome.scripting.getRegisteredContentScripts();
  return scripts.filter((s) => s.id.startsWith('site:') && s.world === 'MAIN').map((s) => s.id.slice(5));
}

async function enableSite(origin) {
  const matches = [`${origin}/*`];
  const existing = await registeredSites();
  if (existing.includes(origin)) return;
  await chrome.scripting.registerContentScripts([
    { id: siteScriptId(origin), matches, js: ['page.js'], world: 'MAIN', runAt: 'document_start', allFrames: true },
    { id: `${siteScriptId(origin)}:bridge`, matches, js: ['bridge.js'], runAt: 'document_start', allFrames: true },
  ]);
}

async function disableSite(origin) {
  const ids = [siteScriptId(origin), `${siteScriptId(origin)}:bridge`];
  try { await chrome.scripting.unregisterContentScripts({ ids }); } catch (_) {}
  try { await chrome.permissions.remove({ origins: [`${origin}/*`] }); } catch (_) {}
}

// A site permission revoked in Chrome's settings takes its scripts with it.
chrome.permissions.onRemoved.addListener(async ({ origins = [] }) => {
  for (const pattern of origins) {
    const origin = pattern.replace(/\/\*$/, '');
    try {
      await chrome.scripting.unregisterContentScripts({ ids: [siteScriptId(origin), `${siteScriptId(origin)}:bridge`] });
    } catch (_) {}
  }
});

chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  if (!message) return false;
  if (message.op === 'status') {
    probe().then(sendResponse);
    return true;
  }
  if (message.op === 'sites') {
    registeredSites().then(sendResponse);
    return true;
  }
  if (message.op === 'enableSite') {
    enableSite(message.origin).then(() => sendResponse({ ok: true }), (e) => sendResponse({ ok: false, error: String(e) }));
    return true;
  }
  if (message.op === 'disableSite') {
    disableSite(message.origin).then(() => sendResponse({ ok: true }));
    return true;
  }
  return false;
});
