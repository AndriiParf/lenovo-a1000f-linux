#!/usr/bin/env python3
"""Parse Android bootimg v0 + MTK headers and inspect LK uboot.bin."""

import struct
import sys


def inspect_bootimg(path: str) -> None:
    with open(path, "rb") as f:
        data = f.read()
    print(f"=== {path} ({len(data)} bytes) ===")
    magic, k_sz, k_addr, r_sz, r_addr, s_sz, s_addr, t_addr, page_sz, u0, u1 = struct.unpack_from("<8s10I", data, 0)
    board = data[48:64].split(b"\x00", 1)[0].decode("ascii", "replace")
    cmdline = data[64:576].split(b"\x00", 1)[0].decode("ascii", "replace")
    img_id = data[576:608]
    print(f"magic      : {magic!r}")
    print(f"kernel     : size=0x{k_sz:x} ({k_sz}), load=0x{k_addr:08x}")
    print(f"ramdisk    : size=0x{r_sz:x} ({r_sz}), load=0x{r_addr:08x}")
    print(f"second     : size=0x{s_sz:x} ({s_sz}), load=0x{s_addr:08x}")
    print(f"tags_addr  : 0x{t_addr:08x}")
    print(f"page_size  : {page_sz}")
    print(f"unused     : 0x{u0:x}, 0x{u1:x}")
    print(f"board      : {board!r}")
    print(f"cmdline    : {cmdline!r}")
    print(f"id (hex)   : {img_id.hex()}")

    def align(x: int) -> int:
        return (x + page_sz - 1) // page_sz * page_sz

    k_off = page_sz
    r_off = k_off + align(k_sz)
    for label, off, sz in [("KERNEL", k_off, k_sz), ("RAMDISK", r_off, r_sz)]:
        if sz == 0 or off + 512 > len(data):
            continue
        mm, msz, mname = struct.unpack_from("<4sI32s", data, off)
        name_s = mname.split(b"\x00", 1)[0].decode("ascii", "replace")
        print(f"  {label} @ 0x{off:x}: mtk_magic={mm.hex()} mtk_size=0x{msz:x} ({msz}) name={name_s!r} hdr+512+sz=={512+msz} (vs {sz})")
        payload_off = off + 512
        print(f"    first 16 bytes @ 0x{payload_off:x}: {data[payload_off:payload_off+16].hex()}")
        if label == "KERNEL" and payload_off + 0x28 <= len(data):
            zmagic = struct.unpack_from("<I", data, payload_off + 0x24)[0]
            print(f"    offset +0x24 (zImage magic 0x016f2818): 0x{zmagic:08x}")
            z_off = data.find(struct.pack("<I", 0x016F2818), payload_off, payload_off + 0x100)
            if z_off != -1:
                print(f"    zImage magic found at payload+0x{z_off - payload_off:x} (file+0x{z_off:x})")


def inspect_uboot(path: str) -> None:
    with open(path, "rb") as f:
        data = f.read()
    print(f"\n=== {path} ({len(data)} bytes) ===")
    # Look for interesting 32-bit addresses / constants in LK
    targets = {
        "0x00008000": 0x00008000,
        "0x00a08000": 0x00A08000,
        "0x01608000": 0x01608000,
        "0x10008000": 0x10008000,
        "0x00a00000": 0x00A00000,
        "0x00a00100": 0x00A00100,
        "0x10000100": 0x10000100,
        "0x11000000": 0x11000000,
        "0x3f600000": 0x3F600000,
        "0x3f800000": 0x3F800000,
        "0x3fac0000": 0x3FAC0000,
        "0x40000000": 0x40000000,
        "0x00a00000_sz": 0x3F600000,
        "0xc208c000": 0xC208C000,
        "0xc20a1000": 0xC20A1000,
        "0x1208c000": 0x1208C000,
        "0x120a1000": 0x120A1000,
        "0x00800000": 0x00800000,
        "0x00900000": 0x00900000,
        "0x00a00000_2": 0x00A00000,
        "0x58881688": 0x58881688,
    }
    for name, val in sorted(targets.items()):
        pat = struct.pack("<I", val)
        offs = []
        start = 0
        while True:
            idx = data.find(pat, start)
            if idx == -1:
                break
            if idx % 4 == 0:
                offs.append(f"0x{idx:x}")
            start = idx + 1
            if len(offs) >= 12:
                break
        if offs:
            print(f"  {name:14s}: {', '.join(offs)}")
    # Check MTK header on uboot
    mm, msz, mname = struct.unpack_from("<4sI32s", data, 0)
    uboot_name = mname.split(b"\x00", 1)[0]
    print(f"  uboot start header: magic={mm.hex()} size=0x{msz:x} name={uboot_name!r}")


if __name__ == "__main__":
    for p in sys.argv[1:]:
        if "uboot" in p:
            inspect_uboot(p)
        else:
            inspect_bootimg(p)
