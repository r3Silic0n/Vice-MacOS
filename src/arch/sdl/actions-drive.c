/* Modified by r3Silic0n (Csaba Virag) for the native macOS (Aqua) version, last change 2026-12-27 */
/** \file   actions-drive.c
 * \brief   UI action implementations for drive-related dialogs and settings (SDL)
 *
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

#include "vice.h"
#include <string.h>
#include <stdio.h>

#include "attach.h"
#include "drive.h"
#ifdef VICE_COCOA_UI
#include "cocoa_bridge.h"
#include "cocoa_glue.h"
#endif
#include "fliplist.h"
#include "interrupt.h"
#include "types.h"
#include "uiactions.h"
#include "uimenu.h"
#include "vsync.h"

#include "actions-drive.h"

/** \brief  Unpack void pointer into `int unit` and `int drive` assignments
 *
 * \data [in]   P   pointer value encoded with UNIT_DRIVE_TO_PTR()
 */
#define UNPACK_U_D(P) \
    int unit  = UNIT_FROM_PTR(P); \
    int drive = DRIVE_FROM_PTR(P);


/** \brief  Detach disk from drive action
 *
 * \param[in]   self    action map
 *
 * XXX: Can probably be merged with the Gtk3 version
 */
static void drive_detach_action(ui_action_map_t *self)
{
    UNPACK_U_D(self->data);
    file_system_detach_disk(unit, drive);
}

/** \brief Detach all disks in all drives action
 *
 * \param[in]   self    action map
 *
 * XXX: Can probably be merged with the Gtk3 version
 */
static void drive_detach_all_action(ui_action_map_t *self)
{
    int unit;
    for (unit = DRIVE_UNIT_MIN; unit <= DRIVE_UNIT_MAX; unit++) {
        file_system_detach_disk(unit, 0);
        file_system_detach_disk(unit, 1);
    }
}

/* ATN: drive (cpu) functions are indexed-based rather than unit number-based,
 * so  0-3 instead of 8-11 */

/** \brief  Drive reset action
 *
 * \param[in]   self    action map
 */
static void drive_reset_action(ui_action_map_t *self)
{
    vsync_suspend_speed_eval();
    drive_cpu_trigger_reset(vice_ptr_to_int(self->data) - DRIVE_UNIT_MIN);
}

/** \brief  Drive reset into configuration mode action
 *
 * \pram[in]   self    action map
 */
static void drive_reset_config_action(ui_action_map_t *self)
{
    vsync_suspend_speed_eval();
    drive_cpu_trigger_reset_button(vice_ptr_to_int(self->data) - DRIVE_UNIT_MIN,
                                   DRIVE_BUTTON_WRITE_PROTECT);
}

/** \brief  Drive reset into installation mode action
 *
 * \param[in]   self    action map
 */
static void drive_reset_install_action(ui_action_map_t *self)
{
    vsync_suspend_speed_eval();
    drive_cpu_trigger_reset_button(vice_ptr_to_int(self->data) - DRIVE_UNIT_MIN,
                                   DRIVE_BUTTON_SWAP_8|DRIVE_BUTTON_SWAP_9);
}

/* tell what has happened, there is nothing else to see */
#ifdef VICE_COCOA_UI
static void flip_note(int unit, int drive, const char *format, const char *image)
{
    const char *name = image != NULL ? strrchr(image, '/') : NULL;
    char text[400], place[8];

    snprintf(place, sizeof place, drive_is_dualdrive_by_devnr((unsigned int)unit) ? "%d:%d" : "%d", unit, drive);
    snprintf(text, sizeof text, format, place, name != NULL ? name + 1 : image != NULL ? image : "");
    co_sb_note(text);
}
#else
#define flip_note(unit, drive, format, image)
#endif

/** \brief  Add current image to fliplist action
 *
 * \param[in]   self    action map
 */
static void fliplist_add_action(ui_action_map_t *self)
{
    const char *image;
    UNPACK_U_D(self->data);

    image = file_system_get_disk_name((unsigned int)unit, (unsigned int)drive);
    if (image == NULL) {
        flip_note(unit, drive, "There is no disk in drive %s", NULL);
    } else if (fliplist_add_image((unsigned int)FLIPLIST_OF(unit, drive))) {
        flip_note(unit, drive, "Fliplist of drive %s: added %s", image);
    } else {
        flip_note(unit, drive, "Fliplist of drive %s has it already: %s", image);
    }
}

/** \brief  Remove current image from fliplist action
 *
 * \param[in]   self    action map
 */
static void fliplist_remove_action(ui_action_map_t *self)
{
    UNPACK_U_D(self->data);

    if (fliplist_contains((unsigned int)FLIPLIST_OF(unit, drive))) {
        flip_note(unit, drive, "Fliplist of drive %s: removed %s",
                  file_system_get_disk_name((unsigned int)unit, (unsigned int)drive));
        fliplist_remove((unsigned int)FLIPLIST_OF(unit, drive), NULL);
    } else {
        flip_note(unit, drive, "The disk in drive %s is not in its fliplist", NULL);
    }
}

