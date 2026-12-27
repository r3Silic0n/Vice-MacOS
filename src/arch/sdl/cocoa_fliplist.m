/*
 * cocoa_fliplist.m - Window for the fliplist of a drive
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

static NSString *const rowType = @"com.r3silic0n.vice.fliplist-row";

NSArray *CUDiskTypes(void)
{
    return [NSArray arrayWithObjects:@"d64", @"d67", @"d71", @"d80", @"d81", @"d82",
            @"d1m", @"d2m", @"d4m", @"dhd", @"g64", @"g71", @"g41", @"p64", @"x64", nil];
}

static BOOL isDisk(NSString *path)
{
    return [CUDiskTypes() containsObject:[[path pathExtension] lowercaseString]];
}

/* The same path can be written in two ways if there are accents in it. */
static NSString *plain(NSString *path)
{
    return [path precomposedStringWithCanonicalMapping];
}

static const char *listText(NSArray *paths)
{
    return [[[paths componentsJoinedByString:@"\n"] decomposedStringWithCanonicalMapping] UTF8String];
}

static NSArray *byName(NSArray *paths)
{
    /* "Disk 2" before "Disk 10" */
    return [paths sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
        return [(NSString *)a compare:b options:NSCaseInsensitiveSearch | NSNumericSearch];
    }];
}

/* ------------------------------------------------------------------ */
/* the disks that belong together */

static NSString *replaced(NSString *text, NSString *pattern, NSString *by)
{
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];

    return [re stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, [text length]) withTemplate:by];
}

/* The name with a # instead of what tells the disks apart: "game (disk 1 of 2)(side a)" is
 * "game (# of 2)(#)". nil if there's nothing like that in it. */
static NSString *seriesKey(NSString *path)
{
    NSString *name = [[[path lastPathComponent] stringByDeletingPathExtension] lowercaseString];
    NSString *key;

    name = [name stringByReplacingOccurrencesOfString:@"#" withString:@"-"];
    key = replaced(name, @"(?<![a-z])(?:(?:disk|disc|side|part)[ _.\\-]*(?:[0-9]{1,2}[a-d]?|[a-h])"
                          "|[ds][0-9]{1,2}(?:[a-d]|s[0-9])?)(?![a-z0-9])", @"#");
    if ([key isEqualToString:name]) {
        /* "game1", "game 1a", "game_b" */
        key = replaced(name, @"(?<![0-9])[0-9]{1,2}[a-d]?([)\\]]?)$", @"#$1");
    }
    if ([key isEqualToString:name]) {
        key = replaced(name, @"([ _.\\-(\\[])[a-h]([)\\]]?)$", @"$1#$2");
    }
    if ([key isEqualToString:name]) {
        return nil;
    }
    /* "disk 1" and "disk 2 side b" */
    key = replaced(key, @"#(?:[ _.,\\-()\\[\\]]*#)+", @"#");
    return [key stringByAppendingPathExtension:[[path pathExtension] lowercaseString]];
}

NSArray *CUDiskSeries(NSString *path)
{
    NSString *folder = [(path = plain(path)) stringByDeletingLastPathComponent];
    NSString *key = seriesKey(path);
    NSMutableArray *found = [NSMutableArray array];

    if (key != nil) {
        for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:NULL]) {
            if (![name hasPrefix:@"."] && isDisk(name) && [seriesKey(plain(name)) isEqualToString:key]) {
                [found addObject:[folder stringByAppendingPathComponent:plain(name)]];
            }
        }
    }
    return [found containsObject:path] ? byName(found) : [NSArray arrayWithObject:path];
}

/* images, and those in folders */
static NSArray *disksIn(NSArray *paths)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *result = [NSMutableArray array];

    for (NSString *path in byName(paths)) {
        BOOL isDir = NO;

        if (![fm fileExistsAtPath:path isDirectory:&isDir]) {
            continue;
        }
        if (!isDir) {
            if (isDisk(path)) {
                [result addObject:path];
            }
            continue;
        }
        for (NSString *name in byName([fm contentsOfDirectoryAtPath:path error:NULL])) {
            if (![name hasPrefix:@"."] && isDisk(name)) {
                [result addObject:[path stringByAppendingPathComponent:name]];
            }
        }
    }
    return result;
}

/* ------------------------------------------------------------------ */

@interface CUFlipTable : NSTableView
@end

