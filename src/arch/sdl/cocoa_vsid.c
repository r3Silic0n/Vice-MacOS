/*
 * cocoa_vsid.c - Playback control, voice levels and HVSC data for the SID player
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

/* Only linked into VSID, by vsidui.c */

#include "vice.h"

#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "cocoa_bridge.h"
#include "cocoa_glue.h"
#include "cocoa_vsid.h"
#include "lib.h"
#include "machine.h"
#include "maincpu.h"
#include "mainlock.h"
#include "psid.h"
#include "resources.h"
#include "sid.h"
#include "sound.h"
#include "ui.h"
#include "util.h"
#include "vsidui_sdl.h"
#include "vsync.h"

#define FORWARD_SPEED 500

extern char *psid_autostart_image;
/* of hvsc.h, which isn't in the include path */
extern bool hvsc_md5_digest(const char *psid, char *digest);

static cu_vsid_t now;
static char *loaded = NULL;     /* what psid.c has, NULL after "stop" */
static int starting = 0;        /* the reset hasn't happened yet */
static int seek_to = -1;        /* deciseconds */
static int sound_on_warp = 1;
static int seek_start = 0;      /* the same, for the tune that is starting */

/* ------------------------------------------------------------------ */
/* Voices: levels for the meters, and muting. Both work with the registers, so
 * it doesn't matter which SID engine is used. */

#define CHIPS 3

typedef struct {
    double  level;              /* 0..1 */
    int     falling;            /* attack is over */
    CLOCK   clk;
    uint8_t reg[7];             /* as the program wrote them */
} voice_t;

static voice_t voices[CHIPS][3];
static int muted = 0;           /* bits */

/* milliseconds for a full attack, decay and release take three times as long */
static const int attack_ms[16] = {
    2, 8, 16, 24, 38, 56, 68, 80, 100, 250, 500, 800, 1000, 3000, 5000, 8000
};

static void advance_voice(voice_t *v)
{
    double ms = (double)(maincpu_clk - v->clk) / 985.248;
    double sustain = (v->reg[6] >> 4) / 15.0;

    v->clk = maincpu_clk;
    if (ms <= 0 || ms > 60000) {
        return;
    }
    if (v->reg[4] & 1) {
        if (!v->falling) {
            double step = ms / attack_ms[v->reg[5] >> 4];

            if (v->level + step < 1) {
                v->level += step;
                return;
            }
            ms = (v->level + step - 1) * attack_ms[v->reg[5] >> 4];
            v->level = 1;
            v->falling = 1;
        }
        if (v->level > sustain) {
            v->level = sustain + (v->level - sustain) * exp(-ms / attack_ms[v->reg[5] & 15]);
        }
    } else {
        v->level *= exp(-ms / attack_ms[v->reg[6] & 15]);
    }
}

static uint8_t masked(int voice, int reg, uint8_t byte)
{
    if (muted & (1 << voice)) {
        if (reg == 4) {
            return byte & 0xfe;         /* no gate */
        }
        if (reg == 5 || reg == 6) {
            return 0;                   /* the fastest release */
        }
    }
    return byte;
}

/* called for each write to a SID, returns what is really written */
static uint8_t store_hook(uint16_t addr, uint8_t byte, int chip)
{
    int voice = addr / 7, reg = addr % 7;
    voice_t *v;

    if (chip >= CHIPS || voice > 2) {
        return byte;
    }
    v = &voices[chip][voice];
    if (reg >= 4) {
        advance_voice(v);
        if (reg == 4 && ((byte ^ v->reg[4]) & 1)) {
            v->falling = 0;
        }
    }
    v->reg[reg] = byte;
    return masked(voice, reg, byte);
}

static void do_mute(int bits)
{
    int chip, voice, reg;

    muted = bits;
    for (chip = 0; chip < CHIPS && chip < now.sids; chip++) {
        for (voice = 0; voice < 3; voice++) {
            for (reg = 6; reg >= 4; reg--) {
                sid_store_direct((uint16_t)(voice * 7 + reg), masked(voice, reg, voices[chip][voice].reg[reg]), chip);
            }
        }
    }
}

void cu_vsid_mute(int bits)
{
    mainlock_obtain();
    do_mute(bits);
    mainlock_release();
}

static void do_levels(double *levels)
{
    int voice;

    for (voice = 0; voice < 3; voice++) {
        voice_t *v = &voices[0][voice];

        advance_voice(v);
        levels[voice] = now.state == CU_VSID_STOPPED || (muted & (1 << voice)) || (v->reg[4] & 0xf0) == 0 ? 0 : v->level;
    }
}

