/*
 * cocoa_player.m - Window of the SID player: playlist, HVSC, controls, meters
 *
 * Part of the r3Silic0n Aqua front-end for VICE. The layout, the meters and the
 * mini player follow the music player of droiD64.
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

#include <math.h>

#import "cocoa_private.h"
#import "cocoa_hvsc.h"
#include "cocoa_vsid.h"

#define ROWS_TYPE @"VICEPlaylistRows"
#define MAX_TUNES 256
#define TICK 0.033              /* seconds */

static NSString *timeText(int seconds)
{
    return [NSString stringWithFormat:@"%d:%02d", seconds / 60, seconds % 60];
}

/* STIL is formatted for a fixed font: "COMMENT: text", continued below the text */
static NSString *tidyStil(NSString *text)
{
    NSMutableString *result = [NSMutableString string];

    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSString *part = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

        if ([part length] > 0) {
            [result appendString:[line hasPrefix:@"         "] ? @" " : [result length] > 0 ? @"\n" : @""];
            [result appendString:part];
        }
    }
    return result;
}

/* ------------------------------------------------------------------ */

/* one SID file, or a folder of HVSC */
@interface CUTrack : NSObject
{
@public
    BOOL isDir;
    int version, songs, startSong, load, init, play, clock, model, sids, bytes;
    BOOL rsid;
    BOOL searched;                  /* in HVSC */
    int count;                      /* of the lengths, 0: not in HVSC */
    int lengths[MAX_TUNES];         /* milliseconds */
}
@property (copy) NSString *path;
@property (copy) NSString *title;
@property (copy) NSString *author;
@property (copy) NSString *released;
@property (copy) NSString *hvscPath;
@end

@implementation CUTrack

static int word(const unsigned char *data)
{
    return data[0] << 8 | data[1];
}

