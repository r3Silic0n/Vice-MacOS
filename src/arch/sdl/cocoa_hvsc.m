/*
 * cocoa_hvsc.m - Finds, downloads and installs the High Voltage SID Collection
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

/* Only linked into VSID, by cocoa_player.m */

#import "cocoa_hvsc.h"
#import "cocoa_private.h"
#include "cocoa_vsid.h"

/* the archives are called HVSC_85-all-of-them.7z or HVSC_85-all-of-it.7z */
#define OLDEST_VERSION 84
#define NEWEST_VERSION 99

static NSArray *pages(void)
{
    const char *test = getenv("VICE_HVSC_MIRROR");

    return test != NULL ? [NSArray arrayWithObject:CUString(test)] : [NSArray arrayWithObjects:
        @"https://hvsc.c64.org/downloads", @"https://www.hvsc.c64.org/downloads", @"https://hvsc.de/downloads", nil];
}

static NSArray *mirrors(void)
{
    const char *test = getenv("VICE_HVSC_MIRROR");

    return test != NULL ? [NSArray arrayWithObject:CUString(test)] : [NSArray arrayWithObjects:
        @"https://hvsc.c64.org/download/", @"https://hvsc.brona.dk/HVSC/", @"https://kohina.duckdns.org/HVSC/",
        @"https://hafnium.prg.dtu.dk/HVSC/", @"https://www.prosonix.co.uk/hvsc/", nil];
}

@interface CUHvsc () <NSURLSessionDownloadDelegate>
@end

@implementation CUHvsc
{
    __weak id<CUHvscOwner> owner;
    NSString *root;
    BOOL busy, onlyNewer;
    int job;                        /* late answers of a cancelled one are ignored */
    NSString *target;               /* the collection goes there */
    NSString *archive, *unpacked;
    BOOL ownArchive;                /* downloaded, to be deleted */
    int version;                    /* what is being downloaded */
    NSUInteger step;                /* page, or address that is tried */
    NSMutableArray *addresses;
    NSURLSession *session;
    NSTask *tar;
}

/* the folder with the music itself, whichever folder of the collection was chosen */
static NSString *musicFolder(NSString *path)
{
    BOOL isDir = NO;

    for (NSString *try in [NSArray arrayWithObjects:path, [path stringByAppendingPathComponent:@"C64Music"],
                           [path stringByDeletingLastPathComponent], nil]) {
        if ([[NSFileManager defaultManager] fileExistsAtPath:[try stringByAppendingPathComponent:@"MUSICIANS"] isDirectory:&isDir]
            && isDir) {
            return try;
        }
    }
    return nil;
}

- (id)initWithOwner:(id<CUHvscOwner>)who
{
    if ((self = [super init]) != nil) {
        NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:@"HVSCRoot"];

        owner = who;
        root = musicFolder([saved length] > 0 ? saved : [NSHomeDirectory() stringByAppendingPathComponent:@"Music/C64Music"]);
        cu_hvsc_open([root fileSystemRepresentation]);
    }
    return self;
}

- (NSString *)root
{
    return root;
}

- (BOOL)available
{
    return root != nil;
}

- (BOOL)busy
{
    return busy;
}

- (void)use:(NSString *)path
{
    root = path;
    [[NSUserDefaults standardUserDefaults] setObject:path forKey:@"HVSCRoot"];
    cu_hvsc_open([path fileSystemRepresentation]);
    [owner hvscChanged];
}

- (void)finish:(NSString *)text
{
    NSFileManager *fm = [NSFileManager defaultManager];

    busy = NO;
    job++;
    [session invalidateAndCancel];
    session = nil;
    tar = nil;
    if (unpacked != nil) {
        [fm removeItemAtPath:unpacked error:NULL];
        unpacked = nil;
    }
    if (ownArchive && archive != nil) {
        [fm removeItemAtPath:archive error:NULL];
    }
    archive = nil;
    ownArchive = NO;
    [owner hvscProgress:0 text:text];
}

