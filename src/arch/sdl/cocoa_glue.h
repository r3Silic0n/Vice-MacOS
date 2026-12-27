/*
 * cocoa_glue.h - VICE side of the native macOS UI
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
 */

#ifndef VICE_COCOA_GLUE_H
#define VICE_COCOA_GLUE_H

#include "vice_sdl.h"
#ifdef USE_SDL2UI
#include "SDL_syswm.h"
#endif

/* run what was selected in a native menu, called from ui_dispatch_events() */
int   cocoa_confirm_action(int action);
void  cocoa_run_pending(void);

char *cocoa_file_dialog(const char *title, int mode, int *image_index);
char *cocoa_media_dialog(const char *title, int kind, int *image_index, int *autostart);
char *cocoa_text_dialog(const char *title, const char *previous);
int   cocoa_slider_dialog(const char *title, int cur, int min, int max, const char *resource);
int   cocoa_message(const char *title, const char *message, int mode);
/* 0: not there, 1: true drive emulation, 2: only the virtual device */
int   cocoa_drive_state(int number, int enabled);
extern int cocoa_live_resize;               /* the user is dragging a window border */
void  cocoa_show_recording(void);
void  cocoa_save_changes(void);
int   cocoa_resources_save(void);
int   cocoa_joy_window_open(void);
void  cocoa_joy_save_maps(void);
int   cocoa_resources_init(void);
void  cocoa_refresh_bar(void);
void  cocoa_wait_for_display(int on);
int   cocoa_skip_picture(void);
void  cocoa_joystick_used(const SDL_Event *event);
void  cocoa_picture_begin(void);
void  cocoa_picture_end(void);
/* Attaches the image. A drive that can't read it is changed to one that can, and this is
 * shown in the status bar; the result is 1 then, else 0, or -1 if it failed. */
int   cocoa_attach_disk(unsigned int unit, unsigned int drive, const char *path);
extern int cocoa_drive_changed;             /* by the last call */
int   cocoa_place_number(int canvas_idx);

/* cocoa_stack.c */
void  cocoa_run_emulation(void (*loop)(void));
void  cocoa_pump(void);
int   cocoa_poll_event(SDL_Event *event);
extern int cocoa_bar_overlay;
void *cocoa_window(SDL_Window *window);     /* NSWindow */

/* called by the callbacks of menu entries when they are asked for their value */
void  cocoa_note_edit(int edit, const char *resource, int number, int min, int max);

#endif
