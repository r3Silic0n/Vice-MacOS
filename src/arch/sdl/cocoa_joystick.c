/*
 * cocoa_joystick.c - Keysets and game controllers for the native interface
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

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "archdep.h"
#include "cocoa_bridge.h"
#include "cocoa_glue.h"
#include "joy.h"
#include "joyport.h"
#include "joystick.h"
#include "kbd.h"
#include "lib.h"
#include "resources.h"
#include "vice_sdl.h"

/* devices: 0 and 1 are the keysets, then the controllers */
#define PAD(device)     ((device) - CU_JOY_PADS)

static int learn_device = -1, learn_slot = -1;
static int axis_rest[64];               /* where the axes were when it began */
static uint32_t keys_down[2];
static int window_open = 0;
static int maps_changed = 0;

/* ------------------------------------------------------------------ */

static const char *key_resource(int device, int slot)
{
    static const char * const names[] = {
        "North", "South", "West", "East",
        "Fire", "Fire2", "Fire3", "Fire4", "Fire5", "Fire6", "Fire7", "Fire8",
        "NorthWest", "NorthEast", "SouthWest", "SouthEast"
    };
    static char name[32];

    if (slot < 0 || slot >= CU_JOY_POTX) {
        return NULL;
    }
    snprintf(name, sizeof name, "KeySet%d%s", device + 1, names[slot]);
    return name;
}

static joystick_device_t *pad_of(int device)
{
    int n = PAD(device);

    return n >= 0 && n < joystick_device_count() ? joystick_device_by_index(n) : NULL;
}

int cu_joy_devices(void)
{
    return CU_JOY_PADS + joystick_device_count();
}

const char *cu_joy_device_name(int device)
{
    joystick_device_t *pad = pad_of(device);

    static char name[128];

    if (pad != NULL && !sdljoy_attached(PAD(device))) {
        snprintf(name, sizeof name, "%s (not connected)", pad->name);
        return name;
    }
    return pad != NULL ? pad->name : device == 0 ? "Keyset 1" : "Keyset 2";
}

/* ------------------------------------------------------------------ */
/* controllers: each input knows its pin */

typedef void (*mapping_func_t)(joystick_mapping_t *mapping, int type, const char *name, int pressed, void *data);

static void each_mapping(joystick_device_t *pad, mapping_func_t func, void *data)
{
    static const char * const directions[] = { "up", "down", "left", "right" };
    char name[48];
    int i, d;

    for (i = 0; i < pad->num_buttons; i++) {
        snprintf(name, sizeof name, "Button %d", i + 1);
        func(&pad->buttons[i]->mapping, JOY_INPUT_BUTTON, name,
             joystick_button_pressed(pad->buttons[i], pad->buttons[i]->prev), data);
    }
    for (i = 0; i < pad->num_hats; i++) {
        joystick_hat_t *hat = pad->hats[i];
        joystick_mapping_t *mappings[4];

        mappings[0] = &hat->mapping.up;
        mappings[1] = &hat->mapping.down;
        mappings[2] = &hat->mapping.left;
        mappings[3] = &hat->mapping.right;
        for (d = 0; d < 4; d++) {
            if (i == 0) {
                snprintf(name, sizeof name, "D-pad %s", directions[d]);
            } else {
                snprintf(name, sizeof name, "D-pad %d %s", i + 1, directions[d]);
            }
            func(mappings[d], JOY_INPUT_HAT, name, (hat->prev & (1 << d)) != 0, data);
        }
    }
    for (i = 0; i < pad->num_axes; i++) {
        joystick_axis_t *axis = pad->axes[i];

        snprintf(name, sizeof name, "Axis %d \xe2\x88\x92", i + 1);
        func(&axis->mapping.negative, JOY_INPUT_AXIS, name, axis->prev == JOY_AXIS_NEGATIVE, data);
        snprintf(name, sizeof name, "Axis %d +", i + 1);
        func(&axis->mapping.positive, JOY_INPUT_AXIS, name, axis->prev == JOY_AXIS_POSITIVE, data);
    }
}

typedef struct {
    int pin;
    int type;           /* -1: all */
    char *text;
    size_t size;
    unsigned int pressed;
} search_t;

