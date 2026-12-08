#!/usr/bin/env python3
"""
從 Godox Light App 的 GodoxLight.db 取出金鑰，自動產生 godox_config.json。

用法：python extract_keys.py 路徑/GodoxLight.db
"""
import json
import sqlite3
import sys


def main():
    if len(sys.argv) != 2:
        sys.exit("用法：python extract_keys.py GodoxLight.db")
    db = sqlite3.connect(sys.argv[1])
    cols = [r[1] for r in db.execute("PRAGMA table_info(Project)")]
    if "meshJson" not in cols:
        sys.exit(f"Project 資料表沒有 meshJson 欄位，現有欄位：{cols}")
    rows = [r[0] for r in db.execute("SELECT meshJson FROM Project") if r[0]]

    projects = []
    for raw in rows:
        mesh = json.loads(raw)
        lights = [n for n in mesh.get("nodes", []) if str(n.get("cid", "")).lower() == "0211"]
        projects.append((mesh, lights))
        print(f"[{len(projects)}] {len(lights)} 盞燈：" +
              ", ".join(f"{n.get('name', '?')}(位址 {n['unicastAddress']})" for n in lights))
    if not projects:
        sys.exit("找不到任何專案")

    idx = 1
    if len(projects) > 1:
        idx = int(input("要用哪一個專案？輸入編號：") or 1)
    mesh, lights = projects[idx - 1]
    if not lights:
        sys.exit("這個專案裡沒有 Godox 燈，請先在 App 裡配對 ML100R")

    cfg = {
        "net_key": mesh["netKeys"][0]["key"],
        "app_key": mesh["appKeys"][0]["key"],
        "lights": [int(n["unicastAddress"], 16) for n in lights],
        "src_address": 0x0500,
    }
    with open("godox_config.json", "w") as f:
        json.dump(cfg, f, indent=2)
    print(f"已寫入 godox_config.json（{len(lights)} 盞燈）")


if __name__ == "__main__":
    main()