static NSString *headerText(const unsigned char *data)
{
    char text[33];

    memcpy(text, data, 32);
    text[32] = 0;
    return [[[NSString alloc] initWithBytes:text length:strlen(text) encoding:NSISOLatin1StringEncoding]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

/* nil if it isn't a SID file */
+ (CUTrack *)trackWithPath:(NSString *)path
{
    CUTrack *track = [[CUTrack alloc] init];
    unsigned char data[126];
    FILE *f = fopen([path fileSystemRepresentation], "rb");
    size_t n;

    if (f == NULL) {
        return nil;
    }
    memset(data, 0, sizeof data);
    n = fread(data, 1, sizeof data, f);
    fseek(f, 0, SEEK_END);
    [track setPath:path];
    [track setTitle:[[path lastPathComponent] stringByDeletingPathExtension]];
    [track setAuthor:@""];
    [track setReleased:@""];
    track->songs = track->startSong = track->sids = 1;
    if (n < 0x76 || (memcmp(data, "PSID", 4) != 0 && memcmp(data, "RSID", 4) != 0)) {
        /* Compute's Sidplayer has no header */
        NSString *type = [[path pathExtension] lowercaseString];

        track->bytes = (int)ftell(f);
        fclose(f);
        return [type isEqualToString:@"mus"] || [type isEqualToString:@"str"] ? track : nil;
    }
    track->rsid = data[0] == 'R';
    track->version = word(data + 4);
    track->bytes = (int)ftell(f) - word(data + 6);
    track->load = word(data + 8);
    if (track->load == 0) {
        fseek(f, word(data + 6), SEEK_SET);
        track->load = fgetc(f) & 255;
        track->load |= (fgetc(f) & 255) << 8;
        track->bytes -= 2;
    }
    fclose(f);
    track->init = word(data + 10);
    track->play = word(data + 12);
    track->songs = MAX(1, MIN(word(data + 14), MAX_TUNES));
    track->startSong = MAX(1, MIN(word(data + 16), track->songs));
    if ([headerText(data + 0x16) length] > 0) {
        [track setTitle:headerText(data + 0x16)];
    }
    [track setAuthor:[headerText(data + 0x36) isEqualToString:@"<?>"] ? @"Unknown author" : headerText(data + 0x36)];
    [track setReleased:headerText(data + 0x56)];
    if (track->version >= 2 && track->version < 5) {
        int flags = word(data + 0x76);

        track->clock = flags >> 2 & 3;
        track->model = flags >> 4 & 3;
        track->sids += track->version >= 3 && data[0x7a] != 0;
        track->sids += track->version >= 4 && data[0x7b] != 0;
    }
    return track;
}

- (void)search
{
    char found[1024];

    if (!searched && !isDir) {
        searched = YES;
        count = cu_hvsc_find([[self path] fileSystemRepresentation], found, sizeof found, lengths, MAX_TUNES);
        [self setHvscPath:count > 0 ? [[NSString alloc] initWithBytes:found length:strlen(found)
                                                             encoding:NSISOLatin1StringEncoding] : nil];
    }
}

/* milliseconds, 0: unknown */
- (int)lengthOf:(int)tune
{
    [self search];
    return tune >= 1 && tune <= count ? lengths[tune - 1] : 0;
}

- (NSString *)lineText
{
    return [[self author] length] > 0 && ![[self author] isEqualToString:@"Unknown author"] ? [NSString stringWithFormat:@"%@ \u2013 %@", [self title], [self author]] : [self title];
}

@end

/* ------------------------------------------------------------------ */

/* three voices and the waveform, or all of it in a small square */
@interface CUMeter : NSView
{
@public
    BOOL compact;
@private
    double level[3], peak[3];
    float shown[512], ghost[512];
    BOOL live;
}
- (void)update:(BOOL)playing;
@end

@implementation CUMeter

- (BOOL)isFlipped
{
    return YES;
}

- (BOOL)isOpaque
{
    return YES;
}

- (void)update:(BOOL)playing
{
    const double dt = TICK;
    double target[3];
    short scope[CU_VSID_SCOPE];
    int i, start = 0;

    if (!playing && !live) {
        return;
    }
    cu_vsid_levels(target);
    live = playing;
    for (i = 0; i < 3; i++) {
        double wanted = playing ? target[i] : 0;

        /* up at once, down smoothly, the mark of the peak slowly */
        level[i] += (wanted - level[i]) * (1 - exp(-dt / (wanted > level[i] ? 0.012 : 0.090)));
        peak[i] = MAX(level[i], peak[i] - dt * 0.6);
        if (!playing && peak[i] > 0.01) {
            live = YES;
        }
    }
    cu_vsid_scope(scope);
    /* start where the wave goes up through zero, then the picture stands still */
    for (i = 1; i < 512; i++) {
        if (scope[i - 1] < 0 && scope[i] >= 0) {
            start = i;
            break;
        }
    }
    memcpy(ghost, shown, sizeof ghost);
    for (i = 0; i < 512; i++) {
        shown[i] += ((playing ? scope[start + i] : 0) - shown[i]) * 0.7f;
    }
    [self setNeedsDisplay:YES];
}

static NSColor *color(int r, int g, int b, double alpha)
{
    return [NSColor colorWithCalibratedRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:alpha];
}

static void drawTrace(const float *data, NSRect rect, NSColor *ink, CGFloat width)
{
    NSBezierPath *path = [NSBezierPath bezierPath];
    CGFloat middle = NSMidY(rect), high = NSHeight(rect) / 2 - 3;
    int x, n = (int)NSWidth(rect);

    for (x = 0; x < n; x++) {
        double pos = x * 511.0 / MAX(1, n - 1);
        int i = MIN(510, (int)pos);
        double v = data[i] + (data[i + 1] - data[i]) * (pos - i);
        NSPoint point = NSMakePoint(NSMinX(rect) + x, middle - v * high / 32768);

        if (x == 0) {
            [path moveToPoint:point];
        } else {
            [path lineToPoint:point];
        }
    }
    [path setLineWidth:width];
    [path setLineJoinStyle:NSRoundLineJoinStyle];
    [ink set];
    [path stroke];
}

- (void)drawRect:(NSRect)dirty
{
    NSRect all = [self bounds], trace;
    CGFloat w = NSWidth(all), h = NSHeight(all);
    CGFloat gap = compact ? 4 : 6, left = compact ? 4 : 10, top = compact ? 4 : 8;
    CGFloat barW = compact ? (w - 2 * left - 2 * gap) / 3 : 38;
    CGFloat barH = compact ? floor(h * 0.55) - top : h - top - 24;
    NSGradient *green = [[NSGradient alloc] initWithStartingColor:color(150, 240, 90, 1) endingColor:color(40, 170, 70, 1)];
    int i;

    [[NSColor blackColor] set];
    NSRectFill(all);
    for (i = 0; i < 3; i++) {
        NSRect bar = NSMakeRect(left + i * (barW + gap), top, barW, barH);
        CGFloat part = floor(level[i] * barH), mark = floor(peak[i] * barH);

        [color(40, 40, 40, 1) set];
        NSRectFill(bar);
        if (part >= 1) {
            /* the colour belongs to the height, not to the level */
            [NSGraphicsContext saveGraphicsState];
            NSRectClip(NSMakeRect(NSMinX(bar), NSMaxY(bar) - part, barW, part));
            [green drawInRect:bar angle:90];
            [NSGraphicsContext restoreGraphicsState];
        }
        [color(220, 255, 180, 1) set];
        NSRectFill(NSMakeRect(NSMinX(bar), MIN(NSMaxY(bar) - mark, NSMaxY(bar) - 2), barW, 2));
        if (!compact) {
            NSDictionary *style = [NSDictionary dictionaryWithObjectsAndKeys:[NSFont systemFontOfSize:10], NSFontAttributeName,
                                   [NSColor lightGrayColor], NSForegroundColorAttributeName, nil];

            [[NSString stringWithFormat:@"V%d", i + 1] drawAtPoint:NSMakePoint(NSMinX(bar) + 12, NSMaxY(bar) + 4)
                                                    withAttributes:style];
        }
    }
    trace = compact ? NSMakeRect(left, top + barH + 2, w - 2 * left, h - top - barH - 4)
        : NSMakeRect(left + 3 * (barW + gap) + 8, 2, w - left - 3 * (barW + gap) - 16, h - 4);
    [color(30, 60, 30, 1) set];
    NSRectFill(NSMakeRect(NSMinX(trace), floor(NSMidY(trace)), NSWidth(trace), 1));
    if (live) {
        if (!compact) {
            drawTrace(ghost, trace, color(120, 255, 120, 0.27), 1.4);
        }
        drawTrace(shown, trace, color(120, 255, 120, 1), 1.4);
    }
}

@end

/* ------------------------------------------------------------------ */

@interface CUPlayer : NSObject <NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, CUHvscOwner>
- (void)addDropped:(NSArray *)paths;
- (void)activateRow;
- (void)removeSelected:(id)sender;
- (void)playPause:(id)sender;
- (void)seekEnded:(NSSlider *)slider;
@end

/* follows the mouse, the tune moves when the button is released */
@interface CUSeekSlider : CULiveSlider
{
@public
    BOOL held;
}
@end

@implementation CUSeekSlider

- (void)mouseDown:(NSEvent *)event
{
    held = [self isEnabled];
    [super mouseDown:event];
}

- (void)mouseUp:(NSEvent *)event
{
    if (held) {
        held = NO;
        [[self target] performSelector:@selector(seekEnded:) withObject:self];
    }
}

@end

/* shows the chosen SID, and VICE's own SID menu when it's clicked */
@interface CUSidPopup : NSPopUpButton
@end

@implementation CUSidPopup

- (void)mouseDown:(NSEvent *)event
{
    NSMenu *menu = CUSidMenu();
    NSMenuItem *chosen = nil;

    for (NSMenuItem *item in [menu itemArray]) {
        if ([item state] == NSControlStateValueOn && chosen == nil) {
            chosen = item;
        }
    }
    [menu popUpMenuPositioningItem:chosen atLocation:NSMakePoint(NSMinX([self bounds]), NSMidY([self bounds]) - 10) inView:self];
}

@end

/* files and folders can be dropped everywhere */
@interface CUPlayerView : NSView
@property (assign) CUPlayer *player;
@end

@implementation CUPlayerView

- (id)initWithFrame:(NSRect)rect
{
    if ((self = [super initWithFrame:rect]) != nil) {
        [self registerForDraggedTypes:[NSArray arrayWithObject:NSPasteboardTypeFileURL]];
    }
    return self;
}

- (BOOL)isFlipped
{
    return YES;
}

- (BOOL)performKeyEquivalent:(NSEvent *)event
{
    return CUPauseShortcut(event) || [super performKeyEquivalent:event];
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info
{
    return NSDragOperationCopy;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info
{
    return NSDragOperationCopy;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)info
{
    NSDictionary *options = [NSDictionary dictionaryWithObject:[NSNumber numberWithBool:YES]
                                                        forKey:NSPasteboardURLReadingFileURLsOnlyKey];
    NSMutableArray *paths = [NSMutableArray array];

    for (NSURL *url in [[info draggingPasteboard] readObjectsForClasses:[NSArray arrayWithObject:[NSURL class]] options:options]) {
        [paths addObject:[[url filePathURL] path]];
    }
    /* not before the drag is over */
    [[self player] performSelector:@selector(addDropped:) withObject:paths afterDelay:0];
    return [paths count] > 0;
}

@end

@interface CUPlayerTable : NSTableView
@property (assign) CUPlayer *player;
@end

@implementation CUPlayerTable

- (void)keyDown:(NSEvent *)event
{
    unichar key = [[event charactersIgnoringModifiers] length] > 0 ? [[event charactersIgnoringModifiers] characterAtIndex:0] : 0;

    if (key == '\r' || key == 3) {
        [[self player] activateRow];
    } else if (key == ' ') {
        [[self player] playPause:nil];
    } else if (key == 127 || key == NSDeleteFunctionKey) {
        [[self player] removeSelected:nil];
    } else {
        [super keyDown:event];
    }
}

@end

/* ------------------------------------------------------------------ */

enum { SOURCE_PLAYLIST = 0, SOURCE_HVSC };
enum { REPEAT_OFF = 0, REPEAT_ALL, REPEAT_ONE };

static CUPlayer *player = nil;

@implementation CUPlayer
{
    CUWindow *window;
    CUPlayerView *view;

    NSSegmentedControl *source;
    NSPopUpButton *folderPopup, *collection;
    CUPlayerTable *table;
    NSScrollView *tableScroll;
    NSButton *addButton, *removeButton, *openButton, *saveButton, *addFromHvsc;
    NSView *welcome;
    NSProgressIndicator *progress;
    NSButton *cancelButton;

    NSTextField *titleLabel, *authorLabel, *releasedLabel, *statusLabel, *timeLabel;
    NSTextField *infoFormat, *infoAddress, *infoSid, *infoHvsc;
    NSTextView *stil;
    CUMeter *meter, *miniMeter;
    CUSeekSlider *seek, *miniSeek;
    CULiveSlider *volume, *miniVolume;
    NSButton *previousButton, *playButton, *stopButton, *nextButton, *forwardButton, *repeatButton;
    NSPopUpButton *tunePopup, *sidPopup, *clockPopup;
    NSButton *voiceSwitches[3], *filterSwitch, *levelsButton, *miniButton;
    NSView *soundView;              /* voices and filter, in the pop-over */

    CUWindow *mini;
    NSTextField *miniTitle, *miniAuthor, *miniTime, *miniTune;
    NSButton *miniPlay;

    NSMutableArray *playlist;       /* CUTrack */
    NSArray *folder;                /* CUTrack, what the HVSC list shows */
    NSString *folderPath;
    NSArray *queue;                 /* what is played one after the other: playlist or a folder */
    CUTrack *current;
    CUTrack *described;             /* the information on the right is about this */
    int describedTune;
    int repeat;
    cu_vsid_t state;
    int shownSeconds, shownState, ticks;
    int shownSource;                /* list that is shown, SOURCE_... */
    NSPoint places[2];
    NSIndexSet *selections[2];
    CUHvsc *hvsc;
    NSString *message;
    NSTimeInterval messageEnd;
    NSTimeInterval volumeMoved;     /* 0: saved */
}

/* ---- building the window ---- */

- (NSTextField *)label:(NSString *)text font:(NSFont *)font frame:(NSRect)frame mask:(NSUInteger)mask to:(NSView *)parent
{
    NSTextField *label = CULabel(text, font);

    [label setFrame:frame];
    [label setAutoresizingMask:mask];
    [[label cell] setLineBreakMode:NSLineBreakByTruncatingTail];
    [parent addSubview:label];
    return label;
}

/* the middle of what is seen of a control: the frames of buttons, menus and sliders have different margins */
static void centre(CGFloat y, NSArray *views)
{
    for (NSView *each in views) {
        NSRect frame = [each frame];

        frame.origin.y += y - NSMidY([each alignmentRectForFrame:frame]);
        [each setFrame:frame];
    }
}

/* flat, like the buttons of a music player */
- (NSButton *)icon:(NSString *)symbol letter:(NSString *)letter tip:(NSString *)tip action:(SEL)action
             frame:(NSRect)frame mask:(NSUInteger)mask to:(NSView *)parent
{
    NSButton *button = [[NSButton alloc] initWithFrame:frame];

    [button setButtonType:NSButtonTypeMomentaryPushIn];
    [button setBordered:NO];
    [button setToolTip:tip];
    [button setTarget:self];
    [button setAction:action];
    [button setRefusesFirstResponder:YES];
    [button setAutoresizingMask:mask];
    [self set:button symbol:symbol letter:letter size:NSHeight(frame) > 30 ? 20 : 15];
    [parent addSubview:button];
    return button;
}

- (void)set:(NSButton *)button symbol:(NSString *)symbol letter:(NSString *)letter size:(CGFloat)size
{
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:[button toolTip]];

    image = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:0]];
    [button setTitle:image != nil ? @"" : letter];
    [button setImage:image];
    [button setImagePosition:image != nil ? NSImageOnly : NSNoImage];
}

- (NSButton *)push:(NSString *)title action:(SEL)action frame:(NSRect)frame mask:(NSUInteger)mask to:(NSView *)parent
{
    NSButton *button = [[NSButton alloc] initWithFrame:frame];

    [button setButtonType:NSButtonTypeMomentaryPushIn];
    [button setBezelStyle:NSBezelStyleRounded];
    [button setTitle:title];
    [button setTarget:self];
    [button setAction:action];
    [button setRefusesFirstResponder:YES];
    [button setAutoresizingMask:mask];
    [parent addSubview:button];
    return button;
}

- (NSButton *)check:(NSString *)title action:(SEL)action frame:(NSRect)frame mask:(NSUInteger)mask to:(NSView *)parent
{
    NSButton *button = [[NSButton alloc] initWithFrame:frame];

    [button setButtonType:NSButtonTypeSwitch];
    [button setTitle:title];
    [button setFont:[NSFont systemFontOfSize:12]];
    [button setState:NSControlStateValueOn];
    [button setTarget:self];
    [button setAction:action];
    [button setRefusesFirstResponder:YES];
    [button setAutoresizingMask:mask];
    [parent addSubview:button];
    return button;
}

- (NSPopUpButton *)popup:(NSArray *)titles action:(SEL)action frame:(NSRect)frame mask:(NSUInteger)mask
{
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:frame pullsDown:NO];

    for (NSString *title in titles) {
        [popup addItemWithTitle:title];
    }
    [popup setFont:[NSFont systemFontOfSize:12]];
    [popup setTarget:self];
    [popup setAction:action];
    [popup setRefusesFirstResponder:YES];
    [popup setAutoresizingMask:mask];
    [view addSubview:popup];
    return popup;
}

