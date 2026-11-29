#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""在 HereSphere-Win64-Shipping.exe 里定位 demo 相关符号（可重复验证的证据采集）。

输出:
  1) UE FName 名表里的 demo 关键符号及文件偏移（用于交叉验证/后续 Ghidra 定位）
  2) 全 exe 里所有含 Demo 的标识符
  3) Steam API 导入痕迹（判断是否走 Steam 授权校验）
  4) HS* 类名清单（确定 UE4SS Lua 要 hook 的真实类名）

用法:
  python hs_demo_symbols.py
  python hs_demo_symbols.py --exe "D:\\path\\HereSphere-Win64-Shipping.exe" --search Trial Purchase
"""
import argparse
import os
import re
import sys

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:
    pass

DEFAULT_EXE = os.environ.get("HERESPHERE_EXE", "")   # 或 --exe 传入

DEMO_SYMBOLS = [
    "bIsDemo", "DemoPopupTime", "MinutesBetweenDemoPopups", "DemoPromptCountdown",
    "DemoPromptClass", "ShowDemoPrompt", "CloseDemoPrompt", "CloseDemoPromptButton",
    "SetDemoPromptCountdown", "bShowEula", "HereSphere-JSON-Version",
]

IDENT = re.compile(rb"[A-Za-z_][A-Za-z0-9_]{2,}")


def ascii_hits(data, needle):
    return [m.start() for m in re.finditer(re.escape(needle.encode()), data)]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--exe", default=DEFAULT_EXE)
    ap.add_argument("--search", nargs="*", default=[], help="额外关键字")
    a = ap.parse_args()

    if not a.exe:
        sys.exit("需要 --exe 指定 HereSphere-Win64-Shipping.exe，或设置环境变量 HERESPHERE_EXE")
    if not os.path.isfile(a.exe):
        sys.exit("找不到 exe: %s" % a.exe)
    data = open(a.exe, "rb").read()
    print("exe    : %s" % a.exe)
    print("size   : %d (%.1f MB)" % (len(data), len(data) / 1048576))

    print("\n[1] demo 关键符号（ASCII 名表偏移 / UTF-16 字面量偏移）")
    for s in DEMO_SYMBOLS:
        ac = ascii_hits(data, s)
        wc = [m.start() for m in re.finditer(re.escape(s.encode("utf-16le")), data)]
        if ac or wc:
            print("  %-28s ascii=%s utf16=%s" % (
                s, [hex(x) for x in ac[:4]] or "-", [hex(x) for x in wc[:4]] or "-"))

    print("\n[2] 含 Demo 的标识符")
    names = sorted({m.group().decode() for m in IDENT.finditer(data) if b"Demo" in m.group()})
    for n in names:
        print("  " + n)

    print("\n[3] Steam / 授权痕迹")
    for pat in (rb"steam_api\d*\.dll", rb"SteamAPI_", rb"steamclient", rb"EOS_", rb"Entitlement"):
        hits = [m.start() for m in re.finditer(pat, data)]
        print("  %-18s %s" % (pat.decode(), [hex(x) for x in hits[:5]] or "none"))

    print("\n[4] HS* 类名")
    hs = sorted({m.group().decode() for m in IDENT.finditer(data)
                 if re.fullmatch(r"HS[A-Z]\w{2,}", m.group().decode())})
    print("  " + ", ".join(hs))

    for kw in a.search:
        hits = ascii_hits(data, kw)
        print("\n[search] %s -> %s" % (kw, [hex(x) for x in hits[:10]] or "none"))


if __name__ == "__main__":
    main()
