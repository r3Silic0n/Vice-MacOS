/*
 * cocoa_mediapanel.m - Disk and tape image panels, modelled on those of the GTK3 UI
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

/* Like gtk3/uitapeattach.c and uidiskattach.c this shows the files, the contents of the selected
 * image next to them, and has separate buttons for attaching/loading and for
 * autostarting. NSOpenPanel can do neither, hence a window of our own. */

@interface CUFileEntry : NSObject
@property (copy) NSString *path;
@property (copy) NSString *name;
@property (strong) NSDate *date;
@property (assign) unsigned long long size;
@property (assign) BOOL isDir;
@end

@implementation CUFileEntry
@end

/* Places, files and contents side by side. The frames are always calculated from
 * scratch: NSSplitView may squeeze a column to nothing before the window is shown,
 * and autoresizing can't recover the views in it from that. */
@interface CUColumnsView : NSView
@property (strong) NSView *places;
@property (strong) NSView *files;
@property (strong) NSView *name;
@property (strong) NSView *contents;
- (void)arrange;
@end

@implementation CUColumnsView

- (void)arrange
{
    const CGFloat placesWidth = 150, gap = 8, nameHeight = 22;
    CGFloat width = NSWidth([self bounds]), height = NSHeight([self bounds]);
    CGFloat contentsWidth = floor(MAX(360, MIN(520, width * 0.40)));
    CGFloat contentsX = width - contentsWidth;
    CGFloat filesX = placesWidth + gap;

    if (width < 600 || height < 100) {
        return;
    }
    [[self places] setFrame:NSMakeRect(0, 0, placesWidth, height)];
    [[self files] setFrame:NSMakeRect(filesX, 0, contentsX - gap - filesX, height)];
    [[self name] setFrame:NSMakeRect(contentsX, height - nameHeight + 2, contentsWidth, 18)];
    [[self contents] setFrame:NSMakeRect(contentsX, 0, contentsWidth, height - nameHeight)];
}

- (void)resizeSubviewsWithOldSize:(NSSize)size
{
    [self arrange];
}

- (void)setFrameSize:(NSSize)size
{
    [super setFrameSize:size];
    [self arrange];
}

@end

/* Background of the window, accepts files and folders dragged from the Finder */
@interface CUDropView : NSView
{
    BOOL highlighted;
}
@property (assign) id target;           /* gets openDroppedPath: */
@end

@implementation CUDropView

- (id)initWithFrame:(NSRect)rect
{
    if ((self = [super initWithFrame:rect]) != nil) {
        [self registerForDraggedTypes:[NSArray arrayWithObject:NSPasteboardTypeFileURL]];
    }
    return self;
}

- (NSString *)pathFrom:(id<NSDraggingInfo>)info
{
    NSDictionary *options = [NSDictionary dictionaryWithObject:[NSNumber numberWithBool:YES]
                                                        forKey:NSPasteboardURLReadingFileURLsOnlyKey];
    NSArray *urls = [[info draggingPasteboard] readObjectsForClasses:[NSArray arrayWithObject:[NSURL class]]
                                                             options:options];

    return [urls count] > 0 ? [[[urls objectAtIndex:0] filePathURL] path] : nil;
}

