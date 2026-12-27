/*
 * cocoa_ui.m - Native macOS menu bar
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

#include <unistd.h>

/* ------------------------------------------------------------------ */
/* helpers */

NSString *CUString(const char *text)
{
    NSString *s;

    if (text == NULL) {
        return @"";
    }
    s = [NSString stringWithUTF8String:text];
    if (s == nil) {
        s = [NSString stringWithCString:text encoding:NSISOLatin1StringEncoding];
    }
    return s != nil ? s : @"";
}

char *CUCopy(NSString *string)
{
    return strdup([string UTF8String]);
}

NSTextField *CULabel(NSString *text, NSFont *font)
{
    NSTextField *label = [[NSTextField alloc] initWithFrame:NSZeroRect];

    [label setStringValue:text];
    [label setFont:font];
    [label setBezeled:NO];
    [label setDrawsBackground:NO];
    [label setEditable:NO];
    [label setSelectable:NO];
    [label sizeToFit];
    return label;
}

BOOL CUEditKeyEquivalent(NSEvent *event)
{
    NSUInteger flags = [event modifierFlags] & (NSEventModifierFlagCommand | NSEventModifierFlagShift
                                                | NSEventModifierFlagOption | NSEventModifierFlagControl);
    NSString *key = [[event charactersIgnoringModifiers] lowercaseString];
    SEL action = NULL;

    if (flags != NSEventModifierFlagCommand) {
        return NO;
    }
    if ([key isEqualToString:@"c"]) {
        action = @selector(copy:);
    } else if ([key isEqualToString:@"v"]) {
        action = @selector(paste:);
    } else if ([key isEqualToString:@"x"]) {
        action = @selector(cut:);
    } else if ([key isEqualToString:@"a"]) {
        action = @selector(selectAll:);
    }
    return action != NULL && [NSApp sendAction:action to:nil from:nil];
}

/* the emulator's window handles its shortcuts itself, the others need this */
BOOL CUPauseShortcut(NSEvent *event)
{
    NSUInteger flags = [event modifierFlags];
    NSString *key = [[event charactersIgnoringModifiers] lowercaseString];
    int mod, keychar = cu_hotkey_of("pause-toggle", &mod);
    int pressed = (flags & NSEventModifierFlagCommand ? CU_MOD_CMD : 0)
                  | (flags & NSEventModifierFlagShift ? CU_MOD_SHIFT : 0)
                  | (flags & NSEventModifierFlagOption ? CU_MOD_ALT : 0)
                  | (flags & NSEventModifierFlagControl ? CU_MOD_CTRL : 0);

    if (keychar == 0 || (mod & (CU_MOD_CMD | CU_MOD_CTRL)) == 0 || pressed != mod
        || [key length] != 1 || [key characterAtIndex:0] != keychar) {
        return NO;
    }
    return [event isARepeat] || cu_command(CU_CMD_PAUSE, 0, 0);
}

@implementation CUWindow

- (BOOL)performKeyEquivalent:(NSEvent *)event
{
    if (CURecordShortcut(event) || CUEditKeyEquivalent(event)) {
        return YES;
    }
    if (([event modifierFlags] & NSEventModifierFlagCommand)
        && [[event charactersIgnoringModifiers] isEqualToString:@"w"]) {
        [self performClose:nil];
        return YES;
    }
    return CUPauseShortcut(event) || [super performKeyEquivalent:event];
}

@end

@implementation CUTextField

- (BOOL)performKeyEquivalent:(NSEvent *)event
{
    if ([self currentEditor] != nil && CUEditKeyEquivalent(event)) {
        return YES;
    }
    return [super performKeyEquivalent:event];
}

@end

/* ------------------------------------------------------------------ */
/* menus generated from VICE's menu tree */

static void setShortcut(NSMenuItem *item, int keychar, int keymod)
{
    unichar c = (unichar)keychar;

    if (keychar != 0) {
        [item setKeyEquivalent:[[NSString stringWithCharacters:&c length:1] lowercaseString]];
        [item setKeyEquivalentModifierMask:(keymod & CU_MOD_CMD ? NSEventModifierFlagCommand : 0)
                                           | (keymod & CU_MOD_SHIFT ? NSEventModifierFlagShift : 0)
                                           | (keymod & CU_MOD_ALT ? NSEventModifierFlagOption : 0)
                                           | (keymod & CU_MOD_CTRL ? NSEventModifierFlagControl : 0)];
    }
}

