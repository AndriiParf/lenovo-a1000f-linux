# Mainline Linux 6.12 LTS + Debian 12 LXDE for Lenovo IdeaTab A1000-F

Port of **Linux 6.12.123 LTS** with native **Debian 12 (`bookworm`, `armhf`)** and minimal **LXDE** for the **Lenovo IdeaTab A1000-F** (`A1000F`, MediaTek **MT8317 / MT6577**, PCB `A3000_MB_PCB_V3.0`).

> **AI-Generated Project Disclosure**
>
> This entire project — kernel bring-up, Device Tree, custom drivers, MT6628 Wi-Fi port to Linux 6.12, power management & DVFS, Xorg `modesetting` rotation patch, screen rotation & power daemons, rootfs builder, debugging, and documentation — was created **100% by an AI coding agent**.
> A human assisted only with physical actions that cannot be automated over USB/SSH (plugging cables, booting into TWRP recovery, visual/audio confirmation, and providing device-specific observations).
> Treat this code as experimental, inspect it before flashing, and always back up your partitions first.

---

## Screenshots

| Landscape (`1024×600`) | Epiphany + Onboard OSK | Portrait (`600×1024`) | Portrait + Onboard OSK |
| :---: | :---: | :---: | :---: |
| ![Landscape](docs/screenshots/desktop-rotate-landscape.png) | ![Epiphany + Onboard](docs/screenshots/desktop-epiphany-onboard.png) | ![Portrait](docs/screenshots/desktop-rotate-portrait.png) | ![Portrait + Onboard](docs/screenshots/desktop-rotate-portrait-osk.png) |

---

## Target Hardware

| Component | Details |
| :--- | :--- |
| **Device** | Lenovo IdeaTab A1000-F (Wi-Fi only) |
| **SoC** | MediaTek MT8317 / MT6577 (dual-core ARM Cortex-A9 @ 1.209 GHz, PL310 L2) |
| **RAM** | 1 GiB DDR |
| **Display** | 7" `1024×600` DPI/LVDS panel (`tm070ddh03_n`), PWM backlight |
| **PMIC / Charger** | MediaTek `MT6329` PMIC + ON Semi `NCP1851` I2C switching charger (`0x36`) |
| **Wi-Fi / BT / FM** | MediaTek `MT6628` combo chip (UART WMT + SDIO `mmc2`) |
| **Touchscreen** | Goodix `GT928` (`i2c-0 @ 0x14`) |
| **Accelerometer** | Kionix `KXTF9` (`i2c-0 @ 0x0f`, stock `cust_acc_hw.direction = 7`) |
| **GPU** | PowerVR SGX531 rev `1.1.0` (clock-gated off in this port) |

---

## Hardware Support Status

### Working & Live-Verified

| Feature | Implementation / Notes |
| :--- | :--- |
| **Dual-core SMP Boot** | Linux `6.12.123` LTS, appended DTB, `PHYS_OFFSET=0x00a00000`, watchdog, TWD local timers (fixed 13 MHz `system_clk`) |
| **Internal eMMC & Rootfs** | MSDC v1 (`mmc0`), native `10.45 GiB` ext4 Debian 12 rootfs on the stock `fat` partition via `blkdevparts` (TWRP `/dev/recovery`, `uboot`, `nvram`, `preloader`, `mbr` remain untouched) |
| **Display (`1024×600`)** | Bootloader-initialized framebuffer via `simpledrm` + Xorg `modesetting` (`Depth 24`, `ShadowFB false`, `AccelMethod none`) |
| **Screen Backlight** | `pwm-mt6577` + `pwm-backlight` (default `24/64`, panel Dim/Bright buttons) |
| **Screen Rotation (4 ways)** | Manual (`lxpanel` Rotate button / `rotate-screen`) + automatic via `KXTF9` (`a1000f-rotator` tray icon, sleep-aware runtime PM), synchronized `Goodix GT928` `Coordinate Transformation Matrix`, `Onboard` portrait/landscape sizing, and patched `modesetting_drv.so` (`DIRTYFB` rotated clip fix) |
| **Touchscreen** | Goodix `GT928` via mainline `goodix` + `libinput` (axes calibrated in DTS) |
| **Accelerometer** | Kionix `KXTF9` via mainline `kxcjk-1013` IIO driver with runtime PM auto-suspend |
| **Wi-Fi** | `MT6628` SDIO (`wlan_mt6628.ko`) ported to Linux 6.12 + freestanding `mt6628_wmt_init` UART helper + NetworkManager (`wifi.powersave = 3`). **Requires proprietary stock firmware extracted by the user** (see below) |
| **Internal Speaker Audio** | Custom ALSA driver `sound/arm/mt6577-audio.c` (AFE DL1 + ABB analog + speaker amp GPIO105, `MMSYS2` audio clock gating) |
| **Battery Gauge & PMIC** | Custom `drivers/power/supply/mt6329-power.c` (3s VBAT ADC cache to slash I2C IRQs, brownout-safe VPROC DVS init) |
| **Battery Charging** | Custom `drivers/power/supply/ncp1851-charger.c` (`onnn,ncp1851` @ `i2c-0:0x36`; fixes `NTC_EN` blocking charge when `NTC_RMV=1`, 15s watchdog kick, 4.20V CV, AICL, automatic 500 mA USB vs 1500 mA / 1000 mA AC switching) |
| **CPUFreq & Power Saving** | `drivers/cpufreq/mt6577-cpufreq.c` (7 OPPs: `250.25–1209 MHz`, `schedutil` default, `CPUIdle`), `MT6329` VPROC hardware DVFS, Cortex-A9 & PL310 dynamic clock gating, INFRA/EMI/SMI DCM, unused `MM1`/`MM2`/`PERI` clock gating |
| **Hardware RTC & Time** | Custom `drivers/rtc/rtc-mt6577.c` + `systemd-timesyncd` NTP sync |
| **USB Gadget** | `phy-mt6577-usb` + `musb` gadget mode: ECM Ethernet (`172.16.42.1`) + ACM serial (`ttyGS0`) |
| **Buttons** | Power key via `a1000f-powerd` (short press: screen off + `powersave` 250 MHz / wake; hold ≥2s: `systemctl poweroff`) + Volume Down (`mt6779-keypad`) |
| **Desktop Stack** | Debian 12 `bookworm` (`armhf`), minimal LXDE/Openbox, `epiphany-browser` (with `bwrap` sandbox intact, software rendering flags), `onboard` EN/UA auto-popup OSK + `xkb` switcher, `Reboot to TWRP` (`reboot-recovery`), `zram` swap |

