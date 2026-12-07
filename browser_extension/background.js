// Carries a page's virtual BikeControl devices to the BikeControl app over
// loopback WebSockets (see lib/bluetooth/devices/openbikecontrol/obc_browser_emulator.dart).
//
// One port per page (bridge.js); one WebSocket per connected virtual device,
// keyed by the page's connection id.
// Safari's `browser` returns promises everywhere; Chrome's `chrome` does too.
const api = globalThis.browser ?? globalThis.chrome;

const BIKECONTROL_URL = 'ws://127.0.0.1:36880';
const PROBE_TIMEOUT_MS = 1500;
// A WebSocket message every 20 s keeps an MV3 service worker alive.
const KEEPALIVE_MS = 20000;

function probeSocket() {
  return new Promise((resolve) => {
    let settled = false;
    let ws;
    const done = (result) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      try { ws?.close(); } catch (_) {}
      resolve(result);
    };
    const timer = setTimeout(() => done({ ok: false, error: 'BikeControl did not answer' }), PROBE_TIMEOUT_MS);
    try {
      ws = new WebSocket(`${BIKECONTROL_URL}?probe=1`);
    } catch (e) {
      done({ ok: false, error: String(e) });
      return;
    }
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

// A failed WebSocket doesn't say why. A plain request to the same port does:
// any HTTP answer means BikeControl runs but turned this browser away (an
// older BikeControl that doesn't know this browser's extensions yet).
async function probe() {
  const result = await probeSocket();
  if (result.ok) return result;
  try {
    await fetch(BIKECONTROL_URL.replace(/^ws/, 'http'), { cache: 'no-store' });
    return { ok: false, refused: true, error: 'BikeControl is running but refused the connection from this browser. Update BikeControl to the latest version.' };
  } catch (_) {
    return { ok: false, error: result.error || 'BikeControl is not running on this computer, or "Connect using the browser extension" is off.' };
  }
}

// Devices the rider picked in the chooser, per site. A page reaches only
// those: the chooser runs in bridge.js, where page scripts can't click it.
const APPROVED_KEY = 'approved';

// Kept in memory too: a page connects right after the rider picks, before
// the storage write has landed.
const approvedNow = new Map(); // origin -> Set of targets

async function approvedTargets(origin) {
  const { [APPROVED_KEY]: approved = {} } = await api.storage.local.get(APPROVED_KEY);
  return [...(approved[origin] || []), ...(approvedNow.get(origin) || [])];
}

async function approve(origin, target) {
  if (!approvedNow.has(origin)) approvedNow.set(origin, new Set());
  approvedNow.get(origin).add(target);
  const { [APPROVED_KEY]: approved = {} } = await api.storage.local.get(APPROVED_KEY);
  const list = approved[origin] || [];
  if (!list.includes(target)) approved[origin] = [...list, target];
  await api.storage.local.set({ [APPROVED_KEY]: approved });
}

api.runtime.onConnect.addListener((port) => {
  if (port.name !== 'bikecontrol') return;
  const origin = port.sender && port.sender.origin;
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
      case 'approve': {
        if (origin && typeof message.target === 'string') await approve(origin, message.target);
        break;
      }
      case 'connect': {
        const { conn, target } = message;
        if (!origin || typeof target !== 'string' || !(await approvedTargets(origin)).includes(target)) {
          post({ op: 'connect', id: message.id, ok: false, error: 'Choose the device in the BikeControl window first.' });
          break;
        }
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
  const scripts = await api.scripting.getRegisteredContentScripts();
  return scripts.filter((s) => s.id.startsWith('site:') && s.world === 'MAIN').map((s) => s.id.slice(5));
}

// https only: a script injected into a plain-http page could be swapped by
// anyone on the network.
const isSiteOrigin = (origin) => typeof origin === 'string' && /^https:\/\/[a-z0-9.-]+(:\d+)?$/.test(origin);

async function enableSite(origin) {
  if (!isSiteOrigin(origin)) throw new Error('Only https sites can use BikeControl');
  const matches = [`${origin}/*`];
  const existing = await registeredSites();
  if (existing.includes(origin)) return;
  await api.scripting.registerContentScripts([
    { id: siteScriptId(origin), matches, js: ['page.js'], world: 'MAIN', runAt: 'document_start', allFrames: true },
    { id: `${siteScriptId(origin)}:bridge`, matches, js: ['bridge.js'], runAt: 'document_start', allFrames: true },
  ]);
}

async function disableSite(origin) {
  if (!isSiteOrigin(origin)) return;
  const ids = [siteScriptId(origin), `${siteScriptId(origin)}:bridge`];
  try { await api.scripting.unregisterContentScripts({ ids }); } catch (_) {}
  try { await api.permissions.remove({ origins: [`${origin}/*`] }); } catch (_) {}
}

// Allowing a site is finished here, not in the popup: the browser may close
// the popup while its permission prompt is up, and then nothing after the
// prompt runs there. The popup says which tab asked before it prompts; the
// site's scripts are registered and that tab reloaded by whichever arrives
// first, the granted permission or the popup's own request.
const pendingSiteTabs = new Map();
const activatingSites = new Map();

// A prompt left unanswered or denied leaves its entry behind; past this age
// it no longer says which tab a grant is for.
const PENDING_SITE_MS = 2 * 60 * 1000;

function takePendingTab(origin) {
  const pending = pendingSiteTabs.get(origin);
  pendingSiteTabs.delete(origin);
  return pending && Date.now() - pending.at < PENDING_SITE_MS ? pending.tabId : undefined;
}

// A closed tab is nobody's to reload any more.
api.tabs.onRemoved?.addListener((tabId) => {
  for (const [origin, pending] of pendingSiteTabs) {
    if (pending.tabId === tabId) pendingSiteTabs.delete(origin);
  }
});

// Reloads the tab that asked, if it is still open on the site; every open
// tab of the site otherwise (the worker was restarted while the prompt was
// up, the tab went elsewhere, or the grant came from the browser's settings).
async function reloadSite(origin, tabId) {
  if (tabId != null) {
    try {
      const tab = await api.tabs.get(tabId);
      // The address is only visible with access to it; none means unknown.
      if (!tab.url || new URL(tab.url).origin === origin) {
        await api.tabs.reload(tabId);
        return;
      }
    } catch (_) {
      // Closed since: fall through to the site's open tabs.
    }
  }
  for (const tab of await api.tabs.query({ url: `${origin}/*` })) {
    try {
      await api.tabs.reload(tab.id);
    } catch (_) {
      // Closed between the query and the reload.
    }
  }
}

function activateSite(origin, tabId) {
  const running = activatingSites.get(origin);
  if (running) return running;
  const tab = takePendingTab(origin) ?? tabId;
  const work = (async () => {
    if ((await registeredSites()).includes(origin)) return;
    await enableSite(origin);
    await reloadSite(origin, tab);
  })().finally(() => activatingSites.delete(origin));
  activatingSites.set(origin, work);
  return work;
}

api.permissions?.onAdded?.addListener(async ({ origins = [] }) => {
  for (const pattern of origins) {
    const origin = pattern.replace(/\/\*$/, '');
    if (!isSiteOrigin(origin)) continue;
    try { await activateSite(origin); } catch (_) {}
  }
});

// A site permission revoked in Chrome's settings takes its scripts with it.
api.permissions?.onRemoved?.addListener(async ({ origins = [] }) => {
  for (const pattern of origins) {
    const origin = pattern.replace(/\/\*$/, '');
    try {
      await api.scripting.unregisterContentScripts({ ids: [siteScriptId(origin), `${siteScriptId(origin)}:bridge`] });
    } catch (_) {}
  }
});

// Every popup request gets an answer, also when an API is missing in this
// browser: a request left unanswered keeps the popup waiting forever.
const answer = (work, sendResponse, fallback) => {
  Promise.resolve()
    .then(work)
    .then(sendResponse, (e) => sendResponse(Array.isArray(fallback) ? fallback : { ...fallback, error: String(e) }));
  return true;
};

api.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  if (!message) return false;
  switch (message.op) {
    case 'status':
      return answer(probe, sendResponse, { ok: false });
    case 'sites':
      return answer(registeredSites, sendResponse, []);
    case 'expectSite':
      if (isSiteOrigin(message.origin)) {
        pendingSiteTabs.set(message.origin, { tabId: message.tabId, at: Date.now() });
      }
      sendResponse({ ok: true });
      return false;
    case 'forgetSite':
      // The rider said no to the permission prompt.
      pendingSiteTabs.delete(message.origin);
      sendResponse({ ok: true });
      return false;
    case 'enableSite':
      return answer(
        () => activateSite(message.origin, message.tabId).then(() => ({ ok: true })),
        sendResponse,
        { ok: false },
      );
    case 'disableSite':
      return answer(() => disableSite(message.origin).then(() => ({ ok: true })), sendResponse, { ok: false });
    default:
      return false;
  }
});