@interface CUItemRef : NSObject
@property (assign) void *menu;
@property (assign) int index;
@property (copy) NSString *title;
@end

@implementation CUItemRef
@end

/* one run of entries: all of a VICE menu, or selected ones */
@interface CUSection : NSObject
@property (assign) void *menu;
@property (strong) NSArray *indices;    /* nil: everything */
@property (assign) BOOL quickScreenshot;
@property (assign) BOOL joined;         /* no separator above */
@property (copy) NSString *submenuTitle;    /* show the entries in a submenu */
@end

@implementation CUSection
@end

@interface CUMenu : NSMenu
@property (strong) NSMutableArray *sections;
@property (assign) BOOL updating;
@end

@implementation CUMenu
@end

@interface CUMenuController : NSObject <NSMenuDelegate>
{
    int trackingDepth;
    NSTimeInterval fullscreenChange;    /* going on until then */
}
@end

static CUMenuController *controller = nil;

static CUMenu *makeMenu(NSString *title)
{
    CUMenu *menu = [[CUMenu alloc] initWithTitle:title];

    [menu setSections:[NSMutableArray array]];
    [menu setAutoenablesItems:NO];
    [menu setDelegate:controller];
    return menu;
}

static void addSection(CUMenu *menu, void *handle, NSArray *indices)
{
    CUSection *section;

    if (handle == NULL || (indices != nil && [indices count] == 0)) {
        return;
    }
    section = [[CUSection alloc] init];
    [section setMenu:handle];
    [section setIndices:indices];
    [[menu sections] addObject:section];
}

@implementation CUMenuController

/* The emulator's window gets the shortcuts through SDL. If AppKit finds them in
 * the menu as well, everything would happen twice, and a switch not at all. */
- (BOOL)comesFromShortcut:(NSMenuItem *)item
{
    NSEvent *event = [NSApp currentEvent];

    return [event type] == NSEventTypeKeyDown && [[item keyEquivalent] length] > 0
        && ([event modifierFlags] & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption))
        && [[[event charactersIgnoringModifiers] lowercaseString] isEqualToString:[item keyEquivalent]]
        && ![[NSApp keyWindow] isKindOfClass:[CUWindow class]];
}

- (void)pick:(NSMenuItem *)sender
{
    CUItemRef *ref = [sender representedObject];

    if ([self comesFromShortcut:sender]) {
        return;
    }
    if (!CUConfirmCommand([ref title])) {
        return;
    }
    if (!cu_request([ref menu], [ref index], [[ref title] UTF8String])) {
        NSBeep();
    }
}