- (void)setHighlighted:(BOOL)on
{
    highlighted = on;
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirty
{
    [super drawRect:dirty];
    if (highlighted) {
        [[NSColor selectedControlColor] set];
        NSFrameRectWithWidth([self bounds], 4);
    }
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info
{
    if ([self pathFrom:info] == nil) {
        return NSDragOperationNone;
    }
    [self setHighlighted:YES];
    return NSDragOperationCopy;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info
{
    return highlighted ? NSDragOperationCopy : NSDragOperationNone;
}

- (void)draggingExited:(id<NSDraggingInfo>)info
{
    [self setHighlighted:NO];
}

- (void)draggingEnded:(id<NSDraggingInfo>)info
{
    [self setHighlighted:NO];
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)info
{
    NSString *path = [self pathFrom:info];

    [self setHighlighted:NO];
    if (path == nil) {
        return NO;
    }
    /* Not with sendAction: AppKit expects a control as the sender there, not a
     * path. And not before the drag is over, the list of files changes. */
    [[self target] performSelector:@selector(openDroppedPath:) withObject:path afterDelay:0
                           inModes:[NSArray arrayWithObjects:NSModalPanelRunLoopMode, NSDefaultRunLoopMode, nil]];
    return YES;
}

@end

/* A text view wants dragged files for itself, and refuses them if it can't be
 * edited. Here they belong to the window. */
@interface CUInfoText : NSTextView
@end

@implementation CUInfoText

- (NSArray *)acceptableDragTypes
{
    return [NSArray array];
}

- (void)updateDragTypeRegistration
{
    [self unregisterDraggedTypes];
}

- (CUDropView *)dropView
{
    NSView *view = self;

    while (view != nil && ![view isKindOfClass:[CUDropView class]]) {
        view = [view superview];
    }
    return (CUDropView *)view;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info
{
    return [[self dropView] draggingEntered:info];
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info
{
    return [[self dropView] draggingUpdated:info];
}

- (void)draggingExited:(id<NSDraggingInfo>)info
{
    [[self dropView] draggingExited:info];
}

- (void)draggingEnded:(id<NSDraggingInfo>)info
{
    [[self dropView] draggingEnded:info];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)info
{
    return YES;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)info
{
    return [[self dropView] performDragOperation:info];
}

- (void)concludeDragOperation:(id<NSDraggingInfo>)info
{
}

@end

/* What is known about a cartridge image, instead of the directory of a disk */
@interface CUCartInfo : NSObject
@property (strong) NSScrollView *view;
@property (strong) NSTextView *text;
- (void)showPath:(NSString *)path;
@end

@implementation CUCartInfo

- (id)init
{
    if ((self = [super init]) != nil) {
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 410, 424)];
        NSTextView *text = [[CUInfoText alloc] initWithFrame:NSMakeRect(0, 0, 390, 424)];

        [scroll setHasVerticalScroller:YES];
        [scroll setBorderType:NSBezelBorder];
        [text setEditable:NO];
        [text setRichText:YES];
        [text setTextContainerInset:NSMakeSize(8, 10)];
        [text setMinSize:NSMakeSize(0, 0)];
        [text setMaxSize:NSMakeSize(10000, 1000000)];
        [text setVerticallyResizable:YES];
        [text setHorizontallyResizable:NO];
        [text setAutoresizingMask:NSViewWidthSizable];
        [[text textContainer] setWidthTracksTextView:YES];
        [text unregisterDraggedTypes];
        [scroll setDocumentView:text];
        [self setView:scroll];
        [self setText:text];
    }
    return self;
}

static void append(NSMutableAttributedString *all, NSString *text, NSFont *font, NSColor *color, NSArray *tabs)
{
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    NSMutableArray *stops = [NSMutableArray array];

    for (NSNumber *x in tabs) {
        [stops addObject:[[NSTextTab alloc] initWithType:NSLeftTabStopType location:[x doubleValue]]];
    }
    [style setTabStops:stops];
    [style setHeadIndent:[[tabs objectAtIndex:0] doubleValue]];
    [style setParagraphSpacing:4];
    [all appendAttributedString:[[NSAttributedString alloc] initWithString:text
        attributes:[NSDictionary dictionaryWithObjectsAndKeys:font, NSFontAttributeName, color, NSForegroundColorAttributeName,
                    style, NSParagraphStyleAttributeName, nil]]];
}

- (void)showPath:(NSString *)path
{
    NSMutableAttributedString *all = [[NSMutableAttributedString alloc] init];
    NSFont *plain = [NSFont systemFontOfSize:13], *bold = [NSFont boldSystemFontOfSize:13];
    NSArray *labels = [NSArray arrayWithObject:[NSNumber numberWithInt:90]];
    NSArray *columns = [NSArray arrayWithObjects:[NSNumber numberWithInt:90], [NSNumber numberWithInt:150],
                        [NSNumber numberWithInt:240], nil];
    NSMutableArray *chips = [NSMutableArray array];
    char *info = path != nil ? cu_cart_info([path fileSystemRepresentation]) : NULL;

    for (NSString *line in [CUString(info != NULL ? info : "") componentsSeparatedByString:@"\n"]) {
        NSRange tab = [line rangeOfString:@"\t"];

        if ([line length] == 0) {
            continue;
        }
        if ([line hasPrefix:@"="]) {
            [chips addObject:[line substringFromIndex:1]];
        } else if ([line hasPrefix:@"!"] || tab.location == NSNotFound) {
            append(all, [[line substringFromIndex:[line hasPrefix:@"!"] ? 1 : 0] stringByAppendingString:@"\n"],
                   plain, [NSColor systemRedColor], labels);
        } else {
            append(all, [line substringToIndex:tab.location], plain, [NSColor secondaryLabelColor], labels);
            append(all, [[line substringFromIndex:tab.location] stringByAppendingString:@"\n"],
                   [line hasPrefix:@"Name\t"] ? bold : plain, [NSColor labelColor], labels);
        }
    }
    free(info);
    if ([chips count] > 0) {
        append(all, @"\nChip\tBank\tAddress\tSize\n", bold, [NSColor labelColor], columns);
        append(all, [chips componentsJoinedByString:@"\n"], plain, [NSColor labelColor], columns);
    }
    [[[self text] textStorage] setAttributedString:all];
    [[self text] scrollRangeToVisible:NSMakeRange(0, 0)];
}

@end

@interface CUMediaPanel : NSObject <NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate>
{
    CUWindow *window;
    NSTableView *places;
    NSTableView *files;
    NSPopUpButton *path;
    NSPopUpButton *filter;
    NSButton *hidden;
    NSButton *readOnly;         /* nil: cartridges */
    NSButton *attachButton;
    NSButton *autostartButton;
    NSButton *flipButton;       /* only disks */
    BOOL flipStart;
    NSString *flipAttach;       /* the disk of the fliplist for the drive */
    NSTextField *nameLabel;
    CUImageBrowser *browser;    /* nil: cartridges */
    CUCartInfo *cartridge;
    CUColumnsView *columnsView;
    NSArray *placeList;         /* CUFileEntry */
    NSArray *entries;           /* CUFileEntry */
    NSString *directory;
    NSArray *extensions;
    NSString *sortKey;
    BOOL sortAscending;
    BOOL wantAutostart;
    BOOL onlyAttach;
    BOOL isTape;
    BOOL updating;              /* the list is replaced, the selection stays */
    NSTimeInterval nextLook;
    NSString *lastKey;          /* user default with the last image */
}
- (id)initWithName:(NSString *)name extensions:(NSArray *)ext description:(NSString *)description
         cartridge:(BOOL)isCart;
- (char *)runWithTitle:(NSString *)title index:(int *)index autostart:(int *)autostart;
@end

@implementation CUMediaPanel

static NSScrollView *scrollFor(NSView *view, NSRect rect)
{
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:rect];

    [scroll setHasVerticalScroller:YES];
    [scroll setBorderType:NSBezelBorder];
    [scroll setDocumentView:view];
    return scroll;
}

- (NSButton *)button:(NSString *)title action:(SEL)action x:(CGFloat)x width:(CGFloat)width to:(NSView *)view
{
    NSButton *button = [[NSButton alloc] initWithFrame:NSMakeRect(x, 10, width, 30)];

    [button setTitle:title];
    [button setBezelStyle:NSBezelStyleRounded];
    [button setTarget:self];
    [button setAction:action];
    [button setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
    [view addSubview:button];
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

- (id)initWithName:(NSString *)name extensions:(NSArray *)ext description:(NSString *)description
         cartridge:(BOOL)isCart
{
    if ((self = [super init]) != nil) {
        NSRect rect = NSMakeRect(0, 0, 1040, 580);
        CUDropView *view = [[CUDropView alloc] initWithFrame:rect];
        CUColumnsView *columns = [[CUColumnsView alloc] initWithFrame:NSMakeRect(12, 84, 1016, 450)];
        NSScrollView *placeScroll, *fileScroll;
        NSButton *closeButton;
        NSFont *font = [NSFont systemFontOfSize:[NSFont systemFontSize]];

        extensions = ext;
        [view setTarget:self];
        lastKey = [NSString stringWithFormat:@"Last%@Image", name];
        sortKey = @"name";
        sortAscending = YES;
        entries = [NSArray array];

        window = [[CUWindow alloc] initWithContentRect:rect
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
              backing:NSBackingStoreBuffered defer:NO];
        [window setReleasedWhenClosed:NO];
        [window setDelegate:self];
        [window setMinSize:NSMakeSize(820, 400)];

        path = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(12, 544, 1016, 26) pullsDown:NO];
        [path setTarget:self];
        [path setAction:@selector(pathUsed:)];
        [path setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
        [view addSubview:path];

        places = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 140, 440)];
        [places addTableColumn:[self column:@"place" title:@"" width:136]];
        [places setHeaderView:nil];
        [places setRowHeight:22];
        [places setDataSource:self];
        [places setDelegate:self];
        [places setTarget:self];
        [places setAction:@selector(placeUsed:)];
        placeScroll = scrollFor(places, NSMakeRect(0, 0, 150, 450));

        files = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 440, 440)];
        [files addTableColumn:[self column:@"name" title:@"Name" width:250]];
        [files addTableColumn:[self column:@"size" title:@"Size" width:70]];
        [files addTableColumn:[self column:@"date" title:@"Modified" width:105]];
        [files setColumnAutoresizingStyle:NSTableViewFirstColumnOnlyAutoresizingStyle];
        [files setUsesAlternatingRowBackgroundColors:YES];
        CUPlainTable(files);
        [files setRowHeight:20];
        [files setDataSource:self];
        [files setDelegate:self];
        [files setTarget:self];
        [files setDoubleAction:@selector(fileOpened:)];
        fileScroll = scrollFor(files, NSMakeRect(0, 0, 440, 450));

        nameLabel = CULabel(@"X", [NSFont boldSystemFontOfSize:[NSFont systemFontSize]]);
        [nameLabel setFrame:NSMakeRect(6, 428, 398, 18)];
        [nameLabel setStringValue:@""];
        [nameLabel setAlignment:NSTextAlignmentCenter];
        [[nameLabel cell] setLineBreakMode:NSLineBreakByTruncatingMiddle];
        if (isCart) {
            cartridge = [[CUCartInfo alloc] init];
        } else {
            browser = [[CUImageBrowser alloc] initWithSize:NSMakeSize(410, 424) fontSize:12 note:nil];
            [[browser table] setTarget:self];
            [[browser table] setDoubleAction:@selector(programOpened:)];
        }
        [columns setPlaces:placeScroll];
        [columns setFiles:fileScroll];
        [columns setName:nameLabel];
        [columns setContents:isCart ? [cartridge view] : [browser view]];
        [columns addSubview:placeScroll];
        [columns addSubview:fileScroll];
        [columns addSubview:nameLabel];
        [columns addSubview:[columns contents]];
        [columns setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
        [columns arrange];
        columnsView = columns;
        [view addSubview:columns];

        hidden = [[NSButton alloc] initWithFrame:NSMakeRect(12, 52, 200, 22)];
        [hidden setButtonType:NSButtonTypeSwitch];
        [hidden setTitle:@"Show hidden files"];
        [hidden setFont:font];
        [hidden setTarget:self];
        [hidden setAction:@selector(reload:)];
        [hidden setAutoresizingMask:NSViewMaxXMargin | NSViewMaxYMargin];
        [view addSubview:hidden];

        if (!isCart) {
            readOnly = [[NSButton alloc] initWithFrame:NSMakeRect(214, 52, 200, 22)];
            [readOnly setButtonType:NSButtonTypeSwitch];
            [readOnly setTitle:@"Attach read-only"];
            [readOnly setToolTip:@"Programs can't change the image"];
            [readOnly setFont:font];
            [readOnly setAutoresizingMask:NSViewMaxXMargin | NSViewMaxYMargin];
            [view addSubview:readOnly];
        }

        filter = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(858, 50, 170, 26) pullsDown:NO];
        [filter addItemWithTitle:description];
        [filter addItemWithTitle:@"All files"];
        [filter setTarget:self];
        [filter setAction:@selector(reload:)];
        [filter setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
        [view addSubview:filter];

        closeButton = [self button:@"Close" action:@selector(cancelled:) x:686 width:100 to:view];
        [closeButton setKeyEquivalent:@"\033"];
        autostartButton = [self button:@"Autostart" action:@selector(autostartUsed:) x:788 width:110 to:view];
        attachButton = [self button:@"Attach / Load" action:@selector(attachUsed:) x:900 width:130 to:view];
        [attachButton setKeyEquivalent:@"\r"];
        [attachButton setToolTip:@"Attach the image, or load the program selected in its contents"];
        [autostartButton setToolTip:@"Attach the image and run the selected program, or the first one"];
        isTape = [name isEqualToString:@"Tape"];
        if ([name isEqualToString:@"Disk"]) {
            flipButton = [self button:@"Fliplist\u2026" action:@selector(flipUsed:) x:574 width:110 to:view];
            [flipButton setToolTip:@"Several disks of a program, to change them quickly. "
                                    "With the selected images, or all disks that belong to the selected one"];
            [files setAllowsMultipleSelection:YES];
        }
        if (isTape) {
            [attachButton setToolTip:@"Attach the image and load the selected program, or the first one. "
                                      "With the Option key: only attach"];
        }
        if (isCart) {
            [attachButton setTitle:@"Attach"];
            [attachButton setToolTip:nil];
            [autostartButton setHidden:YES];
            [closeButton setFrameOrigin:NSMakePoint(798, 10)];
        }

        [window setContentView:view];
        if (![window setFrameUsingName:[NSString stringWithFormat:@"VICE%@Panel", name]]) {
            [window center];
        }
        [window setFrameAutosaveName:[NSString stringWithFormat:@"VICE%@Panel", name]];
    }
    return self;
}

/* ---- directory ---- */

static CUFileEntry *entryFor(NSString *path, NSString *name)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDictionary *attr;
    CUFileEntry *entry = [[CUFileEntry alloc] init];
    BOOL isDir = NO;

    if (![fm fileExistsAtPath:path isDirectory:&isDir]) {
        return nil;
    }
    attr = [fm attributesOfItemAtPath:[path stringByResolvingSymlinksInPath] error:NULL];
    [entry setPath:path];
    [entry setName:name];
    [entry setIsDir:isDir];
    [entry setSize:[attr fileSize]];
    [entry setDate:[attr fileModificationDate]];
    return entry;
}

