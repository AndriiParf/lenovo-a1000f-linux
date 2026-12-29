/*
 * Minimal freestanding ARM EABI nl80211 scan utility using raw NETLINK_GENERIC.
 * Usage: nl80211_scan [wlan0]
 */
#include <stdint.h>
#include <stddef.h>

#define SYS_write       4
#define SYS_close       6
#define SYS_ioctl       54
#define SYS_poll        168
#define SYS_exit_group  248
#define SYS_socket      281
#define SYS_bind        282
#define SYS_sendto      290
#define SYS_recvfrom    292
#define SYS_setsockopt  294

#define AF_INET         2
#define AF_NETLINK      16
#define SOCK_DGRAM      2
#define SOCK_RAW        3
#define NETLINK_GENERIC 16
#define SOL_NETLINK     270
#define NETLINK_ADD_MEMBERSHIP 1
#define SIOCGIFINDEX    0x8933
#define POLLIN          0x0001
#define EINTR           4
#define EBUSY           16

#define NLM_F_REQUEST   0x01
#define NLM_F_ACK       0x04
#define NLM_F_ROOT      0x100
#define NLM_F_MATCH     0x200
#define NLM_F_DUMP      (NLM_F_ROOT | NLM_F_MATCH)
#define NLMSG_ERROR     2
#define NLMSG_DONE      3
#define GENL_ID_CTRL    0x10

#define CTRL_CMD_GETFAMILY       3
#define CTRL_ATTR_FAMILY_ID      1
#define CTRL_ATTR_FAMILY_NAME    2
#define CTRL_ATTR_MCAST_GROUPS   7
#define CTRL_ATTR_MCAST_GRP_NAME 1
#define CTRL_ATTR_MCAST_GRP_ID   2

#define NL80211_CMD_GET_SCAN         32
#define NL80211_CMD_TRIGGER_SCAN     33
#define NL80211_CMD_NEW_SCAN_RESULTS 34
#define NL80211_CMD_SCAN_ABORTED     35
#define NL80211_ATTR_IFINDEX         3
#define NL80211_ATTR_BSS             47
#define NL80211_BSS_BSSID            1
#define NL80211_BSS_FREQUENCY        2
#define NL80211_BSS_INFORMATION_ELEMENTS 6
#define NL80211_BSS_SIGNAL_MBM       7

#define NLMSG_ALIGN(len) (((len) + 3U) & ~3U)
#define NLA_ALIGN(len)   (((len) + 3U) & ~3U)
#define NLA_HDRLEN       4U
#define NLA_TYPE_MASK    0x3fffU

struct k_nlmsghdr {
	uint32_t nlmsg_len;
	uint16_t nlmsg_type;
	uint16_t nlmsg_flags;
	uint32_t nlmsg_seq;
	uint32_t nlmsg_pid;
};

struct k_genlmsghdr {
	uint8_t  cmd;
	uint8_t  version;
	uint16_t reserved;
};

struct k_nlattr {
	uint16_t nla_len;
	uint16_t nla_type;
};

struct k_nlmsgerr {
	int32_t error;
	struct k_nlmsghdr msg;
};

struct k_sockaddr_nl {
	uint16_t nl_family;
	uint16_t nl_pad;
	uint32_t nl_pid;
	uint32_t nl_groups;
};

struct k_ifreq {
	char ifr_name[16];
	union {
		int32_t ifru_ivalue;
		uint8_t pad[16];
	} u;
};

struct k_pollfd {
	int32_t fd;
	int16_t events;
	int16_t revents;
};

static uint8_t tx_buf[512];
static uint8_t rx_buf[16384];

static inline long sc3(long n, long a0, long a1, long a2)
{
	register long r7 __asm__("r7") = n;
	register long r0 __asm__("r0") = a0;
	register long r1 __asm__("r1") = a1;
	register long r2 __asm__("r2") = a2;
	__asm__ volatile("svc 0" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2) : "memory");
	return r0;
}

static inline long sc5(long n, long a0, long a1, long a2, long a3, long a4)
{
	register long r7 __asm__("r7") = n;
	register long r0 __asm__("r0") = a0;
	register long r1 __asm__("r1") = a1;
	register long r2 __asm__("r2") = a2;
	register long r3 __asm__("r3") = a3;
	register long r4 __asm__("r4") = a4;
	__asm__ volatile("svc 0" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2), "r"(r3), "r"(r4) : "memory");
	return r0;
}