@implementation CUFlipTable

- (void)keyDown:(NSEvent *)event
{
    NSString *text = [event charactersIgnoringModifiers];
    unichar c = [text length] > 0 ? [text characterAtIndex:0] : 0;

    if (c == NSDeleteCharacter || c == NSBackspaceCharacter || c == NSDeleteFunctionKey) {
        [(id)[self delegate] performSelector:@selector(removeUsed:) withObject:self];
    } else {
        [super keyDown:event];
    }
}

@end

@interface CUFlipPanel : NSObject <NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate>
{
    CUWindow *window;
    CUFlipTable *table;
    NSTextField *hint;
    NSTextField *emptyNote;
    NSButton *removeButton;
    NSButton *saveButton;
    NSButton *clearButton;
    NSButton *startButton;
    NSButton *useButton;
    NSMutableArray *disks;      /* paths */
    NSArray *missing;           /* those that don't exist */
    NSString *current;          /* the disk in the drive, may be nil */
    BOOL hadList;
    BOOL wantStart;
    int unit;
    int drive;
}
- (BOOL)runForUnit:(int)aUnit drive:(int)aDrive adding:(NSArray *)more attach:(NSString **)attach start:(BOOL *)start;
@end

@implementation CUFlipPanel

- (NSButton *)button:(NSString *)title action:(SEL)action frame:(NSRect)rect to:(NSView *)view
{
    NSButton *button = [[NSButton alloc] initWithFrame:rect];

    [button setTitle:title];
    [button setBezelStyle:NSBezelStyleRounded];
    [button setTarget:self];
    [button setAction:action];
    [button setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
    [view addSubview:button];
    return button;
}

- (NSButton *)smallButton:(NSString *)title image:(NSString *)name action:(SEL)action x:(CGFloat)x to:(NSView *)view
{
    NSButton *button = [self button:title action:action frame:NSMakeRect(x, 54, 28, 24) to:view];
    NSImage *image = [NSImage imageNamed:name];

    [button setBezelStyle:NSBezelStyleSmallSquare];
    if (image != nil) {
        [button setImage:image];
        [button setImagePosition:NSImageOnly];
    }
    [button setAutoresizingMask:NSViewMaxXMargin | NSViewMaxYMargin];
    return button;
}

- (NSTableColumn *)column:(NSString *)identifier title:(NSString *)title width:(CGFloat)width
{
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];

    [[column headerCell] setStringValue:title];
    [column setWidth:width];
    [column setEditable:NO];
    return column;
}

