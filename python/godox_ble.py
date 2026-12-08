"""
直接透過藍牙（Bluetooth Mesh）控制 Godox 燈，給沒有 DMX 的型號（例如 ML100R）用。

協定與加密改寫自 SegulaLabs/ha-godox-ble-mesh（MIT License, Copyright (c) 2026 Guy），
該專案也交叉比對了 binary-person/ha-godox-mesh（MIT License）。原作者只在 TL60 上驗證過，
ML100R 使用同一套 Godox Light App 與 Bluetooth Mesh，理論上相同，但尚未實測。

需要：pip install bleak cryptography
設定檔 godox_config.json（從 Godox Light App 的 GodoxLight.db 匯出，見 README）：
{
  "net_key": "32 個十六進位字元",
  "app_key": "32 個十六進位字元",
  "lights": [258],            # 每盞燈的 unicastAddress（十進位；匯出檔是十六進位，0102 -> 258）
  "src_address": 1280         # 本程式自己的 mesh 位址，不可與 App(0x0100) 或其他控制器相同
}
"""
import asyncio
import json
import os
import threading
import time

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
from cryptography.hazmat.primitives.ciphers.aead import AESCCM
from cryptography.hazmat.primitives.cmac import CMAC

PROXY_SVC_UUID = "00001828-0000-1000-8000-00805f9b34fb"
DATA_IN_UUID = "00002add-0000-1000-8000-00805f9b34fb"
DATA_OUT_UUID = "00002ade-0000-1000-8000-00805f9b34fb"
GODOX_OPCODE = bytes([0xF0, 0x11, 0x02])  # vendor opcode 0x0211F0
PROBE_STEPS = (0x10, 0x40000, 0x50000, 0x60000, 0x80000, 0xA0000, 0xC0000,
               0x100000, 0x180000, 0x200000, 0x300000, 0x500000)


# ------------------------------------------------------------------ 加密
def _cmac(key, msg):
    c = CMAC(algorithms.AES(key))
    c.update(msg)
    return c.finalize()


def _s1(m):
    return _cmac(bytes(16), m)


def _k2(n):
    t = _cmac(_s1(b"smk2"), n)
    t1 = _cmac(t, b"\x00\x01")
    t2 = _cmac(t, t1 + b"\x00\x02")
    t3 = _cmac(t, t2 + b"\x00\x03")
    return t1[15] & 0x7F, t2, t3


def _aes_ecb(key, block):
    e = Cipher(algorithms.AES(key), modes.ECB()).encryptor()
    return e.update(block) + e.finalize()


class Keys:
    def __init__(self, net_hex, app_hex):
        self.net = bytes.fromhex(net_hex)
        self.app = bytes.fromhex(app_hex)
        self.nid, self.enc, self.priv = _k2(self.net)
        self.network_id = _cmac(_cmac(_s1(b"smk3"), self.net), b"id64\x01")[-8:]
        self.beacon_key = _cmac(_cmac(_s1(b"nkbk"), self.net), b"id128\x01")
        self.aid = _cmac(_cmac(_s1(b"smk4"), self.app), b"id6\x01")[-1] & 0x3F


def _pecb(k, iv, rnd):
    return _aes_ecb(k.priv, bytes(5) + iv.to_bytes(4, "big") + rnd[:7])


def network_pdu(k, iv, ctl, ttl, seq, src, dst, transport, proxy=False):
    ctl_ttl = (ctl << 7) | (ttl & 0x7F)
    nonce = bytes([3 if proxy else 0, 0 if proxy else ctl_ttl]) + seq.to_bytes(3, "big") + \
        src.to_bytes(2, "big") + bytes(2) + iv.to_bytes(4, "big")
    enc = AESCCM(k.enc, tag_length=8 if ctl else 4).encrypt(
        nonce, dst.to_bytes(2, "big") + transport, None)
    hdr = bytes([ctl_ttl]) + seq.to_bytes(3, "big") + src.to_bytes(2, "big")
    obf = bytes(a ^ b for a, b in zip(hdr, _pecb(k, iv, enc)))
    return bytes([((iv & 1) << 7) | k.nid]) + obf + enc


