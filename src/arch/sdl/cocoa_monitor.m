/*
 * cocoa_monitor.m - Native window for the machine language monitor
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

@interface CUMonitor : NSObject <NSWindowDelegate, NSTextFieldDelegate>
{
    CUWindow *window;
    NSTextView *output;
    CUTextField *input;
    NSTextField *prompt;
    NSMutableArray *history;
    NSUInteger historyPos;
    NSMutableArray *queue;          /* lines typed or sent by the buttons */
    BOOL waiting;
}
- (void)show;
- (void)hide;
- (void)append:(NSString *)text;
- (NSString *)readWithPrompt:(NSString *)text;
@end

static CUMonitor *monitor = nil;

@implementation CUMonitor

- (NSFont *)font
{
    return [NSFont userFixedPitchFontOfSize:12];
}

- (void)addButton:(NSString *)title command:(NSString *)command tip:(NSString *)tip x:(CGFloat *)x y:(CGFloat)y to:(NSView *)view
{
    NSButton *button = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 80, 28)];

    [button setTitle:title];
    [button setBezelStyle:NSBezelStyleRounded];
    [button setIdentifier:command];
    [button setToolTip:tip];
    [button setTarget:self];
    [button setAction:@selector(buttonUsed:)];
    [button sizeToFit];
    [button setFrameOrigin:NSMakePoint(*x, y)];
    [button setAutoresizingMask:NSViewMinYMargin];
    [view addSubview:button];
    *x += NSWidth([button frame]) + 2;
}

- (id)init
{
    if ((self = [super init]) != nil) {
        NSRect rect = NSMakeRect(0, 0, 720, 480);
        NSView *view = [[NSView alloc] initWithFrame:rect];
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 40, 720, 402)];
        CGFloat x = 8;

        history = [NSMutableArray array];
        queue = [NSMutableArray array];

        window = [[CUWindow alloc] initWithContentRect:rect
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
              backing:NSBackingStoreBuffered defer:NO];
        [window setReleasedWhenClosed:NO];
        [window setTitle:[NSString stringWithFormat:@"%@ Monitor", CUString(cu_machine_name())]];
        [window setMinSize:NSMakeSize(560, 240)];
        [window setDelegate:self];

        output = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 720, 402)];
        [output setEditable:NO];
        [output setRichText:NO];
        [output setFont:[self font]];
        [output setAutoresizingMask:NSViewWidthSizable];
        [output setVerticallyResizable:YES];
        [output setTextContainerInset:NSMakeSize(6, 6)];
        [scroll setHasVerticalScroller:YES];
        [scroll setDocumentView:output];
        [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];

        prompt = CULabel(@"", [self font]);
        [prompt setFrame:NSMakeRect(8, 11, 90, 18)];
        input = [[CUTextField alloc] initWithFrame:NSMakeRect(100, 8, 612, 24)];
        [input setFont:[self font]];
        [input setAutoresizingMask:NSViewWidthSizable];
        [input setDelegate:self];
        [input setTarget:self];
        [input setAction:@selector(entered:)];
        [[input cell] setSendsActionOnEndEditing:NO];

        [self addButton:@"Continue" command:@"x" tip:@"Leave the monitor (x)" x:&x y:446 to:view];
        [self addButton:@"Step Into" command:@"z" tip:@"Execute one instruction (z)" x:&x y:446 to:view];
        [self addButton:@"Step Over" command:@"n" tip:@"Next instruction, don't stop in subroutines (n)" x:&x y:446 to:view];
        [self addButton:@"Return" command:@"ret" tip:@"Run until the next RTS or RTI (ret)" x:&x y:446 to:view];
        [self addButton:@"Registers" command:@"r" tip:@"Show the CPU registers (r)" x:&x y:446 to:view];
        [self addButton:@"Disassemble" command:@"d" tip:@"Disassemble (d)" x:&x y:446 to:view];
        [self addButton:@"Memory" command:@"m" tip:@"Show memory (m)" x:&x y:446 to:view];
        [self addButton:@"Help" command:@"help" tip:@"List of commands (help)" x:&x y:446 to:view];

        [view addSubview:scroll];
        [view addSubview:prompt];
        [view addSubview:input];
        [window setContentView:view];
        if (![window setFrameUsingName:@"VICEMonitor"]) {
            [window center];
        }
        [window setFrameAutosaveName:@"VICEMonitor"];
    }
    return self;
}