- (void)buildList
{
    const CGFloat width = 288, height = NSHeight([view bounds]);
    const NSUInteger low = NSViewMaxXMargin | NSViewMinYMargin, high = NSViewMaxXMargin | NSViewMaxYMargin;
    NSTableColumn *column;

    source = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(12, 14, width, 26)];
    [source setSegmentCount:2];
    [source setLabel:@"Playlist" forSegment:SOURCE_PLAYLIST];
    [source setLabel:@"HVSC" forSegment:SOURCE_HVSC];
    [source setWidth:width / 2 - 4 forSegment:0];
    [source setWidth:width / 2 - 4 forSegment:1];
    [source setSelectedSegment:SOURCE_PLAYLIST];
    [source setTarget:self];
    [source setAction:@selector(sourceChanged:)];
    [source setAutoresizingMask:high];
    [view addSubview:source];

    folderPopup = [self popup:[NSArray array] action:@selector(folderPicked:) frame:NSMakeRect(12, 44, width, 26) mask:high];

    table = [[CUPlayerTable alloc] initWithFrame:NSMakeRect(0, 0, width - 20, 300)];
    [table setPlayer:self];
    column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    [column setWidth:width - 76];
    [column setEditable:NO];
    [table addTableColumn:column];
    column = [[NSTableColumn alloc] initWithIdentifier:@"time"];
    [column setWidth:44];
    [column setEditable:NO];
    [table addTableColumn:column];
    [table setColumnAutoresizingStyle:NSTableViewFirstColumnOnlyAutoresizingStyle];
    [table setHeaderView:nil];
    [table setAllowsMultipleSelection:YES];
    CUPlainTable(table);
    [table setRowHeight:20];
    [table setDataSource:self];
    [table setDelegate:self];
    [table setTarget:self];
    [table setDoubleAction:@selector(rowOpened:)];
    [table registerForDraggedTypes:[NSArray arrayWithObject:ROWS_TYPE]];
    tableScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(12, 48, width, height - 48 - 74)];
    [tableScroll setHasVerticalScroller:YES];
    [tableScroll setBorderType:NSBezelBorder];
    [tableScroll setDocumentView:table];
    [tableScroll setAutoresizingMask:NSViewMaxXMargin | NSViewHeightSizable];
    [view addSubview:tableScroll];

    addButton = [self push:@"Add\u2026" action:@selector(addFiles:) frame:NSMakeRect(7, height - 68, 76, 28) mask:low to:view];
    removeButton = [self push:@"Remove" action:@selector(removeSelected:) frame:NSMakeRect(79, height - 68, 84, 28) mask:low to:view];
    openButton = [self push:@"Open\u2026" action:@selector(openPlaylist:) frame:NSMakeRect(159, height - 68, 76, 28) mask:low to:view];
    saveButton = [self push:@"Save\u2026" action:@selector(savePlaylist:) frame:NSMakeRect(231, height - 68, 74, 28) mask:low to:view];
    [addButton setToolTip:@"Add SID files or folders. They can also be dropped on the window"];
    [openButton setToolTip:@"Open a playlist (m3u)"];
    [saveButton setToolTip:@"Save the playlist (m3u)"];

    addFromHvsc = [self push:@"Add to Playlist" action:@selector(addFromFolder:) frame:NSMakeRect(7, height - 68, 140, 28) mask:low to:view];
    [addFromHvsc setToolTip:@"Add the selected files or folders"];
    collection = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(180, height - 67, 120, 26) pullsDown:YES];
    [collection setAutoresizingMask:low];
    [collection setRefusesFirstResponder:YES];
    [collection setTarget:self];
    [[collection menu] setAutoenablesItems:NO];
    [view addSubview:collection];

    progress = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(14, height - 30, width - 34, 16)];
    [progress setStyle:NSProgressIndicatorBarStyle];
    [progress setMinValue:0];
    [progress setMaxValue:1];
    [progress setAutoresizingMask:low];
    [progress setHidden:YES];
    [view addSubview:progress];
    cancelButton = [self icon:@"xmark.circle.fill" letter:@"\u2715" tip:@"Cancel the download" action:@selector(cancelDownload:)
                        frame:NSMakeRect(width - 12, height - 34, 24, 24) mask:low to:view];
    [cancelButton setHidden:YES];

    /* instead of the list while there is no collection */
    welcome = [[CUPlayerView alloc] initWithFrame:NSMakeRect(12, 48, width, 260)];
    [welcome setAutoresizingMask:high];
    {
        NSTextField *text = [self label:@"The High Voltage SID Collection has more than 60,000 tunes, with their lengths and comments."
                                   font:[NSFont systemFontOfSize:13] frame:NSMakeRect(14, 50, width - 28, 56) mask:0 to:welcome];

        [[text cell] setLineBreakMode:NSLineBreakByWordWrapping];
        [text setAlignment:NSTextAlignmentCenter];
        [self push:@"Download HVSC\u2026" action:@selector(downloadHvsc:) frame:NSMakeRect(44, 120, 200, 28) mask:0 to:welcome];
        [self push:@"Choose Its Folder\u2026" action:@selector(chooseHvsc:) frame:NSMakeRect(44, 152, 200, 28) mask:0 to:welcome];
        [self push:@"Install a Downloaded File\u2026" action:@selector(installHvsc:) frame:NSMakeRect(44, 184, 200, 28) mask:0 to:welcome];
    }
    [view addSubview:welcome];
}

- (NSTextField *)info:(NSString *)name y:(CGFloat)y left:(CGFloat)left width:(CGFloat)width
{
    NSTextField *label = [self label:name font:[NSFont systemFontOfSize:12] frame:NSMakeRect(left, y, 74, 16)
                                mask:NSViewMaxXMargin | NSViewMaxYMargin to:view];

    [label setTextColor:[NSColor secondaryLabelColor]];
    return [self label:@"" font:[NSFont systemFontOfSize:12] frame:NSMakeRect(left + 76, y, width - 76, 16)
                  mask:NSViewWidthSizable | NSViewMaxYMargin to:view];
}