static void flip(int unit, int drive, int direction)
{
    unsigned int list = (unsigned int)FLIPLIST_OF(unit, drive);

    if (fliplist_get_head(list) == NULL) {
#ifdef VICE_COCOA_UI
        /* choose the disks now, then one of them is attached */
        co_flip_edit(unit, drive, direction == FLIP_NEXT ? CU_CMD_FLIP_NEXT : CU_CMD_FLIP_PREVIOUS);
#endif
    } else if (fliplist_attach_head(list, direction)) {
#ifdef VICE_COCOA_UI
        if (cocoa_drive_changed) {
            return;         /* it's shown already */
        }
#endif
        flip_note(unit, drive, "Drive %s: %s", file_system_get_disk_name((unsigned int)unit, (unsigned int)drive));
    } else {
        flip_note(unit, drive, "Drive %s: the disk image could not be attached", NULL);
    }
}

/** \brief  Attach next image in fliplist action
 *
 * \param[in]   self    action map
 */
static void fliplist_next_action(ui_action_map_t *self)
{
    UNPACK_U_D(self->data);
    flip(unit, drive, FLIP_NEXT);
}

/** \brief  Attach previous image in fliplist action
 *
 * \param[in]   self    action map
 */
static void fliplist_previous_action(ui_action_map_t *self)
{
    UNPACK_U_D(self->data);
    flip(unit, drive, FLIP_PREV);
}

/** \brief  Clear the fliplist of a drive
 *
 * \param[in]   self    action map
 */
static void fliplist_clear_action(ui_action_map_t *self)
{
    UNPACK_U_D(self->data);
    fliplist_clear_list((unsigned int)FLIPLIST_OF(unit, drive));
    flip_note(unit, drive, "The fliplist of drive %s is empty now", NULL);
}

#define FLIPLIST_ACTIONS(u, d)                              \
    {   .action  = ACTION_FLIPLIST_ADD_##u##_##d,           \
        .handler = fliplist_add_action,                     \
        .data    = UNIT_DRIVE_TO_PTR(u, d)                  \
    },                                                      \
    {   .action  = ACTION_FLIPLIST_REMOVE_##u##_##d,        \
        .handler = fliplist_remove_action,                  \
        .data    = UNIT_DRIVE_TO_PTR(u, d)                  \
    },                                                      \
    {   .action  = ACTION_FLIPLIST_NEXT_##u##_##d,          \
        .handler = fliplist_next_action,                    \
        .data    = UNIT_DRIVE_TO_PTR(u, d)                  \
    },                                                      \
    {   .action  = ACTION_FLIPLIST_PREVIOUS_##u##_##d,      \
        .handler = fliplist_previous_action,                \
        .data    = UNIT_DRIVE_TO_PTR(u, d)                  \
    },                                                      \
    {   .action  = ACTION_FLIPLIST_CLEAR_##u##_##d,         \
        .handler = fliplist_clear_action,                   \
        .data    = UNIT_DRIVE_TO_PTR(u, d)                  \
    }

