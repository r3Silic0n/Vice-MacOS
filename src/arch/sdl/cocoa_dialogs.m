/*
 * cocoa_dialogs.m - Native macOS dialogs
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
#import <CoreText/CoreText.h>

/* ------------------------------------------------------------------ */

NSFont *CUCommodoreFont(CGFloat size)
{
    static BOOL registered = NO;
    NSFont *font;

    if (!registered) {
        NSString *path = [[[NSBundle mainBundle] resourcePath]
                          stringByAppendingPathComponent:@"share/vice/common/C64_Pro_Mono-STYLE.ttf"];

        registered = YES;
        if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
            CTFontManagerRegisterFontsForURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],
                                             kCTFontManagerScopeProcess, NULL);
        }
    }
    font = [NSFont fontWithName:@"C64ProMono" size:size];
    if (font == nil) {
        font = [NSFont fontWithName:@"C64 Pro Mono" size:size];
    }
    if (font == nil) {
        font = [NSFont monospacedSystemFontOfSize:size + 2 weight:NSFontWeightRegular];
    }
    return font;
}

static NSInteger runAlert(NSAlert *alert)
{
    NSInteger result;

    cu_modal_begin();
    [NSApp activateIgnoringOtherApps:YES];
    result = [alert runModal];
    [[alert window] orderOut:nil];
    cu_modal_end();
    return result;
}

/* ------------------------------------------------------------------ */
/* file panels; the open panel can show the directory of disk and tape images */

/* no wide margins around the rows (the default look since macOS 11) */
void CUPlainTable(NSTableView *table)
{
    if ([table respondsToSelector:@selector(setStyle:)]) {
        [table setValue:[NSNumber numberWithInteger:4 /* NSTableViewStylePlain */] forKey:@"style"];
    }
}

@implementation CUImageBrowser

- (void)chooseColours
{
    NSString *name = CUString(cu_machine_name());

    if ([name hasPrefix:@"PLUS4"]) {
        paper = [NSColor whiteColor];
        ink = [NSColor blackColor];
    } else if ([name hasPrefix:@"VIC20"]) {
        paper = [NSColor whiteColor];
        ink = [NSColor colorWithCalibratedRed:0.15 green:0.15 blue:0.80 alpha:1];
    } else if ([name hasPrefix:@"C128"]) {
        paper = [NSColor colorWithCalibratedWhite:0.33 alpha:1];
        ink = [NSColor colorWithCalibratedRed:0.60 green:0.95 blue:0.55 alpha:1];
    } else if ([name hasPrefix:@"PET"] || [name hasPrefix:@"CBM"]) {
        paper = [NSColor blackColor];
        ink = [NSColor colorWithCalibratedRed:0.25 green:0.95 blue:0.25 alpha:1];
    } else {
        paper = [NSColor colorWithCalibratedRed:0.21 green:0.16 blue:0.60 alpha:1];
        ink = [NSColor colorWithCalibratedRed:0.60 green:0.56 blue:1.00 alpha:1];
    }
}

- (id)initWithSize:(NSSize)size fontSize:(CGFloat)points note:(NSString *)note
{
    if ((self = [super init]) != nil) {
        NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
        CGFloat noteHeight = note != nil ? 28 : 0;
        NSScrollView *scroll = [[NSScrollView alloc]
            initWithFrame:NSMakeRect(note != nil ? 10 : 0, note != nil ? 10 : 0,
                                     size.width - (note != nil ? 20 : 0), size.height - noteHeight - (note != nil ? 10 : 0))];
        NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, size.width - 40, 150)];
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"line"];

        fontSize = points;
        [self chooseColours];
        [column setWidth:size.width - 44];
        [column setEditable:NO];
        [table addTableColumn:column];
        [table setHeaderView:nil];
        CUPlainTable(table);
        [table setRowHeight:points + 4];
        [table setIntercellSpacing:NSMakeSize(0, 0)];
        [table setBackgroundColor:paper];
        /* the selected line is reversed, like on a Commodore */
        [table setSelectionHighlightStyle:NSTableViewSelectionHighlightStyleNone];
        [table setDataSource:self];
        [table setDelegate:self];
        [scroll setDocumentView:table];
        [scroll setHasVerticalScroller:YES];
        [scroll setBorderType:NSBezelBorder];
        [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
        [view addSubview:scroll];
        if (note != nil) {
            NSTextField *label = CULabel(note, [NSFont systemFontOfSize:[NSFont smallSystemFontSize]]);

            [label setFrameOrigin:NSMakePoint(10, size.height - 22)];
            [label setAutoresizingMask:NSViewMinYMargin];
            [view addSubview:label];
        }
        [self setView:view];
        [self setTable:table];
        [self setLines:[NSArray array]];
    }
    return self;
}

