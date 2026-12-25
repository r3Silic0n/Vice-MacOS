/*
 * cocoa_hvsc.h - Finds, downloads and installs the High Voltage SID Collection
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

#ifndef VICE_COCOA_HVSC_H
#define VICE_COCOA_HVSC_H

#import <Cocoa/Cocoa.h>

@protocol CUHvscOwner
- (void)hvscProgress:(double)part text:(NSString *)text;    /* below 0: unknown */
- (void)hvscChanged;                                        /* another collection, or none */
@end

@interface CUHvsc : NSObject
- (id)initWithOwner:(id<CUHvscOwner>)owner;
- (NSString *)root;                 /* the folder with MUSICIANS, nil: none */
- (BOOL)available;
- (BOOL)busy;
- (void)download:(BOOL)onlyNewer;
- (void)chooseFolder;
- (void)chooseArchive;
- (void)cancel;
- (void)poll;                       /* call this now and then */
@end

#endif