static BOOL sameEntries(NSArray *a, NSArray *b, BOOL onlyPaths)
{
    NSUInteger i;

    if ([a count] != [b count]) {
        return NO;
    }
    for (i = 0; i < [a count]; i++) {
        CUFileEntry *x = [a objectAtIndex:i], *y = [b objectAtIndex:i];

        if (![[x path] isEqualToString:[y path]] || [x isDir] != [y isDir]) {
            return NO;
        }
        if (!onlyPaths && ([x size] != [y size] || ([x date] != [y date] && ![[x date] isEqual:[y date]]))) {
            return NO;
        }
    }
    return YES;
}

- (void)updatePlaces
{
    NSMutableArray *result = [NSMutableArray array];
    NSString *home = NSHomeDirectory();
    CUFileEntry *entry;

    if ((entry = entryFor(home, @"Home")) != nil) {
        [result addObject:entry];
    }
    for (NSString *name in [NSArray arrayWithObjects:@"Desktop", @"Documents", @"Downloads", nil]) {
        if ((entry = entryFor([home stringByAppendingPathComponent:name], name)) != nil) {
            [result addObject:entry];
        }
    }
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@"/Volumes" error:NULL]) {
        if (![name hasPrefix:@"."]
            && (entry = entryFor([@"/Volumes" stringByAppendingPathComponent:name], name)) != nil && [entry isDir]) {
            [result addObject:entry];
        }
    }
    if (!sameEntries(placeList, result, YES) || placeList == nil) {
        NSInteger row = [places selectedRow];
        NSString *chosen = row >= 0 && row < (NSInteger)[placeList count]
            ? [(CUFileEntry *)[placeList objectAtIndex:(NSUInteger)row] path] : nil;
        NSUInteger i;

        placeList = result;
        [places reloadData];
        [places deselectAll:nil];
        for (i = 0; chosen != nil && i < [result count]; i++) {
            if ([[(CUFileEntry *)[result objectAtIndex:i] path] isEqualToString:chosen]) {
                [places selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
            }
        }
    }
}