- (void)buildPlayer
{
    const CGFloat left = 316, height = NSHeight([view bounds]), width = NSWidth([view bounds]) - left - 16;
    const NSUInteger low = NSViewMaxXMargin | NSViewMinYMargin, right = NSViewMinXMargin | NSViewMinYMargin;
    const NSUInteger wide = NSViewWidthSizable | NSViewMaxYMargin, wideLow = NSViewWidthSizable | NSViewMinYMargin;
    NSScrollView *scroll;
    CGFloat x, y;
    int i;

    titleLabel = [self label:@"" font:[NSFont boldSystemFontOfSize:18] frame:NSMakeRect(left, 14, width, 24) mask:wide to:view];
    authorLabel = [self label:@"" font:[NSFont systemFontOfSize:14] frame:NSMakeRect(left, 40, width, 19) mask:wide to:view];
    releasedLabel = [self label:@"" font:[NSFont systemFontOfSize:12] frame:NSMakeRect(left, 61, width, 16) mask:wide to:view];
    [releasedLabel setTextColor:[NSColor secondaryLabelColor]];
    infoFormat = [self info:@"Format" y:90 left:left width:width];
    infoAddress = [self info:@"Addresses" y:108 left:left width:width];
    infoSid = [self info:@"SID" y:126 left:left width:width];
    infoHvsc = [self info:@"HVSC" y:144 left:left width:width];

    scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(left, 170, width, height - 170 - 284)];
    stil = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, width - 20, 100)];
    [scroll setHasVerticalScroller:YES];
    [scroll setBorderType:NSBezelBorder];
    [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [stil setEditable:NO];
    [stil setRichText:NO];
    [stil setFont:[NSFont systemFontOfSize:12]];
    [stil setTextContainerInset:NSMakeSize(4, 6)];
    [stil setAutoresizingMask:NSViewWidthSizable];
    [stil setVerticallyResizable:YES];
    [stil setMaxSize:NSMakeSize(10000, 1000000)];
    [stil unregisterDraggedTypes];
    [scroll setDocumentView:stil];
    [view addSubview:scroll];

    y = height - 274;
    meter = [[CUMeter alloc] initWithFrame:NSMakeRect(left, y, width, 130)];
    [meter setAutoresizingMask:wideLow];
    [view addSubview:meter];

    y = height - 134;
    seek = [[CUSeekSlider alloc] initWithFrame:NSMakeRect(left, y, width - 104, 20)];
    [seek setMinValue:0];
    [seek setEnabled:NO];
    [seek setTarget:self];
    [seek setAction:@selector(seekMoved:)];
    [seek setAutoresizingMask:wideLow];
    [view addSubview:seek];
    timeLabel = [self label:@"0:00" font:[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular]
                      frame:NSMakeRect(left + width - 98, y + 2, 98, 16) mask:right to:view];
    [timeLabel setAlignment:NSTextAlignmentRight];

    centre(height - 124, [NSArray arrayWithObjects:seek, timeLabel, nil]);

    y = height - 106;
    x = left - 4;
    previousButton = [self icon:@"backward.end.fill" letter:@"|\u25c0" tip:@"Previous" action:@selector(previous:)
                          frame:NSMakeRect(x, y, 32, 28) mask:low to:view];
    playButton = [self icon:@"play.fill" letter:@"\u25b6" tip:@"Play" action:@selector(playPause:)
                      frame:NSMakeRect(x + 34, y, 40, 36) mask:low to:view];
    stopButton = [self icon:@"stop.fill" letter:@"\u25a0" tip:@"Stop" action:@selector(stop:)
                      frame:NSMakeRect(x + 76, y, 32, 28) mask:low to:view];
    nextButton = [self icon:@"forward.end.fill" letter:@"\u25b6|" tip:@"Next" action:@selector(next:)
                      frame:NSMakeRect(x + 110, y, 32, 28) mask:low to:view];
    forwardButton = [self icon:@"forward.fill" letter:@"\u25b6\u25b6" tip:@"Fast forward" action:@selector(forward:)
                         frame:NSMakeRect(x + 148, y, 32, 28) mask:low to:view];
    repeatButton = [self icon:@"repeat" letter:@"\u21ba" tip:@"Repeat: off" action:@selector(repeatChanged:)
                        frame:NSMakeRect(x + 186, y, 32, 28) mask:low to:view];
    tunePopup = [self popup:[NSArray array] action:@selector(tunePicked:) frame:NSMakeRect(x + 228, y, 122, 26) mask:low];
    x = left + width;
    miniButton = [self icon:@"pip.enter" letter:@"Mini" tip:@"Mini player, stays in front of other windows" action:@selector(showMini:)
                      frame:NSMakeRect(x - 30, y, 34, 28) mask:right to:view];
    volume = [[CULiveSlider alloc] initWithFrame:NSMakeRect(x - 144, y, 104, 20)];
    [volume setMaxValue:100];
    [volume setToolTip:@"Volume"];
    [volume setTarget:self];
    [volume setAction:@selector(volumeMoved:)];
    [volume setAutoresizingMask:right];
    [view addSubview:volume];
    centre(height - 90, [NSArray arrayWithObjects:previousButton, playButton, stopButton, nextButton, forwardButton, repeatButton,
                         tunePopup, volume, miniButton, nil]);

    y = height - 68;
    sidPopup = [[CUSidPopup alloc] initWithFrame:NSMakeRect(left - 2, y, 226, 26) pullsDown:NO];
    [sidPopup addItemWithTitle:@"SID"];
    [sidPopup setFont:[NSFont systemFontOfSize:12]];
    [sidPopup setRefusesFirstResponder:YES];
    [sidPopup setAutoresizingMask:low];
    [sidPopup setToolTip:@"SID chip, emulation and settings"];
    [view addSubview:sidPopup];
    clockPopup = [self popup:[NSArray arrayWithObjects:@"PAL", @"NTSC", nil] action:@selector(clockPicked:)
                       frame:NSMakeRect(left + 228, y, 82, 26) mask:low];
    levelsButton = [self icon:@"slider.horizontal.3" letter:@"\u2026" tip:@"Voices, filter and volume" action:@selector(showLevels:)
                        frame:NSMakeRect(left + width - 30, y, 34, 26) mask:right to:view];
    /* the same line as the buttons below the list */
    centre(height - 54, [NSArray arrayWithObjects:sidPopup, clockPopup, levelsButton, addButton, removeButton, openButton, saveButton,
                         addFromHvsc, collection, nil]);

    /* in the pop-over */
    soundView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 330, 58)];
    [[self label:@"Voices" font:[NSFont systemFontOfSize:12] frame:NSMakeRect(14, 32, 100, 17) mask:0 to:soundView]
        setToolTip:@"Which of the three voices are heard"];
    for (i = 0; i < 3; i++) {
        voiceSwitches[i] = [self check:[NSString stringWithFormat:@"%d", i + 1] action:@selector(voiceSwitched:)
                                 frame:NSMakeRect(122 + i * 50, 31, 46, 18) mask:0 to:soundView];
    }
    filterSwitch = [self check:@"SID filter" action:@selector(filterSwitched:) frame:NSMakeRect(122, 7, 180, 18) mask:0 to:soundView];

    statusLabel = [self label:@"" font:[NSFont systemFontOfSize:11] frame:NSMakeRect(left, height - 26, width, 15) mask:wideLow to:view];
    [statusLabel setTextColor:[NSColor secondaryLabelColor]];
}

