/*
 * cocoa_settings.m - Native settings window, generated from VICE's menu tree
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

#include <stdlib.h>
#include <string.h>

static const CGFloat sidebarWidth = 224;
static const CGFloat headerHeight = 52;     /* title bar with a (empty) toolbar */
static const CGFloat rowHeight = 38;
static const CGFloat pageMargin = 20;
static const CGFloat rowMargin = 12;

/* ------------------------------------------------------------------ */
/* texts: VICE's menus are written for a 40 column screen */

static NSString *replace(NSString *text, NSString *from, NSString *to)
{
    return [text stringByReplacingOccurrencesOfString:from withString:to];
}

static NSString *capitalized(NSString *text)
{
    if ([text length] == 0 || [text hasPrefix:@"reSID"]) {
        return text;
    }
    return [[[text substringToIndex:1] uppercaseString] stringByAppendingString:[text substringFromIndex:1]];
}

static NSString *trimmed(NSString *text)
{
    text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    while ([text rangeOfString:@"  "].location != NSNotFound) {
        text = replace(text, @"  ", @" ");
    }
    while ([text length] > 1 && ([text hasSuffix:@":"] || [text hasSuffix:@"."] || [text hasSuffix:@" "])) {
        text = [text substringToIndex:[text length] - 1];
    }
    return text;
}

static NSString *tidyTitle(NSString *text)
{
    text = trimmed(text);
    text = replace(text, @"virt. (trap) device", @"virtual device (traps)");
    text = replace(text, @"virt. (bus) device", @"virtual device (bus)");
    text = replace(text, @"Virtual (Trap) Device", @"Virtual Device (traps)");
    text = replace(text, @"Handle TDE on autostart", @"Handle True Drive Emulation on autostart");
    text = replace(text, @"RPM*100", @"RPM \u00d7 100");
    if ([text hasPrefix:@"Select "] && [text hasSuffix:@" model"]) {
        text = [text substringFromIndex:7];
    }
    text = replace(text, @"90degr", @"90\u00b0");
    text = replace(text, @"drag'n drop", @"drag and drop");
    text = replace(text, @"Target Fps", @"Target frame rate");
    if ([text hasSuffix:@" to"] || [text hasSuffix:@" from"]) {
        text = [text stringByAppendingString:@" a file"];
    }
    return capitalized(text);
}

static NSString *tidyPage(NSString *text)
{
    text = tidyTitle(text);
    for (NSString *suffix in [NSArray arrayWithObjects:@" settings", @" setting", nil]) {
        if ([text hasSuffix:suffix] && [text length] > [suffix length]) {
            text = [text substringToIndex:[text length] - [suffix length]];
        }
    }
    if ([text isEqualToString:@"ROM"]) {
        return @"ROM Files";
    }
    if ([text hasSuffix:@" dir"]) {
        text = [text stringByAppendingString:@"ectory"];
    }
    return text;
}

static NSString *tidyChoice(NSString *text)
{
    text = trimmed(text);
    return [text isEqualToString:@"no"] ? @"No" : capitalized(text);
}

/* "Drive 8 ", "Printer #4 "...: said once in the heading instead of in every row */
static NSString *commonPrefix(NSString *title)
{
    static NSString *const words[] = { @"Drive ", @"Printer #", @"Device #", @"Userport printer ", @"Datasette " };
    size_t i;

    for (i = 0; i < sizeof words / sizeof words[0]; i++) {
        NSUInteger length = [words[i] length];

        if (![title hasPrefix:words[i]]) {
            continue;
        }
        if (i < 3) {
            NSUInteger digits = length;

            while (digits < [title length] && [title characterAtIndex:digits] >= '0' && [title characterAtIndex:digits] <= '9') {
                digits++;
            }
            if (digits == length || digits >= [title length] || [title characterAtIndex:digits] != ' ') {
                return nil;
            }
            length = digits + 1;
        }
        return length < [title length] ? [title substringToIndex:length] : nil;
    }
    return nil;
}

/* ------------------------------------------------------------------ */
/* A page is found by its position in the menu tree, because VICE rebuilds some
 * of its menus at runtime. */

@interface CUPage : NSObject
@property (strong) CUPage *parent;          /* nil: the invisible root */
@property (assign) int index;               /* entry in the parent's menu */
@property (copy) NSString *title;           /* as VICE writes it */
- (void *)handle;                           /* not "menu", AppKit has that */
- (NSArray *)children;
- (CUPage *)child:(NSString *)title;
- (NSString *)path;                         /* "Drive>Autostart settings" */
@property (assign) BOOL shortcuts;          /* not from a menu: the keyboard shortcuts */
@end

@implementation CUPage

- (void *)handle
{
    void *menu;
    cu_item_t it;

    if ([self parent] == nil) {
        return cu_main_menu();
    }
    menu = [[self parent] handle];
    if (menu == NULL || [self index] >= cu_count(menu)) {
        return NULL;
    }
    cu_get(menu, [self index], &it);
    return it.kind == CU_SUBMENU ? it.submenu : NULL;
}

- (NSArray *)children
{
    void *menu = [self handle];
    NSMutableArray *result = [NSMutableArray array];
    int i, count = cu_count(menu);

    for (i = 0; i < count; i++) {
        cu_item_t it;
        CUPage *page;

        cu_get(menu, i, &it);
        if (it.kind != CU_SUBMENU || !it.enabled || cu_count(it.submenu) == 0) {
            continue;
        }
        page = [[CUPage alloc] init];
        [page setParent:self];
        [page setIndex:i];
        [page setTitle:CUString(it.title)];
        [result addObject:page];
    }
    return result;
}

- (CUPage *)child:(NSString *)title
{
    for (CUPage *page in [self children]) {
        if ([[page title] isEqualToString:title]) {
            return page;
        }
    }
    return nil;
}

- (NSString *)path
{
    if ([self shortcuts]) {
        return @"*shortcuts*";
    }
    if ([self parent] == nil) {
        return @"";
    }
    if ([[self parent] parent] == nil) {
        return [self title];
    }
    return [NSString stringWithFormat:@"%@>%@", [[self parent] path], [self title]];
}

@end

static CUPage *pageAtPath(NSString *path)
{
    CUPage *page = [[CUPage alloc] init];

    for (NSString *title in [path componentsSeparatedByString:@">"]) {
        page = [page child:title];
        if (page == nil) {
            return nil;
        }
    }
    return page;
}

/* ------------------------------------------------------------------ */
/* the list on the left */

@interface CUSidebarItem : NSObject
@property (copy) NSString *title;
@property (copy) NSString *detail;          /* search results: where it is */
@property (copy) NSString *symbol;
@property (strong) NSColor *color;
@property (strong) CUPage *page;            /* nil: only a gap */
@property (copy) NSString *row;             /* search results: scroll to this entry */
@property (strong) CUSidebarItem *owner;        /* search results: section it belongs to */
@end

@implementation CUSidebarItem
@end

enum { GRAY, BLUE, INDIGO, PURPLE, PINK, RED, ORANGE, GREEN, TEAL, BLACK };

static NSColor *tileColor(int color)
{
    switch (color) {
        case BLUE:   return [NSColor systemBlueColor];
        case INDIGO: return [NSColor systemIndigoColor];
        case PURPLE: return [NSColor systemPurpleColor];
        case PINK:   return [NSColor systemPinkColor];
        case RED:    return [NSColor systemRedColor];
        case ORANGE: return [NSColor systemOrangeColor];
        case GREEN:  return [NSColor systemGreenColor];
        case TEAL:   return [NSColor systemTealColor];
        case BLACK:  return [NSColor colorWithCalibratedWhite:0.2 alpha:1];
        default:     return [NSColor systemGrayColor];
    }
}

static const struct {
    const char *title;                      /* NULL: gap */
    const char *symbol;
    int color;
    const char *paths;                      /* the first one that exists is used */
} sectionTable[] = {
    { "General", "gearshape.fill", GRAY, "Settings management" },
    { "Machine", "cpu", INDIGO, "Machine settings" },
    { "Speed", "speedometer", BLUE, "Speed settings" },
    { NULL, NULL, 0, NULL },
    { "Display", "display", BLUE, "Video settings" },
    { "Sound", "speaker.wave.2.fill", PINK, "Sound settings" },
    { "SID", "waveform", PURPLE, "SID settings|Machine settings>SID settings|Machine settings>Model settings>SID settings|Machine settings>SID cart settings" },
    { "Sampler", "mic.fill", RED, "Sampler settings" },
    { NULL, NULL, 0, NULL },
    { "Joysticks", "gamecontroller.fill", GREEN, "Machine settings>Joystick settings" },
    { "Control Ports", "bolt.horizontal.fill", ORANGE, "Machine settings>Joyport settings" },
    { "Mouse", "cursorarrow", GRAY, "Machine settings>Mouse emulation" },
    { "Keyboard Shortcuts", "command", INDIGO, NULL },
    { NULL, NULL, 0, NULL },
    { "Drives", "internaldrive.fill", GRAY, "Drive" },
    { "Autostart", "play.fill", GREEN, "Drive>Autostart settings" },
    { "Tape", "recordingtape", ORANGE, "Tape" },
    { "Cartridge", "memorychip", TEAL, "Cartridge" },
    { "Printers", "printer.fill", BLUE, "Printer" },
    { NULL, NULL, 0, NULL },
    { "Network", "network", BLUE, "Network" },
    { "Monitor", "terminal.fill", BLACK, "Monitor" },
    { "Logging", "doc.text.fill", GRAY, "Log settings" },
};

