import SwiftUI
import UniformTypeIdentifiers

@main
struct GodoxMusicLightApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

@MainActor
final class LightController: ObservableObject {
    @Published var config: MeshConfig? = MeshConfig.load()
    @Published var link: MeshLink?
    @Published var running = false
    @Published var color = HSIColor(hue: 0, saturation: 1, intensity: 0)
    @Published var errorText: String?
    @Published var mode: ColorMode = .beat { didSet { mapper.mode = mode } }
    @Published var sensitivity: Double = 1.5 { didSet { audio.sensitivity = sensitivity } }
    @Published var maxBrightness: Double = 1.0 { didSet { mapper.maxBrightness = maxBrightness } }

    private let audio = AudioEngine()
    private let mapper = ColorMapper()

    func importDB(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            // 先複製到暫存資料夾再開，避免 iCloud 檔案或唯讀位置造成 SQLite 開檔失敗
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("GodoxLight.db")
            try? FileManager.default.removeItem(at: tmp)
            try FileManager.default.copyItem(at: url, to: tmp)
            let cfg = try MeshConfig.importFrom(dbURL: tmp)
            cfg.save()
            config = cfg
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }

    func connect() {
        guard let cfg = config, let l = MeshLink(config: cfg) else {
            errorText = "金鑰格式不正確，請重新匯入"
            return
        }
        link?.disconnect()
        link = l
        l.connect()
    }

    func toggleMusic() {
        if running {
            audio.stop()
            running = false
            return
        }
        audio.onFeatures = { [weak self] f in
            Task { @MainActor in
                guard let self else { return }
                let c = self.mapper.update(f)
                self.color = c
                self.link?.setColor(c)
            }
        }
        do {
            try audio.start()
            running = true
        } catch {
            errorText = "無法使用麥克風：\(error.localizedDescription)"
        }
    }
}

struct ContentView: View {
    @StateObject private var ctl = LightController()
    @State private var showPicker = false

    var body: some View {
        NavigationStack {
            Form {
                Section("燈") {
                    if let cfg = ctl.config {
                        Text("已匯入 \(cfg.lights.count) 盞燈：\(cfg.lightNames.joined(separator: "、"))")
                    } else {
                        Text("還沒匯入金鑰。請先把 Godox App 資料夾裡的 GodoxLight.db 存到「檔案」App。")
                            .font(.footnote)
                    }
                    Button(ctl.config == nil ? "匯入 GodoxLight.db" : "重新匯入") { showPicker = true }
                    if ctl.config != nil {
                        if let link = ctl.link {
                            LinkStatusRow(link: link, connect: ctl.connect)
                        } else {
                            Button("連線到燈", action: ctl.connect)
                        }
                    }
                }

                Section("音樂") {
                    Button(ctl.running ? "停止" : "開始聽音樂") { ctl.toggleMusic() }
                    Picker("模式", selection: $ctl.mode) {
                        ForEach(ColorMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    VStack(alignment: .leading) {
                        Text("節拍靈敏度（越左越敏感）")
                        Slider(value: $ctl.sensitivity, in: 1.1...2.5)
                    }
                    VStack(alignment: .leading) {
                        Text("最大亮度 \(Int(ctl.maxBrightness * 100))%")
                        Slider(value: $ctl.maxBrightness, in: 0.2...1.0)
                    }
                }

                Section("目前顏色") {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(hue: ctl.color.hue / 360, saturation: ctl.color.saturation,
                                    brightness: max(0.15, ctl.color.intensity)))
                        .frame(height: 80)
                    Text("H \(Int(ctl.color.hue))°  I \(Int(ctl.color.intensity * 100))%")
                        .font(.caption.monospaced())
                }

                if let e = ctl.errorText {
                    Section { Text(e).foregroundStyle(.red) }
                }
            }
            .navigationTitle("神牛音樂燈")
            .fileImporter(isPresented: $showPicker, allowedContentTypes: [.item]) { result in
                if case .success(let url) = result { ctl.importDB(url) }
            }
        }
    }
}

struct LinkStatusRow: View {
    @ObservedObject var link: MeshLink
    let connect: () -> Void

    var body: some View {
        switch link.state {
        case .ready:
            Label("已連線", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .scanning, .connecting, .probing:
            HStack { ProgressView(); Text("連線中…（請確認 Godox App 已關閉）") }
        case .failed(let msg):
            VStack(alignment: .leading) {
                Text(msg).foregroundStyle(.red)
                Button("重新連線", action: connect)
            }
        case .idle:
            Button("連線到燈", action: connect)
        }
    }
}
