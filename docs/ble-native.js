/*
 * 在 App（Capacitor）裡，把原生藍牙包成和 Web Bluetooth 一樣的介面，
 * 讓網頁版的程式不用改就能在 Android / iOS App 裡跑。
 * 在一般瀏覽器（GitHub Pages、Bluefy）裡這個檔案什麼都不做。
 *
 * 只實作本專案用到的部分：
 *   navigator.bluetooth.requestDevice({ filters:[{ services:[0x1828] }] })
 *   device.name / device.addEventListener('gattserverdisconnected')
 *   device.gatt.connect() → server.getPrimaryService(uuid) → service.getCharacteristic(uuid)
 *   characteristic.writeValueWithoutResponse / writeValue / startNotifications
 *   characteristic.addEventListener('characteristicvaluechanged', e => e.target.value)
 *   navigator.wakeLock.request('screen')（用 KeepAwake 外掛）
 */
(function () {
  'use strict';
  const capx = window.capacitorExports;
  if (!capx || !window.Capacitor || !window.Capacitor.isNativePlatform || !window.Capacitor.isNativePlatform()) return;

  const Ble = capx.registerPlugin('BluetoothLe');
  const KeepAwake = capx.registerPlugin('KeepAwake');
  const uuid = v => typeof v === 'number' ? `0000${v.toString(16).padStart(4, '0')}-0000-1000-8000-00805f9b34fb` : String(v).toLowerCase();
  const toHex = data => {
    const u8 = data instanceof DataView ? new Uint8Array(data.buffer, data.byteOffset, data.byteLength)
      : data instanceof ArrayBuffer ? new Uint8Array(data) : new Uint8Array(data.buffer || data);
    let s = ''; for (const b of u8) s += (b < 16 ? '0' : '') + b.toString(16); return s;
  };
  const fromHex = hex => {
    const out = []; const h = String(hex || '').replace(/[^0-9a-f]/gi, '');
    for (let i = 0; i + 1 < h.length; i += 2) out.push(parseInt(h.substr(i, 2), 16));
    return new DataView(Uint8Array.from(out).buffer);
  };
  // 原生端一次只處理一個操作，排隊送出（和外掛自己的 BleClient 一樣）
  let q = Promise.resolve();
  const queue = fn => { const p = q.then(fn, fn); q = p.catch(() => {}); return p; };
  let ready = null;
  const init = () => ready || (ready = Ble.initialize({ androidNeverForLocation: true }).catch(e => { ready = null; throw e; }));

  class Emitter {
    constructor() { this._l = {}; }
    addEventListener(t, f) { (this._l[t] = this._l[t] || []).push(f); }
    removeEventListener(t, f) { this._l[t] = (this._l[t] || []).filter(x => x !== f); }
    _emit(t, e) { for (const f of this._l[t] || []) try { f(e); } catch (err) { console.error(err); } }
  }

  class Characteristic extends Emitter {
    constructor(dev, svc, uuid_) { super(); this.dev = dev; this.service = { uuid: svc }; this.uuid = uuid_; this.value = null; }
    writeValueWithoutResponse(data) {
      return queue(() => Ble.writeWithoutResponse({ deviceId: this.dev.id, service: this.service.uuid, characteristic: this.uuid, value: toHex(data) }));
    }
    writeValue(data) {
      return queue(() => Ble.write({ deviceId: this.dev.id, service: this.service.uuid, characteristic: this.uuid, value: toHex(data) }));
    }
    async startNotifications() {
      const key = `notification|${this.dev.id}|${this.service.uuid}|${this.uuid}`;
      if (this._sub) await this._sub.remove();
      this._sub = await Ble.addListener(key, ev => { this.value = fromHex(ev && ev.value); this._emit('characteristicvaluechanged', { target: this }); });
      await queue(() => Ble.startNotifications({ deviceId: this.dev.id, service: this.service.uuid, characteristic: this.uuid }));
      return this;
    }
  }

  class Device extends Emitter {
    constructor(d) {
      super();
      this.id = d.deviceId; this.name = d.name || '';
      const dev = this;
      this.gatt = {
        connected: false,
        async connect() {
          const key = `disconnected|${dev.id}`;
          if (dev._disc) await dev._disc.remove();
          dev._disc = await Ble.addListener(key, () => { dev.gatt.connected = false; dev._emit('gattserverdisconnected', { target: dev }); });
          await queue(() => Ble.connect({ deviceId: dev.id, timeout: 15000 }));
          dev.gatt.connected = true;
          try { await queue(() => Ble.requestConnectionPriority({ deviceId: dev.id, connectionPriority: 1 })); } catch {}   // Android：高優先，降低延遲
          return {
            device: dev,
            async getPrimaryService(s) {
              const su = uuid(s);
              return { uuid: su, async getCharacteristic(c) { return new Characteristic(dev, su, uuid(c)); } };
            },
          };
        },
        disconnect() { return queue(() => Ble.disconnect({ deviceId: dev.id })).catch(() => {}); },
      };
    }
  }

  const bluetooth = {
    async getAvailability() { try { await init(); return (await Ble.isEnabled()).value; } catch { return false; } },
    async requestDevice(opts = {}) {
      await init();
      try { const en = await Ble.isEnabled(); if (!en.value) throw new Error('請先打開手機的藍牙'); } catch (e) { if (e.message.includes('藍牙')) throw e; }
      const services = [];
      for (const f of opts.filters || []) for (const s of f.services || []) services.push(uuid(s));
      const d = await queue(() => Ble.requestDevice({ services, optionalServices: (opts.optionalServices || []).map(uuid) }));
      return new Device(d);
    },
  };
  try { Object.defineProperty(navigator, 'bluetooth', { value: bluetooth, configurable: true }); } catch { navigator.bluetooth = bluetooth; }

  // 螢幕不休眠
  const wakeLock = {
    async request() {
      await KeepAwake.keepAwake();
      const s = new Emitter(); s.released = false; s.type = 'screen';
      s.release = async () => { if (!s.released) { s.released = true; await KeepAwake.allowSleep(); s._emit('release', {}); } };
      return s;
    },
  };
  try { Object.defineProperty(navigator, 'wakeLock', { value: wakeLock, configurable: true }); } catch {}

  // 從其他 App「分享 / 用燈控 Cue 開啟」GodoxLight.db
  const gotDb = bytes => {
    if (!bytes || !bytes.length) return;
    if (window.__importGodoxDb) window.__importGodoxDb(bytes); else window.__pendingGodoxDb = bytes;
  };
  const b64ToBytes = b => { const s = atob(b), u = new Uint8Array(s.length); for (let i = 0; i < s.length; i++) u[i] = s.charCodeAt(i); return u; };
  if (window.Capacitor.getPlatform() === 'android') {
    const Shared = capx.registerPlugin('SharedFile');
    const take = () => Shared.take().then(r => r && r.data && gotDb(b64ToBytes(r.data))).catch(() => {});
    Shared.addListener('file', take); take();
  } else {
    const App = capx.registerPlugin('App');
    const open = async url => {
      if (!url || !/^file:/i.test(url)) return;
      try { const r = await fetch(window.Capacitor.convertFileSrc(url)); gotDb(new Uint8Array(await r.arrayBuffer())); } catch {}
    };
    App.addListener('appUrlOpen', e => open(e.url));
    App.getLaunchUrl().then(r => open(r && r.url)).catch(() => {});
  }

  window.__nativeApp = true;
})();