- (void)sort
{
    NSString *key = sortKey;
    BOOL ascending = sortAscending;

    entries = [entries sortedArrayUsingComparator:^NSComparisonResult(id x, id y) {
        CUFileEntry *a = x, *b = y;
        NSComparisonResult r = NSOrderedSame;

        if ([a isDir] != [b isDir]) {
            return [a isDir] ? NSOrderedAscending : NSOrderedDescending;
        }
        if ([key isEqualToString:@"size"]) {
            r = [a size] < [b size] ? NSOrderedAscending : [a size] > [b size] ? NSOrderedDescending : NSOrderedSame;
        } else if ([key isEqualToString:@"date"] && [a date] != nil && [b date] != nil) {
            r = [[a date] compare:[b date]];
        }
        if (r == NSOrderedSame) {
            r = [[a name] compare:[b name] options:NSCaseInsensitiveSearch | NSNumericSearch];
        }
        return ascending ? r : (NSComparisonResult)-r;
    }];
}

- (CUFileEntry *)selected
{
    NSInteger row = [files selectedRow];

    return row >= 0 && row < (NSInteger)[entries count] ? [entries objectAtIndex:(NSUInteger)row] : nil;
}

/* all selected images, without folders */
- (NSArray *)selectedFiles
{
    NSMutableArray *result = [NSMutableArray array];

    for (CUFileEntry *entry in [entries objectsAtIndexes:[files selectedRowIndexes]]) {
        if (![entry isDir]) {
            [result addObject:entry];
        }
    }
    return result;
}

