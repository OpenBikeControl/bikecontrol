// Runs in the extension's isolated world: relays between page.js (the page's
// own world, no extension APIs) and background.js, and shows the device
// chooser — here, where the page's scripts can't click it for the rider.
(() => {
  const PAGE = 'bikecontrol-page';
  const EXTENSION = 'bikecontrol-extension';
  // What the page may ask for. 'approve' is the chooser's alone.
  const PAGE_OPS = new Set(['probe', 'connect', 'write', 'disconnect']);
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

  /** Lets the rider pick one of [candidates], Chrome's chooser, or nothing. */
  function showChooser(candidates, canChooseOther) {
    return new Promise((resolve) => {
      const host = document.createElement('div');
      host.style.cssText = 'position:fixed;inset:0;z-index:2147483647;';
      const root = host.attachShadow({ mode: 'closed' });
      const style = document.createElement('style');
      style.textContent = `
        .scrim { position: fixed; inset: 0; background: rgba(0,0,0,.45); display: flex; align-items: center; justify-content: center; font: 14px/1.4 system-ui, -apple-system, sans-serif; }
        .card { background: #fff; color: #111; border-radius: 14px; padding: 20px; width: min(380px, calc(100vw - 32px)); box-shadow: 0 12px 40px rgba(0,0,0,.3); }
        h2 { font-size: 16px; margin: 0 0 4px; }
        p { margin: 0 0 12px; opacity: .7; }
        button { display: block; width: 100%; padding: 11px 14px; margin-top: 8px; border-radius: 10px; font: inherit; cursor: pointer; border: 1px solid transparent; text-align: left; }
        .device { background: #ff6a00; color: #fff; font-weight: 600; }
        .device small { display: block; font-weight: 400; opacity: .85; }
        .other { background: transparent; color: #111; border-color: #ddd; }
        .cancel { background: transparent; color: inherit; border: none; opacity: .6; text-align: center; }
        @media (prefers-color-scheme: dark) { .card { background: #1c1c1e; color: #f2f2f7; } .other { color: #f2f2f7; border-color: #3a3a3c; } }
      `;
      const scrim = document.createElement('div');
      scrim.className = 'scrim';
      const card = document.createElement('div');
      card.className = 'card';
      card.setAttribute('role', 'dialog');
      card.setAttribute('aria-modal', 'true');
      const title = document.createElement('h2');
      title.textContent = 'Choose a device';
      const lede = document.createElement('p');
      lede.textContent = 'From BikeControl on this computer:';
      card.append(title, lede);

      const finish = (choice) => {
        host.remove();
        resolve(choice);
      };
      const buttons = candidates.map((info) => {
        const button = document.createElement('button');
        button.className = 'device';
        button.textContent = info.name;
        const detail = document.createElement('small');
        detail.textContent = info.kind === 'dircon' ? 'Virtual trainer with virtual shifting' : 'Controller';
        button.append(detail);
        button.addEventListener('click', (event) => event.isTrusted && finish(info));
        return button;
      });
      card.append(...buttons);
      if (canChooseOther) {
        const other = document.createElement('button');
        other.className = 'other';
        other.textContent = 'Another Bluetooth device…';
        other.addEventListener('click', (event) => event.isTrusted && finish('other'));
        card.append(other);
      }
      const cancel = document.createElement('button');
      cancel.className = 'cancel';
      cancel.textContent = 'Cancel';
      cancel.addEventListener('click', (event) => event.isTrusted && finish(null));
      card.append(cancel);
      scrim.append(card);
      scrim.addEventListener('click', (event) => {
        if (event.isTrusted && event.target === scrim) finish(null);
      });
      root.append(style, scrim);
      (document.body || document.documentElement).appendChild(host);
      buttons[0]?.focus();
    });
  }

  let choosing = false;

  async function choose({ id, candidates, canChooseOther }) {
    if (choosing || !Array.isArray(candidates) || candidates.length === 0) {
      toPage({ op: 'choose', id, ok: false });
      return;
    }
    choosing = true;
    try {
      const shown = candidates.map((c) => ({ id: String(c.id), name: String(c.name), kind: c.kind === 'dircon' ? 'dircon' : 'obc' }));
      const choice = await showChooser(shown, !!canChooseOther);
      if (choice && choice !== 'other') ensurePort().postMessage({ op: 'approve', target: choice.id });
      toPage({ op: 'choose', id, ok: true, choice: choice === 'other' ? 'other' : choice ? choice.id : null });
    } finally {
      choosing = false;
    }
  }

  window.addEventListener('message', (event) => {
    if (event.source !== window) return;
    const message = event.data;
    if (!message || message.source !== PAGE) return;
    const { source, ...rest } = message;
    if (rest.op === 'choose') {
      choose(rest);
      return;
    }
    if (!PAGE_OPS.has(rest.op)) return;
    try {
      ensurePort().postMessage(rest);
    } catch (e) {
      port = null;
      if (rest.id !== undefined) toPage({ op: rest.op, id: rest.id, ok: false, error: String(e) });
    }
  });
})();