static void add_text(joystick_mapping_t *mapping, int type, const char *name, int pressed, void *data)
{
    search_t *s = data;
    size_t length = strlen(s->text);

    if (mapping->action == JOY_ACTION_JOYSTICK && mapping->value.joy_pin == s->pin) {
        snprintf(s->text + length, s->size - length, "%s%s", length > 0 ? ", " : "", name);
    }
}

static void remove_pin(joystick_mapping_t *mapping, int type, const char *name, int pressed, void *data)
{
    search_t *s = data;

    if (mapping->action == JOY_ACTION_JOYSTICK && (s->pin == 0 || mapping->value.joy_pin == s->pin)
        && (s->type < 0 || type == s->type)) {
        mapping->action = JOY_ACTION_NONE;
        mapping->value.joy_pin = 0;
    }
}

static void add_pressed(joystick_mapping_t *mapping, int type, const char *name, int pressed, void *data)
{
    search_t *s = data;

    if (pressed && mapping->action == JOY_ACTION_JOYSTICK) {
        s->pressed |= mapping->value.joy_pin;
    }
}

/* ------------------------------------------------------------------ */

void cu_joy_text(int device, int slot, char *text, size_t size)
{
    joystick_device_t *pad = pad_of(device);

    text[0] = 0;
    if (pad != NULL) {
        if (slot >= CU_JOY_POTX) {
            int i;

            for (i = 0; i < pad->num_axes; i++) {
                if (pad->axes[i]->mapping.pot == (unsigned int)(slot - CU_JOY_POTX + 1)) {
                    snprintf(text, size, "Axis %d", i + 1);
                }
            }
        } else {
            search_t s = { 1 << slot, -1, text, size, 0 };

            each_mapping(pad, add_text, &s);
        }
    } else {
        const char *resource = key_resource(device, slot);
        int key = ARCHDEP_KEYBOARD_SYM_NONE;

        if (resource != NULL && resources_get_int(resource, &key) == 0 && key != ARCHDEP_KEYBOARD_SYM_NONE) {
            sdlkbd_key_name((SDLKey)key, text, size);
        }
    }
}

static void changed(int device)
{
    if (PAD(device) >= 0) {
        maps_changed = 1;
    } else {
        cu_settings_changed(1);
    }
}

void cu_joy_clear(int device, int slot)
{
    joystick_device_t *pad = pad_of(device);
    int first = slot < 0 ? 0 : slot, last = slot < 0 ? CU_JOY_SLOTS - 1 : slot;

    for (slot = first; slot <= last; slot++) {
        if (pad == NULL) {
            const char *resource = key_resource(device, slot);

            if (resource != NULL) {
                resources_set_int(resource, ARCHDEP_KEYBOARD_SYM_NONE);
            }
        } else if (slot >= CU_JOY_POTX) {
            joy_delete_pot_mapping(PAD(device), slot - CU_JOY_POTX);
        } else {
            search_t s = { 1 << slot, -1, NULL, 0, 0 };

            each_mapping(pad, remove_pin, &s);
        }
    }
    changed(device);
}

void cu_joy_defaults(int device)
{
    joystick_device_t *pad = pad_of(device);

    if (pad != NULL) {
        cu_joy_clear(device, -1);
        joystick_device_clear_mappings(pad);
        joystick_device_apply_default_mapping(pad);
        changed(device);
    }
}

unsigned int cu_joy_pressed(int device)
{
    joystick_device_t *pad = pad_of(device);
    search_t s = { 0, -1, NULL, 0, 0 };

    if (pad == NULL) {
        return keys_down[device & 1];
    }
    each_mapping(pad, add_pressed, &s);
    return s.pressed;
}

int cu_joy_load(int device, const char *path)
{
    joystick_device_t *pad = pad_of(device);

    if (pad == NULL || !archdep_file_exists(path)) {
        return 0;
    }
    /* loading leaves these as they are */
    joy_delete_pot_mapping(PAD(device), 0);
    joy_delete_pot_mapping(PAD(device), 1);
    if (joy_arch_mapping_load(path, pad) < 0) {
        return 0;
    }
    changed(device);
    return 1;
}

int cu_joy_save(int device, const char *path)
{
    joystick_device_t *pad = pad_of(device);

    return pad != NULL && joy_arch_mapping_dump(path, pad) == 0;
}

/* ------------------------------------------------------------------ */
/* ports */

