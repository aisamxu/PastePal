//
//  PastePalBezelFocusState.m
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import "PastePalBezelFocusState.h"

@implementation PastePalBezelFocusState

- (id)initWithSticky:(BOOL)isSticky
{
    self = [super init];
    if (self) {
        sticky = isSticky;
        latched = NO;
    }
    return self;
}

- (BOOL)isSticky
{
    return sticky;
}

- (void)setSticky:(BOOL)isSticky
{
    sticky = isSticky;
}

- (void)beginSearchFocus
{
    // sticky 本身不会在松开修饰键时粘贴，无需额外锁存
    if (!sticky) {
        latched = YES;
    }
}

- (BOOL)isLatched
{
    return latched;
}

- (BOOL)shouldPasteOnModifierRelease
{
    return !sticky && !latched;
}

- (void)reset
{
    latched = NO;
}

@end
