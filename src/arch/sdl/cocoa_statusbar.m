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
static struct {
    int available;
    int state;
} joyports[CO_JOYPORTS];
static int recording = CO_REC_NONE;
static NSTimeInterval recordingTime, recordingSeen;

@interface CUStatusBar : NSView
@property (strong) NSButton *pictureButton;
@property (strong) NSButton *soundButton;
@end

static NSMutableArray *bars = nil;

static void redraw(void)
{
    for (CUStatusBar *bar in bars) {
        [bar setNeedsDisplay:YES];
    }
}

/* ------------------------------------------------------------------ */

#define SPEED_WIDTH 140
#define TAPE_WIDTH  84
#define DRIVE_WIDTH 74
#define ICON_WIDTH  26
#define JOY_WIDTH   20
#define REC_WIDTH   58

/* ------------------------------------------------------------------ */
/* pop-overs with sliders */

@implementation CULiveSlider

- (void)follow:(NSEvent *)event
{
    const CGFloat knob = 20;
    CGFloat x = [self convertPoint:[event locationInWindow] fromView:nil].x;
    double part = (x - knob / 2) / (NSWidth([self bounds]) - knob);

    if ([self isEnabled]) {
        part = part < 0 ? 0 : part > 1 ? 1 : part;
        [self setDoubleValue:[self minValue] + part * ([self maxValue] - [self minValue])];
        [self sendAction:[self action] to:[self target]];
    }
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (void)mouseDown:(NSEvent *)event
{
    [self follow:event];
}

- (void)mouseDragged:(NSEvent *)event
{
    [self follow:event];
}

- (void)mouseUp:(NSEvent *)event
{
}

@end

@interface CULevelsView : NSView
@end

@implementation CULevelsView

- (BOOL)performKeyEquivalent:(NSEvent *)event
{
    return CUPauseShortcut(event) || [super performKeyEquivalent:event];
}

@end

@interface CULevels : NSObject <NSPopoverDelegate>
{
    int kind, count;
    cu_level_t levels[CU_LEVELS_MAX];
    int kept[CU_LEVELS_MAX];        /* the values in the settings file */
    char filter[64];                /* its resource, or "" */
    int keptFilter;
}
@property (strong) NSPopover *popover;
@property (strong) NSMutableArray *sliders;
@property (strong) NSMutableArray *numbers;
@property (strong) NSButton *crt;
- (void)showBelow:(NSView *)view kind:(int)which;
- (void)refresh;
@end

NSView *CULevelsTop = nil;
static CULevels *shownLevels = nil;
static CULevels *closedLevels = nil;        /* keeps it until its window is gone */
static NSTimeInterval levelsClosed = 0;
static int levelsClosedKind = -1;

@implementation CULevels

- (void)showNumber:(int)i
{
    cu_level_t *l = &levels[i];
    double part = (double)(l->value - l->min) / (l->max - l->min);
    char text[40];

    snprintf(text, sizeof text, l->format, l->low + part * (l->high - l->low));
    [[[self numbers] objectAtIndex:i] setStringValue:CUString(text)];
}

- (void)moved:(NSSlider *)sender
{
    int i = (int)[sender tag];
    cu_level_t *l = &levels[i];
    int value = l->min + (int)(pow([sender doubleValue], l->power) * (l->max - l->min) + 0.5);

    if (value != l->value && cu_slide(l->resource, value)) {
        l->value = value;
        [self showNumber:i];
        [self keepSoon];
    }
}

/* What is set here stays, like in the settings window. */
- (void)keep
{
    const char *changed[CU_LEVELS_MAX + 1];
    cu_level_t now[CU_LEVELS_MAX];
    char resource[64];
    int i, j, n = cu_levels(kind, now), changes = 0, on;

    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(keep) object:nil];
    for (i = 0; i < count; i++) {
        for (j = 0; j < n; j++) {
            if (strcmp(now[j].resource, levels[i].resource) == 0 && now[j].value != kept[i]) {
                kept[i] = now[j].value;
                changed[changes++] = levels[i].resource;
            }
        }
    }
    on = cu_crt_filter(resource, sizeof resource);
    if (filter[0] != 0 && strcmp(resource, filter) == 0 && on != keptFilter) {
        keptFilter = on;
        changed[changes++] = filter;
    }
    cu_keep(changed, changes);
}

