/*
 * Freestanding ARM EABI helper: sync() and reboot("recovery") so LK boots TWRP.
 */
#include <stdint.h>

#define SYS_sync        36
#define SYS_reboot      88
#define SYS_exit_group  248

#define LINUX_REBOOT_MAGIC1     0xfee1deadUL
#define LINUX_REBOOT_MAGIC2     672274793UL
#define LINUX_REBOOT_CMD_RESTART2 0xa1b2c3d4UL

static inline long sc0(long n)
{
	register long r7 __asm__("r7") = n;
	register long r0 __asm__("r0") = 0;
	__asm__ volatile("svc 0" : "+r"(r0) : "r"(r7) : "memory");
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

int app_main(void)
{
	sc0(SYS_sync);
	sc4(SYS_reboot, (long)LINUX_REBOOT_MAGIC1, (long)LINUX_REBOOT_MAGIC2,
	    (long)LINUX_REBOOT_CMD_RESTART2, (long)"recovery");
	return 1;
}

__attribute__((naked, target("arm"))) void _start(void)
{
	__asm__ volatile(
		"mov r2, sp\n"
		"bic r2, r2, #7\n"
		"mov sp, r2\n"
		"bl app_main\n"
		"mov r7, #248\n"
		"svc 0\n"
	);
}