### Partial / Software Fallback

| Feature | Status |
| :--- | :--- |
| **2D / Desktop Graphics** | CPU software rendering only (`simpledrm` + `AccelMethod none`). No hardware acceleration. |
| **Display KMS Driver** | Relies on LK-initialized framebuffer (`simpledrm`); no native MT6577 DPI/OVL DRM/KMS driver. |
| **Volume Up Key** | Mapped in DTS (`KEY_VOLUMEUP`), **untested** (button physically missing on development tablet). |

### Not Working / Not Implemented / Untested

| Feature | Status |
| :--- | :--- |
| **3D GPU Acceleration (PowerVR SGX531)** | **Not implemented.** Clock-gated off (`MM2_G3D`/`MM2_MFG`) to save battery. (Open-source SGX531 bring-up exists experimentally in [`The1TrueJoe/powervr_sgx`](https://github.com/The1TrueJoe/powervr_sgx) for sibling MT8377.) |
| **Hardware Video Decode / Encode** | **Not implemented.** |
| **Bluetooth (`MT6628`)** | **Not implemented.** |
| **FM Radio (`MT6628`)** | **Not implemented.** |
| **Camera (front)** | **Not implemented.** |
| **Microphone / Audio Capture** | **Not implemented** (playback only). |
| **3.5 mm AUX Headphone Jack** | **Not implemented / untested** (jack is physically broken on development tablet). |
| **microSD Slot (`mmc1`)** | **Disabled in DTS / untested** (slot is physically broken on development tablet; disabling eliminated ~35k idle IRQs). |
| **USB Host / OTG** | **Untested** (USB gadget mode only). |
| **Deep Suspend-to-RAM (`mem`)** | **Not implemented** (screen-off sleep uses `brightness=0` + `powersave` 250 MHz instead). |
| **Cellular / GPS** | **N/A** (Wi-Fi-only A1000-F hardware). |

---

## Repository Layout

```text
.
├── LICENSE                  # GPL-2.0-only (Linux kernel license)
├── docker/
│   └── Dockerfile           # Debian bookworm cross-compilation container
├── kernel/
│   ├── build_kernel.sh      # Fetches linux-6.12.123, applies patches, builds boot-phase3.img
│   ├── configs/
│   │   └── a1000f_defconfig # Verified kernel configuration
│   └── patches/             # 14 clean git-format-patch series vs mainline 6.12.123
├── xorg/
│   └── build_modesetting.sh # Cross-builds patched Debian 12 modesetting_drv.so (armhf)
├── tools/
│   ├── build_rootfs.sh      # Builds Debian 12 LXDE ext4 image + scripts/daemons/icons
│   ├── mkmtkbootimg.py      # MTK-wrapped Android bootimg v0 packer (6 MiB check)
│   ├── inspect_boot.py      # Boot image inspector
│   ├── mt6628_wmt_init.c    # Freestanding ARM helper for MT6628 WMT UART init
│   ├── reboot_recovery.c    # Freestanding ARM helper to reboot straight into TWRP
│   ├── alsa_tone.c          # Freestanding ALSA chime test utility
│   └── nl80211_scan.c       # Freestanding nl80211 scan test utility
└── docs/screenshots/        # Live tablet screenshots
```

---

## Building from Source

> Build on Linux x86_64 with Docker. No proprietary blobs or SSH keys are included in this repo.

### 1. Build the Docker image

```bash
docker build -t a1000-mainline-build:local docker/
```

### 2. Build the Linux 6.12.123 kernel & boot image

```bash
docker run --rm -v "$PWD:/work" -w /work a1000-mainline-build:local \
    bash kernel/build_kernel.sh
```

Outputs:
- `out/boot-phase3.img` (must be `<= 6,291,456` bytes / 6.00 MiB)
- `out/phase3-modules/` (contains `wlan_mt6628.ko`)
- `out/mt6628_wmt_init`, `out/reboot_recovery`

### 3. Build the patched Xorg `modesetting_drv.so` (for rotated `DIRTYFB`)

Fixes a bug in Debian 12 `xorg-server 2:21.1.7` where `dispatch_dirty()` ignores `rotate_fb_id` and clip rotation on `simpledrm` (leaving rotated screens frozen after modeset):

```bash
docker run --rm \
    -v "$PWD/out:/out" \
    -v "$PWD/xorg/build_modesetting.sh:/build_modesetting.sh:ro" \
    debian:bookworm-slim bash /build_modesetting.sh
```

Output: `out/modesetting_drv.so` (`armhf`).

### 4. (Optional) Provide MT6628 Wi-Fi firmware & your SSH public key

This repository does **not** redistribute proprietary MediaTek firmware or SSH keys.
- For Wi-Fi, extract these 3 files from your own tablet's stock Android `/system/etc/firmware/` into `firmware/`:
  - `mt6628_patch_e2_hdr.bin`
  - `WIFI_RAM_CODE_MT6628`
  - `WMT.cfg`
- For passwordless SSH, place your public key at `out/a1000f_ed25519.pub` (otherwise default password login `tablet`/`tablet` and `root`/`tablet` remains enabled — **change them immediately after first boot!**).

### 5. Build the Debian 12 rootfs image

Prepare a base `debian:bookworm-slim` `armhf` rootfs directory in `rootfs-phase3/` (e.g., via `debootstrap --arch=armhf bookworm` or exporting a `--platform linux/arm/v7 debian:bookworm-slim` container), then run:

```bash
docker run --rm --privileged -v "$PWD:/work" -w /work \
    debian:bookworm-slim bash /work/tools/build_rootfs.sh
```

Output: `out/debian-a1000f-rootfs.ext4`.

---

## Flashing Safely via TWRP

> **Warning:** Flashing the wrong partition can brick your tablet. Never touch `/dev/recovery`, `/dev/uboot`, `/dev/preloader`, `/dev/nvram`, or `/dev/mbr`.

1. Boot into TWRP recovery and back up `/dev/bootimg`, `/dev/recovery`, and `/dev/nvram` to your PC.
2. Flash `/dev/bootimg` using exact 2 KiB block count (do **not** use `conv=fsync` on TWRP 2.5.0.0) and verify exact readback **before** rebooting:
   ```bash
   SIZE=$(stat -c%s out/boot-phase3.img)
   BLOCKS=$(( (SIZE + 2047) / 2048 ))
   adb push out/boot-phase3.img /tmp/boot.img
   adb shell "dd if=/tmp/boot.img of=/dev/bootimg bs=2048 count=$BLOCKS && sync"
   adb shell "dd if=/dev/bootimg of=/tmp/readback.img bs=2048 count=$BLOCKS && cmp -n $SIZE /tmp/boot.img /tmp/readback.img && echo READBACK_EXACT_MATCH"
   ```
3. Notice the kernel cmdline expects the ext4 rootfs at physical eMMC offset `4281120K`, size `10965216K` (the stock `fat` internal-storage partition on A1000-F — verify your own tablet's `dumchar_info` before writing the rootfs image!).

### Known Minor Quirks

- `wlan_mt6628` is ported from MediaTek's MTK 3.4 GPL driver source (`CONFIG_NL80211_TESTMODE=0` ABI mismatch already fixed in patch `0010`).
- `/usr/local/bin/screen-sleep` uses `pkill -USR1 -f /usr/local/sbin/a1000f-powerd`, which on some invocations may fail to wake the daemon; sending `kill -USR1 <MainPID>` directly always works.
- After disabling unused `&uart1` / `&uart3` / `&i2c1` in patch `0014`, the MT6628 WMT UART sits at `/dev/ttyS1` (not `/dev/ttyS2`) and `MT6329` PMIC sits at `/dev/i2c-1` (not `/dev/i2c-2`).

---

## License

This project is released under the **GNU General Public License v2.0 only (`GPL-2.0-only`)** — see [LICENSE](LICENSE), matching the license of the Linux kernel and the ported MediaTek kernel drivers.
