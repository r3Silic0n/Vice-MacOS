/*
 * cocoa_stack.c - Keeps the emulation running while a menu is open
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

/* AppKit doesn't return to the program while a menu is open or a window border is
 * dragged, and the main loop of the emulation doesn't return to AppKit. Both have to be in
 * the main thread. So the emulation has a stack of its own there. It leaves it at one place
 * only, once per frame, when it asks for events: cocoa_pump().
 *
 * If AppKit takes its time with the events, a timer calls cocoa_step(). The emulation then
 * goes on as if there had been none, until it asks again. The two never run at the same time,
 * and whatever a menu or button does finds the emulation at that one place, as always.
 *
 * Dialogs opened by the emulation run on the stack of the main thread, cocoa_on_host(). */

#include "vice.h"

#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>

#include "vice_sdl.h"

#include "cocoa_bridge.h"
#include "cocoa_glue.h"

/* Saves the registers and the stack pointer, and goes on with the other stack. */
#if defined(__APPLE__)
#define SWITCH_NAME "_cocoa_stack_switch"
#else
#define SWITCH_NAME "cocoa_stack_switch"
#endif

void cocoa_stack_switch(void **save, void *stack);

#if defined(__aarch64__) || defined(__arm64__)
#define STACK_SWITCH
#define FRAME_WORDS 22
#define FRAME_ENTRY 11
__asm__(
    ".text\n"
    ".globl " SWITCH_NAME "\n"
    ".p2align 2\n"
    SWITCH_NAME ":\n"
    "    sub sp, sp, #176\n"
    "    stp x19, x20, [sp, #0]\n"
    "    stp x21, x22, [sp, #16]\n"
    "    stp x23, x24, [sp, #32]\n"
    "    stp x25, x26, [sp, #48]\n"
    "    stp x27, x28, [sp, #64]\n"
    "    stp x29, x30, [sp, #80]\n"
    "    stp d8, d9, [sp, #96]\n"
    "    stp d10, d11, [sp, #112]\n"
    "    stp d12, d13, [sp, #128]\n"
    "    stp d14, d15, [sp, #144]\n"
    "    mov x9, sp\n"
    "    str x9, [x0]\n"
    "    mov sp, x1\n"
    "    ldp x19, x20, [sp, #0]\n"
    "    ldp x21, x22, [sp, #16]\n"
    "    ldp x23, x24, [sp, #32]\n"
    "    ldp x25, x26, [sp, #48]\n"
    "    ldp x27, x28, [sp, #64]\n"
    "    ldp x29, x30, [sp, #80]\n"
    "    ldp d8, d9, [sp, #96]\n"
    "    ldp d10, d11, [sp, #112]\n"
    "    ldp d12, d13, [sp, #128]\n"
    "    ldp d14, d15, [sp, #144]\n"
    "    add sp, sp, #176\n"
    "    ret\n"
);
#elif defined(__x86_64__)
#define STACK_SWITCH
#define FRAME_WORDS 8       /* one more than used, for the alignment at the entry */
#define FRAME_ENTRY 6
__asm__(
    ".text\n"
    ".globl " SWITCH_NAME "\n"
    SWITCH_NAME ":\n"
    "    pushq %rbp\n"
    "    pushq %rbx\n"
    "    pushq %r12\n"
    "    pushq %r13\n"
    "    pushq %r14\n"
    "    pushq %r15\n"
    "    movq %rsp, (%rdi)\n"
    "    movq %rsi, %rsp\n"
    "    popq %r15\n"
    "    popq %r14\n"
    "    popq %r13\n"
    "    popq %r12\n"
    "    popq %rbx\n"
    "    popq %rbp\n"
    "    ret\n"
);
#endif

#define STACK_SIZE  (16 * 1024 * 1024)

static void *host_stack = NULL, *emulation_stack = NULL;    /* where they go on */
static int active = 0;
static int in_emulation = 0;
static int pumping = 0;             /* AppKit has the events */
static int can_step = 0;            /* the emulation is in cocoa_pump() */
static int stepping = 0;            /* the emulation was called by the timer */
static int waiting = 0;             /* the emulation waits until AppKit is done */
static void (*wanted)(void *) = NULL;
static void *wanted_arg = NULL;
static void (*emulation_loop)(void) = NULL;