- (void)addEntry:(int)index of:(void *)handle to:(NSMenu *)menu
{
    cu_item_t it;
    NSString *title;
    NSMenuItem *item;
    CUItemRef *ref;

    cu_get(handle, index, &it);
    title = CUString(it.title);

    if (it.kind == CU_SEPARATOR) {
        if ([menu numberOfItems] > 0
            && ![[menu itemAtIndex:[menu numberOfItems] - 1] isSeparatorItem]) {
            [menu addItem:[NSMenuItem separatorItem]];
        }
        return;
    }

    ref = [[CUItemRef alloc] init];
    [ref setMenu:handle];
    [ref setIndex:index];
    [ref setTitle:title];

    if (it.value[0] != 0) {
        NSString *value = CUString(it.value);

        if ([value length] > 48) {
            value = [@"\u2026" stringByAppendingString:[value substringFromIndex:[value length] - 47]];
        }
        title = [NSString stringWithFormat:@"%@: %@", title, value];
    }
    if (it.dialog) {
        title = [title stringByAppendingString:@"\u2026"];
    }

    item = [[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:@""];
    [item setRepresentedObject:ref];
    [item setEnabled:it.enabled != 0];

    if (it.kind == CU_HEADER) {
        [item setEnabled:NO];
    } else if (it.kind == CU_SUBMENU) {
        CUMenu *submenu = makeMenu(title);

        addSection(submenu, it.submenu, nil);
        [item setSubmenu:submenu];
    } else {
        [item setTarget:self];
        [item setAction:@selector(pick:)];
        [item setState:it.checked ? NSControlStateValueOn : NSControlStateValueOff];
        setShortcut(item, it.keychar, it.keymod);
    }
    [menu addItem:item];
}

- (void)menuNeedsUpdate:(NSMenu *)menu
{
    CUSection *section;
    BOOL first = YES;

    if (![menu isKindOfClass:[CUMenu class]] || [(CUMenu *)menu updating]) {
        return;
    }
    [(CUMenu *)menu setUpdating:YES];
    [menu removeAllItems];
    for (section in [(CUMenu *)menu sections]) {
        if (!first && ![section joined]) {
            [menu addItem:[NSMenuItem separatorItem]];
        }
        first = NO;
        if ([section submenuTitle] != nil) {
            NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[section submenuTitle] action:NULL keyEquivalent:@""];
            CUMenu *submenu = makeMenu([section submenuTitle]);

            addSection(submenu, [section menu], [section indices]);
            [item setSubmenu:submenu];
            [menu addItem:item];
            continue;
        }
        if ([section quickScreenshot]) {
            NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Screenshot to Desktop"
                                                          action:@selector(screenshot:) keyEquivalent:@""];
            int mod, keychar = cu_hotkey_of("screenshot-quicksave", &mod);

            setShortcut(item, keychar, mod);
            [item setTarget:self];
            [menu addItem:item];
        }
        if ([section indices] != nil) {
            for (NSNumber *n in [section indices]) {
                [self addEntry:[n intValue] of:[section menu] to:menu];
            }
        } else {
            int i, count = cu_count([section menu]);

            for (i = 0; i < count; i++) {
                [self addEntry:i of:[section menu] to:menu];
            }
        }
    }
    while ([menu numberOfItems] > 0 && [[menu itemAtIndex:[menu numberOfItems] - 1] isSeparatorItem]) {
        [menu removeItemAtIndex:[menu numberOfItems] - 1];
    }
    [(CUMenu *)menu setUpdating:NO];
}

/* The shortcuts are shown here but handled by VICE's own hotkey system */
- (BOOL)menuHasKeyEquivalent:(NSMenu *)menu forEvent:(NSEvent *)event
                      target:(id *)target action:(SEL *)action
{
    return NO;
}

/* If the emulation can't run while a menu is open, don't let the sound loop */
- (void)trackingBegan:(NSNotification *)note
{
    if ([note object] == [NSApp mainMenu] && trackingDepth++ == 0) {
        cu_menu_begin();
    }
}

/* the timer below, only while a menu, a window border or a control is tracked */
- (void)step:(NSTimer *)timer
{
    cocoa_step();
}

- (void)trackingEnded:(NSNotification *)note
{
    if ([note object] == [NSApp mainMenu] && trackingDepth > 0 && --trackingDepth == 0) {
        cu_menu_end();
    }
}

/* AppKit calls the animation of a fullscreen change a live resize too. Drawing the picture
 * for each step of it, and waiting for the display each time, makes it stutter. */
- (void)fullscreenBegan:(NSNotification *)note
{
    fullscreenChange = [NSDate timeIntervalSinceReferenceDate] + 5;
    cu_live_resize(0);
}

- (void)fullscreenEnded:(NSNotification *)note
{
    fullscreenChange = [NSDate timeIntervalSinceReferenceDate] + 0.3;
}

- (void)resizeBegan:(NSNotification *)note
{
    if (!cocoa_switching_fullscreen && [NSDate timeIntervalSinceReferenceDate] > fullscreenChange) {
        cu_live_resize(1);
    }
}

- (void)resizeEnded:(NSNotification *)note
{
    cu_live_resize(0);
}

- (void)about:(id)sender
{
    void *mainMenu = cu_main_menu();
    int i, j;
    cu_item_t it;

    for (i = 0; i < cu_count(mainMenu); i++) {
        cu_get(mainMenu, i, &it);
        if (it.kind == CU_SUBMENU && strcmp(it.title, "Help") == 0) {
            void *help = it.submenu;

            for (j = 0; j < cu_count(help); j++) {
                cu_get(help, j, &it);
                if (strcmp(it.title, "About") == 0) {
                    cu_request(help, j, it.title);
                    return;
                }
            }
        }
    }
}