void cu_vsid_levels(double *levels)
{
    mainlock_obtain();
    do_levels(levels);
    mainlock_release();
}

/* ------------------------------------------------------------------ */
/* the last samples that were played, for the waveform */

static short scope[CU_VSID_SCOPE];
static int scope_pos = 0;

static void tap(const int16_t *samples, int frames, int channels)
{
    int i, c;

    for (i = frames > CU_VSID_SCOPE ? frames - CU_VSID_SCOPE : 0; i < frames; i++) {
        int sum = 0;

        for (c = 0; c < channels; c++) {
            sum += samples[i * channels + c];
        }
        scope[scope_pos] = (short)(sum / channels);
        scope_pos = (scope_pos + 1) % CU_VSID_SCOPE;
    }
}

static void do_scope(short *out)
{
    int i;

    for (i = 0; i < CU_VSID_SCOPE; i++) {
        out[i] = scope[(scope_pos + i) % CU_VSID_SCOPE];
    }
}

void cu_vsid_scope(short *out)
{
    mainlock_obtain();
    do_scope(out);
    mainlock_release();
}

/* ------------------------------------------------------------------ */
/* playback */

/* as fast as possible: the SID isn't calculated, only its registers are written */
static void begin_seek(int target)
{
    seek_to = target;
    resources_get_int("SoundEmulateOnWarp", &sound_on_warp);
    resources_set_int("SoundEmulateOnWarp", 0);
    vsync_set_warp_mode(1);
}

static void normal_speed(void)
{
    int speed = 100;

    if (seek_to >= 0) {
        resources_set_int("SoundEmulateOnWarp", sound_on_warp);
    }
    seek_to = -1;
    if (vsync_get_warp_mode()) {
        vsync_set_warp_mode(0);
    }
    resources_get_int("Speed", &speed);
    if (speed == FORWARD_SPEED) {
        resources_set_int("Speed", 100);
    }
}

static void start(int tune)
{
    normal_speed();
    memset(voices, 0, sizeof voices);
    memset(scope, 0, sizeof scope);
    psid_init_driver();
    machine_play_psid(tune);
    machine_trigger_reset(MACHINE_RESET_MODE_RESET_CPU);
    ui_pause_disable();
    starting = 1;
    seek_start = 0;
    now.time = 0;
    now.state = CU_VSID_PLAYING;
}

static int do_load(const char *path)
{
    if (machine_autodetect_psid(path) < 0) {
        lib_free(loaded);
        loaded = NULL;
        now.state = CU_VSID_STOPPED;
        return 0;
    }
    util_string_set(&loaded, path);
    snprintf(now.path, sizeof now.path, "%s", path);
    start(0);
    return 1;
}

int cu_vsid_load(const char *path)
{
    int result;

    mainlock_obtain();
    result = do_load(path);
    mainlock_release();
    return result;
}

static void do_play(int tune)
{
    if (now.path[0] == 0) {
        return;
    }
    if (loaded == NULL) {               /* it was stopped */
        if (psid_load_file(now.path) < 0) {
            return;
        }
        util_string_set(&loaded, now.path);
    }
    start(tune);
    now.tune = sdl_vsid_current_tune = tune;
}

void cu_vsid_play(int tune)
{
    mainlock_obtain();
    do_play(tune);
    mainlock_release();
}

static void do_stop(void)
{
    if (now.state == CU_VSID_STOPPED) {
        return;
    }
    normal_speed();
    ui_pause_disable();
    machine_play_psid(-1);
    machine_trigger_reset(MACHINE_RESET_MODE_RESET_CPU);
    lib_free(loaded);
    loaded = NULL;
    starting = 0;
    now.time = 0;
    now.state = CU_VSID_STOPPED;
}

void cu_vsid_stop(void)
{
    mainlock_obtain();
    do_stop();
    mainlock_release();
}

static void do_pause(void)
{
    if (now.state != CU_VSID_STOPPED) {
        ui_pause_toggle();
    }
}

void cu_vsid_pause(void)
{
    mainlock_obtain();
    do_pause();
    mainlock_release();
}

static void do_forward(int on)
{
    normal_speed();
    ui_pause_disable();
    if (on) {
        resources_set_int("Speed", FORWARD_SPEED);
    }
}

void cu_vsid_forward(int on)
{
    mainlock_obtain();
    do_forward(on);
    mainlock_release();
}

/* the emulation can only go forward, without sound but as fast as it can */
static void do_seek(int seconds)
{
    int target = seconds * 10;

    if (now.state == CU_VSID_STOPPED) {
        return;
    }
    if (target < now.time || starting) {
        cu_vsid_play(now.tune > 0 ? now.tune : 1);
        seek_start = target;
    } else {
        normal_speed();
        ui_pause_disable();
        begin_seek(target);
    }
}