- (void)cancel
{
    if (busy) {
        NSTask *running = tar;

        job++;
        if ([running isRunning]) {
            [running terminate];
            [running waitUntilExit];
        }
        [self finish:@"Cancelled"];
    }
}

- (NSString *)chooseDirectory:(NSString *)prompt message:(NSString *)message from:(NSString *)from
{
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    NSString *result = nil;

    [panel setCanChooseFiles:NO];
    [panel setCanChooseDirectories:YES];
    [panel setCanCreateDirectories:YES];
    [panel setPrompt:prompt];
    [panel setMessage:message];
    if (from != nil) {
        [panel setDirectoryURL:[NSURL fileURLWithPath:from]];
    }
    cu_modal_begin();
    if ([panel runModal] == NSModalResponseOK) {
        result = [[panel URL] path];
    }
    cu_modal_end();
    return result;
}

/* where a collection is installed, nil: cancelled */
- (NSString *)chooseTarget
{
    NSAlert *alert;
    NSInteger answer;

    if (root == nil) {
        NSString *parent = [self chooseDirectory:@"Install Here" message:@"The folder \u201cC64Music\u201d is made in the folder you choose."
                                            from:[NSHomeDirectory() stringByAppendingPathComponent:@"Music"]];

        return [parent stringByAppendingPathComponent:@"C64Music"];
    }
    alert = [[NSAlert alloc] init];
    [alert setMessageText:@"Replace the collection?"];
    [alert setInformativeText:[NSString stringWithFormat:
        @"The new version takes the place of \u201c%@\u201d. The present folder is moved to the Trash, "
         "together with everything you may have added to it.", root]];
    [alert addButtonWithTitle:@"Replace"];
    [alert addButtonWithTitle:@"Cancel"];
    cu_modal_begin();
    answer = [alert runModal];
    cu_modal_end();
    return answer == NSAlertFirstButtonReturn ? root : nil;
}

- (void)chooseFolder
{
    NSString *path = [self chooseDirectory:@"Choose" message:@"The folder of the collection, usually \u201cC64Music\u201d" from:root];

    if (path == nil || busy) {
        return;
    }
    if (musicFolder(path) == nil) {
        [owner hvscProgress:0 text:@"This is not the folder of HVSC: there is no \u201cMUSICIANS\u201d in it"];
        return;
    }
    [self use:musicFolder(path)];
}

- (void)chooseArchive
{
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    NSString *path = nil;

    if (busy) {
        return;
    }
    [panel setAllowedFileTypes:[NSArray arrayWithObjects:@"7z", @"zip", nil]];
    [panel setMessage:@"The complete collection, for example HVSC_85-all-of-them.7z"];
    cu_modal_begin();
    if ([panel runModal] == NSModalResponseOK) {
        path = [[panel URL] path];
    }
    cu_modal_end();
    if (path != nil && (target = [self chooseTarget]) != nil) {
        busy = YES;
        ownArchive = NO;
        [self unpack:path];
    }
}

/* ---- looking for the archive ---- */

- (void)download:(BOOL)newer
{
    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];

    if (busy) {
        return;
    }
    if (root == nil && (target = [self chooseTarget]) == nil) {
        return;
    }
    busy = YES;
    onlyNewer = newer;
    step = 0;
    addresses = nil;
    [configuration setHTTPAdditionalHeaders:[NSDictionary dictionaryWithObject:@"VICE-macOS" forKey:@"User-Agent"]];
    [configuration setTimeoutIntervalForRequest:20];
    session = [NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:[NSOperationQueue mainQueue]];
    [owner hvscProgress:-1 text:@"Looking for the newest HVSC\u2026"];
    [self readPage];
}

/* the links on the pages of HVSC */
- (void)readPage
{
    int mine = job;
    NSURL *page;

    if (step >= [pages() count]) {
        [self tryAddresses];
        return;
    }
    page = [NSURL URLWithString:[pages() objectAtIndex:step++]];
    [[session dataTaskWithURL:page completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        [[NSOperationQueue mainQueue] addOperationWithBlock:^{
            if (mine == self->job) {
                NSString *best = nil;
                int number = [CUHvsc newestIn:data link:&best];

                if (number > 0 && [NSURL URLWithString:best relativeToURL:page] != nil) {
                    [self found:[NSURL URLWithString:best relativeToURL:page] version:number];
                } else {
                    [self readPage];
                }
            }
        }];
    }] resume];
}