- (void)selectPath:(NSString *)wanted
{
    NSUInteger i;

    [files deselectAll:nil];
    for (i = 0; wanted != nil && i < [entries count]; i++) {
        if ([[(CUFileEntry *)[entries objectAtIndex:i] path] isEqualToString:wanted]) {
            [files selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
            [files scrollRowToVisible:(NSInteger)i];
            break;
        }
    }
    [self selectionChanged];
}

/* what is shown of a folder, nil if it can't be read */
- (NSArray *)readDirectory:(NSString *)dir error:(NSError **)error
{
    NSMutableArray *result = [NSMutableArray array];
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:error];

    for (NSString *name in names) {
        CUFileEntry *entry;

        if ([hidden state] != NSControlStateValueOn && [name hasPrefix:@"."]) {
            continue;
        }
        entry = entryFor([dir stringByAppendingPathComponent:name], name);
        if (entry == nil || (![entry isDir] && [filter indexOfSelectedItem] == 0
                             && ![extensions containsObject:[[name pathExtension] lowercaseString]])) {
            continue;
        }
        [result addObject:entry];
    }
    return names != nil ? result : nil;
}

/* Called regularly while the window is open: shows what has changed in the folder,
 * without moving the list or the selection. */
- (void)lookForChanges:(NSTimer *)timer
{
    NSTimeInterval start = [NSDate timeIntervalSinceReferenceDate];
    CUFileEntry *old = [self selected], *now;
    NSArray *chosen = [[self selectedFiles] valueForKey:@"path"];
    NSArray *before = entries, *found;
    NSPoint position;
    NSUInteger i;

    if (start < nextLook || directory == nil) {
        return;
    }
    [self updatePlaces];
    found = [self readDirectory:directory error:NULL];
    if (found == nil) {
        NSString *dir = directory;
        BOOL isDir = NO;

        /* deleted, renamed or ejected: show the next one above it */
        while ([dir length] > 1 && !([[NSFileManager defaultManager] fileExistsAtPath:dir isDirectory:&isDir] && isDir)) {
            dir = [dir stringByDeletingLastPathComponent];
        }
        if (![dir isEqualToString:directory]) {
            [self showDirectory:dir select:nil];
        }
        return;
    }
    entries = found;
    [self sort];
    /* slow network drives and huge folders less often */
    nextLook = start + 30 * ([NSDate timeIntervalSinceReferenceDate] - start);
    if (sameEntries(before, entries, NO)) {
        entries = before;
        return;
    }

    position = [[[files enclosingScrollView] contentView] bounds].origin;
    updating = YES;
    [files deselectAll:nil];
    [files reloadData];
    for (i = 0; old != nil && i < [entries count]; i++) {
        NSString *one = [(CUFileEntry *)[entries objectAtIndex:i] path];

        if ([one isEqualToString:[old path]] || ([chosen count] > 1 && [chosen containsObject:one])) {
            [files selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:[chosen count] > 1];
        }
    }
    updating = NO;
    [[[files enclosingScrollView] contentView] scrollToPoint:position];
    [[files enclosingScrollView] reflectScrolledClipView:[[files enclosingScrollView] contentView]];

    now = [self selected];
    if (old != nil && (now == nil || !sameEntries([NSArray arrayWithObject:old], [NSArray arrayWithObject:now], NO))) {
        /* the image was changed or is gone, so its contents are read again */
        [browser showPath:nil];
        [cartridge showPath:nil];
        [self selectionChanged];
    }
}

