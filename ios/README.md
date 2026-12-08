# 神牛音樂燈（iOS App）

iPhone 用麥克風聽音樂 → 偵測節拍 → 算出顏色 → 用 iPhone 藍牙直接控制 Godox ML100R。不需要電腦或其他硬體。

## 檔案
```
GodoxMusicLight/
  Core/MeshCrypto.swift      AES-128 / CMAC / CCM、Mesh 金鑰衍生（純 Swift）
  Core/GodoxProtocol.swift   Godox 指令（HSI、開關）與 Mesh 封包
  Core/BeatColor.swift       節拍偵測、顏色映射
  App/AudioEngine.swift      麥克風收音 + FFT（Accelerate）
  App/MeshLink.swift         CoreBluetooth 連線、序號管理、送燈
  App/MeshConfig.swift       匯入 GodoxLight.db 取得金鑰
  App/GodoxMusicLightApp.swift  SwiftUI 介面
Tests/GodoxMusicLightTests.swift  單元測試（標準測試向量）
```

## 在 Xcode 建立專案（約 5 分鐘）
1. Xcode → File → New → Project → iOS **App**。Product Name 填 `GodoxMusicLight`，Interface 選 SwiftUI，勾選 **Include Tests**。最低版本設 **iOS 17**。
2. 刪掉 Xcode 自動產生的 `ContentView.swift` 和 `GodoxMusicLightApp.swift`。
3. 把 `GodoxMusicLight/Core` 和 `GodoxMusicLight/App` 兩個資料夾拖進專案（勾 Copy items、Target 選 App）。
4. 把 `Tests/GodoxMusicLightTests.swift` 拖進測試 target，取代原本的測試檔。
5. 選 App target → **Info** 分頁，加兩個權限說明：
   - `Privacy - Microphone Usage Description`：用麥克風聽音樂節奏來變換燈光顏色
   - `Privacy - Bluetooth Always Usage Description`：用藍牙控制 Godox 燈
6. 若出現 Swift 6 併發（concurrency）相關錯誤：Build Settings → **Swift Language Version** 改成 Swift 5。
7. 按 ⌘U 跑測試，全部通過後接上 iPhone，按 ⌘R 安裝（模擬器沒有藍牙，必須用實機）。

## 第一次使用：匯入燈的金鑰
1. 先用 Godox Light App 把 ML100R 配對好。
2. 把 iPhone 接到電腦：
   - Mac：Finder → iPhone →「檔案」分頁 → Godox → 把資料夾拖出來
   - Windows：「Apple 裝置」App → iPhone →「檔案」→ Godox
3. 把裡面的 `GodoxLight.db` 存到 iCloud Drive（或用 AirDrop 傳回 iPhone 存到「檔案」）。
4. 打開本 App →「匯入 GodoxLight.db」→ 選那個檔案。

## 使用
1. **把 Godox Light App 完全關掉**（從背景滑掉）。燈一次只接受一個藍牙連線。
2. 本 App →「連線到燈」。第一次會自動尋找可用序號，可能要 10～30 秒。
3. 「開始聽音樂」，放音樂就會變色。

- **節拍換色**：每一拍換一個顏色（色相跳 60°），亮度跟著低音閃
- **音色漸變**：低沉偏紅、明亮偏藍紫，平滑變化

## 已知限制
- iOS 不允許 App 擷取 Spotify / Apple Music 等其他 App 的聲音，所以用麥克風收音。下一版可以加「在本 App 內播放音樂檔」，就能直接分析音訊、不受環境噪音影響。
- 藍牙協定來自社群逆向（SegulaLabs/ha-godox-ble-mesh、binary-person/ha-godox-mesh，MIT），原作者只在 TL60 上驗證過；ML100R 使用同一個 App，應該相同，但**尚未在 ML100R 實機測試**。
- 換手機或刪掉 App 後重裝，序號會重新尋找，這是正常的。
