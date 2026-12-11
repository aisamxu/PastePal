//
//  NSWindow+TrueCenter.m
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//
//

#import "NSWindow+TrueCenter.h"

@implementation NSWindow (TrueCenter)

- (void)trueCenter {
    NSRect frame = [self frame];
    NSRect screen = [[self screen] frame];
    frame.origin.x = (screen.size.width - frame.size. width) / 2;
    frame.origin.y = (screen.size.height - frame.size.height) / 2;
    [self setFrameOrigin:frame.origin];
}

@end
