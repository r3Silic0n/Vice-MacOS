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

/* A page is found by its position in the menu tree, because VICE rebuilds some
 * of its menus at runtime. */
@interface CUPage : NSObject
@property (strong) CUPage *parent;          /* nil: top level */
@property (assign) int index;               /* entry in the parent's menu */
@property (copy) NSString *title;
@property (strong) NSMutableArray *children;
- (void *)menu;
- (void)update;
@end

static NSArray *hiddenAtTopLevel(void)
{
    return [NSArray arrayWithObjects:@"Reset", @"Edit", @"Help", @"Debug", nil];
}

@implementation CUPage

- (void *)menu
{
    void *menu = [self parent] != nil ? [[self parent] menu] : cu_main_menu();
    cu_item_t it;

    if ([self parent] == nil && [self index] < 0) {
        return menu;                        /* the invisible root */
    }
    if (menu == NULL || [self index] >= cu_count(menu)) {
        return NULL;
    }
    cu_get(menu, [self index], &it);
    return it.kind == CU_SUBMENU ? it.submenu : NULL;
}

/* bring the list of children up to date, keeping existing objects (the outline
 * view remembers which ones are expanded) */
- (void)update
{
    void *menu = [self menu];
    NSMutableArray *result = [NSMutableArray array];
    int i, count = cu_count(menu);

    for (i = 0; i < count; i++) {
        cu_item_t it;
        CUPage *page = nil;
        NSString *title;

        cu_get(menu, i, &it);
        if (it.kind != CU_SUBMENU || !it.enabled || it.choice || cu_count(it.submenu) == 0) {
            continue;
        }
        title = CUString(it.title);
        if ([self parent] == nil && [self index] < 0 && [hiddenAtTopLevel() containsObject:title]) {
            continue;
        }
        for (CUPage *old in [self children]) {
            if ([old index] == i && [[old title] isEqualToString:title]) {
                page = old;
            }
        }
        if (page == nil) {
            page = [[CUPage alloc] init];
            [page setParent:self];
            [page setIndex:i];
            [page setTitle:title];
        }
        [result addObject:page];
    }
    [self setChildren:result];
}

@end

/* ------------------------------------------------------------------ */

@interface CUFlippedView : NSView
@end

@implementation CUFlippedView

- (BOOL)isFlipped
{
    return YES;
}

@end

/* what a control in the page does */
@interface CUControlRef : NSObject
@property (assign) void *menu;
@property (assign) int index;
@property (copy) NSString *title;
@property (strong) CUPage *page;            /* open this page instead */
@end

@implementation CUControlRef
@end

@interface CUSettingsController : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate, NSWindowDelegate>
{
    CUWindow *window;
    NSOutlineView *outline;
    NSScrollView *pageScroll;
    CUPage *root;
    CUPage *current;
    NSMutableArray *refs;
}
- (void)show;
- (void)openTitle:(NSString *)title in:(NSString *)parent;
- (void)refresh;
@end

static CUSettingsController *settings = nil;

@implementation CUSettingsController

- (void)build
{
    NSRect rect = NSMakeRect(0, 0, 780, 540);
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:rect];
    NSScrollView *listScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 230, 540)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"title"];

    window = [[CUWindow alloc] initWithContentRect:rect
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
          backing:NSBackingStoreBuffered defer:NO];
    [window setReleasedWhenClosed:NO];
    [window setTitle:[NSString stringWithFormat:@"%@ Settings", CUString(cu_machine_name())]];
    [window setMinSize:NSMakeSize(560, 320)];
    [window setDelegate:self];

    outline = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 210, 540)];
    [column setWidth:200];
    [column setEditable:NO];
    [outline addTableColumn:column];
    [outline setOutlineTableColumn:column];
    [outline setHeaderView:nil];
    [outline setRowHeight:22];
    [outline setSelectionHighlightStyle:NSTableViewSelectionHighlightStyleSourceList];
    [outline setDataSource:self];
    [outline setDelegate:self];
    [listScroll setHasVerticalScroller:YES];
    [listScroll setDocumentView:outline];

    pageScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(231, 0, 549, 540)];
    [pageScroll setHasVerticalScroller:YES];
    [pageScroll setBackgroundColor:[NSColor windowBackgroundColor]];

    [split setVertical:YES];
    [split setDividerStyle:NSSplitViewDividerStyleThin];
    [split addSubview:listScroll];
    [split addSubview:pageScroll];
    [split setHoldingPriority:NSLayoutPriorityDefaultLow + 10 forSubviewAtIndex:0];
    [window setContentView:split];
    [split setPosition:230 ofDividerAtIndex:0];

    root = [[CUPage alloc] init];
    [root setIndex:-1];
    refs = [NSMutableArray array];

    if (![window setFrameUsingName:@"VICESettings"]) {
        [window center];
    }
    [window setFrameAutosaveName:@"VICESettings"];
}