/* commands without settings, they are in the menu bar */
static BOOL isHiddenPage(NSString *path)
{
    return [[NSArray arrayWithObjects:@"Reset", @"Edit", @"Help", @"Debug", @"Snapshot", @"Save media file",
                                      @"Drive>Create new disk image", @"Drive>Fliplist settings",
                                      @"Cartridge>Attach raw image", nil] containsObject:path];
}

static BOOL isHiddenEntry(NSString *page, NSString *title, int kind)
{
    if ([page isEqualToString:@"Drive"] || [page isEqualToString:@"Cartridge"]) {
        return kind == CU_ACTION && ([title hasPrefix:@"Attach "] || [title hasPrefix:@"Detach "]
                                     || [title hasPrefix:@"Smart"] || [title isEqualToString:@"Cartridge freeze"]);
    }
    if ([page isEqualToString:@"Tape"]) {
        return kind == CU_ACTION;
    }
    if ([page isEqualToString:@"Monitor"]) {
        return kind == CU_ACTION;
    }
    return NO;
}

/* lists to pick one value from which VICE doesn't mark as such */
static BOOL isChoice(const cu_item_t *item)
{
    static NSArray *suffixes = nil;
    NSString *title = CUString(item->title);
    int i, radios = 0, checked = 0, commands = 0;

    if (item->choice) {
        return YES;
    }
    for (i = 0; i < cu_count(item->submenu); i++) {
        cu_item_t it;

        cu_get(item->submenu, i, &it);
        if (it.kind == CU_HEADER || it.kind == CU_SEPARATOR) {
            continue;
        }
        if (it.kind == CU_ACTION && !it.dialog && item->value[0] != 0) {
            commands += strcmp(it.title, item->value) == 0 ? 1000 : 1;
            continue;
        }
        if (it.kind != CU_RADIO && it.kind != CU_TOGGLE) {
            return NO;
        }
        radios += it.kind == CU_RADIO ? 1 : -1000;
        checked += it.checked != 0;
    }
    if (commands > 0) {
        /* models to select, the active one is only told by the menu itself */
        return commands > 1000 && radios == 0;
    }
    if (radios > 0 && checked == 1) {
        return YES;
    }
    if (suffixes == nil) {
        suffixes = [NSArray arrayWithObjects:@" type", @" extra tracks handling", @" idle method", @" parallel cable", nil];
    }
    if ([title hasPrefix:@"Drive "] && checked <= 1) {
        for (NSString *suffix in suffixes) {
            if ([title hasSuffix:suffix]) {
                return YES;
            }
        }
    }
    return NO;
}

/* ------------------------------------------------------------------ */
/* contents of a page: cards with rows */

enum { ROW_SWITCH, ROW_POPUP, ROW_PAGE, ROW_SLIDER, ROW_NUMBER, ROW_TEXT, ROW_FILE, ROW_VALUE, ROW_ACTION, ROW_LINK,
       ROW_SHORTCUT, ROW_DEFAULT_SHORTCUTS };

@interface CUOption : NSObject
@property (assign) void *menu;
@property (assign) int index;
@property (copy) NSString *raw;
@property (copy) NSString *title;
@property (assign) BOOL enabled, checked, gap;
@end

@implementation CUOption
@end

@interface CURow : NSObject
{
@public
    cu_item_t it;
}
@property (assign) int action;              /* ROW_SHORTCUT */
@property (assign) int type;
@property (assign) void *menu;
@property (assign) int index;
@property (copy) NSString *raw;
@property (copy) NSString *title;
@property (copy) NSString *value;
@property (assign) BOOL enabled, checked;
@property (strong) NSMutableArray *options; /* ROW_POPUP */
@property (strong) CUPage *page;            /* ROW_PAGE */
/* controls */
@property (strong) NSTextField *label;
@property (strong) NSControl *control;
@property (strong) NSTextField *field;      /* value, editable or not */
@end

@implementation CURow
@end

@interface CUCard : NSObject
@property (copy) NSString *title;
@property (strong) NSMutableArray *rows;
@end

@implementation CUCard
@end

static CUOption *makeOption(void *menu, int index, const cu_item_t *it)
{
    CUOption *option = [[CUOption alloc] init];

    [option setMenu:menu];
    [option setIndex:index];
    [option setRaw:CUString(it->title)];
    [option setTitle:tidyChoice(CUString(it->title))];
    [option setEnabled:it->enabled != 0];
    [option setChecked:it->checked != 0];
    [option setGap:it->kind == CU_SEPARATOR];
    return option;
}

static CURow *makeRow(void *menu, int index, const cu_item_t *it, CUPage *page)
{
    CURow *row = [[CURow alloc] init];
    int i;

    row->it = *it;
    [row setMenu:menu];
    [row setIndex:index];
    [row setRaw:CUString(it->title)];
    [row setTitle:tidyTitle(CUString(it->title))];
    [row setValue:CUString(it->value)];
    [row setEnabled:it->enabled != 0];
    [row setChecked:it->checked != 0];
    if ([[row value] isEqualToString:@"?"]) {
        [row setValue:@""];                 /* this machine doesn't have it */
        [row setEnabled:NO];
    }

    switch (it->kind) {
        case CU_TOGGLE:
        case CU_RADIO:
            [row setType:ROW_SWITCH];
            break;
        case CU_SUBMENU:
            if (isChoice(it)) {
                [row setType:ROW_POPUP];
                [row setOptions:[NSMutableArray array]];
                for (i = 0; i < cu_count(it->submenu); i++) {
                    cu_item_t sub;

                    cu_get(it->submenu, i, &sub);
                    if (sub.kind == CU_ACTION) {
                        sub.checked = strcmp(sub.title, it->value) == 0;
                    }
                    [[row options] addObject:makeOption(it->submenu, i, &sub)];
                }
            } else {
                CUPage *target = [[CUPage alloc] init];

                [target setParent:page];
                [target setIndex:index];
                [target setTitle:[row raw]];
                [row setPage:target];
                [row setType:ROW_PAGE];
                [row setTitle:tidyPage([row raw])];
                if (cu_count(it->submenu) == 0) {
                    [row setEnabled:NO];
                }
            }
            break;
        default:
            switch (it->edit) {
                case CU_EDIT_SLIDER: [row setType:ROW_SLIDER]; break;
                case CU_EDIT_INT:    [row setType:ROW_NUMBER]; break;
                case CU_EDIT_TEXT:   [row setType:ROW_TEXT]; break;
                case CU_EDIT_FILE:   [row setType:ROW_FILE]; break;
                default:             [row setType:it->kind == CU_VALUE ? ROW_VALUE : ROW_ACTION]; break;
            }
            if (strcmp(it->title, "Define Keys and Controllers") == 0) {
                /* it only opens a window, so it looks like the rows that open a page */
                [row setType:ROW_LINK];
            }
            break;
    }
    return row;
}

