#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

echo "=== [1/5] Enable deb-src & armhf ==="
if [ -f /etc/apt/sources.list.d/debian.sources ]; then
    sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/debian.sources
else
    sed -i 's/^deb /deb-src /p' /etc/apt/sources.list
fi
dpkg --add-architecture armhf
apt-get update

echo "=== [2/5] Install cross build tools & xorg-server build-deps ==="
apt-get install -y --no-install-recommends \
    ca-certificates build-essential crossbuild-essential-armhf \
    pkg-config autoconf automake libtool xutils-dev dpkg-dev python3
apt-get build-dep -y -a armhf xorg-server

echo "=== [3/5] Fetch & patch Debian xorg-server source ==="
mkdir -p /build && cd /build
apt-get source xorg-server
SRCDIR=$(find /build -maxdepth 1 -mindepth 1 -type d -name 'xorg-server-*' | head -n 1)
echo "SRCDIR=$SRCDIR"
cd "$SRCDIR"

python3 - <<'PY'
import pathlib, sys

h_path = pathlib.Path("hw/xfree86/drivers/modesetting/drmmode_display.h")
c_path = pathlib.Path("hw/xfree86/drivers/modesetting/drmmode_display.c")
d_path = pathlib.Path("hw/xfree86/drivers/modesetting/driver.c")

# 1. drmmode_display.h: declare drmmode_crtc_get_fb_id
h = h_path.read_text()
decl = "Bool drmmode_crtc_get_fb_id(xf86CrtcPtr crtc, uint32_t *fb_id, int *x, int *y);\n"
if "drmmode_crtc_get_fb_id" not in h:
    marker = "extern void drmmode_adjust_frame("
    if marker in h:
        h = h.replace(marker, decl + marker, 1)
    else:
        marker = "extern Bool drmmode_pre_init("
        assert marker in h, "Could not find insertion marker in drmmode_display.h"
        h = h.replace(marker, decl + marker, 1)
    h_path.write_text(h)
    print("Patched drmmode_display.h")

# 2. drmmode_display.c: un-static drmmode_crtc_get_fb_id
c = c_path.read_text()
old_fn = "static Bool\ndrmmode_crtc_get_fb_id(xf86CrtcPtr crtc, uint32_t *fb_id, int *x, int *y)"
new_fn = "Bool\ndrmmode_crtc_get_fb_id(xf86CrtcPtr crtc, uint32_t *fb_id, int *x, int *y)"
assert old_fn in c, "Could not find static drmmode_crtc_get_fb_id in drmmode_display.c"
c = c.replace(old_fn, new_fn, 1)
c_path.write_text(c)
print("Patched drmmode_display.c")

# 3. driver.c: rotate_clip + updated dispatch_dirty_region + dispatch_dirty + dispatch_dirty_pixmap
d = d_path.read_text()
start_marker = "static int\ndispatch_dirty_region(ScrnInfoPtr scrn,"
end_marker = "static void\ndispatch_secondary_dirty(ScreenPtr pScreen)"
si = d.find(start_marker)
ei = d.find(end_marker)
assert si != -1 and ei != -1 and si < ei, f"Markers not found in driver.c: si={si} ei={ei}"