void cu_vsid_seek(int seconds)
{
    mainlock_obtain();
    do_seek(seconds);
    mainlock_release();
}

static void do_get(cu_vsid_t *out)
{
    int speed = 100;

    now.tunes = sdl_vsid_tunes;
    now.default_tune = sdl_vsid_default_tune;
    now.sids = 1;
    resources_get_int("SidStereo", &now.sids);
    now.sids++;
    if (now.state != CU_VSID_STOPPED) {
        resources_get_int("Speed", &speed);
        now.state = seek_to >= 0 || seek_start > 0 ? CU_VSID_SEEKING
            : ui_pause_active() ? CU_VSID_PAUSED
            : speed == FORWARD_SPEED ? CU_VSID_FORWARD : CU_VSID_PLAYING;
    }
    now.starting = starting;
    *out = now;
}

void cu_vsid_get(cu_vsid_t *out)
{
    mainlock_obtain();
    do_get(out);
    mainlock_release();
}

/* ---- called by the UI functions of VSID ---- */

/* the reset is done and the tune begins; it may have been chosen in the menu,
 * dropped on the icon or given on the command line */
void cocoa_vsid_started(int tune)
{
    if (psid_autostart_image != NULL && strcmp(psid_autostart_image, now.path) != 0) {
        snprintf(now.path, sizeof now.path, "%s", psid_autostart_image);
    }
    util_string_set(&loaded, now.path);
    now.tune = tune;
    now.time = 0;
    now.state = CU_VSID_PLAYING;
    now.started++;
    starting = 0;
    if (seek_start > 0) {
        begin_seek(seek_start);
        seek_start = 0;
    }
}

void cocoa_vsid_time(unsigned int deciseconds)
{
    if (starting || now.state == CU_VSID_STOPPED) {
        return;
    }
    now.time = (int)deciseconds;
    if (seek_to >= 0 && now.time >= seek_to) {
        normal_speed();
    }
}

void cocoa_vsid_init(void)
{
    sid_store_hook = store_hook;
    sound_tap = tap;
}

/* ------------------------------------------------------------------ */
/* HVSC: song lengths and STIL */

static char *lengths_text = NULL;
static char *stil_text = NULL;

/* to find a line without reading megabytes for each file of the list */
typedef struct {
    uint64_t    key;
    const char *line;
} index_t;

typedef struct {
    index_t *entries;
    size_t   count, size;
} table_t;

static table_t lengths_index, stil_index;

static uint64_t key_of(const char *text, size_t length)
{
    uint64_t key = 14695981039346656037ULL;     /* FNV-1a */

    while (length-- > 0) {
        key = (key ^ (unsigned char)*text++) * 1099511628211ULL;
    }
    return key;
}

static int compare_keys(const void *a, const void *b)
{
    uint64_t x = ((const index_t *)a)->key, y = ((const index_t *)b)->key;

    return x < y ? -1 : x > y;
}

static void index_add(table_t *table, const char *line, size_t length)
{
    if (table->count == table->size) {
        table->size = table->size > 0 ? table->size * 2 : 4096;
        table->entries = lib_realloc(table->entries, table->size * sizeof(index_t));
    }
    table->entries[table->count].key = key_of(line, length);
    table->entries[table->count++].line = line;
}

static const char *index_find(const table_t *table, const char *text)
{
    size_t length = strlen(text);
    index_t wanted, *found;

    if (table->count == 0) {
        return NULL;
    }
    wanted.key = key_of(text, length);
    found = bsearch(&wanted, table->entries, table->count, sizeof(index_t), compare_keys);
    return found != NULL && strncmp(found->line, text, length) == 0 ? found->line : NULL;
}

/* the lines with a checksum, or those with a path */
static void index_build(table_t *table, const char *text, int paths)
{
    const char *line;

    lib_free(table->entries);
    memset(table, 0, sizeof *table);
    for (line = text; line != NULL && *line != 0; line = strchr(line, '\n')) {
        size_t length;

        if (*line == '\n') {
            line++;
        }
        length = strcspn(line, "\n");
        if (paths ? line[0] == '/' : length > 33 && line[32] == '=') {
            index_add(table, line, paths ? length : 32);
        }
    }
    if (table->count > 0) {
        qsort(table->entries, table->count, sizeof(index_t), compare_keys);
    }
}