/** \brief  List of mappings for machine-related actions */
static const ui_action_map_t drive_actions[] = {
    /* Attach disk actions. The unit and drive number are obtained in the menu
     * item callback from its `data` member. */
    {   .action  = ACTION_DRIVE_ATTACH_8_0,
        .handler = sdl_ui_activate_item_action,
        .dialog  = true
    },
    {   .action  = ACTION_DRIVE_ATTACH_8_1,
        .handler = sdl_ui_activate_item_action,
        .dialog  = true
    },
    {   .action  = ACTION_DRIVE_ATTACH_9_0,
        .handler = sdl_ui_activate_item_action,
        .dialog  = true
    },
    {   .action  = ACTION_DRIVE_ATTACH_9_1,
        .handler = sdl_ui_activate_item_action,
        .dialog  = true
    },
    {   .action  = ACTION_DRIVE_ATTACH_10_0,
        .handler = sdl_ui_activate_item_action,
        .dialog  = true
    },
    {   .action  = ACTION_DRIVE_ATTACH_10_1,
        .handler = sdl_ui_activate_item_action,
        .dialog  = true
    },
    {   .action  = ACTION_DRIVE_ATTACH_11_0,
        .handler = sdl_ui_activate_item_action,
        .dialog  = true
    },
    {   .action  = ACTION_DRIVE_ATTACH_11_1,
        .handler = sdl_ui_activate_item_action,
        .dialog  = true
    },

    /* create (and optionally attach) disk image, unit selection is done in
     * the dialog */
    {   .action  = ACTION_DRIVE_CREATE,
        .handler = sdl_ui_activate_item_action,
        .dialog  = true
    },

    /* detach disk from drive */
    {   .action  = ACTION_DRIVE_DETACH_8_0,
        .handler = drive_detach_action,
        .data    = UNIT_DRIVE_TO_PTR(8, 0),
    },
    {   .action  = ACTION_DRIVE_DETACH_8_1,
        .handler = drive_detach_action,
        .data    = UNIT_DRIVE_TO_PTR(8, 1),
    },
    {   .action  = ACTION_DRIVE_DETACH_9_0,
        .handler = drive_detach_action,
        .data    = UNIT_DRIVE_TO_PTR(9, 0),
    },
    {   .action  = ACTION_DRIVE_DETACH_9_1,
        .handler = drive_detach_action,
        .data    = UNIT_DRIVE_TO_PTR(9, 1),
    },
    {   .action  = ACTION_DRIVE_DETACH_10_0,
        .handler = drive_detach_action,
        .data    = UNIT_DRIVE_TO_PTR(10, 0),
    },
    {   .action  = ACTION_DRIVE_DETACH_10_1,
        .handler = drive_detach_action,
        .data    = UNIT_DRIVE_TO_PTR(10, 1),
    },
    {   .action  = ACTION_DRIVE_DETACH_11_0,
        .handler = drive_detach_action,
        .data    = UNIT_DRIVE_TO_PTR(11, 0),
    },
    {   .action  = ACTION_DRIVE_DETACH_11_1,
        .handler = drive_detach_action,
        .data    = UNIT_DRIVE_TO_PTR(11, 1),
    },
    {   .action  = ACTION_DRIVE_DETACH_ALL,
        .handler = drive_detach_all_action,
    },

    /* normal reset */
    {   .action  = ACTION_RESET_DRIVE_8,
        .handler = drive_reset_action,
        .data    = vice_int_to_ptr(8)
    },
    {   .action  = ACTION_RESET_DRIVE_9,
        .handler = drive_reset_action,
        .data    = vice_int_to_ptr(9)
    },
    {   .action  = ACTION_RESET_DRIVE_10,
        .handler = drive_reset_action,
        .data    = vice_int_to_ptr(10)
    },
    {   .action  = ACTION_RESET_DRIVE_11,
        .handler = drive_reset_action,
        .data    = vice_int_to_ptr(11)
    },

    /* reset in configuration mode */
    {   .action  = ACTION_RESET_DRIVE_8_CONFIG,
        .handler = drive_reset_config_action,
        .data    = vice_int_to_ptr(8)
    },
    {   .action  = ACTION_RESET_DRIVE_9_CONFIG,
        .handler = drive_reset_config_action,
        .data    = vice_int_to_ptr(9)
    },
    {   .action  = ACTION_RESET_DRIVE_10_CONFIG,
        .handler = drive_reset_config_action,
        .data    = vice_int_to_ptr(10)
    },
    {   .action  = ACTION_RESET_DRIVE_11_CONFIG,
        .handler = drive_reset_config_action,
        .data    = vice_int_to_ptr(11)
    },

    /* reset in installation mode */
    {   .action  = ACTION_RESET_DRIVE_8_INSTALL,
        .handler = drive_reset_install_action,
        .data    = vice_int_to_ptr(8)
    },
    {   .action  = ACTION_RESET_DRIVE_9_INSTALL,
        .handler = drive_reset_install_action,
        .data    = vice_int_to_ptr(9)
    },
    {   .action  = ACTION_RESET_DRIVE_10_INSTALL,
        .handler = drive_reset_install_action,
        .data    = vice_int_to_ptr(10)
    },
    {   .action  = ACTION_RESET_DRIVE_11_INSTALL,
        .handler = drive_reset_install_action,
        .data    = vice_int_to_ptr(11)
    },

    /* fliplists, one file for all of them */
    FLIPLIST_ACTIONS(8, 0),
    FLIPLIST_ACTIONS(8, 1),
    FLIPLIST_ACTIONS(9, 0),
    FLIPLIST_ACTIONS(9, 1),
    FLIPLIST_ACTIONS(10, 0),
    FLIPLIST_ACTIONS(10, 1),
    FLIPLIST_ACTIONS(11, 0),
    FLIPLIST_ACTIONS(11, 1),
    {   .action  = ACTION_FLIPLIST_LOAD_8_0,
        .handler = sdl_ui_activate_item_action,
        .dialog  = true
    },
    {   .action  = ACTION_FLIPLIST_SAVE_8_0,
        .handler = sdl_ui_activate_item_action,
        .dialog  = true
    },

    UI_ACTION_MAP_TERMINATOR
};


/** \brief  Register drive actions */
void actions_drive_register(void)
{
    ui_actions_register(drive_actions);
}
