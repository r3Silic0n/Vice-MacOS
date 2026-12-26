/*
 * cocoa_joywindow.m - Window to set up the keysets and game controllers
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

static const char * const slotNames[CU_JOY_SLOTS] = {
    "Up", "Down", "Left", "Right", "Fire", "Fire 2", "Fire 3", "Fire 4", "Fire 5", "Fire 6", "Fire 7", "Fire 8",
    "Up left", "Up right", "Down left", "Down right", "Paddle X", "Paddle Y"
};

/* ------------------------------------------------------------------ */

/* one direction or button: its name, and what is set for it */
@interface CUJoyCell : NSView
{
@public
    int slot;
    BOOL wide;                  /* name and value side by side */
    BOOL learning;
    BOOL pressed;
}
@property (copy) NSString *value;
@property (assign) id target;
@end

@implementation CUJoyCell

- (BOOL)isFlipped
{
    return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (void)mouseDown:(NSEvent *)event
{
}

- (void)mouseUp:(NSEvent *)event
{
    if (NSPointInRect([self convertPoint:[event locationInWindow] fromView:nil], [self bounds])) {
        [[self target] performSelector:@selector(cellUsed:) withObject:self];
    }
}

- (void)drawRect:(NSRect)dirty
{
    NSRect box = NSInsetRect([self bounds], 1.5, 1.5);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:box xRadius:7 yRadius:7];
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    NSString *name = CUString(slotNames[slot]);
    NSString *text = learning ? @"\u2026" : [[self value] length] > 0 ? [self value] : @"\u2013";
    BOOL set = learning || [[self value] length] > 0;
    NSDictionary *small, *large;
    CGFloat width = NSWidth(box) - 12;

    [(pressed ? [[NSColor systemGreenColor] colorWithAlphaComponent:0.35] : [NSColor controlBackgroundColor]) setFill];
    [path fill];
    [(learning ? [NSColor controlAccentColor] : [NSColor separatorColor]) setStroke];
    [path setLineWidth:learning ? 2.5 : 1];
    [path stroke];

    [style setLineBreakMode:NSLineBreakByTruncatingTail];
    [style setAlignment:wide ? NSTextAlignmentLeft : NSTextAlignmentCenter];
    small = [NSDictionary dictionaryWithObjectsAndKeys:[NSFont systemFontOfSize:wide ? 12 : 10], NSFontAttributeName,
             wide ? [NSColor labelColor] : [NSColor secondaryLabelColor], NSForegroundColorAttributeName,
             style, NSParagraphStyleAttributeName, nil];
    style = [style mutableCopy];
    [style setAlignment:wide ? NSTextAlignmentRight : NSTextAlignmentCenter];
    large = [NSDictionary dictionaryWithObjectsAndKeys:
             wide ? [NSFont systemFontOfSize:12] : [NSFont boldSystemFontOfSize:12], NSFontAttributeName,
             set ? [NSColor labelColor] : [NSColor tertiaryLabelColor], NSForegroundColorAttributeName,
             style, NSParagraphStyleAttributeName, nil];
    if (wide) {
        CGFloat y = floor((NSHeight([self bounds]) - 16) / 2);

        [name drawInRect:NSMakeRect(NSMinX(box) + 8, y, 66, 16) withAttributes:small];
        [text drawInRect:NSMakeRect(NSMinX(box) + 74, y, NSWidth(box) - 82, 16) withAttributes:large];
    } else {
        /* two of them fit below each other, the tooltip has them all */
        NSArray *lines = [text componentsSeparatedByString:@", "];
        BOOL two = [lines count] > 1;

        [name drawInRect:NSMakeRect(NSMinX(box) + 6, two ? 4 : 9, width, 14) withAttributes:small];
        [[lines objectAtIndex:0] drawInRect:NSMakeRect(NSMinX(box) + 4, two ? 18 : 26, width + 4, 16) withAttributes:large];
        if (two) {
            [[lines objectAtIndex:1] drawInRect:NSMakeRect(NSMinX(box) + 4, 32, width + 4, 16) withAttributes:large];
        }
    }
}

@end

/* swallows the keys, SDL has already told us about them */
@interface CUJoyView : NSView
@end

@implementation CUJoyView

