/*
 * cocoa_glue.c - VICE side of the native macOS UI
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

#include "vice.h"

#ifdef VICE_COCOA_UI

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "vice_sdl.h"

#include "archdep.h"
#include "autostart.h"
#include "cartridge.h"
#include "charset.h"
#include "crt.h"
#include "imagecontents.h"
#include "diskcontents.h"
#include "tapecontents.h"
#include "tapeport.h"
#include "interrupt.h"
#include "joy.h"
#include "keyboard.h"
#include "attach.h"
#include "diskimage.h"
#include "drive.h"
#include "drive-check.h"
#include "drivecpu.h"
#include "driveimage.h"
#include "drivetypes.h"
#include "machine-drive.h"
#include "fliplist.h"
#include "joystick.h"
#include "lib.h"
#include "log.h"
#include "machine.h"
#include "mainlock.h"
#include "monitor/monitor_binary.h"
#include "menu_common.h"
#include "resources.h"
#include "screenshot.h"
#include "sid.h"
#include "sid-resources.h"
#include "sound.h"
#include "ui.h"
#include "uiactions.h"
#include "uifonts.h"
#include "uihotkeys.h"
#include "uimenu.h"
#include "util.h"
#include "version.h"
#include "vice-event.h"
#include "video.h"
#include "vhkkeysyms.h"
#include "videoarch.h"
#include "vsync.h"

#include "cocoa_bridge.h"
#include "cocoa_glue.h"

#ifdef USE_COREAUDIO
void sound_coreaudio_reserve(int on);           /* arch/shared/sounddrv/soundcoreaudio.c */
int  sound_coreaudio_room(void);
int  sound_coreaudio_gaps(void);
int  sound_coreaudio_store(void);
int  sound_coreaudio_silent(void);
void sound_coreaudio_allow_sleep(int on);
#else
#define sound_coreaudio_reserve(on)
#define sound_coreaudio_room()  -1
#define sound_coreaudio_gaps()  0
#define sound_coreaudio_store() 0
#define sound_coreaudio_silent() 0
#define sound_coreaudio_allow_sleep(on)
#endif

/* ------------------------------------------------------------------ */
/* menu model */

/* copy text, dropping the UI font's private control characters */
static void copy_clean(char *dst, size_t size, const char *src)
{
    size_t n = 0;

    if (src != NULL) {
        while (*src != 0 && (unsigned char)*src <= 0x20) {
            src++;
        }
        for (; *src != 0 && n < size - 1; src++) {
            if ((unsigned char)*src >= 0x20) {
                dst[n++] = *src;
            }
        }
        while (n > 0 && dst[n - 1] == ' ') {
            n--;
        }
    }
    dst[n] = 0;
}

static int vhk_to_unicode(uint32_t sym)
{
    if (sym >= 0x20 && sym < 0x7f) {
        return (int)sym;
    }
    if (sym >= VHK_KEY_F1 && sym < VHK_KEY_F1 + 20) {
        return 0xf704 + (int)(sym - VHK_KEY_F1);    /* NSF1FunctionKey */
    }
    switch (sym) {
        case VHK_KEY_Up:        return 0xf700;
        case VHK_KEY_Down:      return 0xf701;
        case VHK_KEY_Left:      return 0xf702;
        case VHK_KEY_Right:     return 0xf703;
        case VHK_KEY_Insert:    return 0xf727;
        case VHK_KEY_Delete:    return 0xf728;
        case VHK_KEY_Home:      return 0xf729;
        case VHK_KEY_End:       return 0xf72b;
        case VHK_KEY_Page_Up:   return 0xf72c;
        case VHK_KEY_Page_Down: return 0xf72d;
        case VHK_KEY_Escape:    return 0x1b;
        case VHK_KEY_Return:    return 0x0d;
        case VHK_KEY_Tab:       return 0x09;
        case VHK_KEY_BackSpace: return 0x08;
        default:
            return 0;
    }
}

static void hotkey_keys(const ui_action_map_t *map, int *keychar, int *keymod)
{
    *keychar = *keymod = 0;
    if (map != NULL && map->vice_keysym != 0) {
        *keychar = vhk_to_unicode(map->vice_keysym);
        if (map->vice_modmask & (VHK_MOD_COMMAND | VHK_MOD_META | VHK_MOD_SUPER)) {
            *keymod |= CU_MOD_CMD;
        }
        if (map->vice_modmask & VHK_MOD_SHIFT) {
            *keymod |= CU_MOD_SHIFT;
        }
        if (map->vice_modmask & (VHK_MOD_ALT | VHK_MOD_OPTION)) {
            *keymod |= CU_MOD_ALT;
        }
        if (map->vice_modmask & VHK_MOD_CONTROL) {
            *keymod |= CU_MOD_CTRL;
        }
    }
}

void *cu_main_menu(void)
{
    return sdl_ui_get_main_menu();
}

static int cu_count_locked(const void *menu)
{
    const ui_menu_entry_t *m = menu;
    int n = 0;

    if (m != NULL) {
        while (m[n].string != NULL) {
            n++;
        }
    }
    return n;
}

int cu_count(const void *menu)
{
    int result;

    mainlock_obtain();
    result = cu_count_locked(menu);
    mainlock_release();
    return result;
}

/* All selectable entries of the submenu are radio buttons? Some lists are made of
 * "toggles", these can be told by the callback that displays the current value. */
static int is_choice(const ui_menu_entry_t *item)
{
    const ui_menu_entry_t *m = item->data;
    int toggles = item->callback == submenu_radio_callback;
    int n = 0;

    if (m == NULL) {
        return 0;
    }
    for (; m->string != NULL; m++) {
        if (m->type == MENU_ENTRY_TEXT) {
            continue;
        }
        if (m->type != MENU_ENTRY_RESOURCE_RADIO
            && !(m->type == MENU_ENTRY_OTHER_TOGGLE && (m->checked != NULL || toggles))
            && !(m->type == MENU_ENTRY_RESOURCE_TOGGLE && toggles)) {
            return 0;
        }
        n++;
    }
    return n > 1;
}

/* The callbacks of the values tell what they are when they are asked for the text
 * to show, see menu_common.c */
static struct {
    int edit;
    int number;
    int min, max;
    char resource[64];
} noted;

void cocoa_note_edit(int edit, const char *resource, int number, int min, int max)
{
    noted.edit = edit;
    noted.number = number;
    noted.min = min;
    noted.max = max;
    snprintf(noted.resource, sizeof noted.resource, "%s", resource);
}

