/* The native Home's switch. On Home (and nothing over it: no sheet, no search, no film, no page coming or going) the
   SwiftUI Home (src/phone/ios/native/) is shown over the app's own drawing and the loop stops drawing: each pass it
   runs the app's pumps and ticks as always (the network, the library, the downloads, Home's own rows), then gives
   the main thread to UIKit for the rest of a frame, so SwiftUI's scrolling and animations run at the screen's own
   rate (120 Hz on ProMotion) and nothing of the app's waits on them. Off Home the app draws as before; the native
   view fades out over the page the app has started drawing, so nothing flashes between them.
   Off: SB_NATIVE_HOME=0 in the environment, or the setting "nativeHome" false. */
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <stdlib.h>
#include "core/app.h"
#include "core/store.h"
#include "core/away.h"
#include "phone/phone.h"
#include "phone/ios/native/nh_bridge.h"

extern int player_open(void);
extern int ph_search_on(void);
extern volatile unsigned ios_beat;
void pplat_first_frame(void);

#ifndef SB_NATIVE_SWIFT /* (built without Swift, tools/ios/build.sh: the app's own Home, as before) */
int ios_native_up(void) { return 0; }
int ios_native_frame(void) { return 0; }
#else
static int up; /* shown and taking touches */
int ios_native_up(void) { return up; }

static int enabled(void) { static int env = -1; if (env < 0) { const char *e = getenv("SB_NATIVE_HOME"); env = e ? atoi(e) != 0 : 1; }
  return env && store_bool("nativeHome", 1); }

static int wanted(void) {
  return enabled() && SCR == SCR_HOME && app_splash_done && !app_overlay && !ph_sheet_on() && !ph_search_on() && !player_open()
    && !ph_tablet() /* (an iPad's layout: its top bar and sidebar are the C app's for now) */
    && !app_behind() && app_screen_alpha() > 0.999f; /* (the page's own entrance done: no native view over a page still sliding in) */
}

int ios_native_frame(void) {
  int want = wanted();
  if (want && !up) { if (!nh_ui_state(1)) return 0; up = 1; pplat_first_frame(); fprintf(stderr, "[native] Home: SwiftUI\n"); }
  else if (!want && up) { up = 0; nh_ui_state(2); fprintf(stderr, "[native] Home: the app's own drawing\n"); return 0; } /* (this frame drawn by the app, under the fading view) */
  if (!up) return 0;
  ios_beat++; /* (the freeze watch: the main thread is alive, the frames are SwiftUI's) */
  nh_ui_tick();
  /* the rest of a frame to UIKit: touches, SwiftUI's updates, Core Animation's commits, display links. The app's pumps
     come back at least 60 times a second (sooner when UIKit has nothing to do, never later) */
  CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1.0 / 60.0, 0);
  return 1;
}
#endif