- (void)screenshot:(id)sender
{
    if ([self comesFromShortcut:sender]) {
        return;
    }
    if (!cu_command(CU_CMD_SCREENSHOT, 0, 0)) {
        NSBeep();
    }
}

/* The Finder and the Dock bring a program to the front that they start. Nobody does it if it's
 * started in the Terminal, and SDL leaves it to them since macOS 14. */
- (void)comeToFront
{
    BOOL visible = NO;

    for (NSWindow *one in [NSApp windows]) {
        visible = visible || ([one isVisible] && ![one isMiniaturized]);
    }
    if (visible && ![NSApp isActive]) {
        [NSApp activateIgnoringOtherApps:YES];
        [self performSelector:@selector(comeToFrontAgain) withObject:nil afterDelay:0.5];
    }
}

/* macOS may refuse it if another program is in use, but not if it's asked to open this one.
 * Only if there's no doubt which process is meant. */
- (void)comeToFrontAgain
{
    NSString *identifier = [[NSBundle mainBundle] bundleIdentifier];

    if (![NSApp isActive] && identifier != nil
        && [[NSRunningApplication runningApplicationsWithBundleIdentifier:identifier] count] == 1) {
        [[NSWorkspace sharedWorkspace] openURL:[[NSBundle mainBundle] bundleURL]];
    }
}

- (void)checkSleep:(NSTimer *)timer
{
    BOOL fullscreen = NO;

    for (NSWindow *one in [NSApp windows]) {
        fullscreen = fullscreen || ([one styleMask] & NSWindowStyleMaskFullScreen) != 0;
    }
    cu_check_sleep([NSApp isActive], fullscreen);
}

- (void)checkForUpdates:(id)sender
{
    CUCheckForUpdates();
}

- (void)settings:(id)sender
{
    CUShowSettings();
}

@end

NSMenu *CUMenuOf(void *handle, NSString *title)
{
    CUMenu *menu = makeMenu(title);

    addSection(menu, handle, nil);
    return menu;
}

/* ------------------------------------------------------------------ */
/* menu bar */

static NSMenuItem *addPlain(NSMenu *menu, NSString *title, SEL action, NSString *key, NSUInteger mask, id target)
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];

    [item setKeyEquivalentModifierMask:mask];
    [item setTarget:target];
    [menu addItem:item];
    return item;
}

static void addToBar(NSMenu *bar, NSMenu *menu)
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[menu title] action:NULL keyEquivalent:@""];

    [item setSubmenu:menu];
    [bar addItem:item];
}

/* Indices of the main menu entries whose title starts with one of the names, in
 * the order of the names. They are taken out of the pool. */
static NSArray *take(void *mainMenu, NSMutableArray *pool, NSArray *names)
{
    NSMutableArray *result = [NSMutableArray array];

    for (NSString *name in names) {
        for (NSNumber *n in [pool copy]) {
            cu_item_t it;

            cu_get(mainMenu, [n intValue], &it);
            if ([CUString(it.title) hasPrefix:name]) {
                [result addObject:n];
                [pool removeObject:n];
            }
        }
    }
    return result;
}

static void *takeSubmenu(void *mainMenu, NSMutableArray *pool, NSString *name)
{
    NSArray *found = take(mainMenu, pool, [NSArray arrayWithObject:name]);
    cu_item_t it;

    if ([found count] == 0) {
        return NULL;
    }
    cu_get(mainMenu, [[found objectAtIndex:0] intValue], &it);
    return it.submenu;
}

/* find an entry by the start of its title */
static int findEntry(void *menu, const char *title, cu_item_t *it)
{
    int i;

    for (i = 0; i < cu_count(menu); i++) {
        cu_get(menu, i, it);
        if (strncmp(it->title, title, strlen(title)) == 0) {
            return i;
        }
    }
    return -1;
}

/* screenshots are three levels down in VICE's own menu */
static void addScreenshots(CUMenu *menu, void *mainMenu)
{
    cu_item_t it;
    void *shots;
    int png;

    if (findEntry(mainMenu, "Save media file", &it) < 0
        || findEntry(it.submenu, "Create screenshot", &it) < 0) {
        return;
    }
    shots = it.submenu;
    png = findEntry(shots, "Save PNG", &it);
    if (png >= 0) {
        CUSection *section;

        addSection(menu, shots, [NSArray arrayWithObject:[NSNumber numberWithInt:png]]);
        section = [[menu sections] lastObject];
        [section setQuickScreenshot:YES];
    }
}