static void cu_get_locked(void *menu, int idx, cu_item_t *out)
{
    ui_menu_entry_t *item = (ui_menu_entry_t *)menu + idx;
    const char *text;

    memset(out, 0, sizeof *out);
    copy_clean(out->title, sizeof out->title, item->string);
    out->enabled = (item->status == MENU_STATUS_ACTIVE);

    if (item->type == MENU_ENTRY_TEXT) {
        out->kind = out->title[0] == 0 ? CU_SEPARATOR : CU_HEADER;
        out->enabled = 0;
        return;
    }

    noted.edit = CU_EDIT_NONE;
    text = sdl_ui_menu_item_text(item);
    if (text != NULL && strcmp(text, MENU_NOT_AVAILABLE_STRING) == 0) {
        out->enabled = 0;
        text = NULL;
    }

    switch (item->type) {
        case MENU_ENTRY_SUBMENU:
        case MENU_ENTRY_DYNAMIC_SUBMENU:
            out->kind = CU_SUBMENU;
            out->submenu = item->data;
            out->choice = is_choice(item);
            copy_clean(out->value, sizeof out->value, text);
            if (strcmp(out->value, "???") == 0) {
                out->value[0] = 0;
            }
            break;
        case MENU_ENTRY_RESOURCE_TOGGLE:
        case MENU_ENTRY_OTHER_TOGGLE:
            out->kind = item->type == MENU_ENTRY_OTHER_TOGGLE && item->checked != NULL
                ? CU_RADIO : CU_TOGGLE;
            out->checked = (text != NULL);
            break;
        case MENU_ENTRY_RESOURCE_RADIO:
            out->kind = CU_RADIO;
            out->checked = (text != NULL);
            break;
        case MENU_ENTRY_RESOURCE_INT:
        case MENU_ENTRY_RESOURCE_STRING:
            out->kind = CU_VALUE;
            copy_clean(out->value, sizeof out->value, text);
            break;
        default:
            copy_clean(out->value, sizeof out->value, text);
            out->kind = out->value[0] != 0 ? CU_VALUE : CU_ACTION;
            break;
    }

    out->dialog = item->type == MENU_ENTRY_DIALOG || out->kind == CU_VALUE;

    if (noted.edit != CU_EDIT_NONE && (out->kind == CU_VALUE || out->kind == CU_ACTION)) {
        out->edit = noted.edit;
        out->number = noted.number;
        out->min = noted.min;
        out->max = noted.max;
        memcpy(out->resource, noted.resource, sizeof out->resource);
    }

    if (item->action > ACTION_NONE) {
        hotkey_keys(ui_action_map_get(item->action), &out->keychar, &out->keymod);
    }
}

void cu_get(void *menu, int idx, cu_item_t *out)
{
    mainlock_obtain();
    cu_get_locked(menu, idx, out);
    mainlock_release();
}

/* ------------------------------------------------------------------ */
/* activation, deferred to the emulator's own event loop */

static ui_menu_entry_t *pending_menu = NULL;
static int pending_idx;
static char pending_title[200];
static int pending_action = ACTION_NONE;
/* ------------------------------------------------------------------ */
/* settings of this user interface */

static int pause_on_settings, monitor_font_size, monitor_colors;
static char *monitor_font = NULL;
static int settings_open = 0;               /* window */
static int settings_pause = 0;              /* it should be paused for it */

static int double_click_starts;

static int set_double_click_starts(int val, void *param)
{
    double_click_starts = val ? 1 : 0;
    return 0;
}

int cu_double_click_starts(void)
{
    return double_click_starts;
}

static int set_pause_on_settings(int val, void *param)
{
    pause_on_settings = val ? 1 : 0;
    return 0;
}

static int set_monitor_font(const char *val, void *param)
{
    util_string_set(&monitor_font, val);
    co_mon_style();
    return 0;
}

static int set_monitor_font_size(int val, void *param)
{
    if (val < 8 || val > 36) {
        return -1;
    }
    monitor_font_size = val;
    co_mon_style();
    return 0;
}

static int set_monitor_colors(int val, void *param)
{
    if (val < 0 || val >= CU_MON_COLORS) {
        return -1;
    }
    monitor_colors = val;
    co_mon_style();
    return 0;
}

static const resource_int_t cocoa_resources_int[] = {
    { "PauseOnSettings", 0, RES_EVENT_NO, NULL, &pause_on_settings, set_pause_on_settings, NULL },
    { "AutostartOnDoubleClick", 0, RES_EVENT_NO, NULL, &double_click_starts, set_double_click_starts, NULL },
    { "MonitorFontSize", 12, RES_EVENT_NO, NULL, &monitor_font_size, set_monitor_font_size, NULL },
    { "MonitorColors", CU_MON_SYSTEM, RES_EVENT_NO, NULL, &monitor_colors, set_monitor_colors, NULL },
    RESOURCE_INT_LIST_END
};

static const resource_string_t cocoa_resources_string[] = {
    { "MonitorFont", "Menlo", RES_EVENT_NO, NULL, &monitor_font, set_monitor_font, NULL },
    RESOURCE_STRING_LIST_END
};

int cocoa_resources_init(void)
{
    if (resources_register_string(cocoa_resources_string) < 0) {
        return -1;
    }
    return resources_register_int(cocoa_resources_int);
}

const char *cu_monitor_font(int *size, int *colors, int *lines)
{
    *size = monitor_font_size;
    *colors = monitor_colors;
    *lines = -1;                /* no limit */
    resources_get_int("MonitorScrollbackLines", lines);
    return monitor_font != NULL ? monitor_font : "";
}

void cu_settings_open(int open)
{
    settings_open = open;
}

static int settings_changed = 0;

void cu_settings_changed(int changed)
{
    settings_changed = changed;
}

/* the same as "Save current settings", without a message */
int cocoa_resources_save(void)
{
    int result;

    joystick_keep_missing(1);
    result = resources_save(NULL);
    joystick_keep_missing(0);
    return result;
}

void cu_keep(const char * const *resources, int count)
{
    int result = 0;

    if (count > 0) {
        mainlock_obtain();
        result = resources_save_only(resources, count);
        mainlock_release();
    }
    if (result != 0) {
        co_sb_note("The settings could not be saved");
    }
}

void cocoa_save_changes(void)
{
    cocoa_joy_save_maps();
    if (settings_changed) {
        settings_changed = 0;
        if (cocoa_resources_save() != 0) {
            co_sb_note("The settings could not be saved");
        }
    }
}

static void check_settings_pause(void)
{
    int wanted = settings_open && pause_on_settings;

    if (wanted == settings_pause) {
        return;
    }
    if (wanted && ui_pause_active()) {
        return;             /* by the user, and it stays so */
    }
    settings_pause = wanted;
    if (wanted) {
        ui_pause_enable();
    } else {
        ui_pause_disable();
    }
}

static int pending_tde = 0;                 /* unit number */
static void stop_recording(void);
static int pending_stop = 0;                /* recording */
static char *pending_program = NULL;        /* image with a program to start */
static int pending_number = 0, pending_unit = 0, pending_drive = 0;

int cu_autostart(const char *path, int unit, int drive, int number)
{
    if (sdl_menu_state) {
        return 0;
    }
    lib_free(pending_program);
    pending_program = lib_strdup(path);
    pending_number = number;
    pending_unit = unit;
    pending_drive = drive;
    return 1;
}

int cu_request(void *menu, int idx, const char *title)
{
    if (sdl_menu_state || menu == NULL) {
        return 0;
    }
    pending_menu = menu;
    pending_idx = idx;
    snprintf(pending_title, sizeof pending_title, "%s", title);
    return 1;
}

static int cu_slide_locked(const char *resource, int value)
{
    if (sdl_menu_state || resources_set_int(resource, value) < 0) {
        return 0;
    }
    if (machine_class != VICE_MACHINE_VSID) {
        sdl_ui_refresh();
    }
    return 1;
}

int cu_slide(const char *resource, int value)
{
    int result;

    mainlock_obtain();
    result = cu_slide_locked(resource, value);
    mainlock_release();
    return result;
}

static struct {
    int edit;
    int number;
    char *text;
    char resource[64];
} entered;