- (void)buildMini
{
    CUPlayerView *content = [[CUPlayerView alloc] initWithFrame:NSMakeRect(0, 0, 460, 104)];
    const NSUInteger fixed = NSViewMaxXMargin | NSViewMaxYMargin;

    [content setPlayer:self];
    mini = [[CUWindow alloc] initWithContentRect:[content frame]
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    [mini setReleasedWhenClosed:NO];
    [mini setTitle:@"VSID"];
    [mini setLevel:NSFloatingWindowLevel];
    [mini setHidesOnDeactivate:NO];
    [mini setDelegate:self];
    [mini setCollectionBehavior:NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary];

    miniMeter = [[CUMeter alloc] initWithFrame:NSMakeRect(10, 9, 86, 86)];
    miniMeter->compact = YES;
    [content addSubview:miniMeter];
    miniTitle = [self label:@"" font:[NSFont boldSystemFontOfSize:14] frame:NSMakeRect(108, 8, 308, 19) mask:fixed to:content];
    miniAuthor = [self label:@"" font:[NSFont systemFontOfSize:12] frame:NSMakeRect(108, 28, 308, 16) mask:fixed to:content];
    [miniAuthor setTextColor:[NSColor secondaryLabelColor]];
    [self icon:@"arrow.up.left.and.arrow.down.right" letter:@"\u2922" tip:@"Full player" action:@selector(hideMini:)
         frame:NSMakeRect(424, 6, 28, 26) mask:fixed to:content];

    miniSeek = [[CUSeekSlider alloc] initWithFrame:NSMakeRect(106, 46, 252, 20)];
    [miniSeek setTarget:self];
    [miniSeek setAction:@selector(seekMoved:)];
    [content addSubview:miniSeek];
    miniTime = [self label:@"" font:[NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular]
                     frame:NSMakeRect(360, 49, 90, 15) mask:fixed to:content];
    [miniTime setAlignment:NSTextAlignmentRight];

    [self icon:@"backward.end.fill" letter:@"|\u25c0" tip:@"Previous" action:@selector(previous:)
         frame:NSMakeRect(104, 70, 30, 26) mask:fixed to:content];
    miniPlay = [self icon:@"play.fill" letter:@"\u25b6" tip:@"Play" action:@selector(playPause:)
                    frame:NSMakeRect(136, 70, 30, 26) mask:fixed to:content];
    [self icon:@"forward.end.fill" letter:@"\u25b6|" tip:@"Next" action:@selector(next:)
         frame:NSMakeRect(168, 70, 30, 26) mask:fixed to:content];
    miniTune = [self label:@"" font:[NSFont systemFontOfSize:12] frame:NSMakeRect(208, 75, 110, 16) mask:fixed to:content];
    [miniTune setTextColor:[NSColor secondaryLabelColor]];
    miniVolume = [[CULiveSlider alloc] initWithFrame:NSMakeRect(340, 73, 110, 20)];
    [miniVolume setMaxValue:100];
    [miniVolume setToolTip:@"Volume"];
    [miniVolume setTarget:self];
    [miniVolume setAction:@selector(volumeMoved:)];
    [content addSubview:miniVolume];

    [mini setContentView:content];
    if (![mini setFrameUsingName:@"VSIDMini"]) {
        [mini center];
    }
    [mini setFrameAutosaveName:@"VSIDMini"];
}

- (id)init
{
    if ((self = [super init]) != nil) {
        NSRect rect = NSMakeRect(0, 0, 900, 620);

        playlist = [NSMutableArray array];
        folder = [NSArray array];
        queue = playlist;
        repeat = (int)[[NSUserDefaults standardUserDefaults] integerForKey:@"VSIDRepeat"];
        shownState = shownSeconds = -1;
        window = [[CUWindow alloc] initWithContentRect:rect
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                      | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        [window setReleasedWhenClosed:NO];
        [window setTitle:@"VSID"];
        [window setDelegate:self];
        [window setMinSize:NSMakeSize(820, 560)];
        view = [[CUPlayerView alloc] initWithFrame:rect];
        [view setPlayer:self];
        [self buildList];
        [self buildPlayer];
        [self buildMini];
        [(CUPlayerView *)welcome setPlayer:self];
        [window setContentView:view];
        if (![window setFrameUsingName:@"VSIDPlayer"]) {
            [window center];
        }
        [window setFrameAutosaveName:@"VSIDPlayer"];

        hvsc = [[CUHvsc alloc] initWithOwner:self];
        for (NSString *path in [[NSUserDefaults standardUserDefaults] arrayForKey:@"VSIDPlaylist"]) {
            CUTrack *track = [path isKindOfClass:[NSString class]] ? [CUTrack trackWithPath:path] : nil;

            if (track != nil) {
                [playlist addObject:track];
            }
        }
        [self showRepeat];
        [self collectionChanged];
        [self describe:nil tune:0];
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:table];
        /* it goes on while a menu is open */
        [[NSRunLoop currentRunLoop] addTimer:[NSTimer timerWithTimeInterval:TICK target:self selector:@selector(tick:)
                                                                  userInfo:nil repeats:YES] forMode:NSRunLoopCommonModes];
    }
    return self;
}

/* ---- what is shown ---- */

- (void)say:(NSString *)text
{
    message = text;
    messageEnd = [NSDate timeIntervalSinceReferenceDate] + 5;
    [statusLabel setStringValue:text];
}

- (void)describe:(CUTrack *)track tune:(int)tune
{
    char *text;

    if (track != described || track == nil) {
        int i;

        described = track;
        [titleLabel setStringValue:track != nil ? [track title] : @"VSID"];
        [authorLabel setStringValue:track != nil ? [track author] : @"Drop SID files here, or choose some from HVSC"];
        [releasedLabel setStringValue:track != nil ? [track released] : @""];
        [miniTitle setStringValue:[titleLabel stringValue]];
        [miniAuthor setStringValue:track != nil ? [track author] : @""];
        [tunePopup removeAllItems];
        for (i = 1; track != nil && i <= track->songs; i++) {
            [tunePopup addItemWithTitle:[NSString stringWithFormat:@"Tune %d of %d", i, track->songs]];
        }
        [tunePopup setEnabled:track != nil && track->songs > 1];
        if (track == nil) {
            [infoFormat setStringValue:@""];
            [infoAddress setStringValue:@""];
            [infoSid setStringValue:@""];
        } else if (track->version == 0) {
            [infoFormat setStringValue:@"Compute\u2019s Sidplayer"];
            [infoAddress setStringValue:@"\u2013"];
            [infoSid setStringValue:@"\u2013"];
        } else {
            static NSString * const clocks[] = { nil, @"PAL", @"NTSC", @"PAL or NTSC" };
            static NSString * const models[] = { nil, @"6581", @"8580", @"6581 or 8580" };
            NSMutableArray *parts = [NSMutableArray array];

            [infoFormat setStringValue:[NSString stringWithFormat:@"%@ version %d", track->rsid ? @"RSID" : @"PSID", track->version]];
            [infoAddress setStringValue:[NSString stringWithFormat:@"$%04X\u2013$%04X, init $%04X, play $%04X",
                track->load, (track->load + track->bytes - 1) & 0xffff, track->init != 0 ? track->init : track->load, track->play]];
            if (track->sids > 1) {
                [parts addObject:[NSString stringWithFormat:@"%d chips", track->sids]];
            }
            if (models[track->model] != nil) {
                [parts addObject:models[track->model]];
            }
            if (clocks[track->clock] != nil) {
                [parts addObject:clocks[track->clock]];
            }
            [infoSid setStringValue:[parts count] > 0 ? [parts componentsJoinedByString:@", "] : @"Not specified"];
        }
        [track search];
        [infoHvsc setStringValue:track == nil ? @"" : ![hvsc available] ? @"Not installed"
            : [track hvscPath] != nil ? [track hvscPath] : @"This file is not in the collection"];
        [infoHvsc setToolTip:[infoHvsc stringValue]];
    }
    describedTune = tune;
    if (tune >= 1 && tune <= [tunePopup numberOfItems]) {
        [tunePopup selectItemAtIndex:tune - 1];
    }
    [miniTune setStringValue:track != nil && track->songs > 1 ? [NSString stringWithFormat:@"Tune %d of %d", tune, track->songs] : @""];
    text = [track hvscPath] != nil ? cu_hvsc_stil([[track hvscPath] cStringUsingEncoding:NSISOLatin1StringEncoding], tune) : NULL;
    [stil setString:text != NULL ? tidyStil([[NSString alloc] initWithBytes:text length:strlen(text)
                                                                   encoding:NSISOLatin1StringEncoding]) : @""];
    [stil scrollRangeToVisible:NSMakeRange(0, 0)];
    free(text);
}

- (void)showTime:(int)seconds of:(int)length
{
    NSString *text = length > 0 ? [NSString stringWithFormat:@"%@ / %@", timeText(seconds), timeText((length + 500) / 1000)] : timeText(seconds);

    [timeLabel setStringValue:text];
    [miniTime setStringValue:text];
}

- (void)showState
{
    static NSString * const names[] = { @"", @"Playing", @"Paused", @"Fast forward", @"Seeking\u2026" };
    BOOL running = state.state == CU_VSID_PLAYING || state.state == CU_VSID_FORWARD || state.state == CU_VSID_SEEKING;

    for (NSButton *button in [NSArray arrayWithObjects:playButton, miniPlay, nil]) {
        [button setToolTip:running ? @"Pause" : @"Play"];
        [self set:button symbol:running ? @"pause.fill" : @"play.fill" letter:running ? @"||" : @"\u25b6"
             size:button == playButton ? 20 : 15];
    }
    [stopButton setEnabled:state.state != CU_VSID_STOPPED];
    [forwardButton setEnabled:state.state != CU_VSID_STOPPED];
    [forwardButton setContentTintColor:state.state == CU_VSID_FORWARD ? [NSColor controlAccentColor] : nil];
    [seek setEnabled:state.state != CU_VSID_STOPPED];
    [miniSeek setEnabled:state.state != CU_VSID_STOPPED];
    if (message == nil) {
        [statusLabel setStringValue:names[state.state]];
    }
}

- (void)showOptions
{
    int sound = cu_vsid_option("SoundVolume"), clock = cu_vsid_option("MachineVideoStandard");
    int filter = cu_vsid_option("SidFilters") ? NSControlStateValueOn : NSControlStateValueOff;
    NSString *sid = CUSidName();

    /* only what has changed, everything else would be drawn again */
    clock = clock == 2 || clock == 3;
    if (![sid isEqualToString:[[sidPopup itemAtIndex:0] title]]) {
        [[sidPopup itemAtIndex:0] setTitle:sid];
        [sidPopup synchronizeTitleAndSelectedItem];
    }
    if ([clockPopup indexOfSelectedItem] != clock) {
        [clockPopup selectItemAtIndex:clock];
    }
    if ([filterSwitch state] != filter) {
        [filterSwitch setState:filter];
    }
    if ([volume intValue] != sound) {
        [volume setIntValue:sound];
        [miniVolume setIntValue:sound];
    }
}

/* not hidden by other windows */
- (BOOL)isSeen:(NSWindow *)which
{
    return [which isVisible] && ([which occlusionState] & NSWindowOcclusionStateVisible) != 0;
}

- (void)tick:(NSTimer *)unused
{
    int length, seconds, began = state.started;

    cu_vsid_get(&state);
    if (state.path[0] != 0 && (current == nil || strcmp([[current path] fileSystemRepresentation], state.path) != 0)) {
        /* loaded in another way: menu, command line, application icon */
        CUTrack *track = [CUTrack trackWithPath:[[NSFileManager defaultManager]
            stringWithFileSystemRepresentation:state.path length:strlen(state.path)]];

        if (track != nil) {
            [playlist addObject:track];
            [self playlistChanged];
            [self setCurrent:track in:playlist];
        }
    }
    if (current != nil && state.state != CU_VSID_STOPPED && !state.starting
        && (began != state.started || described != current || describedTune != state.tune)) {
        [self describe:current tune:state.tune];
        shownSeconds = -1;
    }
    if (state.state != shownState) {
        shownState = state.state;
        [self showState];
        [table reloadData];
    }
    if (ticks++ % 8 == 0) {
        [self showOptions];
        [hvsc poll];
        if (volumeMoved > 0 && [NSDate timeIntervalSinceReferenceDate] > volumeMoved + 1) {
            /* this saves the settings, not at each step of the slider */
            volumeMoved = 0;
            cu_settings_changed(1);
        }
        if (message != nil && [NSDate timeIntervalSinceReferenceDate] > messageEnd && ![hvsc busy]) {
            message = nil;
            [self showState];
        }
    }
    if ([self isSeen:window]) {
        [meter update:state.state != CU_VSID_STOPPED && state.state != CU_VSID_PAUSED];
    }
    if ([self isSeen:mini]) {
        [miniMeter update:state.state != CU_VSID_STOPPED && state.state != CU_VSID_PAUSED];
    }

    length = current != nil && state.state != CU_VSID_STOPPED ? [current lengthOf:state.tune] : 0;
    seconds = state.time / 10;
    if (seconds != shownSeconds && !seek->held && !miniSeek->held) {
        double end = length > 0 ? (length + 500) / 1000 : MAX(300, (seconds / 60 + 2) * 60);

        shownSeconds = seconds;
        [self showTime:seconds of:length];
        [seek setMaxValue:end];
        [seek setDoubleValue:seconds];
        [miniSeek setMaxValue:end];
        [miniSeek setDoubleValue:seconds];
    }
    if (length > 0 && !state.starting && state.time * 100 >= length && !seek->held && !miniSeek->held
        && (state.state == CU_VSID_PLAYING || state.state == CU_VSID_FORWARD)) {
        [self ended];
    }
}

/* ---- playing ---- */

- (void)setCurrent:(CUTrack *)track in:(NSArray *)list
{
    current = track;
    queue = list;
    [table reloadData];
}

- (void)play:(CUTrack *)track in:(NSArray *)list
{
    if (track == nil || track->isDir) {
        return;
    }
    if (!cu_vsid_load([[track path] fileSystemRepresentation])) {
        [self say:[NSString stringWithFormat:@"\u201c%@\u201d can\u2019t be played", [[track path] lastPathComponent]]];
        return;
    }
    [self setCurrent:track in:list];
    [self describe:track tune:track->startSong];
    shownSeconds = -1;
}

/* the next or previous file, nil: none */
- (CUTrack *)trackBeside:(int)direction
{
    NSUInteger i = current != nil ? [queue indexOfObjectIdenticalTo:current] : NSNotFound;
    NSInteger n = i == NSNotFound ? (direction > 0 ? -1 : (NSInteger)[queue count]) : (NSInteger)i;

    for (n += direction; n >= 0 && n < (NSInteger)[queue count]; n += direction) {
        CUTrack *track = [queue objectAtIndex:(NSUInteger)n];

        if (!track->isDir) {
            return track;
        }
    }
    if (repeat == REPEAT_ALL && [queue count] > 0) {
        for (CUTrack *track in direction > 0 ? queue : (NSArray *)[[queue reverseObjectEnumerator] allObjects]) {
            if (!track->isDir) {
                return track;
            }
        }
    }
    return nil;
}

- (void)ended
{
    CUTrack *track;

    if (repeat == REPEAT_ONE) {
        cu_vsid_play(state.tune);
    } else if (state.tune < state.tunes) {
        cu_vsid_play(state.tune + 1);
    } else if ((track = [self trackBeside:1]) != nil) {
        [self play:track in:queue];
    } else {
        cu_vsid_stop();
    }
}

- (void)next:(id)sender
{
    CUTrack *track;

    if (state.state != CU_VSID_STOPPED && state.tune < state.tunes) {
        cu_vsid_play(state.tune + 1);
    } else if ((track = [self trackBeside:1]) != nil) {
        [self play:track in:queue];
    }
}

- (void)previous:(id)sender
{
    CUTrack *track;

    if (state.state != CU_VSID_STOPPED && (state.time > 30 || (state.tune <= 1 && [self trackBeside:-1] == nil))) {
        cu_vsid_play(state.tune);       /* from the beginning */
    } else if (state.state != CU_VSID_STOPPED && state.tune > 1) {
        cu_vsid_play(state.tune - 1);
    } else if ((track = [self trackBeside:-1]) != nil) {
        [self play:track in:queue];
    }
}

- (void)playPause:(id)sender
{
    CUTrack *track = [self selected];

    if (state.state == CU_VSID_FORWARD || state.state == CU_VSID_SEEKING) {
        cu_vsid_forward(0);
    } else if (state.state != CU_VSID_STOPPED) {
        cu_vsid_pause();
    } else if (track != nil && !track->isDir && track != current) {
        [self play:track in:[self shownList]];
    } else if (current != nil) {
        cu_vsid_play(state.tune > 0 ? state.tune : current->startSong);
    } else {
        queue = [self shownList];
        [self play:[self trackBeside:1] in:queue];
    }
}

- (void)stop:(id)sender
{
    cu_vsid_stop();
    shownSeconds = -1;
}

- (void)forward:(id)sender
{
    cu_vsid_forward(state.state != CU_VSID_FORWARD);
}

- (void)showRepeat
{
    static NSString * const tips[] = { @"Repeat: off", @"Repeat: all", @"Repeat: this tune" };

    [repeatButton setToolTip:tips[repeat]];
    [self set:repeatButton symbol:repeat == REPEAT_ONE ? @"repeat.1" : @"repeat"
       letter:repeat == REPEAT_ONE ? @"\u21ba1" : repeat == REPEAT_ALL ? @"\u21baA" : @"\u21ba" size:15];
    [repeatButton setContentTintColor:repeat != REPEAT_OFF ? [NSColor controlAccentColor] : nil];
}

- (void)repeatChanged:(id)sender
{
    repeat = (repeat + 1) % 3;
    [[NSUserDefaults standardUserDefaults] setInteger:repeat forKey:@"VSIDRepeat"];
    [self showRepeat];
    [self say:[repeatButton toolTip]];
}

- (void)tunePicked:(NSPopUpButton *)sender
{
    if (described != current && described != nil) {
        [self play:described in:[self shownList]];
    }
    cu_vsid_play((int)[sender indexOfSelectedItem] + 1);
}

- (void)seekMoved:(CUSeekSlider *)sender
{
    if (sender->held) {
        [self showTime:[sender intValue] of:[current lengthOf:state.tune]];
    }
}

- (void)seekEnded:(NSSlider *)slider
{
    cu_vsid_seek([slider intValue]);
    shownSeconds = -1;
}

/* ---- sound ---- */

- (void)volumeMoved:(NSSlider *)sender
{
    cu_slide("SoundVolume", [sender intValue]);
    volumeMoved = [NSDate timeIntervalSinceReferenceDate];
    [volume setIntValue:[sender intValue]];
    [miniVolume setIntValue:[sender intValue]];
}

- (void)clockPicked:(NSPopUpButton *)sender
{
    cu_vsid_set_option("MachineVideoStandard", (int)[sender indexOfSelectedItem] + 1);
}

- (void)voiceSwitched:(id)sender
{
    int i, bits = 0;

    for (i = 0; i < 3; i++) {
        bits |= [voiceSwitches[i] state] == NSControlStateValueOn ? 0 : 1 << i;
    }
    cu_vsid_mute(bits);
}

- (void)filterSwitched:(NSButton *)sender
{
    cu_vsid_set_option("SidFilters", [sender state] == NSControlStateValueOn);
}

- (void)showLevels:(NSButton *)sender
{
    CULevelsTop = soundView;
    CUShowLevels(sender, CU_LEVELS_SOUND);
}

/* ---- the list ---- */

- (NSArray *)shownList
{
    return [source selectedSegment] == SOURCE_HVSC ? folder : playlist;
}

- (CUTrack *)selected
{
    NSInteger row = [table selectedRow];
    NSArray *list = [self shownList];

    return row >= 0 && row < (NSInteger)[list count] ? [list objectAtIndex:(NSUInteger)row] : nil;
}

- (void)updateList
{
    BOOL inHvsc = [source selectedSegment] == SOURCE_HVSC, there = [hvsc available];
    NSRect frame = [tableScroll frame];
    CGFloat top = inHvsc ? 76 : 48;

    frame.size.height += NSMinY(frame) - top;
    frame.origin.y = top;
    [tableScroll setFrame:frame];
    [welcome setHidden:!inHvsc || there];
    [tableScroll setHidden:inHvsc && !there];
    [folderPopup setHidden:!inHvsc || !there];
    [addFromHvsc setHidden:!inHvsc || !there];
    [collection setHidden:!inHvsc || !there];
    [addButton setHidden:inHvsc];
    [removeButton setHidden:inHvsc];
    [openButton setHidden:inHvsc];
    [saveButton setHidden:inHvsc];
    [table reloadData];
    [self selectionChanged];
}

- (void)selectionChanged
{
    CUTrack *track = [self selected];

    [removeButton setEnabled:track != nil];
    [saveButton setEnabled:[playlist count] > 0];
    [addFromHvsc setEnabled:track != nil];
    if (state.state == CU_VSID_STOPPED && track != nil && !track->isDir && track != described) {
        [self describe:track tune:track->startSong];
    }
}

/* each of the two lists keeps its place and selection */
- (void)keepPlace
{
    places[shownSource] = [[tableScroll contentView] bounds].origin;
    selections[shownSource] = [table selectedRowIndexes];
}

- (void)restorePlace
{
    NSIndexSet *rows = selections[shownSource];

    if ([rows count] > 0 && [rows lastIndex] < [[self shownList] count]) {
        [table selectRowIndexes:rows byExtendingSelection:NO];
    } else {
        [table deselectAll:nil];
    }
    [[tableScroll contentView] scrollToPoint:places[shownSource]];
    [tableScroll reflectScrolledClipView:[tableScroll contentView]];
}

- (void)sourceChanged:(id)sender
{
    if (shownSource != [source selectedSegment]) {
        [self keepPlace];
        shownSource = (int)[source selectedSegment];
    }
    if ([source selectedSegment] == SOURCE_HVSC && [hvsc available] && folderPath == nil) {
        NSString *last = [[NSUserDefaults standardUserDefaults] stringForKey:@"VSIDFolder"];
        BOOL isDir = NO;

        [self showFolder:[last hasPrefix:[hvsc root]]
            && [[NSFileManager defaultManager] fileExistsAtPath:last isDirectory:&isDir] && isDir ? last : [hvsc root] select:nil];
    }
    [self updateList];
    [self restorePlace];
}

- (void)showFolder:(NSString *)path select:(NSString *)wanted
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *dirs = [NSMutableArray array], *files = [NSMutableArray array];
    NSArray *names = [[fm contentsOfDirectoryAtPath:path error:NULL] sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
    NSString *part;
    NSUInteger row = NSNotFound;

    for (NSString *name in names) {
        NSString *full = [path stringByAppendingPathComponent:name];
        BOOL isDir = NO;

        if ([name hasPrefix:@"."] || ![fm fileExistsAtPath:full isDirectory:&isDir]) {
            continue;
        }
        if (isDir) {
            CUTrack *track = [[CUTrack alloc] init];

            if ([path isEqualToString:[hvsc root]] && [name isEqualToString:@"DOCUMENTS"]) {
                continue;
            }
            track->isDir = YES;
            [track setPath:full];
            [track setTitle:name];
            if ([full isEqualToString:wanted]) {
                row = [dirs count];
            }
            [dirs addObject:track];
        } else if ([[[name pathExtension] lowercaseString] isEqualToString:@"sid"]) {
            CUTrack *track = [CUTrack trackWithPath:full];

            if (track != nil) {
                [files addObject:track];
            }
        }
    }
    [dirs addObjectsFromArray:files];
    folder = dirs;
    folderPath = [path copy];
    [[NSUserDefaults standardUserDefaults] setObject:path forKey:@"VSIDFolder"];

    [folderPopup removeAllItems];
    for (part = path; [part hasPrefix:[hvsc root]]; part = [part stringByDeletingLastPathComponent]) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[part isEqualToString:[hvsc root]] ? @"HVSC" : [part lastPathComponent]
                                                      action:NULL keyEquivalent:@""];

        [item setRepresentedObject:part];
        [[folderPopup menu] addItem:item];
        if ([part isEqualToString:[hvsc root]]) {
            break;
        }
    }
    [folderPopup selectItemAtIndex:0];
    [table deselectAll:nil];
    [self updateList];
    [table scrollRowToVisible:0];
    if (row != NSNotFound) {
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
        [table scrollRowToVisible:(NSInteger)row];
    }
}

