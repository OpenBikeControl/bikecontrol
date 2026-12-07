// Runs in the extension's isolated world: relays between page.js (the page's
// own world, no extension APIs) and background.js, and shows the device
// chooser — here, where the page's scripts can't click it for the rider.
(() => {
  // Safari's `browser` returns promises everywhere; Chrome's `chrome` does too.
  const api = globalThis.browser ?? globalThis.chrome;
  const PAGE = 'bikecontrol-page';
  const EXTENSION = 'bikecontrol-extension';
  // What the page may ask for. 'approve' is the chooser's alone.
  const PAGE_OPS = new Set(['probe', 'connect', 'write', 'disconnect']);
  let port = null;

  const toPage = (message) => window.postMessage({ source: EXTENSION, ...message }, '*');

  const ensurePort = () => {
    if (port) return port;
    port = api.runtime.connect({ name: 'bikecontrol' });
    port.onMessage.addListener(toPage);
    port.onDisconnect.addListener(() => {
      port = null;
      // The service worker restarted or the extension was updated: the
      // device's connection is gone with it.
      toPage({ op: 'closed' });
    });
    return port;
  };

  // BikeControl's mark (assets/brand/bikecontrol_mark.svg), a constant.
  const MARK_SVG = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="97 79 830 830"><g transform="translate(0.000000,1024.000000) scale(0.100000,-0.100000)" fill="#FFFFFF" stroke="none"><path d="M4880 8685 c-420 -55 -759 -210 -1121 -512 -87 -73 -115 -121 -106 -180 14 -85 102 -163 185 -163 56 0 80 13 182 100 649 550 1538 559 2174 23 123 -104 142 -116 194 -121 149 -14 258 169 165 278 -120 143 -492 381 -733 468 -284 104 -651 145 -940 107z M4995 7964 c-309 -46 -571 -167 -759 -350 -94 -92 -96 -167 -7 -256 78 -78 155 -76 254 7 121 102 240 168 383 211 132 41 376 41 508 0 120 -36 251 -105 350 -184 44 -36 97 -71 116 -79 129 -55 285 114 224 243 -41 85 -296 260 -484 331 -157 60 -446 98 -585 77z M5069 7199 c-263 -29 -425 -332 -308 -576 30 -63 131 -163 194 -192 341 -159 697 208 530 546 -77 157 -237 242 -416 222z M1525 6844 c-104 -38 -133 -96 -184 -365 -37 -199 -58 -317 -131 -739 -55 -317 -64 -579 -30 -856 72 -591 45 -890 -112 -1228 -73 -156 -75 -224 -9 -328 58 -91 199 -133 329 -97 184 51 337 457 374 992 12 187 4 358 -34 695 -38 341 6 494 162 561 l50 22 1048 -3 1047 -3 80 -23 c207 -57 363 -177 443 -342 69 -141 74 -171 79 -473 6 -316 7 -312 -81 -363 -371 -217 -581 -582 -579 -1009 1 -397 188 -739 524 -960 57 -38 109 -72 114 -77 6 -5 12 -72 15 -149 l5 -141 33 -29 33 -30 425 3 426 3 24 28 c22 26 24 36 24 150 1 77 5 130 13 144 7 12 62 54 122 94 723 477 711 1506 -22 1957 -51 31 -97 67 -103 80 -13 30 -13 489 1 568 49 276 233 470 519 546 l85 23 1050 0 1050 0 47 -27 c146 -87 180 -230 138 -593 -57 -498 -30 -922 80 -1255 97 -296 190 -400 358 -400 106 0 148 15 209 76 97 96 104 184 30 344 -153 327 -192 698 -126 1180 45 330 35 575 -46 1035 -160 918 -153 886 -226 949 -73 62 -209 73 -316 26 -131 -58 -143 -111 -93 -437 38 -250 38 -266 1 -304 l-29 -29 -3222 0 -3221 0 -24 24 c-40 40 -40 67 -7 301 38 264 39 306 9 360 -54 95 -229 144 -352 99z m3805 -2609 c602 -143 913 -757 673 -1330 -174 -415 -664 -664 -1097 -557 -859 213 -1019 1349 -252 1786 196 112 463 151 676 101z M5094 3980 c-48 -19 -54 -43 -54 -216 l0 -162 -169 -4 c-163 -3 -170 -4 -195 -27 -18 -17 -26 -35 -26 -58 0 -81 31 -93 236 -93 l154 0 0 -155 c0 -152 1 -156 25 -180 16 -17 35 -25 60 -25 25 0 44 8 60 25 24 24 25 28 25 180 l0 155 149 0 c82 0 162 5 180 11 45 16 66 59 50 106 -17 54 -51 63 -229 63 l-150 0 0 164 c0 157 -1 166 -22 190 -26 29 -63 39 -94 26z M4662 2870 c-34 -14 -57 -71 -46 -112 19 -68 23 -69 527 -66 l449 3 24 28 c32 37 32 87 0 124 l-24 28 -454 2 c-258 1 -463 -2 -476 -7z"/></g></svg>`;

  // Barlow Condensed, BikeControl's display face, from the extension itself.
  let fontLoaded = null;
  function loadFont() {
    fontLoaded ??= fetch(api.runtime.getURL('fonts/BarlowCondensed-ExtraBold.ttf'))
      .then((r) => r.arrayBuffer())
      .then((data) => {
        const face = new FontFace('BikeControl Display', data, { weight: '800' });
        document.fonts.add(face);
        return face.load();
      })
      .catch(() => {});
    return fontLoaded;
  }

  const ICONS = {
    // Lucide "gamepad-2" and "bike", as in the app.
    obc: '<line x1="6" x2="10" y1="11" y2="11"/><line x1="8" x2="8" y1="9" y2="13"/><line x1="15" x2="15.01" y1="12" y2="12"/><line x1="18" x2="18.01" y1="10" y2="10"/><path d="M17.32 5H6.68a4 4 0 0 0-3.978 3.59c-.006.052-.01.101-.017.152C2.604 9.416 2 14.456 2 16a3 3 0 0 0 3 3c1 0 1.5-.5 2-1l1.414-1.414A2 2 0 0 1 9.828 16h4.344a2 2 0 0 1 1.414.586L17 18c.5.5 1 1 2 1a3 3 0 0 0 3-3c0-1.545-.604-6.584-.685-7.258-.007-.05-.011-.1-.017-.151A4 4 0 0 0 17.32 5z"/>',
    dircon: '<circle cx="18.5" cy="17.5" r="3.5"/><circle cx="5.5" cy="17.5" r="3.5"/><circle cx="15" cy="5" r="1"/><path d="M12 17.5V14l-3-3 4-3 2 3h2"/>',
  };

  function svgFrom(markup) {
    const doc = new DOMParser().parseFromString(markup, 'image/svg+xml');
    return document.importNode(doc.documentElement, true);
  }

  function icon(kind) {
    return svgFrom(
      `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${ICONS[kind]}</svg>`,
    );
  }

  const STYLE = `
    :host { all: initial; }
    .scrim { position: fixed; inset: 0; display: flex; align-items: center; justify-content: center; padding: 16px;
      background: rgba(16, 19, 24, .55); font: 15px/1.4 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, system-ui, sans-serif;
      --page: #F2F2F7; --card: #FFFFFF; --fg: #1C1C1E; --muted: #636366; --border: #DCDCE0; --hover: #E9E9EE;
      --accent: #0E74B7; --accent-text: #0C6AA8; --ring: rgba(14, 116, 183, .35); --shadow: 0 1px 2px rgba(14, 50, 80, .06), 0 4px 14px rgba(14, 50, 80, .08); }
    @media (prefers-color-scheme: dark) {
      .scrim { background: rgba(0, 0, 0, .6); --page: #101318; --card: #1B1F25; --fg: #FFFFFF; --muted: #A3A3A3; --border: #2A3038;
        --hover: #262B33; --accent: #4DA9E8; --accent-text: #4DA9E8; --ring: rgba(77, 169, 232, .4); --shadow: none; }
    }
    .sheet { width: min(400px, 100%); border-radius: 18px; overflow: hidden; background: var(--page); color: var(--fg);
      box-shadow: 0 24px 64px rgba(0, 0, 0, .35); animation: rise .18s ease-out; }
    @keyframes rise { from { opacity: 0; transform: translateY(8px) scale(.98); } }
    @media (prefers-reduced-motion: reduce) { .sheet { animation: none; } }
    .band { position: relative; padding: 18px 20px 16px; color: #fff; overflow: hidden;
      background: linear-gradient(135deg, #0E74B7 0%, #0E9297 100%); }
    .band::after { content: ""; position: absolute; right: -40px; top: -60px; width: 200px; height: 200px; border-radius: 50%;
      border: 28px solid rgba(255, 255, 255, .07); }
    .brand { display: flex; align-items: center; gap: 8px; }
    .brand svg { width: 22px; height: 22px; flex: none; }
    .wordmark { font: 800 20px/1 "BikeControl Display", "Barlow Condensed", "Arial Narrow", sans-serif; letter-spacing: .01em; }
    .band p { margin: 10px 0 0; font-size: 14px; color: rgba(255, 255, 255, .88); }
    .body { padding: 14px; display: flex; flex-direction: column; gap: 8px; }
    .label { margin: 2px 6px 2px; font-size: 12px; font-weight: 600; letter-spacing: .04em; text-transform: uppercase; color: var(--muted); }
    button { font: inherit; color: inherit; cursor: pointer; border: 0; background: none; -webkit-tap-highlight-color: transparent; }
    .sheet:focus { outline: none; }
    button:focus-visible { outline: 3px solid var(--ring); outline-offset: 2px; }
    .device { display: flex; align-items: center; gap: 12px; width: 100%; padding: 12px 14px; text-align: left;
      border-radius: 12px; background: var(--card); box-shadow: var(--shadow); border: 1px solid transparent; transition: background .12s; }
    @media (prefers-color-scheme: dark) { .device { border-color: var(--border); } }
    .device:hover { background: var(--hover); }
    .glyph { display: grid; place-items: center; flex: none; width: 38px; height: 38px; border-radius: 10px; color: #fff;
      background: linear-gradient(135deg, #0E74B7, #0E9297); }
    .glyph svg { width: 20px; height: 20px; }
    .text { min-width: 0; flex: 1; }
    .name { display: block; font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    .detail { display: block; font-size: 13px; color: var(--muted); }
    .chevron { color: var(--muted); font-size: 20px; line-height: 1; }
    .footer { display: flex; justify-content: space-between; gap: 8px; padding: 2px 14px 14px; }
    .link { padding: 8px 6px; border-radius: 8px; font-size: 14px; font-weight: 500; color: var(--accent-text); }
    .link.quiet { color: var(--muted); }
    .link:hover { text-decoration: underline; }
  `;

  /** Lets the rider pick one of [candidates], Chrome's chooser, or nothing. */
  function showChooser(candidates, canChooseOther) {
    loadFont();
    return new Promise((resolve) => {
      const host = document.createElement('div');
      const hostStyle = 'position: fixed; inset: 0px; z-index: 2147483647;';
      host.style.cssText = hostStyle;
      const root = host.attachShadow({ mode: 'closed' });
      const style = document.createElement('style');
      style.textContent = STYLE;

      const el = (tag, className, text) => {
        const node = document.createElement(tag);
        if (className) node.className = className;
        if (text !== undefined) node.textContent = text;
        return node;
      };

      const scrim = el('div', 'scrim');
      const sheet = el('div', 'sheet');
      sheet.setAttribute('role', 'dialog');
      sheet.setAttribute('aria-modal', 'true');
      sheet.setAttribute('aria-labelledby', 'bc-title');

      const band = el('div', 'band');
      const brand = el('div', 'brand');
      const wordmark = el('span', 'wordmark', 'BikeControl');
      wordmark.id = 'bc-title';
      brand.append(svgFrom(MARK_SVG), wordmark);
      const lede = el('p', null, `${location.hostname} wants to connect to a Bluetooth device.`);
      band.append(brand, lede);

      const body = el('div', 'body');
      body.append(el('div', 'label', 'From BikeControl on this computer'));
      const devices = candidates.map((info) => {
        const button = el('button', 'device');
        button.type = 'button';
        const glyph = el('span', 'glyph');
        glyph.append(icon(info.kind));
        const text = el('span', 'text');
        text.append(
          el('span', 'name', info.name),
          el('span', 'detail', info.kind === 'dircon' ? 'Virtual trainer · virtual shifting' : 'Controller'),
        );
        button.append(glyph, text, el('span', 'chevron', '›'));
        return [button, info];
      });
      body.append(...devices.map(([button]) => button));

      const footer = el('div', 'footer');
      const cancel = el('button', 'link quiet', 'Cancel');
      cancel.type = 'button';
      let other = null;
      if (canChooseOther) {
        other = el('button', 'link', 'Another Bluetooth device…');
        other.type = 'button';
        footer.append(other, cancel);
      } else {
        footer.append(el('span'), cancel);
      }
      sheet.append(band, body, footer);
      scrim.append(sheet);
      root.append(style, scrim);

      // Against clickjacking: the page can restyle, cover or move the
      // chooser. A choice counts only when it is the rider's (isTrusted),
      // comes after the chooser has been on screen a moment, the chooser is
      // really visible (Intersection Observer v2: not hidden, transparent,
      // transformed or covered; without it, only a pointer click on the
      // chooser counts), and a keyboard choice comes from a key pressed after
      // the chooser opened — not one held down from typing into the page.
      const shownAt = performance.now();
      let visible = null; // null: this browser can't tell
      const visibility = new IntersectionObserver(
        (entries) => {
          const entry = entries[entries.length - 1];
          visible = 'isVisible' in entry ? entry.isVisible : null;
        },
        { trackVisibility: true, delay: 100 },
      );
      let freshKey = false;
      root.addEventListener('keydown', (event) => {
        if (event.isTrusted && !event.repeat) freshKey = true;
        if (event.key === 'Escape' && event.isTrusted) finish(null);
      });
      const untouched = () => {
        if (!host.isConnected || host.style.cssText !== hostStyle) return false;
        for (let node = host; node; node = node.parentElement) {
          const css = getComputedStyle(node);
          if (css.opacity !== '1' || css.visibility === 'hidden' || css.display === 'none') return false;
          if (css.filter !== 'none' || (node !== host && css.transform !== 'none')) return false;
        }
        return true;
      };
      const accepted = (event) => {
        if (!event.isTrusted || performance.now() - shownAt < 500) return false;
        if (visible === false || !untouched()) return false;
        const pointer = event.detail > 0;
        if (pointer) {
          // A pointer click must hit the chooser, not something laid over it.
          return document.elementFromPoint(event.clientX, event.clientY) === host;
        }
        return visible === true && freshKey;
      };

      // Taken off the page: the same as Cancel.
      const removal = new MutationObserver(() => {
        if (!host.isConnected) finish(null);
      });
      let finished = false;
      const finish = (choice) => {
        if (finished) return;
        finished = true;
        visibility.disconnect();
        removal.disconnect();
        host.remove();
        resolve(choice);
      };

      for (const [button, info] of devices) {
        button.addEventListener('click', (event) => accepted(event) && finish(info));
      }
      other?.addEventListener('click', (event) => accepted(event) && finish('other'));
      cancel.addEventListener('click', (event) => event.isTrusted && finish(null));
      scrim.addEventListener('click', (event) => {
        if (event.target === scrim && event.isTrusted) finish(null);
      });

      (document.body || document.documentElement).appendChild(host);
      visibility.observe(sheet);
      removal.observe(document.documentElement, { childList: true, subtree: true });
      // Focus the dialog itself, not a device: Enter alone never picks one.
      sheet.tabIndex = -1;
      sheet.focus({ preventScroll: true });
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
      // The list comes from BikeControl itself; the page's candidates only
      // narrow it down, so a page can't name or invent devices here.
      const wanted = new Set(candidates.map((c) => String(c && c.id)));
      const status = await api.runtime.sendMessage({ op: 'status' });
      const offered = (status && status.ok && status.hello && status.hello.devices) || [];
      const shown = offered
        .filter((d) => wanted.has(String(d.id)))
        .map((d) => ({ id: String(d.id), name: String(d.name), kind: d.kind === 'dircon' ? 'dircon' : 'obc' }));
      if (shown.length === 0) {
        toPage({ op: 'choose', id, ok: false });
        return;
      }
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