int cu_enter(const char *resource, int edit, const char *value, int min, int max)
{
    if (sdl_menu_state || entered.edit != CU_EDIT_NONE) {
        return 0;
    }
    if (edit != CU_EDIT_TEXT) {
        char *end;
        long number;

        while (*value == ' ') {
            value++;
        }
        number = strtol(value, &end, 0);
        if (end == value) {
            return 0;
        }
        if (min != max) {
            number = number < min ? min : number > max ? max : number;
        }
        entered.number = (int)number;
    } else {
        entered.text = lib_strdup(value);
    }
    snprintf(entered.resource, sizeof entered.resource, "%s", resource);
    entered.edit = edit;
    return 1;
}

int cu_command(int cmd, int unit, int drive)
{
    int action = ACTION_NONE;

    if (sdl_menu_state) {
        return 0;
    }
    if (cmd == CU_CMD_DRIVE_TDE) {
        pending_tde = unit;
        return 1;
    }
    if (cmd == CU_CMD_STOP_RECORDING) {
        pending_stop = 1;
        return 1;
    }
    switch (cmd) {
        case CU_CMD_RECORD_EVENTS:  action = ACTION_HISTORY_RECORD_START; break;
        case CU_CMD_DRIVE_ATTACH:   action = ui_action_id_drive_attach(unit, drive); break;
        case CU_CMD_DRIVE_DETACH:   action = ui_action_id_drive_detach(unit, drive); break;
        case CU_CMD_DRIVE_RESET:    action = ui_action_id_drive_reset(unit); break;
        case CU_CMD_FLIP_NEXT:      action = ui_action_id_fliplist_next(unit, drive); break;
        case CU_CMD_FLIP_PREVIOUS:  action = ui_action_id_fliplist_previous(unit, drive); break;
        case CU_CMD_FLIP_ADD:       action = ui_action_id_fliplist_add(unit, drive); break;
        case CU_CMD_FLIP_REMOVE:    action = ui_action_id_fliplist_remove(unit, drive); break;
        case CU_CMD_FLIP_CLEAR:     action = ui_action_id_fliplist_clear(unit, drive); break;
        case CU_CMD_FLIP_LOAD:      action = ACTION_FLIPLIST_LOAD_8_0; break;
        case CU_CMD_FLIP_SAVE:      action = ACTION_FLIPLIST_SAVE_8_0; break;
        case CU_CMD_TAPE_ATTACH:    action = ACTION_TAPE_ATTACH_1; break;
        case CU_CMD_TAPE_DETACH:    action = ACTION_TAPE_DETACH_1; break;
        case CU_CMD_TAPE_PLAY:      action = ACTION_TAPE_PLAY_1; break;
        case CU_CMD_TAPE_STOP:      action = ACTION_TAPE_STOP_1; break;
        case CU_CMD_TAPE_REWIND:    action = ACTION_TAPE_REWIND_1; break;
        case CU_CMD_TAPE_FFWD:      action = ACTION_TAPE_FFWD_1; break;
        case CU_CMD_TAPE_RECORD:    action = ACTION_TAPE_RECORD_1; break;
        case CU_CMD_TAPE_RESETCNT:  action = ACTION_TAPE_RESET_COUNTER_1; break;
        case CU_CMD_WARP:           action = ACTION_WARP_MODE_TOGGLE; break;
        case CU_CMD_PAUSE:          action = ACTION_PAUSE_TOGGLE; break;
        case CU_CMD_JOY_SWAP:       action = ACTION_SWAP_CONTROLPORT_TOGGLE; break;
        case CU_CMD_JOY_KEYSET:     action = ACTION_KEYSET_JOYSTICK_TOGGLE; break;
        case CU_CMD_SCREENSHOT:     action = ACTION_SCREENSHOT_QUICKSAVE; break;
        default: break;
    }
    if (action <= ACTION_NONE) {
        return 0;
    }
    pending_action = action;
    return 1;
}

/* ------------------------------------------------------------------ */
/* fliplists */

static char *pending_flip = NULL;           /* image to attach */
static int pending_flip_unit, pending_flip_drive;

char *cu_flip_list(int unit, int drive, int *current)
{
    unsigned int list = (unsigned int)FLIPLIST_OF(unit, drive);
    const char *head = fliplist_contains(list) ? fliplist_get_head(list) : NULL;
    fliplist_t it;
    size_t size = 1;
    char *text;
    int n = 0;

    *current = -1;
    for (it = fliplist_init_iterate(list); it != NULL; it = fliplist_next_iterate(list)) {
        size += strlen(fliplist_get_image(it)) + 1;
    }
    text = malloc(size);
    if (text == NULL) {
        return NULL;
    }
    text[0] = 0;
    for (it = fliplist_init_iterate(list); it != NULL; it = fliplist_next_iterate(list)) {
        if (fliplist_get_image(it) == head) {
            *current = n;
        }
        if (n++ > 0) {
            strcat(text, "\n");
        }
        strcat(text, fliplist_get_image(it));
    }
    return text;
}

int cu_flip_attach(int unit, int drive, const char *path)
{
    if (sdl_menu_state) {
        return 0;
    }
    util_string_set(&pending_flip, path);
    pending_flip_unit = unit;
    pending_flip_drive = drive;
    return 1;
}

int cu_flip_add(int unit, int drive, const char *path)
{
    return fliplist_add_file((unsigned int)FLIPLIST_OF(unit, drive), path) ? 1 : 0;
}

int cocoa_drive_changed = 0;

/* a drive for this kind of image, 0: none */
static int drive_type_for(unsigned int image, unsigned int dnr)
{
    /* the drives of the PET and CBM-II come last, they are only there with an IEEE-488 bus */
    static const int single[] = { DRIVE_TYPE_1541II, DRIVE_TYPE_1541, DRIVE_TYPE_4040, DRIVE_TYPE_2031, 0 };
    static const int two_sided[] = { DRIVE_TYPE_1571, DRIVE_TYPE_1571CR, 0 };
    int wanted = drive_image_type_to_drive_type(image);
    const int *list = image == DISK_IMAGE_TYPE_D71 || image == DISK_IMAGE_TYPE_G71 ? two_sided : NULL;

    if (image == DISK_IMAGE_TYPE_D64 || image == DISK_IMAGE_TYPE_G64 || image == DISK_IMAGE_TYPE_P64) {
        list = single;
    }
    if (list == NULL) {
        return wanted != DRIVE_TYPE_NONE && drive_check_type((unsigned int)wanted, dnr) ? wanted : 0;
    }
    while (*list != 0 && !drive_check_type((unsigned int)*list, dnr)) {
        list++;
    }
    return *list;
}

int cocoa_attach_disk(unsigned int unit, unsigned int drive, const char *path)
{
    struct disk_image_s *image;
    const drive_type_info_t *info;
    const char *name;
    char text[400];
    int before = 0, type, emulated = 0;

    cocoa_drive_changed = 0;
    if (file_system_attach_disk(unit, drive, path) < 0) {
        return -1;
    }
    image = file_system_get_image(unit, drive);
    resources_get_int_sprintf("Drive%uType", &before, unit);
    if (image == NULL || before == DRIVE_TYPE_NONE || drive_check_image_format(image->type, unit - 8) >= 0) {
        return 0;
    }
    type = drive_type_for(image->type, unit - 8);
    if (type == 0) {
        snprintf(text, sizeof text, "Drive %u can't read this kind of disk image", unit);
        co_sb_note(text);
        cocoa_drive_changed = 1;
        return 1;
    }
    /* like autostart does it */
    if (resources_set_int_sprintf("Drive%uType", type, unit) < 0) {
        return 0;
    }
    file_system_detach_disk(unit, drive);
    if (file_system_attach_disk(unit, drive, path) < 0) {
        return -1;
    }
    resources_get_int_sprintf("Drive%uTrueEmulation", &emulated, unit);
    if (emulated) {
        drive_cpu_trigger_reset(unit - 8);
    }

    for (info = machine_drive_get_type_info_list(); info->name != NULL && info->id != type; info++) {
    }
    name = strrchr(path, '/');
    snprintf(text, sizeof text, "Drive %u is now a %s: %s", unit, info->name != NULL ? info->name : "different one",
             name != NULL ? name + 1 : path);
    co_sb_note(text);
    co_state_changed();
    cocoa_drive_changed = 1;
    return 1;
}

