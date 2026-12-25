/*
 * cocoa_statusbar.m - Native status bar below the emulated screen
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

#import "cocoa_private.h"

typedef struct {
    int enabled;
    int dual;
    int track[2];
    int side[2];
    int led[2][2];
} drive_info_t;

static drive_info_t drives[4];
static NSString *driveImage[4][2];
static NSString *tapeImage = nil;
static NSString *message = nil;
static NSString *note = nil;
static NSDate *noteEnd = nil;
static int speedPercent, speedFps, speedWarp, speedPaused;
static int tapeEnabled, tapeMotor, tapeControl, tapeCounter;

@interface CUStatusBar : NSView
@end

static NSMutableArray *bars = nil;

static void redraw(void)
{
    for (CUStatusBar *bar in bars) {
        [bar setNeedsDisplay:YES];
    }
}

/* ------------------------------------------------------------------ */

#define SPEED_WIDTH 150
#define TAPE_WIDTH  90
#define DRIVE_WIDTH 74

@implementation CUStatusBar

- (BOOL)isOpaque
{
    return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (NSRect)driveRect:(int)unit drive:(int)drive
{
    CGFloat x = NSWidth([self bounds]) - 6;
    int u, d;

    for (u = 3; u >= 0; u--) {
        if (!drives[u].enabled) {
            continue;
        }
        for (d = drives[u].dual ? 1 : 0; d >= 0; d--) {
            x -= DRIVE_WIDTH;
            if (u == unit && d == drive) {
                return NSMakeRect(x, 0, DRIVE_WIDTH, NSHeight([self bounds]));
            }
        }
    }
    return NSZeroRect;
}

- (NSRect)tapeRect
{
    return tapeEnabled ? NSMakeRect(SPEED_WIDTH, 0, TAPE_WIDTH, NSHeight([self bounds])) : NSZeroRect;
}

static void drawText(NSString *text, NSRect rect, NSColor *color)
{
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    NSDictionary *attributes;

    [style setLineBreakMode:NSLineBreakByTruncatingTail];
    attributes = [NSDictionary dictionaryWithObjectsAndKeys:
        [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular], NSFontAttributeName,
        color, NSForegroundColorAttributeName,
        style, NSParagraphStyleAttributeName, nil];
    rect.origin.y = 4;
    rect.size.height = 15;
    [text drawInRect:rect withAttributes:attributes];
}

static void drawLed(CGFloat x, NSColor *color, int pwm)
{
    NSBezierPath *path = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x, 8, 8, 8)];
    CGFloat level = pwm / 1000.0;

    if (level > 1) {
        level = 1;
    }
    [[NSColor colorWithCalibratedWhite:0.5 alpha:0.35] set];
    [path fill];
    if (level > 0) {
        [[color colorWithAlphaComponent:0.25 + 0.75 * level] set];
        [path fill];
    }
}

- (void)drawRect:(NSRect)dirty
{
    NSRect bounds = [self bounds];
    NSColor *color = [NSColor labelColor];
    NSString *text;
    int u, d;

    [[NSColor windowBackgroundColor] set];
    NSRectFill(bounds);
    [[NSColor separatorColor] set];
    NSRectFillUsingOperation(NSMakeRect(0, NSHeight(bounds) - 1, NSWidth(bounds), 1), NSCompositingOperationSourceOver);

    if (message != nil) {
        drawText(message, NSInsetRect(bounds, 8, 0), [NSColor systemRedColor]);
        return;
    }
    if (note != nil) {
        drawText(note, NSInsetRect(bounds, 8, 0), color);
        return;
    }

    if (speedPaused) {
        text = @"Paused";
    } else {
        text = [NSString stringWithFormat:@"%d%%  %d fps%@", speedPercent, speedFps, speedWarp ? @"  Warp" : @""];
    }
    drawText(text, NSMakeRect(8, 0, SPEED_WIDTH - 10, 0), color);

    if (tapeEnabled) {
        /* stop, start, forward, rewind, record */
        static NSString * const symbols[] = { @"\u25a0", @"\u25b6", @"\u25b6\u25b6", @"\u25c0\u25c0", @"\u25cf" };
        NSString *symbol = tapeControl >= 0 && tapeControl < 5 ? symbols[tapeControl] : @"";

        text = [NSString stringWithFormat:@"Tape %03d %@", tapeCounter, symbol];
        drawText(text, NSMakeRect(SPEED_WIDTH, 0, TAPE_WIDTH, 0),
                 tapeMotor ? color : [NSColor secondaryLabelColor]);
    }

    for (u = 0; u < 4; u++) {
        if (!drives[u].enabled) {
            continue;
        }
        for (d = 0; d <= (drives[u].dual ? 1 : 0); d++) {
            NSRect rect = [self driveRect:u drive:d];
            NSString *name = drives[u].dual ? [NSString stringWithFormat:@"%d:%d", u + 8, d]
                                            : [NSString stringWithFormat:@"%d", u + 8];

            if (drives[u].enabled == 2) {
                drawText([name stringByAppendingString:@": virtual"],
                         NSMakeRect(NSMinX(rect), 0, DRIVE_WIDTH - 8, 0), [NSColor secondaryLabelColor]);
                continue;
            }
            drawText([NSString stringWithFormat:@"%@: %.1f", name, drives[u].track[d] / 2.0],
                     NSMakeRect(NSMinX(rect), 0, DRIVE_WIDTH - 20, 0), color);
            drawLed(NSMaxX(rect) - 18, [NSColor systemRedColor], drives[u].led[d][0]);
            if (drives[u].led[d][1] > 0) {
                drawLed(NSMaxX(rect) - 9, [NSColor systemGreenColor], drives[u].led[d][1]);
            }
        }
    }
}