/* all commands that can have a shortcut, in groups */
static NSArray *makeShortcutCards(void)
{
    static const struct {
        const char *prefix, *title;
    } groups[] = {
        { "machine-", "Machine" }, { "pause-", "Machine" }, { "advance-", "Machine" }, { "warp-", "Machine" },
        { "speed-", "Machine" }, { "monitor-", "Machine" }, { "scpu-", "Machine" }, { "psid-", "Tunes" },
        { "smart-", "Disk Drives" }, { "drive-", "Disk Drives" }, { "reset-drive", "Disk Drives" },
        { "fliplist-", "Fliplist" }, { "tape-", "Tape" }, { "cart-", "Cartridge" }, { "printer-", "Printers" },
        { "edit-", "Keyboard and Joysticks" }, { "swap-", "Keyboard and Joysticks" },
        { "keyset-", "Keyboard and Joysticks" }, { "mouse-", "Keyboard and Joysticks" },
        { "snapshot-", "Snapshots and History" }, { "history-", "Snapshots and History" },
        { "screenshot-", "Display and Recording" }, { "media-", "Display and Recording" },
        { "fullscreen-", "Display and Recording" }, { "show-", "Display and Recording" },
        { "restore-", "Display and Recording" }, { "settings-", "Settings" }, { "debug-", "Debugging" },
        { "help-", "Help" }, { "", "Other" },
    };
    NSMutableArray *cards = [NSMutableArray array];
    CUCard *card = [[CUCard alloc] init];
    CURow *row = [[CURow alloc] init];
    cu_hotkey_t *list = NULL;
    int i, count = cu_hotkeys(&list);
    size_t g;

    [row setType:ROW_DEFAULT_SHORTCUTS];
    [row setRaw:@"Restore default shortcuts"];
    [row setTitle:@"Restore default shortcuts"];
    [row setValue:@""];
    [row setEnabled:YES];
    [card setRows:[NSMutableArray arrayWithObject:row]];
    [cards addObject:card];

    for (g = 0; g < sizeof groups / sizeof groups[0]; g++) {
        NSString *title = CUString(groups[g].title);

        if (![title isEqualToString:[card title]]) {
            card = nil;
            for (CUCard *other in cards) {
                if ([title isEqualToString:[other title]]) {
                    card = other;
                }
            }
        }
        for (i = 0; i < count; i++) {
            if (list[i].action < 0 || strncmp(list[i].name, groups[g].prefix, strlen(groups[g].prefix)) != 0) {
                continue;
            }
            if (card == nil) {
                card = [[CUCard alloc] init];
                [card setTitle:title];
                [card setRows:[NSMutableArray array]];
                [cards addObject:card];
            }
            row = [[CURow alloc] init];
            memset(&row->it, 0, sizeof row->it);
            row->it.keychar = list[i].keychar;
            row->it.keymod = list[i].keymod;
            [row setType:ROW_SHORTCUT];
            [row setAction:list[i].action];
            [row setRaw:CUString(list[i].name)];
            [row setTitle:capitalized(replace(CUString(list[i].title), @"Quiksave", @"Quicksave"))];
            [row setValue:@""];
            [row setEnabled:YES];
            [[card rows] addObject:row];
            list[i].action = -1;            /* done */
        }
    }
    free(list);
    return cards;
}

/* pages that have their own entry on the left are not repeated */
static NSArray *makeCards(CUPage *page, NSSet *claimed)
{
    NSMutableArray *cards = [NSMutableArray array];
    NSString *path = [page path];
    void *menu = [page handle];
    CUCard *card = nil;
    NSString *heading = nil;
    int i, count = cu_count(menu);

    if ([page shortcuts]) {
        return makeShortcutCards();
    }

    for (i = 0; i < count; i++) {
        cu_item_t it;
        NSString *raw;
        CURow *row;

        cu_get(menu, i, &it);
        raw = CUString(it.title);
        if (it.kind == CU_SEPARATOR) {
            card = nil;
            heading = nil;
            continue;
        }
        if (it.kind == CU_HEADER) {
            card = nil;
            heading = tidyTitle(raw);
            continue;
        }
        if (isHiddenEntry(path, raw, it.kind)) {
            continue;
        }
        if (it.kind == CU_SUBMENU) {
            NSString *sub = [path length] > 0 ? [NSString stringWithFormat:@"%@>%@", path, raw] : raw;

            if ([claimed containsObject:sub] || isHiddenPage(sub)) {
                continue;
            }
        }
        row = nil;

        if (it.kind == CU_RADIO || (it.kind == CU_TOGGLE && [heading isEqualToString:@"Glue logic"])) {
            /* a list of radio buttons becomes one pop-up button */
            int last = i, checked = 0, k;
            cu_item_t next;

            for (k = i; k < count; k++) {
                cu_get(menu, k, &next);
                if (next.kind != it.kind) {
                    break;
                }
                checked += next.checked != 0;
                last = k;
            }
            if (last > i && checked <= 1) {
                row = [[CURow alloc] init];
                row->it = it;
                [row setType:ROW_POPUP];
                [row setMenu:menu];
                [row setIndex:i];
                [row setRaw:raw];
                [row setTitle:heading != nil ? heading : tidyPage([page title])];
                [row setOptions:[NSMutableArray array]];
                for (k = i; k <= last; k++) {
                    cu_get(menu, k, &next);
                    [row setEnabled:[row enabled] || next.enabled];
                    [[row options] addObject:makeOption(menu, k, &next)];
                }
                heading = nil;
                i = last;
            }
        }
        if (row == nil) {
            row = makeRow(menu, i, &it, page);
        }
        if (card == nil) {
            card = [[CUCard alloc] init];
            [card setTitle:heading];
            [card setRows:[NSMutableArray array]];
            [cards addObject:card];
            heading = nil;
        }
        [[card rows] addObject:row];
    }

    for (card in cards) {
        NSString *prefix = nil;
        NSUInteger with = 0;

        for (CURow *row in [card rows]) {
            NSString *own = commonPrefix([row title]);

            if (prefix == nil) {
                prefix = own;
            }
            if (own != nil && [own isEqualToString:prefix]) {
                with++;
            }
        }
        if (prefix == nil || ([[card rows] count] > 1 && with * 2 <= [[card rows] count])
            || ([[card rows] count] == 1 && ![[page title] hasPrefix:trimmed(prefix)])) {
            continue;
        }
        if (with > 1 || [[page title] hasPrefix:trimmed(prefix)]) {
            BOOL pages = NO;

            for (CURow *row in [card rows]) {
                pages = pages || ([row type] == ROW_PAGE && [path isEqualToString:@"Drive"]);
            }
            if (pages) {
                continue;
            }
            for (CURow *row in [card rows]) {
                if ([[row title] hasPrefix:prefix]) {
                    [row setTitle:capitalized([[row title] substringFromIndex:[prefix length]])];
                }
            }
            if ([card title] == nil && ![[page title] hasPrefix:trimmed(prefix)]) {
                [card setTitle:replace(trimmed(prefix), @"#", @"")];
            }
        }
    }
    return cards;
}

/* two pages with the same layout only differ in their values */
static NSString *layoutOf(NSArray *cards)
{
    NSMutableString *text = [NSMutableString string];

    for (CUCard *card in cards) {
        [text appendFormat:@"#%@\n", [card title]];
        for (CURow *row in [card rows]) {
            [text appendFormat:@"%d %@\n", [row type], [row title]];
            for (CUOption *option in [row options]) {
                [text appendFormat:@"\t%d%@\n", [option gap], [option title]];
            }
        }
    }
    return text;
}

/* ------------------------------------------------------------------ */
/* views */

@interface CUFlippedView : NSView
@end

@implementation CUFlippedView

- (BOOL)isFlipped
{
    return YES;
}

@end

/* the upper edge of the window, which can be dragged like a title bar */
@interface CUHeaderView : NSView
@end

@implementation CUHeaderView

- (void)mouseDown:(NSEvent *)event
{
    if ([event clickCount] == 2) {
        [[self window] performZoom:nil];
    } else {
        [[self window] performWindowDragWithEvent:event];
    }
}

@end

/* faint black or white, whatever the text is drawn with at the moment */
static NSColor *shade(CGFloat alpha)
{
    NSColor *text = [[NSColor labelColor] colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
    CGFloat white = text != nil && [text redComponent] > 0.5 ? 1 : 0;

    return [NSColor colorWithCalibratedWhite:white alpha:alpha];
}

@interface CUCardView : CUFlippedView
@property (assign) int rowCount;
@end

@implementation CUCardView

- (void)drawRect:(NSRect)dirty
{
    NSRect rect = NSInsetRect([self bounds], 0.5, 0.5);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:8 yRadius:8];
    int i;

    [shade(0.04) set];
    [path fill];
    [shade(0.09) set];
    [path stroke];
    for (i = 1; i < [self rowCount]; i++) {
        NSRectFillUsingOperation(NSMakeRect(rowMargin, i * rowHeight, NSWidth(rect) - 2 * rowMargin, 1),
                                 NSCompositingOperationSourceOver);
    }
}

@end

/* a row that opens another page, clickable everywhere */
@interface CURowButton : NSButton
{
    BOOL inside;
}
@end

@implementation CURowButton

- (void)drawRect:(NSRect)dirty
{
    if (inside || [[self cell] isHighlighted]) {
        [shade(0.08) set];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect([self bounds], 3, 3) xRadius:6 yRadius:6] fill];
    }
}

- (void)mouseDown:(NSEvent *)event
{
    if ([self isEnabled]) {
        inside = YES;
        [self setNeedsDisplay:YES];
        [self displayIfNeeded];
        [super mouseDown:event];
        inside = NO;
        [self setNeedsDisplay:YES];
    }
}

@end

/* ---- recording a shortcut ---- */

