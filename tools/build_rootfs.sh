#!/usr/bin/env bash
set -euo pipefail

R=/work/rootfs-phase3
OUT=/work/out/debian-a1000f-rootfs.ext4
KVER=6.12.123

export DEBIAN_FRONTEND=noninteractive

echo 'Acquire::ForceIPv4 "true";' > /etc/apt/apt.conf.d/99force-ipv4

echo "=== [1/7] Installing host-side rootfs build tools ==="
apt-get update -qq
apt-get install -y --no-install-recommends \
    qemu-user-static binfmt-support e2fsprogs kmod ca-certificates python3

mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc 2>/dev/null || true
if [ ! -e /proc/sys/fs/binfmt_misc/qemu-arm ]; then
    if command -v update-binfmts >/dev/null 2>&1; then
        update-binfmts --enable qemu-arm || true
    fi
fi
if [ ! -e /proc/sys/fs/binfmt_misc/qemu-arm ]; then
    echo ':qemu-arm:M::\x7fELF\x01\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x28\x00:\xff\xff\xff\xff\xff\xff\xff\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff:/usr/bin/qemu-arm-static:OC' \
        > /proc/sys/fs/binfmt_misc/register
fi

cleanup() {
    set +e
    umount -lf "$R/dev/pts" 2>/dev/null
    umount -lf "$R/dev" 2>/dev/null
    umount -lf "$R/sys" 2>/dev/null
    umount -lf "$R/proc" 2>/dev/null
    rm -f "$R/usr/bin/qemu-arm-static" "$R/etc/apt/apt.conf.d/99force-ipv4" "$R/.dockerenv"
}
trap cleanup EXIT

echo "=== [2/7] Preparing exported Debian 12 (bookworm, armhf) rootfs ==="
test -f "$R/bin/sh"
rm -f "$R/.dockerenv"
cp /usr/bin/qemu-arm-static "$R/usr/bin/qemu-arm-static"
cp /etc/resolv.conf "$R/etc/resolv.conf"
echo 'Acquire::ForceIPv4 "true";' > "$R/etc/apt/apt.conf.d/99force-ipv4"
chroot "$R" /bin/uname -m

# Ensure dpkg doesn't try to start daemons in chroot
cat > "$R/usr/sbin/policy-rc.d" <<'EOF'
#!/bin/sh
exit 101
EOF
chmod 0755 "$R/usr/sbin/policy-rc.d"

rm -f "$R/etc/apt/sources.list.d/debian.sources"
cat > "$R/etc/apt/sources.list" <<'EOF'
deb http://deb.debian.org/debian bookworm main contrib non-free-firmware
deb http://deb.debian.org/debian bookworm-updates main contrib non-free-firmware
deb http://security.debian.org/debian-security bookworm-security main contrib non-free-firmware
EOF

mount --bind /dev "$R/dev"
mount --bind /dev/pts "$R/dev/pts"
mount -t proc proc "$R/proc"
mount -t sysfs sysfs "$R/sys"

echo "=== [3/7] Installing base system, minimal LXDE, Xorg, Wi-Fi, Audio, and OSK ==="
chroot "$R" apt-get update -qq
chroot "$R" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    systemd systemd-sysv systemd-timesyncd dbus udev locales tzdata sudo ca-certificates kmod \
    iproute2 iputils-ping openssh-server e2fsprogs util-linux procps nano less curl wget bash-completion \
    xserver-xorg-core xserver-xorg-video-fbdev xserver-xorg-input-libinput xinit \
    x11-xserver-utils x11-utils xinput fbset \
    openbox lxpanel pcmanfm lxterminal lxappearance lxpolkit lxsession-logout \
    lxinput obconf lxde-icon-theme gtk2-engines-pixbuf fonts-dejavu-core \
    dbus-x11 gvfs xarchiver mousepad gpicview netsurf-gtk epiphany-browser \
    matchbox-keyboard onboard onboard-data at-spi2-core gir1.2-atspi-2.0 \
    dconf-cli dconf-gsettings-backend libglib2.0-bin \
    network-manager network-manager-gnome wpasupplicant iw rfkill dnsmasq-base wireless-regdb \
    alsa-utils volumeicon-alsa polkitd pkexec htop evtest scrot

chroot "$R" apt-get clean
rm -rf "$R/var/lib/apt/lists/"* "$R/usr/sbin/policy-rc.d" "$R/etc/apt/apt.conf.d/99force-ipv4" "$R/etc/resolv.conf"
ln -sf /run/NetworkManager/resolv.conf "$R/etc/resolv.conf"

echo "=== [4/7] Configuring hostname, locale, timezone, users, SSH ==="
echo "a1000f" > "$R/etc/hostname"
cat > "$R/etc/hosts" <<'EOF'
127.0.0.1	localhost
127.0.1.1	a1000f
::1		localhost ip6-localhost ip6-loopback
EOF

sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' "$R/etc/locale.gen"
sed -i 's/^# *uk_UA.UTF-8 UTF-8/uk_UA.UTF-8 UTF-8/' "$R/etc/locale.gen"
chroot "$R" locale-gen
echo 'LANG=en_US.UTF-8' > "$R/etc/default/locale"
ln -sf /usr/share/zoneinfo/Europe/Kyiv "$R/etc/localtime"
echo "Europe/Kyiv" > "$R/etc/timezone"

# Users & SSH keys
chroot "$R" sh -c 'echo "root:tablet" | chpasswd'
if ! chroot "$R" id tablet >/dev/null 2>&1; then
    chroot "$R" useradd -m -s /bin/bash -G sudo,audio,video,input,netdev,plugdev tablet
fi
chroot "$R" sh -c 'echo "tablet:tablet" | chpasswd'
echo "tablet ALL=(ALL) NOPASSWD:ALL" > "$R/etc/sudoers.d/tablet"
chmod 0440 "$R/etc/sudoers.d/tablet"

mkdir -p "$R/root/.ssh" "$R/home/tablet/.ssh" "$R/etc/ssh/sshd_config.d"
chmod 0700 "$R/root/.ssh" "$R/home/tablet/.ssh"
if [ -f /work/out/a1000f_ed25519.pub ]; then
    cp /work/out/a1000f_ed25519.pub "$R/root/.ssh/authorized_keys"
    cp /work/out/a1000f_ed25519.pub "$R/home/tablet/.ssh/authorized_keys"
    chmod 0600 "$R/root/.ssh/authorized_keys" "$R/home/tablet/.ssh/authorized_keys"
else
    echo "NOTE: No SSH public key provided at /work/out/a1000f_ed25519.pub (password login remains enabled)."
fi
cat > "$R/etc/ssh/sshd_config.d/10-a1000f.conf" <<'EOF'
PermitRootLogin yes
PasswordAuthentication yes
EOF

cat > "$R/etc/fstab" <<'EOF'
/dev/mmcblk0p1	/	ext4	defaults,noatime,commit=30	0	1
tmpfs		/tmp	tmpfs	defaults,nosuid,nodev,size=128M	0	0
EOF

echo "=== [5/7] Installing kernel modules, firmware, and hardware helpers ==="
rm -rf "$R/lib/modules/$KVER"
mkdir -p "$R/lib/modules" "$R/lib/firmware" "$R/usr/local/sbin" "$R/usr/local/bin" "$R/usr/local/share/applications"
cp -a "/work/out/phase3-modules/lib/modules/$KVER" "$R/lib/modules/$KVER"
rm -f "$R/lib/modules/$KVER/build" "$R/lib/modules/$KVER/source"
depmod -a -b "$R" "$KVER"

FW_DIR=""
if [ -d /work/firmware ]; then
    FW_DIR=/work/firmware
elif [ -d /work/backups/system_extract/firmware ]; then
    FW_DIR=/work/backups/system_extract/firmware