/* not for each step of a slider */
- (void)keepSoon
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(keep) object:nil];
    [self performSelector:@selector(keep) withObject:nil afterDelay:1
                  inModes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
}

- (void)refresh
{
    cu_level_t now[CU_LEVELS_MAX];
    char resource[64];
    int i, n = cu_levels(kind, now);

    if (n != count) {       /* another SID or screen */
        [[self popover] close];
        return;
    }
    for (i = 0; i < n; i++) {
        if (strcmp(now[i].resource, levels[i].resource) != 0) {
            [[self popover] close];
            return;
        }
    }
    memcpy(levels, now, sizeof levels);
    for (i = 0; i < n; i++) {
        double part = (double)(levels[i].value - levels[i].min) / (levels[i].max - levels[i].min);

        [[[self sliders] objectAtIndex:i] setDoubleValue:pow(part < 0 ? 0 : part, 1 / levels[i].power)];
        [[[self sliders] objectAtIndex:i] setEnabled:levels[i].enabled != 0];
        [[[self numbers] objectAtIndex:i] setTextColor:
            levels[i].enabled ? [NSColor labelColor] : [NSColor disabledControlTextColor]];
        [self showNumber:i];
    }
    [[self crt] setState:cu_crt_filter(resource, sizeof resource) == 1 ? NSControlStateValueOn : NSControlStateValueOff];
}

- (void)defaults:(id)sender
{
    int i;

    for (i = 0; i < count; i++) {
        cu_slide(levels[i].resource, levels[i].standard);
    }
    [self refresh];
    [self keepSoon];
}

- (void)crtSwitched:(NSButton *)sender
{
    char resource[64];
    int on = cu_crt_filter(resource, sizeof resource);

    if (on < 0 || !cu_enter(resource, CU_EDIT_INT, on == 1 ? "0" : "1", 0, 0)) {
        NSBeep();
    }
    [self keepSoon];
}

- (void)popoverWillClose:(NSNotification *)notification
{
    [self keep];
    closedLevels = self;
    levelsClosed = [NSDate timeIntervalSinceReferenceDate];
    levelsClosedKind = kind;
    if (shownLevels == self) {
        shownLevels = nil;
    }
}

