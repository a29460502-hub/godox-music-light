import Foundation
import SQLite3

/// 燈的 mesh 金鑰與位址。從 Godox Light App 的 GodoxLight.db 匯入一次，之後存在本機。
struct MeshConfig: Codable, Equatable {
    var netKey: String
    var appKey: String
    var lights: [UInt16]
    var lightNames: [String]
    /// 本 App 在 mesh 裡的位址，不可與 Godox App（0x0100）或其他控制器相同
    var srcAddress: UInt16 = 0x0600

    private static let storeKey = "mesh.config"

    static func load() -> MeshConfig? {
        guard let d = UserDefaults.standard.data(forKey: storeKey) else { return nil }
        return try? JSONDecoder().decode(MeshConfig.self, from: d)
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.storeKey)
    }

    enum ImportError: LocalizedError {
        case cannotOpen, noProject, noLights
        var errorDescription: String? {
            switch self {
            case .cannotOpen: return "無法開啟這個檔案，請選 GodoxLight.db"
            case .noProject: return "檔案裡找不到 Godox 專案資料"
            case .noLights: return "找不到已配對的 Godox 燈，請先用 Godox App 配對 ML100R"
            }
        }
    }

    /// 讀 GodoxLight.db 的 Project.meshJson，挑出燈最多的那個專案
    static func importFrom(dbURL: URL) throws -> MeshConfig {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw ImportError.cannotOpen
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT meshJson FROM Project", -1, &stmt, nil) == SQLITE_OK else {
            throw ImportError.noProject
        }
        defer { sqlite3_finalize(stmt) }

        var best: MeshConfig?
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let text = sqlite3_column_text(stmt, 0) else { continue }
            if let cfg = parse(meshJson: String(cString: text)),
               cfg.lights.count > (best?.lights.count ?? 0) {
                best = cfg
            }
        }
        guard let result = best else { throw ImportError.noLights }
        return result
    }

    /// 解析 Bluetooth Mesh CDB JSON；只挑公司代碼 0211（Godox）的節點
    static func parse(meshJson: String) -> MeshConfig? {
        guard let data = meshJson.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let net = (obj["netKeys"] as? [[String: Any]])?.first?["key"] as? String,
              let app = (obj["appKeys"] as? [[String: Any]])?.first?["key"] as? String,
              let nodes = obj["nodes"] as? [[String: Any]] else { return nil }
        var addrs: [UInt16] = [], names: [String] = []
        for n in nodes where (n["cid"] as? String)?.lowercased() == "0211" {
            guard let a = n["unicastAddress"] as? String, let v = UInt16(a, radix: 16) else { continue }
            addrs.append(v)
            names.append(n["name"] as? String ?? String(format: "%04X", v))
        }
        guard !addrs.isEmpty else { return nil }
        return MeshConfig(netKey: net, appKey: app, lights: addrs, lightNames: names)
    }
}