- (void)showPath:(NSString *)path
{
    NSDictionary *attr;
    char *listing = NULL;

    if (path == [self shownPath] || [path isEqualToString:[self shownPath]]) {
        return;
    }
    [self setShownPath:path];
    if (path != nil) {
        attr = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
        if ([[attr fileType] isEqualToString:NSFileTypeRegular]
            && [attr fileSize] > 0 && [attr fileSize] < 32 * 1024 * 1024) {
            listing = cu_image_listing([path fileSystemRepresentation]);
        }
    }
    if (listing != NULL) {
        NSString *text = [CUString(listing) uppercaseString];

        if ([text hasSuffix:@"\n"]) {
            text = [text substringToIndex:[text length] - 1];
        }
        [self setLines:[text componentsSeparatedByString:@"\n"]];
        free(listing);
    } else {
        [self setLines:[NSArray array]];
    }
    [[self table] deselectAll:nil];
    [[self table] reloadData];
}

- (void)panelSelectionDidChange:(id)sender
{
    [self showPath:[[(NSOpenPanel *)sender URL] path]];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
    return (NSInteger)[[self lines] count];
}

- (BOOL)isFileRow:(NSInteger)row
{
    /* first line: disk name, last line: blocks free */
    return row > 0 && row < (NSInteger)[[self lines] count] - 1;
}

- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row
{
    return [self isFileRow:row];
}

/* the name of the disk or tape is reversed, as in a real directory */
- (NSAttributedString *)attributedLine:(NSInteger)row
{
    NSString *line = [[self lines] objectAtIndex:(NSUInteger)row];
    NSRange quote = [line rangeOfString:@"\""];
    BOOL selected = row == [[self table] selectedRow];
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:line
        attributes:[NSDictionary dictionaryWithObjectsAndKeys:
            CUCommodoreFont(fontSize), NSFontAttributeName, selected ? paper : ink, NSForegroundColorAttributeName, nil]];

    if (row == 0 && quote.location != NSNotFound) {
        NSRange range = NSMakeRange(quote.location, [line length] - quote.location);

        [text addAttribute:NSForegroundColorAttributeName value:paper range:range];
        [text addAttribute:NSBackgroundColorAttributeName value:ink range:range];
    }
    if (selected) {
        [text addAttribute:NSBackgroundColorAttributeName value:ink range:NSMakeRange(0, [line length])];
    }
    return text;
}

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    return [self attributedLine:row];
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
    /* the colour of the text depends on the selection */
    [[self table] reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, [[self lines] count])]
                            columnIndexes:[NSIndexSet indexSetWithIndex:0]];
}

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    NSTextField *cell = [table makeViewWithIdentifier:@"line" owner:self];

    if (cell == nil) {
        cell = CULabel(@"", CUCommodoreFont(fontSize));
        [cell setIdentifier:@"line"];
        [[cell cell] setLineBreakMode:NSLineBreakByClipping];
    }
    [cell setAttributedStringValue:[self attributedLine:row]];
    [cell setDrawsBackground:row == [table selectedRow]];
    [cell setBackgroundColor:ink];
    return cell;
}

- (int)selectedFile
{
    NSInteger row = [[self table] selectedRow];

    return [self isFileRow:row] ? (int)row : 0;
}

@end

