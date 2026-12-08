# 神牛音樂燈（網頁版）

用 iPhone 的 Bluefy 瀏覽器開啟，就能用麥克風聽音樂，再透過藍牙讓 Godox ML100R 跟著變色。不用安裝 App，也不用簽名。

- `index.html`：**神牛燈控**，三個分頁
  - 設備：全部燈電源＋總亮度，每盞燈電源、亮度，點燈名調 CCT／HSI／光效，⋮ 取名字、閃一下找燈
  - 場景：把目前的燈存成場景（可選哪些燈），點一下套用；附人像、電影感、霓虹等範本
  - 燈控程式：一步一步排，停留可用秒或「拍」（BPM、TAP 測速），漸變、手動下一步、帶入場景、多選燈一起調；附流水燈、呼吸等範本
  - 現場模式：大按鈕、場景與步驟方塊、全黑、螢幕不休眠；斷線自動重連
  - 場景和程式可存成檔案分享給其他攝影師
- `manual.html`：單燈手動控制（CCT／HSI／RGB／光效／音樂），仿 Godox Light App 介面
- `core.js`：AES/CMAC/CCM、Godox 協定（電源 0xFE、色溫 0xF0、HSI 0xF1、光效 0xF3）、節拍偵測（`node test.js` 可以跑測試）
- `vendor/`：sql.js 1.13.0（MIT），用來讀 GodoxLight.db

網頁必須放在 HTTPS 網址上（藍牙和麥克風都要求 HTTPS），例如 GitHub Pages。
