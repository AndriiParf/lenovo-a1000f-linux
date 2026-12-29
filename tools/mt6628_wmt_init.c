/*
 * Minimal freestanding ARM EABI utility to initialize MT6628 over /dev/ttyS2
 * using MTKSTP_UART_MAND_MODE (WMT channel 4) at 115200 8N1.
 */
#include <stdint.h>
#include <stddef.h>

#define SYS_read        3
#define SYS_write       4
#define SYS_close       6
#define SYS_ioctl       54
#define SYS_poll        168
#define SYS_exit_group  248
#define SYS_openat      322

#define AT_FDCWD        (-100)
#define O_RDONLY        0
#define O_RDWR          2
#define O_NOCTTY        0400

#define EINTR           4
#define EAGAIN          11

#define POLLIN          0x0001

#define TCGETS          0x5401
#define TCSETS          0x5402
#define TCFLSH          0x540B
#define TCIOFLUSH       2

#define NCCS            19
#define VTIME           5
#define VMIN            6

#define IGNBRK          0x001U
#define BRKINT          0x002U
#define PARMRK          0x008U
#define ISTRIP          0x020U
#define INLCR           0x040U
#define IGNCR           0x080U
#define ICRNL           0x100U
#define IXON            0x400U
#define OPOST           0x01U
#define ISIG            0x00001U
#define ICANON          0x00002U
#define ECHO            0x00008U
#define ECHONL          0x00040U
#define IEXTEN          0x08000U

#define CBAUD           0x0000100fU
#define CSIZE           0x00000030U
#define CS8             0x00000030U
#define CSTOPB          0x00000040U
#define CREAD           0x00000080U
#define PARENB          0x00000100U
#define CLOCAL          0x00000800U
#define B115200         0x00001002U
#define CRTSCTS         0x80000000U

#define WMT_TASK_INDX       4
#define PATCH_HDR_SIZE      28
#define PATCH_FRAG_SIZE     1000
#define WMT_PATCH_FRAG_1ST  0x01
#define WMT_PATCH_FRAG_MID  0x02
#define WMT_PATCH_FRAG_LAST 0x03

#define GEN_HVR         0x80000000U
#define GEN_HCR         0x80000008U
#define RX_TIMEOUT_MS   3000
#define MAX_PATCH_SIZE  65536

struct k_termios {
	uint32_t c_iflag;
	uint32_t c_oflag;
	uint32_t c_cflag;
	uint32_t c_lflag;
	uint8_t  c_line;
	uint8_t  c_cc[NCCS];
};

struct k_pollfd {
	int32_t fd;
	int16_t events;
	int16_t revents;
};

static uint8_t patch_buf[MAX_PATCH_SIZE];

static inline long sc1(long n, long a0)
{
	register long r7 __asm__("r7") = n;
	register long r0 __asm__("r0") = a0;
	__asm__ volatile("svc 0" : "+r"(r0) : "r"(r7) : "memory");
	return r0;
}

static inline long sc3(long n, long a0, long a1, long a2)
{
	register long r7 __asm__("r7") = n;
	register long r0 __asm__("r0") = a0;
	register long r1 __asm__("r1") = a1;
	register long r2 __asm__("r2") = a2;
	__asm__ volatile("svc 0" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2) : "memory");
	return r0;
}

static inline long sc4(long n, long a0, long a1, long a2, long a3)
{
	register long r7 __asm__("r7") = n;
	register long r0 __asm__("r0") = a0;
	register long r1 __asm__("r1") = a1;
	register long r2 __asm__("r2") = a2;
	register long r3 __asm__("r3") = a3;
	__asm__ volatile("svc 0" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2), "r"(r3) : "memory");
	return r0;
}

void *memcpy(void *dst, const void *src, size_t n)
{
	uint8_t *d = dst;
	const uint8_t *s = src;
	while (n--)
		*d++ = *s++;
	return dst;
}

int memcmp(const void *a, const void *b, size_t n)
{
	const uint8_t *x = a, *y = b;
	while (n--) {
		if (*x != *y)
			return (int)*x - (int)*y;
		x++;
		y++;
	}
	return 0;
}

