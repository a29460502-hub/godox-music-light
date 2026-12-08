import Foundation

// Bluetooth Mesh 用到的加密：AES-128、AES-CMAC、AES-CCM，以及 k2/k3/k4 金鑰衍生。
// 用純 Swift 寫，不依賴 CommonCrypto，方便單元測試。每則訊息只需要幾個 AES 區塊，效能不是問題。

// MARK: - AES-128（只需要加密方向）

struct AES128 {
    private var roundKeys: [UInt8]  // 176 bytes

    private static let sbox: [UInt8] = [
        0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
        0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
        0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
        0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
        0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
        0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
        0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
        0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
        0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
        0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
        0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
        0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
        0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
        0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
        0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
        0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
    ]
    private static let rcon: [UInt8] = [0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36]

    init(key: [UInt8]) {
        precondition(key.count == 16, "AES-128 key must be 16 bytes")
        var w = key
        w.reserveCapacity(176)
        var i = 16
        while i < 176 {
            var t = Array(w[(i - 4)..<i])
            if i % 16 == 0 {
                t = [t[1], t[2], t[3], t[0]].map { AES128.sbox[Int($0)] }
                t[0] ^= AES128.rcon[i / 16 - 1]
            }
            for j in 0..<4 { w.append(w[i - 16 + j] ^ t[j]) }
            i += 4
        }
        roundKeys = w
    }

    private static func xtime(_ b: UInt8) -> UInt8 { (b << 1) ^ ((b & 0x80) != 0 ? 0x1b : 0) }

    func encrypt(_ block: [UInt8]) -> [UInt8] {
        precondition(block.count == 16)
        var s = block
        for i in 0..<16 { s[i] ^= roundKeys[i] }
        for round in 1...10 {
            // SubBytes
            for i in 0..<16 { s[i] = AES128.sbox[Int(s[i])] }
            // ShiftRows（狀態以 column-major 儲存：s[c*4 + r]）
            var t = s
            for c in 0..<4 { for r in 0..<4 { t[c * 4 + r] = s[((c + r) % 4) * 4 + r] } }
            s = t
            // MixColumns（最後一輪不做）
            if round != 10 {
                for c in 0..<4 {
                    let a0 = s[c * 4], a1 = s[c * 4 + 1], a2 = s[c * 4 + 2], a3 = s[c * 4 + 3]
                    let all = a0 ^ a1 ^ a2 ^ a3
                    s[c * 4] = a0 ^ all ^ AES128.xtime(a0 ^ a1)
                    s[c * 4 + 1] = a1 ^ all ^ AES128.xtime(a1 ^ a2)
                    s[c * 4 + 2] = a2 ^ all ^ AES128.xtime(a2 ^ a3)
                    s[c * 4 + 3] = a3 ^ all ^ AES128.xtime(a3 ^ a0)
                }
            }
            // AddRoundKey
            for i in 0..<16 { s[i] ^= roundKeys[round * 16 + i] }
        }
        return s
    }
}

// MARK: - AES-CMAC (RFC 4493)