static void set_list(unsigned int list, const char *text)
{
    char *copy = lib_strdup(text), *line = copy, *end;

    fliplist_clear_list(list);
    while (line != NULL) {
        end = strchr(line, '\n');
        if (end != NULL) {
            *end++ = 0;
        }
        if (line[0] != 0) {
            fliplist_add_file(list, line);
        }
        line = end;
    }
    lib_free(copy);
}

void cu_flip_set(int unit, int drive, const char *text)
{
    set_list((unsigned int)FLIPLIST_OF(unit, drive), text);
    co_state_changed();
}

/* The file may have lists for several drives. This drive's is taken, or else the first one. */
char *cu_flip_read(const char *file, int unit, int drive)
{
    char *before[8], *result = NULL, *other = NULL;
    int i, current;

    for (i = 0; i < 8; i++) {
        before[i] = cu_flip_list(8 + (i & 3), i >> 2, &current);
    }
    if (fliplist_load_list(FLIPLIST_ALL_UNITS, file, 0) == 0) {
        result = cu_flip_list(unit, drive, &current);
        for (i = 0; i < 8 && result != NULL && result[0] == 0; i++) {
            other = cu_flip_list(8 + (i & 3), i >> 2, &current);
            if (other != NULL) {
                free(result);
                result = other;
            }
        }
    }
    for (i = 0; i < 8; i++) {
        set_list((unsigned int)FLIPLIST_OF(8 + (i & 3), i >> 2), before[i] != NULL ? before[i] : "");
        free(before[i]);
    }
    return result;
}

int cu_flip_write(const char *file, int unit, int drive, const char *text)
{
    unsigned int list = (unsigned int)FLIPLIST_OF(unit, drive);
    int current, result;
    char *before = cu_flip_list(unit, drive, &current);

    set_list(list, text);
    result = fliplist_save_list(list, file);
    set_list(list, before != NULL ? before : "");
    free(before);
    return result == 0;
}

const char *cu_flip_image(int unit, int drive)
{
    return file_system_get_disk_name((unsigned int)unit, (unsigned int)drive);
}

int cu_dual_drive(int unit)
{
    return drive_is_dualdrive_by_devnr((unsigned int)unit) ? 1 : 0;
}

/* ------------------------------------------------------------------ */
/* true drive emulation */

int cu_true_drive(int unit)
{
    int tde = 0;

    if (resources_get_int_sprintf("Drive%iTrueEmulation", &tde, unit) < 0) {
        return 0;
    }
    return tde ? 1 : 0;
}

static void toggle_true_drive(int unit)
{
    int on = !cu_true_drive(unit);
    char note[80];

    if (!on) {
        int trap = 0, bus = 0;

        /* without any virtual device the drive would be gone completely */
        resources_get_int_sprintf("TrapDevice%i", &trap, unit);
        resources_get_int_sprintf("BusDevice%i", &bus, unit);
        if (!trap && !bus) {
            resources_set_int_sprintf("TrapDevice%i", 1, unit);
        }
    }
    if (resources_set_int_sprintf("Drive%iTrueEmulation", on, unit) < 0) {
        co_sb_note("True drive emulation could not be changed");
        return;
    }
    snprintf(note, sizeof note, "Drive %d: true drive emulation %s", unit, on ? "on" : "off");
    co_sb_note(note);
}

/* A drive stays in the status bar when its true emulation is switched off, so
 * that it can be used and switched on again from there. */
int cocoa_drive_state(int number, int enabled)
{
    static int seen[4] = { 1, 0, 0, 0 };
    int type = 0;

    if (number < 0 || number > 3) {
        return 0;
    }
    if (enabled) {
        seen[number] = 1;
        return 1;
    }
    if (!seen[number] || resources_get_int_sprintf("Drive%iType", &type, number + 8) < 0 || type == 0) {
        return 0;
    }
    return 2;
}

/* ------------------------------------------------------------------ */
/* joysticks and recording */

int cu_joy_swapped(void)
{
    int on = 0;

    resources_get_int("JoysticksAreSwapped", &on);
    return on ? 1 : 0;
}

int cu_joy_keyset(void)
{
    int on = 0;

    resources_get_int("KeySetEnable", &on);
    return on ? 1 : 0;
}

static void stop_recording(void)
{
    if (event_record_active()) {
        event_record_stop();
    }
    if (screenshot_is_recording()) {
        screenshot_stop_recording();
    }
    if (sound_is_recording()) {
        sound_stop_recording();
    }
}

/* for each frame, and all the time while the emulation is paused */
void cocoa_show_recording(void)
{
    co_sb_recording(event_record_active() ? CO_REC_EVENTS
                    : screenshot_is_recording() ? CO_REC_VIDEO
                    : sound_is_recording() ? CO_REC_SOUND : CO_REC_NONE);
}

/* ------------------------------------------------------------------ */
/* volume, filter and picture controls */

/* returns the entry, or NULL if there is no such resource in this emulator */
static cu_level_t *add_level(cu_level_t *out, int *count, const char *title, const char *prefix, const char *resource,
                             int min, int max, double low, double high, const char *format)
{
    cu_level_t *level = out + *count;

    snprintf(level->resource, sizeof level->resource, "%s%s", prefix, resource);
    if (*count >= CU_LEVELS_MAX || resources_query_type(level->resource) != RES_INTEGER
        || resources_get_int(level->resource, &level->value) < 0) {
        return NULL;
    }
    level->standard = level->value;
    resources_get_default_value(level->resource, &level->standard);
    snprintf(level->title, sizeof level->title, "%s", title);
    snprintf(level->format, sizeof level->format, "%s", format);
    level->min = min;
    level->max = max;
    level->low = low;
    level->high = high;
    level->power = 1;
    level->enabled = 1;
    (*count)++;
    return level;
}

static const char *chip_name(void)
{
    if (machine_class == VICE_MACHINE_VSID || sdl_active_canvas == NULL
        || sdl_active_canvas->videoconfig == NULL) {
        return NULL;
    }
    return sdl_active_canvas->videoconfig->chip_name;
}

int cu_crt_filter(char *resource, size_t size)
{
    const char *chip = chip_name();
    int filter = 0;

    if (chip == NULL) {
        return -1;
    }
    snprintf(resource, size, "%sFilter", chip);
    if (resources_get_int(resource, &filter) < 0) {
        return -1;
    }
    return filter == VIDEO_FILTER_CRT ? 1 : 0;
}