- (BOOL)isFlipped
{
    return YES;
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

- (void)keyDown:(NSEvent *)event
{
}

- (void)keyUp:(NSEvent *)event
{
}

@end

/* ------------------------------------------------------------------ */

@interface CUJoyWindow : NSObject <NSWindowDelegate>
{
    CUWindow *window;
    CUJoyView *view;
    NSPopUpButton *devices, *port;
    NSMutableArray *cells;
    NSButton *defaults, *load, *save;
    NSTextField *hint;
    NSTimer *timer;
    int device;
    int learnSlot;
    BOOL sequence;
}
- (void)show:(int)which;
- (void)refresh;
- (void)learned:(int)slot;
- (void)deviceListChanged;
- (BOOL)hasFocus;
@end

static CUJoyWindow *joyWindow = nil;

@implementation CUJoyWindow

- (NSButton *)button:(NSString *)title action:(SEL)action x:(CGFloat)x width:(CGFloat)width
{
    NSButton *button = [[NSButton alloc] initWithFrame:NSMakeRect(x, 346, width, 28)];

    [button setButtonType:NSButtonTypeMomentaryPushIn];
    [button setBezelStyle:NSBezelStyleRounded];
    [button setTitle:title];
    [button setTarget:self];
    [button setAction:action];
    [button setRefusesFirstResponder:YES];
    [view addSubview:button];
    return button;
}

- (NSPopUpButton *)popup:(NSString *)title y:(CGFloat)y action:(SEL)action
{
    NSTextField *label = CULabel(title, [NSFont systemFontOfSize:13]);
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(100, y, 250, 26) pullsDown:NO];

    [label setAlignment:NSTextAlignmentRight];
    [label setFrame:NSMakeRect(12, y + 5, 82, 17)];
    [view addSubview:label];
    [popup setTarget:self];
    [popup setAction:action];
    [popup setRefusesFirstResponder:YES];
    [[popup menu] setAutoenablesItems:NO];
    [view addSubview:popup];
    return popup;
}

- (void)addCell:(int)slot frame:(NSRect)frame wide:(BOOL)wide
{
    CUJoyCell *cell = [[CUJoyCell alloc] initWithFrame:frame];

    cell->slot = slot;
    cell->wide = wide;
    [cell setTarget:self];
    [cells addObject:cell];
    [view addSubview:cell];
}

- (void)build
{
    /* the numbers of the places are those of a keypad, row by row */
    static const int grid[9] = { 12, 0, 13, 2, 4, 3, 14, 1, 15 };
    const CGFloat left = 20, top = 92, width = 100, height = 52, gap = 6;
    int i;

    window = [[CUWindow alloc] initWithContentRect:NSMakeRect(0, 0, 590, 386)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
          backing:NSBackingStoreBuffered defer:NO];
    [window setReleasedWhenClosed:NO];
    [window setTitle:@"Keys and Controllers"];
    [window setCollectionBehavior:NSWindowCollectionBehaviorFullScreenAuxiliary];
    [window setDelegate:self];
    view = [[CUJoyView alloc] initWithFrame:NSMakeRect(0, 0, 590, 386)];
    cells = [NSMutableArray array];

    devices = [self popup:@"Set up:" y:16 action:@selector(devicePicked:)];
    port = [self popup:@"Use as:" y:48 action:@selector(portPicked:)];

    for (i = 0; i < 9; i++) {
        [self addCell:grid[i] frame:NSMakeRect(left + (i % 3) * (width + gap), top + (i / 3) * (height + gap), width, height)
                 wide:NO];
    }
    for (i = 5; i < 12; i++) {
        [self addCell:i frame:NSMakeRect(356, top + (i - 5) * 31, 214, 27) wide:YES];
    }
    for (i = 0; i < 2; i++) {
        [self addCell:CU_JOY_POTX + i frame:NSMakeRect(left + i * 159, 278, 153, 27) wide:YES];
    }

    hint = CULabel(@"", [NSFont systemFontOfSize:12]);
    [hint setTextColor:[NSColor secondaryLabelColor]];
    [hint setFrame:NSMakeRect(20, 318, 550, 17)];
    [view addSubview:hint];

    [self button:@"Set All\u2026" action:@selector(setAll:) x:14 width:96];
    [self button:@"Clear All" action:@selector(clearAll:) x:112 width:96];
    defaults = [self button:@"Defaults" action:@selector(useDefaults:) x:210 width:96];
    load = [self button:@"Load\u2026" action:@selector(loadMap:) x:388 width:92];
    save = [self button:@"Save\u2026" action:@selector(saveMap:) x:482 width:92];

    [window setContentView:view];
    if (![window setFrameUsingName:@"VICEJoystick"]) {
        [window center];
    }
    [window setFrameAutosaveName:@"VICEJoystick"];
}