def access_pdu(k, iv, seq, src, dst, access):
    nonce = bytes([1, 0]) + seq.to_bytes(3, "big") + src.to_bytes(2, "big") + \
        dst.to_bytes(2, "big") + iv.to_bytes(4, "big")
    return bytes([0x40 | k.aid]) + AESCCM(k.app, tag_length=4).encrypt(nonce, access, None)


# ------------------------------------------------------------------ Godox 指令
def godox_crc(data):
    crc = 0
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = (crc >> 1) ^ 0x8C if crc & 1 else crc >> 1
    return crc


def godox_frame(cmd, data, end=0xFF):
    body = bytes([cmd]) + data + b"\xFF" * (5 - len(data)) + bytes([end])
    return body + bytes([godox_crc(body)])


def godox_power(on):
    return godox_frame(0xFE, bytes([0 if on else 1]))  # 0 = 開，1 = 關（Godox 反過來）


def godox_hsi(bright_pct, hue, sat_pct):
    pct = int(max(0, min(100, round(bright_pct))))
    hue = int(max(0, min(360, round(hue))))
    sat = int(max(0, min(100, round(sat_pct))))
    return godox_frame(0xF1, bytes([pct, hue & 0xFF, hue >> 8, sat, 0]), end=0)


# ------------------------------------------------------------------ 連線
class GodoxMesh:
    def __init__(self, config_path):
        with open(config_path) as f:
            cfg = json.load(f)
        self.keys = Keys(cfg["net_key"], cfg["app_key"])
        self.lights = cfg["lights"]
        self.src = cfg.get("src_address", 0x0500)
        self.state_path = os.path.splitext(config_path)[0] + ".state.json"
        st = json.load(open(self.state_path)) if os.path.exists(self.state_path) else {}
        self.seq = st.get("seq")
        self.iv = st.get("iv", 0)
        self.client = None
        self._proxy_ok = asyncio.Event()

    def _save(self):
        with open(self.state_path, "w") as f:
            json.dump({"seq": self.seq, "iv": self.iv}, f)

    async def connect(self):
        from bleak import BleakClient, BleakScanner
        print("掃描 Godox 燈中…（請先關掉手機上的 Godox App，燈一次只接受一個連線）")
        found = await BleakScanner.discover(timeout=8, return_adv=True)
        cands = sorted(
            (adv.rssi, dev) for dev, adv in found.values()
            if (d := adv.service_data.get(PROXY_SVC_UUID)) and len(d) >= 9
            and d[0] == 0 and d[1:9] == self.keys.network_id)
        if not cands:
            raise RuntimeError("找不到同一個 mesh 網路的燈，請確認燈已開、金鑰正確、App 已關閉")
        dev = cands[-1][1]
        self.client = BleakClient(dev)
        await self.client.connect()
        await self.client.start_notify(DATA_OUT_UUID, self._on_notify)
        print(f"已連線到 {dev.address}")
        await asyncio.sleep(1.0)  # 等網路 beacon 取得 IV index
        if self.seq is None:
            await self._probe_seq()
        else:
            self.seq += 1000  # 保險起見往前跳
            await self._setup_filter()
        self._save()

    def _on_notify(self, _s, data):
        data = bytes(data)
        if not data or data[0] >> 6:  # 只處理未分段的 PDU（beacon / proxy 回覆都很短）
            return
        typ, pdu = data[0] & 0x3F, data[1:]
        if typ == 1 and len(pdu) == 22 and pdu[0] == 1 and pdu[2:10] == self.keys.network_id:
            if _cmac(self.keys.beacon_key, pdu[1:14])[:8] == pdu[14:22]:
                self.iv = int.from_bytes(pdu[10:14], "big")
        elif typ == 2 and len(pdu) >= 14:
            for iv in (self.iv, self.iv - 1):
                hdr = bytes(a ^ b for a, b in zip(pdu[1:7], _pecb(self.keys, iv, pdu[7:])))
                nonce = bytes([3, 0]) + hdr[1:6] + bytes(2) + iv.to_bytes(4, "big")
                try:
                    plain = AESCCM(self.keys.enc, tag_length=8).decrypt(nonce, pdu[7:], None)
                except InvalidTag:
                    continue
                if plain[2] == 0x03:  # Filter Status
                    self._proxy_ok.set()
                return

    async def _write(self, typ, pdu):
        room = 19
        parts = [pdu[i:i + room] for i in range(0, len(pdu), room)]
        for i, part in enumerate(parts):
            sar = 0 if len(parts) == 1 else (1 if i == 0 else 3 if i == len(parts) - 1 else 2)
            await self.client.write_gatt_char(DATA_IN_UUID, bytes([(sar << 6) | typ]) + part,
                                              response=False)

    async def _proxy_cfg(self, payload):
        self.seq += 1
        await self._write(2, network_pdu(self.keys, self.iv, 1, 0, self.seq, self.src, 0,
                                         payload, proxy=True))

    async def _setup_filter(self):
        self._proxy_ok.clear()
        await self._proxy_cfg(b"\x00\x00")
        await asyncio.sleep(0.2)
        await self._proxy_cfg(b"\x01" + self.src.to_bytes(2, "big") + b"\xff\xff")
        try:
            await asyncio.wait_for(self._proxy_ok.wait(), 3)
            return True
        except asyncio.TimeoutError:
            return False

    async def _probe_seq(self):
        print("第一次使用：尋找可用的序號…")
        for s in PROBE_STEPS:
            self.seq = s
            if await self._setup_filter():
                self.seq += 500_000  # 加安全餘量
                print(f"序號找到了，從 {self.seq} 開始")
                return
        raise RuntimeError("燈沒有回應，請檢查 net_key / app_key")

    async def send(self, access):
        for dst in self.lights:
            self.seq += 1
            upper = access_pdu(self.keys, self.iv, self.seq, self.src, dst, access)
            await self._write(0, network_pdu(self.keys, self.iv, 0, 4, self.seq, self.src,
                                             dst, upper))
        if self.seq % 64 == 0:
            self._save()

    async def set_hsi(self, bright_pct, hue, sat_pct):
        await self.send(GODOX_OPCODE + godox_hsi(bright_pct, hue, sat_pct))

    async def power(self, on):
        await self.send(GODOX_OPCODE + godox_power(on))

    async def close(self):
        self._save()
        if self.client:
            await self.client.disconnect()


