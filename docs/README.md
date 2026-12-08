# 神牛音樂燈（網頁版）

用 iPhone 的 Bluefy 瀏覽器開啟，就能用麥克風聽音樂，再透過藍牙讓 Godox ML100R 跟著變色。不用安裝 App，也不用簽名。

- `index.html`：**神牛燈控**（給拍 cover 的主攝影師）
  - 歌曲燈控：匯入音樂檔（存在手機裡，不上傳）、波形、自動偵測 BPM 與第一拍；在播放時按「加在這裡」新增燈光變化（對齊節拍）；開場設定所有燈；「自動編排背景燈」依配色和每幾拍自動排整首；倒數 3 秒後音樂和燈同步開跑，可從任何位置開始；藍牙延遲補償
  - 設備：前燈（打光）／背景燈（色燈）分組，預設 5 盞為前三後二；每盞電源、亮度、CCT／HSI／光效
  - 場景：存常用造型，編排時可以「帶入場景」
  - 燈控檔可存成檔案分享（不含音樂檔）
- `manual.html`：單燈手動控制（CCT／HSI／RGB／光效／音樂），仿 Godox Light App 介面
- `core.js`：AES/CMAC/CCM、Godox 協定（電源 0xFE、色溫 0xF0、HSI 0xF1、光效 0xF3）、節拍偵測（`node test.js` 可以跑測試）
- `vendor/`：sql.js 1.13.0（MIT），用來讀 GodoxLight.db

網頁必須放在 HTTPS 網址上（藍牙和麥克風都要求 HTTPS），例如 GitHub Pages。