const char *cu_joy_port_name(int port)
{
    return port < JOYPORT_MAX_PORTS && joyport_has_mapping(port) ? joyport_get_port_name(port) : NULL;
}

static int device_number(int device)
{
    return PAD(device) >= 0 ? JOYDEV_JOYSTICK + PAD(device) : JOYDEV_KEYSET1 + device;
}

int cu_joy_port(int device)
{
    int port;

    for (port = 0; port < JOYPORT_MAX_PORTS; port++) {
        if (cu_joy_port_name(port) != NULL && joystick_port_map[port] == device_number(device)) {
            if (PAD(device) < 0 && !cu_joy_keyset()) {
                return -1;
            }
            return port;
        }
    }
    return -1;
}

void cu_joy_use(int device, int port)
{
    int i;

    for (i = 0; i < JOYPORT_MAX_PORTS; i++) {
        if (i != port && joystick_port_map[i] == device_number(device)) {
            resources_set_int_sprintf("JoyDevice%d", JOYDEV_NONE, i + 1);
        }
    }
    if (port >= 0) {
        resources_set_int_sprintf("JoyDevice%d", device_number(device), port + 1);
        if (PAD(device) < 0) {
            resources_set_int("KeySetEnable", 1);
        }
    }
    cu_settings_changed(1);
}

/* ------------------------------------------------------------------ */
/* setting an input by using it */

void cu_joy_learn(int device, int slot)
{
    joystick_device_t *pad = slot >= 0 ? pad_of(device) : NULL;
    int i;

    learn_device = slot >= 0 ? device : -1;
    learn_slot = slot;
    for (i = 0; pad != NULL && i < pad->num_axes && i < 64; i++) {
        axis_rest[i] = sdljoy_get_axis(PAD(device), i);
    }
}

static void learned(void)
{
    int slot = learn_slot;

    changed(learn_device);
    learn_device = learn_slot = -1;
    co_joy_learned(slot);
}

static int learn_key(const SDL_Event *e)
{
    int key = (int)sdlkbd_by_position(SDL2x_to_SDL1x_Keys(e->key.keysym.sym), e->key.keysym.scancode);
    int device = learn_device, slot = learn_slot, i;

    switch (e->key.keysym.sym) {
        case SDLK_LGUI:
        case SDLK_RGUI:
        case SDLK_CAPSLOCK:
            return 0;
        case SDLK_ESCAPE:
            learn_device = learn_slot = -1;
            co_joy_learned(-1);
            return 1;
        case SDLK_DELETE:
        case SDLK_BACKSPACE:
            cu_joy_clear(device, slot);
            learned();
            return 1;
        default:
            break;
    }
    if ((e->key.keysym.mod & KMOD_GUI) || PAD(device) >= 0) {
        return 0;
    }
    /* one key can't be two directions */
    for (i = 0; i < CU_JOY_POTX; i++) {
        int other = ARCHDEP_KEYBOARD_SYM_NONE;

        resources_get_int(key_resource(device, i), &other);
        if (i != slot && other == key) {
            resources_set_int(key_resource(device, i), ARCHDEP_KEYBOARD_SYM_NONE);
        }
    }
    resources_set_int(key_resource(device, slot), key);
    learned();
    return 1;
}

/* The input takes the place of others of its kind, so a stick, a D-pad and a
 * button can all be used for the same direction. */
static void learn_mapping(joystick_mapping_t *mapping, int type)
{
    search_t s = { 1 << learn_slot, type, NULL, 0, 0 };

    each_mapping(pad_of(learn_device), remove_pin, &s);
    mapping->action = JOY_ACTION_JOYSTICK;
    mapping->value.joy_pin = (uint16_t)(1 << learn_slot);
    learned();
}

