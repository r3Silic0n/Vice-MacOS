/*
 * cocoa_update.m - Looks for a newer version of VICE for macOS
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

/* Asks GitHub for the latest release, at most once a day. Nothing is sent but the request,
 * and nothing is installed: the window leads to the web site. */

static NSString *const feed = @"https://api.github.com/repos/r3Silic0n/Vice-MacOS/releases/latest";
static NSString *const site = @"https://r3silic0n.github.io/vice/";

#define DAY (24 * 60 * 60)

/* the same for all emulators */
static NSUserDefaults *shared(void)
{
    static NSUserDefaults *defaults = nil;

    if (defaults == nil) {
        defaults = [[NSUserDefaults alloc] initWithSuiteName:@"com.r3silic0n.vice"];
    }
    return defaults;
}

int cu_update_enabled(void)
{
    @autoreleasepool {
        return ![shared() boolForKey:@"UpdateCheckOff"];
    }
}

void cu_update_enable(int on)
{
    @autoreleasepool {
        [shared() setBool:!on forKey:@"UpdateCheckOff"];
        [shared() synchronize];
    }
}

static NSDate *dateFrom(id text)
{
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];

    if (![text isKindOfClass:[NSString class]]) {
        return nil;
    }
    [formatter setLocale:[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"]];
    [formatter setTimeZone:[NSTimeZone timeZoneWithAbbreviation:@"GMT"]];
    [formatter setDateFormat:@"yyyy-MM-dd'T'HH:mm:ss'Z'"];
    return [formatter dateFromString:text];
}

/* "v3.11-271226.3" is 271226.3 */
static NSString *numberOf(NSString *tag)
{
    return [[tag componentsSeparatedByString:@"-"] lastObject];
}

/* The numbers are dates with the day first, so they can't be compared by size. A release is
 * newer if it isn't this build, and was published after this build was made. */
static BOOL isNewer(NSString *tag, NSDate *published, NSString *build, NSDate *made)
{
    NSString *number = numberOf(tag);

    if (published == nil || made == nil || [number length] == 0 || [number isEqualToString:build]
        || [build hasPrefix:[number stringByAppendingString:@"."]]) {
        return NO;
    }
    return [published compare:made] == NSOrderedDescending;
}

/* the description of a release is Markdown */
static NSString *plainText(id body)
{
    NSMutableArray *lines = [NSMutableArray array];

    if (![body isKindOfClass:[NSString class]]) {
        return @"";
    }
    body = [body stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    for (NSString *raw in [body componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

        while ([line hasPrefix:@"#"]) {
            line = [line substringFromIndex:1];
        }
        line = [line stringByReplacingOccurrencesOfString:@"**" withString:@""];
        line = [line stringByReplacingOccurrencesOfString:@"`" withString:@""];
        if ([line hasPrefix:@"- "] || [line hasPrefix:@"* "]) {
            line = [@"\u2022 " stringByAppendingString:[line substringFromIndex:2]];
        }
        line = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([line length] > 0 || [[lines lastObject] length] > 0) {
            [lines addObject:line];
        }
    }
    return [[lines componentsJoinedByString:@"\n"] stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

@interface CUUpdater : NSObject <NSWindowDelegate>
{
    NSWindow *window;
    NSString *found;            /* tag of the new version */
    NSString *title;
    NSString *details;
    NSString *notes;
    BOOL asked;                 /* from the menu: tell the result in any case */
    BOOL busy;
}
- (void)checkAsked:(BOOL)byUser;
- (void)take:(NSData *)data error:(NSString *)error;
@end

@implementation CUUpdater

- (void)start
{
    NSDate *last = [shared() objectForKey:@"UpdateLastCheck"];
    NSTimeInterval passed = last != nil ? -[last timeIntervalSinceNow] : DAY;

    if (cu_update_enabled() && (passed >= DAY || passed < 0)) {
        [self checkAsked:NO];
    }
}

- (void)checkAsked:(BOOL)byUser
{
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:feed]
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
    NSURLSession *session;

    asked = asked || byUser;
    if (busy) {
        return;
    }
    busy = YES;
    /* before the answer: several emulators may be started one after the other */
    [shared() setObject:[NSDate date] forKey:@"UpdateLastCheck"];
    [shared() synchronize];
    [request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    session = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration ephemeralSessionConfiguration]
                                            delegate:nil delegateQueue:[NSOperationQueue mainQueue]];
    [[session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)response statusCode] : 0;

        [self take:error == nil && status == 200 ? data : nil
             error:error != nil ? [error localizedDescription] : [NSString stringWithFormat:@"The server answered %d.", (int)status]];
    }] resume];
    [session finishTasksAndInvalidate];
}

- (void)take:(NSData *)data error:(NSString *)error
{
    id release = data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    id tag = [release isKindOfClass:[NSDictionary class]] ? [release objectForKey:@"tag_name"] : nil;
    NSString *build = CUString(co_build());
    NSDate *made = dateFrom([[NSBundle mainBundle] objectForInfoDictionaryKey:@"VICEBuildDate"]);
    NSDate *published;
    BOOL byUser = asked;

    busy = NO;
    asked = NO;
    if (![tag isKindOfClass:[NSString class]]) {
        if (byUser) {
            [self tell:@"The latest version could not be found out"
                  more:data != nil ? @"The answer of the server was not understood." : error];
        }
        return;
    }
    published = dateFrom([release objectForKey:@"published_at"]);
    if (!isNewer(tag, published, build, made)) {
        if (byUser) {
            [self tell:@"You have the newest version" more:[NSString stringWithFormat:@"This is build %@.", build]];
        }
        return;
    }
    if (!byUser && [[shared() stringForKey:@"UpdateSkipped"] isEqualToString:tag]) {
        return;
    }
    found = tag;
    details = [NSString stringWithFormat:@"Build %@ was released on %@. You have build %@.", numberOf(tag),
               [NSDateFormatter localizedStringFromDate:published dateStyle:NSDateFormatterLongStyle
                                              timeStyle:NSDateFormatterNoStyle], build];
    notes = plainText([release objectForKey:@"body"]);
    title = @"A new version of VICE for macOS is available";
    [self showWhenPossible];
}