+ (int)newestIn:(NSData *)data link:(NSString **)link
{
    NSString *text = data != nil ? [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] : nil;
    NSRegularExpression *pattern = [NSRegularExpression
        regularExpressionWithPattern:@"[^\"'<>\\s()=]*HVSC_(\\d+)-all-of-[a-z]+\\.(7z|zip)" options:0 error:NULL];
    int newest = 0;

    if (text == nil) {
        return 0;
    }
    for (NSTextCheckingResult *match in [pattern matchesInString:text options:0 range:NSMakeRange(0, [text length])]) {
        int number = [[text substringWithRange:[match rangeAtIndex:1]] intValue];
        BOOL seven = [[text substringWithRange:[match rangeAtIndex:2]] isEqualToString:@"7z"];

        if (number > newest || (number == newest && seven && [*link hasSuffix:@".zip"])) {
            newest = number;
            *link = [text substringWithRange:[match range]];
        }
    }
    return newest;
}

/* no link was found: try the usual names on the mirrors */
- (void)tryAddresses
{
    int mine = job;
    NSMutableURLRequest *request;
    NSString *address;

    if (addresses == nil) {
        int number;

        addresses = [NSMutableArray array];
        for (number = NEWEST_VERSION; number >= OLDEST_VERSION; number--) {
            for (NSString *mirror in mirrors()) {
                [addresses addObject:[NSString stringWithFormat:@"%@HVSC_%d-all-of-them.7z", mirror, number]];
                [addresses addObject:[NSString stringWithFormat:@"%@HVSC_%d-all-of-it.7z", mirror, number]];
            }
        }
        step = 0;
    }
    if (step >= [addresses count]) {
        [self finish:@"HVSC was not found on its servers. Download it with your browser from hvsc.c64.org, "
                      "then choose \u201cInstall a Downloaded File\u201d"];
        return;
    }
    address = [addresses objectAtIndex:step++];
    request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address]];
    [request setHTTPMethod:@"HEAD"];
    [[session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        [[NSOperationQueue mainQueue] addOperationWithBlock:^{
            if (mine != self->job) {
                return;
            }
            /* some servers have a page for everything */
            if (error == nil && [(NSHTTPURLResponse *)response statusCode] == 200
                && [[response MIMEType] rangeOfString:@"html"].location == NSNotFound) {
                [self found:[NSURL URLWithString:address]
                    version:[[address substringFromIndex:[address rangeOfString:@"HVSC_"].location + 5] intValue]];
                return;
            }
            if (error != nil && [error code] != NSURLErrorBadURL) {
                /* this server doesn't answer, don't wait for it again */
                NSString *host = [[NSURL URLWithString:address] host];
                NSUInteger i;

                for (i = [self->addresses count]; i > self->step; i--) {
                    if ([[[NSURL URLWithString:[self->addresses objectAtIndex:i - 1]] host] isEqualToString:host]) {
                        [self->addresses removeObjectAtIndex:i - 1];
                    }
                }
            }
            [self tryAddresses];
        }];
    }] resume];
}

- (void)found:(NSURL *)url version:(int)number
{
    int installed = cu_hvsc_version();

    if (onlyNewer && installed >= number) {
        [self finish:[NSString stringWithFormat:@"HVSC %d is the newest version", installed]];
        return;
    }
    if (root != nil && (target = [self chooseTarget]) == nil) {
        [self finish:[NSString stringWithFormat:@"HVSC %d is available", number]];
        return;
    }
    version = number;
    [owner hvscProgress:0 text:[NSString stringWithFormat:@"Downloading HVSC %d\u2026", number]];
    [[session downloadTaskWithURL:url] resume];
}

/* ---- download ---- */

