# 神牛音樂燈 · Godox ML100R 隨音樂變色

讓 Godox（神牛）ML100R 透過藍牙跟著音樂節奏變色。

| 資料夾 | 內容 |
|---|---|
| `docs/` | **網頁版**（GitHub Pages），用 iPhone 的 Bluefy 瀏覽器開啟 |
| `ios/` | 原生 iOS App（Swift），日後上架用 |
| `python/` | 電腦版原型（Python） |

**網頁版網址：** https://a29460502-hub.github.io/godox-music-light/

## 使用（網頁版）
1. 先用 Godox Light App 配對好 ML100R。
2. 把 iPhone 接上 Windows 電腦，打開「Apple 裝置」App → iPhone →「檔案」→ Godox，把資料夾存出來，再把 `GodoxLight.db` 存到 iCloud Drive。
3. 在 iPhone 安裝 **Bluefy**（App Store，免費），用它打開上面的網址。
4. 匯入 `GodoxLight.db` → 完全關掉 Godox App → 連線 →「開始聽音樂」。

金鑰只存在你手機的瀏覽器裡，不會上傳。

## 授權與來源
Godox 藍牙協定參考 [SegulaLabs/ha-godox-ble-mesh](https://github.com/SegulaLabs/ha-godox-ble-mesh) 與 [binary-person/ha-godox-mesh](https://github.com/binary-person/ha-godox-mesh)（MIT）。原作者只在 TL60 驗證過，ML100R 尚未實測。sql.js（MIT）放在 `docs/vendor/`。
