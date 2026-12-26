/* Modified by r3Silic0n (Csaba Virag) for the native macOS (Aqua) version, last change 2026-12-25 */
/** \file   fliplist.h
 * \brief   Fliplist handling - header
 *
 * \author  pottendo <pottendo@gmx.net>
 * \author  Bas Wassink <b.wassink@ziggo.nl>
 */

/*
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
 *  You should have received a copy of the GNU General Public License
 *  along with this program; if not, write to the Free Software
 *  Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA
 *  02111-1307  USA.
 *
 */

#ifndef VICE_FLIPLIST_H
#define VICE_FLIPLIST_H

#define FLIP_NEXT 1
#define FLIP_PREV 0

#include <stdbool.h>

typedef struct fliplist_s * fliplist_t;

int fliplist_resources_init(void);
void fliplist_resources_shutdown(void);
int fliplist_cmdline_options_init(void);

void fliplist_shutdown(void);
/* Each drive has a list, the "unit" of all functions is this. The first drive of
 * a unit has the number of the unit. */
#define FLIPLIST_OF(unit, drive)    ((unit) + (drive) * 4)

bool fliplist_add_image(unsigned int unit);
bool fliplist_add_file(unsigned int unit, const char *image);
bool fliplist_contains(unsigned int unit);      /* the attached image */
void fliplist_remove(unsigned int unit, const char *image);
bool fliplist_attach_head(unsigned int unit, int direction);
fliplist_t fliplist_init_iterate(unsigned int unit);
fliplist_t fliplist_next_iterate(unsigned int unit);
char *fliplist_get_head(unsigned int unit);
const char *fliplist_get_next(unsigned int unit);
const char *fliplist_get_prev(unsigned int unit);
const char *fliplist_get_image(fliplist_t fl);
unsigned int fliplist_get_unit(fliplist_t fl);

/* FIXME: once all UIs are updated to use FLIPLIST_ALL_UNITS this should be
          changed to a positive value and the cast removed */
#define FLIPLIST_ALL_UNITS       ((unsigned int)-1)

void fliplist_clear_list(unsigned int unit);
int fliplist_save_list(unsigned int unit, const char *filename);
int fliplist_load_list(unsigned int unit, const char *filename, int autoattach);

#endif