/* only this, in a window that doesn't stop the emulation */
- (void)tell:(NSString *)what more:(NSString *)more
{
    found = nil;
    title = what;
    details = more;
    notes = @"";
    [self show];
}

/* not over a game in fullscreen, nor while another dialog is open */
- (void)showWhenPossible
{
    for (NSWindow *one in [NSApp windows]) {
        if (([one styleMask] & NSWindowStyleMaskFullScreen) != 0) {
            [self performSelector:@selector(showWhenPossible) withObject:nil afterDelay:30];
            return;
        }
    }
    if (cu_modal_active()) {
        [self performSelector:@selector(showWhenPossible) withObject:nil afterDelay:5];
        return;
    }
    [self show];
}

- (NSButton *)button:(NSString *)title action:(SEL)action x:(CGFloat)x width:(CGFloat)width to:(NSView *)view
{
    NSButton *button = [[NSButton alloc] initWithFrame:NSMakeRect(x, 14, width, 30)];

    [button setTitle:title];
    [button setBezelStyle:NSBezelStyleRounded];
    [button setTarget:self];
    [button setAction:action];
    [view addSubview:button];
    return button;
}

- (void)show
{
    CGFloat text = [notes length] > 0 ? 170 : 0;
    NSRect rect = NSMakeRect(0, 0, 540, 168 + text);
    NSView *view = [[NSView alloc] initWithFrame:rect];
    NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(20, NSHeight(rect) - 84, 64, 64)];
    NSTextField *label;
    NSButton *automatic;

    [window close];
    window = [[CUWindow alloc] initWithContentRect:rect styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                           backing:NSBackingStoreBuffered defer:NO];
    [window setReleasedWhenClosed:NO];
    [window setDelegate:self];
    [window setTitle:@"Software Update"];

    [icon setImage:[NSApp applicationIconImage]];
    [view addSubview:icon];
    label = CULabel(title, [NSFont boldSystemFontOfSize:14]);
    [label setFrame:NSMakeRect(100, NSHeight(rect) - 44, 420, 20)];
    [view addSubview:label];
    label = CULabel(details, [NSFont systemFontOfSize:12]);
    [[label cell] setWraps:YES];
    [label setFrame:NSMakeRect(100, NSHeight(rect) - 84, 420, 34)];
    [view addSubview:label];

    if (text > 0) {
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(100, 88, 420, text - 10)];
        NSTextView *field = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, text - 10)];

        [field setEditable:NO];
        [field setFont:[NSFont systemFontOfSize:12]];
        [field setString:notes];
        [field setTextContainerInset:NSMakeSize(4, 6)];
        [field setAutoresizingMask:NSViewWidthSizable];
        [scroll setHasVerticalScroller:YES];
        [scroll setBorderType:NSBezelBorder];
        [scroll setDocumentView:field];
        [view addSubview:scroll];
    }

    automatic = [[NSButton alloc] initWithFrame:NSMakeRect(98, 56, 420, 22)];
    [automatic setButtonType:NSButtonTypeSwitch];
    [automatic setTitle:@"Look for new versions automatically"];
    [automatic setState:cu_update_enabled() ? NSControlStateValueOn : NSControlStateValueOff];
    [automatic setTarget:self];
    [automatic setAction:@selector(automaticUsed:)];
    [view addSubview:automatic];

    if (found != nil) {
        [self button:@"Skip This Version" action:@selector(skipUsed:) x:94 width:150 to:view];
        [self button:@"Later" action:@selector(laterUsed:) x:306 width:96 to:view];
        [[self button:@"Download\u2026" action:@selector(downloadUsed:) x:404 width:122 to:view] setKeyEquivalent:@"\r"];
    } else {
        [[self button:@"OK" action:@selector(laterUsed:) x:430 width:96 to:view] setKeyEquivalent:@"\r"];
    }

    [window setContentView:view];
    [window center];
    /* the keyboard stays with the emulator */
    [window orderFront:nil];
}

- (void)automaticUsed:(NSButton *)sender
{
    cu_update_enable([sender state] == NSControlStateValueOn);
    CURefreshSettings();
}

- (void)skipUsed:(id)sender
{
    [shared() setObject:found forKey:@"UpdateSkipped"];
    [shared() synchronize];
    [window close];
}

- (void)laterUsed:(id)sender
{
    [window close];
}

- (void)downloadUsed:(id)sender
{
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:site]];
    [window close];
}

@end

static CUUpdater *updater(void)
{
    static CUUpdater *only = nil;

    if (only == nil) {
        only = [[CUUpdater alloc] init];
    }
    return only;
}

void CUCheckForUpdates(void)
{
    [updater() checkAsked:YES];
}

/* a moment after the start, so that nothing gets slower */
void CUStartUpdateCheck(void)
{
    [updater() performSelector:@selector(start) withObject:nil afterDelay:10];
}