- (id)init
{
    if ((self = [super init]) != nil) {
        NSRect rect = NSMakeRect(0, 0, 580, 400);
        NSView *view = [[NSView alloc] initWithFrame:rect];
        NSScrollView *scroll;
        NSButton *button;

        window = [[CUWindow alloc] initWithContentRect:rect
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
              backing:NSBackingStoreBuffered defer:NO];
        [window setReleasedWhenClosed:NO];
        [window setDelegate:self];
        [window setMinSize:NSMakeSize(460, 300)];

        hint = CULabel(@"Drag the disks into the order in which the program needs them.",
                       [NSFont systemFontOfSize:12]);
        [hint setFrame:NSMakeRect(14, 370, 552, 18)];
        [hint setTextColor:[NSColor secondaryLabelColor]];
        [hint setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
        [view addSubview:hint];

        table = [[CUFlipTable alloc] initWithFrame:NSMakeRect(0, 0, 540, 260)];
        [table addTableColumn:[self column:@"mark" title:@"" width:20]];
        [table addTableColumn:[self column:@"name" title:@"Disk" width:290]];
        [table addTableColumn:[self column:@"folder" title:@"Folder" width:210]];
        [table setColumnAutoresizingStyle:NSTableViewUniformColumnAutoresizingStyle];
        [[table tableColumnWithIdentifier:@"mark"] setResizingMask:NSTableColumnNoResizing];
        [table setAllowsMultipleSelection:YES];
        [table setUsesAlternatingRowBackgroundColors:YES];
        CUPlainTable(table);
        [table setRowHeight:20];
        [table setDataSource:self];
        [table setDelegate:self];
        [table registerForDraggedTypes:[NSArray arrayWithObjects:rowType, NSPasteboardTypeFileURL, nil]];
        [table setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
        scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(12, 86, 556, 278)];
        [scroll setHasVerticalScroller:YES];
        [scroll setBorderType:NSBezelBorder];
        [scroll setDocumentView:table];
        [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
        [view addSubview:scroll];

        emptyNote = CULabel(@"Drop disk images here, or add them with +", [NSFont systemFontOfSize:13]);
        [emptyNote setFrame:NSMakeRect(30, 210, 520, 20)];
        [emptyNote setAlignment:NSTextAlignmentCenter];
        [emptyNote setTextColor:[NSColor secondaryLabelColor]];
        [emptyNote setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin];
        [view addSubview:emptyNote];

        button = [self smallButton:@"+" image:@"NSAddTemplate" action:@selector(addUsed:) x:12 to:view];
        [button setToolTip:@"Add disk images"];
        removeButton = [self smallButton:@"\u2013" image:@"NSRemoveTemplate" action:@selector(removeUsed:) x:39 to:view];
        [removeButton setToolTip:@"Remove the selected disks from the list"];

        button = [self button:@"Load\u2026" action:@selector(loadUsed:) frame:NSMakeRect(304, 50, 88, 30) to:view];
        [button setToolTip:@"Replace the list with a saved one"];
        saveButton = [self button:@"Save\u2026" action:@selector(saveUsed:) frame:NSMakeRect(394, 50, 88, 30) to:view];
        clearButton = [self button:@"Clear" action:@selector(clearUsed:) frame:NSMakeRect(484, 50, 90, 30) to:view];

        button = [self button:@"Cancel" action:@selector(cancelled:) frame:NSMakeRect(232, 10, 96, 30) to:view];
        [button setKeyEquivalent:@"\033"];
        startButton = [self button:@"Autostart" action:@selector(startUsed:) frame:NSMakeRect(330, 10, 110, 30) to:view];
        [startButton setToolTip:@"Use the list and run the first program of the disk"];
        useButton = [self button:@"Use Fliplist" action:@selector(useUsed:) frame:NSMakeRect(442, 10, 132, 30) to:view];
        [useButton setKeyEquivalent:@"\r"];
        [useButton setToolTip:@"Use the list and put the disk into the drive"];

        [window setContentView:view];
        if (![window setFrameUsingName:@"VICEFliplist"]) {
            [window center];
        }
        [window setFrameAutosaveName:@"VICEFliplist"];
    }
    return self;
}

/* ---- the list ---- */

- (NSArray *)findMissing
{
    NSMutableArray *gone = [NSMutableArray array];

    for (NSString *path in disks) {
        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
            [gone addObject:path];
        }
    }
    return gone;
}

- (void)updateButtons
{
    BOOL any = [disks count] > 0;

    [emptyNote setHidden:any];
    [removeButton setEnabled:[[table selectedRowIndexes] count] > 0];
    [saveButton setEnabled:any];
    [clearButton setEnabled:any];
    [startButton setEnabled:any];
    [useButton setEnabled:any || hadList];
}

/* with these disks selected */
- (void)showSelecting:(NSArray *)paths
{
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    NSUInteger i;

    missing = [self findMissing];
    [table deselectAll:nil];
    [table reloadData];
    for (i = 0; i < [disks count]; i++) {
        if ([paths containsObject:[disks objectAtIndex:i]]) {
            [rows addIndex:i];
        }
    }
    if ([rows count] > 0) {
        [table selectRowIndexes:rows byExtendingSelection:NO];
        [table scrollRowToVisible:(NSInteger)[rows lastIndex]];
        [table scrollRowToVisible:(NSInteger)[rows firstIndex]];
    }
    [self updateButtons];
}

- (void)lookForChanges:(NSTimer *)timer
{
    if (![[self findMissing] isEqualToArray:missing]) {
        NSArray *selected = [disks objectsAtIndexes:[table selectedRowIndexes]];

        [self showSelecting:selected];
    }
}

- (void)insert:(NSArray *)paths at:(NSUInteger)row
{
    NSMutableArray *new = [NSMutableArray array], *all = [NSMutableArray array];

    for (NSString *item in paths) {
        NSString *path = plain(item);

        [all addObject:path];
        if (![disks containsObject:path] && ![new containsObject:path]) {
            [new addObject:path];
        }
    }
    row = MIN(row, [disks count]);
    [disks insertObjects:new atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(row, [new count])]];
    [self showSelecting:all];
}