- (void)folderPicked:(NSPopUpButton *)sender
{
    NSString *path = [[sender selectedItem] representedObject];
    NSString *below = [sender indexOfSelectedItem] > 0
        ? [[sender itemAtIndex:[sender indexOfSelectedItem] - 1] representedObject] : nil;

    if (path != nil) {
        [self showFolder:path select:below];
    }
}

- (void)activateRow
{
    CUTrack *track = [self selected];

    if (track == nil) {
        return;
    }
    if (track->isDir) {
        [self showFolder:[track path] select:nil];
    } else {
        [self play:track in:[self shownList]];
    }
}

- (void)rowOpened:(id)sender
{
    if ([table clickedRow] >= 0) {
        [self activateRow];
    }
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)unused
{
    return (NSInteger)[[self shownList] count];
}

- (id)tableView:(NSTableView *)unused objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    CUTrack *track = [[self shownList] objectAtIndex:(NSUInteger)row];
    int length, i;

    if ([[column identifier] isEqualToString:@"name"]) {
        return [source selectedSegment] == SOURCE_HVSC ? [track title] : [track lineText];
    }
    if (track->isDir) {
        return @"";
    }
    [track search];
    for (i = length = 0; i < track->count; i++) {
        length += track->lengths[i];
    }
    return length > 0 ? timeText((length + 500) / 1000) : @"";
}

