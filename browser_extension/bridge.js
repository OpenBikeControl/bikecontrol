// Runs in the extension's isolated world: relays between page.js (the page's
// own world, no extension APIs) and background.js.
(() => {
  const PAGE = 'bikecontrol-page';
  const EXTENSION = 'bikecontrol-extension';
  let port = null;

  const toPage = (message) => window.postMessage({ source: EXTENSION, ...message }, '*');

  const ensurePort = () => {
    if (port) return port;
    port = chrome.runtime.connect({ name: 'bikecontrol' });
    port.onMessage.addListener(toPage);
    port.onDisconnect.addListener(() => {
      port = null;
      // The service worker restarted or the extension was updated: the
      // device's connection is gone with it.
      toPage({ op: 'closed' });
    });
    return port;
  };

  window.addEventListener('message', (event) => {
    if (event.source !== window) return;
    const message = event.data;
    if (!message || message.source !== PAGE) return;
    const { source, ...rest } = message;
    try {
      ensurePort().postMessage(rest);
    } catch (e) {
      port = null;
      if (rest.id !== undefined) toPage({ op: rest.op, id: rest.id, ok: false, error: String(e) });
    }
  });
})();
