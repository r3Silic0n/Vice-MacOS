/*
 * cocoa_bridge.h - Interface between the SDL2 UI and the native macOS (AppKit) UI.
 *
 * Part of the r3Silic0n Aqua front-end for VICE.
 *
 * This file is part of VICE, the Versatile Commodore Emulator.
 * See README for copyright notice.
 *
 *  This program is free software; you can redistribute it and/or modify
 *  it under the terms of the GNU General Public License as published by
 *  the Free Software Foundation; either version 2 of the License, or
 *  (at your option) any later version.
 *
 *  This program is distributed in the hope that it will be useful,
 *  but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  GNU General Public License for more details.
 *
 * Only plain C types are used here, so that the AppKit sources never have to
 * include VICE headers (and the other way round).
 *
 *   cu_*  implemented in C (cocoa_glue.c), called by the AppKit code
 *   co_*  implemented in Objective-C (cocoa_*.m), called by VICE
 */

#ifndef VICE_COCOA_BRIDGE_H
#define VICE_COCOA_BRIDGE_H

#include <stddef.h>

/* ---- menu model ---------------------------------------------------- */

enum {
    CU_SEPARATOR = 0,
    CU_HEADER,
    CU_SUBMENU,
    CU_TOGGLE,
    CU_RADIO,
    CU_ACTION,      /* plain command */
    CU_VALUE        /* command that shows/edits a value */
};

enum {
    CU_EDIT_NONE = 0,
    CU_EDIT_SLIDER,
    CU_EDIT_INT,
    CU_EDIT_TEXT,
    CU_EDIT_FILE            /* chosen in the dialog, but known to be a file */
};

/* modifiers for cu_item_t.keymod */
#define CU_MOD_CMD   1
#define CU_MOD_SHIFT 2
#define CU_MOD_ALT   4
#define CU_MOD_CTRL  8

typedef struct cu_item_s {
    char  title[200];
    char  value[400];       /* current value, empty if none */
    int   kind;
    int   checked;
    int   enabled;
    void *submenu;          /* CU_SUBMENU: opaque menu handle */
    int   choice;           /* CU_SUBMENU: a list to pick one value from */
    int   dialog;           /* asks for something before acting */
    int   keychar;          /* unicode/NSFunctionKey code, 0 if no hotkey */
    int   keymod;
    /* how the value can be changed in place, CU_EDIT_NONE: only by its dialog */
    int   edit;
    int   number;           /* CU_EDIT_INT, CU_EDIT_SLIDER: value of the resource */
    int   min, max;         /* the same if there are no limits */
    char  resource[64];
} cu_item_t;

void *cu_main_menu(void);
int   cu_count(const void *menu);
void  cu_get(void *menu, int idx, cu_item_t *out);
/* Queue activation of a menu entry; run from the emulator's event loop.
 * Returns 0 if it can't be accepted right now. */
int   cu_request(void *menu, int idx, const char *title);
/* Change the value of an entry with cu_item_t.edit set. The slider is applied at
 * once, for the use while the mouse button is held. Returns 0 on failure. */
int   cu_slide(const char *resource, int value);
int   cu_enter(const char *resource, int edit, const char *value, int min, int max);

enum {
    CU_CMD_DRIVE_ATTACH = 1, CU_CMD_DRIVE_DETACH, CU_CMD_DRIVE_RESET,
    CU_CMD_TAPE_ATTACH, CU_CMD_TAPE_DETACH, CU_CMD_TAPE_PLAY, CU_CMD_TAPE_STOP,
    CU_CMD_TAPE_REWIND, CU_CMD_TAPE_FFWD, CU_CMD_TAPE_RECORD, CU_CMD_TAPE_RESETCNT,
    CU_CMD_WARP, CU_CMD_PAUSE, CU_CMD_SCREENSHOT,
    CU_CMD_DRIVE_TDE, CU_CMD_JOY_SWAP, CU_CMD_JOY_KEYSET, CU_CMD_RECORD_EVENTS, CU_CMD_STOP_RECORDING,
    CU_CMD_FLIP_NEXT, CU_CMD_FLIP_PREVIOUS, CU_CMD_FLIP_ADD, CU_CMD_FLIP_REMOVE, CU_CMD_FLIP_CLEAR,
    CU_CMD_FLIP_LOAD, CU_CMD_FLIP_SAVE
};
int   cu_command(int cmd, int unit, int drive);

/* fliplist of a drive: malloc()ed paths, one in each line; current: 0.., -1 if the disk isn't in it */
char *cu_flip_list(int unit, int drive, int *current);
int   cu_flip_attach(int unit, int drive, const char *path);
int   cu_flip_add(int unit, int drive, const char *path);
/* text: as from cu_flip_list(); _read and _write don't change the lists. 0 on failure */
void  cu_flip_set(int unit, int drive, const char *text);
char *cu_flip_read(const char *file, int unit, int drive);
int   cu_flip_write(const char *file, int unit, int drive, const char *text);
const char *cu_flip_image(int unit, int drive);     /* the disk in the drive */
int   cu_dual_drive(int unit);