- (void)showDirectory:(NSString *)dir select:(NSString *)wanted
{
    NSError *error = nil;
    NSArray *result = [self readDirectory:dir error:&error];
    NSString *part;

    directory = [dir copy];
    entries = result != nil ? result : [NSArray array];
    nextLook = 0;
    [self sort];

    /* the folder and everything above it */
    [path removeAllItems];
    for (part = dir; [part length] > 0; part = [part stringByDeletingLastPathComponent]) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:part action:NULL keyEquivalent:@""];

        [item setRepresentedObject:part];
        [[path menu] addItem:item];
        if ([part isEqualToString:@"/"]) {
            break;
        }
    }
    [path selectItemAtIndex:0];

    [files deselectAll:nil];
    [files reloadData];
    [files scrollRowToVisible:0];
    [self selectPath:wanted];
    if (result == nil) {
        [nameLabel setStringValue:error != nil ? [error localizedDescription] : @"This folder can't be read"];
    }
}

/* show a dropped folder, or select a dropped image; the buttons then do the rest */
- (void)openDroppedPath:(NSString *)dropped
{
    BOOL isDir = NO;
    NSString *name = [dropped lastPathComponent];

    if (![window isVisible]) {
        return;
    }
    [NSApp activateIgnoringOtherApps:YES];
    if (![[NSFileManager defaultManager] fileExistsAtPath:dropped isDirectory:&isDir]) {
        NSBeep();
        return;
    }
    [places deselectAll:nil];
    [[window contentView] setNeedsDisplay:YES];
    if (isDir) {
        [self showDirectory:dropped select:nil];
        return;
    }
    if (![extensions containsObject:[[name pathExtension] lowercaseString]]) {
        [filter selectItemAtIndex:1];
    }
    if ([name hasPrefix:@"."]) {
        [hidden setState:NSControlStateValueOn];
    }
    [self showDirectory:[dropped stringByDeletingLastPathComponent] select:dropped];
    if ([self selected] == nil) {
        /* no permission to read the folder, but the file itself was handed to us */
        CUFileEntry *entry = entryFor(dropped, name);

        if (entry != nil) {
            entries = [NSArray arrayWithObject:entry];
            [files reloadData];
            [self selectPath:dropped];
        }
    }
    [window makeFirstResponder:files];
}

- (void)reload:(id)sender
{
    [self showDirectory:directory select:[[self selected] path]];
}

- (void)pathUsed:(id)sender
{
    [self showDirectory:[[path selectedItem] representedObject] select:nil];
}

- (void)placeUsed:(id)sender
{
    NSInteger row = [places selectedRow];

    if (row >= 0 && row < (NSInteger)[placeList count]) {
        [self showDirectory:[(CUFileEntry *)[placeList objectAtIndex:(NSUInteger)row] path] select:nil];
    }
}