- (void)show
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reallyHide) object:nil];
    if (![window isVisible]) {
        [NSApp activateIgnoringOtherApps:YES];
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:input];
    }
}

- (void)reallyHide
{
    [window orderOut:nil];
}

- (void)hide
{
    /* single stepping closes and reopens the monitor, avoid flicker */
    [self performSelector:@selector(reallyHide) withObject:nil afterDelay:0.3];
}

- (void)append:(NSString *)text
{
    NSTextStorage *storage = [output textStorage];
    NSDictionary *attributes = [NSDictionary dictionaryWithObjectsAndKeys:
        [self font], NSFontAttributeName, [NSColor textColor], NSForegroundColorAttributeName, nil];

    [storage appendAttributedString:[[NSAttributedString alloc] initWithString:text attributes:attributes]];
    if ([storage length] > 1000000) {
        [storage deleteCharactersInRange:NSMakeRange(0, 200000)];
    }
}

- (void)enter:(NSString *)line
{
    if (!waiting) {
        NSBeep();
        return;
    }
    [queue addObject:line];
}

- (void)buttonUsed:(NSButton *)sender
{
    [self enter:[sender identifier]];
}

- (void)entered:(id)sender
{
    NSString *line = [[input stringValue] copy];

    if (!waiting) {
        return;
    }
    if ([line length] > 0 && ![[history lastObject] isEqualToString:line]) {
        [history addObject:line];
    }
    historyPos = [history count];
    [input setStringValue:@""];
    [self enter:line];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)command
{
    if (command == @selector(moveUp:)) {
        if (historyPos > 0) {
            historyPos--;
            [input setStringValue:[history objectAtIndex:historyPos]];
            [view setSelectedRange:NSMakeRange([[input stringValue] length], 0)];
        }
        return YES;
    }
    if (command == @selector(moveDown:)) {
        if (historyPos + 1 < [history count]) {
            historyPos++;
            [input setStringValue:[history objectAtIndex:historyPos]];
        } else {
            historyPos = [history count];
            [input setStringValue:@""];
        }
        [view setSelectedRange:NSMakeRange([[input stringValue] length], 0)];
        return YES;
    }
    if (command == @selector(scrollPageUp:) || command == @selector(scrollPageDown:)) {
        [output doCommandBySelector:command];
        return YES;
    }
    return NO;
}

- (BOOL)windowShouldClose:(NSWindow *)sender
{
    if (waiting) {
        [queue addObject:@"x"];
        return NO;
    }
    return YES;
}

- (NSString *)readWithPrompt:(NSString *)text
{
    NSString *line = nil;

    [self show];
    [prompt setStringValue:text];
    [output scrollRangeToVisible:NSMakeRange([[output textStorage] length], 0)];
    if ([window isKeyWindow] && [input currentEditor] == nil && [window firstResponder] != output) {
        [window makeFirstResponder:input];
    }
    waiting = YES;
    while (line == nil) {
        @autoreleasepool {
            NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny
                                                untilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]
                                                   inMode:NSDefaultRunLoopMode dequeue:YES];

            if (event != nil) {
                [NSApp sendEvent:event];
            }
            cu_flush_keys();
            if ([queue count] > 0) {
                line = [queue objectAtIndex:0];
                [queue removeObjectAtIndex:0];
            } else if (cu_quit_pending()) {
                /* leave the monitor, the emulator then handles the request */
                line = @"x";
            }
        }
    }
    waiting = NO;
    [self append:[NSString stringWithFormat:@"%@%@\n", text, line]];
    return line;
}

@end

/* ------------------------------------------------------------------ */

static CUMonitor *theMonitor(void)
{
    if (monitor == nil) {
        monitor = [[CUMonitor alloc] init];
    }
    return monitor;
}

void co_mon_open(int show)
{
    @autoreleasepool {
        CUMonitor *m = theMonitor();

        if (show) {
            [m show];
        }
    }
}

void co_mon_close(int keep_open)
{
    @autoreleasepool {
        if (!keep_open) {
            [monitor hide];
        }
    }
}

void co_mon_out(const char *text)
{
    @autoreleasepool {
        [theMonitor() append:CUString(text)];
    }
}

char *co_mon_read(const char *prompt)
{
    @autoreleasepool {
        return CUCopy([theMonitor() readWithPrompt:CUString(prompt)]);
    }
}
