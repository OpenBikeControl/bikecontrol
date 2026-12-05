// Carries a page's virtual BikeControl device to the BikeControl app over a
// loopback WebSocket (see lib/bluetooth/devices/openbikecontrol/obc_browser_emulator.dart).
//
// One port per page (bridge.js); one WebSocket per port, opened when the page
// connects the device's GATT server.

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
        done({ ok: true });
      }
    };
    ws.onerror = () => done({ ok: false });
    ws.onclose = () => done({ ok: false });
  });
}

chrome.runtime.onConnect.addListener((port) => {
  if (port.name !== 'bikecontrol') return;
  let ws = null;
  let keepAlive = null;

  const closeSocket = () => {
    clearInterval(keepAlive);
    keepAlive = null;
    if (ws) {
      const old = ws;
      ws = null;
      old.onclose = null;
      try { old.close(); } catch (_) {}
    }
  };

  const post = (message) => {
    try { port.postMessage(message); } catch (_) {}
  };

  port.onMessage.addListener(async (message) => {
    switch (message.op) {
      case 'probe': {
        post({ op: 'probe', id: message.id, ...(await probe()) });
        break;
      }
      case 'connect': {
        closeSocket();
        const socket = new WebSocket(BIKECONTROL_URL);
        socket.binaryType = 'arraybuffer';
        ws = socket;
        let opened = false;
        socket.onopen = () => {
          opened = true;
          keepAlive = setInterval(() => {
            if (socket.readyState === WebSocket.OPEN) socket.send('ping');
          }, KEEPALIVE_MS);
          post({ op: 'connect', id: message.id, ok: true });
        };
        socket.onmessage = (event) => {
          if (typeof event.data === 'string') return; // hello
          post({ op: 'notify', data: Array.from(new Uint8Array(event.data)) });
        };
        socket.onerror = () => {};
        socket.onclose = () => {
          if (ws !== socket) return;
          closeSocket();
          if (opened) {
            post({ op: 'closed' });
          } else {
            post({ op: 'connect', id: message.id, ok: false, error: 'BikeControl is not running on this computer' });
          }
        };
        break;
      }
      case 'write': {
        if (ws && ws.readyState === WebSocket.OPEN) {
          ws.send(new Uint8Array([message.channel, ...message.data]));
          post({ op: 'write', id: message.id, ok: true });
        } else {
          post({ op: 'write', id: message.id, ok: false, error: 'GATT Server is disconnected.' });
        }
        break;
      }
      case 'disconnect': {
        closeSocket();
        break;
      }
    }
  });

  port.onDisconnect.addListener(closeSocket);
});

chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  if (message && message.op === 'status') {
    probe().then(sendResponse);
    return true;
  }
  return false;
});