fi
if [ -n "$FW_DIR" ] && [ -f "$FW_DIR/mt6628_patch_e2_hdr.bin" ] && [ -f "$FW_DIR/WIFI_RAM_CODE_MT6628" ] && [ -f "$FW_DIR/WMT.cfg" ]; then
    cp "$FW_DIR/mt6628_patch_e2_hdr.bin" \
       "$FW_DIR/WIFI_RAM_CODE_MT6628" \
       "$FW_DIR/WMT.cfg" \
       "$R/lib/firmware/"
else
    echo "WARNING: Proprietary MT6628 firmware not found in /work/firmware; Wi-Fi will require copying mt6628_patch_e2_hdr.bin, WIFI_RAM_CODE_MT6628, and WMT.cfg into /lib/firmware/."
fi

install -m 0755 /work/out/mt6628_wmt_init "$R/usr/local/sbin/mt6628_wmt_init"
install -m 0755 /work/out/reboot_recovery "$R/usr/local/sbin/reboot-recovery"

# Prevent udev from loading wlan_mt6628 before mt6628_wmt_init
cat > "$R/etc/modprobe.d/mt6628-blacklist.conf" <<'EOF'
blacklist wlan_mt6628
EOF

cat > "$R/usr/local/sbin/a1000f-wifi-init" <<'EOF'
#!/bin/sh
set -eu
/usr/local/sbin/mt6628_wmt_init /dev/ttyS1 /lib/firmware
/sbin/modprobe wlan_mt6628
i=0
while [ ! -d /sys/class/net/wlan0 ] && [ "$i" -lt 25 ]; do
    sleep 0.2
    i=$((i + 1))
done
EOF
chmod 0755 "$R/usr/local/sbin/a1000f-wifi-init"

cat > "$R/usr/local/sbin/a1000f-usb0-up" <<'EOF'
#!/bin/sh
set -eu
i=0
while [ ! -d /sys/class/net/usb0 ] && [ "$i" -lt 50 ]; do
    sleep 0.2
    i=$((i + 1))
done
if [ -d /sys/class/net/usb0 ]; then
    ip addr flush dev usb0 2>/dev/null || true
    ip addr add 172.16.42.1/24 dev usb0
    ip link set usb0 up
fi
EOF
chmod 0755 "$R/usr/local/sbin/a1000f-usb0-up"

cat > "$R/usr/local/sbin/a1000f-zram" <<'EOF'
#!/bin/sh
set -eu
if [ -b /dev/zram0 ]; then
    echo lz4 > /sys/block/zram0/comp_algorithm 2>/dev/null || true
    echo 384M > /sys/block/zram0/disksize
    mkswap /dev/zram0
    swapon -p 100 /dev/zram0
fi
EOF
chmod 0755 "$R/usr/local/sbin/a1000f-zram"

cat > "$R/usr/local/sbin/a1000f-audio-init" <<'EOF'
#!/bin/sh
if [ -f /var/lib/alsa/asound.state ]; then
    /usr/sbin/alsactl restore || true
else
    /usr/bin/amixer -c 0 sset 'Master' 80% >/dev/null 2>&1 || true
    /usr/bin/amixer -c 0 sset 'Speaker' on >/dev/null 2>&1 || true
fi
exit 0
EOF
chmod 0755 "$R/usr/local/sbin/a1000f-audio-init"

cat > "$R/etc/asound.conf" <<'EOF'
defaults.pcm.card 0
defaults.ctl.card 0
EOF

mkdir -p "$R/etc/NetworkManager/conf.d"
cat > "$R/etc/NetworkManager/conf.d/10-unmanaged-usb0.conf" <<'EOF'
[keyfile]
unmanaged-devices=interface-name:usb0
EOF

cat > "$R/etc/NetworkManager/conf.d/20-wifi-powersave.conf" <<'EOF'
[connection]
wifi.powersave = 3
EOF

mkdir -p "$R/etc/systemd/logind.conf.d"
cat > "$R/etc/systemd/logind.conf.d/10-pwrkey.conf" <<'EOF'
[Login]
HandlePowerKey=ignore
HandlePowerKeyLongPress=poweroff
EOF

cat > "$R/usr/local/sbin/a1000f-powerd" <<'EOF'
#!/usr/bin/env python3
"""Lightweight event-driven power daemon for Lenovo IdeaTab A1000-F."""

import glob
import os
import select
import signal
import struct
import subprocess
import time

EV_FMT = "<IIHHi"
EV_SIZE = struct.calcsize(EV_FMT)
EV_KEY = 1
KEY_POWER = 116

BL_PATH = "/sys/class/backlight/backlight/brightness"
USB_ONLINE_PATH = "/sys/class/power_supply/usb/online"
NCP_IIN_PATH = "/sys/class/power_supply/ncp1851-charger/input_current_limit"
NCP_ICHG_PATH = "/sys/class/power_supply/ncp1851-charger/constant_charge_current"

DIM_TIMEOUT = 120.0
SLEEP_TIMEOUT = 300.0
DIM_BRIGHTNESS = 8
LONG_PRESS_SEC = 2.0
SHORT_PRESS_MAX_SEC = 1.5
CHARGER_CHECK_SEC = 15.0

state = "awake"
saved_brightness = 24
last_activity = time.monotonic()
pwr_down_time = None
last_charger_check = 0.0
last_iin = None
last_ichg = None
toggle_requested = False


def read_text(path):
    try:
        with open(path, "r") as f:
            return f.read().strip()
    except OSError:
        return None


def write_text(path, val):
    try:
        with open(path, "w") as f:
            f.write(str(val) + "\n")
        return True
    except OSError:
        return False


def set_governor(gov):
    for p in glob.glob("/sys/devices/system/cpu/cpu*/cpufreq/scaling_governor"):
        write_text(p, gov)


def get_brightness():
    v = read_text(BL_PATH)
    try:
        return int(v) if v is not None else 24
    except ValueError:
        return 24


def enter_sleep():
    global state, saved_brightness
    if state == "sleeping":
        return
    if state == "awake":
        cur = get_brightness()
        if cur > 0:
            saved_brightness = cur
    write_text(BL_PATH, 0)
    set_governor("powersave")
    state = "sleeping"


def enter_dim():
    global state, saved_brightness
    if state != "awake":
        return
    cur = get_brightness()
    if cur > DIM_BRIGHTNESS:
        saved_brightness = cur
        write_text(BL_PATH, DIM_BRIGHTNESS)
    state = "dimmed"


def wake_up():
    global state, last_activity
    if state != "awake":
        target = saved_brightness if saved_brightness > 0 else 24
        write_text(BL_PATH, target)
        set_governor("schedutil")
        state = "awake"
    last_activity = time.monotonic()


def update_charger():
    global last_charger_check, last_iin, last_ichg
    now = time.monotonic()
    if now - last_charger_check < CHARGER_CHECK_SEC:
        return
    last_charger_check = now
    if not os.path.exists(NCP_IIN_PATH):
        return
    online = read_text(USB_ONLINE_PATH)
    udc_states = [read_text(p) for p in glob.glob("/sys/class/udc/*/state")]
    usb_configured = any(s == "configured" for s in udc_states if s)
    if online == "1" and not usb_configured:
        iin, ichg = 1500000, 1000000
    else:
        iin, ichg = 500000, 500000
    if iin != last_iin and write_text(NCP_IIN_PATH, iin):
        last_iin = iin
    if ichg != last_ichg and write_text(NCP_ICHG_PATH, ichg):
        last_ichg = ichg


def open_inputs():
    fds = {}
    targets = ("mt6329-pwrkey", "gt928", "goodix", "mt6779-keypad")
    for name_path in sorted(glob.glob("/sys/class/input/event*/device/name")):
        ev_dir = os.path.basename(os.path.dirname(os.path.dirname(name_path)))
        name = (read_text(name_path) or "").lower()
        if any(t in name for t in targets):
            dev = f"/dev/input/{ev_dir}"
            try:
                fd = os.open(dev, os.O_RDONLY | os.O_NONBLOCK)
                fds[fd] = (dev, name)
            except OSError:
                pass
    return fds