char *co_file_dialog(const char *title, int mode, int *image_index)
{
    CU_MAIN_RESULT(char *, co_file_dialog(title, mode, image_index))
    char *result = NULL;

    @autoreleasepool {
        NSString *text = CUString(title);
        NSString *key = [@"LastDirectory " stringByAppendingString:text];
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        NSString *dir = [defaults stringForKey:key];
        NSSavePanel *panel;
        CUImageBrowser *browser = nil;
        BOOL isDir = NO;

        cu_modal_begin();
        [NSApp activateIgnoringOtherApps:YES];

        if (mode == CO_FILE_SAVE) {
            panel = [NSSavePanel savePanel];
            [panel setCanCreateDirectories:YES];
        } else {
            NSOpenPanel *open = [NSOpenPanel openPanel];

            [open setCanChooseFiles:mode != CO_FILE_DIR];
            [open setCanChooseDirectories:mode == CO_FILE_DIR];
            [open setCanCreateDirectories:mode == CO_FILE_DIR];
            [open setAllowsMultipleSelection:NO];
            [open setResolvesAliases:YES];
            if (mode == CO_FILE_OPEN_IN_IMAGE) {
                browser = [[CUImageBrowser alloc] initWithSize:NSMakeSize(440, 190) fontSize:10
                                                               note:@"Program to start (none selected: the first one)"];
                [open setAccessoryView:[browser view]];
                [open setAccessoryViewDisclosed:YES];
                [open setDelegate:browser];
                [open setPrompt:@"Start"];
            }
            panel = open;
        }
        [panel setTitle:text];
        [panel setMessage:text];
        if (dir != nil && [[NSFileManager defaultManager] fileExistsAtPath:dir isDirectory:&isDir] && isDir) {
            [panel setDirectoryURL:[NSURL fileURLWithPath:dir]];
        }

        if ([panel runModal] == NSModalResponseOK && [panel URL] != nil) {
            NSString *path = [[panel URL] path];

            [defaults setObject:mode == CO_FILE_DIR ? path : [path stringByDeletingLastPathComponent] forKey:key];
            result = strdup([path fileSystemRepresentation]);
            if (browser != nil && image_index != NULL) {
                [browser showPath:path];
                *image_index = [browser selectedFile];
            }
        }
        [panel setDelegate:nil];
        [panel orderOut:nil];
        cu_modal_end();
    }
    return result;
}

/* ------------------------------------------------------------------ */
/* simple dialogs */

char *co_text_dialog(const char *title, const char *previous)
{
    CU_MAIN_RESULT(char *, co_text_dialog(title, previous))
    char *result = NULL;

    @autoreleasepool {
        NSAlert *alert = [[NSAlert alloc] init];
        CUTextField *field = [[CUTextField alloc] initWithFrame:NSMakeRect(0, 0, 320, 24)];

        [field setStringValue:CUString(previous)];
        [[field cell] setUsesSingleLineMode:YES];
        [[field cell] setScrollable:YES];
        [alert setMessageText:CUString(title)];
        [alert addButtonWithTitle:@"OK"];
        [alert addButtonWithTitle:@"Cancel"];
        [alert setAccessoryView:field];
        [[alert window] setInitialFirstResponder:field];
        if (runAlert(alert) == NSAlertFirstButtonReturn) {
            result = CUCopy([field stringValue]);
        }
    }
    return result;
}

@interface CUSliderTarget : NSObject
@property (strong) NSSlider *slider;
@property (strong) NSTextField *field;
@property (assign) void (*live)(int);
@end

@implementation CUSliderTarget

- (void)sliderMoved:(id)sender
{
    [[self field] setIntValue:[[self slider] intValue]];
    if ([self live] != NULL) {
        [self live]([[self slider] intValue]);
    }
}

- (void)fieldChanged:(id)sender
{
    [[self slider] setIntValue:[[self field] intValue]];
    [self sliderMoved:sender];
}

@end

int co_slider_dialog(const char *title, int cur, int min, int max, void (*live)(int))
{
    CU_MAIN_RESULT(int, co_slider_dialog(title, cur, min, max, live))
    int result = cur;

    @autoreleasepool {
        NSAlert *alert = [[NSAlert alloc] init];
        NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 48)];
        NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 14, 240, 24)];
        CUTextField *field = [[CUTextField alloc] initWithFrame:NSMakeRect(250, 14, 70, 24)];
        NSTextField *range = CULabel([NSString stringWithFormat:@"%d \u2013 %d", min, max],
                                     [NSFont systemFontOfSize:[NSFont smallSystemFontSize]]);
        CUSliderTarget *target = [[CUSliderTarget alloc] init];

        [slider setMinValue:min];
        [slider setMaxValue:max];
        [slider setIntValue:cur];
        [slider setContinuous:YES];
        [slider setTarget:target];
        [slider setAction:@selector(sliderMoved:)];
        [field setIntValue:cur];
        [field setAlignment:NSTextAlignmentRight];
        [field setTarget:target];
        [field setAction:@selector(fieldChanged:)];
        [target setSlider:slider];
        [target setField:field];
        [target setLive:live];
        [range setFrameOrigin:NSMakePoint(0, 0)];
        [view addSubview:slider];
        [view addSubview:field];
        [view addSubview:range];

        [alert setMessageText:CUString(title)];
        [alert addButtonWithTitle:@"OK"];
        [alert addButtonWithTitle:@"Cancel"];
        [alert setAccessoryView:view];
        if (runAlert(alert) == NSAlertFirstButtonReturn) {
            /* the field may have been edited without pressing return */
            result = [field intValue];
            if (result < min) {
                result = min;
            }
            if (result > max) {
                result = max;
            }
        }
        [slider setTarget:nil];
        [field setTarget:nil];
    }
    return result;
}