/* with a line feed before the first line, and without carriage returns */
static char *read_text(const char *folder, const char *name)
{
    char *path = util_concat(folder, "/DOCUMENTS/", name, NULL);
    FILE *f = fopen(path, "rb");
    char *text = NULL;
    long size;

    lib_free(path);
    if (f == NULL) {
        return NULL;
    }
    if (fseek(f, 0, SEEK_END) == 0 && (size = ftell(f)) > 0 && size < 64 * 1024 * 1024) {
        size_t n, i, o = 1;

        rewind(f);
        text = lib_malloc((size_t)size + 2);
        text[0] = '\n';
        n = fread(text + 1, 1, (size_t)size, f);
        for (i = 1; i <= n; i++) {
            if (text[i] != '\r' && text[i] != 0) {
                text[o++] = text[i];
            }
        }
        text[o] = 0;
    }
    fclose(f);
    return text;
}

int cu_hvsc_open(const char *folder)
{
    lib_free(lengths_text);
    lib_free(stil_text);
    lengths_text = stil_text = NULL;
    if (folder != NULL && folder[0] != 0) {
        lengths_text = read_text(folder, "Songlengths.md5");
        stil_text = read_text(folder, "STIL.txt");
    }
    index_build(&lengths_index, lengths_text, 0);
    index_build(&stil_index, stil_text, 1);
    return lengths_text != NULL;
}

int cu_hvsc_version(void)
{
    const char *found = stil_text != NULL ? strstr(stil_text, "STIL v") : NULL;

    return found != NULL && found - stil_text < 4000 ? atoi(found + 6) : 0;
}

/* "3:57.250" in milliseconds */
static int parse_length(const char *text)
{
    int minutes = 0;
    double seconds = 0;

    return sscanf(text, "%d:%lf", &minutes, &seconds) == 2 ? (int)((minutes * 60 + seconds) * 1000 + 0.5) : 0;
}

int cu_hvsc_find(const char *sid, char *path, size_t size, int *lengths, int max)
{
    char digest[40];
    const char *found, *start_of, *p;
    int count = 0;

    path[0] = 0;
    if (lengths_text == NULL || !hvsc_md5_digest(sid, digest)) {
        return 0;
    }
    found = index_find(&lengths_index, digest);
    if (found == NULL) {
        return 0;
    }
    found--;                            /* the end of the line before it */
    /* the line before it has the path: "; /MUSICIANS/..." */
    for (start_of = found; start_of > lengths_text && start_of[-1] != '\n'; start_of--) {
    }
    if (start_of[0] == ';') {
        for (start_of++; *start_of == ' '; start_of++) {
        }
        if ((size_t)(found - start_of) < size) {
            memcpy(path, start_of, (size_t)(found - start_of));
            path[found - start_of] = 0;
        }
    }
    p = found + 1 + 33;
    while (*p != 0 && *p != '\n' && count < max) {
        lengths[count++] = parse_length(p);
        p += strcspn(p, " \n");
        p += strspn(p, " ");
    }
    return count;
}

/* the general part and that of the tune, malloc()ed */
char *cu_hvsc_stil(const char *path, int tune)
{
    char *result, *out;
    const char *p, *end;
    int section = 0;

    if (stil_text == NULL || path[0] == 0) {
        return NULL;
    }
    p = index_find(&stil_index, path);
    if (p == NULL) {
        return NULL;
    }
    p += strlen(path);
    if (*p == '\n') {
        p++;
    }
    for (end = p; *end != 0 && !(end[0] == '\n' && (end[1] == '\n' || end[1] == '/' || end[1] == '#')); end++) {
    }
    out = result = malloc((size_t)(end - p) + 2);
    while (result != NULL && p < end) {
        size_t n = strcspn(p, "\n");

        if (p + n > end) {
            n = (size_t)(end - p);
        }
        if (p[0] == '(' && p[1] == '#') {
            section = atoi(p + 2);
        } else if (section == 0 || section == tune) {
            memcpy(out, p, n);
            out += n;
            *out++ = '\n';
        }
        p += n;
        if (*p == '\n') {
            p++;
        }
    }
    if (result != NULL) {
        *out = 0;
    }
    return result;
}

/* ------------------------------------------------------------------ */

static int do_option(const char *resource)
{
    int value = 0;

    resources_get_int(resource, &value);
    return value;
}

int cu_vsid_option(const char *resource)
{
    int result;

    mainlock_obtain();
    result = do_option(resource);
    mainlock_release();
    return result;
}

static void do_set_option(const char *resource, int value)
{
    resources_set_int(resource, value);
    cu_settings_changed(1);
}

void cu_vsid_set_option(const char *resource, int value)
{
    mainlock_obtain();
    do_set_option(resource, value);
    mainlock_release();
}
