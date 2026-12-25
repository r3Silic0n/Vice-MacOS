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

#include "charset.h"
#include "imagecontents.h"
#include "diskcontents.h"
#include "tapecontents.h"
#include "interrupt.h"
#include "joy.h"
#include "keyboard.h"
#include "lib.h"
#include "machine.h"
#include "menu_common.h"
#include "resources.h"
#include "sound.h"
#include "ui.h"
#include "uiactions.h"
#include "uifonts.h"
#include "uimenu.h"
#include "util.h"
#include "version.h"
#include "vhkkeysyms.h"
#include "videoarch.h"
#include "vsync.h"

#include "cocoa_bridge.h"
#include "cocoa_glue.h"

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

void *cu_main_menu(void)
{
    return sdl_ui_get_main_menu();
}

int cu_count(const void *menu)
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

void cu_get(void *menu, int idx, cu_item_t *out)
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
        ui_action_map_t *map = ui_action_map_get(item->action);

        if (map != NULL && map->vice_keysym != 0) {
            out->keychar = vhk_to_unicode(map->vice_keysym);
            if (map->vice_modmask & (VHK_MOD_COMMAND | VHK_MOD_META | VHK_MOD_SUPER)) {
                out->keymod |= CU_MOD_CMD;
            }
            if (map->vice_modmask & VHK_MOD_SHIFT) {
                out->keymod |= CU_MOD_SHIFT;
            }
            if (map->vice_modmask & (VHK_MOD_ALT | VHK_MOD_OPTION)) {
                out->keymod |= CU_MOD_ALT;
            }
            if (map->vice_modmask & VHK_MOD_CONTROL) {
                out->keymod |= CU_MOD_CTRL;
            }
        }
    }
}

/* ------------------------------------------------------------------ */
/* activation, deferred to the emulator's own event loop */

static ui_menu_entry_t *pending_menu = NULL;
static int pending_idx;
static char pending_title[200];
static int pending_action = ACTION_NONE;
static int pending_tde = 0;                 /* unit number */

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

int cu_slide(const char *resource, int value)
{
    if (sdl_menu_state || resources_set_int(resource, value) < 0) {
        return 0;
    }
    if (machine_class != VICE_MACHINE_VSID) {
        sdl_ui_refresh();
    }
    return 1;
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
    switch (cmd) {
        case CU_CMD_DRIVE_ATTACH:   action = ui_action_id_drive_attach(unit, drive); break;
        case CU_CMD_DRIVE_DETACH:   action = ui_action_id_drive_detach(unit, drive); break;
        case CU_CMD_DRIVE_RESET:    action = ui_action_id_drive_reset(unit); break;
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

int cocoa_live_resize = 0;

void cu_live_resize(int active)
{
    if (active != cocoa_live_resize) {
        cocoa_live_resize = active;
        /* the emulation stands still meanwhile, only the picture is redrawn */
        if (active) {
            cu_modal_begin();
        } else {
            cu_modal_end();
        }
    }
}

void cocoa_run_pending(void)
{
    if (sdl_menu_state) {
        pending_menu = NULL;
        pending_action = ACTION_NONE;
        pending_tde = 0;
        entered.edit = CU_EDIT_NONE;
        lib_free(entered.text);
        entered.text = NULL;
        return;
    }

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

    if (pending_tde != 0) {
        int unit = pending_tde;

        pending_tde = 0;
        toggle_true_drive(unit);
        co_state_changed();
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
}

/* ------------------------------------------------------------------ */
/* modal state */

static int modal_nesting = 0;

void cu_flush_keys(void)
{
    SDL_FlushEvents(SDL_KEYDOWN, SDL_TEXTINPUT);
    keyboard_key_clear();
}

void cu_modal_begin(void)
{
    if (modal_nesting++ == 0 && !sdl_menu_state) {
        vsync_suspend_speed_eval();
        sound_suspend();
    }
}

void cu_modal_end(void)
{
    if (--modal_nesting == 0) {
        cu_flush_keys();
        if (!sdl_menu_state && !vsync_get_warp_mode() && !ui_pause_active()) {
            sound_resume();
        }
    }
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