static size_t cstrlen(const char *s)
{
	size_t n = 0;
	while (s[n])
		n++;
	return n;
}

static void puts_fd(int fd, const char *s)
{
	size_t len = cstrlen(s);
	size_t off = 0;
	while (off < len) {
		long r = sc3(SYS_write, fd, (long)(s + off), (long)(len - off));
		if (r <= 0)
			break;
		off += (size_t)r;
	}
}

static void put_hex(int fd, uint32_t v, int digits)
{
	static const char hex[] = "0123456789abcdef";
	char buf[8];
	int i;
	for (i = digits - 1; i >= 0; i--) {
		buf[i] = hex[v & 0xf];
		v >>= 4;
	}
	sc3(SYS_write, fd, (long)buf, digits);
}

static void put_dec(int fd, uint32_t v)
{
	char buf[12];
	int n = 0;
	if (v == 0) {
		sc3(SYS_write, fd, (long)"0", 1);
		return;
	}
	while (v > 0) {
		buf[n++] = (char)('0' + (v % 10));
		v /= 10;
	}
	while (n > 0) {
		n--;
		sc3(SYS_write, fd, (long)&buf[n], 1);
	}
}

static int write_all(int fd, const uint8_t *buf, size_t len)
{
	size_t off = 0;
	while (off < len) {
		long r = sc3(SYS_write, fd, (long)(buf + off), (long)(len - off));
		if (r < 0) {
			if (r == -EINTR)
				continue;
			return (int)r;
		}
		off += (size_t)r;
	}
	return 0;
}

static int read_exact(int fd, uint8_t *buf, size_t len, int timeout_ms)
{
	size_t off = 0;
	while (off < len) {
		struct k_pollfd pfd = { .fd = fd, .events = POLLIN, .revents = 0 };
		long pr = sc3(SYS_poll, (long)&pfd, 1, timeout_ms);
		if (pr < 0) {
			if (pr == -EINTR)
				continue;
			return (int)pr;
		}
		if (pr == 0)
			return -110; /* ETIMEDOUT */

		long r = sc3(SYS_read, fd, (long)(buf + off), (long)(len - off));
		if (r < 0) {
			if (r == -EINTR || r == -EAGAIN)
				continue;
			return (int)r;
		}
		if (r == 0)
			return -5; /* EIO */
		off += (size_t)r;
	}
	return 0;
}

static int stp_send_wmt(int fd, const uint8_t *payload, size_t len)
{
	uint8_t hdr[4];
	static const uint8_t tail[2] = { 0x00, 0x00 };
	int ret;

	hdr[0] = 0x80;
	hdr[1] = (uint8_t)((WMT_TASK_INDX << 4) | ((len >> 8) & 0x0f));
	hdr[2] = (uint8_t)(len & 0xff);
	hdr[3] = 0x00;

	ret = write_all(fd, hdr, sizeof(hdr));
	if (ret)
		return ret;
	ret = write_all(fd, payload, len);
	if (ret)
		return ret;
	return write_all(fd, tail, sizeof(tail));
}

static int stp_recv_wmt(int fd, uint8_t *buf, size_t max_len, size_t *out_len)
{
	uint8_t b, hdr[3], tail[2];
	size_t rx_len;
	int ret;

	for (;;) {
		ret = read_exact(fd, &b, 1, RX_TIMEOUT_MS);
		if (ret)
			return ret;
		if (b != 0x80)
			continue;

		ret = read_exact(fd, hdr, 3, RX_TIMEOUT_MS);
		if (ret)
			return ret;
		if ((hdr[0] >> 4) != WMT_TASK_INDX)
			continue;

		rx_len = (((size_t)hdr[0] & 0x0f) << 8) | hdr[1];
		if (rx_len > max_len)
			return -90; /* EMSGSIZE */

		ret = read_exact(fd, buf, rx_len, RX_TIMEOUT_MS);
		if (ret)
			return ret;
		ret = read_exact(fd, tail, 2, RX_TIMEOUT_MS);
		if (ret)
			return ret;
		*out_len = rx_len;
		return 0;
	}
}

