/* Modified by r3Silic0n (Csaba Virag) for the native macOS (Aqua) version, last change 2026-12-25 */
/*
 * menu_monitor.c - Monitor menu for SDL UI.
 *
 * Written by
 *  Hannu Nuotio <hannu.nuotio@tut.fi>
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
 *  You should have received a copy of the GNU General Public License
 *  along with this program; if not, write to the Free Software
 *  Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA
 *  02111-1307  USA.
 *
 */

#include "vice.h"

#include <stdio.h>

#include "menu_common.h"
#include "monitor.h"
#ifdef VICE_COCOA_UI
#include "cocoa_bridge.h"
#endif
#include "types.h"
#include "ui.h"
#include "uiactions.h"
#include "uimenu.h"

#include "menu_monitor.h"


#if 0
static UI_MENU_CALLBACK(monitor_callback)
{
    if (activated) {
        if (sdl_menu_state) {
            monitor_startup(e_default_space);
        } else {
            /* The monitor was activated with a hotkey. */
            /* we must remember the pause state and unpause, else we can not
               enter the monitor when the emulation is paused */
            sdl_pause_state = ui_pause_active();
            if (sdl_pause_state) {
                sdl_ui_create_draw_buffer_backup();
                ui_pause_disable();
            }
            /* The trap is needed for the machine state to be properly imported. */
            monitor_startup_trap();
        }
        return sdl_menu_text_exit_ui;
    }
    return NULL;
}
#endif

#ifdef ALLOW_NATIVE_MONITOR
#ifndef VICE_COCOA_UI   /* always uses its own window */
UI_MENU_DEFINE_TOGGLE(NativeMonitor)
#endif
UI_MENU_DEFINE_TOGGLE(RefreshOnBreak)
#endif

#ifdef HAVE_NETWORK
UI_MENU_DEFINE_TOGGLE(MonitorServer)
UI_MENU_DEFINE_STRING(MonitorServerAddress)
UI_MENU_DEFINE_TOGGLE(BinaryMonitorServer)
UI_MENU_DEFINE_STRING(BinaryMonitorServerAddress)
#endif

UI_MENU_DEFINE_TOGGLE(MonitorLogEnabled)
UI_MENU_DEFINE_STRING(MonitorLogFileName)

#ifdef FEATURE_CPUMEMHISTORY
UI_MENU_DEFINE_INT(MonitorChisLines)
#endif

#ifdef VICE_COCOA_UI
UI_MENU_DEFINE_RADIO(MonitorFont)
UI_MENU_DEFINE_RADIO(MonitorColors)
UI_MENU_DEFINE_SLIDER(MonitorFontSize, 8, 36)
UI_MENU_DEFINE_INT(MonitorScrollbackLines)

static const ui_menu_entry_t monitor_font_menu[] = {
    {   .string   = "Menlo",
        .type     = MENU_ENTRY_RESOURCE_RADIO,
        .callback = radio_MonitorFont_callback,
        .data     = (ui_callback_data_t)"Menlo"
    },
    {   .string   = "SF Mono",
        .type     = MENU_ENTRY_RESOURCE_RADIO,
        .callback = radio_MonitorFont_callback,
        .data     = (ui_callback_data_t)"SF Mono"
    },
    {   .string   = "Monaco",
        .type     = MENU_ENTRY_RESOURCE_RADIO,
        .callback = radio_MonitorFont_callback,
        .data     = (ui_callback_data_t)"Monaco"
    },
    {   .string   = "Courier New",
        .type     = MENU_ENTRY_RESOURCE_RADIO,
        .callback = radio_MonitorFont_callback,
        .data     = (ui_callback_data_t)"Courier New"
    },
    {   .string   = "Andale Mono",
        .type     = MENU_ENTRY_RESOURCE_RADIO,
        .callback = radio_MonitorFont_callback,
        .data     = (ui_callback_data_t)"Andale Mono"
    },
    {   .string   = "C64",
        .type     = MENU_ENTRY_RESOURCE_RADIO,
        .callback = radio_MonitorFont_callback,
        .data     = (ui_callback_data_t)"C64 Pro Mono"
    },
    SDL_MENU_LIST_END
};

