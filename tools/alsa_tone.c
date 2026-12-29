/*
 * Minimal freestanding ARM EABI ALSA tone generator (zero libc dependency).
 * Plays a 1.5s two-tone chime (440 Hz -> 660 Hz) at 44100 Hz stereo S16_LE.
 */
#include <linux/types.h>
#include <sound/asound.h>

#define O_RDWR		2
#define SYS_exit	1
#define SYS_write	4
#define SYS_open	5
#define SYS_close	6
#define SYS_ioctl	54
#define SYS_clock_gettime 263
#define CLOCK_MONOTONIC	1

static inline long sys1(long nr, long a0)
{
	register long r7 __asm__("r7") = nr;
	register long r0 __asm__("r0") = a0;

	__asm__ volatile("svc #0" : "+r"(r0) : "r"(r7) : "memory");
	return r0;
}

static inline long sys2(long nr, long a0, long a1)
{
	register long r7 __asm__("r7") = nr;
	register long r0 __asm__("r0") = a0;
	register long r1 __asm__("r1") = a1;

	__asm__ volatile("svc #0" : "+r"(r0) : "r"(r7), "r"(r1) : "memory");
	return r0;
}

static inline long sys3(long nr, long a0, long a1, long a2)
{
	register long r7 __asm__("r7") = nr;
	register long r0 __asm__("r0") = a0;
	register long r1 __asm__("r1") = a1;
	register long r2 __asm__("r2") = a2;

	__asm__ volatile("svc #0" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2) : "memory");
	return r0;
}

struct ts32 {
	long tv_sec;
	long tv_nsec;
};

void *memset(void *s, int c, unsigned int n)
{
	unsigned char *p = s;

	while (n--)
		*p++ = (unsigned char)c;
	return s;
}

static void put_str(const char *s)
{
	unsigned int n = 0;

	while (s[n])
		n++;
	sys3(SYS_write, 1, (long)s, n);
}

static void put_int(long v)
{
	char b[16];
	int i = 0;

	if (v < 0) {
		put_str("-");
		v = -v;
	}
	if (v == 0) {
		put_str("0");
		return;
	}
	while (v > 0) {
		b[i++] = '0' + (v % 10);
		v /= 10;
	}
	while (i-- > 0)
		sys3(SYS_write, 1, (long)&b[i], 1);
}

static void set_mask(struct snd_pcm_hw_params *p, int var, unsigned int val)
{
	struct snd_mask *m = &p->masks[var - SNDRV_PCM_HW_PARAM_FIRST_MASK];

	memset(m, 0, sizeof(*m));
	m->bits[val / 32] = 1U << (val % 32);
}

static void set_interval(struct snd_pcm_hw_params *p, int var,
			 unsigned int min, unsigned int max)
{
	struct snd_interval *iv = &p->intervals[var - SNDRV_PCM_HW_PARAM_FIRST_INTERVAL];

	memset(iv, 0, sizeof(*iv));
	iv->min = min;
	iv->max = max;
	iv->integer = 1;
}

static void set_interval_any(struct snd_pcm_hw_params *p, int var)
{
	struct snd_interval *iv = &p->intervals[var - SNDRV_PCM_HW_PARAM_FIRST_INTERVAL];

	memset(iv, 0, sizeof(*iv));
	iv->min = 0;
	iv->max = ~0U;
}

/* 64-entry sine LUT scaled to amplitude 12000 */
static const short sin_lut[64] = {
	    0,  1176,  2341,  3484,  4592,  5657,  6667,  7612,
	 8485,  9276,  9978, 10583, 11087, 11483, 11769, 11942,
	12000, 11942, 11769, 11483, 11087, 10583,  9978,  9276,
	 8485,  7612,  6667,  5657,  4592,  3484,  2341,  1176,
	    0, -1176, -2341, -3484, -4592, -5657, -6667, -7612,
	-8485, -9276, -9978,-10583,-11087,-11483,-11769,-11942,
       -12000,-11942,-11769,-11483,-11087,-10583, -9978, -9276,
	-8485, -7612, -6667, -5657, -4592, -3484, -2341, -1176,
};

static struct snd_pcm_hw_params g_hw;
static struct snd_pcm_sw_params g_sw;
static short g_buf[1024 * 2];

