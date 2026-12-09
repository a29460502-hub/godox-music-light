// 神牛音樂燈：加密、Godox 協定、節拍偵測、顏色映射（純 JavaScript，瀏覽器和 Node 都能跑）
// Godox 協定改寫自 SegulaLabs/ha-godox-ble-mesh（MIT License, Copyright (c) 2026 Guy）。
(function (root) {
  'use strict';

  // ---------------------------------------------------------------- AES-128（只需加密）
  const SBOX = new Uint8Array(256);
  (function buildSbox() {
    // 由 GF(2^8) 反元素 + 仿射轉換產生，避免手抄表格出錯
    let p = 1, q = 1;
    do {
      p = p ^ ((p << 1) & 0xff) ^ (p & 0x80 ? 0x1b : 0);
      q ^= q << 1; q ^= q << 2; q ^= q << 4; q &= 0xff;
      if (q & 0x80) q ^= 0x09;
      const x = q ^ ((q << 1 | q >> 7) & 0xff) ^ ((q << 2 | q >> 6) & 0xff) ^
        ((q << 3 | q >> 5) & 0xff) ^ ((q << 4 | q >> 4) & 0xff);
      SBOX[p] = (x ^ 0x63) & 0xff;
    } while (p !== 1);
    SBOX[0] = 0x63;
  })();
  const RCON = [0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36];
  const xtime = b => ((b << 1) ^ (b & 0x80 ? 0x1b : 0)) & 0xff;

  function expandKey(key) {
    const w = Array.from(key);
    for (let i = 16; i < 176; i += 4) {
      let t = w.slice(i - 4, i);
      if (i % 16 === 0) {
        t = [t[1], t[2], t[3], t[0]].map(b => SBOX[b]);
        t[0] ^= RCON[i / 16 - 1];
      }
      for (let j = 0; j < 4; j++) w.push(w[i - 16 + j] ^ t[j]);
    }
    return w;
  }

  function aesEncrypt(key, block) {
    const rk = expandKey(key);
    let s = Array.from(block, (b, i) => b ^ rk[i]);
    for (let round = 1; round <= 10; round++) {
      s = s.map(b => SBOX[b]);
      const t = s.slice();
      for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) t[c * 4 + r] = s[((c + r) % 4) * 4 + r];
      s = t;
      if (round !== 10) {
        for (let c = 0; c < 4; c++) {
          const [a0, a1, a2, a3] = s.slice(c * 4, c * 4 + 4);
          const all = a0 ^ a1 ^ a2 ^ a3;
          s[c * 4] = a0 ^ all ^ xtime(a0 ^ a1);
          s[c * 4 + 1] = a1 ^ all ^ xtime(a1 ^ a2);
          s[c * 4 + 2] = a2 ^ all ^ xtime(a2 ^ a3);
          s[c * 4 + 3] = a3 ^ all ^ xtime(a3 ^ a0);
        }
      }
      for (let i = 0; i < 16; i++) s[i] ^= rk[round * 16 + i];
    }
    return s;
  }

  // ---------------------------------------------------------------- CMAC / CCM
  function cmac(key, msg) {
    const dbl = b => {
      const out = new Array(16);
      let carry = 0;
      for (let i = 15; i >= 0; i--) { out[i] = ((b[i] << 1) & 0xff) | carry; carry = b[i] >> 7; }
      if (b[0] & 0x80) out[15] ^= 0x87;
      return out;
    };
    const k1 = dbl(aesEncrypt(key, new Array(16).fill(0))), k2 = dbl(k1);
    const n = Math.max(1, Math.ceil(msg.length / 16));
    const complete = msg.length > 0 && msg.length % 16 === 0;
    let x = new Array(16).fill(0);
    for (let i = 0; i < n; i++) {
      const block = new Array(16).fill(0);
      const start = i * 16, end = Math.min(start + 16, msg.length);
      for (let j = start; j < end; j++) block[j - start] = msg[j];
      if (i === n - 1) {
        if (complete) for (let j = 0; j < 16; j++) block[j] ^= k1[j];
        else { block[end - start] = 0x80; for (let j = 0; j < 16; j++) block[j] ^= k2[j]; }
      }
      x = aesEncrypt(key, x.map((v, j) => v ^ block[j]));
    }
    return x;
  }

  function ccmParts(key, nonce, plain, micLen) {
    let x = aesEncrypt(key, [((micLen - 2) / 2) << 3 | 1, ...nonce, plain.length >> 8, plain.length & 0xff]);
    for (let i = 0; i < plain.length; i += 16) {
      for (let j = 0; j < 16 && i + j < plain.length; j++) x[j] ^= plain[i + j];
      x = aesEncrypt(key, x);
    }
    const ctr = c => aesEncrypt(key, [0x01, ...nonce, c >> 8, c & 0xff]);
    const s0 = ctr(0);
    return { mic: x.slice(0, micLen).map((v, j) => v ^ s0[j]), ctr };
  }

  function ctrXor(ctr, data) {
    const out = Array.from(data);
    for (let i = 0, c = 1; i < out.length; i += 16, c++) {
      const ks = ctr(c);
      for (let j = 0; j < 16 && i + j < out.length; j++) out[i + j] ^= ks[j];
    }
    return out;
  }

  function ccmEncrypt(key, nonce, plain, micLen) {
    const { mic, ctr } = ccmParts(key, nonce, plain, micLen);
    return [...ctrXor(ctr, plain), ...mic];
  }

  function ccmDecrypt(key, nonce, data, micLen) {
    if (data.length < micLen) return null;
    const ctr0 = ccmParts(key, nonce, [], micLen).ctr;
    const plain = ctrXor(ctr0, data.slice(0, data.length - micLen));
    const { mic } = ccmParts(key, nonce, plain, micLen);
    const got = data.slice(data.length - micLen);
    return mic.every((v, i) => v === got[i]) ? plain : null;
  }

  // ---------------------------------------------------------------- Mesh 金鑰
  const utf8 = s => Array.from(new TextEncoder().encode(s));
  const s1 = m => cmac(new Array(16).fill(0), m);
  const hex = a => Array.from(a, b => b.toString(16).padStart(2, '0')).join('');
  const fromHex = s => (s.replace(/\s/g, '').match(/../g) || []).map(h => parseInt(h, 16));
  const be = (v, n) => Array.from({ length: n }, (_, i) => (v >>> (8 * (n - 1 - i))) & 0xff);

  function k2(n) {
    const t = cmac(s1(utf8('smk2')), n);
    const t1 = cmac(t, [0x00, 0x01]);
    const t2 = cmac(t, [...t1, 0x00, 0x02]);
    const t3 = cmac(t, [...t2, 0x00, 0x03]);
    return { nid: t1[15] & 0x7f, enc: t2, priv: t3 };
  }
  const k3 = n => cmac(cmac(s1(utf8('smk3')), n), [...utf8('id64'), 1]).slice(8);
  const k4 = n => cmac(cmac(s1(utf8('smk4')), n), [...utf8('id6'), 1])[15] & 0x3f;

  function makeKeys(netHex, appHex) {
    const net = fromHex(netHex), app = fromHex(appHex);
    if (net.length !== 16 || app.length !== 16) return null;
    const { nid, enc, priv } = k2(net);
    return {
      net, app, nid, enc, priv, aid: k4(app), networkId: k3(net),
      beaconKey: cmac(cmac(s1(utf8('nkbk')), net), [...utf8('id128'), 1]),
    };
  }

  // ---------------------------------------------------------------- Godox 指令
  function godoxCrc(data) {
    let crc = 0;
    for (const b of data) {
      crc ^= b;
      for (let i = 0; i < 8; i++) crc = crc & 1 ? (crc >> 1) ^ 0x8c : crc >> 1;
    }
    return crc;
  }
  function godoxFrame(cmd, data, end = 0xff) {
    const body = [cmd, ...data, ...new Array(5 - data.length).fill(0xff), end];
    return [...body, godoxCrc(body)];
  }
  const VENDOR_OPCODE = [0xf0, 0x11, 0x02];
  const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, Math.round(v)));
  const godoxPower = on => godoxFrame(0xfe, [on ? 0 : 1]);
  function godoxHsi(bright, hue, sat) {
    const h = clamp(hue, 0, 360);
    return godoxFrame(0xf1, [clamp(bright, 0, 100), h & 0xff, h >> 8, clamp(sat, 0, 100), 0], 0);
  }
  /** 色溫（0xF0）：kelvin 以 100K 為單位；gm 為 -100~100（負＝偏綠，正＝偏洋紅），編碼同 Godox App */
  function godoxCct(bright, kelvin, gm = 0, supportsGm = true) {
    const g = clamp(gm, -100, 100);
    return godoxFrame(0xf0, [clamp(bright, 0, 100), clamp(kelvin / 100, 0, 255), (g + 50) & 0xff, 0, supportsGm ? g & 0xff : 0], 0);
  }
  /** 燈內建光效（0xF3）：亮度、光效代碼、速度 */
  const godoxEffect = (symbol, bright, speed = 0) =>
    godoxFrame(0xf3, [clamp(bright, 0, 100), clamp(symbol, 0, 255), clamp(speed, 0, 255)]);
  /** V3 變長指令：cmd、長度、資料、CRC */
  function godoxV3(cmd, data) {
    const p = [cmd, data.length + 3, ...data];
    return [...p, godoxCrc(p)];
  }
  /* 新一代光效（0xF7，Fixture 的 fxVersion = 1，ML100R 屬於這種）。
     symbol = Godox 光效目錄 id − 1；送出的是對照表裡的 selector，不是 symbol。
     參數順序與預設值照 Godox App（參考 binary-person/ha-godox-mesh, MIT） */
  const FX_V3 = {
    3: [12, ['speed', 'sat']],                                                // 彩光循環
    4: [13, ['speed', 'sat']],                                                // 派對
    5: [0, ['speed', 'trigger', 'mode', 'option', 'option_value', 'gm']],     // 閃光燈
    6: [1, ['frequency', 'trigger', 'twinkling', 'temperature']],             // 雷閃電
    7: [2, ['speed', 'light_dark']],                                          // 多雲
    8: [3, ['speed', 'option', 'option_value', 'gm']],                        // 壞燈泡
    9: [4, ['speed', 'option']],                                              // 電視機
    10: [5, ['speed']],                                                       // 蠟燭
    11: [6, ['speed']],                                                       // 火
    12: [7, ['speed', 'ember']],                                              // 煙花
    13: [8, ['speed', 'ember', 'trigger', 'option', 'option_value', 'gm']],   // 爆炸
    14: [9, ['speed', 'option', 'option_value', 'gm']],                       // 焊接
    15: [10, ['mode', 'color']],                                              // 警車
    16: [11, ['option', 'option_value', 'gm']],                               // SOS
  };
  const FX_V3_DEF = { speed: 50, sat: 50, mode: 0, trigger: 0, option: 0, option_value: 50, gm: 50, frequency: 19, twinkling: 8, temperature: 65, light_dark: 30, ember: 50, color: 0 };
  const FX_V3_EXTRA = { 5: { option_value: 65 }, 12: { speed: 10, ember: 1 }, 13: { option_value: 65 }, 14: { option_value: 65 } };
  /** p：{speed, option(0=色溫,1=色相), option_value(色溫÷100 或色相), temperature, …}，沒給的用 App 預設值 */
  function godoxFxV3(symbol, bright, p = {}) {
    const e = FX_V3[symbol];
    if (!e) return null;
    const [sel, names] = e;
    const v = { ...FX_V3_DEF, ...(FX_V3_EXTRA[symbol] || {}) };
    for (const k of names) if (p[k] != null) v[k] = p[k];
    if (names.includes('gm') && p.gm == null) v.gm = v.option === 1 ? 100 : 50;
    const b = Math.max(0, Math.min(100, bright));
    const pct = Math.floor(b), tenths = Math.min(9, Math.round((b - pct) * 10));
    const body = [pct, tenths, sel];
    for (const k of names) {
      if (k === 'option_value') {
        if (v.option === 1) { const h = clamp(v[k], 0, 0xffff); body.push(h >> 8, h & 0xff); }
        else body.push(clamp(v[k], 0, 255), 0xff);
      } else body.push(clamp(v[k], 0, 255));
    }
    return godoxV3(0xf7, body);
  }
  const fxV3Params = symbol => (FX_V3[symbol] || [0, []])[1];
  /** RGBW（各 0~100）換成 HSI：色相、飽和度、亮度倍率（0~1）。白色越多飽和度越低 */
  function rgbwToHsi(r, g, b, w = 0) {
    const R = r / 100, Gc = g / 100, B = b / 100, W = w / 100;
    const max = Math.max(R, Gc, B), min = Math.min(R, Gc, B), d = max - min;
    let h = 0;
    if (d > 1e-6) {
      if (max === R) h = ((Gc - B) / d) % 6;
      else if (max === Gc) h = (B - R) / d + 2;
      else h = (R - Gc) / d + 4;
      h = (h * 60 + 360) % 360;
    }
    const chroma = d, white = min + W;
    const sat = chroma + white > 0 ? chroma / (chroma + white) : 0;
    const level = Math.min(1, Math.max(max, W));
    return { hue: Math.round(h), sat: Math.round(sat * 100), level };
  }

  // ---------------------------------------------------------------- Mesh 封包
  const pecb = (k, iv, rnd) => aesEncrypt(k.priv, [0, 0, 0, 0, 0, ...be(iv, 4), ...rnd.slice(0, 7)]);

  function networkPdu(k, iv, ctl, ttl, seq, src, dst, transport, proxy = false) {
    const ctlTtl = (ctl ? 0x80 : 0) | (ttl & 0x7f);
    const nonce = [proxy ? 3 : 0, proxy ? 0 : ctlTtl, ...be(seq, 3), ...be(src, 2), 0, 0, ...be(iv, 4)];
    const enc = ccmEncrypt(k.enc, nonce, [...be(dst, 2), ...transport], ctl ? 8 : 4);
    const hdr = [ctlTtl, ...be(seq, 3), ...be(src, 2)];
    const p = pecb(k, iv, enc);
    return [((iv & 1) << 7) | k.nid, ...hdr.map((b, i) => b ^ p[i]), ...enc];
  }

  function upperTransport(k, iv, seq, src, dst, access) {
    const nonce = [1, 0, ...be(seq, 3), ...be(src, 2), ...be(dst, 2), ...be(iv, 4)];
    return [0x40 | k.aid, ...ccmEncrypt(k.app, nonce, access, 4)];
  }

  /* 存取訊息的下層傳輸：加密後超過 15 bytes（存取內容 > 11 bytes，例如閃光燈、爆炸等長光效指令）
     依 Mesh 規範切成分段訊息，每段 12 bytes、各用一個序號。回傳 [[序號, transport], …] */
  function accessPdus(k, iv, seq, src, dst, access) {
    const nonce = [1, 0, ...be(seq, 3), ...be(src, 2), ...be(dst, 2), ...be(iv, 4)];
    const up = ccmEncrypt(k.app, nonce, access, 4);
    if (up.length <= 15) return [[seq, [0x40 | k.aid, ...up]]];
    const segs = [];
    for (let i = 0; i < up.length; i += 12) segs.push(up.slice(i, i + 12));
    const n = segs.length - 1, sz = seq & 0x1fff;
    return segs.map((m, o) => [seq + o, [0xc0 | k.aid, (sz >> 6) & 0x7f, ((sz & 0x3f) << 2) | (o >> 3), ((o & 7) << 5) | n, ...m]]);
  }

  function proxySegments(type, pdu, chunk = 20) {
    const room = chunk - 1;
    if (pdu.length <= room) return [[type, ...pdu]];
    const parts = [];
    for (let i = 0; i < pdu.length; i += room) parts.push(pdu.slice(i, i + room));
    return parts.map((p, i) => [((i === 0 ? 1 : i === parts.length - 1 ? 3 : 2) << 6) | type, ...p]);
  }

  function parseBeacon(k, pdu) {
    if (pdu.length !== 22 || pdu[0] !== 1 || hex(pdu.slice(2, 10)) !== hex(k.networkId)) return null;
    if (hex(cmac(k.beaconKey, pdu.slice(1, 14)).slice(0, 8)) !== hex(pdu.slice(14, 22))) return null;
    return ((pdu[10] << 24) | (pdu[11] << 16) | (pdu[12] << 8) | pdu[13]) >>> 0;
  }

  function isFilterStatus(k, iv, pdu) {
    if (pdu.length < 14 || (pdu[0] & 0x7f) !== k.nid) return false;
    for (const cand of [iv, iv - 1]) {
      if (cand < 0 || (cand & 1) !== pdu[0] >> 7) continue;
      const p = pecb(k, cand, pdu.slice(7));
      const hdr = pdu.slice(1, 7).map((b, i) => b ^ p[i]);
      const nonce = [3, 0, ...hdr.slice(1, 6), 0, 0, ...be(cand, 4)];
      const plain = ccmDecrypt(k.enc, nonce, pdu.slice(7), 8);
      if (plain && plain.length >= 3) return plain[2] === 0x03;
    }
    return false;
  }

  /** 解析 Godox App 的 meshJson；只挑公司代碼 0211 的節點 */
  function parseMeshJson(text) {
    const m = JSON.parse(text);
    const lights = (m.nodes || []).filter(n => String(n.cid || '').toLowerCase() === '0211')
      .map(n => ({ name: n.name || n.unicastAddress, address: parseInt(n.unicastAddress, 16) }));
    if (!m.netKeys || !m.appKeys || !lights.length) return null;
    return { netKey: m.netKeys[0].key, appKey: m.appKeys[0].key, lights };
  }

  // ---------------------------------------------------------------- 節拍偵測
  class BeatDetector {
    constructor(sampleRate, fftSize) {
      Object.assign(this, { sampleRate, fftSize, sensitivity: 1.5, minBeatGap: 0.18 });
      this.prev = null; this.hist = []; this.lastBeat = -1; this.peak = 1e-6;
    }
    /** mag：線性振幅陣列；time：秒 */
    process(mag, time) {
      const binHz = this.sampleRate / this.fftSize;
      const band = (lo, hi) => {
        const a = Math.max(0, Math.floor(lo / binHz)), b = Math.min(mag.length, Math.floor(hi / binHz));
        let s = 0;
        for (let i = a; i < b; i++) s += mag[i] * mag[i];
        return b > a ? Math.sqrt(s / (b - a)) : 0;
      };
      const total = band(20, 250) + band(250, 2000) + band(2000, 10000);
      this.peak = Math.max(this.peak * 0.999, total);
      const level = total / this.peak;

      const fc = Math.min(mag.length, Math.floor(2000 / binHz));
      let flux = 0;
      if (this.prev) for (let i = 0; i < fc; i++) flux += Math.max(0, mag[i] - this.prev[i]);
      this.prev = Array.from(mag.slice(0, fc));
      this.hist.push(flux);
      if (this.hist.length > 43) this.hist.shift();
      const avg = this.hist.reduce((a, b) => a + b, 0) / this.hist.length;
      const beat = flux > avg * this.sensitivity && flux > 1e-3 && time - this.lastBeat > this.minBeatGap;
      if (beat) this.lastBeat = time;

      let num = 0, den = 1e-9;
      for (let i = 0; i < mag.length; i++) { num += i * binHz * mag[i]; den += mag[i]; }
      return { level, beat, centroid: num / den };
    }
  }

  class ColorMapper {
    constructor() {
      Object.assign(this, { mode: 'beat', hueStep: 60, minBright: 0.15, maxBright: 1, smooth: 0.6 });
      this.hue = 0; this.bright = 0; this.flash = 0;
    }
    update(f) {
      if (this.mode === 'beat') {
        if (f.beat) { this.hue = (this.hue + this.hueStep) % 360; this.flash = 1; }
      } else {
        const c = Math.min(1, Math.max(0, (Math.log2(Math.max(f.centroid, 100)) - Math.log2(200)) / 5));
        this.hue = this.hue * this.smooth + c * 280 * (1 - this.smooth);
      }
      this.flash *= 0.8;
      this.bright = this.bright * this.smooth + Math.max(f.level, this.flash) * (1 - this.smooth);
      const i = this.minBright + (this.maxBright - this.minBright) * Math.min(this.bright, 1);
      return { hue: this.hue, sat: 1, bright: i };
    }
  }

  root.GodoxCore = {
    aesEncrypt, cmac, ccmEncrypt, ccmDecrypt, k2, k3, k4, makeKeys, hex, fromHex, be,
    VENDOR_OPCODE, godoxPower, godoxHsi, godoxCct, godoxEffect, godoxFxV3, fxV3Params, godoxV3, rgbwToHsi, networkPdu, upperTransport, accessPdus, proxySegments,
    parseBeacon, isFilterStatus, parseMeshJson, BeatDetector, ColorMapper,
  };
})(typeof window !== 'undefined' ? window : globalThis);
