//
//  PastePalClipping+Bezel.m
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import "PastePalClipping+Bezel.h"

@implementation PastePalClipping (Bezel)

// 单次扫描取首行：按行跳过纯空白行，行内连续空白折叠为一个空格；
// 已找到首行后一旦后续出现任意可见字符就补 "…" 并提前结束
- (NSString *)bezelDisplayString
{
    if ([self isImage]) {
        return [self contents] ? [self contents] : @"";
    }

    NSString *contents = [self contents];
    NSUInteger length = [contents length];
    if (length == 0) {
        return @"";
    }

    static NSCharacterSet *whitespaceSet = nil;
    static NSCharacterSet *newlineSet = nil;
    static NSCharacterSet *breakSet = nil;
    if (breakSet == nil) {
        whitespaceSet = [[NSCharacterSet whitespaceCharacterSet] retain];
        newlineSet = [[NSCharacterSet newlineCharacterSet] retain];
        NSMutableCharacterSet *unionSet = [whitespaceSet mutableCopy];
        [unionSet formUnionWithCharacterSet:newlineSet];
        breakSet = [unionSet copy];
        [unionSet release];
    }

    NSMutableString *firstLine = nil;
    BOOL firstLineEnded = NO;
    NSUInteger location = 0;
    while (location < length) {
        NSRange searchRange = NSMakeRange(location, length - location);
        NSRange breakRange = [contents rangeOfCharacterFromSet:breakSet options:0 range:searchRange];
        NSUInteger chunkEnd = (breakRange.location == NSNotFound) ? length : breakRange.location;
        if (chunkEnd > location) {
            if (firstLineEnded) {
                // 首行之后又出现可见内容，直接补省略号结束，无需继续扫描剩余文本
                NSString *result = [firstLine stringByAppendingString:@"…"];
                [firstLine release];
                return result;
            }
            if (firstLine == nil) {
                firstLine = [[NSMutableString alloc] initWithCapacity:chunkEnd - location];
            } else if ([firstLine length] > 0) {
                // 同一行内被空白分隔的片段折叠为单个空格
                [firstLine appendString:@" "];
            }
            [firstLine appendString:[contents substringWithRange:NSMakeRange(location, chunkEnd - location)]];
            location = chunkEnd;
            if (location >= length) {
                break;
            }
        }

        unichar ch = [contents characterAtIndex:location];
        BOOL isNewline = [newlineSet characterIsMember:ch];
        location += 1;
        if (isNewline && firstLine != nil && [firstLine length] > 0) {
            firstLineEnded = YES;
        }
    }

    if (firstLine == nil) {
        return @"";
    }
    return [firstLine autorelease];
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