/* ---- menus ---- */

- (void)command:(NSMenuItem *)sender
{
    NSInteger tag = [sender tag];

    if (!cu_command((int)(tag & 0xff), (int)((tag >> 8) & 0xff), (int)((tag >> 16) & 0xff))) {
        NSBeep();
    }
}

- (void)driveSettings:(NSMenuItem *)sender
{
    CUShowSettingsPage(@"Drive", [NSString stringWithFormat:@"Drive %d settings", (int)[sender tag]]);
}

- (void)add:(NSString *)title command:(int)command unit:(int)unit drive:(int)drive to:(NSMenu *)menu
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:@selector(command:) keyEquivalent:@""];

    [item setTarget:self];
    [item setTag:command | (unit << 8) | (drive << 16)];
    [menu addItem:item];
}

- (void)addImageName:(NSString *)name to:(NSMenu *)menu
{
    if ([name length] > 0) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[name lastPathComponent] action:NULL keyEquivalent:@""];

        [item setEnabled:NO];
        [menu addItem:item];
        [menu addItem:[NSMenuItem separatorItem]];
    }
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    int u, d;

    for (u = 0; u < 4; u++) {
        for (d = 0; d < 2; d++) {
            if (drives[u].enabled && NSPointInRect(p, [self driveRect:u drive:d])) {
                [self addImageName:driveImage[u][d] to:menu];
                [self add:@"Attach Disk Image\u2026" command:CU_CMD_DRIVE_ATTACH unit:u + 8 drive:d to:menu];
                if ([driveImage[u][d] length] > 0) {
                    [self add:@"Detach Disk Image" command:CU_CMD_DRIVE_DETACH unit:u + 8 drive:d to:menu];
                }
                [menu addItem:[NSMenuItem separatorItem]];
                [self add:@"True Drive Emulation" command:CU_CMD_DRIVE_TDE unit:u + 8 drive:0 to:menu];
                [[menu itemAtIndex:[menu numberOfItems] - 1]
                    setState:cu_true_drive(u + 8) ? NSControlStateValueOn : NSControlStateValueOff];
                {
                    NSMenuItem *item = [[NSMenuItem alloc]
                        initWithTitle:[NSString stringWithFormat:@"Drive %d Settings\u2026", u + 8]
                               action:@selector(driveSettings:) keyEquivalent:@""];

                    [item setTarget:self];
                    [item setTag:u + 8];
                    [menu addItem:item];
                }
                [menu addItem:[NSMenuItem separatorItem]];
                [self add:[NSString stringWithFormat:@"Reset Drive %d", u + 8]
                  command:CU_CMD_DRIVE_RESET unit:u + 8 drive:0 to:menu];
            }
        }
    }
    if (NSPointInRect(p, [self tapeRect])) {
        [self addImageName:tapeImage to:menu];
        [self add:@"Attach Tape Image\u2026" command:CU_CMD_TAPE_ATTACH unit:0 drive:0 to:menu];
        if ([tapeImage length] > 0) {
            [self add:@"Detach Tape Image" command:CU_CMD_TAPE_DETACH unit:0 drive:0 to:menu];
        }
        [menu addItem:[NSMenuItem separatorItem]];
        [self add:@"Play" command:CU_CMD_TAPE_PLAY unit:0 drive:0 to:menu];
        [self add:@"Stop" command:CU_CMD_TAPE_STOP unit:0 drive:0 to:menu];
        [self add:@"Rewind" command:CU_CMD_TAPE_REWIND unit:0 drive:0 to:menu];
        [self add:@"Fast Forward" command:CU_CMD_TAPE_FFWD unit:0 drive:0 to:menu];
        [self add:@"Record" command:CU_CMD_TAPE_RECORD unit:0 drive:0 to:menu];
        [menu addItem:[NSMenuItem separatorItem]];
        [self add:@"Reset Counter" command:CU_CMD_TAPE_RESETCNT unit:0 drive:0 to:menu];
    } else if (p.x < SPEED_WIDTH) {
        [self add:@"Warp Mode" command:CU_CMD_WARP unit:0 drive:0 to:menu];
        [[menu itemAtIndex:0] setState:speedWarp ? NSControlStateValueOn : NSControlStateValueOff];
        [self add:@"Pause" command:CU_CMD_PAUSE unit:0 drive:0 to:menu];
        [[menu itemAtIndex:1] setState:speedPaused ? NSControlStateValueOn : NSControlStateValueOff];
    }
    if ([menu numberOfItems] > 0) {
        cu_modal_begin();
        [NSMenu popUpContextMenu:menu withEvent:event forView:self];
        cu_modal_end();
    }
}