NSString *CUShortcutText(int keychar, int keymod)
{
    static const struct {
        int code;
        const char *name;
    } names[] = {
        { 0xf700, "\u2191" }, { 0xf701, "\u2193" }, { 0xf702, "\u2190" }, { 0xf703, "\u2192" },
        { 0xf727, "Insert" }, { 0xf728, "\u2326" }, { 0xf729, "Home" }, { 0xf72b, "End" },
        { 0xf72c, "Page Up" }, { 0xf72d, "Page Down" }, { 0x1b, "Esc" }, { 0x0d, "\u21a9" },
        { 0x09, "Tab" }, { 0x08, "\u232b" }, { 0x20, "Space" },
    };
    NSString *key = nil;
    size_t i;

    if (keychar == 0) {
        return nil;
    }
    for (i = 0; i < sizeof names / sizeof names[0]; i++) {
        if (names[i].code == keychar) {
            key = CUString(names[i].name);
        }
    }
    if (key == nil) {
        if (keychar >= 0xf704 && keychar < 0xf704 + 20) {
            key = [NSString stringWithFormat:@"F%d", keychar - 0xf704 + 1];
        } else {
            unichar c = (unichar)keychar;

            key = [[NSString stringWithCharacters:&c length:1] uppercaseString];
        }
    }
    return [NSString stringWithFormat:@"%@%@%@%@%@", keymod & CU_MOD_CTRL ? @"\u2303" : @"",
            keymod & CU_MOD_ALT ? @"\u2325" : @"", keymod & CU_MOD_SHIFT ? @"\u21e7" : @"",
            keymod & CU_MOD_CMD ? @"\u2318" : @"", key];
}

/* Shows a shortcut, and records a new one after a click. The controller gets
 * shortcutRecorded:, with keychar 0 to remove it. */
@interface CUShortcutButton : NSButton
@property (assign) int keychar;
@property (assign) int keymod;
@property (copy) NSString *shown;
- (void)show:(NSString *)text;
- (void)start;
- (BOOL)take:(NSEvent *)event;
- (void)stop;
@end

static CUShortcutButton *recorder = nil;

@implementation CUShortcutButton

