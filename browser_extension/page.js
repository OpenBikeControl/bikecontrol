// Runs in the page's own world before its scripts: adds a virtual
// "BikeControl" OpenBikeControl device to navigator.bluetooth.
//
// When the page asks for a device that may be an OpenBikeControl controller
// and BikeControl runs on this computer, a small chooser offers BikeControl
// next to Chrome's own device chooser. Everything else — the trainer, a heart
// rate strap — goes to Chrome's Web Bluetooth untouched.
(() => {
  if (window.__bikeControlObc) return;
  window.__bikeControlObc = true;

  const PAGE = 'bikecontrol-page';
  const EXTENSION = 'bikecontrol-extension';

  // OpenBikeControl BLE.md
  const OBC_SERVICE = 'd273f680-d548-419d-b9d1-fa0472345229';
  const BUTTON_STATE = 'd273f681-d548-419d-b9d1-fa0472345229';
  const HAPTIC = 'd273f682-d548-419d-b9d1-fa0472345229';
  const APP_INFO = 'd273f683-d548-419d-b9d1-fa0472345229';
  // Channel bytes of writes, see obc_browser_emulator.dart.
  const CHANNEL = { [HAPTIC]: 0x82, [APP_INFO]: 0x83 };

  const DEVICE_ID = 'bikecontrol-obc';
  const DEVICE_NAME = 'BikeControl';
  const PICKED_KEY = '__bikecontrol_obc_picked';

  // --- messaging with bridge.js --------------------------------------------

  let nextId = 1;
  const pending = new Map();
  const listeners = new Set();

  window.addEventListener('message', (event) => {
    if (event.source !== window) return;
    const message = event.data;
    if (!message || message.source !== EXTENSION) return;
    if (message.id !== undefined && pending.has(message.id)) {
      const resolve = pending.get(message.id);
      pending.delete(message.id);
      resolve(message);
      return;
    }
    for (const listener of listeners) listener(message);
  });

  function request(op, payload = {}, timeoutMs = 4000) {
    const id = nextId++;
    return new Promise((resolve) => {
      pending.set(id, resolve);
      setTimeout(() => {
        if (!pending.has(id)) return;
        pending.delete(id);
        resolve({ op, id, ok: false, error: 'BikeControl extension did not answer' });
      }, timeoutMs);
      window.postMessage({ source: PAGE, op, id, ...payload }, '*');
    });
  }

  const send = (op, payload = {}) => window.postMessage({ source: PAGE, op, ...payload }, '*');

  // --- UUIDs ---------------------------------------------------------------

  function canonicalUuid(value) {
    if (typeof value === 'number') {
      return `0000${value.toString(16).padStart(4, '0')}-0000-1000-8000-00805f9b34fb`;
    }
    const text = String(value).toLowerCase();
    if (/^[0-9a-f]{4}$/.test(text)) return `0000${text}-0000-1000-8000-00805f9b34fb`;
    if (/^[0-9a-f]{8}$/.test(text)) return `${text}-0000-1000-8000-00805f9b34fb`;
    return text;
  }

  const notFound = (what) => new DOMException(`No ${what} matching UUID found on the device.`, 'NotFoundError');
  const disconnected = () => new DOMException('GATT Server is disconnected. Cannot perform GATT operations.', 'NetworkError');

  // --- the virtual device --------------------------------------------------

  class VirtualCharacteristic extends EventTarget {
    constructor(service, uuid, properties) {
      super();
      this.service = service;
      this.uuid = uuid;
      this.properties = properties;
      this.value = null;
      this.oncharacteristicvaluechanged = null;
    }

    async getDescriptor() { throw notFound('Descriptors'); }
    async getDescriptors() { throw notFound('Descriptors'); }

    async readValue() {
      if (!this.service.device.gatt.connected) throw disconnected();
      if (!this.properties.read) throw new DOMException('GATT operation not permitted.', 'NotSupportedError');
      return this.value || new DataView(new ArrayBuffer(0));
    }

    async startNotifications() {
      if (!this.service.device.gatt.connected) throw disconnected();
      if (!this.properties.notify) throw new DOMException('GATT operation not permitted.', 'NotSupportedError');
      this._notifying = true;
      return this;
    }

    async stopNotifications() {
      this._notifying = false;
      return this;
    }

    async writeValue(value) { return this._write(value); }
    async writeValueWithResponse(value) { return this._write(value); }
    async writeValueWithoutResponse(value) { return this._write(value); }

    async _write(value) {
      if (!this.service.device.gatt.connected) throw disconnected();
      const channel = CHANNEL[this.uuid];
      if (channel === undefined) throw new DOMException('GATT operation not permitted.', 'NotSupportedError');
      const bytes = ArrayBuffer.isView(value)
        ? new Uint8Array(value.buffer, value.byteOffset, value.byteLength)
        : new Uint8Array(value);
      const reply = await request('write', { channel, data: Array.from(bytes) });
      if (!reply.ok) throw disconnected();
    }

    _deliver(bytes) {
      if (!this._notifying) return;
      this.value = new DataView(new Uint8Array(bytes).buffer);
      const event = new Event('characteristicvaluechanged', { bubbles: true });
      this.dispatchEvent(event);
      if (typeof this.oncharacteristicvaluechanged === 'function') this.oncharacteristicvaluechanged(event);
    }
  }

  class VirtualService extends EventTarget {
    constructor(device) {
      super();
      this.device = device;
      this.uuid = OBC_SERVICE;
      this.isPrimary = true;
      const notify = { broadcast: false, read: true, writeWithoutResponse: false, write: false, notify: true, indicate: false, authenticatedSignedWrites: false, reliableWrite: false, writableAuxiliaries: false };
      const write = { broadcast: false, read: false, writeWithoutResponse: true, write: true, notify: false, indicate: false, authenticatedSignedWrites: false, reliableWrite: false, writableAuxiliaries: false };
      this._characteristics = new Map([
        [BUTTON_STATE, new VirtualCharacteristic(this, BUTTON_STATE, notify)],
        [HAPTIC, new VirtualCharacteristic(this, HAPTIC, write)],
        [APP_INFO, new VirtualCharacteristic(this, APP_INFO, write)],
      ]);
    }

    async getCharacteristic(uuid) {
      if (!this.device.gatt.connected) throw disconnected();
      const characteristic = this._characteristics.get(canonicalUuid(uuid));
      if (!characteristic) throw notFound('Characteristics');
      return characteristic;
    }

    async getCharacteristics(uuid) {
      if (!this.device.gatt.connected) throw disconnected();
      if (uuid === undefined) return [...this._characteristics.values()];
      return [await this.getCharacteristic(uuid)];
    }

    async getIncludedService() { throw notFound('Services'); }
    async getIncludedServices() { throw notFound('Services'); }
  }

  class VirtualGattServer {
    constructor(device) {
      this.device = device;
      this.connected = false;
      this._service = new VirtualService(device);
    }

    async connect() {
      if (this.connected) return this;
      const reply = await request('connect', {}, 5000);
      if (!reply.ok) {
        throw new DOMException(reply.error || 'BikeControl is not running on this computer.', 'NetworkError');
      }
      this.connected = true;
      return this;
    }

    disconnect() {
      if (!this.connected) return;
      send('disconnect');
      this._onClosed();
    }

    _onClosed() {
      if (!this.connected) return;
      this.connected = false;
      for (const characteristic of this._service._characteristics.values()) characteristic._notifying = false;
      const event = new Event('gattserverdisconnected', { bubbles: true });
      this.device.dispatchEvent(event);
      if (typeof this.device.ongattserverdisconnected === 'function') this.device.ongattserverdisconnected(event);
    }

    async getPrimaryService(uuid) {
      if (!this.connected) throw disconnected();
      if (canonicalUuid(uuid) !== OBC_SERVICE) throw notFound('Services');
      return this._service;
    }

    async getPrimaryServices(uuid) {
      if (!this.connected) throw disconnected();
      if (uuid === undefined) return [this._service];
      return [await this.getPrimaryService(uuid)];
    }
  }

  class VirtualDevice extends EventTarget {
    constructor() {
      super();
      this.id = DEVICE_ID;
      this.name = DEVICE_NAME;
      this.gatt = new VirtualGattServer(this);
      this.watchingAdvertisements = false;
      this.ongattserverdisconnected = null;
      this.onadvertisementreceived = null;
    }

    async watchAdvertisements() {
      this.watchingAdvertisements = true;
      // Pages reconnecting a remembered device wait for one advertisement.
      setTimeout(() => {
        if (!this.watchingAdvertisements) return;
        const event = new Event('advertisementreceived', { bubbles: true });
        Object.assign(event, { device: this, uuids: [OBC_SERVICE], name: DEVICE_NAME, rssi: -40, txPower: null, manufacturerData: new Map(), serviceData: new Map() });
        this.dispatchEvent(event);
        if (typeof this.onadvertisementreceived === 'function') this.onadvertisementreceived(event);
      }, 50);
    }

    unwatchAdvertisements() { this.watchingAdvertisements = false; }

    async forget() {
      this.gatt.disconnect();
      try { localStorage.removeItem(PICKED_KEY); } catch (_) {}
    }
  }

  const device = new VirtualDevice();

  listeners.add((message) => {
    if (message.op === 'notify') {
      device.gatt._service._characteristics.get(BUTTON_STATE)._deliver(message.data);
    } else if (message.op === 'closed') {
      device.gatt._onClosed();
    }
  });

  // --- the chooser ---------------------------------------------------------

  /** Whether a requestDevice() call may be looking for an OpenBikeControl controller. */
  function asksForObc(options) {
    if (!options) return false;
    if (options.acceptAllDevices) return true;
    const services = [
      ...(options.optionalServices || []),
      ...(options.filters || []).flatMap((filter) => filter.services || []),
    ].map(canonicalUuid);
    if (services.includes(OBC_SERVICE)) return true;
    const names = (options.filters || []).flatMap((filter) => [filter.name, filter.namePrefix]).filter(Boolean);
    return names.some((name) => DEVICE_NAME.toLowerCase().startsWith(String(name).toLowerCase()));
  }

  function showChooser(hello, canChooseOther) {
    return new Promise((resolve) => {
      const host = document.createElement('div');
      host.style.cssText = 'position:fixed;inset:0;z-index:2147483647;';
      const root = host.attachShadow({ mode: 'closed' });
      root.innerHTML = `
        <style>
          .scrim { position: fixed; inset: 0; background: rgba(0,0,0,.45); display: flex; align-items: center; justify-content: center; font: 14px/1.4 system-ui, -apple-system, sans-serif; }
          .card { background: #fff; color: #111; border-radius: 14px; padding: 20px; width: min(360px, calc(100vw - 32px)); box-shadow: 0 12px 40px rgba(0,0,0,.3); }
          @media (prefers-color-scheme: dark) { .card { background: #1c1c1e; color: #f2f2f7; } .other { color: #f2f2f7; border-color: #3a3a3c; } }
          h2 { font-size: 16px; margin: 0 0 4px; }
          p { margin: 0 0 16px; opacity: .7; }
          button { display: block; width: 100%; padding: 11px 14px; margin-top: 8px; border-radius: 10px; font: inherit; cursor: pointer; border: 1px solid transparent; }
          .bikecontrol { background: #ff6a00; color: #fff; font-weight: 600; }
          .other { background: transparent; color: #111; border-color: #ddd; }
          .cancel { background: transparent; border: none; opacity: .6; }
        </style>
        <div class="scrim" part="scrim">
          <div class="card" role="dialog" aria-modal="true" aria-label="Choose a device">
            <h2>Choose a device</h2>
            <p class="status"></p>
            <button class="bikecontrol">Use BikeControl</button>
            <button class="other">Another Bluetooth device…</button>
            <button class="cancel">Cancel</button>
          </div>
        </div>`;
      const version = hello && typeof hello.version === 'string' ? ` ${hello.version}` : '';
      root.querySelector('.status').textContent = `BikeControl${version} is running on this computer.`;
      if (!canChooseOther) root.querySelector('.other').remove();
      const finish = (choice) => {
        host.remove();
        resolve(choice);
      };
      root.querySelector('.bikecontrol').addEventListener('click', () => finish('bikecontrol'));
      root.querySelector('.other')?.addEventListener('click', () => finish('other'));
      root.querySelector('.cancel').addEventListener('click', () => finish('cancel'));
      root.querySelector('.scrim').addEventListener('click', (event) => {
        if (event.target === event.currentTarget) finish('cancel');
      });
      (document.body || document.documentElement).appendChild(host);
      root.querySelector('.bikecontrol').focus();
    });
  }

  const userCancelled = () => new DOMException('User cancelled the requestDevice() chooser.', 'NotFoundError');

  // --- navigator.bluetooth -------------------------------------------------

  const native = navigator.bluetooth || null;
  const nativeRequestDevice = native && native.requestDevice ? native.requestDevice.bind(native) : null;
  const nativeGetDevices = native && native.getDevices ? native.getDevices.bind(native) : null;
  const nativeGetAvailability = native && native.getAvailability ? native.getAvailability.bind(native) : null;

  async function requestDevice(options) {
    if (!asksForObc(options)) {
      if (!nativeRequestDevice) throw new DOMException('Web Bluetooth is not available.', 'NotFoundError');
      return nativeRequestDevice(options);
    }
    const status = await request('probe', {}, 2500);
    if (!status.ok) {
      if (!nativeRequestDevice) throw new DOMException('BikeControl is not running on this computer.', 'NotFoundError');
      return nativeRequestDevice(options);
    }
    // Always asked, not assumed: the rider may own a real OpenBikeControl
    // controller. The click on "Another Bluetooth device…" is the user
    // gesture Chrome's own chooser needs.
    const choice = await showChooser(status.hello, !!nativeRequestDevice);
    if (choice === 'bikecontrol') {
      try { localStorage.setItem(PICKED_KEY, '1'); } catch (_) {}
      return device;
    }
    if (choice === 'other' && nativeRequestDevice) return nativeRequestDevice(options);
    throw userCancelled();
  }

  async function getDevices() {
    const devices = nativeGetDevices ? await nativeGetDevices() : [];
    let picked = false;
    try { picked = localStorage.getItem(PICKED_KEY) === '1'; } catch (_) {}
    return picked ? [...devices, device] : devices;
  }

  async function getAvailability() {
    if (nativeGetAvailability && (await nativeGetAvailability())) return true;
    const status = await request('probe', {}, 2500);
    return !!status.ok;
  }

  if (native) {
    const patch = (name, fn) => {
      try {
        Object.defineProperty(native, name, { value: fn, configurable: true, writable: true });
      } catch (_) {
        native[name] = fn;
      }
    };
    patch('requestDevice', requestDevice);
    patch('getDevices', getDevices);
    patch('getAvailability', getAvailability);
  } else {
    // No Web Bluetooth in this browser: BikeControl is still reachable.
    const bluetooth = new EventTarget();
    Object.assign(bluetooth, { requestDevice, getDevices, getAvailability });
    try {
      Object.defineProperty(Navigator.prototype, 'bluetooth', { get: () => bluetooth, configurable: true });
    } catch (_) {}
  }
})();