/* keep the clicks away from the SDL view behind */
- (void)mouseUp:(NSEvent *)event
{
}

- (void)rightMouseDown:(NSEvent *)event
{
    [self mouseDown:event];
}

- (void)rightMouseUp:(NSEvent *)event
{
}

@end

/* ------------------------------------------------------------------ */

/* called for each frame */
void co_sb_update(void *nswindow, int visible)
{
    @autoreleasepool {
        NSWindow *window = (__bridge NSWindow *)nswindow;
        NSView *content = [window contentView];
        CUStatusBar *bar = nil;

        if (content == nil) {
            return;
        }
        if (note != nil && [noteEnd timeIntervalSinceNow] < 0) {
            note = nil;
            redraw();
        }
        for (CUStatusBar *b in bars) {
            if ([b superview] == content) {
                bar = b;
            }
        }
        if (!visible) {
            if (bar != nil) {
                [bar removeFromSuperview];
                [bars removeObjectIdenticalTo:bar];
            }
            return;
        }
        if (bar == nil) {
            NSRect rect = [content bounds];

            if ([content isFlipped]) {
                rect.origin.y = NSMaxY(rect) - CO_STATUSBAR_HEIGHT;
            }
            rect.size.height = CO_STATUSBAR_HEIGHT;
            bar = [[CUStatusBar alloc] initWithFrame:rect];
            [bar setAutoresizingMask:NSViewWidthSizable | ([content isFlipped] ? NSViewMinYMargin : NSViewMaxYMargin)];
            if (bars == nil) {
                bars = [NSMutableArray array];
            }
            [bars addObject:bar];
            [content addSubview:bar positioned:NSWindowAbove relativeTo:nil];
        } else if ([[content subviews] lastObject] != bar) {
            /* SDL has created a new rendering view */
            [content addSubview:bar positioned:NSWindowAbove relativeTo:nil];
        }
    }
}

void co_sb_speed(int percent, int fps, int warp, int paused)
{
    if (percent != speedPercent || fps != speedFps || warp != speedWarp || paused != speedPaused) {
        speedPercent = percent;
        speedFps = fps;
        speedWarp = warp;
        speedPaused = paused;
        redraw();
    }
}

void co_sb_drive_enable(int unit, int enabled, int dual)
{
    if (unit >= 0 && unit < 4) {
        drives[unit].enabled = enabled;
        drives[unit].dual = dual;
        redraw();
    }
}

void co_sb_drive_track(int unit, int drive, int half_track, int side)
{
    if (unit >= 0 && unit < 4 && drive >= 0 && drive < 2) {
        drives[unit].track[drive] = half_track;
        drives[unit].side[drive] = side;
        redraw();
    }
}

void co_sb_drive_led(int unit, int drive, int led1, int led2)
{
    if (unit >= 0 && unit < 4 && drive >= 0 && drive < 2
        && (drives[unit].led[drive][0] != led1 || drives[unit].led[drive][1] != led2)) {
        drives[unit].led[drive][0] = led1;
        drives[unit].led[drive][1] = led2;
        redraw();
    }
}

void co_sb_drive_image(int unit, int drive, const char *image)
{
    if (unit >= 0 && unit < 4 && drive >= 0 && drive < 2) {
        driveImage[unit][drive] = image != NULL ? CUString(image) : nil;
    }
}

void co_sb_tape(int enabled, int motor, int control, int counter)
{
    if (enabled != tapeEnabled || motor != tapeMotor || control != tapeControl || counter != tapeCounter) {
        tapeEnabled = enabled;
        tapeMotor = motor;
        tapeControl = control;
        tapeCounter = counter;
        redraw();
    }
}

void co_sb_tape_image(const char *image)
{
    tapeImage = image != NULL ? CUString(image) : nil;
}

void co_sb_note(const char *text)
{
    @autoreleasepool {
        note = CUString(text);
        noteEnd = [NSDate dateWithTimeIntervalSinceNow:4];
        redraw();
    }
}

void co_sb_message(const char *text)
{
    @autoreleasepool {
        NSString *s = text != NULL ? CUString(text) : nil;

        if (s != message && ![s isEqualToString:message]) {
            message = s;
            redraw();
        }
    }
}
