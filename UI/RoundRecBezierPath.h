//
//  RoundRecBezierPath.h
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import <AppKit/AppKit.h>
#import <AppKit/NSBezierPath.h>

@interface NSBezierPath (RoundRecBezierPath)

+(NSBezierPath*)bezierPathWithRoundRectInRect:(NSRect)aRect radius:(float)radius;

@end
