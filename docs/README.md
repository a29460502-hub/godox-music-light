# 神牛音樂燈（網頁版）

用 iPhone 的 Bluefy 瀏覽器開啟，就能用麥克風聽音樂，再透過藍牙讓 Godox ML100R 跟著變色。不用安裝 App，也不用簽名。

- `index.html`：**燈控程式**。多盞燈（A、B、C…）各自設定每一步的顏色／色溫／光效／開關，可設停留秒數、漸變秒數或手動「下一步」，程式可存多份、匯出成檔案分享給其他攝影師
- `manual.html`：單燈手動控制（CCT／HSI／RGB／光效／音樂），仿 Godox Light App 介面
- `core.js`：AES/CMAC/CCM、Godox 協定（電源 0xFE、色溫 0xF0、HSI 0xF1、光效 0xF3）、節拍偵測（`node test.js` 可以跑測試）
- `vendor/`：sql.js 1.13.0（MIT），用來讀 GodoxLight.db

網頁必須放在 HTTPS 網址上（藍牙和麥克風都要求 HTTPS），例如 GitHub Pages。