def on_sigusr1(signum, frame):
    global toggle_requested
    toggle_requested = True


def main():
    global pwr_down_time, last_activity, toggle_requested
    signal.signal(signal.SIGUSR1, on_sigusr1)
    fds = open_inputs()
    last_activity = time.monotonic()
    update_charger()

    while True:
        if toggle_requested:
            toggle_requested = False
            if state == "sleeping":
                wake_up()
            else:
                enter_sleep()

        now = time.monotonic()
        if pwr_down_time is not None and (now - pwr_down_time) >= LONG_PRESS_SEC:
            subprocess.call(["/bin/systemctl", "poweroff"])
            pwr_down_time = None

        update_charger()

        idle = now - last_activity
        if state == "awake" and idle >= DIM_TIMEOUT:
            enter_dim()
        elif state == "dimmed" and idle >= SLEEP_TIMEOUT:
            enter_sleep()

        timeout = CHARGER_CHECK_SEC
        if pwr_down_time is not None:
            rem = LONG_PRESS_SEC - (now - pwr_down_time)
            timeout = max(0.05, min(timeout, rem))
        elif state == "awake":
            timeout = max(0.5, min(timeout, DIM_TIMEOUT - idle))
        elif state == "dimmed":
            timeout = max(0.5, min(timeout, SLEEP_TIMEOUT - idle))

        if not fds:
            time.sleep(min(timeout, 2.0))
            fds = open_inputs()
            continue

        try:
            rlist, _, _ = select.select(list(fds.keys()), [], [], timeout)
        except InterruptedError:
            continue

        now = time.monotonic()
        for fd in rlist:
            dev, name = fds[fd]
            is_pwr = "pwrkey" in name
            try:
                while True:
                    buf = os.read(fd, EV_SIZE)
                    if len(buf) < EV_SIZE:
                        break
                    _, _, ev_type, code, val = struct.unpack(EV_FMT, buf)
                    if is_pwr and ev_type == EV_KEY and code == KEY_POWER:
                        if val == 1:
                            pwr_down_time = now
                        elif val == 0 and pwr_down_time is not None:
                            held = now - pwr_down_time
                            pwr_down_time = None
                            if held < SHORT_PRESS_MAX_SEC:
                                if state == "sleeping":
                                    wake_up()
                                else:
                                    enter_sleep()
                                update_charger()
                    elif not is_pwr and ev_type in (EV_KEY, 3):
                        if state == "dimmed":
                            wake_up()
                        elif state == "awake":
                            last_activity = now
            except BlockingIOError:
                pass
            except OSError:
                try:
                    os.close(fd)
                except OSError:
                    pass
                fds.pop(fd, None)


if __name__ == "__main__":
    main()
EOF
chmod 0755 "$R/usr/local/sbin/a1000f-powerd"

cat > "$R/usr/local/bin/screen-sleep" <<'EOF'
#!/bin/sh
pkill -USR1 -f /usr/local/sbin/a1000f-powerd
EOF
chmod 0755 "$R/usr/local/bin/screen-sleep"

cat > "$R/etc/systemd/system/a1000f-powerd.service" <<'EOF'
[Unit]
Description=Lenovo A1000-F power daemon (screen sleep/wake, idle dim, AC/USB charge current)
After=local-fs.target systemd-udev-settle.service

[Service]
Type=simple
ExecStart=/usr/local/sbin/a1000f-powerd
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

mkdir -p "$R/etc/udev/rules.d"
cat > "$R/etc/udev/rules.d/90-backlight.rules" <<'EOF'
ACTION=="add", SUBSYSTEM=="backlight", RUN+="/bin/chgrp video /sys/class/backlight/%k/brightness", RUN+="/bin/chmod 0664 /sys/class/backlight/%k/brightness"
EOF

cat > "$R/etc/systemd/system/mt6628-wifi.service" <<'EOF'
[Unit]
Description=Initialize MT6628 Wi-Fi (WMT UART2 + wlan_mt6628)
After=local-fs.target systemd-udev-settle.service
Before=NetworkManager.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/a1000f-wifi-init

[Install]
WantedBy=multi-user.target
EOF

cat > "$R/etc/systemd/system/usb0-gadget.service" <<'EOF'
[Unit]
Description=Configure USB CDC Ethernet gadget (usb0 172.16.42.1/24)
After=local-fs.target systemd-udev-settle.service network-pre.target
Before=ssh.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/a1000f-usb0-up

[Install]
WantedBy=multi-user.target
EOF

cat > "$R/etc/systemd/system/zram-swap.service" <<'EOF'
[Unit]
Description=Configure 384 MiB lz4 ZRAM swap
After=local-fs.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/a1000f-zram

[Install]
WantedBy=multi-user.target
EOF

cat > "$R/etc/systemd/system/resize-rootfs.service" <<'EOF'
[Unit]
Description=Expand rootfs ext4 to fill mmcblk0p1 on first boot
After=local-fs.target
ConditionPathExists=!/etc/.rootfs_resized

[Service]
Type=oneshot
ExecStart=/bin/sh -c '/sbin/resize2fs /dev/mmcblk0p1 && touch /etc/.rootfs_resized'

[Install]
WantedBy=multi-user.target
EOF

cat > "$R/etc/systemd/system/a1000f-audio-init.service" <<'EOF'
[Unit]
Description=Restore or initialize MT6577 ALSA mixer defaults
After=local-fs.target sound.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/a1000f-audio-init

[Install]
WantedBy=multi-user.target
EOF

# Enable units cleanly
chroot "$R" systemctl enable \
    mt6628-wifi.service \
    usb0-gadget.service \
    zram-swap.service \
    resize-rootfs.service \
    a1000f-audio-init.service \
    a1000f-powerd.service \
    NetworkManager.service \
    ssh.service \
    systemd-timesyncd.service \
    serial-getty@ttyGS0.service

# Ensure lightdm (if pulled in as a transitive dependency) does not race with tty1 autologin startx
rm -f "$R/etc/systemd/system/display-manager.service"
ln -sf /dev/null "$R/etc/systemd/system/lightdm.service"

echo "=== [6/7] Configuring Xorg (1024x600 fbdev + libinput) & minimal LXDE ==="
mkdir -p "$R/etc/X11/xorg.conf.d"
cat > "$R/etc/X11/xorg.conf.d/10-display.conf" <<'EOF'
Section "Device"
    Identifier  "SimpleDRM"
    Driver      "modesetting"
    Option      "kmsdev" "/dev/dri/card0"
    Option      "ShadowFB" "false"
    Option      "AccelMethod" "none"
EndSection

Section "Screen"
    Identifier  "Default Screen"
    Device      "SimpleDRM"
    DefaultDepth 24
    SubSection "Display"
        Depth   24
        Modes   "1024x600"
    EndSubSection
EndSection
EOF

if [ -f /work/out/modesetting_drv.so ]; then
    if ! chroot "$R" dpkg-divert --list /usr/lib/xorg/modules/drivers/modesetting_drv.so | grep -q /usr/lib/xorg/modules/drivers/modesetting_drv.so; then
        chroot "$R" dpkg-divert --local --rename --add /usr/lib/xorg/modules/drivers/modesetting_drv.so
    fi
    install -m 0644 /work/out/modesetting_drv.so "$R/usr/lib/xorg/modules/drivers/modesetting_drv.so"
fi

cat > "$R/etc/X11/xorg.conf.d/20-touchscreen.conf" <<'EOF'
Section "InputClass"
    Identifier      "Goodix GT928 Touchscreen"
    MatchIsTouchscreen "on"
    Driver          "libinput"
EndSection
EOF

mkdir -p "$R/etc/systemd/system/getty@tty1.service.d"
cat > "$R/etc/systemd/system/getty@tty1.service.d/autologin.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin tablet --noclear %I $TERM
EOF