- (void)show:(NSString *)text
{
    [self setShown:text];
    if (recorder != self) {
        [self setTitle:text != nil ? text : @"None"];
    }
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

- (void)start
{
    CUShortcutButton *other = recorder;

    if (other != nil) {
        [other stop];
        if (other == self) {
            return;                         /* clicked again: leave it as it is */
        }
    }
    [[self window] makeFirstResponder:self];
    recorder = self;
    [self setTitle:@"Press keys\u2026"];
}

- (void)stop
{
    if (recorder == self) {
        recorder = nil;
        [self show:[self shown]];
    }
}

- (BOOL)resignFirstResponder
{
    [self stop];
    return [super resignFirstResponder];
}

- (void)viewWillMoveToWindow:(NSWindow *)window
{
    if (window == nil) {
        [self stop];
    }
    [super viewWillMoveToWindow:window];
}

- (BOOL)take:(NSEvent *)event
{
    NSUInteger flags = [event modifierFlags];
    NSString *text = [event charactersByApplyingModifiers:0];
    int mod = 0, c;

    if ([text length] == 0) {
        text = [event charactersIgnoringModifiers];
    }
    c = [text length] > 0 ? [[text lowercaseString] characterAtIndex:0] : 0;
    mod |= flags & NSEventModifierFlagCommand ? CU_MOD_CMD : 0;
    mod |= flags & NSEventModifierFlagShift ? CU_MOD_SHIFT : 0;
    mod |= flags & NSEventModifierFlagOption ? CU_MOD_ALT : 0;
    mod |= flags & NSEventModifierFlagControl ? CU_MOD_CTRL : 0;

    if (c == 0x1b && mod == 0) {
        [self stop];
        return YES;
    }
    if (c == 0x7f) {
        c = 0x08;
    } else if (c == 0x19) {
        c = 0x09;
    }
    [self stop];
    [self setKeymod:mod];
    [self setKeychar:c];
    if ((c == 0x08 || c == 0xf728) && mod == 0) {
        [self setKeychar:0];
    } else if ((flags & NSEventModifierFlagNumericPad) && c < 0xf700) {
        [self setKeychar:-1];               /* VICE tells these from the other digits */
    }
    /* only the left one is used: the right one is AltGr for VICE */
    if ((mod & CU_MOD_ALT) && (flags & 0x40) && !(flags & 0x20)) {
        [self setKeychar:-2];
    }
    [NSApp sendAction:@selector(shortcutRecorded:) to:[self target] from:self];
    return YES;
}

- (void)keyDown:(NSEvent *)event
{
    if (recorder != self) {
        [super keyDown:event];
    } else {
        [self take:event];
    }
}

@end

/* before the menu bar and the other controls get the keys */
BOOL CURecordShortcut(NSEvent *event)
{
    return recorder != nil && [recorder window] == [event window] && [recorder take:event];
}

/* the emulation stands still while the knob is held */
@interface CUSlider : NSSlider
@end

@implementation CUSlider

- (void)mouseDown:(NSEvent *)event
{
    cu_modal_begin();
    [super mouseDown:event];
    cu_modal_end();
    CURefreshSettings();
}

@end

static NSImage *symbolImage(NSString *name, CGFloat size)
{
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];

    return [image imageWithSymbolConfiguration:
        [NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
}

/* coloured square with a white symbol */
@interface CUTile : NSView
@property (strong) NSColor *color;
@property (strong) NSImageView *image;
@end

@implementation CUTile

- (id)initWithFrame:(NSRect)rect
{
    if ((self = [super initWithFrame:rect]) != nil) {
        NSImageView *view = [[NSImageView alloc] initWithFrame:[self bounds]];

        [view setImageScaling:NSImageScaleProportionallyDown];
        [view setContentTintColor:[NSColor whiteColor]];
        [self addSubview:view];
        [self setImage:view];
    }
    return self;
}

- (void)drawRect:(NSRect)dirty
{
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:[self bounds] xRadius:5 yRadius:5];

    [([self color] != nil ? [self color] : [NSColor systemGrayColor]) set];
    [path fill];
}

@end

/* ------------------------------------------------------------------ */

@interface CUSettingsController : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate,
                                            NSTextFieldDelegate>
{
    CUWindow *window;
    NSSearchField *search;
    NSTableView *list;
    NSScrollView *pageScroll;
    NSTextField *heading;
    NSButton *back;

    NSArray *sections;                      /* of the machine */
    NSArray *shown;                         /* the same, or the search results */
    NSSet *claimed;
    CUSidebarItem *section;                     /* the one the page belongs to */
    NSMutableArray *pages;                  /* open pages, the last one is visible */
    NSMutableArray *rows;                   /* of the visible page, in the order of the tags */
    NSString *layout;
    BOOL selecting;
}
- (void)show;
- (void)openPath:(NSString *)path;
- (void)refresh;
@end

static CUSettingsController *settings = nil;

@implementation CUSettingsController

/* ---- window ---- */

- (void)build
{
    NSRect rect = NSMakeRect(0, 0, 760, 600);
    CGFloat contentWidth = NSWidth(rect) - sidebarWidth;
    NSView *content = [[NSView alloc] initWithFrame:rect];
    NSVisualEffectView *sidebar;
    NSScrollView *listScroll;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"section"];
    CUHeaderView *header, *drag;
    NSBox *line;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"VICESettings"];

    window = [[CUWindow alloc] initWithContentRect:rect
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                  | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
          backing:NSBackingStoreBuffered defer:NO];
    [window setReleasedWhenClosed:NO];
    [window setTitle:[NSString stringWithFormat:@"%@ Settings", CUString(cu_machine_name())]];
    [window setTitleVisibility:NSWindowTitleHidden];
    [window setTitlebarAppearsTransparent:YES];
    [window setTitlebarSeparatorStyle:NSTitlebarSeparatorStyleNone];
    [toolbar setShowsBaselineSeparator:NO];
    [toolbar setAllowsUserCustomization:NO];
    [window setToolbar:toolbar];
    [window setToolbarStyle:NSWindowToolbarStyleUnified];
    [window setCollectionBehavior:NSWindowCollectionBehaviorFullScreenAuxiliary];
    [window setMinSize:NSMakeSize(680, 420)];
    [window setMaxSize:NSMakeSize(1000, 4000)];
    [window setDelegate:self];

    /* list of the sections */
    sidebar = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, sidebarWidth, NSHeight(rect))];
    [sidebar setMaterial:NSVisualEffectMaterialSidebar];
    [sidebar setBlendingMode:NSVisualEffectBlendingModeBehindWindow];
    [sidebar setAutoresizingMask:NSViewHeightSizable];
    [content addSubview:sidebar];

    drag = [[CUHeaderView alloc] initWithFrame:NSMakeRect(0, NSHeight(rect) - headerHeight, sidebarWidth, headerHeight)];
    [drag setAutoresizingMask:NSViewMinYMargin];
    [sidebar addSubview:drag];

    search = [[NSSearchField alloc] initWithFrame:NSMakeRect(10, NSHeight(rect) - headerHeight - 30, sidebarWidth - 20, 28)];
    [search setAutoresizingMask:NSViewMinYMargin];
    [[search cell] setPlaceholderString:@"Search"];
    [search setTarget:self];
    [search setAction:@selector(searchChanged:)];
    [[search cell] setSendsWholeSearchString:NO];
    [[search cell] setSendsSearchStringImmediately:YES];
    [sidebar addSubview:search];

    listScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, sidebarWidth, NSHeight(rect) - headerHeight - 38)];
    [listScroll setAutoresizingMask:NSViewHeightSizable];
    [listScroll setHasVerticalScroller:YES];
    [listScroll setAutohidesScrollers:YES];
    [listScroll setDrawsBackground:NO];
    [listScroll setBorderType:NSNoBorder];
    list = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, sidebarWidth, 100)];
    [column setWidth:sidebarWidth - 24];
    [column setEditable:NO];
    [column setResizingMask:NSTableColumnAutoresizingMask];
    [list addTableColumn:column];
    [list setHeaderView:nil];
    [list setRowHeight:28];
    [list setIntercellSpacing:NSMakeSize(0, 0)];
    [list setBackgroundColor:[NSColor clearColor]];
    [list setStyle:NSTableViewStyleSourceList];
    [list setAllowsEmptySelection:YES];
    [list setAllowsMultipleSelection:NO];
    [list setDataSource:self];
    [list setDelegate:self];
    [listScroll setAutomaticallyAdjustsContentInsets:NO];
    [listScroll setDocumentView:list];
    [sidebar addSubview:listScroll];

    line = [[NSBox alloc] initWithFrame:NSMakeRect(sidebarWidth, 0, 1, NSHeight(rect))];
    [line setBoxType:NSBoxSeparator];
    [line setAutoresizingMask:NSViewHeightSizable];
    [content addSubview:line];

    /* the page */
    pageScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(sidebarWidth + 1, 0, contentWidth - 1, NSHeight(rect) - headerHeight)];
    [pageScroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [pageScroll setHasVerticalScroller:YES];
    [pageScroll setAutohidesScrollers:YES];
    [pageScroll setDrawsBackground:NO];
    [pageScroll setBorderType:NSNoBorder];
    [pageScroll setAutomaticallyAdjustsContentInsets:NO];
    [content addSubview:pageScroll];

    header = [[CUHeaderView alloc] initWithFrame:NSMakeRect(sidebarWidth + 1, NSHeight(rect) - headerHeight, contentWidth - 1, headerHeight)];
    [header setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
    back = [[NSButton alloc] initWithFrame:NSMakeRect(12, 12, 28, 28)];
    [back setButtonType:NSButtonTypeMomentaryPushIn];
    [back setBordered:NO];
    [back setTitle:@"\u2039"];
    if (symbolImage(@"chevron.left", 15) != nil) {
        [back setImage:symbolImage(@"chevron.left", 15)];
        [back setImagePosition:NSImageOnly];
    }
    [back setToolTip:@"Back"];
    [back setKeyEquivalent:@"["];
    [back setKeyEquivalentModifierMask:NSEventModifierFlagCommand];
    [back setTarget:self];
    [back setAction:@selector(goBack:)];
    [header addSubview:back];
    heading = CULabel(@"X", [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold]);
    [heading setAutoresizingMask:NSViewWidthSizable];
    [[heading cell] setLineBreakMode:NSLineBreakByTruncatingTail];
    [header addSubview:heading];
    [content addSubview:header];

    [window setContentView:content];
    [window setInitialFirstResponder:list];

    pages = [NSMutableArray array];
    rows = [NSMutableArray array];

    if (![window setFrameUsingName:@"VICESettings2"]) {
        [window center];
    }
    [window setFrameAutosaveName:@"VICESettings2"];
}

- (void)makeSections
{
    NSMutableArray *result = [NSMutableArray array];
    NSMutableSet *paths = [NSMutableSet set];
    CUPage *root = [[CUPage alloc] init];
    size_t i;

    for (i = 0; i < sizeof sectionTable / sizeof sectionTable[0]; i++) {
        CUSidebarItem *item = [[CUSidebarItem alloc] init];

        if (sectionTable[i].title == NULL) {
            if ([result count] > 0 && [[result lastObject] page] != nil) {
                [result addObject:item];
            }
            continue;
        }
        if (sectionTable[i].paths == NULL) {
            CUPage *page = [[CUPage alloc] init];

            [page setShortcuts:YES];
            [page setTitle:CUString(sectionTable[i].title)];
            [item setPage:page];
        }
        for (NSString *path in sectionTable[i].paths == NULL ? nil : [CUString(sectionTable[i].paths) componentsSeparatedByString:@"|"]) {
            CUPage *page = pageAtPath(path);

            if (page != nil) {
                [item setPage:page];
                [paths addObject:path];
                break;
            }
        }
        if ([item page] == nil) {
            continue;
        }
        [item setTitle:CUString(sectionTable[i].title)];
        [item setSymbol:CUString(sectionTable[i].symbol)];
        [item setColor:tileColor(sectionTable[i].color)];
        [result addObject:item];
    }
    for (CUPage *page in [root children]) {
        void *menu = cu_main_menu();
        cu_item_t it;

        cu_get(menu, [page index], &it);
        if (![paths containsObject:[page title]] && !isHiddenPage([page title]) && !it.choice) {
            CUSidebarItem *item = [[CUSidebarItem alloc] init];

            [item setPage:page];
            [item setTitle:tidyPage([page title])];
            [item setSymbol:@"slider.horizontal.3"];
            [item setColor:tileColor(GRAY)];
            [result addObject:item];
            [paths addObject:[page title]];
        }
    }
    while ([result count] > 0 && [[result lastObject] page] == nil) {
        [result removeLastObject];
    }
    sections = result;
    shown = result;
    claimed = paths;
}

- (void)show
{
    if (window == nil) {
        [self build];
        [self makeSections];
        [list reloadData];
        for (CUSidebarItem *item in sections) {
            if ([[item title] isEqualToString:@"Machine"]) {
                [self openSection:item];
            }
        }
        if (section == nil && [sections count] > 0) {
            [self openSection:[sections objectAtIndex:0]];
        }
        [window makeFirstResponder:list];
    }
    [window makeKeyAndOrderFront:nil];
    cu_settings_open(1);
    [self refresh];
}

- (void)windowWillClose:(NSNotification *)notification
{
    cu_settings_open(0);
}

- (BOOL)windowShouldClose:(id)sender
{
    [window makeFirstResponder:list];       /* finishes editing */
    return YES;
}

/* ---- sections ---- */

- (NSInteger)numberOfRowsInTableView:(NSTableView *)view
{
    return (NSInteger)[shown count];
}

- (CGFloat)tableView:(NSTableView *)view heightOfRow:(NSInteger)row
{
    CUSidebarItem *item = [shown objectAtIndex:(NSUInteger)row];

    return [item page] == nil ? 12 : [item detail] != nil ? 40 : 28;
}

- (BOOL)tableView:(NSTableView *)view shouldSelectRow:(NSInteger)row
{
    return [[shown objectAtIndex:(NSUInteger)row] page] != nil;
}

- (NSView *)tableView:(NSTableView *)view viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    CUSidebarItem *item = [shown objectAtIndex:(NSUInteger)row];
    CGFloat height = [self tableView:view heightOfRow:row];
    CGFloat width = [column width];
    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    NSTextField *label;
    CUTile *tile;
    BOOL detail = [item detail] != nil;

    if ([item page] == nil) {
        return cell;
    }
    tile = [[CUTile alloc] initWithFrame:NSMakeRect(2, (height - 20) / 2, 20, 20)];
    [tile setColor:[item color]];
    [[tile image] setImage:symbolImage([item symbol], 11)];
    if ([[tile image] image] == nil) {
        [[tile image] setImage:symbolImage(@"gearshape.fill", 11)];
    }
    [cell addSubview:tile];

    label = CULabel([item title], [NSFont systemFontOfSize:13]);
    [label setFrame:NSMakeRect(29, detail ? 20 : 5, width - 31, 17)];
    [label setAutoresizingMask:NSViewWidthSizable];
    [[label cell] setLineBreakMode:NSLineBreakByTruncatingTail];
    [label setToolTip:detail ? [item title] : nil];
    [cell addSubview:label];
    [cell setTextField:label];
    if (detail) {
        label = CULabel([item detail], [NSFont systemFontOfSize:11]);
        [label setFrame:NSMakeRect(29, 5, width - 31, 14)];
        [label setAutoresizingMask:NSViewWidthSizable];
        [label setTextColor:[NSColor secondaryLabelColor]];
        [[label cell] setLineBreakMode:NSLineBreakByTruncatingTail];
        [cell addSubview:label];
    }
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
    NSInteger row = [list selectedRow];
    CUSidebarItem *item;

    if (selecting || row < 0 || row >= (NSInteger)[shown count]) {
        return;
    }
    item = [shown objectAtIndex:(NSUInteger)row];
    if ([item page] == nil) {
        return;
    }
    if ([item owner] == nil) {
        [self openSection:item];
    } else {
        section = [item owner];
        [self openPage:[item page]];
        [self scrollToEntry:[item row]];
    }
}