replacement = """static int
rotate_clip(PixmapPtr pixmap, xf86CrtcPtr crtc, BoxPtr rect, drmModeClip *clip,
            Rotation rotation, int x, int y)
{
    Rotation rot = rotation & 0xf;
    int w, h;
    int x1, y1, x2, y2;
    int pw = pixmap->drawable.width;
    int ph = pixmap->drawable.height;

    if (rot == RR_Rotate_90 || rot == RR_Rotate_270) {
        w = ph;
        h = pw;
    } else {
        w = pw;
        h = ph;
    }

    if (rect->x2 <= crtc->x || rect->x1 >= crtc->x + w ||
        rect->y2 <= crtc->y || rect->y1 >= crtc->y + h)
        return -1;

    x1 = max(rect->x1 - crtc->x, 0) + x;
    y1 = max(rect->y1 - crtc->y, 0) + y;
    x2 = min(rect->x2 - crtc->x, w) + x;
    y2 = min(rect->y2 - crtc->y, h) + y;

    if (rot == RR_Rotate_90) {
        clip->x1 = y1;
        clip->y1 = w - x2;
        clip->x2 = y2;
        clip->y2 = w - x1;
    } else if (rot == RR_Rotate_180) {
        clip->x1 = w - x2;
        clip->y1 = h - y2;
        clip->x2 = w - x1;
        clip->y2 = h - y1;
    } else if (rot == RR_Rotate_270) {
        clip->x1 = h - y2;
        clip->y1 = x1;
        clip->x2 = h - y1;
        clip->y2 = x2;
    } else {
        clip->x1 = x1;
        clip->y1 = y1;
        clip->x2 = x2;
        clip->y2 = y2;
    }

    if (clip->x1 < 0) clip->x1 = 0;
    if (clip->y1 < 0) clip->y1 = 0;
    if (clip->x2 > pw) clip->x2 = pw;
    if (clip->y2 > ph) clip->y2 = ph;
    if (clip->x1 >= clip->x2 || clip->y1 >= clip->y2)
        return -1;

    return 0;
}

static int
dispatch_dirty_region(ScrnInfoPtr scrn, xf86CrtcPtr crtc,
                      PixmapPtr pixmap, DamagePtr damage,
                      int fb_id, int x, int y)
{
    modesettingPtr ms = modesettingPTR(scrn);
    RegionPtr dirty = DamageRegion(damage);
    unsigned num_cliprects = REGION_NUM_RECTS(dirty);
    int ret = 0;

    if (num_cliprects) {
        drmModeClip *clip = xallocarray(num_cliprects, sizeof(drmModeClip));
        BoxPtr rect = REGION_RECTS(dirty);
        unsigned i, c = 0;

        if (!clip)
            return -ENOMEM;

        for (i = 0; i < num_cliprects; i++, rect++) {
            if (crtc) {
                if (rotate_clip(pixmap, crtc, rect, &clip[c], crtc->rotation, x, y) < 0)
                    continue;
            } else {
                clip[c].x1 = rect->x1;
                clip[c].y1 = rect->y1;
                clip[c].x2 = rect->x2;
                clip[c].y2 = rect->y2;
            }
            c++;
        }

        if (c) {
            ret = drmModeDirtyFB(ms->fd, fb_id, clip, c);
            if (ret == -EINVAL)
                ret = drmModeDirtyFB(ms->fd, fb_id, NULL, 0);
        }

        free(clip);
    }
    return ret;
}

static void
dispatch_dirty(ScreenPtr pScreen)
{
    ScrnInfoPtr scrn = xf86ScreenToScrn(pScreen);
    xf86CrtcConfigPtr xf86_config = XF86_CRTC_CONFIG_PTR(scrn);
    modesettingPtr ms = modesettingPTR(scrn);
    PixmapPtr pixmap = pScreen->GetScreenPixmap(pScreen);
    uint32_t fb_id;
    int ret = 0, c, x, y;

    if (!ms->damage)
        return;

    for (c = 0; c < xf86_config->num_crtc; c++) {
        xf86CrtcPtr crtc = xf86_config->crtc[c];
        drmmode_crtc_private_ptr drmmode_crtc;
        PixmapPtr pmap;

        if (!crtc || !crtc->enabled)
            continue;
        drmmode_crtc = crtc->driver_private;
        if (!drmmode_crtc)
            continue;

        if (!drmmode_crtc_get_fb_id(crtc, &fb_id, &x, &y) || !fb_id)
            continue;

        pmap = crtc->rotatedPixmap ? crtc->rotatedPixmap : pixmap;
        ret = dispatch_dirty_region(scrn, crtc, pmap, ms->damage, fb_id, x, y);
        if (ret == -ENOSYS) {
            ms->dirty_enabled = FALSE;
            DamageUnregister(ms->damage);
            DamageDestroy(ms->damage);
            ms->damage = NULL;
            xf86DrvMsg(scrn->scrnIndex, X_INFO,
                       "Disabling kernel dirty updates, not required.\\n");
            return;
        }
    }

    if (ms->damage)
        DamageEmpty(ms->damage);
}

static void
dispatch_dirty_pixmap(ScrnInfoPtr scrn, xf86CrtcPtr crtc, PixmapPtr ppix)
{
    modesettingPtr ms = modesettingPTR(scrn);
    msPixmapPrivPtr ppriv = msGetPixmapPriv(&ms->drmmode, ppix);
    DamagePtr damage = ppriv->secondary_damage;
    int fb_id = ppriv->fb_id;

    dispatch_dirty_region(scrn, crtc, ppix, damage, fb_id, 0, 0);
    DamageEmpty(damage);
}

"""

d = d[:si] + replacement + d[ei:]
assert "dispatch_dirty_region(scrn, pixmap" not in d, "Unexpected leftover dispatch_dirty_region call"
d_path.write_text(d)
print("Patched driver.c")
PY

echo "=== [4/5] Configure & build modesetting_drv.so (armhf) ==="
echo "--- debian/rules.flags ---"
cat debian/rules.flags
echo "--- end ---"

autoreconf -fi
mkdir -p build-armhf && cd build-armhf
PKG_CONFIG_LIBDIR=/usr/lib/arm-linux-gnueabihf/pkgconfig:/usr/share/pkgconfig \
PKG_CONFIG=pkg-config \
../configure \
    --host=arm-linux-gnueabihf \
    --prefix=/usr \
    --sysconfdir=/etc \
    --localstatedir=/var \
    --libdir=/usr/lib/arm-linux-gnueabihf \
    --with-module-dir=/usr/lib/xorg/modules \
    --with-default-xkb-rules=evdev \
    --with-xkb-path=/usr/share/X11/xkb \
    --with-xkb-output=/var/lib/xkb \
    --enable-xorg \
    --enable-glamor \
    --enable-dri \
    --enable-dri2 \
    --enable-dri3 \
    --enable-present \
    --enable-config-udev \
    --enable-systemd-logind \
    --disable-config-hal \
    --disable-systemd-daemon \
    --disable-xnest \
    --disable-xvfb \
    --disable-xwayland \
    --disable-xephyr \
    --disable-dmx \
    --disable-kdrive \
    --disable-docs \
    --disable-devel-docs \
    --disable-unit-tests \
    --disable-static \
    --with-sha1=libmd \
    CFLAGS="-O2"

NCPU=$(nproc)
make -C include -j"$NCPU"
make -C hw/xfree86/drivers/modesetting -j"$NCPU"

echo "=== [5/5] Strip & inspect modesetting_drv.so ==="
SO="hw/xfree86/drivers/modesetting/.libs/modesetting_drv.so"
ls -lh "$SO"
arm-linux-gnueabihf-strip --strip-unneeded "$SO"
ls -lh "$SO"
arm-linux-gnueabihf-readelf -h "$SO" | grep -E "Class|Data|Machine|Type"
arm-linux-gnueabihf-readelf -d "$SO" | grep NEEDED
cp "$SO" /out/modesetting_drv.so
chmod 0644 /out/modesetting_drv.so
echo "BUILD_MODESETTING_OK"