- (void)URLSession:(NSURLSession *)which downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)bytes
 totalBytesWritten:(int64_t)done totalBytesExpectedToWrite:(int64_t)total
{
    if (busy && which == session) {
        [owner hvscProgress:total > 0 ? (double)done / total : -1 text:total > 0
            ? [NSString stringWithFormat:@"Downloading HVSC %d: %.0f of %.0f MB", version, done / 1e6, total / 1e6]
            : [NSString stringWithFormat:@"Downloading HVSC %d: %.0f MB", version, done / 1e6]];
    }
}

- (void)URLSession:(NSURLSession *)which downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location
{
    NSInteger status = [[task response] respondsToSelector:@selector(statusCode)] ? [(NSHTTPURLResponse *)[task response] statusCode] : 0;
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"vice-hvsc-%d.7z", (int)getpid()]];

    if (!busy || which != session) {
        return;
    }
    if (status != 200) {
        [self finish:[NSString stringWithFormat:@"The download failed (%ld)", (long)status]];
        return;
    }
    /* the file is gone after this method */
    [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    if (![[NSFileManager defaultManager] moveItemAtPath:[location path] toPath:path error:NULL]) {
        [self finish:@"The download could not be stored"];
        return;
    }
    ownArchive = YES;
    [self unpack:path];
}

- (void)URLSession:(NSURLSession *)which task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error
{
    if (error != nil && busy && which == session && [task isKindOfClass:[NSURLSessionDownloadTask class]]) {
        [self finish:[NSString stringWithFormat:@"The download failed: %@", [error localizedDescription]]];
    }
}

/* ---- installation ---- */

/* The tar of macOS reads 7z and zip files too. */
- (void)unpack:(NSString *)path
{
    const char *tool = getenv("VICE_HVSC_TAR");
    NSString *parent = [target stringByDeletingLastPathComponent];

    archive = path;
    /* next to its place, so that it only has to be renamed */
    unpacked = [parent stringByAppendingPathComponent:[NSString stringWithFormat:@".hvsc-%d", (int)getpid()]];
    [[NSFileManager defaultManager] removeItemAtPath:unpacked error:NULL];
    if (![[NSFileManager defaultManager] createDirectoryAtPath:unpacked withIntermediateDirectories:YES attributes:nil error:NULL]) {
        [self finish:[NSString stringWithFormat:@"Nothing can be stored in \u201c%@\u201d", parent]];
        return;
    }
    [owner hvscProgress:-1 text:@"Unpacking HVSC, this takes a minute or two\u2026"];
    tar = [[NSTask alloc] init];
    [tar setLaunchPath:tool != NULL ? CUString(tool) : @"/usr/bin/tar"];
    [tar setArguments:[NSArray arrayWithObjects:@"-xf", path, @"-C", unpacked, nil]];
    @try {
        [tar launch];
    } @catch (NSException *exception) {
        tar = nil;
        [self finish:@"HVSC could not be unpacked"];
    }
}

/* called regularly */
- (void)poll
{
    if (busy && tar != nil && ![tar isRunning]) {
        [self install:[tar terminationStatus]];
    }
}

- (void)install:(int)status
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *music = musicFolder(unpacked);

    if (status != 0 || music == nil || ![music hasPrefix:unpacked]) {
        [self finish:status != 0 ? @"The file could not be unpacked, it may be damaged"
            : @"This is not the complete collection, it may be an update package"];
        return;
    }
    if ([fm fileExistsAtPath:target]
        && ![fm trashItemAtURL:[NSURL fileURLWithPath:target] resultingItemURL:NULL error:NULL]) {
        [self finish:[NSString stringWithFormat:@"\u201c%@\u201d could not be moved to the Trash", target]];
        return;
    }
    if (![fm moveItemAtPath:music toPath:target error:NULL]) {
        [self finish:[NSString stringWithFormat:@"HVSC could not be stored in \u201c%@\u201d", target]];
        return;
    }
    [self use:target];
    [self finish:cu_hvsc_version() > 0 ? [NSString stringWithFormat:@"HVSC %d is installed", cu_hvsc_version()] : @"HVSC is installed"];
}

@end