- (void)moveRows:(NSIndexSet *)rows to:(NSUInteger)row
{
    NSArray *moved = [disks objectsAtIndexes:rows];
    NSUInteger before = [rows countOfIndexesInRange:NSMakeRange(0, row)];

    [disks removeObjectsAtIndexes:rows];
    [disks insertObjects:moved atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(row - before, [moved count])]];
    [self showSelecting:moved];
}

/* ---- table ---- */

- (NSInteger)numberOfRowsInTableView:(NSTableView *)aTable
{
    return (NSInteger)[disks count];
}

- (id)tableView:(NSTableView *)aTable objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    NSString *path = [disks objectAtIndex:(NSUInteger)row];

    if ([[column identifier] isEqualToString:@"mark"]) {
        return [path isEqualToString:current] ? @"\u2713" : @"";
    }
    if ([[column identifier] isEqualToString:@"folder"]) {
        return [missing containsObject:path] ? @"Not found"
            : [[path stringByDeletingLastPathComponent] stringByAbbreviatingWithTildeInPath];
    }
    return [path lastPathComponent];
}

- (NSView *)tableView:(NSTableView *)aTable viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    NSString *path = [disks objectAtIndex:(NSUInteger)row];
    BOOL icon = [[column identifier] isEqualToString:@"name"];
    NSTableCellView *cell = [aTable makeViewWithIdentifier:[column identifier] owner:self];

    if (cell == nil) {
        NSTextField *label = CULabel(@"X", [NSFont systemFontOfSize:12]);
        CGFloat x = icon ? 22 : 2;

        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
        [label setFrame:NSMakeRect(x, 2, 100 - x, 16)];
        [label setAutoresizingMask:NSViewWidthSizable];
        [[label cell] setLineBreakMode:NSLineBreakByTruncatingMiddle];
        [cell addSubview:label];
        [cell setTextField:label];
        if (icon) {
            NSImageView *image = [[NSImageView alloc] initWithFrame:NSMakeRect(2, 2, 16, 16)];

            [cell addSubview:image];
            [cell setImageView:image];
        }
        [cell setIdentifier:[column identifier]];
    }
    [[cell textField] setStringValue:[self tableView:aTable objectValueForTableColumn:column row:row]];
    [[cell textField] setTextColor:[missing containsObject:path] ? [NSColor systemRedColor] : [NSColor labelColor]];
    [cell setToolTip:[[column identifier] isEqualToString:@"mark"] ? ([path isEqualToString:current] ? @"In the drive" : nil)
                                                                   : path];
    if (icon) {
        [[cell imageView] setImage:[[NSWorkspace sharedWorkspace] iconForFile:path]];
    }
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
    [self updateButtons];
}

- (id<NSPasteboardWriting>)tableView:(NSTableView *)aTable pasteboardWriterForRow:(NSInteger)row
{
    NSPasteboardItem *item = [[NSPasteboardItem alloc] init];

    [item setString:[NSString stringWithFormat:@"%d", (int)row] forType:rowType];
    return item;
}

- (NSDragOperation)tableView:(NSTableView *)aTable validateDrop:(id<NSDraggingInfo>)info
                 proposedRow:(NSInteger)row proposedDropOperation:(NSTableViewDropOperation)operation
{
    BOOL own = [info draggingSource] == aTable;

    if (operation == NSTableViewDropOn) {
        /* between two disks, or behind the last one */
        [aTable setDropRow:row < 0 ? (NSInteger)[disks count] : row dropOperation:NSTableViewDropAbove];
    }
    return own ? NSDragOperationMove : NSDragOperationCopy;
}

- (BOOL)tableView:(NSTableView *)aTable acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row
    dropOperation:(NSTableViewDropOperation)operation
{
    NSPasteboard *board = [info draggingPasteboard];
    NSUInteger to = row < 0 ? [disks count] : MIN((NSUInteger)row, [disks count]);
    NSMutableArray *paths = [NSMutableArray array];
    NSDictionary *options = [NSDictionary dictionaryWithObject:[NSNumber numberWithBool:YES]
                                                        forKey:NSPasteboardURLReadingFileURLsOnlyKey];

    if ([info draggingSource] == aTable) {
        NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];

        for (NSPasteboardItem *item in [board pasteboardItems]) {
            NSString *text = [item stringForType:rowType];

            if (text != nil && [text intValue] < (int)[disks count]) {
                [rows addIndex:(NSUInteger)[text intValue]];
            }
        }
        if ([rows count] == 0) {
            return NO;
        }
        [self moveRows:rows to:to];
        return YES;
    }
    for (NSURL *url in [board readObjectsForClasses:[NSArray arrayWithObject:[NSURL class]] options:options]) {
        if ([[url filePathURL] path] != nil) {
            [paths addObject:[[url filePathURL] path]];
        }
    }
    paths = [NSMutableArray arrayWithArray:disksIn(paths)];
    if ([paths count] == 0) {
        return NO;
    }
    [NSApp activateIgnoringOtherApps:YES];
    [self insert:paths at:to];
    return YES;
}