static const ui_menu_entry_t monitor_colors_menu[] = {
    {   .string   = "Like the system",
        .type     = MENU_ENTRY_RESOURCE_RADIO,
        .callback = radio_MonitorColors_callback,
        .data     = (ui_callback_data_t)CU_MON_SYSTEM
    },
    {   .string   = "White on black",
        .type     = MENU_ENTRY_RESOURCE_RADIO,
        .callback = radio_MonitorColors_callback,
        .data     = (ui_callback_data_t)CU_MON_WHITE
    },
    {   .string   = "Green on black",
        .type     = MENU_ENTRY_RESOURCE_RADIO,
        .callback = radio_MonitorColors_callback,
        .data     = (ui_callback_data_t)CU_MON_GREEN
    },
    {   .string   = "Amber on black",
        .type     = MENU_ENTRY_RESOURCE_RADIO,
        .callback = radio_MonitorColors_callback,
        .data     = (ui_callback_data_t)CU_MON_AMBER
    },
    {   .string   = "Light blue on blue",
        .type     = MENU_ENTRY_RESOURCE_RADIO,
        .callback = radio_MonitorColors_callback,
        .data     = (ui_callback_data_t)CU_MON_BLUE
    },
    SDL_MENU_LIST_END
};
#endif

const ui_menu_entry_t monitor_menu[] = {
    {   .action   = ACTION_MONITOR_OPEN,
        .string   = "Start monitor",
        .type     = MENU_ENTRY_OTHER,
        .activated = MENU_EXIT_UI_STRING
    },
#ifdef VICE_COCOA_UI
    SDL_MENU_ITEM_SEPARATOR,
    SDL_MENU_ITEM_TITLE("Monitor window"),
    {   .string   = "Font",
        .type     = MENU_ENTRY_SUBMENU,
        .callback = submenu_radio_callback,
        .data     = (ui_callback_data_t)monitor_font_menu
    },
    {   .string   = "Font size",
        .type     = MENU_ENTRY_RESOURCE_INT,
        .callback = slider_MonitorFontSize_callback,
        .data     = (ui_callback_data_t)"Font size of the monitor (8-36)"
    },
    {   .string   = "Colours",
        .type     = MENU_ENTRY_SUBMENU,
        .callback = submenu_radio_callback,
        .data     = (ui_callback_data_t)monitor_colors_menu
    },
    {   .string   = "Lines to keep",
        .type     = MENU_ENTRY_RESOURCE_INT,
        .callback = int_MonitorScrollbackLines_callback,
        .data     = (ui_callback_data_t)"Lines to keep in the monitor window (-1: all)"
    },
    SDL_MENU_ITEM_SEPARATOR,
#endif
#ifdef ALLOW_NATIVE_MONITOR
#ifndef VICE_COCOA_UI
    {   .string   = "Native monitor",
        .type     = MENU_ENTRY_RESOURCE_TOGGLE,
        .callback = toggle_NativeMonitor_callback,
    },
#endif
    {   .string   = "Refresh display after command",
        .type     = MENU_ENTRY_RESOURCE_TOGGLE,
        .callback = toggle_RefreshOnBreak_callback
    },
#endif
#ifdef HAVE_NETWORK
    SDL_MENU_ITEM_SEPARATOR,
    SDL_MENU_ITEM_TITLE("Remote monitor"),
    {   .string   = "Enable remote monitor",
        .type     = MENU_ENTRY_RESOURCE_TOGGLE,
        .callback = toggle_MonitorServer_callback
    },
    {   .string   = "Monitor address",
        .type     = MENU_ENTRY_RESOURCE_STRING,
        .callback = string_MonitorServerAddress_callback,
        .data     = (ui_callback_data_t)"Set remote monitor server address"
    },
    SDL_MENU_ITEM_SEPARATOR,

    SDL_MENU_ITEM_TITLE("Binary remote monitor"),
    {   .string   = "Enable binary remote monitor",
        .type     = MENU_ENTRY_RESOURCE_TOGGLE,
        .callback = toggle_BinaryMonitorServer_callback
    },
    {   .string   = "Monitor address",
        .type     = MENU_ENTRY_RESOURCE_STRING,
        .callback = string_BinaryMonitorServerAddress_callback,
        .data     = (ui_callback_data_t)"Set remote binary monitor server address"
    },
#endif
    SDL_MENU_ITEM_SEPARATOR,

    SDL_MENU_ITEM_TITLE("Logging"),
    {   .string   = "Enable logging to a file",
        .type     = MENU_ENTRY_RESOURCE_TOGGLE,
        .callback = toggle_MonitorLogEnabled_callback
    },
    {   .string   = "Logfile name",
        .type     = MENU_ENTRY_RESOURCE_STRING,
        .callback = string_MonitorLogFileName_callback,
        .data     = (ui_callback_data_t)"Set monitor logfile"
    },
#ifdef FEATURE_CPUMEMHISTORY
    SDL_MENU_ITEM_SEPARATOR,
    SDL_MENU_ITEM_TITLE("CPU History"),
    {   .string   = "Number of lines",
        .type     = MENU_ENTRY_RESOURCE_INT,
        .callback = int_MonitorChisLines_callback,
        .data     = (ui_callback_data_t)"Set number of lines in CPU history"
    },
#endif
    SDL_MENU_LIST_END
};

