import Foundation

// Godox 燈的 Bluetooth Mesh 協定。
// 協定細節改寫自 SegulaLabs/ha-godox-ble-mesh（MIT License, Copyright (c) 2026 Guy），
// 並與 binary-person/ha-godox-mesh（MIT）交叉比對。原作者在 TL60 驗證，ML100R 尚未實測。

struct MeshKeys {
    let netKey: [UInt8]
    let appKey: [UInt8]
    let nid: UInt8
    let encKey: [UInt8]
    let privKey: [UInt8]
    let networkID: [UInt8]
    let beaconKey: [UInt8]
    let aid: UInt8

    init?(netKeyHex: String, appKeyHex: String) {
        guard let nk = [UInt8](hex: netKeyHex), nk.count == 16,
              let ak = [UInt8](hex: appKeyHex), ak.count == 16 else { return nil }
        netKey = nk
        appKey = ak
        (nid, encKey, privKey) = MeshCrypto.k2(nk)
        networkID = MeshCrypto.k3(nk)
        beaconKey = MeshCrypto.beaconKey(nk)
        aid = MeshCrypto.k4(ak)
    }
}

enum GodoxProtocol {
    static let proxyServiceUUID = "1828"
    static let dataInUUID = "2ADD"
    static let dataOutUUID = "2ADE"
    static let vendorOpcode: [UInt8] = [0xF0, 0x11, 0x02]  // 0x0211F0，Godox 公司代碼 0x0211

    // MARK: Godox 8-byte 指令

    static func crc(_ data: [UInt8]) -> UInt8 {  // CRC-8/MAXIM
        var crc: UInt8 = 0
        for b in data {
            crc ^= b
            for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0x8C : crc >> 1 }
        }
        return crc
    }

    static func frame(_ cmd: UInt8, _ data: [UInt8], end: UInt8 = 0xFF) -> [UInt8] {
        var body: [UInt8] = [cmd]
        body += data
        body += [UInt8](repeating: 0xFF, count: 5 - data.count)
        body.append(end)
        return body + [crc(body)]
    }

    /// Godox 的開關是反的：0 = 開、1 = 關
    static func power(_ on: Bool) -> [UInt8] { frame(0xFE, [on ? 0 : 1]) }

    /// 亮度 0-100%、色相 0-360°、飽和度 0-100%
    static func hsi(brightness: Int, hue: Int, saturation: Int) -> [UInt8] {
        let b = UInt8(clamping: max(0, min(100, brightness)))
        let h = max(0, min(360, hue))
        let s = UInt8(clamping: max(0, min(100, saturation)))
        return frame(0xF1, [b, UInt8(h & 0xFF), UInt8(h >> 8), s, 0], end: 0)
    }

    // MARK: Mesh 封包

    private static func pecb(_ k: MeshKeys, iv: UInt32, _ random: ArraySlice<UInt8>) -> [UInt8] {
        var block = [UInt8](repeating: 0, count: 5)
        block += iv.bigEndianBytes
        block += random.prefix(7)
        return AES128(key: k.privKey).encrypt(block)
    }

    static func networkPDU(_ k: MeshKeys, iv: UInt32, ctl: Bool, ttl: UInt8, seq: UInt32,
                           src: UInt16, dst: UInt16, transport: [UInt8], proxy: Bool = false) -> [UInt8] {
        let ctlTTL = (ctl ? UInt8(0x80) : 0) | (ttl & 0x7F)
        let seq3 = Array(seq.bigEndianBytes.suffix(3))
        var nonce: [UInt8] = [proxy ? 0x03 : 0x00, proxy ? 0 : ctlTTL]
        nonce += seq3
        nonce += src.bigEndianBytes
        nonce += [0, 0]
        nonce += iv.bigEndianBytes
        let enc = MeshCrypto.ccmEncrypt(key: k.encKey, nonce: nonce, dst.bigEndianBytes + transport,
                                        micLen: ctl ? 8 : 4)
        let header: [UInt8] = [ctlTTL] + seq3 + src.bigEndianBytes
        let p = pecb(k, iv: iv, enc[...])
        let obf = (0..<6).map { header[$0] ^ p[$0] }
        let first = UInt8(truncatingIfNeeded: (iv & 1) << 7) | k.nid
        return [first] + obf + enc
    }

    static func upperTransport(_ k: MeshKeys, iv: UInt32, seq: UInt32, src: UInt16, dst: UInt16,
                               access: [UInt8]) -> [UInt8] {
        var nonce: [UInt8] = [0x01, 0x00]
        nonce += seq.bigEndianBytes.suffix(3)
        nonce += src.bigEndianBytes
        nonce += dst.bigEndianBytes
        nonce += iv.bigEndianBytes
        return [0x40 | k.aid] + MeshCrypto.ccmEncrypt(key: k.appKey, nonce: nonce, access, micLen: 4)
    }

    /// 把 PDU 切成 GATT 可寫入的片段（MTU 預設 20 bytes）
    static func proxySegments(type: UInt8, _ pdu: [UInt8], chunk: Int = 20) -> [[UInt8]] {
        let room = chunk - 1
        if pdu.count <= room { return [[type] + pdu] }
        var parts: [[UInt8]] = []
        var i = 0
        while i < pdu.count {
            parts.append(Array(pdu[i..<min(i + room, pdu.count)]))
            i += room
        }
        return parts.enumerated().map { idx, part in
            let sar: UInt8 = idx == 0 ? 1 : (idx == parts.count - 1 ? 3 : 2)
            return [(sar << 6) | type] + part
        }
    }

    /// 解析網路 beacon，成功回傳 IV index
    static func parseBeacon(_ k: MeshKeys, _ pdu: [UInt8]) -> UInt32? {
        guard pdu.count == 22, pdu[0] == 0x01, Array(pdu[2..<10]) == k.networkID else { return nil }
        guard Array(MeshCrypto.cmac(key: k.beaconKey, Array(pdu[1..<14])).prefix(8)) == Array(pdu[14..<22])
        else { return nil }
        return UInt32(pdu[10]) << 24 | UInt32(pdu[11]) << 16 | UInt32(pdu[12]) << 8 | UInt32(pdu[13])
    }

    /// 判斷是不是 proxy 的 Filter Status 回覆（代表序號被接受了）
    static func isFilterStatus(_ k: MeshKeys, iv: UInt32, _ pdu: [UInt8]) -> Bool {
        guard pdu.count >= 14, pdu[0] & 0x7F == k.nid else { return false }
        for candidate in [iv, iv &- 1] where (candidate & 1) == UInt32(pdu[0] >> 7) {
            let p = pecb(k, iv: candidate, pdu[7...])
            let hdr = (0..<6).map { pdu[1 + $0] ^ p[$0] }
            var nonce: [UInt8] = [0x03, 0x00]
            nonce += hdr[1..<6]
            nonce += [0, 0]
            nonce += candidate.bigEndianBytes
            if let plain = MeshCrypto.ccmDecrypt(key: k.encKey, nonce: nonce, Array(pdu[7...]), micLen: 8),
               plain.count >= 3 {
                return plain[2] == 0x03
            }
        }
        return false
    }
}

extension FixedWidthInteger {
    var bigEndianBytes: [UInt8] {
        withUnsafeBytes(of: self.bigEndian) { Array($0) }
    }
}