- (void)showBelow:(NSView *)view kind:(int)which
{
    const CGFloat width = 330, row = 25, edge = 14;
    CGFloat y;
    NSView *content;
    NSButton *button;
    NSViewController *owner = [[NSViewController alloc] init];
    NSFont *font = [NSFont systemFontOfSize:12];
    char resource[64];
    BOOL crtSwitch;
    int i;

    kind = which;
    count = cu_levels(kind, levels);
    if (count == 0) {
        return;
    }
    keptFilter = kind == CU_LEVELS_PICTURE ? cu_crt_filter(resource, sizeof resource) : -1;
    crtSwitch = keptFilter >= 0;
    snprintf(filter, sizeof filter, "%s", crtSwitch ? resource : "");
    for (i = 0; i < count; i++) {
        kept[i] = levels[i].value;
    }
    [self setSliders:[NSMutableArray array]];
    [self setNumbers:[NSMutableArray array]];

    y = edge + 30 + count * row + (crtSwitch ? row + 4 : 0) + 8 + NSHeight([CULevelsTop frame]);
    content = [[CULevelsView alloc] initWithFrame:NSMakeRect(0, 0, width, y)];
    y -= 8;
    if (CULevelsTop != nil) {
        y -= NSHeight([CULevelsTop frame]);
        [CULevelsTop setFrameOrigin:NSMakePoint(0, y)];
        [content addSubview:CULevelsTop];
    }
    for (i = 0; i < count; i++) {
        NSTextField *label, *number;
        CULiveSlider *slider;

        if (crtSwitch && !levels[i].enabled && strstr(levels[i].resource, "PAL") == NULL) {
            continue;
        }
        if (crtSwitch && [self crt] == nil && strstr(levels[i].resource, "PAL") != NULL) {
            /* the sliders below it need this */
            y -= row + 4;
            [self setCrt:[[NSButton alloc] initWithFrame:NSMakeRect(edge, y + 4, width - 2 * edge, 18)]];
            [[self crt] setButtonType:NSButtonTypeSwitch];
            [[self crt] setTitle:@"CRT emulation"];
            [[self crt] setFont:font];
            [[self crt] setTarget:self];
            [[self crt] setAction:@selector(crtSwitched:)];
            [content addSubview:[self crt]];
        }
        y -= row;
        label = CULabel(CUString(levels[i].title), font);
        [label setFrame:NSMakeRect(edge, y + 4, 108, 17)];
        [content addSubview:label];
        slider = [[CULiveSlider alloc] initWithFrame:NSMakeRect(edge + 108, y + 2, width - 2 * edge - 108 - 58, 20)];
        [slider setMinValue:0];
        [slider setMaxValue:1];
        [slider setTag:i];
        [slider setTarget:self];
        [slider setAction:@selector(moved:)];
        [content addSubview:slider];
        [[self sliders] addObject:slider];
        number = CULabel(@"", [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular]);
        [number setAlignment:NSTextAlignmentRight];
        [number setFrame:NSMakeRect(width - edge - 56, y + 4, 56, 17)];
        [content addSubview:number];
        [[self numbers] addObject:number];
    }
    button = [[NSButton alloc] initWithFrame:NSMakeRect(width - edge - 90, edge - 2, 90, 24)];
    [button setButtonType:NSButtonTypeMomentaryPushIn];
    [button setBezelStyle:NSBezelStyleRounded];
    [button setTitle:@"Defaults"];
    [button setFont:font];
    [button setTarget:self];
    [button setAction:@selector(defaults:)];
    [content addSubview:button];

    [owner setView:content];
    [self setPopover:[[NSPopover alloc] init]];
    [[self popover] setBehavior:NSPopoverBehaviorTransient];
    [[self popover] setContentViewController:owner];
    [[self popover] setContentSize:[content frame].size];
    [[self popover] setDelegate:self];
    [self refresh];
    shownLevels = self;
    [[self popover] showRelativeToRect:[view bounds] ofView:view
                         preferredEdge:[view isFlipped] ? NSMinYEdge : NSMaxYEdge];
}

@end

void CUShowLevels(NSView *button, int kind)
{
    BOOL same;

    [[shownLevels popover] close];
    /* the click on its icon has closed it, here or on the way */
    same = levelsClosedKind == kind && [NSDate timeIntervalSinceReferenceDate] - levelsClosed < 0.3;
    levelsClosedKind = -1;
    if (same) {
        return;
    }
    [[[CULevels alloc] init] showBelow:button kind:kind];
}

void CURefreshLevels(void)
{
    [shownLevels refresh];
}

/* ------------------------------------------------------------------ */
/* VICE's own menus, to show parts of them here */

static void *findMenu(void *menu, NSString *title, NSString *path, NSString **parent, int depth)
{
    int i;

    for (i = 0; menu != NULL && depth < 4 && i < cu_count(menu); i++) {
        cu_item_t it;
        NSString *name;
        void *found;

        cu_get(menu, i, &it);
        if (it.kind != CU_SUBMENU) {
            continue;
        }
        name = CUString(it.title);
        if ([name isEqualToString:title]) {
            if (parent != NULL) {
                *parent = path;
            }
            return it.submenu;
        }
        if (it.choice) {
            continue;
        }
        found = findMenu(it.submenu, title,
                         [path length] > 0 ? [NSString stringWithFormat:@"%@>%@", path, name] : name,
                         parent, depth + 1);
        if (found != NULL) {
            return found;
        }
    }
    return NULL;
}

/* returns the path of the settings page it is on, nil if there is no such list */
static NSString *addChoice(NSMenu *menu, NSString *title, NSString *shown)
{
    NSString *path = nil;
    void *found = findMenu(cu_main_menu(), title, @"", &path, 0);
    NSMenuItem *item;

    if (found == NULL || cu_count(found) == 0) {
        return nil;
    }
    item = [[NSMenuItem alloc] initWithTitle:shown action:NULL keyEquivalent:@""];
    [item setSubmenu:CUMenuOf(found, shown)];
    [menu addItem:item];
    return path;
}

/* ------------------------------------------------------------------ */

@interface CUBarButton : NSButton
@end

@implementation CUBarButton

/* a pop-over may have the focus */
- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

@end

@implementation CUStatusBar