static inline long sc6(long n, long a0, long a1, long a2, long a3, long a4, long a5)
{
	register long r7 __asm__("r7") = n;
	register long r0 __asm__("r0") = a0;
	register long r1 __asm__("r1") = a1;
	register long r2 __asm__("r2") = a2;
	register long r3 __asm__("r3") = a3;
	register long r4 __asm__("r4") = a4;
	register long r5 __asm__("r5") = a5;
	__asm__ volatile("svc 0" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2), "r"(r3), "r"(r4), "r"(r5) : "memory");
	return r0;
}

void *memset(void *s, int c, size_t n)
{
	uint8_t *p = s;
	while (n--)
		*p++ = (uint8_t)c;
	return s;
}

void *memcpy(void *d, const void *s, size_t n)
{
	uint8_t *dst = d;
	const uint8_t *src = s;
	while (n--)
		*dst++ = *src++;
	return d;
}

static size_t cstrlen(const char *s)
{
	size_t n = 0;
	while (s[n])
		n++;
	return n;
}

static int cstreq(const char *a, const char *b)
{
	while (*a && *a == *b) {
		a++;
		b++;
	}
	return *a == *b;
}

static void puts_fd(int fd, const char *s)
{
	size_t len = cstrlen(s), off = 0;
	while (off < len) {
		long r = sc3(SYS_write, fd, (long)(s + off), (long)(len - off));
		if (r <= 0)
			break;
		off += (size_t)r;
	}
}

static void put_hex(int fd, uint32_t v, int digits)
{
	static const char h[] = "0123456789abcdef";
	char b[8];
	int i;
	for (i = digits - 1; i >= 0; i--) {
		b[i] = h[v & 0xf];
		v >>= 4;
	}
	sc3(SYS_write, fd, (long)b, digits);
}

static void put_dec(int fd, int32_t v)
{
	char b[12];
	int n = 0;
	uint32_t u;
	if (v < 0) {
		sc3(SYS_write, fd, (long)"-", 1);
		u = (uint32_t)(-(v + 1)) + 1U;
	} else {
		u = (uint32_t)v;
	}
	if (u == 0) {
		sc3(SYS_write, fd, (long)"0", 1);
		return;
	}
	while (u > 0) {
		b[n++] = (char)('0' + (u % 10U));
		u /= 10U;
	}
	while (n--)
		sc3(SYS_write, fd, (long)&b[n], 1);
}

static void nla_put(struct k_nlmsghdr *nlh, uint16_t type, const void *data, size_t len)
{
	struct k_nlattr *nla = (struct k_nlattr *)((uint8_t *)nlh + NLMSG_ALIGN(nlh->nlmsg_len));
	nla->nla_len = (uint16_t)(NLA_HDRLEN + len);
	nla->nla_type = type;
	if (len)
		memcpy((uint8_t *)nla + NLA_HDRLEN, data, len);
	nlh->nlmsg_len = (uint32_t)(NLMSG_ALIGN(nlh->nlmsg_len) + NLA_ALIGN(NLA_HDRLEN + len));
}

static long nl_send(int fd, struct k_nlmsghdr *nlh)
{
	struct k_sockaddr_nl dst;
	memset(&dst, 0, sizeof(dst));
	dst.nl_family = AF_NETLINK;
	return sc6(SYS_sendto, fd, (long)nlh, (long)nlh->nlmsg_len, 0,
		   (long)&dst, sizeof(dst));
}

static long nl_recv(int fd, uint8_t *buf, size_t len, int timeout_ms)
{
	struct k_pollfd pfd = { .fd = fd, .events = POLLIN, .revents = 0 };
	long pr = sc3(SYS_poll, (long)&pfd, 1, timeout_ms);
	if (pr < 0)
		return pr;
	if (pr == 0)
		return -110;
	return sc6(SYS_recvfrom, fd, (long)buf, (long)len, 0, 0, 0);
}

static int get_ifindex(const char *ifname)
{
	struct k_ifreq ifr;
	long s = sc3(SYS_socket, AF_INET, SOCK_DGRAM, 0);
	size_t n = cstrlen(ifname);
	if (s < 0)
		return (int)s;
	memset(&ifr, 0, sizeof(ifr));
	if (n > 15)
		n = 15;
	memcpy(ifr.ifr_name, ifname, n);
	long r = sc3(SYS_ioctl, s, SIOCGIFINDEX, (long)&ifr);
	sc3(SYS_close, s, 0, 0);
	if (r < 0)
		return (int)r;
	return ifr.u.ifru_ivalue;
}