void _start(void)
{
	const unsigned int rate = 44100;
	const unsigned int period = 1024;
	const unsigned int total = (rate * 3) / 2;
	unsigned int written = 0, phase = 0, i;
	struct ts32 t0, t1;
	long fd, ret, ms;

	fd = sys3(SYS_open, (long)"/dev/snd/pcmC0D0p", O_RDWR, 0);
	if (fd < 0) {
		put_str("OPEN_ERR=");
		put_int(fd);
		put_str("\n");
		sys1(SYS_exit, 1);
	}

	memset(&g_hw, 0, sizeof(g_hw));
	for (i = SNDRV_PCM_HW_PARAM_FIRST_MASK; i <= SNDRV_PCM_HW_PARAM_LAST_MASK; i++)
		memset(g_hw.masks[i - SNDRV_PCM_HW_PARAM_FIRST_MASK].bits, 0xff,
		       sizeof(g_hw.masks[0].bits));
	for (i = SNDRV_PCM_HW_PARAM_FIRST_INTERVAL; i <= SNDRV_PCM_HW_PARAM_LAST_INTERVAL; i++)
		set_interval_any(&g_hw, i);

	g_hw.rmask = ~0U;
	g_hw.info = ~0U;
	set_mask(&g_hw, SNDRV_PCM_HW_PARAM_ACCESS, SNDRV_PCM_ACCESS_RW_INTERLEAVED);
	set_mask(&g_hw, SNDRV_PCM_HW_PARAM_FORMAT, SNDRV_PCM_FORMAT_S16_LE);
	set_interval(&g_hw, SNDRV_PCM_HW_PARAM_CHANNELS, 2, 2);
	set_interval(&g_hw, SNDRV_PCM_HW_PARAM_RATE, rate, rate);
	set_interval(&g_hw, SNDRV_PCM_HW_PARAM_PERIOD_SIZE, period, period);
	set_interval(&g_hw, SNDRV_PCM_HW_PARAM_PERIODS, 4, 4);

	ret = sys3(SYS_ioctl, fd, SNDRV_PCM_IOCTL_HW_PARAMS, (long)&g_hw);
	if (ret < 0) {
		put_str("HW_ERR=");
		put_int(ret);
		put_str("\n");
		sys1(SYS_exit, 2);
	}

	memset(&g_sw, 0, sizeof(g_sw));
	g_sw.tstamp_mode = SNDRV_PCM_TSTAMP_NONE;
	g_sw.period_step = 1;
	g_sw.avail_min = period;
	g_sw.start_threshold = period * 2;
	g_sw.stop_threshold = period * 4;
	g_sw.boundary = period * 4;
	ret = sys3(SYS_ioctl, fd, SNDRV_PCM_IOCTL_SW_PARAMS, (long)&g_sw);
	if (ret < 0) {
		put_str("SW_ERR=");
		put_int(ret);
		put_str("\n");
		sys1(SYS_exit, 3);
	}

	ret = sys3(SYS_ioctl, fd, SNDRV_PCM_IOCTL_PREPARE, 0);
	if (ret < 0) {
		put_str("PREP_ERR=");
		put_int(ret);
		put_str("\n");
		sys1(SYS_exit, 4);
	}

	sys2(SYS_clock_gettime, CLOCK_MONOTONIC, (long)&t0);
	while (written < total) {
		unsigned int n = total - written;
		struct snd_xferi x;

		if (n > period)
			n = period;

		for (i = 0; i < n; i++) {
			unsigned int frame = written + i;
			/* 440 Hz first half, 660 Hz second half (Q16 LUT index) */
			unsigned int step = (frame < total / 2) ? 41845U : 62768U;
			short s = sin_lut[(phase >> 16) & 63];

			/* simple fade in/out to avoid clicks */
			if (frame < 512)
				s = (short)(((int)s * (int)frame) >> 9);
			else if (frame + 1024 > total)
				s = (short)(((int)s * (int)(total - frame)) >> 10);

			g_buf[2 * i] = s;
			g_buf[2 * i + 1] = s;
			phase += step;
		}

		x.buf = g_buf;
		x.frames = n;
		x.result = 0;
		ret = sys3(SYS_ioctl, fd, SNDRV_PCM_IOCTL_WRITEI_FRAMES, (long)&x);
		if (ret < 0) {
			if (ret == -32) { /* -EPIPE */
				put_str("XRUN\n");
				sys3(SYS_ioctl, fd, SNDRV_PCM_IOCTL_PREPARE, 0);
				continue;
			}
			put_str("WR_ERR=");
			put_int(ret);
			put_str("\n");
			sys1(SYS_exit, 5);
		}
		written += (unsigned int)x.result;
	}

	ret = sys3(SYS_ioctl, fd, SNDRV_PCM_IOCTL_DRAIN, 0);
	if (ret < 0) {
		put_str("DRAIN_ERR=");
		put_int(ret);
		put_str("\n");
	}

	sys2(SYS_clock_gettime, CLOCK_MONOTONIC, (long)&t1);
	ms = (t1.tv_sec - t0.tv_sec) * 1000L + (t1.tv_nsec - t0.tv_nsec) / 1000000L;
	put_str("ALSA_TONE_OK frames=");
	put_int(written);
	put_str(" elapsed_ms=");
	put_int(ms);
	put_str("\n");
	sys1(SYS_close, fd);
	sys1(SYS_exit, 0);
}