/* ---- buttons ---- */

- (void)addUsed:(id)sender
{
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    NSMutableArray *paths = [NSMutableArray array];
    NSIndexSet *rows = [table selectedRowIndexes];

    [panel setAllowsMultipleSelection:YES];
    [panel setCanChooseDirectories:NO];
    [panel setMessage:@"Disk images for the fliplist"];
    [panel setPrompt:@"Add"];
    if ([disks count] > 0) {
        [panel setDirectoryURL:[NSURL fileURLWithPath:[[disks lastObject] stringByDeletingLastPathComponent]]];
    }
    if ([panel runModal] == NSModalResponseOK) {
        for (NSURL *url in [panel URLs]) {
            [paths addObject:[url path]];
        }
        /* what was chosen here is taken even if the name is unusual */
        [self insert:byName(paths) at:[rows count] > 0 ? [rows lastIndex] + 1 : [disks count]];
    }
    [window makeKeyAndOrderFront:nil];
}

- (void)removeUsed:(id)sender
{
    NSIndexSet *rows = [table selectedRowIndexes];
    NSUInteger next = [rows count] > 0 ? [rows firstIndex] : 0;

    if ([rows count] == 0) {
        NSBeep();
        return;
    }
    [disks removeObjectsAtIndexes:rows];
    next = MIN(next, [disks count] > 0 ? [disks count] - 1 : 0);
    [self showSelecting:[disks count] > 0 ? [NSArray arrayWithObject:[disks objectAtIndex:next]] : [NSArray array]];
}

- (void)clearUsed:(id)sender
{
    if (CUConfirmCommand(@"Clear fliplist")) {
        [disks removeAllObjects];
        [self showSelecting:[NSArray array]];
    }
    [window makeKeyAndOrderFront:nil];
}

- (void)loadUsed:(id)sender
{
    NSOpenPanel *panel = [NSOpenPanel openPanel];

    [panel setMessage:@"Choose a saved fliplist"];
    if ([panel runModal] == NSModalResponseOK) {
        char *text = cu_flip_read([[[panel URL] path] fileSystemRepresentation], unit, drive);

        if (text == NULL) {
            co_message("Fliplist", "This is not a fliplist, or none of its disk images were found.", CO_MSG_OK);
        } else {
            [disks setArray:[plain(CUString(text)) componentsSeparatedByString:@"\n"]];
            free(text);
            [self showSelecting:[NSArray array]];
        }
    }
    [window makeKeyAndOrderFront:nil];
}

- (void)saveUsed:(id)sender
{
    NSSavePanel *panel = [NSSavePanel savePanel];

    [panel setAllowedFileTypes:[NSArray arrayWithObject:@"vfl"]];
    [panel setNameFieldStringValue:@"Fliplist.vfl"];
    [panel setDirectoryURL:[NSURL fileURLWithPath:[[disks objectAtIndex:0] stringByDeletingLastPathComponent]]];
    if ([panel runModal] == NSModalResponseOK
        && !cu_flip_write([[[panel URL] path] fileSystemRepresentation], unit, drive,
                          listText(disks))) {
        co_message("Fliplist", "The fliplist could not be saved.", CO_MSG_OK);
    }
    [window makeKeyAndOrderFront:nil];
}

- (void)startUsed:(id)sender
{
    wantStart = YES;
    [NSApp stopModalWithCode:NSModalResponseOK];
}

- (void)useUsed:(id)sender
{
    [NSApp stopModalWithCode:NSModalResponseOK];
}

- (void)cancelled:(id)sender
{
    [NSApp stopModalWithCode:NSModalResponseCancel];
}

- (BOOL)windowShouldClose:(NSWindow *)sender
{
    [self cancelled:nil];
    return NO;
}