/* ---- contents ---- */

- (BOOL)isPad
{
    return device >= CU_JOY_PADS;
}

- (void)updateHint
{
    if (learnSlot >= 0) {
        NSString *name = CUString(slotNames[learnSlot]);

        if (![self isPad]) {
            [hint setStringValue:[NSString stringWithFormat:@"%@: press the key.  Esc: cancel, Delete: none", name]];
        } else if (learnSlot >= CU_JOY_POTX) {
            [hint setStringValue:[NSString stringWithFormat:@"%@: move a stick.  Esc: cancel, Delete: none", name]];
        } else {
            [hint setStringValue:[NSString stringWithFormat:
                @"%@: press the button, D-pad or stick.  Esc: cancel, Delete: none", name]];
        }
    } else if ([port numberOfItems] < 2) {
        [hint setStringValue:@"This machine has no control port for a joystick now."];
    } else {
        [hint setStringValue:[self isPad]
            ? @"Click a field to change it. To test the controller, use it: the fields light up."
            : @"Click a field to change it. To test the keys, press them: the fields light up."];
    }
}

- (void)fillDevices
{
    int i, count = cu_joy_devices();

    [devices removeAllItems];
    for (i = 0; i < count; i++) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:CUString(cu_joy_device_name(i)) action:NULL keyEquivalent:@""];

        /* two controllers may have the same name */
        [item setTag:i];
        [[devices menu] addItem:item];
    }
    if (count == CU_JOY_PADS) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"No game controller connected" action:NULL keyEquivalent:@""];

        [item setTag:-1];
        [item setEnabled:NO];
        [[devices menu] addItem:item];
    }
    if (device >= count) {
        device = 0;
    }
    [devices selectItemAtIndex:device];
}

- (void)fillPorts
{
    int i, used = cu_joy_port(device);

    [port removeAllItems];
    [port addItemWithTitle:@"Not used"];
    [[port lastItem] setTag:-1];
    for (i = 0; i < 16; i++) {
        const char *name = cu_joy_port_name(i);

        if (name != NULL) {
            [port addItemWithTitle:CUString(name)];
            [[port lastItem] setTag:i];
            if (i == used) {
                [port selectItem:[port lastItem]];
            }
        }
    }
    if (used < 0) {
        [port selectItemAtIndex:0];
    }
}

- (void)refresh
{
    if (window == nil || ![window isVisible]) {
        return;
    }
    [self fillPorts];
    for (CUJoyCell *cell in cells) {
        char text[160];

        cu_joy_text(device, cell->slot, text, sizeof text);
        [cell setValue:CUString(text)];
        cell->learning = cell->slot == learnSlot;
        [cell setToolTip:strchr(text, ',') != NULL ? CUString(text) : nil];
        /* controllers have no diagonals, keys no paddles */
        [cell setHidden:cell->slot >= CU_JOY_POTX ? ![self isPad] : cell->slot >= 12 && [self isPad]];
        [cell setNeedsDisplay:YES];
    }
    [defaults setHidden:![self isPad]];
    [load setHidden:![self isPad]];
    [save setHidden:![self isPad]];
    [self updateHint];
}

- (void)tick:(NSTimer *)unused
{
    unsigned int down = learnSlot >= 0 ? 0 : cu_joy_pressed(device);

    for (CUJoyCell *cell in cells) {
        BOOL pressed = cell->slot < CU_JOY_POTX && (down & (1U << cell->slot)) != 0;

        if (pressed != cell->pressed) {
            cell->pressed = pressed;
            [cell setNeedsDisplay:YES];
        }
    }
}

- (void)learn:(int)slot
{
    learnSlot = slot;
    cu_joy_learn(device, slot);
    [window makeFirstResponder:view];
    [self refresh];
}

