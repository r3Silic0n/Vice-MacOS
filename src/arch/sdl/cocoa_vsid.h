/*
 * cocoa_vsid.h - Interface between VSID and its native window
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

#ifndef VICE_COCOA_VSID_H
#define VICE_COCOA_VSID_H

#include <stddef.h>

enum { CU_VSID_STOPPED = 0, CU_VSID_PLAYING, CU_VSID_PAUSED, CU_VSID_FORWARD, CU_VSID_SEEKING };

typedef struct {
    int  state;
    char path[4096];
    int  tune, tunes, default_tune;
    int  time;                  /* deciseconds */
    int  sids;
    int  starting;              /* the time and tune aren't valid yet */
    int  started;               /* counts the tunes that began */
} cu_vsid_t;

void  cu_vsid_get(cu_vsid_t *out);
int   cu_vsid_load(const char *path);           /* and play the default tune */
void  cu_vsid_play(int tune);
void  cu_vsid_stop(void);
void  cu_vsid_pause(void);
void  cu_vsid_forward(int on);
void  cu_vsid_seek(int seconds);
void  cu_vsid_mute(int bits);
void  cu_vsid_levels(double *levels);           /* three, 0..1 */
#define CU_VSID_SCOPE 1024
void  cu_vsid_scope(short *out);
int   cu_vsid_option(const char *resource);
void  cu_vsid_set_option(const char *resource, int value);

int   cu_hvsc_open(const char *folder);         /* 0: no database there */
int   cu_hvsc_version(void);                    /* 0: unknown */
/* returns the number of lengths (milliseconds), 0: not in HVSC */
int   cu_hvsc_find(const char *sid, char *path, size_t size, int *lengths, int max);
char *cu_hvsc_stil(const char *path, int tune); /* malloc()ed Latin-1, or NULL */

/* for vsidui.c */
void  cocoa_vsid_init(void);
void  cocoa_vsid_started(int tune);
void  cocoa_vsid_time(unsigned int deciseconds);
void  co_player_show(void);                     /* the window */
void  co_player_close(void);

#endif
