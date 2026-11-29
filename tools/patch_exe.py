#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""按 RVA 对 PE 打字节补丁（带备份 / 回滚 / 校验）。

用法:
  # 查看节表与 ImageBase
  python patch_exe.py --info

  # 把某个函数的开头改成 C3 (ret)，即彻底废掉它
  python patch_exe.py --rva 0x123456 --ret

  # 写任意字节
  python patch_exe.py --rva 0x123456 --bytes "B0 00 C3"

  # 用绝对地址（UE4SS Live View 里给的是 模块偏移 或 绝对地址）
  python patch_exe.py --addr 0x7FF6A1B2C3D4 --ret      # 自动减 ImageBase

  # 回滚
  python patch_exe.py --restore
"""
import argparse
import hashlib
import os
import shutil
import sys

DEFAULT_EXE = os.environ.get("HERESPHERE_EXE", "")   # 或 --exe / --addr 传入
BAK_SUFFIX = ".ori-bak"


def load_pe(path):
    try:
        import pefile
    except ImportError:
        sys.exit("需要 pefile: python -m pip install pefile")
    return pefile.PE(path)


def rva_to_offset(pe, rva):
    for s in pe.sections:
        start = s.VirtualAddress
        size = max(s.Misc_VirtualSize, s.SizeOfRawData)
        if start <= rva < start + size:
            return s.PointerToRawData + (rva - start)
    raise ValueError("RVA 0x%X 不在任何节内" % rva)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--exe", default=DEFAULT_EXE)
    ap.add_argument("--info", action="store_true", help="打印节表/ImageBase")
    ap.add_argument("--rva", type=lambda x: int(x, 0))
    ap.add_argument("--addr", type=lambda x: int(x, 0), help="绝对 VA，自动扣 ImageBase")
    ap.add_argument("--bytes", dest="byte_str")
    ap.add_argument("--ret", action="store_true", help="等价于 --bytes C3")
    ap.add_argument("--verify", action="store_true", help="只读校验，不写")
    ap.add_argument("--restore", action="store_true")
    a = ap.parse_args()

    exe = a.exe
    if not exe:
        sys.exit("需要 --exe 指定 HereSphere-Win64-Shipping.exe，或设置环境变量 HERESPHERE_EXE")
    if not os.path.isfile(exe):
        sys.exit("找不到 exe: %s" % exe)
    bak = exe + BAK_SUFFIX

    if a.restore:
        if not os.path.isfile(bak):
            sys.exit("没有备份文件: %s" % bak)
        shutil.copy2(bak, exe)
        print("已回滚 -> %s" % exe)
        print("sha256 = %s" % sha256(exe))
        return

    pe = load_pe(exe)
    base = pe.OPTIONAL_HEADER.ImageBase

    if a.info:
        print("exe      : %s" % exe)
        print("size     : %d" % os.path.getsize(exe))
        print("sha256   : %s" % sha256(exe))
        print("ImageBase: 0x%X" % base)
        print("EntryRVA : 0x%X -> file off 0x%X" % (pe.OPTIONAL_HEADER.AddressOfEntryPoint,
                                                     rva_to_offset(pe, pe.OPTIONAL_HEADER.AddressOfEntryPoint)))
        print("%-10s %-10s %-10s %-10s %s" % ("name", "VA", "VSize", "RawPtr", "RawSize"))
        for s in pe.sections:
            print("%-10s 0x%08X 0x%08X 0x%08X 0x%08X" % (
                s.Name.rstrip(b"\0").decode(errors="replace"),
                s.VirtualAddress, s.Misc_VirtualSize, s.PointerToRawData, s.SizeOfRawData))
        return

    rva = a.rva
    if a.addr is not None:
        if a.addr < base:
            sys.exit("地址 0x%X 小于 ImageBase 0x%X，看起来已经是 RVA" % (a.addr, base))
        rva = a.addr - base
    if rva is None:
        sys.exit("需要 --rva 或 --addr")

    if a.ret:
        patch = b"\xC3"
    elif a.byte_str:
        patch = bytes(int(x, 16) for x in a.byte_str.replace(",", " ").split())
    else:
        sys.exit("需要 --bytes 或 --ret")

    off = rva_to_offset(pe, rva)
    with open(exe, "rb") as f:
        f.seek(off)
        old = f.read(len(patch))

    print("RVA 0x%X -> file offset 0x%X" % (rva, off))
    print("原字节 : %s" % old.hex(" ").upper())
    print("新字节 : %s" % patch.hex(" ").upper())

    if a.verify:
        print("(verify 模式，未写入)")
        return
    if old == patch:
        print("已经是目标字节，无需写入")
        return

    if not os.path.isfile(bak):
        shutil.copy2(exe, bak)
        print("已备份 -> %s" % bak)
        print("原始 sha256 = %s" % sha256(bak))

    with open(exe, "r+b") as f:
        f.seek(off)
        f.write(patch)
        f.flush()
        os.fsync(f.fileno())
    print("已写入。新 sha256 = %s" % sha256(exe))


if __name__ == "__main__":
    main()