static int sound_levels(cu_level_t *out)
{
    int n = 0, cart = 1, engine = -1, model = 0;
    cu_level_t *level;

    add_level(out, &n, "Volume", "", "SoundVolume", 0, 100, 0, 100, "%.0f%%");
    level = add_level(out, &n, "CB2 low pass", "", "CB2Lowpass", 1, 48000, 1, 48000, "%.0f");
    if (level != NULL) {
        level->power = 3.81184;     /* the default is at three quarters */
    }

    /* the SID is an option in some machines */
    if (resources_query_type("SidCart") == RES_INTEGER) {
        resources_get_int("SidCart", &cart);
    }
    level = add_level(out, &n, "Datasette", "", "DatasetteSoundVolume", 0, 4096, 0, 100, "%.0f%%");
    if (level != NULL) {
        int on = 0, device = 0;

        resources_get_int("DatasetteSound", &on);
        resources_get_int("TapePort1Device", &device);
        level->enabled = on && device == TAPEPORT_DEVICE_DATASETTE;
    }
    if (!cart || resources_query_type("SidEngine") != RES_INTEGER) {
        return n;
    }
    resources_get_int("SidEngine", &engine);
    resources_get_int("SidModel", &model);
    model = model == SID_MODEL_8580 || model == SID_MODEL_8580D;

#ifdef HAVE_RESID
    if (engine == SID_ENGINE_RESID && !model) {
        add_level(out, &n, "Filter passband", "SidResid", "Passband", RESID_6581_PASSBAND_MIN, RESID_6581_PASSBAND_MAX,
                  RESID_6581_PASSBAND_MIN, RESID_6581_PASSBAND_MAX, "%.0f%%");
        add_level(out, &n, "Filter gain", "SidResid", "Gain", RESID_6581_FILTER_GAIN_MIN, RESID_6581_FILTER_GAIN_MAX,
                  RESID_6581_FILTER_GAIN_MIN, RESID_6581_FILTER_GAIN_MAX, "%.0f%%");
        add_level(out, &n, "Filter bias", "SidResid", "FilterBias", RESID_6581_FILTER_BIAS_MIN, RESID_6581_FILTER_BIAS_MAX,
                  -5, 5, "%+.2f mV");
    }
#ifdef HAVE_NEW_8580_FILTER
    if (engine == SID_ENGINE_RESID && model) {
        add_level(out, &n, "Filter passband", "SidResid8580", "Passband", RESID_8580_PASSBAND_MIN, RESID_8580_PASSBAND_MAX,
                  RESID_8580_PASSBAND_MIN, RESID_8580_PASSBAND_MAX, "%.0f%%");
        add_level(out, &n, "Filter gain", "SidResid8580", "Gain", RESID_8580_FILTER_GAIN_MIN, RESID_8580_FILTER_GAIN_MAX,
                  RESID_8580_FILTER_GAIN_MIN, RESID_8580_FILTER_GAIN_MAX, "%.0f%%");
        add_level(out, &n, "Filter bias", "SidResid8580", "FilterBias", RESID_8580_FILTER_BIAS_MIN, RESID_8580_FILTER_BIAS_MAX,
                  -5, 5, "%+.2f mV");
    }
#endif
#endif
#ifdef HAVE_RESIDFP
    if (engine == SID_ENGINE_RESIDFP) {
        if (model) {
            add_level(out, &n, "Filter curve", "SidResid8580", "FilterCurve",
                      RESIDFP_8580_FILTER_CURVE_MIN, RESIDFP_8580_FILTER_CURVE_MAX, 0, 1, "%.2f");
        } else {
            add_level(out, &n, "Filter curve", "SidResid6581", "FilterCurve",
                      RESIDFP_6581_FILTER_CURVE_MIN, RESIDFP_6581_FILTER_CURVE_MAX, 0, 1, "%.2f");
            add_level(out, &n, "Filter range", "SidResid6581", "FilterRange",
                      RESIDFP_6581_FILTER_RANGE_MIN, RESIDFP_6581_FILTER_RANGE_MAX, 0, 1, "%.2f");
        }
        add_level(out, &n, "Mixed waveforms", "SidResid", "CombinedWaveformStrength",
                  RESIDFP_COMBINED_WAVEFORM_STRENGTH_MIN, RESIDFP_COMBINED_WAVEFORM_STRENGTH_MAX, 0, 2, "%.0f");
    }
#endif
    return n;
}

static int picture_levels(cu_level_t *out)
{
    const char *chip = chip_name();
    char filter[64];
    int n = 0, i, standard = MACHINE_SYNC_PAL, colors, crt = cu_crt_filter(filter, sizeof filter);

    if (chip == NULL) {
        return 0;
    }
    if (resources_query_type("MachineVideoStandard") == RES_INTEGER) {
        resources_get_int("MachineVideoStandard", &standard);
    }
    add_level(out, &n, "Brightness", chip, "ColorBrightness", 0, 2000, 0, 200, "%.0f%%");
    add_level(out, &n, "Contrast", chip, "ColorContrast", 0, 2000, 0, 200, "%.0f%%");
    add_level(out, &n, "Saturation", chip, "ColorSaturation", 0, 2000, 0, 200, "%.0f%%");
    add_level(out, &n, "Tint", chip, "ColorTint", 0, 2000, -25, 25, "%+.1f%%");
    add_level(out, &n, "Gamma", chip, "ColorGamma", 0, 4000, 0, 4, "%.2f");
    colors = n;
    add_level(out, &n, "Blur", chip, "PALBlur", 0, 1000, 0, 100, "%.0f%%");
    add_level(out, &n, "Scan lines", chip, "PALScanLineShade", 0, 1000, 0, 100, "%.0f%%");
    if (machine_class != VICE_MACHINE_PET && machine_class != VICE_MACHINE_CBM6x0
        && standard != MACHINE_SYNC_NTSC && standard != MACHINE_SYNC_NTSCOLD) {
        add_level(out, &n, "Odd line phase", chip, "PALOddLinePhase", 0, 2000, -25, 25, "%+.1f\302\260");
        add_level(out, &n, "Odd line offset", chip, "PALOddLineOffset", 0, 2000, -50, 50, "%+.0f%%");
    }
    for (i = colors; i < n; i++) {
        out[i].enabled = crt == 1;
    }
    return n;
}

static int cu_levels_locked(int kind, cu_level_t *out)
{
    return kind == CU_LEVELS_SOUND ? sound_levels(out) : picture_levels(out);
}

int cu_levels(int kind, cu_level_t *out)
{
    int result;

    mainlock_obtain();
    result = cu_levels_locked(kind, out);
    mainlock_release();
    return result;
}

int cocoa_live_resize = 0;

void cu_live_resize(int active)
{
    if (active != cocoa_live_resize) {
        cocoa_live_resize = active;
        /* if the emulation stands still meanwhile, only the picture is redrawn */
        if (active) {
            memset(&cocoa_busy, 0, sizeof cocoa_busy);
            cocoa_busy.lowest_store = 9999;
            cocoa_busy.start = SDL_GetTicks();
            cocoa_busy.gaps = sound_coreaudio_gaps();
            cu_menu_begin();
        } else {
            cu_menu_end();
            log_message(LOG_DEFAULT, "Resized for %d ms: %d sizes, %d frames, %d pictures, %d left out. Longest: frame %d ms, "
                        "picture %d ms, between frames %d ms. Sound: at least %d ms in store, %d gaps.",
                        (int)(SDL_GetTicks() - cocoa_busy.start), cocoa_busy.sizes, cocoa_busy.steps, cocoa_busy.pictures,
                        cocoa_busy.skipped, cocoa_busy.longest_step, cocoa_busy.longest_picture, cocoa_busy.longest_pause,
                        cocoa_busy.lowest_store, sound_coreaudio_gaps() - cocoa_busy.gaps);
        }
    }
}