- (void)learned:(int)slot
{
    /* directions and fire, the rest is rarely needed */
    if (sequence && slot >= 0 && slot < 4) {
        [self learn:slot + 1];
        return;
    }
    sequence = NO;
    learnSlot = -1;
    [self refresh];
}

- (void)stop
{
    sequence = NO;
    [self learn:-1];
}

/* ---- controls ---- */

- (void)cellUsed:(CUJoyCell *)cell
{
    sequence = NO;
    [self learn:cell->slot == learnSlot ? -1 : cell->slot];
}

- (void)devicePicked:(NSPopUpButton *)sender
{
    int picked = (int)[[sender selectedItem] tag];

    if (picked >= 0) {
        device = picked;
    }
    [self stop];
}

- (void)portPicked:(NSPopUpButton *)sender
{
    cu_joy_use(device, (int)[[sender selectedItem] tag]);
    [self stop];
}

- (void)setAll:(id)sender
{
    sequence = YES;
    [self learn:0];
}

- (void)clearAll:(id)sender
{
    cu_joy_clear(device, -1);
    [self stop];
}

- (void)useDefaults:(id)sender
{
    [self stop];
    if (CUAsk(@"Restore the defaults?", @"The keys or buttons you have set for this device are replaced.", @"Restore")) {
        cu_joy_defaults(device);
    }
    [window makeKeyAndOrderFront:nil];
}

- (void)failed:(NSString *)text
{
    NSAlert *alert = [[NSAlert alloc] init];

    [alert setMessageText:text];
    cu_modal_begin();
    [alert runModal];
    cu_modal_end();
}

- (void)loadMap:(id)sender
{
    NSOpenPanel *panel = [NSOpenPanel openPanel];

    [self stop];
    [panel setAllowedFileTypes:[NSArray arrayWithObject:@"vjm"]];
    cu_modal_begin();
    if ([panel runModal] == NSModalResponseOK && !cu_joy_load(device, [[[panel URL] path] fileSystemRepresentation])) {
        [self failed:@"The file could not be loaded."];
    }
    cu_modal_end();
    [self refresh];
}

- (void)saveMap:(id)sender
{
    NSSavePanel *panel = [NSSavePanel savePanel];

    [self stop];
    [panel setAllowedFileTypes:[NSArray arrayWithObject:@"vjm"]];
    [panel setNameFieldStringValue:@"controller.vjm"];
    cu_modal_begin();
    if ([panel runModal] == NSModalResponseOK && !cu_joy_save(device, [[[panel URL] path] fileSystemRepresentation])) {
        [self failed:@"The file could not be saved."];
    }
    cu_modal_end();
}

/* ---- window ---- */

- (void)show:(int)which
{
    if (window == nil) {
        learnSlot = -1;
        device = cu_joy_devices() > CU_JOY_PADS ? CU_JOY_PADS : 0;
        [self build];
    }
    if (which >= 0) {
        device = which;
    }
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:view];
    [self fillDevices];
    if (timer == nil) {
        cu_joy_window(1);
        timer = [NSTimer scheduledTimerWithTimeInterval:0.05 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    }
    [self stop];
}

- (void)deviceListChanged
{
    if (timer != nil) {
        [self fillDevices];
        [self stop];
    }
}

- (BOOL)hasFocus
{
    return timer != nil && [window isKeyWindow];
}

- (void)windowDidResignKey:(NSNotification *)note
{
    if (timer != nil && learnSlot >= 0) {
        [self stop];
    }
}

- (void)windowWillClose:(NSNotification *)note
{
    [timer invalidate];
    timer = nil;
    sequence = NO;
    learnSlot = -1;
    cu_joy_window(0);
}

@end

/* ------------------------------------------------------------------ */

void co_joy_show(int device)
{
    @autoreleasepool {
        if (joyWindow == nil) {
            joyWindow = [[CUJoyWindow alloc] init];
        }
        [joyWindow show:device];
    }
}

void CURefreshJoystick(void)
{
    [joyWindow refresh];
}

void co_joy_learned(int slot)
{
    @autoreleasepool {
        [joyWindow learned:slot];
    }
}

void co_joy_devices_changed(void)
{
    @autoreleasepool {
        [joyWindow deviceListChanged];
    }
}

int co_joy_has_focus(void)
{
    @autoreleasepool {
        return [joyWindow hasFocus] ? 1 : 0;
    }
}