int co_message(const char *title, const char *message, int mode)
{
    CU_MAIN_RESULT(int, co_message(title, message, mode))
    int result = -1;

    @autoreleasepool {
        NSAlert *alert = [[NSAlert alloc] init];
        NSString *text = CUString(message);
        NSInteger button;

        switch (mode) {
            case CO_MSG_YESNO:
                [alert setMessageText:text];
                [alert addButtonWithTitle:@"Yes"];
                [[alert addButtonWithTitle:@"No"] setKeyEquivalent:@"\033"];
                break;
            case CO_MSG_CPUJAM:
                [alert setAlertStyle:NSAlertStyleWarning];
                [alert setMessageText:@"CPU JAM"];
                [alert setInformativeText:text];
                [alert addButtonWithTitle:@"Reset"];
                [alert addButtonWithTitle:@"Power Cycle"];
                [alert addButtonWithTitle:@"Continue"];
                [alert addButtonWithTitle:@"Monitor"];
                [alert addButtonWithTitle:@"Quit"];
                break;
            case CO_MSG_UNIT:
                [alert setMessageText:CUString(title)];
                [alert setInformativeText:text];
                [alert addButtonWithTitle:@"Drive 8"];
                [alert addButtonWithTitle:@"Drive 9"];
                [alert addButtonWithTitle:@"Drive 10"];
                [alert addButtonWithTitle:@"Drive 11"];
                [alert addButtonWithTitle:@"Skip"];
                break;
            default:
                [alert setAlertStyle:strstr(title, "ERROR") != NULL ? NSAlertStyleWarning : NSAlertStyleInformational];
                [alert setMessageText:strstr(title, "ERROR") != NULL ? @"VICE could not do this" : @"VICE"];
                [alert setInformativeText:text];
                [alert addButtonWithTitle:@"OK"];
                break;
        }
        button = runAlert(alert);
        if (button >= NSAlertFirstButtonReturn) {
            result = (int)(button - NSAlertFirstButtonReturn);
        }
    }
    return result;
}

int co_choose(const char *title, const char **items, const int *enabled, int count, int selected)
{
    CU_MAIN_RESULT(int, co_choose(title, items, enabled, count, selected))
    int result = -1;

    @autoreleasepool {
        NSAlert *alert = [[NSAlert alloc] init];
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 260, 26) pullsDown:NO];
        int i, usable = 0;

        [popup setAutoenablesItems:NO];
        for (i = 0; i < count; i++) {
            NSMenuItem *item = [[NSMenuItem alloc]
                initWithTitle:[CUString(items[i]) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]
                       action:NULL keyEquivalent:@""];

            [item setEnabled:enabled[i] != 0];
            [[popup menu] addItem:item];
            usable += enabled[i] != 0;
        }
        if (selected >= 0 && selected < count && !enabled[selected]) {
            for (selected = 0; selected < count - 1 && !enabled[selected]; selected++) {
            }
        }
        if (selected >= 0 && selected < count) {
            [popup selectItemAtIndex:selected];
        }
        [alert setMessageText:CUString(title)];
        [[alert addButtonWithTitle:@"OK"] setEnabled:usable > 0];
        [alert addButtonWithTitle:@"Cancel"];
        [alert setAccessoryView:popup];
        if (runAlert(alert) == NSAlertFirstButtonReturn) {
            result = (int)[popup indexOfSelectedItem];
        }
    }
    return result;
}

/* ------------------------------------------------------------------ */
/* text window and about box */

static CUWindow *textWindow = nil;
static NSTextView *textView = nil;