static void dump_evt_err(const char *name, const uint8_t *rx, size_t rx_len)
{
	size_t i;
	puts_fd(2, "wmt: ");
	puts_fd(2, name);
	puts_fd(2, " bad evt len=");
	put_dec(2, (uint32_t)rx_len);
	puts_fd(2, ":");
	for (i = 0; i < rx_len; i++) {
		puts_fd(2, " ");
		put_hex(2, rx[i], 2);
	}
	puts_fd(2, "\n");
}

static int wmt_cmd_expect(int fd, const char *name,
			  const uint8_t *cmd, size_t cmd_len,
			  const uint8_t *exp, size_t exp_len)
{
	uint8_t rx[64];
	size_t rx_len = 0;
	int ret;

	ret = stp_send_wmt(fd, cmd, cmd_len);
	if (ret)
		return ret;
	ret = stp_recv_wmt(fd, rx, sizeof(rx), &rx_len);
	if (ret)
		return ret;
	if (rx_len != exp_len || memcmp(rx, exp, exp_len) != 0) {
		dump_evt_err(name, rx, rx_len);
		return -71; /* EPROTO */
	}
	return 0;
}

static int wmt_reg_read(int fd, uint32_t addr, uint32_t mask, uint32_t *val)
{
	uint8_t cmd[20] = {
		0x01, 0x08, 0x10, 0x00,
		0x02, 0x01, 0x00, 0x01,
		0, 0, 0, 0,
		0, 0, 0, 0,
		0, 0, 0, 0,
	};
	uint8_t rx[64];
	size_t rx_len = 0;
	uint32_t rx_addr, rx_val;
	int ret;

	cmd[8]  = (uint8_t)(addr & 0xff);
	cmd[9]  = (uint8_t)((addr >> 8) & 0xff);
	cmd[10] = (uint8_t)((addr >> 16) & 0xff);
	cmd[11] = (uint8_t)((addr >> 24) & 0xff);

	cmd[16] = (uint8_t)(mask & 0xff);
	cmd[17] = (uint8_t)((mask >> 8) & 0xff);
	cmd[18] = (uint8_t)((mask >> 16) & 0xff);
	cmd[19] = (uint8_t)((mask >> 24) & 0xff);

	ret = stp_send_wmt(fd, cmd, sizeof(cmd));
	if (ret)
		return ret;
	ret = stp_recv_wmt(fd, rx, sizeof(rx), &rx_len);
	if (ret)
		return ret;
	if (rx_len != 16 || rx[0] != 0x02 || rx[1] != 0x08 || rx[4] != 0x00) {
		dump_evt_err("REG_READ", rx, rx_len);
		return -71;
	}
	rx_addr = (uint32_t)rx[8] | ((uint32_t)rx[9] << 8) |
		  ((uint32_t)rx[10] << 16) | ((uint32_t)rx[11] << 24);
	rx_val = (uint32_t)rx[12] | ((uint32_t)rx[13] << 8) |
		 ((uint32_t)rx[14] << 16) | ((uint32_t)rx[15] << 24);
	if (rx_addr != addr)
		return -71;
	*val = rx_val;
	return 0;
}

static long load_file(const char *path, uint8_t *buf, size_t max_len)
{
	long fd = sc4(SYS_openat, AT_FDCWD, (long)path, O_RDONLY, 0);
	size_t total = 0;

	if (fd < 0)
		return fd;
	while (total < max_len) {
		long r = sc3(SYS_read, fd, (long)(buf + total), (long)(max_len - total));
		if (r < 0) {
			if (r == -EINTR)
				continue;
			sc1(SYS_close, fd);
			return r;
		}
		if (r == 0)
			break;
		total += (size_t)r;
	}
	sc1(SYS_close, fd);
	return (long)total;
}

static void build_path(char *out, size_t max_len, const char *dir, const char *name)
{
	size_t dl = cstrlen(dir);
	size_t nl = cstrlen(name);
	if (dl + 1 + nl + 1 > max_len) {
		out[0] = '\0';
		return;
	}
	memcpy(out, dir, dl);
	out[dl] = '/';
	memcpy(out + dl + 1, name, nl);
	out[dl + 1 + nl] = '\0';
}