#ifdef STACK_SWITCH
static void to_emulation(void)
{
    in_emulation = 1;
    cocoa_stack_switch(&host_stack, emulation_stack);
    in_emulation = 0;
}

static void to_host(void)
{
    cocoa_stack_switch(&emulation_stack, host_stack);
}

static void emulation_entry(void)
{
    emulation_loop();
    abort();                /* it doesn't return */
}

static int make_stack(void)
{
    size_t page = (size_t)sysconf(_SC_PAGESIZE);
    char *memory = mmap(NULL, STACK_SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    void **frame;

    if (memory == MAP_FAILED) {
        return 0;
    }
    mprotect(memory, page, PROT_NONE);      /* crash instead of overwriting something */
    frame = (void **)(void *)(memory + STACK_SIZE) - FRAME_WORDS;
    frame[FRAME_ENTRY] = (void *)emulation_entry;
    emulation_stack = frame;
    return 1;
}
#endif

/* Runs the main loop of the emulation, which doesn't return. */
void cocoa_run_emulation(void (*loop)(void))
{
#ifdef STACK_SWITCH
    emulation_loop = loop;
    if (make_stack()) {
        active = 1;
        for (;;) {
            to_emulation();
            if (wanted != NULL) {
                void (*function)(void *) = wanted;

                wanted = NULL;
                function(wanted_arg);
            } else if (!waiting) {
                pumping = 1;
                SDL_PumpEvents();
                pumping = 0;
            }
            waiting = 0;
        }
    }
#endif
    loop();
}

int cocoa_is_split(void)
{
    return active;
}

int cocoa_on_emulation_stack(void)
{
    return active && in_emulation;
}

/* Let AppKit and SDL look for events. */
void cocoa_pump(void)
{
    if (!cocoa_on_emulation_stack()) {
        SDL_PumpEvents();
        return;
    }
#ifdef STACK_SWITCH
    can_step = 1;
    to_host();
    can_step = 0;
    if (stepping) {
        SDL_JoystickUpdate();       /* SDL_PumpEvents() does it otherwise */
    }
#endif
}

/* Called by the timer while AppKit tracks the mouse. Only if it's time for a frame: the
 * emulation would sleep otherwise, and AppKit with it. */
int cocoa_step(void)
{
#ifdef STACK_SWITCH
    if (active && !in_emulation && pumping && can_step && !waiting && !cu_modal_active() && cu_frame_due()) {
        unsigned int begin = SDL_GetTicks();
        int time;

        if (cocoa_busy.last != 0 && (int)(begin - cocoa_busy.last) > cocoa_busy.longest_pause) {
            cocoa_busy.longest_pause = (int)(begin - cocoa_busy.last);
        }
        stepping = 1;
        to_emulation();
        stepping = 0;
        cocoa_busy.last = SDL_GetTicks();
        time = (int)(cocoa_busy.last - begin);
        cocoa_busy.steps++;
        if (time > cocoa_busy.longest_step) {
            cocoa_busy.longest_step = time;
        }
        if (waiting) {
            co_close_menus();
        }
        return 1;
    }
#endif
    return 0;
}

/* The emulation needs the user, or something that can't be done while a menu is open. */
void cocoa_wait_for_host(void)
{
#ifdef STACK_SWITCH
    if (cocoa_on_emulation_stack() && stepping) {
        cu_modal_begin();
        waiting = 1;
        to_host();
        cu_modal_end();
    }
#endif
}

void cocoa_on_host(void (*function)(void *), void *arg)
{
    if (!cocoa_on_emulation_stack()) {
        function(arg);
        return;
    }
#ifdef STACK_SWITCH
    cocoa_wait_for_host();
    wanted_arg = arg;
    wanted = function;
    to_host();
#endif
}

/* SDL_PollEvent() for the emulation */
int cocoa_poll_event(SDL_Event *event)
{
    if (!cocoa_on_emulation_stack()) {
        return SDL_PollEvent(event);
    }
    if (SDL_PeepEvents(event, 1, SDL_GETEVENT, SDL_FIRSTEVENT, SDL_LASTEVENT) > 0) {
        return 1;
    }
    cocoa_pump();
    return SDL_PeepEvents(event, 1, SDL_GETEVENT, SDL_FIRSTEVENT, SDL_LASTEVENT) > 0;
}
