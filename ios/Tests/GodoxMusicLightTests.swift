import XCTest
@testable import GodoxMusicLight

/// 用公開的標準測試向量驗證加密與 Godox 指令。在 Xcode 按 ⌘U 執行。
final class GodoxMusicLightTests: XCTestCase {
    func h(_ s: String) -> [UInt8] { [UInt8](hex: s)! }

    func testAES_FIPS197() {
        let out = AES128(key: h("000102030405060708090a0b0c0d0e0f")).encrypt(h("00112233445566778899aabbccddeeff"))
        XCTAssertEqual(out.hex, "69c4e0d86a7b0430d8cdb78070b4c55a")
    }

    func testCMAC_RFC4493() {
        let k = h("2b7e151628aed2a6abf7158809cf4f3c")
        XCTAssertEqual(MeshCrypto.cmac(key: k, []).hex, "bb1d6929e95937287fa37d129b756746")
        XCTAssertEqual(MeshCrypto.cmac(key: k, h("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e5130c81c46a35ce411")).hex,
                       "dfa66747de9ae63030ca32611497c827")
    }

    func testMeshKeyDerivation_SpecSamples() {  // Mesh Profile 8.1.3 / 8.1.4 / 8.1.5
        let k2 = MeshCrypto.k2(h("f7a2a44f8e8a8029064f173ddc1e2b00"))
        XCTAssertEqual(k2.nid, 0x7f)
        XCTAssertEqual(k2.encKey.hex, "9f589181a0f50de73c8070c7a6d27f46")
        XCTAssertEqual(k2.privKey.hex, "4c715bd4a64b938f99b453351653124f")
        XCTAssertEqual(MeshCrypto.k3(h("f7a2a44f8e8a8029064f173ddc1e2b00")).hex, "ff046958233db014")
        XCTAssertEqual(MeshCrypto.k4(h("3216d1509884b533248541792b877f98")), 0x38)
    }

    func testGodoxFrames() {  // 來自 Godox App 實際封包紀錄
        XCTAssertEqual(GodoxProtocol.power(false).hex, "fe01ffffffffff48")
        XCTAssertEqual(GodoxProtocol.hsi(brightness: 100, hue: 240, saturation: 100).hex, "f164f000640000fb")
    }

    func testMeshPDUs_MatchPythonPrototype() {  // 預期值由 Python cryptography 函式庫產生
        let k = MeshKeys(netKeyHex: "7dd7364cd842ad18c17c2b820c84c3d6", appKeyHex: "63964771734fbd76e3b40519d1d94a48")!
        let access = GodoxProtocol.vendorOpcode + GodoxProtocol.hsi(brightness: 80, hue: 200, saturation: 100)
        XCTAssertEqual(access.hex, "f01102f150c80064000070")
        let up = GodoxProtocol.upperTransport(k, iv: 0x12345678, seq: 0x3129ab, src: 0x0600, dst: 0x0102, access: access)
        XCTAssertEqual(up.hex, "66cf93de44bff593d1577209385b2443")
        let net = GodoxProtocol.networkPDU(k, iv: 0x12345678, ctl: false, ttl: 4, seq: 0x3129ab,
                                           src: 0x0600, dst: 0x0102, transport: up)
        XCTAssertEqual(net.hex, "68e2cc9dc7c745f4cc03d6aae32c69a815a94e04a7cd4c060d84099ca0")
        let px = GodoxProtocol.networkPDU(k, iv: 0x12345678, ctl: true, ttl: 0, seq: 0x10,
                                          src: 0x0600, dst: 0, transport: [0, 0], proxy: true)
        XCTAssertEqual(px.hex, "6835ac632b01f29115aacd2cbfd0ef3f146f67")
    }

    func testCCMRoundTrip() {
        let key = h("000102030405060708090a0b0c0d0e0f"), nonce = h("000102030405060708090a0b0c")
        let plain = Array(0..<23).map { UInt8($0) }
        let enc = MeshCrypto.ccmEncrypt(key: key, nonce: nonce, plain, micLen: 8)
        XCTAssertEqual(MeshCrypto.ccmDecrypt(key: key, nonce: nonce, enc, micLen: 8), plain)
        var bad = enc; bad[0] ^= 1
        XCTAssertNil(MeshCrypto.ccmDecrypt(key: key, nonce: nonce, bad, micLen: 8))
    }

    func testImportMeshJson() {
        let json = """
        {"netKeys":[{"key":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}],"appKeys":[{"key":"BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB"}],
         "nodes":[{"name":"Telink iOS provisioner node","unicastAddress":"0100"},
                  {"name":"ML100R","unicastAddress":"0102","cid":"0211"}]}
        """
        let cfg = MeshConfig.parse(meshJson: json)
        XCTAssertEqual(cfg?.lights, [0x0102])
        XCTAssertEqual(cfg?.lightNames, ["ML100R"])
    }

    func testBeatDetector_120BPM() {
        let sr = 44100.0, n = 1024
        let det = BeatDetector(sampleRate: sr, fftSize: n)
        var beats = 0
        // 模擬：每 0.5 秒低頻能量突然變大
        for i in 0..<Int(10 * sr / Double(n)) {
            let t = Double(i * n) / sr
            let kick = t.truncatingRemainder(dividingBy: 0.5) < Double(n) / sr
            var mag = [Double](repeating: 0.01, count: n / 2 + 1)
            if kick { for b in 1..<6 { mag[b] = 5 } }
            if det.process(mag: mag, time: t).beat { beats += 1 }
        }
        XCTAssertTrue((18...21).contains(beats), "beats = \(beats)")
    }
}