static void buildMenuBar(void)
{
    void *mainMenu = cu_main_menu();
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@""];
    NSMutableArray *pool = [NSMutableArray array];
    NSString *name = [[NSProcessInfo processInfo] processName];
    NSMenu *app, *window;
    CUMenu *menu;
    void *driveMenu;
    NSMutableArray *driveSettings = [NSMutableArray array];
    int i;

    for (i = 0; i < cu_count(mainMenu); i++) {
        [pool addObject:[NSNumber numberWithInt:i]];
    }

    /* application */
    app = [[NSMenu alloc] initWithTitle:@"VICE"];
    addPlain(app, @"About VICE", @selector(about:), @"", 0, controller);
    addPlain(app, @"Check for Updates\u2026", @selector(checkForUpdates:), @"", 0, controller);
    [app addItem:[NSMenuItem separatorItem]];
    addPlain(app, @"Settings\u2026", @selector(settings:), @",", NSEventModifierFlagCommand, controller);
    [app addItem:[NSMenuItem separatorItem]];
    addPlain(app, @"Hide VICE", @selector(hide:), @"h", NSEventModifierFlagCommand, NSApp);
    addPlain(app, @"Hide Others", @selector(hideOtherApplications:), @"", 0, NSApp);
    addPlain(app, @"Show All", @selector(unhideAllApplications:), @"", 0, NSApp);
    [app addItem:[NSMenuItem separatorItem]];
    addPlain(app, [@"Quit " stringByAppendingString:name], @selector(terminate:), @"q", NSEventModifierFlagCommand, NSApp);
    addToBar(bar, app);
    take(mainMenu, pool, [NSArray arrayWithObject:@"Quit emulator"]);

    /* File */
    menu = makeMenu(@"File");
    addSection(menu, mainMenu, take(mainMenu, pool, [NSArray arrayWithObjects:@"Autostart image", @"Load PSID file", nil]));
    addSection(menu, mainMenu, take(mainMenu, pool, [NSArray arrayWithObjects:@"Tape", @"Cartridge", @"Printer", nil]));
    addScreenshots(menu, mainMenu);
    addSection(menu, mainMenu, take(mainMenu, pool, [NSArray arrayWithObject:@"Save media file"]));
    addToBar(bar, menu);

    /* disk images and drive settings */
    menu = makeMenu(@"Drive");
    driveMenu = takeSubmenu(mainMenu, pool, @"Drive");
    if (driveMenu != NULL) {
        NSMutableArray *images = [NSMutableArray array];
        BOOL inSettings = NO;
        cu_item_t it;

        /* everything from "Drive 8 settings" on goes to the Settings menu,
         * except for the fliplist, which is a list of disk images */
        for (i = 0; i < cu_count(driveMenu); i++) {
            NSNumber *n = [NSNumber numberWithInt:i];

            cu_get(driveMenu, i, &it);
            if (strncmp(it.title, "Drive 8 settings", 16) == 0) {
                inSettings = YES;
            }
            [strncmp(it.title, "Fliplist", 8) == 0 || !inSettings ? images : driveSettings addObject:n];
        }
        addSection(menu, driveMenu, images);
    }
    if ([[menu sections] count] > 0) {
        addToBar(bar, menu);
    }

    /* VSID only */
    menu = makeMenu(@"Tune");
    addSection(menu, mainMenu, take(mainMenu, pool, [NSArray arrayWithObjects:@"Next tune", @"Previous tune", @"Select tune", @"Default tune", nil]));
    addSection(menu, mainMenu, take(mainMenu, pool, [NSArray arrayWithObject:@"Override PSID"]));
    if ([[menu sections] count] > 0) {
        addToBar(bar, menu);
    }

    menu = makeMenu(@"Edit");
    addSection(menu, takeSubmenu(mainMenu, pool, @"Edit"), nil);
    if ([[menu sections] count] > 0) {
        addToBar(bar, menu);
    }

    menu = makeMenu(@"Machine");
    {
        NSArray *entry = take(mainMenu, pool, [NSArray arrayWithObject:@"Reset"]);

        if ([entry count] > 0) {
            NSMutableArray *common = [NSMutableArray array];
            cu_item_t it, sub;

            /* the frequently used ones directly, the drives in a submenu */
            cu_get(mainMenu, [[entry objectAtIndex:0] intValue], &it);
            for (i = 0; i < cu_count(it.submenu); i++) {
                cu_get(it.submenu, i, &sub);
                if (sub.kind == CU_SEPARATOR) {
                    break;
                }
                [common addObject:[NSNumber numberWithInt:i]];
            }
            addSection(menu, it.submenu, common);
            addSection(menu, mainMenu, entry);
        }
    }
    addSection(menu, mainMenu, take(mainMenu, pool, [NSArray arrayWithObjects:@"Pause", @"Advance Frame", @"Speed settings", nil]));
    addSection(menu, mainMenu, take(mainMenu, pool, [NSArray arrayWithObjects:@"Monitor", @"Action on CPU JAM", nil]));
    addToBar(bar, menu);

    menu = makeMenu(@"Snapshot");
    addSection(menu, takeSubmenu(mainMenu, pool, @"Snapshot"), nil);
    if ([[menu sections] count] > 0) {
        addToBar(bar, menu);
    }

    menu = makeMenu(@"View");
    addSection(menu, mainMenu, take(mainMenu, pool, [NSArray arrayWithObjects:@"Statusbar", @"Virtual keyboard", nil]));
    addSection(menu, takeSubmenu(mainMenu, pool, @"Video settings"), nil);
    if ([[menu sections] count] > 0) {
        addToBar(bar, menu);
    }

    {
        void *help = takeSubmenu(mainMenu, pool, @"Help");

        /* everything that's left */
        menu = makeMenu(@"Settings");
        addSection(menu, mainMenu, take(mainMenu, pool, [NSArray arrayWithObject:@"Machine settings"]));
        if (driveMenu != NULL && [driveSettings count] > 0) {
            addSection(menu, driveMenu, driveSettings);
            [[[menu sections] lastObject] setSubmenuTitle:@"Drive settings"];
            [[[menu sections] lastObject] setJoined:YES];
        }
        {
            NSArray *sound = take(mainMenu, pool, [NSArray arrayWithObjects:@"SID settings", @"Sound settings", @"Sampler settings", nil]);

            if ([sound count] > 0) {
                addSection(menu, mainMenu, sound);
                [[[menu sections] lastObject] setJoined:YES];
            }
        }
        addSection(menu, mainMenu, [pool copy]);
        addToBar(bar, menu);

        window = [[NSMenu alloc] initWithTitle:@"Window"];
        addPlain(window, @"Minimize", @selector(performMiniaturize:), @"", 0, nil);
        addPlain(window, @"Zoom", @selector(performZoom:), @"", 0, nil);
        [window addItem:[NSMenuItem separatorItem]];
        addPlain(window, @"Bring All to Front", @selector(arrangeInFront:), @"", 0, NSApp);
        addToBar(bar, window);

        menu = makeMenu(@"Help");
        addSection(menu, help, nil);
        addToBar(bar, menu);
    }

    [NSApp setMainMenu:bar];
    [NSApp setWindowsMenu:window];
}