static int download_patch(int fd, const char *path)
{
	static const uint8_t patch_evt[] = { 0x02, 0x01, 0x01, 0x00, 0x00 };
	uint8_t pkt[5 + PATCH_FRAG_SIZE];
	long file_size;
	size_t body_size, off = 0;
	uint32_t frag_num, frag_seq = 0;
	char dt[16];
	char plat[5];
	int ret = 0;

	file_size = load_file(path, patch_buf, sizeof(patch_buf));
	if (file_size <= PATCH_HDR_SIZE) {
		puts_fd(2, "wmt: failed to read patch ");
		puts_fd(2, path);
		puts_fd(2, "\n");
		return -2;
	}

	memcpy(dt, patch_buf, 15);
	dt[15] = '\0';
	memcpy(plat, patch_buf + 16, 4);
	plat[4] = '\0';

	puts_fd(1, "wmt: patch=");
	puts_fd(1, path);
	puts_fd(1, " size=");
	put_dec(1, (uint32_t)file_size);
	puts_fd(1, " date=");
	puts_fd(1, dt);
	puts_fd(1, " plat=");
	puts_fd(1, plat);
	puts_fd(1, " hw=0x");
	put_hex(1, patch_buf[20], 2);
	put_hex(1, patch_buf[21], 2);
	puts_fd(1, " sw=0x");
	put_hex(1, patch_buf[22], 2);
	put_hex(1, patch_buf[23], 2);
	puts_fd(1, "\n");

	body_size = (size_t)file_size - PATCH_HDR_SIZE;
	frag_num = (uint32_t)((body_size + PATCH_FRAG_SIZE - 1) / PATCH_FRAG_SIZE);

	while (frag_seq < frag_num) {
		size_t chunk = body_size - off;
		uint16_t cmd_len;
		uint8_t flag;

		if (chunk > PATCH_FRAG_SIZE)
			chunk = PATCH_FRAG_SIZE;
		if (frag_seq == frag_num - 1)
			flag = WMT_PATCH_FRAG_LAST;
		else if (frag_seq == 0)
			flag = WMT_PATCH_FRAG_1ST;
		else
			flag = WMT_PATCH_FRAG_MID;

		cmd_len = (uint16_t)(1 + chunk);
		pkt[0] = 0x01;
		pkt[1] = 0x01;
		pkt[2] = (uint8_t)(cmd_len & 0xff);
		pkt[3] = (uint8_t)((cmd_len >> 8) & 0xff);
		pkt[4] = flag;
		memcpy(pkt + 5, patch_buf + PATCH_HDR_SIZE + off, chunk);

		ret = wmt_cmd_expect(fd, "WMT_PATCH", pkt, 5 + chunk,
				     patch_evt, sizeof(patch_evt));
		if (ret) {
			puts_fd(2, "wmt: patch chunk failed ");
			put_dec(2, frag_seq + 1);
			puts_fd(2, "/");
			put_dec(2, frag_num);
			puts_fd(2, " err=");
			put_dec(2, (uint32_t)(-ret));
			puts_fd(2, "\n");
			return ret;
		}
		off += chunk;
		frag_seq++;
	}

	puts_fd(1, "wmt: patch OK (");
	put_dec(1, frag_seq);
	puts_fd(1, "/");
	put_dec(1, frag_num);
	puts_fd(1, " chunks, ");
	put_dec(1, (uint32_t)body_size);
	puts_fd(1, " bytes)\n");
	return 0;
}

static int configure_uart(int fd)
{
	struct k_termios tio;
	long r;

	r = sc3(SYS_ioctl, fd, TCGETS, (long)&tio);
	if (r < 0)
		return (int)r;

	tio.c_iflag &= ~(IGNBRK | BRKINT | PARMRK | ISTRIP | INLCR | IGNCR | ICRNL | IXON);
	tio.c_oflag &= ~OPOST;
	tio.c_lflag &= ~(ECHO | ECHONL | ICANON | ISIG | IEXTEN);
	tio.c_cflag &= ~(PARENB | CSTOPB | CSIZE | CRTSCTS | CBAUD);
	tio.c_cflag |= CS8 | CLOCAL | CREAD | B115200;
	tio.c_cc[VMIN] = 0;
	tio.c_cc[VTIME] = 0;

	r = sc3(SYS_ioctl, fd, TCSETS, (long)&tio);
	if (r < 0)
		return (int)r;
	sc3(SYS_ioctl, fd, TCFLSH, TCIOFLUSH);
	return 0;
}

