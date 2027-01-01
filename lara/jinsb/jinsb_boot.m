// jinsb_boot.m - glue for the ported jinsb injection stack inside overd0se.
#import "jinsb_boot.h"
#import <UIKit/UIKit.h>
#include <stdarg.h>
#include <pthread.h>
#import "Kernel.h"
#import "Inject.h"
#import "Bridge.h"
#import "Resident.h"
#import "Script.h"
#import "Prefs.h"
#import "LastCall.h"
#import "krw_bridge.h"

extern void lara_swift_log(const char *msg);
extern int g_inj_ready;
extern uint64_t g_inj_sbpid;

static pthread_mutex_t gLogLock = PTHREAD_MUTEX_INITIALIZER;
void app_log(const char *line) {
    if (!line) return;
    pthread_mutex_lock(&gLogLock);
    printf("[jinsb] %s\n", line);
    fflush(stdout);
    pthread_mutex_unlock(&gLogLock);
    lara_swift_log(line);
}

static void inject_hook(void) {
    int r = inject_bootstrap();
    app_log(r == 2 ? "[INJ] RESULT: target threads armed"
            : r ? "[INJ] RESULT: bootstrap failed"
                : "[INJ] RESULT: SpringBoard call channel ready");
}

static int gStarted = 0;
static NSString *gLastError = nil;
static NSString *gOverrideScript = nil;
static NSString *const kTweakID = @"local.iconradius";

void jinsb_set_iconradius_script(NSString *script) { gOverrideScript = [script copy]; }

NSString *jinsb_last_error(void) { return gLastError ?: @""; }
int jinsb_roundicons_running(void) { return g_rl_ready ? 1 : 0; }

static NSString *shipped_iconradius_script(void) {
    if (gOverrideScript.length) return gOverrideScript;
    NSData *j = [NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"stay" ofType:@"json"] ?: @""];
    id o = j ? [NSJSONSerialization JSONObjectWithData:j options:0 error:nil] : nil;
    NSString *s = [o isKindOfClass:NSDictionary.class] ? ((NSDictionary *)o)[@"tweaks"][kTweakID] : nil;
    return [s isKindOfClass:NSString.class] ? s : nil;
}

int jinsb_roundicons_start(void) {
    if (gStarted && g_rl_ready) return 0;
    gLastError = nil;
    if (!ds_is_ready()) { gLastError = @"KRW не готов (сделай Prepare)"; return -1; }

    if (!g_rl_ready) {
        prefs_keep_copy();
        NSString *lib = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject;
        if (lib.length) last_call_stay_open([lib stringByAppendingPathComponent:@"last_call_stay"]);
        kernel_run(inject_hook);
        if (!g_inj_ready) {
            gLastError = [NSString stringWithFormat:@"inject_bootstrap failed (g_inj_ready=0, см. лог [INJ])"];
            return -2;
        }
        int rr = rl_start();
        if (rr != 0) {
            gLastError = [NSString stringWithFormat:@"rl_start failed (%d)", rr];
            return -3;
        }
    }

    NSString *script = shipped_iconradius_script();
    if (!script.length) {
        gLastError = @"stay.json: нет скрипта local.iconradius";
        return -4;
    }
    BOOL ok = rl_resident_start(kTweakID, script);
    if (!ok) {
        gLastError = @"rl_resident_start failed (см. лог [STAY]/[JS])";
        return -5;
    }
    gStarted = 1;
    return 0;
}

void jinsb_roundicons_stop(void) {
    if (g_rl_ready && rl_resident_has(kTweakID)) {
        rl_resident_stop(kTweakID);
    }
    gStarted = 0;
}
