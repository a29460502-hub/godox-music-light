import CoreBluetooth
import Foundation

/// 用 CoreBluetooth 連到任一盞 Godox 燈（Mesh Proxy），再透過它把指令送給 mesh 裡所有的燈。
/// 注意：燈一次只接受一個藍牙連線，使用前要先把 Godox Light App 完全關掉（從背景滑掉）。
@MainActor
final class MeshLink: NSObject, ObservableObject {
    enum State: Equatable {
        case idle, scanning, connecting, probing, ready
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    private let config: MeshConfig
    private let keys: MeshKeys
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var dataIn: CBCharacteristic?
    private var rx: [UInt8] = []
    private var filterAccepted = false
    private var sendTimer: Timer?
    private var pending: HSIColor?
    private var lastSent: (Int, Int, Int)?

    /// 每秒最多送幾次顏色。藍牙 Mesh 太快燈會跟不上
    var sendRate: Double = 12

    // 序號與 IV index 存在 UserDefaults，序號只能往上加，不能倒退
    private var seq: UInt32 {
        get { UInt32(UserDefaults.standard.integer(forKey: "mesh.seq")) }
        set { UserDefaults.standard.set(Int(newValue), forKey: "mesh.seq") }
    }
    private var iv: UInt32 {
        get { UInt32(UserDefaults.standard.integer(forKey: "mesh.iv")) }
        set { UserDefaults.standard.set(Int(newValue), forKey: "mesh.iv") }
    }

    private static let probeSteps: [UInt32] = [0x10, 0x40000, 0x50000, 0x60000, 0x80000, 0xA0000,
                                               0xC0000, 0x100000, 0x180000, 0x200000, 0x300000, 0x500000]

    init?(config: MeshConfig) {
        guard let keys = MeshKeys(netKeyHex: config.netKey, appKeyHex: config.appKey) else { return nil }
        self.config = config
        self.keys = keys
        super.init()
    }