int   cu_true_drive(int unit);              /* unit 8-11: true drive emulation on? */
int   cu_joy_swapped(void);
int   cu_joy_keyset(void);
/* start a program of an image, number as in the listing (1..); unit 1: tape */
int   cu_autostart(const char *path, int unit, int drive, int number);

/* sliders of the pop-overs of the status bar */
enum { CU_LEVELS_SOUND = 0, CU_LEVELS_PICTURE };
typedef struct {
    char   title[48];
    char   resource[64];
    char   format[12];      /* printf format for the value shown, a double */
    int    value, min, max, standard;
    double low, high;       /* what is shown for min and max */
    double power;           /* 1: linear */
    int    enabled;
} cu_level_t;
#define CU_LEVELS_MAX 12
int   cu_levels(int kind, cu_level_t *out);
/* CRT emulation of the active screen: -1 not available, 0 off, 1 on */
/* the settings window is open: for "Pause while the settings are open" */
void  cu_settings_open(int open);
/* something was changed in it: saved when it's closed */
void  cu_settings_changed(int changed);
/* save only these settings; not those that were only changed for the moment */
void  cu_keep(const char * const *resources, int count);
/* look for new versions at the start; the same for all emulators */
int   cu_update_enabled(void);
void  cu_update_enable(int on);
enum { CU_MON_SYSTEM = 0, CU_MON_WHITE, CU_MON_GREEN, CU_MON_AMBER, CU_MON_BLUE, CU_MON_COLORS };
const char *cu_monitor_font(int *size, int *colors, int *lines);
/* keysets and game controllers. Devices: the two keysets, then the controllers */
enum { CU_JOY_PADS = 2 };
/* slots: up, down, left, right, fire 1-8, four diagonals (keysets), paddles (controllers) */
enum { CU_JOY_POTX = 16, CU_JOY_SLOTS = 18 };
int   cu_joy_devices(void);
const char *cu_joy_device_name(int device);
void  cu_joy_text(int device, int slot, char *text, size_t size);
void  cu_joy_clear(int device, int slot);           /* slot -1: all */
void  cu_joy_defaults(int device);
unsigned int cu_joy_pressed(int device);            /* bits: slots */
int   cu_joy_load(int device, const char *path);
int   cu_joy_save(int device, const char *path);
const char *cu_joy_port_name(int port);             /* NULL: not there */
int   cu_joy_port(int device);                      /* -1: not used */
void  cu_joy_use(int device, int port);
void  cu_joy_learn(int device, int slot);           /* the next input is for this. -1: stop */
void  cu_joy_window(int open);
void  co_joy_show(int device);                      /* -1: the last one */
void  co_joy_learned(int slot);                     /* -1: cancelled */
void  co_joy_devices_changed(void);
int   co_joy_has_focus(void);
int   cu_crt_filter(char *resource, size_t size);

/* Called around everything that blocks the emulator's main loop. */
int   cu_start_waiting(void);                    /* another program wants to start something */
void  co_watch_modal(int on);                    /* a dialog gives way to it */
void  cu_modal_begin(void);
int   cu_modal_active(void);
/* instead of them for a menu: the emulation goes on, if it can (cocoa_stack.c) */
void  cu_menu_begin(void);
void  cu_menu_end(void);
int   cocoa_is_split(void);
int   cocoa_on_emulation_stack(void);
int   cocoa_step(void);                       /* 1: the emulation did a frame */
int   cu_frame_due(void);
/* what kept us busy while the window was resized, for the log */
typedef struct busy_stats_s {
    unsigned int start, last;               /* ms */
    int steps, pictures, skipped, sizes;
    int longest_step, longest_picture, longest_pause, lowest_store, gaps;
} busy_stats_t;
extern busy_stats_t cocoa_busy;
int   cu_menus_open(void);
void  cu_check_sleep(int in_front, int fullscreen);  /* every some seconds */
void  co_close_menus(void);
void  cocoa_wait_for_host(void);
void  cocoa_on_host(void (*function)(void *), void *arg);
void  cu_modal_end(void);
/* The user drags the border of a window: 1 started, 0 finished */
void  cu_live_resize(int active);
/* Drop keyboard events SDL queued while a native window had the focus. */
void  cu_flush_keys(void);
int   cu_quit_pending(void);

const char *cu_machine_name(void);
const char *cu_version(void);
/* malloc()ed, newline separated: "0 title", then the files, then "blocks free" */
char *cu_image_listing(const char *path);
char *cu_cart_info(const char *path);

