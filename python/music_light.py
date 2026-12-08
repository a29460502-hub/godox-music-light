#!/usr/bin/env python3
"""
神牛（Godox）燈隨音樂變色 — 第一版

流程：音訊擷取 → FFT 頻譜 / 節拍偵測 → 映射成 HSI 顏色 → 用 DMX 送到燈

輸出方式（--output）：
  console  只在終端機顯示顏色，用來測試，不需要任何硬體
  godox    直接用電腦藍牙控制 Godox 燈（ML100R 這類沒有 DMX 的型號用這個，見 godox_ble.py）
  artnet   透過網路送 Art-Net（需要 Art-Net 轉 DMX 盒，或支援 Art-Net 的燈）
  enttec   透過 USB 轉 DMX 線（Enttec DMX USB Pro 或相容的 DMXking 等）

以下 DMX 說明只適用於有 DMX 的型號（artnet / enttec）。
燈要設定成 DMX 的「HSI 8-bit」模式（Godox 多數 R 系列燈的 Mode 02，3 個通道）：
  通道 1 = 亮度、通道 2 = 色相、通道 3 = 飽和度
也可以用 --dmx-mode rgb 改成「RGB 8-bit」（Mode 03，4 個通道：亮度、R、G、B）。
不同型號的通道表略有不同，請對照你那台燈的 DMX 說明書。
"""
import argparse
import colorsys
import socket
import struct
import sys
import time
import wave

import numpy as np

SAMPLE_RATE = 44100
BLOCK = 1024  # 約 23ms 一個區塊


# ---------------------------------------------------------------- 音訊來源
def mic_blocks(device=None):
    """從麥克風或系統音訊（loopback 裝置）即時讀取。"""
    import sounddevice as sd  # 只有用麥克風時才需要

    with sd.InputStream(samplerate=SAMPLE_RATE, blocksize=BLOCK, channels=1,
                        dtype="float32", device=device) as stream:
        while True:
            data, _ = stream.read(BLOCK)
            yield data[:, 0]


def wav_blocks(path, realtime=True):
    """從 WAV 檔讀取（測試用），預設照實際播放速度送出。"""
    with wave.open(path, "rb") as w:
        if w.getsampwidth() != 2:
            sys.exit("只支援 16-bit WAV")
        sr, ch = w.getframerate(), w.getnchannels()
        global SAMPLE_RATE
        SAMPLE_RATE = sr
        while True:
            raw = w.readframes(BLOCK)
            if len(raw) < BLOCK * 2 * ch:
                return
            x = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768
            yield x.reshape(-1, ch).mean(axis=1)
            if realtime:
                time.sleep(BLOCK / sr)


# ---------------------------------------------------------------- 分析
class Analyzer:
    """計算低/中/高頻能量，並用 spectral flux 偵測節拍（onset）。"""

    def __init__(self, sensitivity=1.5, min_beat_gap=0.18):
        self.window = np.hanning(BLOCK)
        self.prev_mag = None
        self.flux_hist = []
        self.sensitivity = sensitivity
        self.min_beat_gap = min_beat_gap
        self.last_beat = -1.0
        self.peak = 1e-6  # 自動增益：記住最近的最大音量

    def process(self, x, t):
        mag = np.abs(np.fft.rfft(x * self.window))
        freqs = np.fft.rfftfreq(BLOCK, 1 / SAMPLE_RATE)

        def band(lo, hi):
            return float(np.sqrt(np.mean(mag[(freqs >= lo) & (freqs < hi)] ** 2)))

        low, mid, high = band(20, 250), band(250, 2000), band(2000, 10000)
        total = low + mid + high
        self.peak = max(self.peak * 0.999, total)
        level = total / self.peak  # 0~1，跟著歌曲整體音量自動調整

        # 節拍：低頻+中頻的頻譜增量超過近期平均的 sensitivity 倍
        focus = mag[freqs < 2000]
        flux = 0.0 if self.prev_mag is None else float(
            np.sum(np.clip(focus - self.prev_mag, 0, None)))
        self.prev_mag = focus
        self.flux_hist = (self.flux_hist + [flux])[-43:]  # 約 1 秒
        avg = np.mean(self.flux_hist)
        beat = (flux > avg * self.sensitivity and flux > 1e-3
                and t - self.last_beat > self.min_beat_gap)
        if beat:
            self.last_beat = t

        centroid = float(np.sum(freqs * mag) / (np.sum(mag) + 1e-9))
        return {"low": low, "mid": mid, "high": high, "level": level,
                "beat": beat, "centroid": centroid}


# ---------------------------------------------------------------- 顏色映射
class ColorMapper:
    """
    beat     模式：每個節拍色相跳一格，亮度跟著低音脈動（最有「派對感」）
    spectrum 模式：色相跟著音色亮暗（頻譜重心）平滑變化，低沉偏紅、明亮偏藍紫
    """

    def __init__(self, mode="beat", hue_step=60, min_bright=0.15, smooth=0.6):
        self.mode = mode
        self.hue = 0.0
        self.hue_step = hue_step
        self.min_bright = min_bright
        self.smooth = smooth
        self.bright = 0.0
        self.flash = 0.0

    def update(self, f):
        if self.mode == "beat":
            if f["beat"]:
                self.hue = (self.hue + self.hue_step) % 360
                self.flash = 1.0
            target_hue = self.hue
        else:
            c = np.clip((np.log2(max(f["centroid"], 100)) - np.log2(200)) / 5, 0, 1)
            target_hue = c * 280  # 紅 → 紫
            self.hue = self.hue * self.smooth + target_hue * (1 - self.smooth)

        self.flash *= 0.80  # 節拍閃光衰減
        target = max(f["level"], self.flash)
        self.bright = self.bright * self.smooth + target * (1 - self.smooth)
        bright = self.min_bright + (1 - self.min_bright) * min(self.bright, 1.0)
        return self.hue % 360, 1.0, bright  # H(0-360), S(0-1), I(0-1)