- (NSView *)tableView:(NSTableView *)unused viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    CUTrack *track = [[self shownList] objectAtIndex:(NSUInteger)row];
    BOOL name = [[column identifier] isEqualToString:@"name"];
    BOOL playing = track == current && state.state != CU_VSID_STOPPED;
    NSTableCellView *cell = [table makeViewWithIdentifier:[column identifier] owner:self];

    if (cell == nil) {
        NSTextField *label = CULabel(@"X", [NSFont systemFontOfSize:12]);
        CGFloat x = name ? 22 : 0;

        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
        [label setFrame:NSMakeRect(x, 2, 100 - x, 16)];
        [label setAutoresizingMask:NSViewWidthSizable];
        [[label cell] setLineBreakMode:NSLineBreakByTruncatingTail];
        [label setAlignment:name ? NSTextAlignmentLeft : NSTextAlignmentRight];
        [cell addSubview:label];
        [cell setTextField:label];
        if (name) {
            NSImageView *image = [[NSImageView alloc] initWithFrame:NSMakeRect(2, 2, 16, 16)];

            [cell addSubview:image];
            [cell setImageView:image];
        } else {
            [label setTextColor:[NSColor secondaryLabelColor]];
        }
        [cell setIdentifier:[column identifier]];
    }
    [[cell textField] setStringValue:[self tableView:table objectValueForTableColumn:column row:row]];
    if (name) {
        [[cell textField] setFont:playing ? [NSFont boldSystemFontOfSize:12] : [NSFont systemFontOfSize:12]];
        [[cell textField] setToolTip:track->isDir ? nil : [[track path] lastPathComponent]];
        [[cell imageView] setImage:[NSImage imageWithSystemSymbolName:track->isDir ? @"folder" : playing ? @"speaker.wave.2.fill" : @"music.note"
                                             accessibilityDescription:nil]];
    }
    return cell;
}

- (NSString *)tableView:(NSTableView *)unused typeSelectStringForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    return [[column identifier] isEqualToString:@"name"] ? [(CUTrack *)[[self shownList] objectAtIndex:(NSUInteger)row] title] : nil;
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
    [self selectionChanged];
}

/* the order of the playlist is changed by dragging */
- (BOOL)tableView:(NSTableView *)unused writeRowsWithIndexes:(NSIndexSet *)indexes toPasteboard:(NSPasteboard *)board
{
    NSMutableArray *numbers = [NSMutableArray array];
    NSUInteger i;

    if ([source selectedSegment] != SOURCE_PLAYLIST) {
        return NO;
    }
    for (i = [indexes firstIndex]; i != NSNotFound; i = [indexes indexGreaterThanIndex:i]) {
        [numbers addObject:[NSNumber numberWithUnsignedInteger:i]];
    }
    [board declareTypes:[NSArray arrayWithObject:ROWS_TYPE] owner:nil];
    return [board setPropertyList:numbers forType:ROWS_TYPE];
}

- (NSDragOperation)tableView:(NSTableView *)unused validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)operation
{
    if ([source selectedSegment] != SOURCE_PLAYLIST || [[info draggingPasteboard] propertyListForType:ROWS_TYPE] == nil) {
        return NSDragOperationNone;
    }
    [table setDropRow:row dropOperation:NSTableViewDropAbove];
    return NSDragOperationMove;
}

- (BOOL)tableView:(NSTableView *)unused acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row
    dropOperation:(NSTableViewDropOperation)operation
{
    [self moveRows:[[info draggingPasteboard] propertyListForType:ROWS_TYPE] to:row];
    return YES;
}

- (void)moveRows:(NSArray *)numbers to:(NSInteger)row
{
    NSMutableArray *moved = [NSMutableArray array];
    NSInteger place = row;

    for (NSNumber *number in numbers) {
        if ([number unsignedIntegerValue] < [playlist count]) {
            [moved addObject:[playlist objectAtIndex:[number unsignedIntegerValue]]];
            place -= [number integerValue] < row;
        }
    }
    for (CUTrack *track in moved) {
        [playlist removeObjectIdenticalTo:track];
    }
    place = MAX(0, MIN(place, (NSInteger)[playlist count]));
    [playlist insertObjects:moved atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange((NSUInteger)place, [moved count])]];
    [self playlistChanged];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange((NSUInteger)place, [moved count])]
       byExtendingSelection:NO];
}

/* ---- playlist ---- */

- (void)playlistChanged
{
    NSMutableArray *paths = [NSMutableArray array];

    for (CUTrack *track in playlist) {
        [paths addObject:[track path]];
    }
    [[NSUserDefaults standardUserDefaults] setObject:paths forKey:@"VSIDPlaylist"];
    if ([source selectedSegment] == SOURCE_PLAYLIST) {
        [table reloadData];
    }
    [self selectionChanged];
}