/* keyboard shortcuts, keychar and keymod as in cu_item_t */
typedef struct {
    int  action;
    char name[64];
    char title[128];
    int  keychar;           /* 0: none */
    int  keymod;
} cu_hotkey_t;
int   cu_hotkeys(cu_hotkey_t **list);       /* malloc()ed list, returns the length */
int   cu_hotkey_of(const char *name, int *keymod);
int   cu_hotkey_possible(int keychar);
int   cu_hotkey_owner(int keychar, int keymod, char *title, size_t size);
/* takes it away from its owner and saves the shortcuts; keychar 0 removes it */
int   cu_hotkey_set(int action, int keychar, int keymod);
void  cu_hotkeys_default(void);

/* ---- implemented by the AppKit side -------------------------------- */

void  co_show_manual(void);
/* VSID: the event loop, calls "poll" regularly */
int   co_confirm(const char *command);          /* CUConfirmCommand() for C */
void  co_run_loop(void (*poll)(void));
/* these release the emulation for a moment, if it has its own thread */
void  cu_yield_begin(void);
void  cu_yield_end(void);

void  co_ui_ready(void);            /* menu tree and actions are available */
extern void (*co_ready_hook)(void); /* called at the end of it, for the window of VSID */
void  co_state_changed(void);       /* refresh open settings window */
void  co_shutdown(void);

enum { CO_FILE_OPEN = 0, CO_FILE_OPEN_IN_IMAGE, CO_FILE_SAVE, CO_FILE_DIR };
/* results are malloc()ed, NULL on cancel */
char *co_file_dialog(const char *title, int mode, int *image_index);
/* image_index: 0 or the program chosen (1..); autostart: attach/load or run,
 * tapes also CO_MEDIA_ATTACH_ONLY: don't load the first program */
#define CO_MEDIA_ATTACH_ONLY 2
/* cartridges: always attach. RAW: without a CRT header */
enum { CO_MEDIA_TAPE = 0, CO_MEDIA_DISK, CO_MEDIA_CART, CO_MEDIA_RAW_CART };
/* the read-only switch of the disk and tape panels: set before, read after the call */
extern int cu_read_only;
extern int cu_media_unit, cu_media_drive;     /* disks: for this drive */
int   cu_double_click_starts(void);
char *co_media_dialog(const char *title, int kind, int *image_index, int *autostart);
char *co_text_dialog(const char *title, const char *previous);
int   co_slider_dialog(const char *title, int cur, int min, int max, void (*live)(int));
enum { CO_MSG_OK = 0, CO_MSG_YESNO, CO_MSG_CPUJAM, CO_MSG_UNIT };
int   co_message(const char *title, const char *message, int mode);
int   co_choose(const char *title, const char **items, const int *enabled, int count, int selected);
void  co_show_text(const char *title, const char *text);
void  co_about(const char *credits);
const char *co_build(void);                     /* number of this macOS version, from Info.plist */
void  co_poll_show(const char *title, const char *text);
void  co_poll_hide(void);

/* status bar */
#define CO_STATUSBAR_HEIGHT 24
#define CO_JOYPORTS 10
/* full screen: only while the pointer is at the lower edge. returns 1 if it's shown over the picture */
/* place of an emulator window: x, y, width, height; 0: there's none yet */
int   co_load_place(int number, int *place);
void  co_save_place(int number, const int *place);
extern int cocoa_switching_fullscreen;          /* SDL is doing it, and waits for the end */
int   co_window_fullscreen(void *nswindow);     /* also on the way into it and back */
int   co_sb_update(void *nswindow, int visible, int fullscreen);
void  co_sb_speed(int percent, int fps, int warp, int paused);
/* enabled: 1 emulated drive, 2 virtual device (no true drive emulation) */
void  co_sb_drive_enable(int unit, int enabled, int dual);
void  co_sb_drive_track(int unit, int drive, int half_track, int side);
void  co_sb_drive_led(int unit, int drive, int led1, int led2);
void  co_sb_drive_image(int unit, int drive, const char *image);
void  co_sb_tape(int enabled, int motor, int control, int counter);
void  co_sb_tape_image(const char *image);
void  co_sb_joyport(int port, int available, int state);    /* port: 0.. */
enum { CO_REC_NONE = 0, CO_REC_SOUND, CO_REC_VIDEO, CO_REC_EVENTS };
void  co_sb_recording(int kind);            /* called for each frame */
/* window for the fliplist; then: the command for afterwards, or 0 */
void  co_flip_edit(int unit, int drive, int then);
void  co_sb_note(const char *text);         /* shown for a few seconds */
void  co_sb_message(const char *text);      /* CPU jam etc., NULL to clear */

/* monitor */
void  co_mon_open(int show);
void  co_mon_close(int keep_open);
void  co_mon_style(void);                   /* font, colours or history changed */
void  co_mon_out(const char *utf8);
char *co_mon_read(const char *prompt);

#endif
