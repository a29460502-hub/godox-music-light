require('./core.js');
const G = globalThis.GodoxCore, h = G.fromHex, x = G.hex;
let fails = 0;
const eq = (name, a, b) => { const ok = a === b; if (!ok) fails++; console.log(ok ? 'PASS' : 'FAIL', name, ok ? '' : `${a} != ${b}`); };
eq('AES FIPS-197', x(G.aesEncrypt(h('000102030405060708090a0b0c0d0e0f'), h('00112233445566778899aabbccddeeff'))), '69c4e0d86a7b0430d8cdb78070b4c55a');
const k = h('2b7e151628aed2a6abf7158809cf4f3c');
eq('CMAC empty', x(G.cmac(k, [])), 'bb1d6929e95937287fa37d129b756746');
eq('CMAC 40', x(G.cmac(k, h('6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e5130c81c46a35ce411'))), 'dfa66747de9ae63030ca32611497c827');
const k2 = G.k2(h('f7a2a44f8e8a8029064f173ddc1e2b00'));
eq('k2 nid', k2.nid, 0x7f); eq('k2 enc', x(k2.enc), '9f589181a0f50de73c8070c7a6d27f46'); eq('k2 priv', x(k2.priv), '4c715bd4a64b938f99b453351653124f');
eq('k3', x(G.k3(h('f7a2a44f8e8a8029064f173ddc1e2b00'))), 'ff046958233db014');
eq('k4', G.k4(h('3216d1509884b533248541792b877f98')), 0x38);
eq('power off', x(G.godoxPower(false)), 'fe01ffffffffff48');
eq('hsi', x(G.godoxHsi(100, 240, 100)), 'f164f000640000fb');
const K = G.makeKeys('7dd7364cd842ad18c17c2b820c84c3d6', '63964771734fbd76e3b40519d1d94a48');
const acc = [...G.VENDOR_OPCODE, ...G.godoxHsi(80, 200, 100)];
const up = G.upperTransport(K, 0x12345678, 0x3129ab, 0x0600, 0x0102, acc);
eq('upper', x(up), '66cf93de44bff593d1577209385b2443');
eq('net', x(G.networkPdu(K, 0x12345678, false, 4, 0x3129ab, 0x0600, 0x0102, up)), '68e2cc9dc7c745f4cc03d6aae32c69a815a94e04a7cd4c060d84099ca0');
const px = G.networkPdu(K, 0x12345678, true, 0, 0x10, 0x0600, 0, [0, 0], true);
eq('proxy', x(px), '6835ac632b01f29115aacd2cbfd0ef3f146f67');
// Filter Status 回覆：自己做一個加密的 03 回覆，確認解得出來
const fs = G.networkPdu(K, 0x12345678, true, 0, 0x99, 0x0102, 0, [0x03, 0x00, 0x00, 0x01], true);
eq('filter status', G.isFilterStatus(K, 0x12345678, fs), true);
eq('not filter status', G.isFilterStatus(K, 0x12345678, px), false);
const cfg = G.parseMeshJson(JSON.stringify({ netKeys: [{ key: 'AA'.repeat(16) }], appKeys: [{ key: 'BB'.repeat(16) }], nodes: [{ name: 'prov', unicastAddress: '0100' }, { name: 'ML100R', unicastAddress: '0102', cid: '0211' }] }));
eq('mesh json', JSON.stringify(cfg.lights), '[{"name":"ML100R","address":258}]');
const segs = G.proxySegments(0, new Array(29).fill(7));
eq('segments', segs.map(s => s[0].toString(16) + ':' + s.length).join(','), '40:20,c0:11');
const d = new G.BeatDetector(44100, 1024); let beats = 0;
for (let i = 0; i < Math.floor(10 * 44100 / 1024); i++) {
  const t = i * 1024 / 44100, kick = (t % 0.5) < 1024 / 44100;
  const mag = new Array(513).fill(0.01); if (kick) for (let b = 1; b < 6; b++) mag[b] = 5;
  if (d.process(mag, t).beat) beats++;
}
eq('beats 120bpm', beats, 19);
console.log(fails ? `${fails} FAILED` : 'ALL PASS');