static int resolve_nl80211(int fd, uint16_t *fam_id, uint32_t *scan_grp)
{
	struct k_nlmsghdr *nlh = (struct k_nlmsghdr *)tx_buf;
	struct k_genlmsghdr *gh;
	long n;
	size_t rem;
	const uint8_t *p;

	memset(tx_buf, 0, 128);
	nlh->nlmsg_len = sizeof(*nlh) + sizeof(*gh);
	nlh->nlmsg_type = GENL_ID_CTRL;
	nlh->nlmsg_flags = NLM_F_REQUEST;
	nlh->nlmsg_seq = 1;
	gh = (struct k_genlmsghdr *)(nlh + 1);
	gh->cmd = CTRL_CMD_GETFAMILY;
	gh->version = 1;
	nla_put(nlh, CTRL_ATTR_FAMILY_NAME, "nl80211", 8);

	if (nl_send(fd, nlh) < 0)
		return -1;
	n = nl_recv(fd, rx_buf, sizeof(rx_buf), 3000);
	if (n < (long)(sizeof(*nlh) + sizeof(*gh)))
		return -1;

	nlh = (struct k_nlmsghdr *)rx_buf;
	if (nlh->nlmsg_type == NLMSG_ERROR)
		return -1;

	p = rx_buf + sizeof(*nlh) + sizeof(*gh);
	rem = nlh->nlmsg_len - (sizeof(*nlh) + sizeof(*gh));
	*fam_id = 0;
	*scan_grp = 0;

	while (rem >= NLA_HDRLEN) {
		const struct k_nlattr *a = (const struct k_nlattr *)p;
		size_t alen = a->nla_len;
		uint16_t atype = a->nla_type & NLA_TYPE_MASK;
		if (alen < NLA_HDRLEN || alen > rem)
			break;
		if (atype == CTRL_ATTR_FAMILY_ID && alen >= NLA_HDRLEN + 2) {
			memcpy(fam_id, p + NLA_HDRLEN, 2);
		} else if (atype == CTRL_ATTR_MCAST_GROUPS) {
			const uint8_t *gp = p + NLA_HDRLEN;
			size_t grem = alen - NLA_HDRLEN;
			while (grem >= NLA_HDRLEN) {
				const struct k_nlattr *ga = (const struct k_nlattr *)gp;
				size_t galen = ga->nla_len;
				if (galen < NLA_HDRLEN || galen > grem)
					break;
				const uint8_t *mp = gp + NLA_HDRLEN;
				size_t mrem = galen - NLA_HDRLEN;
				int is_scan = 0;
				uint32_t gid = 0;
				while (mrem >= NLA_HDRLEN) {
					const struct k_nlattr *ma = (const struct k_nlattr *)mp;
					size_t malen = ma->nla_len;
					uint16_t mtype = ma->nla_type & NLA_TYPE_MASK;
					if (malen < NLA_HDRLEN || malen > mrem)
						break;
					if (mtype == CTRL_ATTR_MCAST_GRP_NAME &&
					    cstreq((const char *)(mp + NLA_HDRLEN), "scan"))
						is_scan = 1;
					else if (mtype == CTRL_ATTR_MCAST_GRP_ID && malen >= NLA_HDRLEN + 4)
						memcpy(&gid, mp + NLA_HDRLEN, 4);
					size_t step = NLA_ALIGN(malen);
					if (step > mrem) break;
					mp += step;
					mrem -= step;
				}
				if (is_scan)
					*scan_grp = gid;
				size_t gstep = NLA_ALIGN(galen);
				if (gstep > grem) break;
				gp += gstep;
				grem -= gstep;
			}
		}
		size_t step = NLA_ALIGN(alen);
		if (step > rem) break;
		p += step;
		rem -= step;
	}
	return (*fam_id != 0) ? 0 : -1;
}

