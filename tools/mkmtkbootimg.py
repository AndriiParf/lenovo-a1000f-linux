#!/usr/bin/env python3
"""Create a MediaTek-wrapped Android bootimg v0 image for MT6577 / Lenovo IdeaTab A1000-F."""

import argparse
import hashlib
import os
import struct
import sys

MTK_MAGIC = b"\x88\x16\x88\x58"
ANDROID_MAGIC = b"ANDROID!"
MAX_BOOTIMG_SIZE = 6291456  # 6 MB (/dev/bootimg)


def wrap_mtk(payload: bytes, name: str) -> bytes:
    name_b = name.encode("ascii")
    if len(name_b) > 32:
        raise ValueError(f"MTK header name too long: {name}")
    hdr = struct.pack("<4sI32s", MTK_MAGIC, len(payload), name_b)
    hdr += b"\xff" * (512 - len(hdr))
    return hdr + payload


def align_up(data: bytes, page_size: int) -> bytes:
    rem = len(data) % page_size
    if rem:
        data += b"\x00" * (page_size - rem)
    return data


def build_bootimg(
    kernel_path: str,
    ramdisk_path: str | None,
    output_path: str,
    base: int = 0x10000000,
    kernel_offset: int = 0x00008000,
    ramdisk_offset: int = 0x01000000,
    second_offset: int = 0x00F00000,
    tags_offset: int = 0x00000100,
    page_size: int = 2048,
    cmdline: str = "",
    board: str = "",
    ramdisk_mtk_name: str = "ROOTFS",
    dummy_ramdisk_size: int = 65536,
    max_size: int = MAX_BOOTIMG_SIZE,
) -> None:
    with open(kernel_path, "rb") as f:
        kernel_raw = f.read()
    kernel_mtk = wrap_mtk(kernel_raw, "KERNEL")

    if ramdisk_path:
        with open(ramdisk_path, "rb") as f:
            ramdisk_raw = f.read()
    else:
        ramdisk_raw = os.urandom(dummy_ramdisk_size)
    ramdisk_mtk = wrap_mtk(ramdisk_raw, ramdisk_mtk_name)

    kernel_addr = base + kernel_offset
    ramdisk_addr = base + ramdisk_offset
    second_addr = base + second_offset
    tags_addr = base + tags_offset

    second_mtk = b""
    cmdline_b = cmdline.encode("ascii")
    if len(cmdline_b) >= 512:
        raise ValueError("cmdline too long")
    board_b = board.encode("ascii")
    if len(board_b) >= 16:
        raise ValueError("board name too long")

    sha = hashlib.sha1()
    sha.update(kernel_mtk)
    sha.update(struct.pack("<I", len(kernel_mtk)))
    sha.update(ramdisk_mtk)
    sha.update(struct.pack("<I", len(ramdisk_mtk)))
    sha.update(second_mtk)
    sha.update(struct.pack("<I", len(second_mtk)))
    img_id = sha.digest() + b"\x00" * 12  # 32 bytes total (8 * uint32)

    hdr = struct.pack(
        "<8s10I16s512s32s",
        ANDROID_MAGIC,
        len(kernel_mtk),
        kernel_addr,
        len(ramdisk_mtk),
        ramdisk_addr,
        len(second_mtk),
        second_addr,
        tags_addr,
        page_size,
        0,  # unused[0] / header_version
        0,  # unused[1] / os_version
        board_b,
        cmdline_b,
        img_id,
    )
    # Pad header to page_size
    assert len(hdr) <= page_size
    hdr = align_up(hdr, page_size)

    img = hdr + align_up(kernel_mtk, page_size) + align_up(ramdisk_mtk, page_size)

    ramdisk_off = len(hdr) + len(align_up(kernel_mtk, page_size))
    print(f"Kernel raw size : {len(kernel_raw):>10} bytes")
    print(f"Kernel MTK size : {len(kernel_mtk):>10} bytes (offset 0x{page_size:x})")
    print(f"Ramdisk raw size: {len(ramdisk_raw):>10} bytes")
    print(f"Ramdisk MTK size: {len(ramdisk_mtk):>10} bytes (offset 0x{ramdisk_off:x})")
    print(f"Total image size: {len(img):>10} bytes ({len(img)/1048576:.2f} MiB / {max_size/1048576:.2f} MiB limit)")

    if len(img) > max_size:
        raise RuntimeError(f"Boot image {len(img)} exceeds partition limit {max_size}!")

    with open(output_path, "wb") as f:
        f.write(img)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--kernel", required=True)
    ap.add_argument("--ramdisk", default=None)
    ap.add_argument("--output", required=True)
    ap.add_argument("--base", type=lambda x: int(x, 0), default=0x10000000)
    ap.add_argument("--kernel-offset", type=lambda x: int(x, 0), default=0x00008000)
    ap.add_argument("--ramdisk-offset", type=lambda x: int(x, 0), default=0x01000000)
    ap.add_argument("--second-offset", type=lambda x: int(x, 0), default=0x00F00000)
    ap.add_argument("--tags-offset", type=lambda x: int(x, 0), default=0x00000100)
    ap.add_argument("--page-size", type=int, default=2048)
    ap.add_argument("--cmdline", default="")
    ap.add_argument("--board", default="")
    ap.add_argument("--ramdisk-mtk-name", default="ROOTFS")
    ap.add_argument("--dummy-ramdisk-size", type=int, default=65536)
    ap.add_argument("--max-size", type=int, default=MAX_BOOTIMG_SIZE)
    args = ap.parse_args()

    build_bootimg(
        kernel_path=args.kernel,
        ramdisk_path=args.ramdisk,
        output_path=args.output,
        base=args.base,
        kernel_offset=args.kernel_offset,
        ramdisk_offset=args.ramdisk_offset,
        second_offset=args.second_offset,
        tags_offset=args.tags_offset,
        page_size=args.page_size,
        cmdline=args.cmdline,
        board=args.board,
        ramdisk_mtk_name=args.ramdisk_mtk_name,
        dummy_ramdisk_size=args.dummy_ramdisk_size,
        max_size=args.max_size,
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