- (void)show
{
    if (window == nil) {
        [self build];
        [root update];
        [outline reloadData];
        if ([outline numberOfRows] > 0) {
            NSInteger row = 0, i;

            for (i = 0; i < [outline numberOfRows]; i++) {
                if ([[(CUPage *)[outline itemAtRow:i] title] isEqualToString:@"Machine settings"]) {
                    row = i;
                }
            }
            [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
            [outline expandItem:[outline itemAtRow:row]];
        }
    }
    [window makeKeyAndOrderFront:nil];
    [self refresh];
}

/* ---- list of pages ---- */

- (CUPage *)pageFor:(id)item
{
    CUPage *page = item != nil ? item : root;

    if ([page children] == nil) {
        [page update];
    }
    return page;
}

- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item
{
    return (NSInteger)[[[self pageFor:item] children] count];
}

- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item
{
    return [[[self pageFor:item] children] count] > 0;
}

- (id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item
{
    return [[[self pageFor:item] children] objectAtIndex:(NSUInteger)index];
}

- (id)outlineView:(NSOutlineView *)view objectValueForTableColumn:(NSTableColumn *)column byItem:(id)item
{
    return [(CUPage *)item title];
}

- (NSView *)outlineView:(NSOutlineView *)view viewForTableColumn:(NSTableColumn *)column item:(id)item
{
    NSTableCellView *cell = [view makeViewWithIdentifier:@"page" owner:self];

    if (cell == nil) {
        NSTextField *label = CULabel(@"X", [NSFont systemFontOfSize:[NSFont systemFontSize]]);

        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 200, 22)];
        [label setFrame:NSMakeRect(2, 2, 196, 18)];
        [label setAutoresizingMask:NSViewWidthSizable];
        [[label cell] setLineBreakMode:NSLineBreakByTruncatingTail];
        [cell addSubview:label];
        [cell setTextField:label];
        [cell setIdentifier:@"page"];
    }
    [[cell textField] setStringValue:[(CUPage *)item title]];
    return cell;
}

- (void)outlineViewSelectionDidChange:(NSNotification *)note
{
    NSInteger row = [outline selectedRow];

    current = row >= 0 ? [outline itemAtRow:row] : nil;
    [self showPageKeepingPosition:NO];
}

- (void)openTitle:(NSString *)title in:(NSString *)parent
{
    for (CUPage *top in [[self pageFor:nil] children]) {
        if ([[top title] isEqualToString:parent]) {
            for (CUPage *page in [[self pageFor:top] children]) {
                if ([[page title] isEqualToString:title]) {
                    [self openPage:page];
                    return;
                }
            }
            [self openPage:top];
            return;
        }
    }
}