/* ---- tables ---- */

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
    return (NSInteger)[table == places ? placeList : entries count];
}

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    CUFileEntry *entry = [table == places ? placeList : entries objectAtIndex:(NSUInteger)row];

    if ([[column identifier] isEqualToString:@"size"]) {
        if ([entry isDir]) {
            return @"\u2013";
        }
        if ([entry size] >= 1000000) {
            return [NSString stringWithFormat:@"%.1f MB", [entry size] / 1000000.0];
        }
        return [NSString stringWithFormat:@"%.1f kB", [entry size] / 1000.0];
    }
    if ([[column identifier] isEqualToString:@"date"]) {
        static NSDateFormatter *formatter = nil;

        if (formatter == nil) {
            formatter = [[NSDateFormatter alloc] init];
            [formatter setDateStyle:NSDateFormatterMediumStyle];
            [formatter setTimeStyle:NSDateFormatterNoStyle];
        }
        return [entry date] != nil ? [formatter stringFromDate:[entry date]] : @"";
    }
    return [entry name];
}

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    CUFileEntry *entry = [table == places ? placeList : entries objectAtIndex:(NSUInteger)row];
    BOOL icon = table == places || [[column identifier] isEqualToString:@"name"];
    NSTableCellView *cell = [table makeViewWithIdentifier:[column identifier] owner:self];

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
    [[cell textField] setStringValue:[self tableView:table objectValueForTableColumn:column row:row]];
    if (icon) {
        [[cell imageView] setImage:[[NSWorkspace sharedWorkspace] iconForFile:[entry path]]];
    }
    return cell;
}

/* find a file by typing its name */
- (NSString *)tableView:(NSTableView *)table typeSelectStringForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    CUFileEntry *entry = [table == places ? placeList : entries objectAtIndex:(NSUInteger)row];

    return table == places || [[column identifier] isEqualToString:@"name"] ? [entry name] : nil;
}

- (void)tableView:(NSTableView *)table didClickTableColumn:(NSTableColumn *)column
{
    NSString *wanted = [[self selected] path];

    if (table != files) {
        return;
    }
    if ([sortKey isEqualToString:[column identifier]]) {
        sortAscending = !sortAscending;
    } else {
        sortKey = [column identifier];
        sortAscending = YES;
    }
    [self sort];
    [files reloadData];
    [self selectPath:wanted];
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
    if ([note object] == files && !updating) {
        [self selectionChanged];
    }
}

- (void)selectionChanged
{
    CUFileEntry *entry = [self selected];
    BOOL several = [[files selectedRowIndexes] count] > 1;

    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(preview) object:nil];
    [attachButton setEnabled:entry != nil && !several];
    [autostartButton setEnabled:entry != nil && ![entry isDir] && !several];
    [nameLabel setStringValue:entry != nil ? [entry name] : @""];
    /* decoding a tape takes a moment, don't do it while running through the list */
    [self performSelector:@selector(preview) withObject:nil afterDelay:0.1
                  inModes:[NSArray arrayWithObjects:NSModalPanelRunLoopMode, NSDefaultRunLoopMode, nil]];
}

- (void)preview
{
    CUFileEntry *entry = [self selected];

    [browser showPath:entry != nil && ![entry isDir] ? [entry path] : nil];
    [cartridge showPath:entry != nil && ![entry isDir] ? [entry path] : nil];
}

/* ---- buttons ---- */

- (void)finish:(BOOL)autostart
{
    CUFileEntry *entry = [self selected];

    if (entry == nil) {
        NSBeep();
    } else if ([entry isDir]) {
        [self showDirectory:[entry path] select:nil];
    } else {
        wantAutostart = autostart;
        onlyAttach = isTape && !autostart && ([[NSApp currentEvent] modifierFlags] & NSEventModifierFlagOption) != 0;
        [NSApp stopModalWithCode:NSModalResponseOK];
    }
}

- (void)flipUsed:(id)sender
{
    NSArray *chosen = [[self selectedFiles] valueForKey:@"path"];
    NSString *attach = nil;

    if ([chosen count] == 1) {
        chosen = CUDiskSeries([chosen objectAtIndex:0]);
    }
    if (!CUEditFliplist(cu_media_unit, cu_media_drive, [chosen count] > 0 ? chosen : nil, &attach, &flipStart)) {
        [window makeKeyAndOrderFront:nil];
        return;
    }
    flipAttach = attach;
    [NSApp stopModalWithCode:NSModalResponseCancel];
}

- (void)attachUsed:(id)sender
{
    [self finish:NO];
}

- (void)autostartUsed:(id)sender
{
    [self finish:YES];
}

