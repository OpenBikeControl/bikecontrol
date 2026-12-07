// Safari's `browser` returns promises everywhere; Chrome's `chrome` does too.
const api = globalThis.browser ?? globalThis.chrome;
const state = document.getElementById('state');
const stateText = document.getElementById('state-text');
const running = document.getElementById('running');
const runningNote = document.getElementById('running-note');
const setup = document.getElementById('setup');
const devicesList = document.getElementById('devices');
const site = document.getElementById('site');
const siteToggle = document.getElementById('site-toggle');
const siteLabel = document.getElementById('site-label');
document.getElementById('version').textContent = `v${api.runtime.getManifest().version}`;

const ICONS = {
  // Lucide "gamepad-2" and "bike", as in the app and the device chooser.
  obc: '<line x1="6" x2="10" y1="11" y2="11"/><line x1="8" x2="8" y1="9" y2="13"/><line x1="15" x2="15.01" y1="12" y2="12"/><line x1="18" x2="18.01" y1="10" y2="10"/><path d="M17.32 5H6.68a4 4 0 0 0-3.978 3.59c-.006.052-.01.101-.017.152C2.604 9.416 2 14.456 2 16a3 3 0 0 0 3 3c1 0 1.5-.5 2-1l1.414-1.414A2 2 0 0 1 9.828 16h4.344a2 2 0 0 1 1.414.586L17 18c.5.5 1 1 2 1a3 3 0 0 0 3-3c0-1.545-.604-6.584-.685-7.258-.007-.05-.011-.1-.017-.151A4 4 0 0 0 17.32 5z"/>',
  dircon: '<circle cx="18.5" cy="17.5" r="3.5"/><circle cx="5.5" cy="17.5" r="3.5"/><circle cx="15" cy="5" r="1"/><path d="M12 17.5V14l-3-3 4-3 2 3h2"/>',
};

function icon(kind) {
  const markup = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${ICONS[kind]}</svg>`;
  return document.importNode(new DOMParser().parseFromString(markup, 'image/svg+xml').documentElement, true);
}

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

// Asks the background, and gives up after a moment: an unanswered request
// must not leave the popup on "Looking for BikeControl…".
function ask(message, fallback, timeoutMs = 3000) {
  return Promise.race([
    Promise.resolve()
      .then(() => api.runtime.sendMessage(message))
      .catch((e) => ({ ...fallback, error: String(e) })),
    new Promise((resolve) => setTimeout(() => resolve({ ...fallback, error: "The extension's background did not answer." }), timeoutMs)),
  ]);
}

// Safari keeps the popup hidden, and its timers stopped, while a request
// from it is unanswered: ask only once the popup shows.
function whenVisible(work) {
  if (document.visibilityState === 'visible') {
    work();
    return;
  }
  const onChange = () => {
    if (document.visibilityState !== 'visible') return;
    document.removeEventListener('visibilitychange', onChange);
    work();
  };
  document.addEventListener('visibilitychange', onChange);
}

whenVisible(() => ask({ op: 'status' }, { ok: false }).then((status) => {
  if (status && status.ok) {
    state.className = 'state ok';
    const version = status.hello && status.hello.version ? ` ${status.hello.version}` : '';
    stateText.textContent = `BikeControl${version} is running`;
    const devices = (status.hello && status.hello.devices) || [];
    running.hidden = false;
    devicesList.hidden = devices.length === 0;
    devicesList.replaceChildren(
      ...devices.map((device) => {
        const kind = device.kind === 'dircon' ? 'dircon' : 'obc';
        const row = el('div', 'device');
        const glyph = el('span', 'glyph');
        glyph.append(icon(kind));
        const text = el('span', 'text');
        text.append(el('span', 'name', device.name), el('span', 'detail', kind === 'dircon' ? 'Virtual trainer · virtual shifting' : 'Controller'));
        row.append(glyph, text);
        return row;
      }),
    );
    runningNote.textContent = devices.length
      ? 'Open your trainer app and choose one of these when it asks for a Bluetooth device.'
      : 'Turn on "Connect using the browser extension" in BikeControl, and connect your trainer for virtual shifting.';
  } else {
    state.className = 'state off';
    const detail = document.getElementById('setup-error');
    if (status && status.refused) {
      // Running, but too old to know this browser's extensions.
      stateText.textContent = 'BikeControl needs an update';
      setup.hidden = false;
      setup.querySelector('.label').hidden = true;
      setup.querySelector('ol').hidden = true;
    } else {
      stateText.textContent = 'BikeControl is not running';
      setup.hidden = false;
    }
    if (status && status.error) {
      detail.textContent = status.error;
      detail.hidden = false;
    }
  }
}));

// Trainer apps not listed in the manifest: the rider allows the extension on
// the open site, and it runs there from the next page load on.
api.tabs.query({ active: true, currentWindow: true }, async ([tab]) => {
  let origin;
  try {
    const url = new URL(tab.url);
    if (url.protocol !== 'https:') return;
    origin = url.origin;
  } catch (_) {
    return;
  }
  const builtIn = api.runtime.getManifest().content_scripts[0].matches;
  if (builtIn.some((pattern) => matchesPattern(pattern, tab.url))) return;

  const sites = await ask({ op: 'sites' }, {});
  if (!Array.isArray(sites)) return; // per-site scripts unavailable here
  site.hidden = false;
  siteLabel.textContent = new URL(origin).host;
  siteToggle.checked = sites.includes(origin);
  siteToggle.addEventListener('change', async () => {
    if (siteToggle.checked) {
      // The permission prompt can close this popup, so the background is told
      // first which tab to finish the job for. Not awaited: the prompt has to
      // open while the click still counts as the rider's.
      Promise.resolve(api.runtime.sendMessage({ op: 'expectSite', origin, tabId: tab.id })).catch(() => {});
      const granted = await api.permissions.request({ origins: [`${origin}/*`] });
      if (!granted) {
        siteToggle.checked = false;
        Promise.resolve(api.runtime.sendMessage({ op: 'forgetSite', origin })).catch(() => {});
        return;
      }
      // Registers the site and reloads the tab, unless the granted permission
      // already did.
      const result = await api.runtime.sendMessage({ op: 'enableSite', origin, tabId: tab.id });
      if (!result || !result.ok) siteToggle.checked = false;
      return;
    }
    await api.runtime.sendMessage({ op: 'disableSite', origin });
    api.tabs.reload(tab.id);
  });
});

function matchesPattern(pattern, url) {
  const [, scheme, host, path] = pattern.match(/^(\*|https?):\/\/([^/]+)(\/.*)$/);
  const target = new URL(url);
  if (scheme !== '*' && `${scheme}:` !== target.protocol) return false;
  if (host.startsWith('*.')) {
    const base = host.slice(2);
    if (target.hostname !== base && !target.hostname.endsWith(`.${base}`)) return false;
  } else if (target.hostname !== host) {
    return false;
  }
  const regex = new RegExp(`^${path.replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '.*')}$`);
  return regex.test(target.pathname);
}