- (NSButton *)iconAt:(int)place symbol:(NSString *)symbol fallback:(NSString *)letter tip:(NSString *)tip action:(SEL)action
{
    CGFloat x = NSWidth([self bounds]) - 4 - place * ICON_WIDTH;
    NSButton *button = [[CUBarButton alloc] initWithFrame:NSMakeRect(x, 1, ICON_WIDTH, NSHeight([self bounds]) - 3)];
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tip];

    [button setButtonType:NSButtonTypeMomentaryPushIn];
    [button setBordered:NO];
    [button setTitle:image != nil ? @"" : letter];
    [button setImage:image];
    [button setImagePosition:image != nil ? NSImageOnly : NSNoImage];
    [button setContentTintColor:[NSColor secondaryLabelColor]];
    [button setToolTip:tip];
    [button setAutoresizingMask:NSViewMinXMargin];
    [button setRefusesFirstResponder:YES];
    [button setTarget:self];
    [button setAction:action];
    [button sendActionOn:NSEventMaskLeftMouseDown];
    [self addSubview:button];
    return button;
}

- (id)initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (self != nil) {
        [self setSoundButton:[self iconAt:1 symbol:@"speaker.wave.2.fill" fallback:@"V" tip:@"Volume and sound filter"
                                   action:@selector(showSound:)]];
        [self setPictureButton:[self iconAt:2 symbol:@"slider.horizontal.3" fallback:@"P" tip:@"Picture"
                                     action:@selector(showPicture:)]];
        {
            cu_level_t levels[CU_LEVELS_MAX];

            [[self pictureButton] setHidden:cu_levels(CU_LEVELS_PICTURE, levels) == 0];
            [[self soundButton] setHidden:cu_levels(CU_LEVELS_SOUND, levels) == 0];
        }
    }
    return self;
}

- (void)show:(int)kind from:(NSButton *)button
{
    CUShowLevels(button, kind);
}

- (void)showSound:(NSButton *)sender
{
    [self show:CU_LEVELS_SOUND from:sender];
}

- (void)showPicture:(NSButton *)sender
{
    [self show:CU_LEVELS_PICTURE from:sender];
}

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
    CGFloat x = NSWidth([self bounds]) - 8 - 2 * ICON_WIDTH;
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

/* what is between the tape and the drives */
- (NSRect)freeRect
{
    CGFloat left = SPEED_WIDTH + (tapeEnabled ? TAPE_WIDTH : 0);
    CGFloat right = NSWidth([self bounds]) - 8 - 2 * ICON_WIDTH;
    int u;

    for (u = 0; u < 4; u++) {
        right -= drives[u].enabled ? (drives[u].dual ? 2 : 1) * DRIVE_WIDTH : 0;
    }
    return NSMakeRect(left, 0, MAX(right - left, 0), NSHeight([self bounds]));
}

static CGFloat joystickWidth(void)
{
    CGFloat width = 0;
    int i;

    for (i = 0; i < CO_JOYPORTS; i++) {
        width += joyports[i].available ? JOY_WIDTH : 0;
    }
    return width;
}

- (NSRect)recordingRect
{
    NSRect rect = [self freeRect];

    if (recording == CO_REC_NONE) {
        /* to start one, if the joysticks leave room for it */
        CGFloat room = NSWidth(rect) - (joystickWidth() > 0 ? joystickWidth() + 8 : 0);

        if (room < 14) {
            room = NSWidth(rect);
        }
        rect.size.width = room >= REC_WIDTH ? REC_WIDTH : room >= 14 ? 14 : 0;
        return rect;
    }
    /* at least the red dot is always there */
    rect.size.width = NSWidth(rect) < REC_WIDTH ? 14 : REC_WIDTH;
    return rect;
}

/* in front of the drives, if there is room for them */
- (NSRect)joystickRect
{
    NSRect rect = [self freeRect];
    CGFloat width = joystickWidth();

    if (width == 0 || width + 8 + NSWidth([self recordingRect]) > NSWidth(rect)) {
        return NSZeroRect;
    }
    return NSMakeRect(NSMaxX(rect) - width - 8, 0, width, NSHeight(rect));
}