static int learn_pad(const SDL_Event *e)
{
    joystick_device_t *pad = pad_of(learn_device);
    int which = sdljoy_get_joynum_for_event(e->type == SDL_JOYAXISMOTION ? e->jaxis.which
                                            : e->type == SDL_JOYHATMOTION ? e->jhat.which : e->jbutton.which);

    if (pad == NULL || which != PAD(learn_device)) {
        return 0;
    }
    if (e->type == SDL_JOYAXISMOTION) {
        int n = e->jaxis.axis, value = e->jaxis.value;

        /* triggers rest at one end */
        if (n >= pad->num_axes || n >= 64 || abs(value) < 14000 || abs(value - axis_rest[n]) < 14000) {
            return 1;
        }
        if (learn_slot >= CU_JOY_POTX) {
            joy_delete_pot_mapping(which, learn_slot - CU_JOY_POTX);
            joy_set_pot_mapping(which, n, learn_slot - CU_JOY_POTX);
            learned();
        } else {
            learn_mapping(value < 0 ? &pad->axes[n]->mapping.negative : &pad->axes[n]->mapping.positive, JOY_INPUT_AXIS);
        }
    } else if (learn_slot >= CU_JOY_POTX) {
        return 1;                       /* only an axis will do */
    } else if (e->type == SDL_JOYBUTTONDOWN && e->jbutton.button < pad->num_buttons) {
        learn_mapping(&pad->buttons[e->jbutton.button]->mapping, JOY_INPUT_BUTTON);
    } else if (e->type == SDL_JOYHATMOTION && e->jhat.hat < pad->num_hats) {
        joystick_hat_t *hat = pad->hats[e->jhat.hat];

        switch (e->jhat.value) {
            case SDL_HAT_UP:    learn_mapping(&hat->mapping.up, JOY_INPUT_HAT); break;
            case SDL_HAT_DOWN:  learn_mapping(&hat->mapping.down, JOY_INPUT_HAT); break;
            case SDL_HAT_LEFT:  learn_mapping(&hat->mapping.left, JOY_INPUT_HAT); break;
            case SDL_HAT_RIGHT: learn_mapping(&hat->mapping.right, JOY_INPUT_HAT); break;
            default:            break;
        }
    }
    return 1;
}

/* keys typed into the window, for the test */
static void watch_key(const SDL_Event *e)
{
    int key = (int)sdlkbd_by_position(SDL2x_to_SDL1x_Keys(e->key.keysym.sym), e->key.keysym.scancode);
    int device, slot, value;

    for (device = 0; device < CU_JOY_PADS; device++) {
        for (slot = 0; slot < CU_JOY_POTX; slot++) {
            if (resources_get_int(key_resource(device, slot), &value) == 0 && value == key) {
                if (e->type == SDL_KEYDOWN) {
                    keys_down[device] |= 1U << slot;
                } else {
                    keys_down[device] &= ~(1U << slot);
                }
            }
        }
    }
}

/* returns 1 if the emulator must not see the event */
int cocoa_joy_event(const SDL_Event *e)
{
    switch (e->type) {
        case SDL_JOYDEVICEADDED:
            if (sdljoy_added(e->jdevice.which)) {
                co_joy_devices_changed();
            }
            return 1;
        case SDL_JOYDEVICEREMOVED:
            co_joy_devices_changed();
            return 1;
        case SDL_JOYAXISMOTION:
        case SDL_JOYHATMOTION:
        case SDL_JOYBUTTONDOWN:
            return learn_slot >= 0 && PAD(learn_device) >= 0 && learn_pad(e);
        case SDL_KEYDOWN:
        case SDL_KEYUP:
            /* our windows have no ID */
            if (!window_open || e->key.windowID != 0 || !co_joy_has_focus()) {
                return 0;
            }
            if (e->type == SDL_KEYDOWN && learn_slot >= 0) {
                if (!e->key.repeat) {
                    learn_key(e);
                }
            } else {
                watch_key(e);
            }
            return 1;
        default:
            return 0;
    }
}

/* ------------------------------------------------------------------ */

/* the map of all controllers, it's read when the emulator starts */
void cocoa_joy_save_maps(void)
{
    const char *file = NULL;

    if (maps_changed) {
        maps_changed = 0;
        if (resources_get_string("JoyMapFile", &file) < 0 || file == NULL || joy_arch_mapping_dump(file, NULL) < 0) {
            co_sb_note("The controller settings could not be saved");
        }
    }
}

void cu_joy_window(int open)
{
    window_open = open;
    keys_down[0] = keys_down[1] = 0;
    cu_joy_learn(-1, -1);
    /* SDL would ignore the controllers while a native window has the focus */
    SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, open ? "1" : "0");
    if (!open) {
        cocoa_joy_save_maps();
    }
}

int cocoa_joy_window_open(void)
{
    return window_open;
}