cat > "$R/usr/local/bin/epiphany" <<'EOF'
#!/bin/sh
if [ -z "${XDG_RUNTIME_DIR:-}" ] && [ -d "/run/user/$(id -u)" ]; then
    export XDG_RUNTIME_DIR="/run/user/$(id -u)"
fi
export WEBKIT_DISABLE_DMABUF_RENDERER=1
export WEBKIT_DISABLE_COMPOSITING_MODE=1
export GTK_MODULES=gail:atk-bridge
export NO_AT_BRIDGE=0
exec /usr/bin/epiphany "$@"
EOF
chmod 0755 "$R/usr/local/bin/epiphany"

if [ -f "$R/usr/share/applications/org.gnome.Epiphany.desktop" ]; then
    mkdir -p "$R/usr/local/share/applications"
    cp "$R/usr/share/applications/org.gnome.Epiphany.desktop" "$R/usr/local/share/applications/org.gnome.Epiphany.desktop"
    sed -i 's|^Exec=epiphany |Exec=/usr/local/bin/epiphany |g; s|^Exec=/usr/bin/epiphany |Exec=/usr/local/bin/epiphany |g; s|^Exec=epiphany-browser |Exec=/usr/local/bin/epiphany |g; s|^Exec=/usr/bin/epiphany-browser |Exec=/usr/local/bin/epiphany |g' \
        "$R/usr/local/share/applications/org.gnome.Epiphany.desktop"
fi

cat > "$R/usr/local/bin/toggle-osk" <<'EOF'
#!/bin/sh
if command -v onboard >/dev/null 2>&1; then
    if pgrep -u "$(id -u)" -f "(^|/)onboard($| )" >/dev/null 2>&1; then
        dbus-send --type=method_call --dest=org.onboard.Onboard \
            /org/onboard/Onboard/Keyboard org.onboard.Onboard.Keyboard.ToggleVisible >/dev/null 2>&1 && exit 0
    fi
    nohup onboard >/dev/null 2>&1 &
    exit 0
fi
if pgrep -f "^(/usr/bin/)?matchbox-keyboard($| )" >/dev/null 2>&1; then
    pkill -f "^(/usr/bin/)?matchbox-keyboard($| )"
else
    nohup matchbox-keyboard >/dev/null 2>&1 &
fi
EOF
chmod 0755 "$R/usr/local/bin/toggle-osk"

cat > "$R/usr/local/bin/brightness-step" <<'EOF'
#!/bin/sh
BL=/sys/class/backlight/backlight/brightness
MAX=/sys/class/backlight/backlight/max_brightness
[ -w "$BL" ] || exit 1
cur=$(cat "$BL")
max=$(cat "$MAX")
step=8
case "${1:-up}" in
    up)   nxt=$((cur + step)) ;;
    down) nxt=$((cur - step)) ;;
    *)    exit 1 ;;
esac
[ "$nxt" -lt 4 ] && nxt=4
[ "$nxt" -gt "$max" ] && nxt=$max
echo "$nxt" > "$BL"
EOF
chmod 0755 "$R/usr/local/bin/brightness-step"

cat > "$R/usr/local/share/applications/a1000f-osk.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Keyboard
Comment=Toggle On-Screen Keyboard
Exec=/usr/local/bin/toggle-osk
Icon=input-keyboard
Categories=Utility;
EOF

python3 - "$R/usr/local/share/pixmaps" <<'PY'
import math, os, struct, zlib, sys
out_dir = sys.argv[1]
os.makedirs(out_dir, exist_ok=True)
def write_png(path, w, h, pixels):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        for x in range(w):
            raw.extend(pixels[y * w + x])
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))
S = 32
cx = cy = (S - 1) / 2.0
px_b = [(0,0,0,0)] * (S * S)
px_d = [(0,0,0,0)] * (S * S)
for y in range(S):
    for x in range(S):
        dx, dy = x - cx, y - cy
        d = math.hypot(dx, dy)
        if d <= 6.2:
            px_b[y*S+x] = (245, 166, 35, 255)
        elif d <= 7.2:
            px_b[y*S+x] = (180, 110, 10, 220)
        elif 9.0 <= d <= 13.5 and abs(math.sin(math.atan2(dy, dx) * 4.0)) < 0.24:
            px_b[y*S+x] = (245, 166, 35, 255)
        d2 = math.hypot(dx - 4.2, dy + 2.8)
        if d <= 10.5 and d2 >= 8.2:
            px_d[y*S+x] = (95, 130, 180, 255) if d < 9.5 else (74, 106, 150, 110)
write_png(os.path.join(out_dir, "a1000f-bright.png"), S, S, px_b)
write_png(os.path.join(out_dir, "a1000f-dim.png"), S, S, px_d)

def pt_in_tri(px, py, a, b, c):
    def sign(p1, p2, p3):
        return (p1[0] - p3[0]) * (p2[1] - p3[1]) - (p2[0] - p3[0]) * (p1[1] - p3[1])
    d1 = sign((px, py), a, b)
    d2 = sign((px, py), b, c)
    d3 = sign((px, py), c, a)
    return not (((d1 < 0) or (d2 < 0) or (d3 < 0)) and ((d1 > 0) or (d2 > 0) or (d3 > 0)))

def aa_sample(size, draw_fn):
    px = [(0, 0, 0, 0)] * (size * size)
    sub = (0.25, 0.75)
    for y in range(size):
        for x in range(size):
            acc = [0.0, 0.0, 0.0, 0.0]
            for sy in sub:
                for sx in sub:
                    c = draw_fn(x + sx, y + sy)
                    a = c[3] / 255.0
                    acc[0] += c[0] * a
                    acc[1] += c[1] * a
                    acc[2] += c[2] * a
                    acc[3] += a
            na = acc[3] / 4.0
            if na > 1e-6:
                px[y * size + x] = (int(acc[0] / acc[3]), int(acc[1] / acc[3]), int(acc[2] / acc[3]), int(na * 255.0))
    return px

C = S / 2.0
def make_rotate_icon():
    blue = (41, 168, 224)
    def sample(x, y):
        dx, dy = x - C, y - C
        r = math.hypot(dx, dy)
        ang = (math.degrees(math.atan2(dy, dx)) + 360.0) % 360.0
        if ((7.2 <= r <= 11.4) and not (285.0 <= ang <= 345.0)) or pt_in_tri(x, y, (23.2, 7.6), (17.0, 1.4), (15.6, 10.6)):
            return (*blue, 255.0)
        return (0.0, 0.0, 0.0, 0.0)
    return aa_sample(S, sample)

def make_autorotate_on():
    teal = (38, 198, 148)
    def sample(x, y):
        dx, dy = x - C, y - C
        r = math.hypot(dx, dy)
        ang = (math.degrees(math.atan2(dy, dx)) + 360.0) % 360.0
        arc1 = (8.0 <= r <= 11.6) and (20.0 <= ang <= 145.0)
        arc2 = (8.0 <= r <= 11.6) and (200.0 <= ang <= 325.0)
        h1 = pt_in_tri(x, y, (26.2, 19.6), (22.0, 14.0), (28.6, 13.8))
        h2 = pt_in_tri(x, y, (5.8, 12.4), (10.0, 18.0), (3.4, 18.2))
        in_mid = (abs(dx) <= 3.0 and abs(dy) <= 4.2) and not (abs(dx) <= 1.5 and abs(dy) <= 2.6)
        if arc1 or arc2 or h1 or h2 or in_mid:
            return (*teal, 255.0)
        return (0.0, 0.0, 0.0, 0.0)
    return aa_sample(S, sample)