/* keyboard shortcuts ask the same as the menus */
int cocoa_confirm_action(int action)
{
    switch (action) {
        case ACTION_SETTINGS_DEFAULT:   return co_confirm("Restore default settings");
        case ACTION_HOTKEYS_DEFAULT:    return co_confirm("Load default hotkeys");
        case ACTION_HOTKEYS_CLEAR:      return co_confirm("Clear hotkeys");
        case ACTION_FLIPLIST_CLEAR_8_0:
        case ACTION_FLIPLIST_CLEAR_8_1:
        case ACTION_FLIPLIST_CLEAR_9_0:
        case ACTION_FLIPLIST_CLEAR_9_1:
        case ACTION_FLIPLIST_CLEAR_10_0:
        case ACTION_FLIPLIST_CLEAR_10_1:
        case ACTION_FLIPLIST_CLEAR_11_0:
        case ACTION_FLIPLIST_CLEAR_11_1: return co_confirm("Clear fliplist");
        default: return 1;
    }
}

void cocoa_run_pending(void)
{
    if (sdl_menu_state) {
        pending_menu = NULL;
        pending_action = ACTION_NONE;
        pending_tde = 0;
        pending_stop = 0;
        lib_free(pending_program);
        pending_program = NULL;
        entered.edit = CU_EDIT_NONE;
        lib_free(entered.text);
        entered.text = NULL;
        return;
    }

    check_settings_pause();

    if (entered.edit != CU_EDIT_NONE) {
        int result = entered.edit == CU_EDIT_TEXT
            ? resources_set_value_string(entered.resource, entered.text)
            : resources_set_int(entered.resource, entered.number);

        entered.edit = CU_EDIT_NONE;
        lib_free(entered.text);
        entered.text = NULL;
        if (result < 0) {
            co_sb_note("This value could not be set");
        }
        co_state_changed();
    }

    if (pending_flip != NULL) {
        char *path = pending_flip;

        pending_flip = NULL;
        if (cocoa_attach_disk((unsigned int)pending_flip_unit, (unsigned int)pending_flip_drive, path) < 0) {
            co_sb_note("The disk image could not be attached");
        } else if (!cocoa_drive_changed) {
            char note[400];
            const char *name = strrchr(path, '/');

            snprintf(note, sizeof note, "Drive %d: %s", pending_flip_unit, name != NULL ? name + 1 : path);
            co_sb_note(note);
        }
        lib_free(path);
        co_state_changed();
    }

    if (pending_tde != 0) {
        int unit = pending_tde;

        pending_tde = 0;
        toggle_true_drive(unit);
        co_state_changed();
    }

    if (pending_stop) {
        pending_stop = 0;
        stop_recording();
        co_state_changed();
    }

    if (pending_program != NULL) {
        char *path = pending_program;
        unsigned int number = (unsigned int)pending_number;
        int result;

        pending_program = NULL;
        ui_pause_disable();
        result = pending_unit == 1 ? autostart_tape(path, NULL, number, AUTOSTART_MODE_RUN, TAPEPORT_PORT_1)
            : autostart_disk(pending_unit, pending_drive, path, NULL, number, AUTOSTART_MODE_RUN);
        if (result < 0) {
            co_sb_note("The program could not be started");
        }
        lib_free(path);
    }

    if (pending_action > ACTION_NONE) {
        int action = pending_action;
        ui_action_map_t *map = ui_action_map_get(action);

        pending_action = ACTION_NONE;
        if (ui_pause_active() && map != NULL && map->dialog) {
            /* dialogs run from a CPU trap, which never triggers while paused */
            sdl_pause_state = 1;
            ui_pause_disable();
        }
        ui_action_trigger(action);
        co_state_changed();
    }

    if (pending_menu != NULL) {
        ui_menu_entry_t *item = NULL;
        char title[sizeof pending_title];

        /* some menus are rebuilt at runtime, make sure it's still the same */
        if (pending_idx < cu_count(pending_menu)) {
            item = pending_menu + pending_idx;
            copy_clean(title, sizeof title, item->string);
            if (strcmp(title, pending_title) != 0) {
                item = NULL;
            }
        }
        pending_menu = NULL;

        if (item != NULL) {
            sdl_ui_menu_activate_native(item);
        }
        co_state_changed();
    }

    /* after the last change was made */
    if (!settings_open && !cocoa_joy_window_open()) {
        cocoa_save_changes();
    }
}

/* ------------------------------------------------------------------ */
/* modal state */

static int modal_nesting = 0;

void cu_flush_keys(void)
{
    SDL_FlushEvents(SDL_KEYDOWN, SDL_TEXTINPUT);
    keyboard_key_clear();
}

/* with its own thread the music goes on */
void cu_modal_begin(void)
{
    if (mainlock_is_threaded()) {
        return;
    }
    if (modal_nesting++ == 0) {
        co_watch_modal(1);
        if (!sdl_menu_state) {
            vsync_suspend_speed_eval();
            sound_suspend();
        }
    }
}

void cu_modal_end(void)
{
    if (mainlock_is_threaded()) {
        return;
    }
    if (--modal_nesting == 0) {
        co_watch_modal(0);
        cu_flush_keys();
        if (!sdl_menu_state && !vsync_get_warp_mode() && !ui_pause_active()) {
            sound_resume();
        }
    }
}

int cu_modal_active(void)
{
    return modal_nesting > 0;
}


#define FRAME_MS    25                          /* a bit more than one needs */

static int menus_open = 0;

busy_stats_t cocoa_busy;

int cu_menus_open(void)
{
    return menus_open > 0;
}

/* time for the emulation to do a frame, without having to wait in it? */
int cu_frame_due(void)
{
    static Uint32 last = 0;
    int room;

    if (ui_pause_active()) {
        /* nothing to do, but another program may want to start something */
        if (SDL_GetTicks() - last < 100) {
            return 0;
        }
        last = SDL_GetTicks();
        return 1;
    }
    if (vsync_get_warp_mode()) {
        return 1;
    }
    room = sound_coreaudio_room();
    if (room >= 0 && sound_coreaudio_store() < cocoa_busy.lowest_store) {
        cocoa_busy.lowest_store = sound_coreaudio_store();
    }
    return room >= 0 ? room >= FRAME_MS : vsync_frame_due();
}

/* The emulation goes on meanwhile. AppKit needs more time than the sound has in store when
 * it opens a menu or changes the size of a window, so the emulation runs ahead first. */
static void run_ahead(void)
{
    Uint32 start = SDL_GetTicks();

    sound_coreaudio_reserve(1);
    cocoa_wait_for_display(0);
    if (sound_coreaudio_room() < 0 || ui_pause_active() || vsync_get_warp_mode()) {
        return;
    }
    vsync_skip_all = true;
    while (SDL_GetTicks() - start < 80 && cocoa_step()) {
    }
    vsync_skip_all = false;
}

void cu_menu_begin(void)
{
    if (!cocoa_is_split()) {
        cu_modal_begin();
    } else if (menus_open++ == 0) {
        run_ahead();
    }
}

void cu_menu_end(void)
{
    if (!cocoa_is_split()) {
        cu_modal_end();
    } else {
        if (menus_open > 0 && --menus_open == 0) {
            sound_coreaudio_reserve(0);
            cocoa_wait_for_display(1);
        }
        cu_flush_keys();        /* the menu has got them, also when they were released */
    }
}

void cu_yield_begin(void)
{
    mainlock_yield_begin();
}