- (void)openPage:(CUPage *)page
{
    NSInteger row;

    if ([page parent] != root) {
        [outline expandItem:[page parent]];
    }
    row = [outline rowForItem:page];
    if (row >= 0) {
        [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
        [outline scrollRowToVisible:row];
    }
}

/* ---- page contents ---- */

- (CUControlRef *)refFor:(void *)menu index:(int)index title:(const char *)title
{
    CUControlRef *ref = [[CUControlRef alloc] init];

    [ref setMenu:menu];
    [ref setIndex:index];
    [ref setTitle:CUString(title)];
    [refs addObject:ref];
    return ref;
}

- (void)trigger:(CUControlRef *)ref
{
    if (!cu_request([ref menu], [ref index], [[ref title] UTF8String])) {
        NSBeep();
    }
}

- (void)controlUsed:(id)sender
{
    NSInteger tag = [sender tag];

    if (tag >= 0 && tag < (NSInteger)[refs count]) {
        CUControlRef *ref = [refs objectAtIndex:(NSUInteger)tag];

        if ([ref page] != nil) {
            [self openPage:[ref page]];
        } else {
            [self trigger:ref];
        }
    }
}

- (void)popupUsed:(NSPopUpButton *)sender
{
    NSInteger tag = [[sender selectedItem] tag];

    if (tag >= 0 && tag < (NSInteger)[refs count]) {
        [self trigger:[refs objectAtIndex:(NSUInteger)tag]];
    }
}

- (NSButton *)button:(NSString *)title ref:(CUControlRef *)ref enabled:(BOOL)enabled
{
    NSButton *button = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 100, 28)];

    [button setTitle:title];
    [button setButtonType:NSButtonTypeMomentaryPushIn];
    [button setBezelStyle:NSBezelStyleRounded];
    [button setTarget:self];
    [button setAction:@selector(controlUsed:)];
    [button setTag:(NSInteger)[refs indexOfObjectIdenticalTo:ref]];
    [button setEnabled:enabled];
    [button sizeToFit];
    return button;
}

- (NSPopUpButton *)popupFor:(void *)menu
{
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 270, 26) pullsDown:NO];
    NSMenuItem *selected = nil;
    int i;

    [popup setAutoenablesItems:NO];
    for (i = 0; i < cu_count(menu); i++) {
        cu_item_t it;
        NSMenuItem *item;

        cu_get(menu, i, &it);
        if (it.kind == CU_SEPARATOR) {
            [[popup menu] addItem:[NSMenuItem separatorItem]];
            continue;
        }
        item = [[NSMenuItem alloc] initWithTitle:CUString(it.title) action:NULL keyEquivalent:@""];
        [item setTag:-1];
        [item setEnabled:it.enabled != 0];
        if (it.kind == CU_RADIO || it.kind == CU_TOGGLE) {
            CUControlRef *ref = [self refFor:menu index:i title:it.title];

            [item setTag:(NSInteger)[refs indexOfObjectIdenticalTo:ref]];
            if (it.checked) {
                selected = item;
            }
        }
        [[popup menu] addItem:item];
    }
    [popup selectItem:selected];
    [popup setTarget:self];
    [popup setAction:@selector(popupUsed:)];
    return popup;
}

