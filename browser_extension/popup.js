const box = document.getElementById('status');
const text = document.getElementById('text');
const hint = document.getElementById('hint');
const devicesList = document.getElementById('devices');
const site = document.getElementById('site');
const siteToggle = document.getElementById('site-toggle');
const siteLabel = document.getElementById('site-label');

chrome.runtime.sendMessage({ op: 'status' }, (status) => {
  if (status && status.ok) {
    box.className = 'ok';
    const version = status.hello && status.hello.version ? ` ${status.hello.version}` : '';
    text.textContent = `BikeControl${version} is running`;
    const devices = (status.hello && status.hello.devices) || [];
    devicesList.replaceChildren(
      ...devices.map((device) => {
        const item = document.createElement('li');
        item.textContent = device.kind === 'dircon' ? `${device.name} (virtual trainer)` : `${device.name} (controller)`;
        return item;
      }),
    );
    hint.textContent = devices.length
      ? 'Open your trainer app and choose one of these when it asks for a Bluetooth device.'
      : 'Turn on "Connect using the browser extension" or the trainer bridge in BikeControl.';
  } else {
    box.className = 'off';
    text.textContent = 'BikeControl is not running';
    hint.textContent =
      'Open BikeControl on this computer and turn on "Connect using the browser extension" on the trainer app page.';
  }
});

// Trainer apps not listed in the manifest: the rider allows the extension on
// the open site, and it runs there from the next page load on.
chrome.tabs.query({ active: true, currentWindow: true }, async ([tab]) => {
  let origin;
  try {
    const url = new URL(tab.url);
    if (url.protocol !== 'https:' && url.protocol !== 'http:') return;
    origin = url.origin;
  } catch (_) {
    return;
  }
  const builtIn = chrome.runtime.getManifest().content_scripts[0].matches;
  if (builtIn.some((pattern) => matchesPattern(pattern, tab.url))) return;

  const sites = await chrome.runtime.sendMessage({ op: 'sites' });
  site.hidden = false;
  siteLabel.textContent = `Use BikeControl on ${new URL(origin).host}`;
  siteToggle.checked = sites.includes(origin);
  siteToggle.addEventListener('change', async () => {
    if (siteToggle.checked) {
      const granted = await chrome.permissions.request({ origins: [`${origin}/*`] });
      if (!granted) {
        siteToggle.checked = false;
        return;
      }
      const result = await chrome.runtime.sendMessage({ op: 'enableSite', origin });
      if (!result || !result.ok) {
        siteToggle.checked = false;
        return;
      }
    } else {
      await chrome.runtime.sendMessage({ op: 'disableSite', origin });
    }
    chrome.tabs.reload(tab.id);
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
