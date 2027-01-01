// jinsb_boot.h - ported jinsb injection stack: start/stop the resident Round Icons script in SpringBoard.
#import <Foundation/Foundation.h>

int jinsb_roundicons_start(void);     // 0 = started in SpringBoard (needs KRW ready)
void jinsb_roundicons_stop(void);     // stop the resident tweak (hooks pass through / removed)
int jinsb_roundicons_running(void);   // 1 = bridge ready in this run
NSString *jinsb_last_error(void);
void jinsb_set_iconradius_script(NSString *script); // optional override of the stay.json script
