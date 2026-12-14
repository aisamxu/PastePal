//
//  PastePalClipping+Bezel.m
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import "PastePalClipping+Bezel.h"

// 把连续空白（含制表符）折叠成单个空格，保留中英文之间的可读间距
static NSString *PastePalCollapseWhitespace(NSString *text)
{
    NSArray *parts = [text componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSMutableArray *nonEmpty = [NSMutableArray arrayWithCapacity:[parts count]];
    for (NSString *part in parts) {
        if ([part length] > 0) {
            [nonEmpty addObject:part];
        }
    }
    return [nonEmpty componentsJoinedByString:@" "];
}

@implementation PastePalClipping (Bezel)

- (NSString *)bezelDisplayString
{
    if ([self isImage]) {
        return [self contents] ? [self contents] : @"";
    }

    NSString *contents = [self contents];
    if ([contents length] == 0) {
        return @"";
    }

    // 逐行寻找第一条有内容的行；纯空白行跳过，避免行视图出现空白条目
    NSArray *lines = [contents componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSString *firstLine = nil;
    NSUInteger firstIndex = NSNotFound;
    for (NSUInteger i = 0; i < [lines count]; i++) {
        NSString *folded = PastePalCollapseWhitespace([lines objectAtIndex:i]);
        if ([folded length] > 0) {
            firstLine = folded;
            firstIndex = i;
            break;
        }
    }
    if (firstLine == nil) {
        return @"";
    }

    // 首行之后还有内容时补省略号，提示这是多行文本；
    // 单行文本保持原样，长文本仍交给行视图做尾部/中间截断
    for (NSUInteger i = firstIndex + 1; i < [lines count]; i++) {
        if ([PastePalCollapseWhitespace([lines objectAtIndex:i]) length] > 0) {
            return [firstLine stringByAppendingString:@"…"];
        }
    }
    return firstLine;
}

- (BOOL)isLink
{
    if ([self isImage]) {
        return NO;
    }

    NSString *trimmed = [[self contents] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmed length] == 0) {
        return NO;
    }

    NSString *lower = [trimmed lowercaseString];
    if (![lower hasPrefix:@"http://"] && ![lower hasPrefix:@"https://"]) {
        return NO;
    }

    // 链接必须是单行且不含内部空白，防止把“http://… 后面还有正文”的文本误判为链接
    NSRange whitespace = [trimmed rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (whitespace.location != NSNotFound) {
        return NO;
    }

    NSURL *url = [NSURL URLWithString:trimmed];
    return url != nil && [[url host] length] > 0 && [[url scheme] length] > 0;
}

- (BOOL)matchesQuery:(NSString *)query
{
    if ([query length] == 0) {
        return YES;
    }

    NSRange found = [[self contents] rangeOfString:query options:NSCaseInsensitiveSearch];
    if (found.location != NSNotFound) {
        return YES;
    }

    found = [[self appLocalizedName] rangeOfString:query options:NSCaseInsensitiveSearch];
    return found.location != NSNotFound;
}

- (NSArray *)matchRangesForQuery:(NSString *)query
{
    NSMutableArray *ranges = [NSMutableArray array];
    NSString *text = [self bezelDisplayString];
    if ([query length] == 0 || [text length] == 0) {
        return ranges;
    }

    NSRange searchRange = NSMakeRange(0, [text length]);
    while (searchRange.length > 0) {
        NSRange found = [text rangeOfString:query
                                    options:(NSCaseInsensitiveSearch | NSLiteralSearch)
                                      range:searchRange];
        if (found.location == NSNotFound) {
            break;
        }
        [ranges addObject:[NSValue valueWithRange:found]];
        NSUInteger nextLocation = NSMaxRange(found);
        if (nextLocation >= [text length]) {
            break;
        }
        searchRange = NSMakeRange(nextLocation, [text length] - nextLocation);
    }
    return ranges;
}

@end
