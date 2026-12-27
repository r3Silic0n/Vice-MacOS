/*
 * cocoa_private.h - Shared between the Objective-C sources of the native macOS UI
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

#ifndef VICE_COCOA_PRIVATE_H
#define VICE_COCOA_PRIVATE_H

#import <Cocoa/Cocoa.h>

#include "cocoa_bridge.h"

NSString *CUString(const char *text);           /* UTF-8, or Latin-1 if that fails */
char     *CUCopy(NSString *string);             /* malloc()ed UTF-8 */
NSFont   *CUCommodoreFont(CGFloat size);        /* C64 Pro Mono, or a system font */
NSTextField *CULabel(NSString *text, NSFont *font);
void      CUPlainTable(NSTableView *table);
void      CUShowSettings(void);
void      CUShowSettingsPage(NSString *parent, NSString *title);
void      CURefreshSettings(void);
void      CURefreshLevels(void);
void      CUCheckForUpdates(void);              /* cocoa_update.m */
void      CUStartUpdateCheck(void);
void      CUShowLevels(NSView *button, int kind);  /* the sliders of the status bar */
extern NSView *CULevelsTop;                     /* shown above the sliders, may be nil */
void      CURefreshJoystick(void);
/* Runs it in the main thread. The emulation has its own in VSID, but windows only
 * work in the main thread. */
void      CUOnMain(void (^block)(void));
#define CU_ELSEWHERE            (![NSThread isMainThread] || cocoa_on_emulation_stack())
/* CU_MAIN_NOW: not for dialogs. The emulation needn't wait for the end of a menu. */
#define CU_MAIN_NOW(call)       if (![NSThread isMainThread]) { CUOnMain(^{ call; }); return; }
#define CU_MAIN(call)           if (CU_ELSEWHERE) { CUOnMain(^{ call; }); return; }
#define CU_MAIN_RESULT(type, call) \
    if (CU_ELSEWHERE) { __block type value; CUOnMain(^{ value = call; }); return value; }
NSMenu   *CUSidMenu(void);                      /* VSID: SID model and all other SID settings */
NSString *CUSidName(void);
BOOL      CUAsk(NSString *question, NSString *info, NSString *button);
BOOL      CUConfirmCommand(NSString *title);    /* asks if this menu entry throws something away */
/* Window for the fliplist, with these disks added. NO: cancelled. attach: the disk to be
 * put into the drive, nil if the one in it stays; start: autostart it */
BOOL      CUEditFliplist(int unit, int drive, NSArray *more, NSString **attach, BOOL *start);
NSArray  *CUDiskSeries(NSString *path);         /* all disks of the program */
NSArray  *CUDiskTypes(void);                    /* extensions */
extern NSMenu *CUOpenMenu;                      /* of the status bar */
NSMenu   *CUMenuOf(void *handle, NSString *title);  /* native menu for one of VICE's */
BOOL      CUPauseShortcut(NSEvent *event);
NSString *CUShortcutText(int keychar, int keymod);  /* nil: none */
BOOL      CURecordShortcut(NSEvent *event);

/* Cut/copy/paste/select all without needing these entries in the menu bar */
BOOL      CUEditKeyEquivalent(NSEvent *event);

@interface CUWindow : NSWindow
@end

/* directory of a disk or tape image, in the colours of the emulated machine */
@interface CUImageBrowser : NSObject <NSOpenSavePanelDelegate, NSTableViewDataSource, NSTableViewDelegate>
{
    CGFloat fontSize;
    NSColor *ink;
    NSColor *paper;
}
@property (strong) NSView *view;
@property (strong) NSTableView *table;
@property (strong) NSArray *lines;
@property (copy) NSString *shownPath;
- (id)initWithSize:(NSSize)size fontSize:(CGFloat)points note:(NSString *)note;
- (void)showPath:(NSString *)path;
- (int)selectedFile;                        /* 0: none */
@end

/* Follows the mouse by itself. The tracking of AppKit would stop the emulation
 * while the knob is held, and nobody could hear what happens. */
@interface CULiveSlider : NSSlider
@end

@interface CUTextField : NSTextField
@end

#endif
