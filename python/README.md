# 神牛 ML100R 隨音樂變色（第一版）

## 運作方式
麥克風/系統音訊 → FFT + 節拍偵測 → 換算成 HSI 顏色 → 電腦藍牙直接送給 ML100R（Bluetooth Mesh，Godox 自家 0xF1 HSI 指令）

ML100R 沒有 DMX，只能用藍牙，所以走 `--output godox`。

## 安裝
```
pip install -r requirements.txt
```

## 1. 先不接燈試跑（看終端機顏色跳動）
```
python music_light.py --output console
python music_light.py --list-devices        # 想抓電腦正在播的音樂，選 loopback/立體聲混音裝置
python music_light.py --device 3 --output console
```

## 2. 取得燈的金鑰（只要做一次）
燈必須先用 Godox Light App 配對好。App 把 mesh 金鑰存在手機裡的 `GodoxLight.db`：
- **iPhone**：接 Mac → Finder → 手機 → 「檔案」分頁 → 把 Godox App 的資料夾拖出來。
  - Windows：用「Apple 裝置」App（或 iTunes）→ 手機 → 檔案分享 → Godox App，把資料夾存出來。
- 然後執行 `python extract_keys.py 路徑/GodoxLight.db`，會自動產生 `godox_config.json`。
- （手動也可以：`Project` 資料表的 `meshJson` 欄位裡有 `netKeys[0].key`、`appKeys[0].key`、`nodes[].unicastAddress`。）

## 3. 接燈跑
先**關掉手機上的 Godox App**（燈一次只接受一個藍牙連線），然後：
```
python music_light.py --output godox
python music_light.py --output godox --color-mode spectrum   # 平滑漸變
python music_light.py --output godox --sensitivity 1.3       # 節拍更敏感
```
第一次連線會自動找可用序號，存在 `godox_config.state.json`，**不要刪**。

## 參數
- `--color-mode beat`（預設）每拍換色＋低音脈動；`spectrum` 依音色平滑漸變
- `--ble-rate` 藍牙每秒更新次數（預設 12，太高燈可能跟不上）

## 已知限制
- 藍牙協定來自社群逆向（SegulaLabs/ha-godox-ble-mesh、binary-person/ha-godox-mesh，MIT），原作者只在 TL60 驗證過；ML100R 用同一個 App，應該相同但**尚未實測**。
- 藍牙延遲約數十毫秒，節拍會有一點點延遲。
- 程式也支援有 DMX 的神牛燈（`--output artnet` / `enttec`）。