- (void)fileOpened:(id)sender
{
    if ([files clickedRow] >= 0) {
        [self finish:browser != nil && cu_double_click_starts()];
    }
}

/* double click on a program: run it */
- (void)programOpened:(id)sender
{
    if ([browser selectedFile] > 0) {
        [self finish:YES];
    }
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

- (char *)runWithTitle:(NSString *)title index:(int *)index autostart:(int *)autostart
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *last = [defaults stringForKey:lastKey];
    NSString *dir = last != nil ? [last stringByDeletingLastPathComponent] : nil;
    NSInteger response;
    NSTimer *timer;
    BOOL isDir = NO;
    char *result = NULL;

    cu_modal_begin();
    flipAttach = nil;
    [NSApp activateIgnoringOtherApps:YES];
    [window setTitle:title];
    [self updatePlaces];
    if (dir == nil || ![[NSFileManager defaultManager] fileExistsAtPath:dir isDirectory:&isDir] || !isDir) {
        dir = NSHomeDirectory();
    }
    [self showDirectory:dir select:last];
    [readOnly setState:cu_read_only ? NSControlStateValueOn : NSControlStateValueOff];
    [columnsView arrange];
    {
        /* size and date keep their width, the name gets the rest */
        CGFloat rest = [[files enclosingScrollView] contentSize].width - 3 * [files intercellSpacing].width - 8;

        rest -= [[files tableColumnWithIdentifier:@"size"] width] + [[files tableColumnWithIdentifier:@"date"] width];
        [[files tableColumnWithIdentifier:@"name"] setWidth:MAX(rest, 120)];
    }
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:files];
    timer = [NSTimer timerWithTimeInterval:1 target:self selector:@selector(lookForChanges:) userInfo:nil repeats:YES];
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSModalPanelRunLoopMode];
    response = [NSApp runModalForWindow:window];
    [timer invalidate];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];

    if (response == NSModalResponseOK && [self selected] != nil) {
        NSString *file = [[self selected] path];

        [defaults setObject:file forKey:lastKey];
        if (readOnly != nil) {
            cu_read_only = [readOnly state] == NSControlStateValueOn;
        }
        /* a program only counts if the list belongs to this file */
        *index = browser != nil && [[browser shownPath] isEqualToString:file] ? [browser selectedFile] : 0;
        *autostart = wantAutostart ? 1 : onlyAttach ? CO_MEDIA_ATTACH_ONLY : 0;
        result = strdup([file fileSystemRepresentation]);
    } else if (flipAttach != nil) {
        [defaults setObject:flipAttach forKey:lastKey];
        cu_read_only = [readOnly state] == NSControlStateValueOn;
        *index = 0;
        *autostart = flipStart ? 1 : 0;
        result = strdup([flipAttach fileSystemRepresentation]);
    }
    [window orderOut:nil];
    /* the image may be different the next time */
    [browser showPath:nil];
    [cartridge showPath:nil];
    cu_modal_end();
    return result;
}

@end

/* ------------------------------------------------------------------ */

char *co_media_dialog(const char *title, int kind, int *image_index, int *autostart)
{
    CU_MAIN_RESULT(char *, co_media_dialog(title, kind, image_index, autostart))
    static CUMediaPanel *tapes = nil, *disks = nil, *carts = nil, *rawCarts = nil;

    @autoreleasepool {
        CUMediaPanel *panel;

        if (kind == CO_MEDIA_DISK) {
            if (disks == nil) {
                disks = [[CUMediaPanel alloc] initWithName:@"Disk"
                    extensions:CUDiskTypes()
                   description:@"Disk images" cartridge:NO];
            }
            panel = disks;
        } else if (kind == CO_MEDIA_CART) {
            if (carts == nil) {
                carts = [[CUMediaPanel alloc] initWithName:@"Cartridge"
                    extensions:[NSArray arrayWithObject:@"crt"] description:@"Cartridge images" cartridge:YES];
            }
            panel = carts;
        } else if (kind == CO_MEDIA_RAW_CART) {
            if (rawCarts == nil) {
                rawCarts = [[CUMediaPanel alloc] initWithName:@"RawCartridge"
                    extensions:[NSArray arrayWithObjects:@"bin", @"rom", @"prg", @"crt", @"reu", @"20", @"40", @"60", @"70",
                                @"a0", @"b0", nil]
                   description:@"Cartridge images" cartridge:YES];
            }
            panel = rawCarts;
        } else {
            if (tapes == nil) {
                tapes = [[CUMediaPanel alloc] initWithName:@"Tape"
                    extensions:[NSArray arrayWithObjects:@"tap", @"t64", nil] description:@"Tape images"
                    cartridge:NO];
            }
            panel = tapes;
        }
        return [panel runWithTitle:CUString(title) index:image_index autostart:autostart];
    }
}