static void drawJoystick(CGFloat x, int state)
{
    /* up, down, left, right, fire */
    static const int place[5][2] = { { 1, 2 }, { 1, 0 }, { 0, 1 }, { 2, 1 }, { 1, 1 } };
    int i;

    for (i = 0; i < 5; i++) {
        BOOL on = i < 4 ? (state & (1 << i)) != 0 : (state & 0xff0) != 0;

        [on ? (i < 4 ? [NSColor systemGreenColor] : [NSColor systemRedColor])
            : [NSColor colorWithCalibratedWhite:0.5 alpha:0.45] set];
        NSRectFillUsingOperation(NSMakeRect(x + place[i][0] * 5, 5 + place[i][1] * 5, 4, 4), NSCompositingOperationSourceOver);
    }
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
        drawText(message, NSMakeRect(8, 0, NSWidth(bounds) - 24 - 2 * ICON_WIDTH, 0), [NSColor systemRedColor]);
        return;
    }
    if (note != nil) {
        drawText(note, NSMakeRect(8, 0, NSWidth(bounds) - 24 - 2 * ICON_WIDTH, 0), color);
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

    if (recording == CO_REC_NONE && NSWidth([self recordingRect]) > 0) {
        NSRect rect = [self recordingRect];

        /* without the text if there is little space */
        drawLed(NSMinX(rect), [NSColor systemRedColor], 0);
        if (NSWidth(rect) >= REC_WIDTH) {
            drawText(@"Rec", NSMakeRect(NSMinX(rect) + 12, 0, REC_WIDTH - 12, 0), [NSColor secondaryLabelColor]);
        }
    }
    if (recording != CO_REC_NONE) {
        NSRect rect = [self recordingRect];

        drawLed(NSMinX(rect), [NSColor systemRedColor], 1000);
        if (NSWidth(rect) >= REC_WIDTH) {
            drawText([NSString stringWithFormat:@"%d:%02d", (int)recordingTime / 60, (int)recordingTime % 60],
                     NSMakeRect(NSMinX(rect) + 12, 0, REC_WIDTH - 12, 0), color);
        }
    }
    if (NSWidth([self joystickRect]) > 0) {
        CGFloat x = NSMinX([self joystickRect]);

        for (u = 0; u < CO_JOYPORTS; u++) {
            if (joyports[u].available) {
                drawJoystick(x, joyports[u].state);
                x += JOY_WIDTH;
            }
        }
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

    if ((tag & 0xff) == CU_CMD_FLIP_CLEAR && !CUConfirmCommand(@"Clear fliplist")) {
        return;
    }
    if (!cu_command((int)(tag & 0xff), (int)((tag >> 8) & 0xff), (int)((tag >> 16) & 0xff))) {
        NSBeep();
    }
}

- (void)showControllers:(id)sender
{
    co_joy_show(-1);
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

- (void)settingsPage:(NSMenuItem *)sender
{
    NSString *path = [sender representedObject];
    NSRange last = [path rangeOfString:@">" options:NSBackwardsSearch];

    if (last.location != NSNotFound) {
        CUShowSettingsPage([path substringToIndex:last.location], [path substringFromIndex:last.location + 1]);
    }
}

- (void)add:(NSString *)title settings:(NSString *)path to:(NSMenu *)menu
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:@selector(settingsPage:) keyEquivalent:@""];

    [item setTarget:self];
    [item setRepresentedObject:path];
    [menu addItem:item];
}

- (void)check:(BOOL)on in:(NSMenu *)menu
{
    [[menu itemAtIndex:[menu numberOfItems] - 1] setState:on ? NSControlStateValueOn : NSControlStateValueOff];
}

- (void)startProgram:(NSMenuItem *)sender
{
    int tag = (int)[sender tag];

    if (!cu_autostart([[sender representedObject] fileSystemRepresentation], tag & 0xff, (tag >> 8) & 1, tag >> 16)) {
        NSBeep();
    }
}