# ---------------------------------------------------------------- DMX 輸出
def hsi_to_dmx(h, s, i, mode):
    if mode == "hsi":  # Godox HSI 8-bit：亮度、色相、飽和度
        return [round(i * 255), round(h / 360 * 255), round(s * 255)]
    r, g, b = colorsys.hsv_to_rgb(h / 360, s, 1.0)  # Godox RGB 8-bit：亮度、R、G、B
    return [round(i * 255), round(r * 255), round(g * 255), round(b * 255)]


class ConsoleOut:
    def send(self, universe, h, s, i, values):
        r, g, b = (round(c * 255) for c in colorsys.hsv_to_rgb(h / 360, s, i))
        sys.stdout.write(f"\r\x1b[48;2;{r};{g};{b}m{' ' * 20}\x1b[0m "
                         f"H={h:5.1f} S={s:.2f} I={i:.2f} DMX={values}   ")
        sys.stdout.flush()


class ArtNetOut:
    def __init__(self, host, universe=0):
        self.addr = (host, 6454)
        self.universe = universe
        self.seq = 0
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)

    def send(self, universe, h, s, i, values):
        data = bytes(universe)
        self.seq = self.seq % 255 + 1
        pkt = (b"Art-Net\x00" + struct.pack("<H", 0x5000) + struct.pack(">H", 14)
               + bytes([self.seq, 0]) + struct.pack("<H", self.universe)
               + struct.pack(">H", len(data)) + data)
        self.sock.sendto(pkt, self.addr)


class EnttecProOut:
    """Enttec DMX USB Pro 協定（label 6 = 送出 DMX）。"""

    def __init__(self, port):
        import serial  # pip install pyserial
        self.ser = serial.Serial(port, baudrate=57600, timeout=1)

    def send(self, universe, h, s, i, values):
        data = b"\x00" + bytes(universe)  # 起始碼 0 + 512 通道
        self.ser.write(b"\x7e\x06" + struct.pack("<H", len(data)) + data + b"\xe7")


# ---------------------------------------------------------------- 主程式
def main():
    p = argparse.ArgumentParser(description="神牛燈隨音樂變色")
    p.add_argument("--input", default="mic", help="mic 或 WAV 檔路徑")
    p.add_argument("--device", default=None, help="音訊輸入裝置名稱或編號")
    p.add_argument("--output", choices=["console", "godox", "artnet", "enttec"],
                   default="console")
    p.add_argument("--config", default="godox_config.json", help="godox 藍牙輸出的設定檔")
    p.add_argument("--ble-rate", type=float, default=12, help="藍牙每秒最多送幾次顏色")
    p.add_argument("--artnet-host", default="255.255.255.255")
    p.add_argument("--artnet-universe", type=int, default=0)
    p.add_argument("--port", default="/dev/ttyUSB0", help="Enttec 的序列埠，例如 COM3")
    p.add_argument("--address", type=int, nargs="+", default=[1],
                   help="每盞燈的 DMX 起始位址，可給多個，例如 1 4 7")
    p.add_argument("--dmx-mode", choices=["hsi", "rgb"], default="hsi")
    p.add_argument("--color-mode", choices=["beat", "spectrum"], default="beat")
    p.add_argument("--sensitivity", type=float, default=1.5, help="越小越容易判定為節拍")
    p.add_argument("--fps", type=float, default=40, help="DMX 更新頻率")
    p.add_argument("--list-devices", action="store_true")
    a = p.parse_args()

    if a.list_devices:
        import sounddevice as sd
        print(sd.query_devices())
        return

    blocks = mic_blocks(a.device) if a.input == "mic" else wav_blocks(a.input)
    def godox():
        from godox_ble import GodoxBleOut
        return GodoxBleOut(a.config, rate=a.ble_rate)

    out = {"console": ConsoleOut, "godox": godox,
           "artnet": lambda: ArtNetOut(a.artnet_host, a.artnet_universe),
           "enttec": lambda: EnttecProOut(a.port)}[a.output]()
    analyzer = Analyzer(sensitivity=a.sensitivity)
    mapper = ColorMapper(mode=a.color_mode)
    universe = [0] * 512
    t, last_send, beats = 0.0, -1.0, 0

    try:
        for x in blocks:
            t += BLOCK / SAMPLE_RATE
            f = analyzer.process(x, t)
            beats += f["beat"]
            h, s, i = mapper.update(f)
            if t - last_send >= 1 / a.fps:
                values = hsi_to_dmx(h, s, i, a.dmx_mode)
                for addr in a.address:
                    universe[addr - 1:addr - 1 + len(values)] = values
                out.send(universe, h, s, i, values)
                last_send = t
    except KeyboardInterrupt:
        pass
    finally:
        if hasattr(out, "close"):
            out.close()
        print(f"\n結束，共偵測到 {beats} 個節拍（{t:.1f} 秒）")


if __name__ == "__main__":
    main()