/* ------------------------------------------------------------------ */

BOOL CUAsk(NSString *question, NSString *info, NSString *button)
{
    NSAlert *alert = [[NSAlert alloc] init];
    BOOL result;

    [alert setMessageText:question];
    [alert setInformativeText:info];
    [alert addButtonWithTitle:button];
    [alert addButtonWithTitle:@"Cancel"];
    cu_modal_begin();
    result = [alert runModal] == NSAlertFirstButtonReturn;
    cu_modal_end();
    return result;
}

BOOL CUConfirmCommand(NSString *title)
{
    static const struct {
        const char *title, *question, *info, *button;
    } commands[] = {
        { "Restore default settings", "Restore the default settings?", "All settings of this emulator are changed.", "Restore" },
        { "Load default hotkeys", "Restore the default shortcuts?",
          "The shortcuts you have set for this emulator are removed.", "Restore" },
        { "Clear hotkeys", "Remove all shortcuts?", "No command of this emulator will have a shortcut.", "Remove" },
        { "Load default joystick map", "Restore the default controller map?",
          "What you have set for the buttons and axes of the controllers is replaced.", "Restore" },
        { "Clear fliplist", "Clear the fliplist?", "The disk images themselves are not deleted.", "Clear" },
    };
    size_t i;

    for (i = 0; i < sizeof commands / sizeof commands[0]; i++) {
        if ([title isEqualToString:CUString(commands[i].title)]) {
            return CUAsk(CUString(commands[i].question), CUString(commands[i].info), CUString(commands[i].button));
        }
    }
    return YES;
}