    func connect() {
        state = .scanning
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func disconnect() {
        sendTimer?.invalidate()
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        state = .idle
    }

    /// 由音訊那邊呼叫，只記下最新的顏色，定時器會依 sendRate 送出
    func setColor(_ c: HSIColor) { pending = c }

    func setPower(_ on: Bool) { sendAccess(GodoxProtocol.vendorOpcode + GodoxProtocol.power(on)) }

    // MARK: - 送出

    private func nextSeq() -> UInt32 {
        seq &+= 1
        return seq
    }

    private func write(type: UInt8, _ pdu: [UInt8]) {
        guard let p = peripheral, let ch = dataIn else { return }
        let mtu = max(20, p.maximumWriteValueLength(for: .withoutResponse))
        for seg in GodoxProtocol.proxySegments(type: type, pdu, chunk: mtu) {
            p.writeValue(Data(seg), for: ch, type: .withoutResponse)
        }
    }

    private func sendProxyConfig(_ payload: [UInt8]) {
        let pdu = GodoxProtocol.networkPDU(keys, iv: iv, ctl: true, ttl: 0, seq: nextSeq(),
                                           src: config.srcAddress, dst: 0, transport: payload, proxy: true)
        write(type: 2, pdu)
    }

    private func sendAccess(_ access: [UInt8]) {
        for dst in config.lights {
            let s = nextSeq()
            let upper = GodoxProtocol.upperTransport(keys, iv: iv, seq: s, src: config.srcAddress, dst: dst,
                                                     access: access)
            let pdu = GodoxProtocol.networkPDU(keys, iv: iv, ctl: false, ttl: 4, seq: s,
                                               src: config.srcAddress, dst: dst, transport: upper)
            write(type: 0, pdu)
        }
    }

    private func flushColor() {
        guard state == .ready, let c = pending else { return }
        // 量化：亮度 1%、色相 3°，沒變就不送，省藍牙頻寬
        let q = (Int((c.intensity * 100).rounded()), Int(c.hue.rounded()) / 3 * 3, Int((c.saturation * 100).rounded()))
        if let l = lastSent, l == q { return }
        lastSent = q
        sendAccess(GodoxProtocol.vendorOpcode + GodoxProtocol.hsi(brightness: q.0, hue: q.1, saturation: q.2))
    }

    // MARK: - 連線後的設定流程

    private func setupProxyFilter() async -> Bool {
        filterAccepted = false
        sendProxyConfig([0x00, 0x00])  // 設定 accept-list
        try? await Task.sleep(nanoseconds: 200_000_000)
        sendProxyConfig([0x01] + config.srcAddress.bigEndianBytes + [0xFF, 0xFF])
        for _ in 0..<30 {  // 最多等 3 秒
            if filterAccepted { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    private func afterConnected() async {
        try? await Task.sleep(nanoseconds: 1_000_000_000)  // 等網路 beacon 告訴我們 IV index
        state = .probing
        var ok = false
        if seq > 0 {
            seq &+= 1000
            ok = await setupProxyFilter()
        }
        if !ok {
            // 第一次使用（或序號失效）：從小到大試，直到燈回應
            for step in Self.probeSteps where step > seq || seq == 0 {
                seq = step
                if await setupProxyFilter() { ok = true; break }
            }
            if ok { seq &+= 500_000 }  // 安全餘量
        }
        guard ok else {
            state = .failed("燈沒有回應：請確認金鑰正確，且 Godox App 已完全關閉")
            return
        }
        state = .ready
        setPower(true)
        sendTimer = Timer.scheduledTimer(withTimeInterval: 1 / sendRate, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.flushColor() }
        }
    }

    private func handle(type: UInt8, _ pdu: [UInt8]) {
        if type == 1, let newIV = GodoxProtocol.parseBeacon(keys, pdu) {
            iv = newIV
        } else if type == 2, GodoxProtocol.isFilterStatus(keys, iv: iv, pdu) {
            filterAccepted = true
        }
    }
}

// MARK: - CoreBluetooth delegate

extension MeshLink: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            switch central.state {
            case .poweredOn:
                central.scanForPeripherals(withServices: [CBUUID(string: GodoxProtocol.proxyServiceUUID)])
            case .unauthorized:
                state = .failed("沒有藍牙權限，請到「設定」開啟")
            case .poweredOff:
                state = .failed("請打開藍牙")
            default:
                break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            guard state == .scanning,
                  let sd = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data],
                  let d = sd[CBUUID(string: GodoxProtocol.proxyServiceUUID)].map({ [UInt8]($0) }),
                  d.count >= 9, d[0] == 0, Array(d[1..<9]) == keys.networkID
            else { return }
            central.stopScan()
            state = .connecting
            self.peripheral = peripheral
            peripheral.delegate = self
            central.connect(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([CBUUID(string: GodoxProtocol.proxyServiceUUID)])
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                                    error: Error?) {
        MainActor.assumeIsolated { state = .failed("連線失敗：\(error?.localizedDescription ?? "未知原因")") }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        MainActor.assumeIsolated {
            sendTimer?.invalidate()
            if state != .idle { state = .failed("連線中斷，請重新連線") }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let svc = peripheral.services?.first else { return }
        peripheral.discoverCharacteristics([CBUUID(string: GodoxProtocol.dataInUUID),
                                            CBUUID(string: GodoxProtocol.dataOutUUID)], for: svc)
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        MainActor.assumeIsolated {
            for ch in service.characteristics ?? [] {
                if ch.uuid == CBUUID(string: GodoxProtocol.dataInUUID) { dataIn = ch }
                if ch.uuid == CBUUID(string: GodoxProtocol.dataOutUUID) { peripheral.setNotifyValue(true, for: ch) }
            }
            Task { await afterConnected() }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        guard let data = characteristic.value, !data.isEmpty else { return }
        let bytes = [UInt8](data)
        MainActor.assumeIsolated {
            let sar = bytes[0] >> 6, type = bytes[0] & 0x3F
            switch sar {
            case 0: handle(type: type, Array(bytes.dropFirst()))
            case 1: rx = Array(bytes.dropFirst())
            case 2: rx += bytes.dropFirst()
            default:
                rx += bytes.dropFirst()
                handle(type: type, rx)
            }
        }
    }
}