/* attach: the disk for the drive now, nil: the one in it stays */
- (BOOL)runForUnit:(int)aUnit drive:(int)aDrive adding:(NSArray *)more attach:(NSString **)attach start:(BOOL *)start
{
    const char *image = cu_flip_image(aUnit, aDrive);
    int index = -1;
    char *text = cu_flip_list(aUnit, aDrive, &index);
    NSString *all = text != NULL ? plain(CUString(text)) : @"";
    NSMutableArray *added = [NSMutableArray array];
    NSInteger response;
    NSTimer *timer;

    free(text);
    *attach = nil;
    *start = NO;
    wantStart = NO;
    unit = aUnit;
    drive = aDrive;
    current = image != NULL && image[0] != 0 ? plain(CUString(image)) : nil;
    disks = [NSMutableArray array];
    if ([all length] > 0) {
        [disks setArray:[all componentsSeparatedByString:@"\n"]];
    }
    hadList = [disks count] > 0;
    if (index >= 0 && index < (int)[disks count]) {
        current = [disks objectAtIndex:(NSUInteger)index];
    }
    if (more == nil && !hadList && current != nil && isDisk(current)
        && ![[current lastPathComponent] hasPrefix:@"autostart-"]) {
        /* start with the disk in the drive */
        more = CUDiskSeries(current);
    }
    for (NSString *path in more) {
        [added addObject:plain(path)];
    }

    cu_modal_begin();
    [NSApp activateIgnoringOtherApps:YES];
    [window setTitle:cu_dual_drive(unit) ? [NSString stringWithFormat:@"Fliplist of Drive %d:%d", unit, drive]
                                         : [NSString stringWithFormat:@"Fliplist of Drive %d", unit]];
    [self insert:added at:[disks count]];
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:table];
    timer = [NSTimer timerWithTimeInterval:1 target:self selector:@selector(lookForChanges:) userInfo:nil repeats:YES];
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSModalPanelRunLoopMode];
    response = [NSApp runModalForWindow:window];
    [timer invalidate];
    [window orderOut:nil];

    if (response == NSModalResponseOK) {
        NSString *first = nil;

        cu_flip_set(unit, drive, listText(disks));
        for (NSString *path in disks) {
            if (first == nil && [added containsObject:path]) {
                first = path;
            }
        }
        /* the first of those just added, or of the list */
        if (wantStart) {
            *start = YES;
            *attach = first != nil ? first : [disks objectAtIndex:0];
        } else if (first != nil ? ![added containsObject:current] : ![disks containsObject:current]) {
            *attach = first != nil ? first : [disks count] > 0 ? [disks objectAtIndex:0] : nil;
        }
        co_sb_note([[NSString stringWithFormat:[disks count] == 1 ? @"%d disk in the fliplist" : @"%d disks in the fliplist",
                     (int)[disks count]] UTF8String]);
    }
    cu_modal_end();
    return response == NSModalResponseOK;
}

@end

/* ------------------------------------------------------------------ */

BOOL CUEditFliplist(int unit, int drive, NSArray *more, NSString **attach, BOOL *start)
{
    static CUFlipPanel *panel = nil;

    if (panel == nil) {
        panel = [[CUFlipPanel alloc] init];
    }
    return [panel runForUnit:unit drive:drive adding:more attach:attach start:start];
}

@interface CUFlipOpener : NSObject
@end

@implementation CUFlipOpener

- (void)open:(NSNumber *)place
{
    int unit = [place intValue] & 0xff, drive = ([place intValue] >> 8) & 0xff;
    int then = [place intValue] >> 16;
    NSString *attach = nil;
    BOOL start = NO;

    if (!CUEditFliplist(unit, drive, nil, &attach, &start)) {
        return;
    }
    if (start) {
        cu_autostart([attach fileSystemRepresentation], unit, drive, 0);
    } else if (then != 0) {
        cu_command(then, unit, drive);
    } else if (attach != nil) {
        cu_flip_attach(unit, drive, [attach fileSystemRepresentation]);
    }
}

@end

void co_flip_edit(int unit, int drive, int then)
{
    @autoreleasepool {
        /* not while the menu is still being closed */
        [[[CUFlipOpener alloc] init] performSelector:@selector(open:)
            withObject:[NSNumber numberWithInt:unit | (drive << 8) | (then << 16)] afterDelay:0];
    }
}
