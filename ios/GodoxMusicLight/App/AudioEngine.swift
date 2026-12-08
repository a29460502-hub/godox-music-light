import AVFoundation
import Accelerate

/// 用麥克風收音，每 1024 個樣本做一次 FFT，交給 BeatDetector。
/// 註：iOS 不允許 App 直接擷取其他 App（Spotify、Apple Music）播放的聲音，所以這裡用麥克風收現場的音樂。
final class AudioEngine {
    private let engine = AVAudioEngine()
    private let fftSize = 1024
    private var detector: BeatDetector?
    private var fftSetup: vDSP.FFT<DSPSplitComplex>?
    private var window: [Float] = []
    private var buffer: [Float] = []
    private var time: Double = 0

    /// 在背景執行緒呼叫
    var onFeatures: ((AudioFeatures) -> Void)?

    var sensitivity: Double = 1.5 {
        didSet { detector?.sensitivity = sensitivity }
    }

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker])
        try session.setActive(true)

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let det = BeatDetector(sampleRate: format.sampleRate, fftSize: fftSize)
        det.sensitivity = sensitivity
        detector = det
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: fftSize, isHalfWindow: false)
        fftSetup = vDSP.FFT(log2n: vDSP_Length(log2(Double(fftSize))), radix: .radix2, ofType: DSPSplitComplex.self)
        buffer.removeAll()
        time = 0

        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(fftSize), format: format) { [weak self] buf, _ in
            guard let self, let ch = buf.floatChannelData?[0] else { return }
            self.buffer.append(contentsOf: UnsafeBufferPointer(start: ch, count: Int(buf.frameLength)))
            while self.buffer.count >= self.fftSize {
                let block = Array(self.buffer.prefix(self.fftSize))
                self.buffer.removeFirst(self.fftSize)
                self.time += Double(self.fftSize) / format.sampleRate
                let mag = self.magnitudes(block)
                if let f = self.detector?.process(mag: mag, time: self.time) {
                    self.onFeatures?(f)
                }
            }
        }
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func magnitudes(_ block: [Float]) -> [Double] {
        guard let fft = fftSetup else { return [] }
        let windowed = vDSP.multiply(block, window)
        let half = fftSize / 2
        var inReal = [Float](repeating: 0, count: half)
        var inImag = [Float](repeating: 0, count: half)
        var outReal = [Float](repeating: 0, count: half)
        var outImag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        let complexInput: [DSPComplex] = windowed.withUnsafeBytes { Array($0.bindMemory(to: DSPComplex.self)) }
        inReal.withUnsafeMutableBufferPointer { irp in
            inImag.withUnsafeMutableBufferPointer { iip in
                outReal.withUnsafeMutableBufferPointer { orp in
                    outImag.withUnsafeMutableBufferPointer { oip in
                        var input = DSPSplitComplex(realp: irp.baseAddress!, imagp: iip.baseAddress!)
                        var output = DSPSplitComplex(realp: orp.baseAddress!, imagp: oip.baseAddress!)
                        vDSP.convert(interleavedComplexVector: complexInput, toSplitComplexVector: &input)
                        fft.forward(input: input, output: &output)
                        vDSP.absolute(output, result: &mags)
                    }
                }
            }
        }
        // vDSP 的實數 FFT 會多乘 2，這裡統一縮放；BeatDetector 只看相對變化，所以比例不影響結果
        return mags.map { Double($0) / Double(fftSize) } + [0]
    }
}