void cu_yield_end(void)
{
    mainlock_yield_end();
}

int cu_start_waiting(void)
{
    return monitor_binary_autostart_waiting() ? 1 : 0;
}

int cu_quit_pending(void)
{
    return SDL_HasEvent(SDL_QUIT) ? 1 : 0;
}

/* ------------------------------------------------------------------ */
/* information */

const char *cu_machine_name(void)
{
    return machine_class == VICE_MACHINE_C64SC ? "C64 (x64sc)" : machine_get_name();
}

const char *cu_version(void)
{
    return VERSION;
}

char *cu_image_listing(const char *path)
{
    image_contents_t *contents;
    image_contents_file_list_t *entry;
    char *str, *out;
    size_t len = 0, size = 1024;

    contents = tapecontents_read(path);
    if (contents == NULL) {
        contents = diskcontents_filesystem_read(path);
    }
    if (contents == NULL) {
        return NULL;
    }

    out = malloc(size);
    out[0] = 0;

#define APPEND(s) do {                                  \
        size_t l = strlen(s);                           \
        if (len + l + 2 > size) {                       \
            size = (len + l + 2) * 2;                   \
            out = realloc(out, size);                   \
        }                                               \
        memcpy(out + len, (s), l);                      \
        len += l;                                       \
        out[len++] = '\n';                              \
        out[len] = 0;                                   \
    } while (0)

    str = image_contents_to_string(contents, IMAGE_CONTENTS_STRING_ASCII);
    APPEND(str);
    lib_free(str);
    for (entry = contents->file_list; entry != NULL; entry = entry->next) {
        str = image_contents_file_to_string(entry, IMAGE_CONTENTS_STRING_ASCII);
        APPEND(str);
        lib_free(str);
    }
    if (contents->blocks_free >= 0) {
        char tmp[40];

        snprintf(tmp, sizeof tmp, "%d BLOCKS FREE.", contents->blocks_free);
        APPEND(tmp);
    } else {
        APPEND("");
    }
#undef APPEND
    image_contents_destroy(contents);
    return out;
}

/* the header and the chips of a cartridge image, one item in a line:
 * "label<TAB>value", "=type<TAB>bank<TAB>address<TAB>size" for a chip, or "!text" */
char *cu_cart_info(const char *path)
{
    static const struct {
        const char *tag, *name;
        int machine;
    } tags[] = {
        { "C64 CARTRIDGE   ", "C64", VICE_MACHINE_C64 },
        { "C128 CARTRIDGE  ", "C128", VICE_MACHINE_C128 },
        { "CBM2 CARTRIDGE  ", "CBM-II", VICE_MACHINE_CBM6x0 },
        { "VIC20 CARTRIDGE ", "VIC-20", VICE_MACHINE_VIC20 },
        { "PLUS4 CARTRIDGE ", "Plus/4", VICE_MACHINE_PLUS4 },
    };
    static const char *const chips[] = { "ROM", "RAM", "Flash", "EEPROM" };
    const char *machine = NULL;
    uint8_t start[16];
    size_t len = 0, size = 1024, i, got;
    char *out;
    long length;
    FILE *fd = fopen(path, "rb");

    if (fd == NULL) {
        return NULL;
    }
    out = malloc(size);
    out[0] = 0;

#define LINE(...) do {                                          \
        char *line = lib_msprintf(__VA_ARGS__);                 \
        size_t n = strlen(line);                                \
        if (len + n + 2 > size) {                               \
            size = (len + n) * 2 + 2;                           \
            out = realloc(out, size);                           \
        }                                                       \
        memcpy(out + len, line, n);                             \
        len += n;                                               \
        out[len++] = '\n';                                      \
        out[len] = 0;                                           \
        lib_free(line);                                         \
    } while (0)

    got = fread(start, 1, sizeof start, fd);
    fseek(fd, 0, SEEK_END);
    length = ftell(fd);
    fclose(fd);

    for (i = 0; got == sizeof start && i < sizeof tags / sizeof tags[0]; i++) {
        if (memcmp(start, tags[i].tag, sizeof start) == 0) {
            machine = tags[i].name;
        }
    }

    if (machine == NULL) {
        LINE("Format\tRaw image, without a header");
        LINE("Size\t%ld bytes", length);
        if (length > 2 && length % 1024 == 2) {
            LINE("Address\t$%04X", start[0] + start[1] * 256u);
        }
    } else if (!crt_probe(path)) {
        LINE("Machine\t%s", machine);
        LINE("!This cartridge can't be used in this emulator.");
    } else {
        crt_header_t header;
        crt_chip_header_t chip;
        unsigned long total = 0;
        int count = 0;

        fd = crt_open(path, &header);
        if (fd != NULL) {
            const cartridge_info_t *info = cartridge_get_info_list();
            int id = header.type, found = 0;
            char name[33];

            memcpy(name, header.name, 32);
            name[32] = 0;
            if (machine_class == VICE_MACHINE_C128 && header.machine == VICE_MACHINE_C128) {
                id = CARTRIDGE_C128_MAKEID(id);
            }
            copy_clean(name, sizeof name, header.name);
            LINE("Name\t%s", name[0] != 0 ? name : "-");
            LINE("Machine\t%s", machine);
            for (; id != 0 && info != NULL && info->name != NULL; info++) {
                if (info->crtid == id && !found) {
                    LINE("Type\t%s (%d)", info->name, (int)header.type);
                    found = 1;
                }
            }
            if (!found) {
                if (header.type == 0) {
                    LINE("Type\tGeneric cartridge");
                } else {
                    LINE("Type\t%d", (int)header.type);
                }
            }
            if (header.subtype != 0) {
                LINE("Revision\t%d", (int)header.subtype);
            }
            if (header.machine == VICE_MACHINE_C64) {
                LINE("EXROM\t%s", header.exrom ? "high" : "low");
                LINE("GAME\t%s", header.game ? "high" : "low");
            }
            while (count < 1024 && crt_read_chip_header(&chip, fd) == 0) {
                long next = ftell(fd) + (long)chip.size + (long)chip.skip;

                LINE("=%s\t%u\t$%04X\t%u kB", chip.type < 4 ? chips[chip.type] : "?",
                     (unsigned int)chip.bank, (unsigned int)chip.start, (unsigned int)(chip.size + 1023) / 1024);
                total += chip.size;
                count++;
                if (next > length || fseek(fd, next, SEEK_SET) != 0) {
                    if (next > length) {
                        LINE("!The file is shorter than it should be.");
                    }
                    break;
                }
            }
            LINE("Contents\t%d chip%s, %lu kB", count, count == 1 ? "" : "s", (total + 1023) / 1024);
            fclose(fd);
        }
    }
#undef LINE
    return out;
}

/* ------------------------------------------------------------------ */
/* keyboard shortcuts */

static uint32_t unicode_to_vhk(int c)
{
    uint32_t sym;

    if (c >= 0x20 && c < 0x7f) {
        return (uint32_t)c;
    }
    if (c >= 0xf704 && c < 0xf704 + 20) {
        return VHK_KEY_F1 + (uint32_t)(c - 0xf704);
    }
    /* the others, from the same list as in the other direction */
    for (sym = 0xff00; c != 0 && sym <= 0xffff; sym++) {
        if (vhk_to_unicode(sym) == c) {
            return sym;
        }
    }
    return 0;
}