/* the contents of the image; a program starts when it's picked. unit 1: tape */
- (void)addListing:(NSString *)path unit:(int)unit drive:(int)drive to:(NSMenu *)menu
{
    char *listing = [path length] > 0 ? cu_image_listing([path fileSystemRepresentation]) : NULL;
    NSArray *lines;
    NSUInteger i;

    if (listing == NULL) {
        return;
    }
    lines = [[CUString(listing) uppercaseString] componentsSeparatedByString:@"\n"];
    free(listing);
    for (i = 0; i < [lines count]; i++) {
        NSString *line = [lines objectAtIndex:i];
        BOOL program = i > 0 && i + 2 < [lines count];  /* not the title, nor the free blocks */
        NSMenuItem *item;

        if ([line length] == 0 && !program) {
            continue;
        }
        item = [[NSMenuItem alloc] initWithTitle:line action:program ? @selector(startProgram:) : NULL keyEquivalent:@""];
        [item setAttributedTitle:[[NSAttributedString alloc] initWithString:line attributes:
            [NSDictionary dictionaryWithObject:CUCommodoreFont(11) forKey:NSFontAttributeName]]];
        [item setTarget:program ? self : nil];
        [item setEnabled:program];
        [item setRepresentedObject:path];
        [item setTag:unit | (drive << 8) | ((int)i << 16)];
        [menu addItem:item];
    }
}

/* several disks of a program, to change them quickly */
- (void)addFliplist:(int)unit drive:(int)drive to:(NSMenu *)menu
{
    int current = -1;
    char *text = cu_flip_list(unit, drive, &current);
    NSString *all = text != NULL ? CUString(text) : @"";
    NSArray *paths = [all length] > 0 ? [all componentsSeparatedByString:@"\n"] : [NSArray array];
    NSMenu *list = [[NSMenu alloc] initWithTitle:@"Fliplist"];
    NSMenuItem *item;
    NSUInteger i;

    free(text);
    if ([paths count] > 0) {
        [self add:@"Next Disk" command:CU_CMD_FLIP_NEXT unit:unit drive:drive to:menu];
        [self add:@"Previous Disk" command:CU_CMD_FLIP_PREVIOUS unit:unit drive:drive to:menu];
    }

    [list setAutoenablesItems:NO];
    for (i = 0; i < [paths count]; i++) {
        item = [[NSMenuItem alloc] initWithTitle:[[paths objectAtIndex:i] lastPathComponent]
                                          action:@selector(flipPicked:) keyEquivalent:@""];
        [item setTarget:self];
        [item setTag:unit | (drive << 8)];
        [item setRepresentedObject:[paths objectAtIndex:i]];
        [item setToolTip:[paths objectAtIndex:i]];
        [item setState:(int)i == current ? NSControlStateValueOn : NSControlStateValueOff];
        [list addItem:item];
    }
    if ([paths count] > 0) {
        [list addItem:[NSMenuItem separatorItem]];
    }
    item = [[NSMenuItem alloc] initWithTitle:@"Edit Fliplist\u2026" action:@selector(flipEdit:) keyEquivalent:@""];
    [item setTarget:self];
    [item setTag:unit | (drive << 8)];
    [list addItem:item];
    item = [[NSMenuItem alloc] initWithTitle:@"Add Disk Images\u2026" action:@selector(flipAdd:) keyEquivalent:@""];
    [item setTarget:self];
    [item setTag:unit | (drive << 8)];
    [list addItem:item];
    if ([driveImage[unit - 8][drive] length] > 0) {
        if (current < 0) {
            [self add:@"Add This Disk" command:CU_CMD_FLIP_ADD unit:unit drive:drive to:list];
        } else {
            [self add:@"Remove This Disk" command:CU_CMD_FLIP_REMOVE unit:unit drive:drive to:list];
        }
    }
    if ([paths count] > 0) {
        [self add:@"Clear List" command:CU_CMD_FLIP_CLEAR unit:unit drive:drive to:list];
    }
    [list addItem:[NSMenuItem separatorItem]];
    [self add:@"Load Fliplists\u2026" command:CU_CMD_FLIP_LOAD unit:unit drive:drive to:list];
    [self add:@"Save Fliplists\u2026" command:CU_CMD_FLIP_SAVE unit:unit drive:drive to:list];

    item = [[NSMenuItem alloc] initWithTitle:@"Fliplist" action:NULL keyEquivalent:@""];
    [item setSubmenu:list];
    [menu addItem:item];
}

- (void)flipPicked:(NSMenuItem *)sender
{
    if (!cu_flip_attach((int)[sender tag] & 0xff, (int)[sender tag] >> 8, [[sender representedObject] fileSystemRepresentation])) {
        NSBeep();
    }
}