- (void)openSection:(CUSidebarItem *)item
{
    NSUInteger row = [shown indexOfObjectIdenticalTo:item];

    [window makeFirstResponder:list];
    section = item;
    [pages removeAllObjects];
    [pages addObject:[item page]];
    if (row != NSNotFound && [list selectedRow] != (NSInteger)row) {
        selecting = YES;
        [list selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
        [list scrollRowToVisible:(NSInteger)row];
        selecting = NO;
    }
    [self showPage];
}

/* show a page and make the way back lead to the section it belongs to */
- (void)openPage:(CUPage *)page
{
    CUPage *step;

    [window makeFirstResponder:list];
    [pages removeAllObjects];
    for (step = page; step != nil; step = [step parent]) {
        [pages insertObject:step atIndex:0];
        if ([[step path] isEqualToString:[[section page] path]]) {
            break;
        }
    }
    if (step == nil) {
        [pages setArray:[NSArray arrayWithObject:page]];
    }
    [self showPage];
}

- (void)openPath:(NSString *)path
{
    CUPage *page = pageAtPath(path);
    CUSidebarItem *best = nil;

    if (page == nil) {
        return;
    }
    [search setStringValue:@""];
    [self searchChanged:nil];
    for (CUSidebarItem *item in sections) {
        NSString *own = [[item page] path];

        if ([item page] != nil && ([path isEqualToString:own] || [path hasPrefix:[own stringByAppendingString:@">"]])
            && [own length] > [[[best page] path] length]) {
            best = item;
        }
    }
    if (best != nil) {
        [self openSection:best];
        [self openPage:page];
    }
}

- (void)goBack:(id)sender
{
    if ([pages count] > 1) {
        [window makeFirstResponder:list];
        [pages removeLastObject];
        [self showPage];
    }
}

/* ---- search ---- */

- (void)collect:(CUPage *)page in:(CUSidebarItem *)owner words:(NSString *)words level:(int)level to:(NSMutableArray *)result
{
    NSString *where = level == 0 ? [owner title] : tidyPage([page title]);

    for (CUCard *card in makeCards(page, claimed)) {
        for (CURow *row in [card rows]) {
            BOOL hit = [[row title] rangeOfString:words options:NSCaseInsensitiveSearch].location != NSNotFound;

            for (CUOption *option in [row options]) {
                hit = hit || [[option title] rangeOfString:words options:NSCaseInsensitiveSearch].location != NSNotFound;
            }
            if ([result count] >= 80) {
                return;
            }
            if (hit) {
                CUSidebarItem *item = [[CUSidebarItem alloc] init];

                [item setOwner:owner];
                [item setSymbol:[owner symbol]];
                [item setColor:[owner color]];
                [item setTitle:[row title]];
                [item setDetail:[card title] != nil ? [NSString stringWithFormat:@"%@ \u203a %@", where, [card title]] : where];
                [item setPage:[row type] == ROW_PAGE && [row enabled] ? [row page] : page];
                [item setRow:[row raw]];
                [result addObject:item];
            }
            if ([row type] == ROW_PAGE && [row enabled] && level < 5) {
                [self collect:[row page] in:owner words:words level:level + 1 to:result];
            }
        }
    }
}

- (void)searchChanged:(id)sender
{
    NSString *words = [[search stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

    if ([words length] == 0) {
        if (shown == sections) {
            return;
        }
        shown = sections;
    } else {
        NSMutableArray *result = [NSMutableArray array];

        for (CUSidebarItem *item in sections) {
            if ([item page] != nil && [[item title] rangeOfString:words options:NSCaseInsensitiveSearch].location != NSNotFound) {
                [result addObject:item];
            }
        }
        for (CUSidebarItem *item in sections) {
            if ([item page] != nil) {
                [self collect:[item page] in:item words:words level:0 to:result];
            }
        }
        shown = result;
    }
    selecting = YES;
    [list deselectAll:nil];
    [list reloadData];
    if (shown == sections && section != nil) {
        [list selectRowIndexes:[NSIndexSet indexSetWithIndex:[sections indexOfObjectIdenticalTo:section]] byExtendingSelection:NO];
    }
    selecting = NO;
}

- (void)scrollToEntry:(NSString *)raw
{
    for (CURow *row in rows) {
        if ([[row raw] isEqualToString:raw] && [row label] != nil) {
            NSView *card = [[row label] superview];
            NSRect rect = [card convertRect:NSInsetRect([[row label] frame], 0, -60) toView:[pageScroll documentView]];

            [[pageScroll documentView] scrollRectToVisible:rect];
            return;
        }
    }
}

/* ---- using the controls ---- */

- (CURow *)rowFor:(id)sender
{
    NSInteger tag = [sender tag];

    return tag >= 0 && tag < (NSInteger)[rows count] ? [rows objectAtIndex:(NSUInteger)tag] : nil;
}

- (void)refused
{
    NSBeep();
    [self refresh];
}

/* buttons don't take the focus away from a text field that is being edited */
- (void)finishEditing
{
    if ([[window firstResponder] isKindOfClass:[NSText class]] && [search currentEditor] == nil) {
        [window makeFirstResponder:list];
    }
}

- (void)rowUsed:(id)sender
{
    CURow *row = [self rowFor:sender];

    if (row == nil) {
        return;
    }
    [self finishEditing];
    if ([row type] == ROW_DEFAULT_SHORTCUTS) {
        if ([self ask:@"Restore the default shortcuts?"
                 info:@"The shortcuts you have set for this emulator are removed." button:@"Restore"]) {
            cu_hotkeys_default();
            [self refresh];
        }
        return;
    }
    if ([row type] == ROW_PAGE) {
        CUPage *page = [row page];

        [window makeFirstResponder:list];
        [pages addObject:page];
        [self showPage];
    } else if (!cu_request([row menu], [row index], [[row raw] UTF8String])) {
        [self refused];
    } else if ([[row raw] hasPrefix:@"Load settings"]) {
        cu_settings_changed(0);             /* the file isn't copied over the user's own settings */
    } else if (![[row raw] hasPrefix:@"Save "] || [row type] == ROW_SWITCH) {
        cu_settings_changed(1);
    }
}

- (BOOL)ask:(NSString *)question info:(NSString *)info button:(NSString *)button
{
    NSAlert *alert = [[NSAlert alloc] init];
    BOOL result;

    [alert setMessageText:question];
    [alert setInformativeText:info];
    [alert addButtonWithTitle:button != nil ? button : @"OK"];
    if (button != nil) {
        [alert addButtonWithTitle:@"Cancel"];
    }
    cu_modal_begin();
    result = [alert runModal] == NSAlertFirstButtonReturn;
    cu_modal_end();
    [window makeKeyAndOrderFront:nil];
    return result;
}

- (void)shortcutUsed:(CUShortcutButton *)sender
{
    if ([[window firstResponder] isKindOfClass:[NSText class]]) {
        [window makeFirstResponder:list];
    }
    [sender start];
}

- (void)shortcutRecorded:(CUShortcutButton *)sender
{
    CURow *row = [self rowFor:sender];
    int c = [sender keychar], mod = [sender keymod], owner;
    NSString *text = c > 0 ? CUShortcutText(c, mod) : nil;
    char title[128];

    [window makeFirstResponder:list];
    if (row == nil || (c == row->it.keychar && (c == 0 || mod == row->it.keymod))) {
        return;
    }
    if (c == -2) {
        [self ask:@"Use the left Option key" info:@"VICE doesn't recognize shortcuts with the right one." button:nil];
        return;
    }
    if (c < 0 || (c > 0 && !cu_hotkey_possible(c))) {
        [self ask:@"This key can't be used in a shortcut" info:@"Try a letter, a digit or a function key." button:nil];
        return;
    }
    if (((c >= 0x20 && c < 0x7f) || c == 0x0d || (c >= 0xf700 && c <= 0xf703)) && !(mod & (CU_MOD_CMD | CU_MOD_ALT | CU_MOD_CTRL))) {
        [self ask:[NSString stringWithFormat:@"%@ is needed for typing", text]
             info:@"Press it together with \u2318, \u2325 or \u2303, or use a function key." button:nil];
        return;
    }
    if (mod == CU_MOD_CMD && (c == 'q' || c == 'h' || c == ',')) {
        [self ask:[NSString stringWithFormat:@"%@ is a shortcut of macOS", text]
             info:@"Please choose another one." button:nil];
        return;
    }
    owner = c > 0 ? cu_hotkey_owner(c, mod, title, sizeof title) : -1;
    if (owner >= 0 && owner != [row action]
        && ![self ask:[NSString stringWithFormat:@"%@ is already used", text]
                 info:[NSString stringWithFormat:@"It belongs to \u201c%@\u201d, which would have no shortcut then.",
                       CUString(title)] button:@"Replace"]) {
        return;
    }
    if (!cu_hotkey_set([row action], c, mod)) {
        NSBeep();
    }
    [self refresh];
}

- (void)popupUsed:(NSPopUpButton *)sender
{
    CURow *row = [self rowFor:sender];
    NSInteger index = [sender indexOfSelectedItem];

    [self finishEditing];
    if (row != nil && index >= 0 && index < (NSInteger)[[row options] count]) {
        CUOption *option = [[row options] objectAtIndex:(NSUInteger)index];

        if (![option checked]) {
            if (cu_request([option menu], [option index], [[option raw] UTF8String])) {
                cu_settings_changed(1);
            } else {
                [self refused];
            }
        }
    }
}

- (void)sliderUsed:(NSSlider *)sender
{
    CURow *row = [self rowFor:sender];
    cu_item_t it;

    if (row == nil || [sender intValue] == row->it.number) {
        return;
    }
    if (!cu_slide(row->it.resource, [sender intValue])) {
        [self refused];
        return;
    }
    cu_settings_changed(1);
    cu_get([row menu], [row index], &it);
    row->it = it;
    [row setValue:CUString(it.value)];
    [[row field] setStringValue:[self textOf:row]];
}

- (void)fieldUsed:(NSTextField *)sender
{
    CURow *row = [self rowFor:sender];
    NSString *text = [sender stringValue];

    if (row == nil || [text isEqualToString:[self textOf:row]]) {
        return;
    }
    if (!cu_enter(row->it.resource, [row type] == ROW_TEXT ? CU_EDIT_TEXT : CU_EDIT_INT, [text UTF8String],
                  row->it.min, row->it.max)) {
        NSBeep();
        [sender setStringValue:[self textOf:row]];
        return;
    }
    cu_settings_changed(1);
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)command
{
    CURow *row = [self rowFor:control];

    if (command == @selector(cancelOperation:) && row != nil && control == (NSControl *)[row field]) {
        [control abortEditing];
        [control setStringValue:[self textOf:row]];
        [window makeFirstResponder:list];
        return YES;
    }
    return NO;
}

/* ---- the page ---- */

/* the resource is shown as it is, and not in percents or the like */
- (BOOL)isPlainNumber:(CURow *)row
{
    return [[row value] isEqualToString:[NSString stringWithFormat:@"%d", row->it.number]];
}

- (NSString *)textOf:(CURow *)row
{
    switch ([row type]) {
        case ROW_NUMBER:
            return [NSString stringWithFormat:@"%d", row->it.number];
        case ROW_FILE:
            return [[row value] length] > 0 ? [[row value] lastPathComponent] : @"None";
        case ROW_PAGE:
            return tidyChoice([row value]);
        default:
            return [row value];
    }
}

/* "30 msec": the part behind the number */
- (NSString *)unitOf:(CURow *)row
{
    NSString *number = [NSString stringWithFormat:@"%d", row->it.number];

    if ([row type] == ROW_NUMBER && [[row value] hasPrefix:number]) {
        NSString *unit = trimmed([[row value] substringFromIndex:[number length]]);

        return [unit isEqualToString:@"msec"] ? @"ms" : unit;
    }
    return @"";
}

- (void)fill:(CURow *)row
{
    BOOL enabled = [row enabled];

    [[row label] setTextColor:enabled ? [NSColor labelColor] : [NSColor disabledControlTextColor]];
    [[row control] setEnabled:enabled];
    switch ([row type]) {
        case ROW_SWITCH:
            [(NSSwitch *)[row control] setState:[row checked] ? NSControlStateValueOn : NSControlStateValueOff];
            break;
        case ROW_POPUP: {
            NSPopUpButton *popup = (NSPopUpButton *)[row control];
            NSInteger i, selected = -1;

            for (i = 0; i < (NSInteger)[[row options] count] && i < [popup numberOfItems]; i++) {
                CUOption *option = [[row options] objectAtIndex:(NSUInteger)i];

                [[popup itemAtIndex:i] setEnabled:[option enabled]];
                if ([option checked]) {
                    selected = i;
                }
            }
            [popup selectItemAtIndex:selected];
            break;
        }
        case ROW_SHORTCUT:
            [(CUShortcutButton *)[row control] show:CUShortcutText(row->it.keychar, row->it.keymod)];
            break;
        case ROW_SLIDER:
            [(NSSlider *)[row control] setIntValue:row->it.number];
            break;
        default:
            break;
    }
    if ([row field] != nil && [[row field] currentEditor] == nil) {
        [[row field] setStringValue:[self textOf:row]];
        if ([[row field] isEditable] || [[row field] isBezeled]) {
            [[row field] setEnabled:enabled];
        } else {
            [[row field] setTextColor:enabled ? [NSColor secondaryLabelColor] : [NSColor disabledControlTextColor]];
            [[row field] setToolTip:[[row value] length] > 0 ? [row value] : nil];
        }
    }
}

- (NSTextField *)valueField:(CURow *)row tag:(NSInteger)tag width:(CGFloat)width
{
    CUTextField *field = [[CUTextField alloc] initWithFrame:NSMakeRect(0, 0, width, 22)];

    [field setFont:[NSFont systemFontOfSize:13]];
    [field setBezeled:YES];
    [field setBezelStyle:NSTextFieldRoundedBezel];
    [field setAlignment:[row type] == ROW_TEXT ? NSTextAlignmentLeft : NSTextAlignmentRight];
    [[field cell] setScrollable:YES];
    [[field cell] setWraps:NO];
    [[field cell] setSendsActionOnEndEditing:YES];
    [field setTarget:self];
    [field setAction:@selector(fieldUsed:)];
    [field setDelegate:self];
    [field setTag:tag];
    return field;
}

- (NSTextField *)valueLabel:(CGFloat)width
{
    NSTextField *label = CULabel(@"", [NSFont systemFontOfSize:13]);

    [label setFrame:NSMakeRect(0, 0, width, 17)];
    [label setAlignment:NSTextAlignmentRight];
    [[label cell] setLineBreakMode:NSLineBreakByTruncatingMiddle];
    return label;
}

- (NSButton *)pushButton:(NSString *)title tag:(NSInteger)tag
{
    NSButton *button = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 80, 24)];

    [button setTitle:title];
    [button setButtonType:NSButtonTypeMomentaryPushIn];
    [button setBezelStyle:NSBezelStyleRounded];
    [button setFont:[NSFont systemFontOfSize:13]];
    [button setTarget:self];
    [button setAction:@selector(rowUsed:)];
    [button setTag:tag];
    [button sizeToFit];
    return button;
}

- (NSString *)verbOf:(CURow *)row
{
    static NSArray *verbs = nil;
    NSString *first = [[[row title] componentsSeparatedByString:@" "] objectAtIndex:0];
    BOOL dialog = row->it.dialog || [[row title] hasSuffix:@" a file"] || [[row title] hasSuffix:@" user keymap"];

    if (verbs == nil) {
        verbs = [NSArray arrayWithObjects:@"Save", @"Load", @"Start", @"Stop", @"Attach", @"Detach", @"Reset", @"Restore",
                                          @"Clear", @"Create", @"Connect", @"Disconnect", @"Set", @"Unset", @"Add", @"Remove",
                                          @"Swap", @"Enable", @"Disable", @"Flush", @"Select", @"Choose", nil];
    }
    if (![verbs containsObject:first]) {
        NSString *title = [[row title] lowercaseString];

        first = [title hasSuffix:@"file"] || [title hasSuffix:@"directory"] ? @"Choose"
            : dialog ? @"Set" : [title hasSuffix:@"form feed"] ? @"Send" : @"Run";
    }
    return dialog ? [first stringByAppendingString:@"\u2026"] : first;
}

/* place a view at the right side of the row, returns where the next one ends */
- (CGFloat)put:(NSView *)view in:(NSView *)card right:(CGFloat)right row:(int)number
{
    NSSize size = [view frame].size;

    [view setFrameOrigin:NSMakePoint(right - size.width, number * rowHeight + floor((rowHeight - size.height) / 2))];
    [view setAutoresizingMask:NSViewMinXMargin];
    [card addSubview:view];
    return right - size.width - 8;
}

- (void)addRow:(CURow *)row to:(CUCardView *)card number:(int)number
{
    CGFloat width = NSWidth([card frame]), right = width - rowMargin;
    NSInteger tag = (NSInteger)[rows count];
    NSTextField *label = CULabel([row title], [NSFont systemFontOfSize:13]);
    CGFloat free = right - rowMargin - NSWidth([label frame]) - 8;     /* beside the title */

    [rows addObject:row];
    switch ([row type]) {
        case ROW_SWITCH: {
            NSSwitch *control = [[NSSwitch alloc] initWithFrame:NSMakeRect(0, 0, 32, 18)];
            NSSize size;

            [control setControlSize:NSControlSizeSmall];
            size = [control intrinsicContentSize];
            if (size.width > 10 && size.height > 10) {
                [control setFrameSize:size];
            }
            [control setTarget:self];
            [control setAction:@selector(rowUsed:)];
            [control setTag:tag];
            [row setControl:control];
            right = [self put:control in:card right:right row:number];
            break;
        }

        case ROW_POPUP: {
            NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 100, 25) pullsDown:NO];

            [popup setAutoenablesItems:NO];
            for (CUOption *option in [row options]) {
                NSMenuItem *item = [option gap] ? [NSMenuItem separatorItem]
                    : [[NSMenuItem alloc] initWithTitle:[option title] action:NULL keyEquivalent:@""];

                [[popup menu] addItem:item];
            }
            [popup setTarget:self];
            [popup setAction:@selector(popupUsed:)];
            [popup setTag:tag];
            [popup sizeToFit];
            [popup setFrameSize:NSMakeSize(MIN(MAX(NSWidth([popup frame]), 90), 250), NSHeight([popup frame]))];
            [row setControl:popup];
            right = [self put:popup in:card right:right row:number];
            break;
        }

        case ROW_LINK:
        case ROW_PAGE: {
            CURowButton *button = [[CURowButton alloc] initWithFrame:NSMakeRect(0, number * rowHeight, width, rowHeight)];
            NSImage *image = symbolImage(@"chevron.right", 11);
            NSView *chevron;

            [button setTitle:[row title]];
            [button setButtonType:NSButtonTypeMomentaryPushIn];
            [button setBordered:NO];
            [button setTarget:self];
            [button setAction:@selector(rowUsed:)];
            [button setTag:tag];
            [button setAutoresizingMask:NSViewWidthSizable];
            [row setControl:button];
            if (image != nil) {
                chevron = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 10, 14)];
                [(NSImageView *)chevron setImage:image];
                [(NSImageView *)chevron setContentTintColor:[NSColor tertiaryLabelColor]];
            } else {
                chevron = CULabel(@"\u203a", [NSFont systemFontOfSize:15]);
            }
            right = [self put:chevron in:card right:right row:number];
            if ([[row value] length] > 0) {
                [row setField:[self valueLabel:170]];
                right = [self put:[row field] in:card right:right row:number];
            }
            break;
        }

        case ROW_SLIDER: {
            CUSlider *slider = [[CUSlider alloc] initWithFrame:NSMakeRect(0, 0, MIN(MAX(free - 70, 90), 150), 20)];

            [slider setMinValue:row->it.min];
            [slider setMaxValue:row->it.max];
            [slider setContinuous:YES];
            [slider setTarget:self];
            [slider setAction:@selector(sliderUsed:)];
            [slider setTag:tag];
            [row setControl:slider];
            [row setField:[self isPlainNumber:row] ? [self valueField:row tag:tag width:62] : [self valueLabel:62]];
            right = [self put:[row field] in:card right:right row:number];
            right = [self put:slider in:card right:right row:number];
            break;
        }

        case ROW_NUMBER: {
            NSString *unit = [self unitOf:row];

            if ([unit length] > 0) {
                NSTextField *text = CULabel(unit, [NSFont systemFontOfSize:13]);

                [text setTextColor:[NSColor secondaryLabelColor]];
                right = [self put:text in:card right:right row:number];
            }
            [row setField:[self valueField:row tag:tag width:80]];
            right = [self put:[row field] in:card right:right row:number];
            break;
        }

        case ROW_TEXT:
            [row setField:[self valueField:row tag:tag width:210]];
            [[[row field] cell] setPlaceholderString:@"None"];
            right = [self put:[row field] in:card right:right row:number];
            break;

        case ROW_SHORTCUT: {
            CUShortcutButton *button = [[CUShortcutButton alloc] initWithFrame:NSMakeRect(0, 0, 120, 24)];

            [button setButtonType:NSButtonTypeMomentaryPushIn];
            [button setBezelStyle:NSBezelStyleRounded];
            [button setFont:[NSFont systemFontOfSize:13]];
            [button setTarget:self];
            [button setAction:@selector(shortcutUsed:)];
            [button setTag:tag];
            [button setToolTip:@"Click, then press the new shortcut. Delete removes it, Esc leaves it as it is."];
            [row setControl:button];
            right = [self put:button in:card right:right row:number];
            break;
        }

        case ROW_FILE:
        case ROW_VALUE: {
            NSButton *button = [self pushButton:[row type] == ROW_FILE ? @"Choose\u2026" : @"Change\u2026" tag:tag];

            [row setControl:button];
            right = [self put:button in:card right:right row:number];
            [row setField:[self valueLabel:MIN(MAX(free - NSWidth([button frame]) - 8, 50), 230)]];
            right = [self put:[row field] in:card right:right row:number];
            break;
        }

        default: {
            NSButton *button = [self pushButton:[self verbOf:row] tag:tag];

            [row setControl:button];
            right = [self put:button in:card right:right row:number];
            break;
        }
    }

    [label setToolTip:NSWidth([label frame]) > right - rowMargin ? [row title] : nil];
    [label setFrame:NSMakeRect(rowMargin - 2, number * rowHeight + floor((rowHeight - 17) / 2), right - rowMargin, 17)];
    [label setAutoresizingMask:NSViewWidthSizable];
    [[label cell] setLineBreakMode:NSLineBreakByTruncatingTail];
    [card addSubview:label];
    if ([row type] == ROW_PAGE || [row type] == ROW_LINK) {
        [card addSubview:[row control]];    /* on top, it gets all clicks */
    }
    [row setLabel:label];
    [[row control] setAccessibilityLabel:[row title]];
    [[row field] setAccessibilityLabel:[row title]];
    [self fill:row];
}