void co_show_text(const char *title, const char *text)
{
    CU_MAIN(co_show_text(title, text))
    @autoreleasepool {
        if (textWindow == nil) {
            NSRect rect = NSMakeRect(0, 0, 640, 480);
            NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:rect];

            textWindow = [[CUWindow alloc] initWithContentRect:rect
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                  backing:NSBackingStoreBuffered defer:NO];
            [textWindow setReleasedWhenClosed:NO];
            [textWindow center];
            textView = [[NSTextView alloc] initWithFrame:rect];
            [textView setEditable:NO];
            [textView setAutoresizingMask:NSViewWidthSizable];
            [textView setVerticallyResizable:YES];
            [textView setTextContainerInset:NSMakeSize(8, 8)];
            [textView setFont:[NSFont userFixedPitchFontOfSize:12]];
            [textView setTextColor:[NSColor textColor]];
            [scroll setHasVerticalScroller:YES];
            [scroll setDocumentView:textView];
            [textWindow setContentView:scroll];
        }
        [textWindow setTitle:CUString(title)];
        [textView setString:CUString(text)];
        [textView scrollRangeToVisible:NSMakeRange(0, 0)];
        [textWindow makeKeyAndOrderFront:nil];
    }
}

/* VICE's own version stays the same, this one tells the builds for the Mac apart */
const char *co_build(void)
{
    static char build[32];

    @autoreleasepool {
        id value = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"];

        snprintf(build, sizeof build, "%s", [value isKindOfClass:[NSString class]] ? [value UTF8String] : "unknown");
    }
    return build;
}

void co_about(const char *credits)
{
    @autoreleasepool {
        NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
        NSString *text = [NSString stringWithFormat:
            @"%@\nNative macOS (Aqua) version for Apple Silicon:\nCsaba Virag\nassisted by Claude Opus 5.6 (Anthropic)\nr3Silic0n \u2014 github.com/r3Silic0n\n"
            @"Based on the SDL2 port of VICE.\nFree software, GNU GPL version 2 or later, without any warranty.\n",
            CUString(credits)];
        NSDictionary *attributes, *options;

        [style setAlignment:NSTextAlignmentCenter];
        attributes = [NSDictionary dictionaryWithObjectsAndKeys:
            [NSFont systemFontOfSize:[NSFont smallSystemFontSize]], NSFontAttributeName,
            [NSColor textColor], NSForegroundColorAttributeName,
            style, NSParagraphStyleAttributeName, nil];
        options = [NSDictionary dictionaryWithObjectsAndKeys:
            [@"VICE " stringByAppendingString:CUString(cu_machine_name())], @"ApplicationName",
            [NSString stringWithFormat:@"%@ \u2013 macOS build %s", CUString(cu_version()), co_build()], @"ApplicationVersion",
            @"", @"Version",
            [[NSAttributedString alloc] initWithString:text attributes:attributes], @"Credits", nil];
        [NSApp activateIgnoringOtherApps:YES];
        [NSApp orderFrontStandardAboutPanelWithOptions:options];
    }
}

/* ------------------------------------------------------------------ */
/* "press a key" note; the emulator window keeps the keyboard */

static NSPanel *pollPanel = nil;

void co_poll_show(const char *title, const char *text)
{
    CU_MAIN(co_poll_show(title, text))
    @autoreleasepool {
        NSTextField *label = CULabel(CUString(text), [NSFont boldSystemFontOfSize:14]);
        NSTextField *note = CULabel(@"This times out after 5 seconds.", [NSFont systemFontOfSize:11]);
        CGFloat width = MAX(NSWidth([label frame]), 260) + 40;
        NSWindow *main = [NSApp keyWindow];
        NSRect rect = NSMakeRect(0, 0, width, 80);

        co_poll_hide();
        pollPanel = [[NSPanel alloc] initWithContentRect:rect
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskUtilityWindow | NSWindowStyleMaskNonactivatingPanel
              backing:NSBackingStoreBuffered defer:NO];
        [pollPanel setReleasedWhenClosed:NO];
        [pollPanel setBecomesKeyOnlyIfNeeded:YES];
        [pollPanel setHidesOnDeactivate:NO];
        [pollPanel setLevel:NSFloatingWindowLevel];
        [pollPanel setTitle:CUString(title)];
        [label setFrameOrigin:NSMakePoint(20, 40)];
        [note setFrameOrigin:NSMakePoint(20, 16)];
        [[pollPanel contentView] addSubview:label];
        [[pollPanel contentView] addSubview:note];
        if (main != nil) {
            NSRect f = [main frame];

            [pollPanel setFrameOrigin:NSMakePoint(NSMidX(f) - width / 2, NSMidY(f) - 40)];
        } else {
            [pollPanel center];
        }
        [pollPanel orderFront:nil];
        [pollPanel display];
    }
}

void co_poll_hide(void)
{
    CU_MAIN(co_poll_hide())
    if (pollPanel != nil) {
        [pollPanel orderOut:nil];
        pollPanel = nil;
    }
}