def make_autorotate_off():
    amber = (240, 165, 45)
    slate = (210, 218, 226)
    def sample(x, y):
        dx, dy = x - C, y - C
        r = math.hypot(dx, dy)
        ang = (math.degrees(math.atan2(dy, dx)) + 360.0) % 360.0
        ring = (10.2 <= r <= 13.2) and not (325.0 <= ang <= 355.0)
        body = (10.2 <= x <= 21.8 and 15.0 <= y <= 23.2)
        keyhole = math.hypot(dx, y - 18.6) <= 1.4 or (abs(dx) <= 0.7 and 18.6 <= y <= 21.0)
        sr = math.hypot(dx, y - 14.8)
        shackle = (y <= 15.2) and (3.0 <= sr <= 5.2)
        if body and not keyhole:
            return (*amber, 255.0)
        if shackle:
            return (*slate, 255.0)
        if ring:
            return (*amber, 255.0)
        return (0.0, 0.0, 0.0, 0.0)
    return aa_sample(S, sample)

write_png(os.path.join(out_dir, "a1000f-rotate.png"), S, S, make_rotate_icon())
write_png(os.path.join(out_dir, "a1000f-autorotate-on.png"), S, S, make_autorotate_on())
write_png(os.path.join(out_dir, "a1000f-autorotate-off.png"), S, S, make_autorotate_off())
PY

cat > "$R/usr/local/bin/rotate-screen" <<'EOF'
#!/usr/bin/env python3
"""Screen rotation + Goodix GT928 touch matrix + KXTF9 helper for Lenovo A1000-F."""

import json
import math
import os
import re
import signal
import subprocess
import sys

ORIENTATIONS = ("normal", "right", "inverted", "left")
MATRICES = {
    "normal":   ("1", "0", "0", "0", "1", "0", "0", "0", "1"),
    "right":    ("0", "1", "0", "-1", "0", "1", "0", "0", "1"),
    "inverted": ("-1", "0", "1", "0", "-1", "1", "0", "0", "1"),
    "left":     ("0", "-1", "1", "1", "0", "0", "0", "0", "1"),
}

IIO_DIR = "/sys/bus/iio/devices/iio:device0"
STATE_PATH = os.path.expanduser("~/.config/a1000f-rotate.json")
PID_PATH = os.path.expanduser("~/.cache/a1000f-rotator.pid")
DEFAULT_SCALE = 0.019163
GRAVITY = 9.81


def load_state():
    try:
        with open(STATE_PATH, "r") as f:
            data = json.load(f)
        return {
            "auto": bool(data.get("auto", True)),
            "orientation": data.get("orientation", "normal")
            if data.get("orientation") in ORIENTATIONS
            else "normal",
        }
    except (OSError, ValueError, TypeError):
        return {"auto": True, "orientation": "normal"}


def save_state(state):
    os.makedirs(os.path.dirname(STATE_PATH), exist_ok=True)
    tmp = STATE_PATH + ".tmp"
    with open(tmp, "w") as f:
        json.dump(state, f)
        f.write("\n")
    os.replace(tmp, STATE_PATH)


def notify_daemon():
    try:
        with open(PID_PATH, "r") as f:
            pid = int(f.read().strip())
        if pid > 1:
            with open(f"/proc/{pid}/cmdline", "rb") as cf:
                if b"a1000f-rotator" in cf.read():
                    os.kill(pid, signal.SIGUSR1)
    except (OSError, ValueError):
        pass


def get_output_and_rotation():
    try:
        out = subprocess.check_output(["xrandr", "--query"], text=True, stderr=subprocess.DEVNULL)
    except (OSError, subprocess.CalledProcessError):
        return "None-1", "normal"
    for line in out.splitlines():
        if " connected" in line:
            name = line.split()[0]
            m = re.search(r"\+\d+\+\d+\s+(normal|left|inverted|right)\s+\(", line)
            rot = m.group(1) if m else "normal"
            return name, rot
    return "None-1", "normal"


def get_touch_device():
    try:
        out = subprocess.check_output(["xinput", "list", "--short"], text=True, stderr=subprocess.DEVNULL)
    except (OSError, subprocess.CalledProcessError):
        return None
    fallback = None
    for line in out.splitlines():
        if "slave  pointer" not in line:
            continue
        m = re.search(r"↳\s+(.+?)\s+id=\d+", line)
        if not m:
            continue
        name = m.group(1).strip()
        low = name.lower()
        if "goodix capacitive touchscreen" in low:
            return f"pointer:{name}"
        if "touch" in low and fallback is None:
            fallback = f"pointer:{name}"
    return fallback


