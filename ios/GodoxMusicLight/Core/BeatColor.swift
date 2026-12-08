import Foundation

// 節拍偵測與顏色映射（純計算，沒有 iOS 依賴，可以單元測試）。
// 跟 Python 原型 music_light.py 同一套演算法。

struct AudioFeatures {
    var level: Double      // 0~1，自動增益後的整體音量
    var beat: Bool
    var centroid: Double   // 頻譜重心 (Hz)，越高代表聲音越「亮」
}

final class BeatDetector {
    let sampleRate: Double
    let fftSize: Int
    var sensitivity: Double = 1.5     // 越小越容易判定為節拍
    var minBeatGap: Double = 0.18     // 兩拍最短間隔（秒）

    private var prevMag: [Double] = []
    private var fluxHistory: [Double] = []
    private var lastBeat: Double = -1
    private var peak: Double = 1e-6

    init(sampleRate: Double, fftSize: Int) {
        self.sampleRate = sampleRate
        self.fftSize = fftSize
    }

    /// mag：FFT 振幅，長度 fftSize/2 + 1；time：目前時間（秒）
    func process(mag: [Double], time: Double) -> AudioFeatures {
        let binHz = sampleRate / Double(fftSize)
        func band(_ lo: Double, _ hi: Double) -> Double {
            let a = max(0, Int(lo / binHz)), b = min(mag.count, Int(hi / binHz))
            guard b > a else { return 0 }
            var sum = 0.0
            for i in a..<b { sum += mag[i] * mag[i] }
            return (sum / Double(b - a)).squareRoot()
        }
        let total = band(20, 250) + band(250, 2000) + band(2000, 10000)
        peak = max(peak * 0.999, total)
        let level = total / peak

        // 節拍：低頻＋中頻（< 2 kHz）的頻譜增量（spectral flux）超過近 1 秒平均的 sensitivity 倍
        let focusCount = min(mag.count, Int(2000 / binHz))
        let focus = Array(mag[0..<focusCount])
        var flux = 0.0
        if prevMag.count == focus.count {
            for i in 0..<focus.count { flux += max(0, focus[i] - prevMag[i]) }
        }
        prevMag = focus
        fluxHistory.append(flux)
        if fluxHistory.count > 43 { fluxHistory.removeFirst(fluxHistory.count - 43) }
        let avg = fluxHistory.reduce(0, +) / Double(fluxHistory.count)
        let beat = flux > avg * sensitivity && flux > 1e-3 && time - lastBeat > minBeatGap
        if beat { lastBeat = time }

        var num = 0.0, den = 1e-9
        for i in 0..<mag.count { num += Double(i) * binHz * mag[i]; den += mag[i] }
        return AudioFeatures(level: level, beat: beat, centroid: num / den)
    }
}

struct HSIColor: Equatable {
    var hue: Double         // 0-360
    var saturation: Double  // 0-1
    var intensity: Double   // 0-1
}

enum ColorMode: String, CaseIterable, Identifiable {
    case beat = "節拍換色"
    case spectrum = "音色漸變"
    var id: String { rawValue }
}

final class ColorMapper {
    var mode: ColorMode = .beat
    var hueStep: Double = 60
    var minBrightness: Double = 0.15
    var maxBrightness: Double = 1.0
    var smooth: Double = 0.6

    private var hue: Double = 0
    private var bright: Double = 0
    private var flash: Double = 0

    func update(_ f: AudioFeatures) -> HSIColor {
        switch mode {
        case .beat:
            if f.beat {
                hue = (hue + hueStep).truncatingRemainder(dividingBy: 360)
                flash = 1
            }
        case .spectrum:
            let c = min(1, max(0, (log2(max(f.centroid, 100)) - log2(200)) / 5))
            hue = hue * smooth + c * 280 * (1 - smooth)  // 低沉偏紅 → 明亮偏紫
        }
        flash *= 0.8
        bright = bright * smooth + max(f.level, flash) * (1 - smooth)
        let i = minBrightness + (maxBrightness - minBrightness) * min(bright, 1)
        return HSIColor(hue: hue, saturation: 1, intensity: i)
    }
}