- (void)showPage
{
    [self showCards:makeCards([pages lastObject], claimed) from:NSZeroPoint];
}

- (void)showCards:(NSArray *)cards from:(NSPoint)position
{
    CGFloat width = [pageScroll contentSize].width;
    CUFlippedView *view = [[CUFlippedView alloc] initWithFrame:NSMakeRect(0, 0, width, 10)];
    CUPage *page = [pages lastObject];
    BOOL deeper = [pages count] > 1;
    CGFloat y = 4;

    [heading setStringValue:deeper ? tidyPage([page title]) : [section title]];
    [heading setFrame:NSMakeRect(deeper ? 44 : pageMargin - 2, 16, NSWidth([[heading superview] frame]) - (deeper ? 64 : 40), 20)];
    [back setHidden:!deeper];

    layout = layoutOf(cards);
    [rows removeAllObjects];
    [view setAutoresizesSubviews:NO];
    for (CUCard *card in cards) {
        CUCardView *box;
        int number = 0;

        if ([card title] != nil) {
            NSTextField *label = CULabel([card title], [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold]);

            [label setFrameOrigin:NSMakePoint(pageMargin + 8, y + 4)];
            [view addSubview:label];
            y += 28;
        }
        box = [[CUCardView alloc] initWithFrame:NSMakeRect(pageMargin, y, width - 2 * pageMargin, [[card rows] count] * rowHeight)];
        [box setRowCount:(int)[[card rows] count]];
        [box setAutoresizingMask:NSViewWidthSizable];
        [box setAutoresizesSubviews:YES];
        for (CURow *row in [card rows]) {
            [self addRow:row to:box number:number++];
        }
        [view addSubview:box];
        y += NSHeight([box frame]) + 16;
    }
    if ([cards count] == 0) {
        NSTextField *label = CULabel(@"There is nothing to set here.", [NSFont systemFontOfSize:13]);

        [label setTextColor:[NSColor secondaryLabelColor]];
        [label setFrameOrigin:NSMakePoint(pageMargin, y + 8)];
        [view addSubview:label];
        y += 40;
    }
    [view setFrameSize:NSMakeSize(width, y + 4)];
    [view setAutoresizesSubviews:YES];
    [view setAutoresizingMask:NSViewWidthSizable];
    [pageScroll setDocumentView:view];
    [[pageScroll contentView] scrollToPoint:position];
    [pageScroll reflectScrolledClipView:[pageScroll contentView]];
}

