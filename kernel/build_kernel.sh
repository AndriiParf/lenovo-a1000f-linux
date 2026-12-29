#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KVER="6.12.123"
TARBALL="$ROOT/work/linux-${KVER}.tar.xz"
SRCDIR="$ROOT/work/linux-${KVER}"
OUTDIR="$ROOT/out"
KURL="https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-${KVER}.tar.xz"
NCPU="$(nproc)"

mkdir -p "$ROOT/work" "$OUTDIR"

if [ ! -f "$TARBALL" ]; then
    echo "=== Downloading linux-${KVER}.tar.xz ==="
    curl -fL "$KURL" -o "$TARBALL"
fi

if [ ! -d "$SRCDIR" ]; then
    echo "=== Extracting linux-${KVER}.tar.xz ==="
    tar -xf "$TARBALL" -C "$ROOT/work"
    echo "=== Applying A1000-F patch series ==="
    if command -v git >/dev/null 2>&1; then
        for p in "$ROOT"/kernel/patches/*.patch; do
            echo "  -> $(basename "$p")"
            git -C "$SRCDIR" apply --whitespace=nowarn "$p"
        done
    else
        for p in "$ROOT"/kernel/patches/*.patch; do
            echo "  -> $(basename "$p")"
            patch -d "$SRCDIR" -p1 < "$p"
        done
    fi
fi

echo "=== Configuring kernel ==="
cp "$ROOT/kernel/configs/a1000f_defconfig" "$SRCDIR/.config"
make -C "$SRCDIR" ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- olddefconfig

echo "=== Building zImage, DTB, and modules (-j${NCPU}) ==="
make -C "$SRCDIR" -j"$NCPU" ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- \
    zImage mediatek/mt8317-lenovo-a1000f.dtb modules

echo "=== Installing modules into out/phase3-modules ==="
rm -rf "$OUTDIR/phase3-modules"
make -C "$SRCDIR" ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- \
    INSTALL_MOD_PATH="$OUTDIR/phase3-modules" modules_install

echo "=== Building freestanding ARM helpers ==="
arm-linux-gnueabihf-gcc -nostdlib -static -Os -Wall -Wextra \
    -o "$OUTDIR/mt6628_wmt_init" "$ROOT/tools/mt6628_wmt_init.c"
arm-linux-gnueabihf-gcc -nostdlib -static -Os -Wall -Wextra \
    -o "$OUTDIR/reboot_recovery" "$ROOT/tools/reboot_recovery.c"

echo "=== Packing MTK boot image (6 MiB limit) ==="
cat "$SRCDIR/arch/arm/boot/zImage" \
    "$SRCDIR/arch/arm/boot/dts/mediatek/mt8317-lenovo-a1000f.dtb" \
    > "$OUTDIR/zImage-phase3-dtb"

python3 "$ROOT/tools/mkmtkbootimg.py" \
    --kernel "$OUTDIR/zImage-phase3-dtb" \
    --output "$OUTDIR/boot-phase3.img" \
    --max-size 6291456

SIZE="$(stat -c%s "$OUTDIR/boot-phase3.img")"
if [ "$SIZE" -gt 6291456 ]; then
    echo "ERROR: boot-phase3.img ($SIZE bytes) exceeds 6 MiB partition limit!" >&2
    exit 1
fi
echo "KERNEL_BUILD_OK: $OUTDIR/boot-phase3.img ($SIZE bytes)"