- (void)collect:(NSString *)path into:(NSMutableArray *)tracks
{
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;

    if (![fm fileExistsAtPath:path isDirectory:&isDir] || [tracks count] >= 5000) {
        return;
    }
    if (isDir) {
        for (NSString *name in [[fm contentsOfDirectoryAtPath:path error:NULL]
                                sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)]) {
            NSString *type = [[name pathExtension] lowercaseString];
            NSString *full = [path stringByAppendingPathComponent:name];
            BOOL deeper = NO;

            [fm fileExistsAtPath:full isDirectory:&deeper];
            if (![name hasPrefix:@"."] && (deeper || [type isEqualToString:@"sid"] || [type isEqualToString:@"mus"])) {
                [self collect:full into:tracks];
            }
        }
    } else if ([[[path pathExtension] lowercaseString] hasPrefix:@"m3u"]) {
        [self read:path into:tracks];
    } else {
        CUTrack *track = [CUTrack trackWithPath:path];

        if (track != nil) {
            [tracks addObject:track];
        }
    }
}

/* returns the first of the new ones */
- (CUTrack *)add:(NSArray *)paths
{
    NSMutableArray *tracks = [NSMutableArray array];

    for (NSString *path in paths) {
        [self collect:path into:tracks];
    }
    if ([tracks count] == 0) {
        [self say:@"There is no SID file in it"];
        return nil;
    }
    [playlist addObjectsFromArray:tracks];
    [self playlistChanged];
    [self say:[tracks count] == 1 ? @"1 file added to the playlist"
        : [NSString stringWithFormat:@"%lu files added to the playlist", (unsigned long)[tracks count]]];
    return [tracks objectAtIndex:0];
}

- (void)addDropped:(NSArray *)paths
{
    CUTrack *first = [self add:paths];

    [source setSelectedSegment:SOURCE_PLAYLIST];
    [self sourceChanged:nil];
    if (first != nil && state.state == CU_VSID_STOPPED) {
        [self play:first in:playlist];
    }
}

- (void)addFiles:(id)sender
{
    NSOpenPanel *panel = [NSOpenPanel openPanel];

    [panel setAllowsMultipleSelection:YES];
    [panel setCanChooseDirectories:YES];
    [panel setAllowedFileTypes:[NSArray arrayWithObjects:@"sid", @"mus", @"m3u", @"m3u8", nil]];
    [panel setPrompt:@"Add"];
    cu_modal_begin();
    if ([panel runModal] == NSModalResponseOK) {
        NSMutableArray *paths = [NSMutableArray array];

        for (NSURL *url in [panel URLs]) {
            [paths addObject:[url path]];
        }
        [self add:paths];
    }
    cu_modal_end();
}

- (void)addFromFolder:(id)sender
{
    NSMutableArray *paths = [NSMutableArray array];
    NSIndexSet *rows = [table selectedRowIndexes];
    NSUInteger i;

    for (i = [rows firstIndex]; i != NSNotFound; i = [rows indexGreaterThanIndex:i]) {
        [paths addObject:[(CUTrack *)[folder objectAtIndex:i] path]];
    }
    [self add:paths];
}

- (void)removeSelected:(id)sender
{
    NSIndexSet *rows = [table selectedRowIndexes];

    if ([source selectedSegment] == SOURCE_PLAYLIST && [rows count] > 0) {
        [playlist removeObjectsAtIndexes:rows];
        [table deselectAll:nil];
        [self playlistChanged];
    }
}

- (void)read:(NSString *)path into:(NSMutableArray *)tracks
{
    NSData *data = [NSData dataWithContentsOfFile:path];
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSString *base = [path stringByDeletingLastPathComponent];

    if (text == nil) {
        text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    }
    for (NSString *whole in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *line = [whole stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        CUTrack *track;

        if ([line length] == 0 || [line hasPrefix:@"#"]) {
            continue;
        }
        if ([line hasPrefix:@"file://"]) {
            line = [[NSURL URLWithString:line] path];
        }
        track = [CUTrack trackWithPath:[line hasPrefix:@"/"] ? line : [base stringByAppendingPathComponent:line]];
        if (track == nil && [hvsc root] != nil) {
            /* "/MUSICIANS/H/..." as the paths are written in HVSC */
            track = [CUTrack trackWithPath:[[hvsc root] stringByAppendingPathComponent:line]];
        }
        if (track != nil) {
            [tracks addObject:track];
        }
    }
}

- (void)openPlaylist:(id)sender
{
    NSOpenPanel *panel = [NSOpenPanel openPanel];

    [panel setAllowedFileTypes:[NSArray arrayWithObjects:@"m3u", @"m3u8", nil]];
    cu_modal_begin();
    if ([panel runModal] == NSModalResponseOK) {
        [self loadPlaylist:[[panel URL] path]];
    }
    cu_modal_end();
}

- (void)loadPlaylist:(NSString *)path
{
    NSMutableArray *tracks = [NSMutableArray array];

    [self read:path into:tracks];
    if ([tracks count] == 0) {
        [self say:@"None of the files in this playlist was found"];
        return;
    }
    [playlist setArray:tracks];
    [table deselectAll:nil];
    [self playlistChanged];
}

- (void)savePlaylist:(id)sender
{
    NSSavePanel *panel = [NSSavePanel savePanel];

    [panel setAllowedFileTypes:[NSArray arrayWithObject:@"m3u"]];
    [panel setNameFieldStringValue:@"Playlist.m3u"];
    cu_modal_begin();
    if ([panel runModal] == NSModalResponseOK && ![self writePlaylist:[[panel URL] path]]) {
        [self say:@"The playlist could not be saved"];
    }
    cu_modal_end();
}

- (BOOL)writePlaylist:(NSString *)path
{
    NSMutableString *text = [NSMutableString stringWithString:@"#EXTM3U\n"];

    for (CUTrack *track in playlist) {
        int length = [track lengthOf:track->startSong];

        [text appendFormat:@"#EXTINF:%d,%@\n%@\n", length > 0 ? (length + 500) / 1000 : -1, [track lineText], [track path]];
    }
    return [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

/* ---- HVSC ---- */

- (void)collectionItem:(NSString *)title action:(SEL)action
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];

    [item setTarget:self];
    [item setEnabled:action != NULL];
    [[collection menu] addItem:item];
}

- (void)collectionChanged
{
    int version = cu_hvsc_version();

    [collection removeAllItems];
    [collection addItemWithTitle:@"Collection"];
    [self collectionItem:version > 0 ? [NSString stringWithFormat:@"HVSC version %d", version] : @"HVSC" action:NULL];
    [[collection menu] addItem:[NSMenuItem separatorItem]];
    [self collectionItem:@"Look for a New Version" action:@selector(updateHvsc:)];
    [self collectionItem:@"Install a Downloaded File\u2026" action:@selector(installHvsc:)];
    [self collectionItem:@"Choose Another Folder\u2026" action:@selector(chooseHvsc:)];

    /* the lengths may be known now */
    for (CUTrack *track in playlist) {
        track->searched = NO;
    }
    if (current != nil) {
        current->searched = NO;
    }
    {
        CUTrack *track = described;

        described = nil;
        [self describe:track tune:describedTune];
    }
    folderPath = nil;
    folder = [NSArray array];
    places[SOURCE_HVSC] = NSZeroPoint;
    selections[SOURCE_HVSC] = nil;
    [self sourceChanged:nil];
}

- (void)downloadHvsc:(id)sender
{
    [hvsc download:NO];
}

- (void)updateHvsc:(id)sender
{
    [hvsc download:YES];
}

- (void)chooseHvsc:(id)sender
{
    [hvsc chooseFolder];
}

- (void)installHvsc:(id)sender
{
    [hvsc chooseArchive];
}

- (void)cancelDownload:(id)sender
{
    [hvsc cancel];
}

/* part: 0..1, below 0: unknown */
- (void)hvscProgress:(double)part text:(NSString *)text
{
    BOOL busy = [hvsc busy];

    [progress setHidden:!busy];
    [cancelButton setHidden:!busy];
    if (busy) {
        BOOL unknown = part < 0;

        if ([progress isIndeterminate] != unknown) {
            [progress setIndeterminate:unknown];
        }
        if (unknown) {
            [progress startAnimation:nil];
        } else {
            [progress setDoubleValue:part];
        }
    } else {
        [progress stopAnimation:nil];
    }
    [self say:text];
}

- (void)hvscChanged
{
    [self collectionChanged];
}

/* ---- windows ---- */

- (void)showMini:(id)sender
{
    [mini makeKeyAndOrderFront:nil];
    [window orderOut:nil];
}

- (void)hideMini:(id)sender
{
    [window makeKeyAndOrderFront:nil];
    [mini orderOut:nil];
}

- (BOOL)windowShouldClose:(NSWindow *)sender
{
    if (sender == mini) {
        [self hideMini:nil];
    } else {
        [NSApp terminate:nil];
    }
    return NO;
}

@end

/* ------------------------------------------------------------------ */

void co_player_show(void)
{
    @autoreleasepool {
        if (player == nil) {
            player = [[CUPlayer alloc] init];
        }
    }
}