enum MeshCrypto {
    static func cmac(key: [UInt8], _ msg: [UInt8]) -> [UInt8] {
        let aes = AES128(key: key)
        func dbl(_ b: [UInt8]) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: 16)
            var carry: UInt8 = 0
            for i in stride(from: 15, through: 0, by: -1) {
                out[i] = (b[i] << 1) | carry
                carry = b[i] >> 7
            }
            if b[0] & 0x80 != 0 { out[15] ^= 0x87 }
            return out
        }
        let l = aes.encrypt([UInt8](repeating: 0, count: 16))
        let k1 = dbl(l), k2 = dbl(k1)
        let n = max(1, (msg.count + 15) / 16)
        let complete = !msg.isEmpty && msg.count % 16 == 0
        var x = [UInt8](repeating: 0, count: 16)
        for i in 0..<n {
            var block = [UInt8](repeating: 0, count: 16)
            let start = i * 16
            let end = min(start + 16, msg.count)
            if start < end { block.replaceSubrange(0..<(end - start), with: msg[start..<end]) }
            if i == n - 1 {
                if complete {
                    for j in 0..<16 { block[j] ^= k1[j] }
                } else {
                    block[end - start] = 0x80
                    for j in 0..<16 { block[j] ^= k2[j] }
                }
            }
            for j in 0..<16 { x[j] ^= block[j] }
            x = aes.encrypt(x)
        }
        return x
    }

    // MARK: AES-CCM（L = 2，nonce 13 bytes，無附加資料）

    private static func ccmTag(_ aes: AES128, nonce: [UInt8], _ plain: [UInt8], micLen: Int) -> [UInt8] {
        var b0: [UInt8] = [UInt8(((micLen - 2) / 2) << 3 | 1)] + nonce
        b0 += [UInt8(plain.count >> 8), UInt8(plain.count & 0xff)]
        var x = aes.encrypt(b0)
        var i = 0
        while i < plain.count {
            for j in 0..<16 where i + j < plain.count { x[j] ^= plain[i + j] }
            x = aes.encrypt(x)
            i += 16
        }
        return x
    }

    private static func ctr(_ aes: AES128, nonce: [UInt8], counter: Int) -> [UInt8] {
        aes.encrypt([0x01] + nonce + [UInt8(counter >> 8), UInt8(counter & 0xff)])
    }

    private static func ctrXor(_ aes: AES128, nonce: [UInt8], _ data: [UInt8]) -> [UInt8] {
        var out = data
        var i = 0, counter = 1
        while i < data.count {
            let ks = ctr(aes, nonce: nonce, counter: counter)
            for j in 0..<16 where i + j < data.count { out[i + j] ^= ks[j] }
            i += 16
            counter += 1
        }
        return out
    }

    /// 回傳 密文 + MIC
    static func ccmEncrypt(key: [UInt8], nonce: [UInt8], _ plain: [UInt8], micLen: Int) -> [UInt8] {
        let aes = AES128(key: key)
        let t = ccmTag(aes, nonce: nonce, plain, micLen: micLen)
        let s0 = ctr(aes, nonce: nonce, counter: 0)
        let mic = (0..<micLen).map { t[$0] ^ s0[$0] }
        return ctrXor(aes, nonce: nonce, plain) + mic
    }

    /// 輸入 密文 + MIC，驗證失敗回傳 nil
    static func ccmDecrypt(key: [UInt8], nonce: [UInt8], _ data: [UInt8], micLen: Int) -> [UInt8]? {
        guard data.count >= micLen else { return nil }
        let aes = AES128(key: key)
        let plain = ctrXor(aes, nonce: nonce, Array(data[0..<(data.count - micLen)]))
        let t = ccmTag(aes, nonce: nonce, plain, micLen: micLen)
        let s0 = ctr(aes, nonce: nonce, counter: 0)
        let mic = (0..<micLen).map { t[$0] ^ s0[$0] }
        return mic == Array(data[(data.count - micLen)...]) ? plain : nil
    }

    // MARK: Mesh 金鑰衍生（Mesh Profile 3.8.2）

    static func s1(_ m: [UInt8]) -> [UInt8] { cmac(key: [UInt8](repeating: 0, count: 16), m) }

    static func k2(_ n: [UInt8]) -> (nid: UInt8, encKey: [UInt8], privKey: [UInt8]) {
        let t = cmac(key: s1(Array("smk2".utf8)), n)
        let t1 = cmac(key: t, [0x00, 0x01])
        let t2 = cmac(key: t, t1 + [0x00, 0x02])
        let t3 = cmac(key: t, t2 + [0x00, 0x03])
        return (t1[15] & 0x7f, t2, t3)
    }

    static func k3(_ n: [UInt8]) -> [UInt8] {
        Array(cmac(key: cmac(key: s1(Array("smk3".utf8)), n), Array("id64".utf8) + [0x01]).suffix(8))
    }

    static func k4(_ n: [UInt8]) -> UInt8 {
        cmac(key: cmac(key: s1(Array("smk4".utf8)), n), Array("id6".utf8) + [0x01])[15] & 0x3f
    }

    static func beaconKey(_ n: [UInt8]) -> [UInt8] {
        cmac(key: cmac(key: s1(Array("nkbk".utf8)), n), Array("id128".utf8) + [0x01])
    }
}

extension Array where Element == UInt8 {
    init?(hex: String) {
        let s = hex.filter { !$0.isWhitespace }
        guard s.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            guard let b = UInt8(s[i..<j], radix: 16) else { return nil }
            out.append(b)
            i = j
        }
        self = out
    }

    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
