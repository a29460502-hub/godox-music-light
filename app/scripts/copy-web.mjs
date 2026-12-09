// 把網頁版（docs/）複製到 App 的 www/，並在頁面裡加上 Capacitor 的 runtime。
// 網頁版和 App 用的是同一份程式碼；只有 App 會載入 capacitor.js，ble-native.js 才會把藍牙換成原生。
import { cpSync, rmSync, mkdirSync, readFileSync, writeFileSync, copyFileSync, readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
const here = dirname(fileURLToPath(import.meta.url));
const src = join(here, '..', '..', 'docs'), out = join(here, '..', 'www');
rmSync(out, { recursive: true, force: true }); mkdirSync(out, { recursive: true });
for (const f of readdirSync(src)) if (!/\.(md)$/.test(f) && f !== 'test.js') cpSync(join(src, f), join(out, f), { recursive: true });
copyFileSync(join(here, '..', 'node_modules', '@capacitor', 'core', 'dist', 'capacitor.js'), join(out, 'capacitor.js'));
for (const f of readdirSync(out).filter(f => f.endsWith('.html'))) {
  const p = join(out, f); let s = readFileSync(p, 'utf8');
  if (!s.includes('src="capacitor.js"')) s = s.replace('<script src="ble-native.js"></script>', '<script src="capacitor.js"></script>\n<script src="ble-native.js"></script>');
  writeFileSync(p, s);
}
console.log('www 已更新');