int co_confirm(const char *command)
{
    CU_MAIN_RESULT(int, co_confirm(command))
    @autoreleasepool {
        return CUConfirmCommand(CUString(command)) ? 1 : 0;
    }
}

/* what is offered where the SID is chosen: the models, and below them everything else */
static void *sidMenu(int *model)
{
    cu_item_t it;
    int i = findEntry(cu_main_menu(), "SID settings", &it);

    if (i < 0) {
        return NULL;
    }
    *model = findEntry(it.submenu, "SID Model", &it);
    findEntry(cu_main_menu(), "SID settings", &it);
    return it.submenu;
}

NSMenu *CUSidMenu(void)
{
    int model = -1, i;
    void *handle = sidMenu(&model);
    NSMutableArray *others = [NSMutableArray array];
    CUMenu *menu = makeMenu(@"SID");
    cu_item_t it;

    if (handle == NULL || model < 0) {
        return menu;
    }
    for (i = 0; i < cu_count(handle); i++) {
        if (i != model) {
            [others addObject:[NSNumber numberWithInt:i]];
        }
    }
    cu_get(handle, model, &it);
    addSection(menu, it.submenu, nil);
    addSection(menu, handle, others);
    [controller menuNeedsUpdate:menu];
    return menu;
}

NSString *CUSidName(void)
{
    int model = -1;
    void *handle = sidMenu(&model);
    cu_item_t it;

    if (handle == NULL || model < 0) {
        return @"SID";
    }
    cu_get(handle, model, &it);
    return CUString(it.value);
}

/* ------------------------------------------------------------------ */

@interface CUBlockRunner : NSObject
@end

@implementation CUBlockRunner

+ (void)run:(void (^)(void))block
{
    block();
}

@end

NSMenu *CUOpenMenu = nil;

/* the emulation has something to ask */
void co_close_menus(void)
{
    [[NSApp mainMenu] cancelTracking];
    [CUOpenMenu cancelTracking];
}

static void runBlock(void *block)
{
    ((__bridge void (^)(void))block)();
}

void CUOnMain(void (^block)(void))
{
    if ([NSThread isMainThread]) {
        cocoa_on_host(runBlock, (__bridge void *)block);
        return;
    }
    /* the main thread may be waiting for the emulation */
    cu_yield_begin();
    [CUBlockRunner performSelectorOnMainThread:@selector(run:) withObject:[block copy] waitUntilDone:YES];
    cu_yield_end();
}

/* While a dialog is open the emulation stands still, so another program that wants to
 * start something in this emulator would get no answer. The dialog is cancelled then. */
@interface CUModalWatch : NSObject
@end

@implementation CUModalWatch

+ (void)look:(NSTimer *)timer
{
    NSWindow *modal = [NSApp modalWindow];

    if (modal == nil || !cu_start_waiting()) {
        return;
    }
    if ([modal isKindOfClass:[NSSavePanel class]]) {
        [(NSSavePanel *)modal cancel:nil];
        return;
    }
    [NSApp stopModalWithCode:NSModalResponseAbort];
    /* the loop only looks after an event */
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0
                                       timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:NO];
}

@end

void co_watch_modal(int on)
{
    static NSTimer *timer = nil;

    @autoreleasepool {
        [timer invalidate];
        timer = nil;
        if (on) {
            timer = [NSTimer timerWithTimeInterval:0.25 target:[CUModalWatch class] selector:@selector(look:)
                                          userInfo:nil repeats:YES];
            [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSModalPanelRunLoopMode];
        }
    }
}

void co_run_loop(void (*poll)(void))
{
    NSTimeInterval polled = 0;

    for (;;) {
        @autoreleasepool {
            NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]
                                                   inMode:NSDefaultRunLoopMode dequeue:YES];

            if (event != nil) {
                [NSApp sendEvent:event];
            }
            if ([NSDate timeIntervalSinceReferenceDate] - polled > 0.015) {
                poll();
                polled = [NSDate timeIntervalSinceReferenceDate];
            }
        }
    }
}