class GodoxBleOut:
    """給 music_light.py 用：在背景執行緒維持藍牙連線，只送最新的顏色。"""

    def __init__(self, config_path, rate=12):
        self.mesh = GodoxMesh(config_path)
        self.rate = rate
        self.latest = None
        self.loop = asyncio.new_event_loop()
        self.ready = threading.Event()
        self.error = None
        threading.Thread(target=self.loop.run_forever, daemon=True).start()
        asyncio.run_coroutine_threadsafe(self._run(), self.loop)
        self.ready.wait(60)
        if self.error:
            raise self.error

    async def _run(self):
        try:
            await self.mesh.connect()
            await self.mesh.power(True)
        except Exception as e:  # noqa: BLE001
            self.error = e
            self.ready.set()
            return
        self.ready.set()
        last = None
        while True:
            t0 = time.monotonic()
            cur = self.latest
            if cur and cur != last:
                await self.mesh.set_hsi(*cur)
                last = cur
            await asyncio.sleep(max(0, 1 / self.rate - (time.monotonic() - t0)))

    def send(self, universe, h, s, i, values):
        # 量化，避免微小變化浪費藍牙頻寬
        self.latest = (round(i * 100), round(h) // 3 * 3, round(s * 100))

    def close(self):
        asyncio.run_coroutine_threadsafe(self.mesh.close(), self.loop).result(5)