/* something has changed in the emulator: usually only values, so the controls
 * stay as they are and finish their animations */
- (void)refresh
{
    NSArray *cards;
    NSUInteger i = 0;

    if (window == nil || ![window isVisible] || [pages count] == 0) {
        return;
    }
    while ([pages count] > 1 && [(CUPage *)[pages lastObject] handle] == NULL) {
        [pages removeLastObject];
    }
    cards = makeCards([pages lastObject], claimed);
    if (![layoutOf(cards) isEqualToString:layout]) {
        [window makeFirstResponder:list];
        [self showCards:cards from:[[pageScroll contentView] bounds].origin];
        return;
    }
    for (CUCard *card in cards) {
        for (CURow *row in [card rows]) {
            CURow *old = [rows objectAtIndex:i];

            [row setLabel:[old label]];
            [row setControl:[old control]];
            [row setField:[old field]];
            [rows replaceObjectAtIndex:i++ withObject:row];
            [self fill:row];
        }
    }
}

@end

void CUShowSettings(void)
{
    if (settings == nil) {
        settings = [[CUSettingsController alloc] init];
    }
    [settings show];
}

void CUShowSettingsPage(NSString *parent, NSString *title)
{
    CUShowSettings();
    [settings openPath:[NSString stringWithFormat:@"%@>%@", parent, title]];
}

void CURefreshSettings(void)
{
    [settings refresh];
}