int cu_hotkeys(cu_hotkey_t **list)
{
    ui_action_info_t *info = ui_action_get_info_list();
    int i, n = 0, count = 0;

    while (info[n].name != NULL) {
        n++;
    }
    *list = calloc((size_t)n + 1, sizeof **list);
    for (i = 0; i < n; i++) {
        const ui_action_map_t *map = ui_action_map_get(info[i].id);
        cu_hotkey_t *out = *list + count;

        /* only what this user interface can do; quitting belongs to macOS */
        if (map == NULL || map->handler == NULL || info[i].id == ACTION_QUIT
            || (map->handler == sdl_ui_activate_item_action && map->menu_item[0] == NULL)
            || strncmp(info[i].name, "hotkeys-", 8) == 0) {
            continue;
        }
        out->action = info[i].id;
        snprintf(out->name, sizeof out->name, "%s", info[i].name);
        snprintf(out->title, sizeof out->title, "%s", info[i].desc);
        hotkey_keys(map, &out->keychar, &out->keymod);
        count++;
    }
    lib_free(info);
    return count;
}

int cu_hotkey_of(const char *name, int *keymod)
{
    int keychar;

    hotkey_keys(ui_action_map_get(ui_action_get_id(name)), &keychar, keymod);
    return keychar;
}

int cu_hotkey_possible(int keychar)
{
    uint32_t sym = unicode_to_vhk(keychar);

    return sym != 0 && ui_hotkeys_arch_keysym_to_arch(sym) != 0;
}

int cu_hotkey_owner(int keychar, int keymod, char *title, size_t size)
{
    int action;

    for (action = ACTION_NONE + 1; action < ACTION_ID_COUNT; action++) {
        const ui_action_map_t *map = ui_action_map_get(action);
        int c, mod;

        hotkey_keys(map, &c, &mod);
        if (c == keychar && mod == keymod) {
            const char *desc = ui_action_get_desc(action);

            /* defined in the hotkeys file, but nothing happens: free to use */
            if (map->handler == NULL) {
                continue;
            }
            snprintf(title, size, "%s", desc != NULL ? desc : "?");
            return action;
        }
    }
    return -1;
}

int cu_hotkey_set(int action, int keychar, int keymod)
{
    uint32_t sym = unicode_to_vhk(keychar), mask = 0;
    int i;

    if (sdl_menu_state || (keychar != 0 && !cu_hotkey_possible(keychar))) {
        return 0;
    }
    for (i = ACTION_NONE + 1; keychar != 0 && i < ACTION_ID_COUNT; i++) {
        int c, mod;

        hotkey_keys(ui_action_map_get(i), &c, &mod);
        if (c == keychar && mod == keymod) {
            ui_hotkeys_remove_by_action(i);
        }
    }
    if (keychar == 0) {
        ui_hotkeys_remove_by_action(action);
    } else {
        mask |= keymod & CU_MOD_CMD ? KMOD_GUI : 0;
        mask |= keymod & CU_MOD_SHIFT ? KMOD_SHIFT : 0;
        mask |= keymod & CU_MOD_ALT ? KMOD_LALT : 0;
        mask |= keymod & CU_MOD_CTRL ? KMOD_CTRL : 0;
        ui_hotkeys_update_by_action(action, sym, ui_hotkeys_arch_modmask_from_arch(mask));
    }
    if (!ui_hotkeys_save()) {
        co_sb_note("The shortcuts could not be saved");
    }
    return 1;
}

void cu_hotkeys_default(void)
{
    char *path = ui_hotkeys_vhk_full_path_user();

    ui_hotkeys_remove_all();
    ui_hotkeys_load_vice_default();
    /* otherwise it would be loaded at the next start */
    if (archdep_file_exists(path)) {
        archdep_remove(path);
    }
    lib_free(path);
}


/* ------------------------------------------------------------------ */
/* wrappers returning lib_malloc()ed memory to VICE */

static char *to_lib(char *s)
{
    char *r = NULL;

    if (s != NULL) {
        r = lib_strdup(s);
        free(s);
    }
    return r;
}

static char *last_saved_name = NULL;

char *cocoa_file_dialog(const char *title, int mode, int *image_index)
{
    char *name = to_lib(co_file_dialog(title, mode, image_index));

    /* the save panel has already asked about replacing the file */
    lib_free(last_saved_name);
    last_saved_name = (mode == CO_FILE_SAVE && name != NULL) ? lib_strdup(name) : NULL;
    return name;
}

int cocoa_message(const char *title, const char *message, int mode)
{
    if (mode == CO_MSG_YESNO && last_saved_name != NULL
        && strstr(message, "want to overwrite") != NULL) {
        lib_free(last_saved_name);
        last_saved_name = NULL;
        return 0;
    }
    return co_message(title, message, mode);
}

/* The display and the Mac may go to sleep while the emulator only stands there. SDL doesn't
 * let them as long as the program runs. The keyboard and the mouse are watched by macOS
 * itself, but a joystick isn't. */
#define PLAYING_MS  (10 * 60 * 1000)
#define SILENT_SEC  60

static Uint32 joystick_time = 0;
static int joystick_was_used = 0;

void cocoa_joystick_used(const SDL_Event *event)
{
    /* the axes are never quite still */
    if ((event->type == SDL_JOYAXISMOTION && abs(event->jaxis.value) > 16000)
        || event->type == SDL_JOYBUTTONDOWN || event->type == SDL_JOYHATMOTION) {
        joystick_time = SDL_GetTicks();
        joystick_was_used = 1;
    }
}

void cu_check_sleep(int in_front, int fullscreen)
{
    int running = !ui_pause_active();
    int audible = running && sound_coreaudio_silent() < SILENT_SEC;
    int recording = screenshot_is_recording() || sound_is_recording();
    int playing = joystick_was_used && SDL_GetTicks() - joystick_time < PLAYING_MS;

    /* the player needs no display, only the Mac */
    if (machine_class != VICE_MACHINE_VSID && running
        && (screenshot_is_recording() || (in_front && (playing || (fullscreen && audible))))) {
        SDL_DisableScreenSaver();
    } else {
        SDL_EnableScreenSaver();
    }
    sound_coreaudio_allow_sleep(!audible && !recording);
}

int cu_read_only = 0;
int cu_media_unit = 8, cu_media_drive = 0;

char *cocoa_media_dialog(const char *title, int kind, int *image_index, int *autostart)
{
    return to_lib(co_media_dialog(title, kind, image_index, autostart));
}

char *cocoa_text_dialog(const char *title, const char *previous)
{
    return to_lib(co_text_dialog(title, previous));
}

static const char *slider_resource = NULL;

static void slider_live(int value)
{
    if (slider_resource != NULL) {
        resources_set_int(slider_resource, value);
        sdl_ui_refresh();
    }
}

int cocoa_slider_dialog(const char *title, int cur, int min, int max, const char *resource)
{
    int result;

    slider_resource = resource;
    result = co_slider_dialog(title, cur, min, max, resource != NULL ? slider_live : NULL);
    if (resource != NULL) {
        resources_set_int(resource, cur);
    }
    slider_resource = NULL;
    return result;
}

/* ------------------------------------------------------------------ */
/* window access */

void *cocoa_window(SDL_Window *window)
{
    SDL_SysWMinfo info;

    SDL_VERSION(&info.version);
    if (window != NULL && SDL_GetWindowWMInfo(window, &info)) {
#ifdef SDL_VIDEO_DRIVER_COCOA
        return (void *)info.info.cocoa.window;
#endif
    }
    return NULL;
}

#endif /* VICE_COCOA_UI */