static void print_bss(const uint8_t *p, size_t rem, int *count)
{
	uint8_t bssid[6] = {0};
	int has_bssid = 0;
	uint32_t freq = 0;
	int32_t sig_mbm = 0;
	char ssid[64];
	int ssid_len = -1;

	while (rem >= NLA_HDRLEN) {
		const struct k_nlattr *a = (const struct k_nlattr *)p;
		size_t alen = a->nla_len;
		uint16_t atype = a->nla_type & NLA_TYPE_MASK;
		if (alen < NLA_HDRLEN || alen > rem)
			break;
		const uint8_t *v = p + NLA_HDRLEN;
		size_t vlen = alen - NLA_HDRLEN;
		if (atype == NL80211_BSS_BSSID && vlen == 6) {
			memcpy(bssid, v, 6);
			has_bssid = 1;
		} else if (atype == NL80211_BSS_FREQUENCY && vlen == 4) {
			memcpy(&freq, v, 4);
		} else if (atype == NL80211_BSS_SIGNAL_MBM && vlen == 4) {
			memcpy(&sig_mbm, v, 4);
		} else if (atype == NL80211_BSS_INFORMATION_ELEMENTS) {
			size_t off = 0;
			while (off + 2 <= vlen) {
				uint8_t id = v[off];
				uint8_t elen = v[off + 1];
				if (off + 2 + elen > vlen)
					break;
				if (id == 0) {
					size_t cp = elen < 63 ? elen : 63;
					size_t i;
					for (i = 0; i < cp; i++) {
						uint8_t ch = v[off + 2 + i];
						ssid[i] = (ch >= 32 && ch < 127) ? (char)ch : '.';
					}
					ssid[cp] = '\0';
					ssid_len = (int)cp;
					break;
				}
				off += 2 + elen;
			}
		}
		size_t step = NLA_ALIGN(alen);
		if (step > rem) break;
		p += step;
		rem -= step;
	}

	if (!has_bssid)
		return;
	(*count)++;
	puts_fd(1, "AP ");
	for (int i = 0; i < 6; i++) {
		if (i) puts_fd(1, ":");
		put_hex(1, bssid[i], 2);
	}
	puts_fd(1, " freq=");
	put_dec(1, (int32_t)freq);
	puts_fd(1, "MHz rssi=");
	put_dec(1, sig_mbm / 100);
	puts_fd(1, "dBm ssid=\"");
	if (ssid_len >= 0)
		puts_fd(1, ssid);
	puts_fd(1, "\"\n");
}

