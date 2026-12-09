# 神牛音樂燈（網頁版）

用 iPhone 的 Bluefy 瀏覽器開啟，就能用麥克風聽音樂，再透過藍牙讓 Godox ML100R 跟著變色。不用安裝 App，也不用簽名。

- `index.html`：**燈控 Cue**（給拍 cover 的攝影師），底部四個步驟
  1. 燈具：匯入／連線、燈位圖（拖曳排成現場位置，上方背景、下方相機）、每盞燈 INT／CCT／±G／HSI／FX、找燈、改名、MASTER
  2. Looks：把現在的燈存成 Look，點一下套用；附常用範本
  3. 編排：匯入音樂（自動偵測 BPM 與第一拍）、波形、在播放位置加 Cue（對齊節拍）、段落標籤（主歌／副歌／Killing…）、在燈位圖上多選燈調整、套用 Look、漸變
  4. 拍攝：現在／下一個段落與倒數秒數、Take 計數、從任一段落開始、倒數 3 秒、全黑、鎖定畫面（長按解鎖）、藍牙延遲補償
  - 燈控檔（Cue、Looks、燈位圖）可存成檔案分享，不含音樂
- `manual.html`：單燈手動控制（CCT／HSI／RGB／光效／音樂），仿 Godox Light App 介面
- `core.js`：AES/CMAC/CCM、Godox 協定（電源 0xFE、色溫 0xF0、HSI 0xF1、光效 0xF3）、節拍偵測（`node test.js` 可以跑測試）
- `vendor/`：sql.js 1.13.0（MIT），用來讀 GodoxLight.db

網頁必須放在 HTTPS 網址上（藍牙和麥克風都要求 HTTPS），例如 GitHub Pages。
