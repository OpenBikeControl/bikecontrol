// Runs in the page's own world before its scripts: adds BikeControl's virtual
// devices to navigator.bluetooth.
//
// * "BikeControl" — the OpenBikeControl controller (button presses).
// * BikeControl's trainer bridge — the virtual trainer for virtual shifting,
//   spoken to in DirCon (GATT over TCP), the protocol BikeControl's WiFi
//   bridge already serves to Zwift and MyWhoosh.
//
// When the page asks for a device one of them can be and BikeControl runs on
// this computer, a small chooser offers them next to Chrome's own device
// chooser. Anything else goes to Chrome's Web Bluetooth untouched.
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
  // Channel bytes of OpenBikeControl writes, see obc_browser_emulator.dart.
  const OBC_CHANNEL = { [HAPTIC]: 0x82, [APP_INFO]: 0x83 };

  const PICKED_KEY = '__bikecontrol_picked_devices';

  // --- messaging with bridge.js --------------------------------------------

  let nextId = 1;
  const pending = new Map();
  const connListeners = new Map(); // conn -> { onData, onClosed }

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
    if (message.op === 'closed' && message.conn === undefined) {
      // The extension's port went away: every connection with it.
      for (const listener of [...connListeners.values()]) listener.onClosed();
      return;
    }
    const listener = connListeners.get(message.conn);
    if (!listener) return;
    if (message.op === 'data') listener.onData(message.data);
    else if (message.op === 'closed') listener.onClosed();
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
    let text = String(value).toLowerCase();
    if (text.startsWith('0x')) text = text.slice(2);
    if (/^[0-9a-f]{4}$/.test(text)) return `0000${text}-0000-1000-8000-00805f9b34fb`;
    if (/^[0-9a-f]{8}$/.test(text)) return `${text}-0000-1000-8000-00805f9b34fb`;
    if (/^[0-9a-f]{32}$/.test(text)) {
      return `${text.slice(0, 8)}-${text.slice(8, 12)}-${text.slice(12, 16)}-${text.slice(16, 20)}-${text.slice(20)}`;
    }
    // GATT names ('fitness_machine', 'indoor_bike_data'), as Chrome takes them.
    const lookup = window.BluetoothUUID;
    if (lookup) {
      for (const kind of ['getService', 'getCharacteristic', 'getDescriptor']) {
        try { return lookup[kind](text); } catch (_) {}
      }
    }
    return text;
  }

  const uuidToBytes = (uuid) => canonicalUuid(uuid).replace(/-/g, '').match(/../g).map((h) => parseInt(h, 16));
  const bytesToUuid = (bytes) => canonicalUuid(Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join(''));

  const notFound = (what) => new DOMException(`No ${what} matching UUID found on the device.`, 'NotFoundError');
  const disconnected = () =>
    new DOMException('GATT Server is disconnected. Cannot perform GATT operations.', 'NetworkError');
  const notPermitted = () => new DOMException('GATT operation not permitted.', 'NotSupportedError');

  function propertiesFrom({ read = false, write = false, writeWithoutResponse = false, notify = false, indicate = false }) {
    return {
      broadcast: false, read, writeWithoutResponse, write, notify, indicate,
      authenticatedSignedWrites: false, reliableWrite: false, writableAuxiliaries: false,
    };
  }

  // --- transports ----------------------------------------------------------
  // A transport is one connection to BikeControl for one virtual device:
  //   open(), close(), services(), characteristics(service), read(uuid),
  //   write(uuid, bytes), subscribe(uuid), onNotify(uuid, bytes), onClosed().

  let nextConn = 1;

  class Connection {
    constructor(target) {
      this.target = target;
      this.conn = `c${nextConn++}`;
      this.onData = () => {};
      this.onClosed = () => {};
    }

    async open() {
      connListeners.set(this.conn, { onData: (d) => this.onData(d), onClosed: () => this._closed() });
      const reply = await request('connect', { conn: this.conn, target: this.target }, 6000);
      if (!reply.ok) {
        connListeners.delete(this.conn);
        throw new DOMException(reply.error || 'BikeControl is not running on this computer.', 'NetworkError');
      }
    }

    write(bytes) {
      send('write', { conn: this.conn, data: Array.from(bytes) });
    }

    close() {
      send('disconnect', { conn: this.conn });
      connListeners.delete(this.conn);
    }

    _closed() {
      connListeners.delete(this.conn);
      this.onClosed();
    }
  }

  /** The BikeControl controller: a fixed OpenBikeControl GATT table. */
  class ObcTransport {
    constructor(info) {
      this.connection = new Connection(info.id);
      this.connection.onData = (bytes) => this.onNotify(BUTTON_STATE, bytes);
      this.connection.onClosed = () => this.onClosed();
      this.onNotify = () => {};
      this.onClosed = () => {};
    }

    open() { return this.connection.open(); }
    close() { this.connection.close(); }
    async services() { return [OBC_SERVICE]; }

    async characteristics(service) {
      if (service !== OBC_SERVICE) return [];
      return [
        { uuid: BUTTON_STATE, properties: propertiesFrom({ read: true, notify: true }) },
        { uuid: HAPTIC, properties: propertiesFrom({ write: true, writeWithoutResponse: true }) },
        { uuid: APP_INFO, properties: propertiesFrom({ write: true, writeWithoutResponse: true }) },
      ];
    }

    async read() { return new Uint8Array(0); }

    async write(uuid, bytes) {
      const channel = OBC_CHANNEL[uuid];
      if (channel === undefined) throw notPermitted();
      this.connection.write([channel, ...bytes]);
    }

    async subscribe() {}
  }

  /** A BikeControl trainer bridge, spoken to in DirCon. */
  class DirconTransport {
    constructor(info) {
      this.connection = new Connection(info.id);
      this.connection.onData = (bytes) => this._receive(bytes);
      this.connection.onClosed = () => this._closedByPeer();
      this.onNotify = () => {};
      this.onClosed = () => {};
      this._buffer = [];
      this._seq = 0;
      this._pending = new Map();
      this._services = null;
      this._characteristics = new Map();
    }

    async open() {
      this._buffer = [];
      this._services = null;
      this._characteristics.clear();
      await this.connection.open();
    }

    close() {
      this.connection.close();
      this._failPending();
    }

    _closedByPeer() {
      this._failPending();
      this.onClosed();
    }

    _failPending() {
      for (const { reject } of this._pending.values()) reject(disconnected());
      this._pending.clear();
    }

    _send(msgId, body = []) {
      this._seq = (this._seq + 1) & 0xff;
      const seq = this._seq;
      const frame = [0x01, msgId, seq, 0x00, (body.length >> 8) & 0xff, body.length & 0xff, ...body];
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => {
          if (!this._pending.has(seq)) return;
          this._pending.delete(seq);
          reject(new DOMException('GATT operation timed out.', 'NetworkError'));
        }, 5000);
        this._pending.set(seq, {
          msgId,
          resolve: (value) => { clearTimeout(timer); resolve(value); },
          reject: (error) => { clearTimeout(timer); reject(error); },
        });
        this.connection.write(frame);
      });
    }

    _receive(bytes) {
      this._buffer.push(...bytes);
      while (this._buffer.length >= 6) {
        const length = (this._buffer[4] << 8) | this._buffer[5];
        if (this._buffer.length < 6 + length) break;
        const frame = this._buffer.splice(0, 6 + length);
        const [, msgId, seq, respCode] = frame;
        const body = frame.slice(6);
        if (msgId === 0x06) {
          if (body.length >= 16) this.onNotify(bytesToUuid(body.slice(0, 16)), new Uint8Array(body.slice(16)));
          continue;
        }
        const waiter = this._pending.get(seq);
        if (!waiter || waiter.msgId !== msgId) continue;
        this._pending.delete(seq);
        if (respCode === 0) waiter.resolve(body);
        else if (respCode === 3) waiter.reject(notFound('Services'));
        else if (respCode === 4) waiter.reject(notFound('Characteristics'));
        else waiter.reject(new DOMException(`GATT operation failed (${respCode}).`, 'NotSupportedError'));
      }
    }

    async services() {
      if (!this._services) {
        const body = await this._send(0x01);
        const uuids = [];
        for (let i = 0; i + 16 <= body.length; i += 16) uuids.push(bytesToUuid(body.slice(i, i + 16)));
        this._services = uuids;
      }
      return this._services;
    }

    async characteristics(service) {
      if (!this._characteristics.has(service)) {
        const body = await this._send(0x02, uuidToBytes(service));
        const list = [];
        for (let i = 16; i + 17 <= body.length; i += 17) {
          const bits = body[i + 16];
          list.push({
            uuid: bytesToUuid(body.slice(i, i + 16)),
            properties: propertiesFrom({
              read: !!(bits & 0x01),
              write: !!(bits & 0x02),
              writeWithoutResponse: !!(bits & 0x02),
              notify: !!(bits & 0x04),
              indicate: !!(bits & 0x08),
            }),
          });
        }
        this._characteristics.set(service, list);
      }
      return this._characteristics.get(service);
    }

    async read(uuid) {
      const body = await this._send(0x03, uuidToBytes(uuid));
      return new Uint8Array(body.slice(16));
    }

    async write(uuid, bytes) {
      await this._send(0x04, [...uuidToBytes(uuid), ...bytes]);
    }

    async subscribe(uuid, enabled = true) {
      await this._send(0x05, [...uuidToBytes(uuid), enabled ? 0x01 : 0x00]);
    }
  }

  // --- Web Bluetooth objects -------------------------------------------------

  class VirtualCharacteristic extends EventTarget {
    constructor(service, uuid, properties) {
      super();
      this.service = service;
      this.uuid = uuid;
      this.properties = properties;
      this.value = null;
      this.oncharacteristicvaluechanged = null;
      this._notifying = false;
    }

    get _gatt() { return this.service.device.gatt; }

    async getDescriptor() { throw notFound('Descriptors'); }
    async getDescriptors() { throw notFound('Descriptors'); }

    async readValue() {
      if (!this._gatt.connected) throw disconnected();
      if (!this.properties.read) throw notPermitted();
      const bytes = await this._gatt._transport.read(this.uuid);
      this.value = new DataView(bytes.slice().buffer);
      return this.value;
    }

    async startNotifications() {
      if (!this._gatt.connected) throw disconnected();
      if (!this.properties.notify && !this.properties.indicate) throw notPermitted();
      await this._gatt._transport.subscribe(this.uuid, true);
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
      if (!this._gatt.connected) throw disconnected();
      if (!this.properties.write && !this.properties.writeWithoutResponse) throw notPermitted();
      const bytes = ArrayBuffer.isView(value)
        ? new Uint8Array(value.buffer, value.byteOffset, value.byteLength)
        : new Uint8Array(value);
      await this._gatt._transport.write(this.uuid, Array.from(bytes));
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
    constructor(device, uuid) {
      super();
      this.device = device;
      this.uuid = uuid;
      this.isPrimary = true;
      this._characteristics = null;
    }

    async _load() {
      if (!this._characteristics) {
        const list = await this.device.gatt._transport.characteristics(this.uuid);
        this._characteristics = new Map(list.map((c) => [c.uuid, new VirtualCharacteristic(this, c.uuid, c.properties)]));
      }
      return this._characteristics;
    }

    async getCharacteristic(uuid) {
      if (!this.device.gatt.connected) throw disconnected();
      const characteristic = (await this._load()).get(canonicalUuid(uuid));
      if (!characteristic) throw notFound('Characteristics');
      return characteristic;
    }

    async getCharacteristics(uuid) {
      if (!this.device.gatt.connected) throw disconnected();
      if (uuid === undefined) return [...(await this._load()).values()];
      return [await this.getCharacteristic(uuid)];
    }

    async getIncludedService() { throw notFound('Services'); }
    async getIncludedServices() { throw notFound('Services'); }
  }

  class VirtualGattServer {
    constructor(device, transport) {
      this.device = device;
      this.connected = false;
      this._transport = transport;
      this._services = new Map();
      transport.onNotify = (uuid, bytes) => {
        for (const service of this._services.values()) {
          const characteristic = service._characteristics && service._characteristics.get(uuid);
          if (characteristic) characteristic._deliver(bytes);
        }
      };
      transport.onClosed = () => this._onClosed();
    }

    async connect() {
      if (this.connected) return this;
      await this._transport.open();
      this._services.clear();
      this.connected = true;
      return this;
    }

    disconnect() {
      if (!this.connected) return;
      this._transport.close();
      this._onClosed();
    }

    _onClosed() {
      if (!this.connected) return;
      this.connected = false;
      for (const service of this._services.values()) {
        for (const characteristic of (service._characteristics || new Map()).values()) characteristic._notifying = false;
      }
      const event = new Event('gattserverdisconnected', { bubbles: true });
      this.device.dispatchEvent(event);
      if (typeof this.device.ongattserverdisconnected === 'function') this.device.ongattserverdisconnected(event);
    }

    _service(uuid) {
      if (!this._services.has(uuid)) this._services.set(uuid, new VirtualService(this.device, uuid));
      return this._services.get(uuid);
    }

    async getPrimaryService(uuid) {
      if (!this.connected) throw disconnected();
      const wanted = canonicalUuid(uuid);
      if (!(await this._transport.services()).includes(wanted)) throw notFound('Services');
      return this._service(wanted);
    }

    async getPrimaryServices(uuid) {
      if (!this.connected) throw disconnected();
      if (uuid !== undefined) return [await this.getPrimaryService(uuid)];
      return (await this._transport.services()).map((s) => this._service(s));
    }
  }

  class VirtualDevice extends EventTarget {
    constructor(info) {
      super();
      this.id = `bikecontrol:${info.id}`;
      this.name = info.name;
      this._info = info;
      const transport = info.kind === 'dircon' ? new DirconTransport(info) : new ObcTransport(info);
      this.gatt = new VirtualGattServer(this, transport);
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
        Object.assign(event, {
          device: this, uuids: this._info.services, name: this.name, rssi: -40, txPower: null,
          manufacturerData: new Map(), serviceData: new Map(),
        });
        this.dispatchEvent(event);
        if (typeof this.onadvertisementreceived === 'function') this.onadvertisementreceived(event);
      }, 50);
    }

    unwatchAdvertisements() { this.watchingAdvertisements = false; }

    async forget() {
      this.gatt.disconnect();
      savePicked(loadPicked().filter((info) => info.id !== this._info.id));
    }
  }

  // One object per virtual device, so a page comparing devices sees the same one.
  const devices = new Map();
  function deviceFor(info) {
    let device = devices.get(info.id);
    if (!device) {
      device = new VirtualDevice(info);
      devices.set(info.id, device);
    } else {
      device._info = info;
      device.name = info.name;
    }
    return device;
  }

  function loadPicked() {
    try { return JSON.parse(localStorage.getItem(PICKED_KEY) || '[]'); } catch (_) { return []; }
  }

  function savePicked(list) {
    try { localStorage.setItem(PICKED_KEY, JSON.stringify(list)); } catch (_) {}
  }

  // --- choosing -------------------------------------------------------------

  /** Whether the virtual device [info] can answer a requestDevice() call. */
  function matches(options, info) {
    if (!options) return false;
    const offered = info.services.map(canonicalUuid);
    if (options.acceptAllDevices) return true;
    return (options.filters || []).some((filter) => {
      if (filter.services && !filter.services.map(canonicalUuid).every((s) => offered.includes(s))) return false;
      if (filter.name && filter.name !== info.name) return false;
      if (filter.namePrefix && !info.name.startsWith(filter.namePrefix)) return false;
      if (filter.manufacturerData || filter.serviceData) return false;
      return !!(filter.services || filter.name || filter.namePrefix);
    });
  }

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
        button.addEventListener('click', () => finish(info));
        return button;
      });
      card.append(...buttons);
      if (canChooseOther) {
        const other = document.createElement('button');
        other.className = 'other';
        other.textContent = 'Another Bluetooth device…';
        other.addEventListener('click', () => finish('other'));
        card.append(other);
      }
      const cancel = document.createElement('button');
      cancel.className = 'cancel';
      cancel.textContent = 'Cancel';
      cancel.addEventListener('click', () => finish(null));
      card.append(cancel);
      scrim.append(card);
      scrim.addEventListener('click', (event) => {
        if (event.target === scrim) finish(null);
      });
      root.append(style, scrim);
      (document.body || document.documentElement).appendChild(host);
      buttons[0]?.focus();
    });
  }

  const userCancelled = () => new DOMException('User cancelled the requestDevice() chooser.', 'NotFoundError');

  // --- navigator.bluetooth -------------------------------------------------

  const native = navigator.bluetooth || null;
  const nativeRequestDevice = native && native.requestDevice ? native.requestDevice.bind(native) : null;
  const nativeGetDevices = native && native.getDevices ? native.getDevices.bind(native) : null;
  const nativeGetAvailability = native && native.getAvailability ? native.getAvailability.bind(native) : null;

  async function offeredDevices() {
    const status = await request('probe', {}, 2500);
    return status.ok ? (status.hello && status.hello.devices) || [] : null;
  }

  async function requestDevice(options) {
    const offered = await offeredDevices();
    const candidates = (offered || []).filter((info) => matches(options, info));
    if (candidates.length === 0) {
      if (!nativeRequestDevice) throw new DOMException('Web Bluetooth is not available.', 'NotFoundError');
      return nativeRequestDevice(options);
    }
    // Always asked, not assumed: the rider may own a real device of the
    // kind. The click on "Another Bluetooth device…" is the user gesture
    // Chrome's own chooser needs.
    const choice = await showChooser(candidates, !!nativeRequestDevice);
    if (choice === 'other' && nativeRequestDevice) return nativeRequestDevice(options);
    if (!choice || choice === 'other') throw userCancelled();
    savePicked([...loadPicked().filter((info) => info.id !== choice.id), choice]);
    return deviceFor(choice);
  }

  async function getDevices() {
    const real = nativeGetDevices ? await nativeGetDevices() : [];
    return [...real, ...loadPicked().map(deviceFor)];
  }

  async function getAvailability() {
    if (nativeGetAvailability && (await nativeGetAvailability())) return true;
    return (await offeredDevices()) !== null;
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
    // No Web Bluetooth in this browser: BikeControl's devices are still reachable.
    const bluetooth = new EventTarget();
    Object.assign(bluetooth, { requestDevice, getDevices, getAvailability });
    try {
      Object.defineProperty(Navigator.prototype, 'bluetooth', { get: () => bluetooth, configurable: true });
    } catch (_) {}
  }
})();