int app_main(int argc, char **argv)
{
	static const uint8_t reset_cmd[] = { 0x01, 0x07, 0x01, 0x00, 0x04 };
	static const uint8_t reset_evt[] = { 0x02, 0x07, 0x01, 0x00, 0x00 };
	static const uint8_t coex_cmd[]  = { 0x01, 0x10, 0x02, 0x00, 0x01, 0x01 };
	static const uint8_t coex_evt[]  = { 0x02, 0x10, 0x01, 0x00, 0x00 };

	const char *dev = argc > 1 ? argv[1] : "/dev/ttyS2";
	const char *fw_dir = argc > 2 ? argv[2] : "/lib/firmware";
	char patch_path[256];
	uint32_t chip_id = 0, hw_ver = 0;
	long fd;
	int ret;

	fd = sc4(SYS_openat, AT_FDCWD, (long)dev, O_RDWR | O_NOCTTY, 0);
	if (fd < 0) {
		puts_fd(2, "wmt: open failed\n");
		return 1;
	}

	ret = configure_uart((int)fd);
	if (ret) {
		puts_fd(2, "wmt: configure_uart failed\n");
		sc1(SYS_close, fd);
		return 1;
	}

	ret = wmt_reg_read((int)fd, GEN_HCR, 0x0000ffffU, &chip_id);
	if (ret) {
		puts_fd(2, "wmt: read GEN_HCR failed\n");
		sc1(SYS_close, fd);
		return 1;
	}
	puts_fd(1, "wmt: chip_id=0x");
	put_hex(1, chip_id, 4);
	puts_fd(1, "\n");
	if (chip_id != 0x6628U) {
		puts_fd(2, "wmt: unexpected chip_id\n");
		sc1(SYS_close, fd);
		return 1;
	}

	ret = wmt_reg_read((int)fd, GEN_HVR, 0x0000ffffU, &hw_ver);
	if (ret) {
		puts_fd(2, "wmt: read GEN_HVR failed\n");
		sc1(SYS_close, fd);
		return 1;
	}
	puts_fd(1, "wmt: hw_ver=0x");
	put_hex(1, hw_ver, 4);
	puts_fd(1, "\n");

	build_path(patch_path, sizeof(patch_path), fw_dir,
		   hw_ver == 0x8a00U ? "mt6628_patch_e1_hdr.bin" : "mt6628_patch_e2_hdr.bin");

	ret = download_patch((int)fd, patch_path);
	if (ret) {
		sc1(SYS_close, fd);
		return 1;
	}

	ret = wmt_cmd_expect((int)fd, "WMT_RESET", reset_cmd, sizeof(reset_cmd),
			     reset_evt, sizeof(reset_evt));
	if (ret) {
		puts_fd(2, "wmt: WMT_RESET failed\n");
		sc1(SYS_close, fd);
		return 1;
	}
	puts_fd(1, "wmt: WMT_RESET OK\n");

	ret = wmt_cmd_expect((int)fd, "WMT_COEX", coex_cmd, sizeof(coex_cmd),
			     coex_evt, sizeof(coex_evt));
	if (ret) {
		puts_fd(2, "wmt: WMT_COEX failed\n");
		sc1(SYS_close, fd);
		return 1;
	}
	puts_fd(1, "wmt: WMT_COEX OK (ant_mode=1)\n");

	sc1(SYS_close, fd);
	puts_fd(1, "MT6628_WMT_INIT_OK\n");
	return 0;
}

__attribute__((naked, target("arm"))) void _start(void)
{
	__asm__ volatile(
		"ldr r0, [sp]\n"
		"add r1, sp, #4\n"
		"mov r2, sp\n"
		"bic r2, r2, #7\n"
		"mov sp, r2\n"
		"bl app_main\n"
		"mov r7, #248\n"
		"svc 0\n"
	);
}