def apply_touch_matrix(orient):
    dev = get_touch_device()
    if not dev:
        return False
    mat = MATRICES[orient]
    rc = subprocess.call(
        ["xinput", "set-prop", dev, "--type=float", "Coordinate Transformation Matrix", *mat],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    return rc == 0


def read_iio_float(name, default=None):
    try:
        with open(os.path.join(IIO_DIR, name), "r") as f:
            return float(f.read().strip())
    except (OSError, ValueError):
        return default


def read_accel_g():
    scale = read_iio_float("in_accel_scale", DEFAULT_SCALE)
    rx = read_iio_float("in_accel_x_raw")
    ry = read_iio_float("in_accel_y_raw")
    rz = read_iio_float("in_accel_z_raw")
    if None in (rx, ry, rz, scale):
        return None
    return (rx * scale / GRAVITY, ry * scale / GRAVITY, rz * scale / GRAVITY)


def detect_orientation(g):
    if g is None:
        return None
    gx, gy, gz = g
    mag = math.sqrt(gx * gx + gy * gy + gz * gz)
    if mag < 0.70 or mag > 1.40 or abs(gz) > 0.78:
        return None
    if abs(gy) >= abs(gx):
        if abs(gy) >= 0.58 and abs(gy) > 1.45 * abs(gx):
            return "normal" if gy > 0 else "inverted"
    else:
        if abs(gx) >= 0.58 and abs(gx) > 1.45 * abs(gy):
            return "right" if gx < 0 else "left"
    return None


def set_orientation(orient, keep_auto=False):
    if orient not in ORIENTATIONS:
        print(f"Invalid orientation: {orient}", file=sys.stderr)
        return 1
    output, _ = get_output_and_rotation()
    rc = subprocess.call(["xrandr", "--output", output, "--rotate", orient])
    if rc != 0:
        return rc
    apply_touch_matrix(orient)
    state = load_state()
    state["orientation"] = orient
    if not keep_auto:
        state["auto"] = False
    save_state(state)
    notify_daemon()
    return 0


def cmd_status():
    output, rot = get_output_and_rotation()
    state = load_state()
    touch = get_touch_device()
    g = read_accel_g()
    det = detect_orientation(g)
    auto_str = str(state["auto"]).lower()
    print(f"output: {output}")
    print(f"orientation: {rot}")
    print(f"auto: {auto_str}")
    print("touch: " + (touch or "none"))
    if g is not None:
        gx, gy, gz = g
        print(f"accel_g: x={gx:+.3f} y={gy:+.3f} z={gz:+.3f}")
    else:
        print("accel_g: unavailable")
    print("detected: " + (det or "none"))
    return 0


def main():
    args = sys.argv[1:]
    if not args or args[0] == "status":
        return cmd_status()
    cmd = args[0]
    if cmd == "set":
        if len(args) < 2:
            print("Usage: rotate-screen set <normal|right|inverted|left> [--keep-auto]", file=sys.stderr)
            return 2
        return set_orientation(args[1], keep_auto=("--keep-auto" in args[2:]))
    if cmd in ("next", "prev"):
        _, cur = get_output_and_rotation()
        idx = ORIENTATIONS.index(cur) if cur in ORIENTATIONS else 0
        step = 1 if cmd == "next" else -1
        return set_orientation(ORIENTATIONS[(idx + step) % len(ORIENTATIONS)], keep_auto=False)
    if cmd == "auto":
        state = load_state()
        mode = args[1] if len(args) >= 2 else "toggle"
        if mode == "on":
            state["auto"] = True
        elif mode == "off":
            state["auto"] = False
        elif mode == "toggle":
            state["auto"] = not state["auto"]
        else:
            print("Usage: rotate-screen auto [on|off|toggle]", file=sys.stderr)
            return 2
        save_state(state)
        notify_daemon()
        print("on" if state["auto"] else "off")
        return 0
    if cmd == "reapply":
        _, cur = get_output_and_rotation()
        return 0 if apply_touch_matrix(cur) else 1
    print(f"Unknown command: {cmd}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
EOF
chmod 0755 "$R/usr/local/bin/rotate-screen"

cat > "$R/usr/local/bin/a1000f-rotator" <<'EOF'
#!/usr/bin/env python3
"""GTK3 tray icon and sleep-aware KXTF9 auto-rotate daemon for Lenovo A1000-F."""

import json
import math
import os
import re
import signal
import subprocess
import warnings

warnings.filterwarnings("ignore", category=DeprecationWarning)
import gi
gi.require_version("Gtk", "3.0")
gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf, GLib, Gtk

IIO_DIR = "/sys/bus/iio/devices/iio:device0"
BL_PATH = "/sys/class/backlight/backlight/brightness"
STATE_PATH = os.path.expanduser("~/.config/a1000f-rotate.json")
PID_PATH = os.path.expanduser("~/.cache/a1000f-rotator.pid")
ICON_ON = "/usr/local/share/pixmaps/a1000f-autorotate-on.png"
ICON_OFF = "/usr/local/share/pixmaps/a1000f-autorotate-off.png"
ROTATE_BIN = "/usr/local/bin/rotate-screen"
DEFAULT_SCALE = 0.019163
GRAVITY = 9.81
POLL_MS = 700
DEBOUNCE_COUNT = 2
ORIENTATIONS = (
    ("normal", "Landscape (0°)"),
    ("right", "Portrait (90°)"),
    ("inverted", "Landscape (180°)"),
    ("left", "Portrait (270°)"),
)


def claim_pid():
    os.makedirs(os.path.dirname(PID_PATH), exist_ok=True)
    try:
        with open(PID_PATH, "r") as f:
            old_pid = int(f.read().strip())
        if old_pid > 1 and old_pid != os.getpid():
            with open(f"/proc/{old_pid}/cmdline", "rb") as cf:
                if b"a1000f-rotator" in cf.read():
                    os.kill(old_pid, signal.SIGTERM)
    except (OSError, ValueError):
        pass
    with open(PID_PATH, "w") as f:
        f.write(f"{os.getpid()}\n")


def load_auto():
    try:
        with open(STATE_PATH, "r") as f:
            return bool(json.load(f).get("auto", True))
    except (OSError, ValueError, TypeError):
        return True


def read_text(path):
    try:
        with open(path, "r") as f:
            return f.read().strip()
    except OSError:
        return None


def read_current_rotation():
    try:
        out = subprocess.check_output(["xrandr", "--query"], text=True, stderr=subprocess.DEVNULL)
        for line in out.splitlines():
            if " connected" in line:
                m = re.search(r"\+\d+\+\d+\s+(normal|left|inverted|right)\s+\(", line)
                if m:
                    return m.group(1)
    except (OSError, subprocess.CalledProcessError):
        pass
    return "normal"


def detect_orientation():
    try:
        s_txt = read_text(os.path.join(IIO_DIR, "in_accel_scale"))
        scale = float(s_txt) if s_txt is not None else DEFAULT_SCALE
        rx = float(read_text(os.path.join(IIO_DIR, "in_accel_x_raw")))
        ry = float(read_text(os.path.join(IIO_DIR, "in_accel_y_raw")))
        rz = float(read_text(os.path.join(IIO_DIR, "in_accel_z_raw")))
    except (TypeError, ValueError):
        return None
    gx = rx * scale / GRAVITY
    gy = ry * scale / GRAVITY
    gz = rz * scale / GRAVITY
    mag = math.sqrt(gx * gx + gy * gy + gz * gz)
    if mag < 0.70 or mag > 1.40 or abs(gz) > 0.78:
        return None
    if abs(gy) >= abs(gx):
        if abs(gy) >= 0.58 and abs(gy) > 1.45 * abs(gx):
            return "normal" if gy > 0 else "inverted"
    else:
        if abs(gx) >= 0.58 and abs(gx) > 1.45 * abs(gy):
            return "right" if gx < 0 else "left"
    return None


class RotatorApp:
    def __init__(self):
        self.candidate = None
        self.cand_count = 0
        self.pb_on = GdkPixbuf.Pixbuf.new_from_file(ICON_ON)
        self.pb_off = GdkPixbuf.Pixbuf.new_from_file(ICON_OFF)
        self.icon = Gtk.StatusIcon()
        self.icon.connect("activate", self.on_activate)
        self.icon.connect("popup-menu", self.on_popup)
        self.icon.set_visible(True)
        self.refresh_icon()
        GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGUSR1, self.on_sigusr1)
        GLib.timeout_add(POLL_MS, self.poll_accel)

    def refresh_icon(self):
        auto = load_auto()
        if auto:
            self.icon.set_from_pixbuf(self.pb_on)
            self.icon.set_tooltip_text("Auto-rotate: ON (tap to lock)")
        else:
            self.icon.set_from_pixbuf(self.pb_off)
            self.icon.set_tooltip_text("Auto-rotate: LOCKED (tap to enable)")
        return auto

    def on_sigusr1(self):
        self.candidate = None
        self.cand_count = 0
        if self.refresh_icon():
            self.check_once(immediate=True)
        return True

    def on_activate(self, _status_icon):
        subprocess.Popen([ROTATE_BIN, "auto", "toggle"])

    def on_popup(self, icon, button, activate_time):
        menu = Gtk.Menu()
        auto_item = Gtk.CheckMenuItem(label="Auto-rotate")
        auto_item.set_active(load_auto())
        auto_item.connect("toggled", self.on_toggle_auto)
        menu.append(auto_item)
        menu.append(Gtk.SeparatorMenuItem())
        cur = read_current_rotation()
        for orient, label in ORIENTATIONS:
            prefix = "● " if orient == cur else "   "
            item = Gtk.MenuItem(label=prefix + label)
            item.connect("activate", self.on_pick_orientation, orient)
            menu.append(item)
        menu.show_all()
        menu.popup(None, None, Gtk.StatusIcon.position_menu, icon, button, activate_time)

    def on_toggle_auto(self, item):
        mode = "on" if item.get_active() else "off"
        if mode != ("on" if load_auto() else "off"):
            subprocess.Popen([ROTATE_BIN, "auto", mode])

    def on_pick_orientation(self, _item, orient):
        subprocess.Popen([ROTATE_BIN, "set", orient])

    def check_once(self, immediate=False):
        if read_text(BL_PATH) == "0":
            self.candidate = None
            self.cand_count = 0
            return
        target = detect_orientation()
        if not target:
            self.candidate = None
            self.cand_count = 0
            return
        if target == read_current_rotation():
            self.candidate = None
            self.cand_count = 0
            return
        if immediate:
            self.candidate = None
            self.cand_count = 0
            subprocess.call([ROTATE_BIN, "set", target, "--keep-auto"])
            return
        if target == self.candidate:
            self.cand_count += 1
        else:
            self.candidate = target
            self.cand_count = 1
        if self.cand_count >= DEBOUNCE_COUNT:
            self.candidate = None
            self.cand_count = 0
            subprocess.call([ROTATE_BIN, "set", target, "--keep-auto"])

    def poll_accel(self):
        if not load_auto():
            self.candidate = None
            self.cand_count = 0
            return True
        self.check_once(immediate=False)
        return True


def main():
    claim_pid()
    RotatorApp()
    Gtk.main()


if __name__ == "__main__":
    main()
EOF
chmod 0755 "$R/usr/local/bin/a1000f-rotator"

cat > "$R/usr/local/share/applications/a1000f-rotate.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Rotate
Comment=Rotate Screen Orientation
Exec=/usr/local/bin/rotate-screen next
Icon=/usr/local/share/pixmaps/a1000f-rotate.png
Categories=Settings;
EOF

cat > "$R/usr/local/share/applications/a1000f-bright-down.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Dim
Comment=Decrease Screen Brightness
Exec=/usr/local/bin/brightness-step down
Icon=/usr/local/share/pixmaps/a1000f-dim.png
Categories=Settings;
EOF

cat > "$R/usr/local/share/applications/a1000f-bright-up.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Bright
Comment=Increase Screen Brightness
Exec=/usr/local/bin/brightness-step up
Icon=/usr/local/share/pixmaps/a1000f-bright.png
Categories=Settings;
EOF

cat > "$R/usr/local/share/applications/a1000f-logout.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Power
Comment=Logout / Reboot / Shutdown
Exec=lxsession-logout
Icon=/usr/share/icons/nuoveXT2/32x32/actions/system-shutdown.png
Categories=System;
EOF

cat > "$R/usr/local/share/applications/a1000f-recovery.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Reboot to TWRP
Comment=Reboot into TWRP recovery
Exec=sudo /usr/local/sbin/reboot-recovery
Icon=/usr/share/icons/nuoveXT2/48x48/apps/gnome-session-reboot.png
Categories=System;
EOF

# Tablet user X11/LXDE configuration
cat > "$R/home/tablet/.bash_profile" <<'EOF'
if [ -f ~/.bashrc ]; then
    . ~/.bashrc
fi
if [ -z "${DISPLAY:-}" ] && [ "$(tty)" = "/dev/tty1" ]; then
    exec startx
fi
EOF

cat > "$R/home/tablet/.xinitrc" <<'EOF'
#!/bin/sh
if command -v dbus-launch >/dev/null 2>&1 && [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
    eval "$(dbus-launch --sh-syntax --exit-with-session)"
    export DBUS_SESSION_BUS_ADDRESS
fi
export GTK_MODULES=gail:atk-bridge
export NO_AT_BRIDGE=0
export WEBKIT_DISABLE_DMABUF_RENDERER=1
export WEBKIT_DISABLE_COMPOSITING_MODE=1
if [ ! -f "$HOME/.config/.a1000f_gsettings_done" ] && command -v gsettings >/dev/null 2>&1; then
    gsettings set org.gnome.desktop.interface toolkit-accessibility true
    gsettings set org.onboard.auto-show enabled true
    gsettings set org.onboard.auto-show hide-on-key-press false
    gsettings set org.onboard.window docking-enabled true
    gsettings set org.onboard.window docking-edge 'bottom'
    gsettings set org.onboard.window docking-shrink-workarea false
    gsettings set org.onboard.window force-to-top true
    gsettings set org.onboard.window.landscape dock-expand true
    gsettings set org.onboard.window.landscape dock-height 245
    gsettings set org.onboard.window.landscape width 1024
    gsettings set org.onboard.window.landscape height 245
    gsettings set org.onboard.window.portrait dock-expand true
    gsettings set org.onboard.window.portrait dock-height 260
    gsettings set org.onboard.window.portrait width 600
    gsettings set org.onboard.window.portrait height 260
    gsettings set org.onboard start-minimized true
    gsettings set org.onboard show-status-icon true
    gsettings set org.onboard.icon-palette in-use false
    gsettings set org.onboard layout '/usr/share/onboard/layouts/Compact.onboard'
    gsettings set org.onboard theme '/usr/share/onboard/themes/Droid.theme'
    gsettings set org.gnome.Epiphany ask-for-default false
    gsettings set org.gnome.Epiphany.web:/org/gnome/epiphany/web/ enable-adblock false
    gsettings set org.gnome.Epiphany.web:/org/gnome/epiphany/web/ hardware-acceleration-policy 'never'
    touch "$HOME/.config/.a1000f_gsettings_done"
fi
xset s off -dpms s noblank >/dev/null 2>&1 || true
setxkbmap -layout us,ua -option grp:alt_shift_toggle >/dev/null 2>&1 || true
pcmanfm --desktop --profile LXDE >/dev/null 2>&1 &
lxpanel --profile A1000F >/dev/null 2>&1 &
lxpolkit >/dev/null 2>&1 &
nm-applet >/dev/null 2>&1 &
volumeicon >/dev/null 2>&1 &
onboard >/dev/null 2>&1 &
/usr/local/bin/a1000f-rotator >/dev/null 2>&1 &
exec openbox-session
EOF
chmod 0755 "$R/home/tablet/.xinitrc"

mkdir -p "$R/home/tablet/.config/lxpanel/A1000F/panels" \
         "$R/home/tablet/.config/openbox" \
         "$R/home/tablet/.config/pcmanfm/LXDE" \
         "$R/home/tablet/.config/volumeicon" \
         "$R/home/tablet/.config/gtk-3.0" \
         "$R/home/tablet/.matchbox" \
         "$R/home/tablet/Desktop"

cat > "$R/home/tablet/.matchbox/keyboard.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<keyboard>

<options>
</options>

<layout id="A1000F Full QWERTY">

  <row>
    <key fill="true"><default display="Esc" action="escape"/></key>
    <key><default display="1"/><shifted display="!"/></key>
    <key><default display="2"/><shifted display="@"/></key>
    <key><default display="3"/><shifted display="#"/></key>
    <key><default display="4"/><shifted display="$"/></key>
    <key><default display="5"/><shifted display="%"/></key>
    <key><default display="6"/><shifted display="^"/></key>
    <key><default display="7"/><shifted display="&amp;"/></key>
    <key><default display="8"/><shifted display="*"/></key>
    <key><default display="9"/><shifted display="("/></key>
    <key><default display="0"/><shifted display=")"/></key>
    <key><default display="-"/><shifted display="_"/></key>
    <key><default display="="/><shifted display="+"/></key>
    <key fill="true"><default display="⌫" action="backspace"/></key>
  </row>

  <row>
    <key fill="true"><default display="Tab" action="tab"/></key>
    <key obey-caps="true"><default display="q"/><shifted display="Q"/></key>
    <key obey-caps="true"><default display="w"/><shifted display="W"/></key>
    <key obey-caps="true"><default display="e"/><shifted display="E"/></key>
    <key obey-caps="true"><default display="r"/><shifted display="R"/></key>
    <key obey-caps="true"><default display="t"/><shifted display="T"/></key>
    <key obey-caps="true"><default display="y"/><shifted display="Y"/></key>
    <key obey-caps="true"><default display="u"/><shifted display="U"/></key>
    <key obey-caps="true"><default display="i"/><shifted display="I"/></key>
    <key obey-caps="true"><default display="o"/><shifted display="O"/></key>
    <key obey-caps="true"><default display="p"/><shifted display="P"/></key>
    <key><default display="["/><shifted display="{"/></key>
    <key><default display="]"/><shifted display="}"/></key>
    <key><default display="\"/><shifted display="|"/></key>
  </row>

  <row>
    <key fill="true"><default display="Caps" action="modifier:caps"/></key>
    <key obey-caps="true"><default display="a"/><shifted display="A"/></key>
    <key obey-caps="true"><default display="s"/><shifted display="S"/></key>
    <key obey-caps="true"><default display="d"/><shifted display="D"/></key>
    <key obey-caps="true"><default display="f"/><shifted display="F"/></key>
    <key obey-caps="true"><default display="g"/><shifted display="G"/></key>
    <key obey-caps="true"><default display="h"/><shifted display="H"/></key>
    <key obey-caps="true"><default display="j"/><shifted display="J"/></key>
    <key obey-caps="true"><default display="k"/><shifted display="K"/></key>
    <key obey-caps="true"><default display="l"/><shifted display="L"/></key>
    <key><default display=";"/><shifted display=":"/></key>
    <key><default display="&apos;"/><shifted display="&quot;"/></key>
    <key fill="true"><default display="⏎" action="return"/></key>
  </row>

  <row>
    <key fill="true"><default display="⇧" action="modifier:shift"/></key>
    <key obey-caps="true"><default display="z"/><shifted display="Z"/></key>
    <key obey-caps="true"><default display="x"/><shifted display="X"/></key>
    <key obey-caps="true"><default display="c"/><shifted display="C"/></key>
    <key obey-caps="true"><default display="v"/><shifted display="V"/></key>
    <key obey-caps="true"><default display="b"/><shifted display="B"/></key>
    <key obey-caps="true"><default display="n"/><shifted display="N"/></key>
    <key obey-caps="true"><default display="m"/><shifted display="M"/></key>
    <key><default display=","/><shifted display="&lt;"/></key>
    <key><default display="."/><shifted display="&gt;"/></key>
    <key><default display="/"/><shifted display="?"/></key>
    <key><default display="`"/><shifted display="~"/></key>
    <key fill="true"><default display="↑" action="xkeysym:Up"/></key>
  </row>

  <row>
    <key fill="true"><default display="Ctrl" action="modifier:ctrl"/></key>
    <key fill="true"><default display="Alt" action="modifier:alt"/></key>
    <key width="6000" fill="true"><default display="Space" action="space"/></key>
    <key fill="true"><default display="Del" action="delete"/></key>
    <key><default display="←" action="xkeysym:Left"/></key>
    <key><default display="↓" action="xkeysym:Down"/></key>
    <key><default display="→" action="xkeysym:Right"/></key>
  </row>

</layout>
</keyboard>
EOF

cat > "$R/home/tablet/.config/lxpanel/A1000F/config" <<'EOF'
[Command]
FileManager=pcmanfm %s
Logout=lxsession-logout
Terminal=lxterminal
EOF

cat > "$R/home/tablet/.config/lxpanel/A1000F/panels/panel" <<'EOF'
Global {
    edge=bottom
    allign=left
    margin=0
    widthtype=percent
    width=100
    height=36
    transparent=0
    tintcolor=#000000
    alpha=0
    setdocktype=1
    setpartialstrut=1
    usefontcolor=1
    fontcolor=#1a1a1a
    fontsize=11
    background=0
    iconsize=28
}
Plugin {
    type=menu
    Config {
        image=/usr/share/pixmaps/debian-logo.png
        system {
        }
        separator {
        }
        item {
            command=run
        }
        separator {
        }
        item {
            image=gnome-logout
            command=logout
        }
    }
}
Plugin {
    type=launchbar
    Config {
        Button {
            id=lxterminal.desktop
        }
        Button {
            id=pcmanfm.desktop
        }
        Button {
            id=org.gnome.Epiphany.desktop
        }
        Button {
            id=a1000f-osk.desktop
        }
        Button {
            id=a1000f-bright-down.desktop
        }
        Button {
            id=a1000f-bright-up.desktop
        }
        Button {
            id=a1000f-rotate.desktop
        }
    }
}
Plugin {
    type=taskbar
    expand=1
    Config {
        tooltips=1
        IconsOnly=0
        ShowAllDesks=0
        UseMouseWheel=1
        UseUrgencyHint=1
        FlatButton=0
        MaxTaskWidth=150
        spacing=2
    }
}
Plugin {
    type=xkb
    Config {
        DisplayType=0
        PerWinLayout=0
        NoResetOpt=1
        KeepSysLayouts=1
        Model=pc105
        LayoutsList=us,ua
        VariantsList=,
        ToggleOpt=grp:alt_shift_toggle
        FlagSize=2
    }
}
Plugin {
    type=tray
    Config {
    }
}
Plugin {
    type=batt
    Config {
        HideIfNoBattery=0
        AlarmCommand=notify-send "Low battery"
        AlarmTime=10
        BackgroundColor=black
        BorderWidth=1
        ChargingColor1=#28f200
        ChargingColor2=#22cc00
        DischargingColor1=#ffee00
        DischargingColor2=#d9ca00
        Size=10
        ShowExtendedInformation=1
        BatteryNumber=0
    }
}
Plugin {
    type=dclock
    Config {
        ClockFmt=%H:%M
        TooltipFmt=%A %Y-%m-%d
        BoldFont=1
        IconOnly=0
        CenterText=1
    }
}
Plugin {
    type=launchbar
    Config {
        Button {
            id=a1000f-logout.desktop
        }
    }
}
EOF

# Copy stock openbox rc.xml and add Volume key bindings + nicer font sizes
if [ -f "$R/etc/xdg/openbox/rc.xml" ]; then
    cp "$R/etc/xdg/openbox/rc.xml" "$R/home/tablet/.config/openbox/rc.xml"
    python3 - "$R/home/tablet/.config/openbox/rc.xml" <<'PY'
import sys
p = sys.argv[1]
s = open(p, "r").read()
keys = """    <keybind key="XF86AudioRaiseVolume">
      <action name="Execute"><command>amixer -c 0 sset Master 5%+</command></action>
    </keybind>
    <keybind key="XF86AudioLowerVolume">
      <action name="Execute"><command>amixer -c 0 sset Master 5%-</command></action>
    </keybind>
"""
if "XF86AudioRaiseVolume" not in s and "</keyboard>" in s:
    s = s.replace("</keyboard>", keys + "  </keyboard>", 1)
osk_rule = """  <application title="Keyboard">
    <decor>no</decor>
    <position force="yes">
      <x>0</x>
      <y>314</y>
    </position>
    <size>
      <width>1024</width>
      <height>250</height>
    </size>
    <focus>no</focus>
    <layer>above</layer>
    <desktop>all</desktop>
    <skip_pager>yes</skip_pager>
    <skip_taskbar>yes</skip_taskbar>
  </application>
"""
if '<application title="Keyboard">' not in s and "</applications>" in s:
    s = s.replace("</applications>", osk_rule + "</applications>", 1)
s = s.replace("<titleLayout>NLIMC</titleLayout>", "<titleLayout>NLMC</titleLayout>")
open(p, "w").write(s)
PY
fi

cat > "$R/home/tablet/.config/pcmanfm/LXDE/desktop-items-0.conf" <<'EOF'
[*]
wallpaper_mode=color
desktop_bg=#263238
desktop_fg=#eceff1
desktop_shadow=#000000
desktop_font=DejaVu Sans 11
show_wm_menu=0
sort=name;ascending;
show_documents=0
show_trash=0
show_mounts=1
EOF

cat > "$R/home/tablet/.config/volumeicon/volumeicon" <<'EOF'
[StatusIcon]
stepsize=5
onclick=lxterminal -e alsamixer
use_horizontal_slider=false
show_sound_level=true

[Alsa]
card=default
channel=Master
EOF

cat > "$R/home/tablet/.gtkrc-2.0" <<'EOF'
gtk-font-name="DejaVu Sans 11"
gtk-icon-theme-name="nuoveXT2"
EOF

cat > "$R/home/tablet/.config/gtk-3.0/settings.ini" <<'EOF'
[Settings]
gtk-font-name=DejaVu Sans 11
EOF

cp "$R/usr/local/share/applications/a1000f-osk.desktop" "$R/home/tablet/Desktop/"
cp "$R/usr/local/share/applications/a1000f-recovery.desktop" "$R/home/tablet/Desktop/"
chmod +x "$R/home/tablet/Desktop/"*.desktop

chroot "$R" chown -R tablet:tablet /home/tablet

# Unmount before packing ext4
umount -lf "$R/dev/pts" || true
umount -lf "$R/dev" || true
umount -lf "$R/sys" || true
umount -lf "$R/proc" || true
rm -f "$R/usr/bin/qemu-arm-static"

echo "=== [7/7] Packing ext4 image ==="
USED_MB=$(du -sm "$R" | awk '{print $1}')
SIZE_MB=$(( ((USED_MB + 450 + 31) / 32) * 32 ))
echo "Rootfs used: ${USED_MB} MiB -> image size: ${SIZE_MB} MiB"

rm -f "$OUT"
mkfs.ext4 -L debian-a1000f -O ^metadata_csum_seed -d "$R" "$OUT" "${SIZE_MB}M"
e2fsck -fn "$OUT"
ls -lh "$OUT"
echo "ROOTFS_BUILD_OK"