/* ------------------------------------------------------------------ */

void co_show_manual(void)
{
    @autoreleasepool {
        NSString *path = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"manual/vice.html"];

        if (![[NSFileManager defaultManager] fileExistsAtPath:path]
            || ![[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:path]]) {
            co_sb_note("The manual could not be opened");
        }
    }
}

void (*co_ready_hook)(void) = NULL;

void co_ui_ready(void)
{
    @autoreleasepool {
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];

        if (controller != nil) {
            return;
        }
        controller = [[CUMenuController alloc] init];
        [nc addObserver:controller selector:@selector(trackingBegan:)
                   name:NSMenuDidBeginTrackingNotification object:nil];
        [nc addObserver:controller selector:@selector(trackingEnded:)
                   name:NSMenuDidEndTrackingNotification object:nil];
        [nc addObserver:controller selector:@selector(resizeBegan:)
                   name:NSWindowWillStartLiveResizeNotification object:nil];
        [nc addObserver:controller selector:@selector(resizeEnded:)
                   name:NSWindowDidEndLiveResizeNotification object:nil];
        [nc addObserver:controller selector:@selector(fullscreenBegan:)
                   name:NSWindowWillEnterFullScreenNotification object:nil];
        [nc addObserver:controller selector:@selector(fullscreenBegan:)
                   name:NSWindowWillExitFullScreenNotification object:nil];
        [nc addObserver:controller selector:@selector(fullscreenEnded:)
                   name:NSWindowDidEnterFullScreenNotification object:nil];
        [nc addObserver:controller selector:@selector(fullscreenEnded:)
                   name:NSWindowDidExitFullScreenNotification object:nil];
        [[NSRunLoop mainRunLoop] addTimer:[NSTimer timerWithTimeInterval:0.001 target:controller selector:@selector(step:)
                                                                userInfo:nil repeats:YES]
                                  forMode:NSEventTrackingRunLoopMode];
        buildMenuBar();
        [[NSRunLoop mainRunLoop] addTimer:[NSTimer timerWithTimeInterval:5 target:controller selector:@selector(checkSleep:)
                                                                userInfo:nil repeats:YES]
                                  forMode:NSRunLoopCommonModes];
        CUStartUpdateCheck();
        if (getppid() != 1) {
            [controller performSelector:@selector(comeToFront) withObject:nil afterDelay:0.3];
        }
        if (co_ready_hook != NULL) {
            co_ready_hook();
        }
    }
}

void co_state_changed(void)
{
    CU_MAIN_NOW(co_state_changed())
    @autoreleasepool {
        CURefreshSettings();
        CURefreshLevels();
        CURefreshJoystick();
    }
}

/* The places of the emulator windows are kept like those of all other windows, not in the
 * settings file: that's only written if a setting was changed. */
static NSString *placeKey(int number)
{
    return number > 0 ? [NSString stringWithFormat:@"VICEEmulatorWindow%d", number] : @"VICEEmulatorWindow";
}

int co_load_place(int number, int *place)
{
    @autoreleasepool {
        NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:placeKey(number)];
        NSUInteger i;

        if ([saved count] != 4) {
            return 0;
        }
        for (i = 0; i < 4; i++) {
            place[i] = [[saved objectAtIndex:i] intValue];
        }
        return place[2] > 0 && place[3] > 0;
    }
}

void co_save_place(int number, const int *place)
{
    @autoreleasepool {
        NSMutableArray *values = [NSMutableArray array];
        int i;

        for (i = 0; i < 4; i++) {
            [values addObject:[NSNumber numberWithInt:place[i]]];
        }
        [[NSUserDefaults standardUserDefaults] setObject:values forKey:placeKey(number)];
        [[NSUserDefaults standardUserDefaults] synchronize];
    }
}

int co_window_fullscreen(void *nswindow)
{
    NSWindow *window = (__bridge NSWindow *)nswindow;

    return ([window styleMask] & NSWindowStyleMaskFullScreen) != 0;
}

void co_shutdown(void)
{
    if (controller != nil) {
        [[NSNotificationCenter defaultCenter] removeObserver:controller];
    }
}
