// Kernel.m - kernel side of the ported jinsb injector, over lara KRW (ds_*).
#import "Kernel.h"
#import <UIKit/UIKit.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <unistd.h>
#import "krw_bridge.h"
#import "offsets_profile.h"

extern void app_log(const char *line);
static void L(NSString *f, ...) { va_list ap; va_start(ap, f); NSString *s = [[NSString alloc] initWithFormat:f arguments:ap]; va_end(ap); app_log(s.UTF8String); }

uint64_t fc_strip(uint64_t pointer) {
    register uint64_t x0 __asm__("x0") = pointer;
    __asm__(".long 0xdac147e0" : "+r"(x0)); // xpacd x0
    return x0;
}

static uint64_t gBase;
static uint64_t gAnchor;
static int gProbed;

static void probe(void) {
    if (gProbed) return;
    gProbed = 1;
    gBase = ds_get_kernel_base();
    uint64_t p = ds_get_our_proc();
    if (p) gAnchor = fc_strip(p);
    L(@"[K] kernel base 0x%llx, anchor 0x%llx (39bit=%d)", gBase, gAnchor, (gBase >> 40) == 0xffffff);
}

int fc_kernel_39bit(void) {
    probe();
    return (gBase >> 40) == 0xffffff;
}

static int addr_ok(uint64_t a) {
    probe();
    if (!gBase) return 0;
    uint64_t v = a | 0xff00000000000000ull;
    uint64_t base = gBase | 0xff00000000000000ull;
    uint64_t heap = gAnchor | 0xff00000000000000ull;
    if (v >= base - 0x4000000ull && v < base + 0x10000000ull) return 1;
    if (fc_kernel_39bit() && gAnchor) {
        return (v > heap ? v - heap : heap - v) < (96ull << 30);
    }
    return v >= 0xfffffe0000000000ull && v < 0xfffffffffffff000ull;
}

int fc_kread(uint64_t address, void *out, uint32_t size) {
    if (!out || !size) return -1;
    if (!addr_ok(address) || !addr_ok(address + size - 1)) {
        static int said;
        if (said++ < 4) L(@"[K] read of 0x%llx refused: not an address of kernel memory", address);
        return -1;
    }
    ds_kread(address, out, size);
    return 0;
}

int fc_kwrite64(const char *what, uint64_t address, uint64_t value, int live) {
    uint64_t old = 0, now = 0;
    if ((address & 7) || fc_kread(address, &old, 8)) {
        L(@"[K] %s: cannot read 0x%llx", what ? what : "?", address);
        return -1;
    }
    if (old == value) return 0;
    for (int attempt = 0; attempt < 3; attempt++) {
        if (!ds_kwrite64_checked(address, value)) {
            L(@"[K] %s: store at 0x%llx failed", what ? what : "?", address);
            return -1;
        }
        if (live) return 0;
        for (int i = 0; i < 40; i++) {
            if (fc_kread(address, &now, 8)) return -1;
            if (now == value) return 0;
            usleep(5000);
        }
        L(@"[K] %s: 0x%llx reads 0x%llx, wanted 0x%llx (was 0x%llx), attempt %d",
          what ? what : "?", address, now, value, old, attempt);
        old = now;
    }
    return -1;
}

uint64_t fc_proc(void) { return ds_get_our_proc(); }
uint64_t fc_task(void) { return ds_get_our_task(); }

static _Atomic int g_sessions;
int kernel_busy(void) { return g_sessions; }

int kernel_run(void (*hook)(void)) {
    if (!hook) return -1;
    if (!ds_is_ready()) {
        L(@"[K] KRW is not ready (run Prepare first)");
        return -1;
    }
    g_sessions++;
    hook();
    g_sessions--;
    return 0;
}

static void selftest_hook(void) {
    static uint8_t a[0x400], b[0x400];
    double t0 = CFAbsoluteTimeGetCurrent();
    uint64_t task = ds_get_our_task();
    int bad = fc_kread(task & ~0xfull, a, sizeof a) || fc_kread(task & ~0xfull, b, sizeof b);
    int d = 0;
    if (!bad) for (int i = 0; i < 0x400; i += 8) d += memcmp(a + i, b + i, 8) != 0;
    L(@"[K] self test: 2 x 0x400 bytes of the own task in %.0f ms (%d qwords differ) %s",
      (CFAbsoluteTimeGetCurrent() - t0) * 1e3, d, bad ? "FAILED" : "passed");
}

int kernel_selftest(void) { return kernel_run(selftest_hook); }