int app_main(int argc, char **argv)
{
	const char *ifname = argc > 1 ? argv[1] : "wlan0";
	struct k_sockaddr_nl local;
	struct k_nlmsghdr *nlh;
	struct k_genlmsghdr *gh;
	uint16_t fam_id = 0;
	uint32_t scan_grp = 0;
	int32_t ifindex;
	long fd;
	int count = 0;

	ifindex = get_ifindex(ifname);
	if (ifindex <= 0) {
		puts_fd(2, "scan: interface not found\n");
		return 1;
	}

	fd = sc3(SYS_socket, AF_NETLINK, SOCK_RAW, NETLINK_GENERIC);
	if (fd < 0) {
		puts_fd(2, "scan: socket failed\n");
		return 1;
	}

	memset(&local, 0, sizeof(local));
	local.nl_family = AF_NETLINK;
	if (sc3(SYS_bind, fd, (long)&local, sizeof(local)) < 0) {
		puts_fd(2, "scan: bind failed\n");
		sc3(SYS_close, fd, 0, 0);
		return 1;
	}

	if (resolve_nl80211((int)fd, &fam_id, &scan_grp) < 0) {
		puts_fd(2, "scan: nl80211 family not found\n");
		sc3(SYS_close, fd, 0, 0);
		return 1;
	}
	puts_fd(1, "scan: nl80211 fam=");
	put_dec(1, fam_id);
	puts_fd(1, " scan_grp=");
	put_dec(1, (int32_t)scan_grp);
	puts_fd(1, " ifindex=");
	put_dec(1, ifindex);
	puts_fd(1, "\n");

	if (scan_grp)
		sc5(SYS_setsockopt, fd, SOL_NETLINK, NETLINK_ADD_MEMBERSHIP,
		    (long)&scan_grp, sizeof(scan_grp));

	/* Trigger scan */
	memset(tx_buf, 0, 128);
	nlh = (struct k_nlmsghdr *)tx_buf;
	nlh->nlmsg_len = sizeof(*nlh) + sizeof(*gh);
	nlh->nlmsg_type = fam_id;
	nlh->nlmsg_flags = NLM_F_REQUEST | NLM_F_ACK;
	nlh->nlmsg_seq = 2;
	gh = (struct k_genlmsghdr *)(nlh + 1);
	gh->cmd = NL80211_CMD_TRIGGER_SCAN;
	gh->version = 1;
	nla_put(nlh, NL80211_ATTR_IFINDEX, &ifindex, 4);

	if (nl_send((int)fd, nlh) < 0) {
		puts_fd(2, "scan: trigger send failed\n");
		sc3(SYS_close, fd, 0, 0);
		return 1;
	}

	/* Wait for ACK and scan completion event (up to 10s) */
	int got_ack = 0, got_done = 0;
	for (int iter = 0; iter < 40 && !got_done; iter++) {
		long n = nl_recv((int)fd, rx_buf, sizeof(rx_buf), 1000);
		if (n == -110) {
			if (iter > 12)
				break;
			continue;
		}
		if (n < 0) {
			if (n == -EINTR)
				continue;
			break;
		}
		const uint8_t *p = rx_buf;
		size_t rem = (size_t)n;
		while (rem >= sizeof(*nlh)) {
			const struct k_nlmsghdr *rh = (const struct k_nlmsghdr *)p;
			size_t rlen = rh->nlmsg_len;
			if (rlen < sizeof(*nlh) || rlen > rem)
				break;
			if (rh->nlmsg_type == NLMSG_ERROR && rlen >= sizeof(*nlh) + 4) {
				int32_t err;
				memcpy(&err, p + sizeof(*nlh), 4);
				got_ack = 1;
				if (err != 0 && err != -EBUSY) {
					puts_fd(2, "scan: trigger err=");
					put_dec(2, err);
					puts_fd(2, "\n");
					sc3(SYS_close, fd, 0, 0);
					return 1;
				}
				puts_fd(1, err == -EBUSY ? "scan: already scanning\n" : "scan: triggered OK\n");
			} else if (rh->nlmsg_type == fam_id && rlen >= sizeof(*nlh) + sizeof(*gh)) {
				const struct k_genlmsghdr *rg = (const struct k_genlmsghdr *)(p + sizeof(*nlh));
				if (rg->cmd == NL80211_CMD_NEW_SCAN_RESULTS) {
					puts_fd(1, "scan: results ready\n");
					got_done = 1;
				} else if (rg->cmd == NL80211_CMD_SCAN_ABORTED) {
					puts_fd(1, "scan: aborted\n");
					got_done = 1;
				}
			}
			size_t step = NLMSG_ALIGN(rlen);
			if (step > rem) break;
			p += step;
			rem -= step;
		}
		if (got_ack && !scan_grp)
			break;
	}

	/* Dump scan results */
	memset(tx_buf, 0, 128);
	nlh = (struct k_nlmsghdr *)tx_buf;
	nlh->nlmsg_len = sizeof(*nlh) + sizeof(*gh);
	nlh->nlmsg_type = fam_id;
	nlh->nlmsg_flags = NLM_F_REQUEST | NLM_F_DUMP;
	nlh->nlmsg_seq = 3;
	gh = (struct k_genlmsghdr *)(nlh + 1);
	gh->cmd = NL80211_CMD_GET_SCAN;
	gh->version = 1;
	nla_put(nlh, NL80211_ATTR_IFINDEX, &ifindex, 4);

	if (nl_send((int)fd, nlh) < 0) {
		puts_fd(2, "scan: get_scan send failed\n");
		sc3(SYS_close, fd, 0, 0);
		return 1;
	}

	int dump_done = 0;
	while (!dump_done) {
		long n = nl_recv((int)fd, rx_buf, sizeof(rx_buf), 3000);
		if (n <= 0)
			break;
		const uint8_t *p = rx_buf;
		size_t rem = (size_t)n;
		while (rem >= sizeof(*nlh)) {
			const struct k_nlmsghdr *rh = (const struct k_nlmsghdr *)p;
			size_t rlen = rh->nlmsg_len;
			if (rlen < sizeof(*nlh) || rlen > rem)
				break;
			if (rh->nlmsg_type == NLMSG_DONE) {
				dump_done = 1;
				break;
			}
			if (rh->nlmsg_type == NLMSG_ERROR) {
				dump_done = 1;
				break;
			}
			if (rh->nlmsg_type == fam_id && rlen > sizeof(*nlh) + sizeof(*gh)) {
				const uint8_t *ap = p + sizeof(*nlh) + sizeof(*gh);
				size_t arem = rlen - (sizeof(*nlh) + sizeof(*gh));
				while (arem >= NLA_HDRLEN) {
					const struct k_nlattr *a = (const struct k_nlattr *)ap;
					size_t alen = a->nla_len;
					uint16_t atype = a->nla_type & NLA_TYPE_MASK;
					if (alen < NLA_HDRLEN || alen > arem)
						break;
					if (atype == NL80211_ATTR_BSS)
						print_bss(ap + NLA_HDRLEN, alen - NLA_HDRLEN, &count);
					size_t step = NLA_ALIGN(alen);
					if (step > arem) break;
					ap += step;
					arem -= step;
				}
			}
			size_t step = NLMSG_ALIGN(rlen);
			if (step > rem) break;
			p += step;
			rem -= step;
		}
	}

	sc3(SYS_close, fd, 0, 0);
	puts_fd(1, "SCAN_TOTAL=");
	put_dec(1, count);
	puts_fd(1, "\n");
	return count > 0 ? 0 : 2;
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