- (void)showPageKeepingPosition:(BOOL)keep
{
    CUFlippedView *view = [[CUFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 500, 10)];
    NSFont *font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    NSPoint position = [[pageScroll contentView] bounds].origin;
    void *menu = [current menu];
    CGFloat y = 18;
    const CGFloat left = 20, valueX = 230;
    NSTextField *label;
    int i, count = current != nil ? cu_count(menu) : 0;

    [refs removeAllObjects];
    [current update];

    if (current != nil) {
        label = CULabel([current title], [NSFont boldSystemFontOfSize:17]);
        [label setFrameOrigin:NSMakePoint(left, y)];
        [view addSubview:label];
        y += 34;
    }

    for (i = 0; i < count; i++) {
        cu_item_t it;
        CUControlRef *ref;
        NSString *title;
        BOOL enabled;

        cu_get(menu, i, &it);
        title = CUString(it.title);
        enabled = it.enabled != 0;
        ref = [self refFor:menu index:i title:it.title];

        switch (it.kind) {
            case CU_SEPARATOR:
                y += 10;
                break;

            case CU_HEADER:
                y += 8;
                label = CULabel(title, [NSFont boldSystemFontOfSize:[NSFont systemFontSize]]);
                [label setFrameOrigin:NSMakePoint(left, y)];
                [view addSubview:label];
                y += 24;
                break;

            case CU_TOGGLE:
            case CU_RADIO: {
                NSButton *button = [self button:title ref:ref enabled:enabled];

                [button setButtonType:it.kind == CU_TOGGLE ? NSButtonTypeSwitch : NSButtonTypeRadio];
                [button setState:it.checked ? NSControlStateValueOn : NSControlStateValueOff];
                [button sizeToFit];
                [button setFrameOrigin:NSMakePoint(left, y)];
                [view addSubview:button];
                y += 24;
                break;
            }

            case CU_SUBMENU:
                if (it.choice) {
                    NSPopUpButton *popup = [self popupFor:it.submenu];

                    label = CULabel(title, font);
                    [label setFrame:NSMakeRect(left, y + 4, valueX - left - 10, 18)];
                    [[label cell] setLineBreakMode:NSLineBreakByTruncatingTail];
                    [label setToolTip:title];
                    [popup setFrameOrigin:NSMakePoint(valueX, y)];
                    [popup setEnabled:enabled];
                    [view addSubview:label];
                    [view addSubview:popup];
                    y += 32;
                } else {
                    NSButton *button;
                    CUPage *target = nil;

                    for (CUPage *page in [current children]) {
                        if ([page index] == i) {
                            target = page;
                        }
                    }
                    [ref setPage:target];
                    button = [self button:[title stringByAppendingString:@" \u203a"] ref:ref enabled:target != nil];
                    [button setFrameOrigin:NSMakePoint(left - 6, y)];
                    [view addSubview:button];
                    y += 32;
                }
                break;

            case CU_VALUE: {
                NSButton *button = [self button:@"Change\u2026" ref:ref enabled:enabled];
                NSTextField *value = CULabel(CUString(it.value), font);

                label = CULabel(title, font);
                [label setFrame:NSMakeRect(left, y + 5, valueX - left - 10, 18)];
                [[label cell] setLineBreakMode:NSLineBreakByTruncatingTail];
                [label setToolTip:title];
                [value setFrame:NSMakeRect(valueX + 100, y + 5, 180, 18)];
                [[value cell] setLineBreakMode:NSLineBreakByTruncatingHead];
                [value setToolTip:CUString(it.value)];
                [value setTextColor:[NSColor secondaryLabelColor]];
                [value setAutoresizingMask:NSViewWidthSizable];
                [button setFrameOrigin:NSMakePoint(valueX - 6, y)];
                [view addSubview:label];
                [view addSubview:button];
                [view addSubview:value];
                y += 32;
                break;
            }

            default: {
                NSButton *button = [self button:it.dialog ? [title stringByAppendingString:@"\u2026"] : title
                                            ref:ref enabled:enabled];

                [button setFrameOrigin:NSMakePoint(left - 6, y)];
                [view addSubview:button];
                y += 32;
                break;
            }
        }
    }

    {
        NSSize size = [pageScroll contentSize];

        /* controls first at their natural place, then let the page follow the window */
        [view setAutoresizesSubviews:NO];
        [view setFrameSize:NSMakeSize(530, y + 18)];
        [view setAutoresizesSubviews:YES];
        [view setFrameSize:NSMakeSize(MAX(size.width, 530), y + 18)];
        [view setAutoresizingMask:NSViewWidthSizable];
    }
    [pageScroll setDocumentView:view];
    if (keep) {
        [[pageScroll contentView] scrollToPoint:position];
        [pageScroll reflectScrolledClipView:[pageScroll contentView]];
    } else {
        [view scrollPoint:NSZeroPoint];
    }
}

- (void)refresh
{
    CUPage *selected = current;
    NSInteger row;

    if (window == nil || ![window isVisible]) {
        return;
    }
    if (current != nil) {
        NSArray *before = [current children];

        [current update];
        if (![before isEqualToArray:[current children]]) {
            [outline reloadItem:current reloadChildren:YES];
            row = [outline rowForItem:selected];
            if (row >= 0 && row != [outline selectedRow]) {
                [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
            }
        }
    }
    [self showPageKeepingPosition:YES];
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
    [settings openTitle:title in:parent];
}

void CURefreshSettings(void)
{
    [settings refresh];
}