- (void)flipEdit:(NSMenuItem *)sender
{
    co_flip_edit((int)[sender tag] & 0xff, (int)[sender tag] >> 8, 0);
}

- (void)flipAdd:(NSMenuItem *)sender
{
    /* not while the menu is still being closed */
    [self performSelector:@selector(flipChoose:) withObject:[NSNumber numberWithInteger:[sender tag]] afterDelay:0];
}

- (void)flipChoose:(NSNumber *)place
{
    int unit = [place intValue] & 0xff, drive = [place intValue] >> 8;
    NSOpenPanel *panel = [NSOpenPanel openPanel];

    [panel setAllowsMultipleSelection:YES];
    [panel setMessage:[NSString stringWithFormat:@"Disk images for the fliplist of drive %d", unit]];
    [panel setPrompt:@"Add"];
    cu_modal_begin();
    if ([panel runModal] == NSModalResponseOK) {
        NSMutableArray *paths = [NSMutableArray array];

        for (NSURL *url in [panel URLs]) {
            [paths addObject:[url path]];
        }
        [self flipAddPaths:paths unit:unit drive:drive];
    }
    cu_modal_end();
}

- (void)flipAddPaths:(NSArray *)paths unit:(int)unit drive:(int)drive
{
    int added = 0;

    /* "Disk 2" before "Disk 10" */
    for (NSString *path in [paths sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
        return [(NSString *)a compare:b options:NSCaseInsensitiveSearch | NSNumericSearch];
    }]) {
        added += cu_flip_add(unit, drive, [path fileSystemRepresentation]);
    }
    co_sb_note([[NSString stringWithFormat:added == 1 ? @"%d disk added to the fliplist" : @"%d disks added to the fliplist",
                 added] UTF8String]);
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
    BOOL contents = [event type] == NSEventTypeRightMouseDown || ([event modifierFlags] & NSEventModifierFlagControl) != 0;
    int u, d;

    [menu setAutoenablesItems:NO];
    if (contents) {
        for (u = 0; u < 4; u++) {
            for (d = 0; d < 2; d++) {
                if (drives[u].enabled && NSPointInRect(p, [self driveRect:u drive:d])) {
                    [self addListing:driveImage[u][d] unit:u + 8 drive:d to:menu];
                }
            }
        }
        if (NSPointInRect(p, [self tapeRect])) {
            [self addListing:tapeImage unit:1 drive:0 to:menu];
        }
        if ([menu numberOfItems] > 0) {
            cu_menu_begin();
            CUOpenMenu = menu;
            [NSMenu popUpContextMenu:menu withEvent:event forView:self];
            CUOpenMenu = nil;
            cu_menu_end();
            return;
        }
    }

    for (u = 0; u < 4; u++) {
        for (d = 0; d < 2; d++) {
            if (drives[u].enabled && NSPointInRect(p, [self driveRect:u drive:d])) {
                [self addImageName:driveImage[u][d] to:menu];
                [self add:@"Attach Disk Image\u2026" command:CU_CMD_DRIVE_ATTACH unit:u + 8 drive:d to:menu];
                if ([driveImage[u][d] length] > 0) {
                    [self add:@"Detach Disk Image" command:CU_CMD_DRIVE_DETACH unit:u + 8 drive:d to:menu];
                }
                [menu addItem:[NSMenuItem separatorItem]];
                [self addFliplist:u + 8 drive:d to:menu];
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
        [menu addItem:[NSMenuItem separatorItem]];
        {
            NSString *path = addChoice(menu, @"Tapeport devices", @"Tapeport Device");

            if (path != nil) {
                [self add:@"Tapeport Settings\u2026" settings:path to:menu];
            }
        }
    } else if (recording == CO_REC_NONE && NSPointInRect(p, [self recordingRect])) {
        addChoice(menu, @"Create video recording", @"Record Video");
        addChoice(menu, @"Create sound recording", @"Record Sound");
        [self add:@"Record Events" command:CU_CMD_RECORD_EVENTS unit:0 drive:0 to:menu];
    } else if (NSPointInRect(p, [self recordingRect])) {
        static NSString * const what[] = { @"", @"Stop Sound Recording", @"Stop Video Recording", @"Stop Event Recording" };

        [self add:what[recording] command:CU_CMD_STOP_RECORDING unit:0 drive:0 to:menu];
    } else if (NSPointInRect(p, [self joystickRect])) {
        void *mainMenu = cu_main_menu();
        NSString *path = nil;
        BOOL two = findMenu(mainMenu, @"Native joystick port 2", @"", NULL, 0) != NULL;

        addChoice(menu, @"Native joystick port", @"Control Port");
        addChoice(menu, @"Native joystick port 1", @"Control Port 1");
        addChoice(menu, @"Native joystick port 2", @"Control Port 2");
        if ([menu numberOfItems] > 0) {
            [menu addItem:[NSMenuItem separatorItem]];
        }
        if (two) {
            [self add:@"Swap Joysticks" command:CU_CMD_JOY_SWAP unit:0 drive:0 to:menu];
            [self check:cu_joy_swapped() in:menu];
        }
        [self add:@"Allow Keyboard Joysticks" command:CU_CMD_JOY_KEYSET unit:0 drive:0 to:menu];
        [self check:cu_joy_keyset() in:menu];
        {
            NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Define Keys and Controllers\u2026"
                                                          action:@selector(showControllers:) keyEquivalent:@""];

            [item setTarget:self];
            [menu addItem:item];
        }
        if (findMenu(mainMenu, @"Joystick settings", @"", &path, 0) != NULL) {
            [self add:@"Joystick Settings\u2026" settings:[path stringByAppendingString:@">Joystick settings"] to:menu];
        }
    } else if (p.x < SPEED_WIDTH) {
        [self add:@"Warp Mode" command:CU_CMD_WARP unit:0 drive:0 to:menu];
        [[menu itemAtIndex:0] setState:speedWarp ? NSControlStateValueOn : NSControlStateValueOff];
        [self add:@"Pause" command:CU_CMD_PAUSE unit:0 drive:0 to:menu];
        [[menu itemAtIndex:1] setState:speedPaused ? NSControlStateValueOn : NSControlStateValueOff];
    }
    if ([menu numberOfItems] > 0) {
        cu_menu_begin();
        CUOpenMenu = menu;
        [NSMenu popUpContextMenu:menu withEvent:event forView:self];
        CUOpenMenu = nil;
        cu_menu_end();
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

/* Full screen: the bar comes when the pointer is moved to the lower edge, and
 * goes when it leaves or rests. The limit is above the place that opens the Dock. */
static BOOL wantedInFullscreen(NSWindow *window, NSView *content, BOOL shown)
{
    static NSPoint last;
    static NSTimeInterval moved;
    static BOOL known = NO;
    NSPoint p = [window mouseLocationOutsideOfEventStream];
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    BOOL there = p.x >= 0 && p.x <= NSWidth([content bounds])
                 && p.y >= -2 && p.y <= CO_STATUSBAR_HEIGHT + (shown ? 24 : 6);

    if (!known || p.x != last.x || p.y != last.y) {
        moved = known ? now : 0;            /* not if it's there from the start */
        last = p;
        known = YES;
    }
    return shownLevels != nil || note != nil || (there && now - moved < 3);
}

/* called for each frame */
int co_sb_update(void *nswindow, int visible, int fullscreen)
{
    @autoreleasepool {
        NSWindow *window = (__bridge NSWindow *)nswindow;
        NSView *content = [window contentView];
        CUStatusBar *bar = nil;

        if (content == nil) {
            return 0;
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
        if (fullscreen) {
            visible = wantedInFullscreen(window, content, bar != nil);
        }
        if (!visible) {
            if (bar != nil) {
                [bar removeFromSuperview];
                [bars removeObjectIdenticalTo:bar];
            }
            return 0;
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
        return fullscreen != 0;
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

void co_sb_joyport(int port, int available, int state)
{
    if (joyports[port].available != available || joyports[port].state != state) {
        joyports[port].available = available;
        joyports[port].state = state;
        redraw();
    }
}

void co_sb_recording(int kind)
{
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    int seconds = (int)recordingTime;

    if (kind != recording) {
        recording = kind;
        recordingTime = 0;
        redraw();
    } else if (kind != CO_REC_NONE && !speedPaused && now - recordingSeen < 1) {
        recordingTime += now - recordingSeen;
        if ((int)recordingTime != seconds) {
            redraw();
        }
    }
    recordingSeen = now;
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
