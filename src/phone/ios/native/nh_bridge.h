/* The native Home's bridge: what the SwiftUI Home (the Swift files in src/phone/ios/native) asks of the C app, and what the C
   app asks of it. Plain C with no other header, so Swift imports it as it is (NativeHome-Bridging.h).
   Every call is made on the main thread, between two passes of the app's loop (src/phone/ios/native_ios.c). */
#ifndef SB_NH_BRIDGE_H
#define SB_NH_BRIDGE_H

/* an item's text fields */
enum { NH_ID = 0, NH_TYPE = 1, NH_NAME = 2, NH_POSTER = 3, NH_BACKGROUND = 4, NH_LOGO = 5, NH_META = 6, NH_EPNAME = 7, NH_DESC = 8 };
/* the places nh_go goes to */
enum { NH_GO_LIBRARY = 1, NH_GO_DOWNLOADS = 2, NH_GO_SEARCH = 3, NH_GO_SETTINGS = 4, NH_GO_PROFILES = 5 };

/* ---- Home's rows (src/phone/s_home.c) ---- */
unsigned nh_prepare(void);     /* the rows as Home has them now, ready to be read; returns their signature (changes when they do) */
int nh_rows(void);             /* rows with titles in them, in the person's order */
int nh_waiting(void);          /* catalogs still on their way */
int nh_row_slot(int r);        /* -2 Continue Watching, -4 Upcoming, -6 For you, 0.. a catalog (stable while the rows are) */
const char *nh_row_title(int r);
const char *nh_row_type(int r);   /* "movie", "series", ... ("" for a mix) */
int nh_row_wide(int r);        /* landscape cards (Continue Watching, Upcoming) */
int nh_row_count(int r);
const char *nh_item_str(int r, int i, int field);
float nh_item_progress(int r, int i);  /* 0..1 watched (Continue Watching) */
int nh_item_shape(int r, int i);       /* 0 poster 2:3, 1 landscape 16:9, 2 square */
int nh_item_new(int r, int i);         /* new episodes since it was watched */
void nh_open(int slot, int idx, const char *id);        /* a card tapped: resume or its title page (the C pages take over) */
int  nh_lib_has(const char *id);
void nh_lib_toggle(int slot, int idx, const char *id);
/* the spotlight at the top */
int nh_feats(void);
const char *nh_feat_str(int i, int field);  /* NH_META: its line of genres; NH_DESC: its story */
void nh_feat_open(int i, const char *id);
void nh_feat_play(int i, const char *id);
void nh_feat_lib(int i, const char *id);
void nh_reload(void);          /* pulled down: every row asked again */
const char *nh_tr(const char *en);  /* the app's own translation (assets/i18n) */
int  nh_rtl(void);
void nh_go(int where);         /* NH_GO_*: the C pages */

/* ---- the switch (src/phone/ios/native_ios.c) ---- */
int  ios_native_frame(void);   /* once a pass of the loop, before drawing: 1 = the native Home is up, draw nothing */
int  ios_native_up(void);      /* the native Home holds the screen (the loop does not wait for the screen's refresh) */

/* ---- the Swift side (@_cdecl in NativeHome.swift; not declared to Swift itself) ---- */
#ifndef __swift__
int  nh_ui_state(int state);   /* 0 hidden, 1 shown and taking touches, 2 fading out (the C page drawn under it); 1 = done */
void nh_ui_tick(void);         /* the rows read again when they changed */
#endif
#endif
