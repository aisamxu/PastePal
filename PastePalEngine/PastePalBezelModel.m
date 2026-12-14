//
//  PastePalBezelModel.m
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import "PastePalBezelModel.h"
#import "PastePalClipping.h"
#import "PastePalClipping+Bezel.h"

@implementation PastePalBezelModel

- (id)initWithClippings:(NSArray *)newClippings
{
    self = [super init];
    if (self) {
        clippings = [newClippings copy];
        filteredIndexes = [[NSMutableArray alloc] init];
        query = [@"" copy];
        filter = PastePalBezelFilterAll;
        selectedIndex = NSNotFound;
        firstVisibleIndex = 0;
        hasSavedSearchState = NO;
        [self rebuildFilteredIndexes];
        [self resetSelectionToTop];
    }
    return self;
}

- (void)dealloc
{
    [clippings release];
    [filteredIndexes release];
    [query release];
    [super dealloc];
}

- (void)rebuildFilteredIndexes
{
    [filteredIndexes removeAllObjects];
    NSString *trimmedQuery = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    for (NSUInteger i = 0; i < [clippings count]; i++) {
        PastePalClipping *clipping = [clippings objectAtIndex:i];
        BOOL kindMatches = YES;
        switch (filter) {
            case PastePalBezelFilterText:
                kindMatches = ![clipping isImage];
                break;
            case PastePalBezelFilterImages:
                kindMatches = [clipping isImage];
                break;
            case PastePalBezelFilterLinks:
                kindMatches = [clipping isLink];
                break;
            case PastePalBezelFilterFavorites:
                // 收藏是条目属性，直接在唯一历史时间线上过滤
                kindMatches = [clipping isFavorite];
                break;
            case PastePalBezelFilterAll:
            default:
                kindMatches = YES;
                break;
        }
        if (kindMatches && [clipping matchesQuery:trimmedQuery]) {
            [filteredIndexes addObject:[NSNumber numberWithUnsignedInteger:i]];
        }
    }
}

- (NSInteger)clampSelectedIndex:(NSInteger)index
{
    if ([filteredIndexes count] == 0) {
        return NSNotFound;
    }
    if (index == NSNotFound || index < 0) {
        return 0;
    }
    NSInteger last = (NSInteger)[filteredIndexes count] - 1;
    return index > last ? last : index;
}

- (void)resetSelectionToTop
{
    selectedIndex = [self clampSelectedIndex:0];
    firstVisibleIndex = 0;
}

- (void)reloadWithClippings:(NSArray *)newClippings
{
    // 先记下选中对象本身，刷新后按身份找回；找不到再按原下标夹取
    // 旧数组随后会被释放，这里必须自己持有，避免比较时对象已销毁
    PastePalClipping *selectedClipping = [[self selectedClipping] retain];
    NSInteger oldSelected = selectedIndex;
    NSInteger oldFirstVisible = firstVisibleIndex;

    [newClippings retain];
    [clippings release];
    clippings = newClippings;

    [self rebuildFilteredIndexes];

    NSInteger newSelected = NSNotFound;
    if (selectedClipping != nil) {
        for (NSUInteger i = 0; i < [filteredIndexes count]; i++) {
            NSInteger storeIndex = [[filteredIndexes objectAtIndex:i] integerValue];
            if ([clippings objectAtIndex:storeIndex] == selectedClipping) {
                newSelected = (NSInteger)i;
                break;
            }
        }
    }
    if (newSelected == NSNotFound) {
        newSelected = [self clampSelectedIndex:oldSelected];
    }
    selectedIndex = newSelected;
    firstVisibleIndex = [self clampSelectedIndex:oldFirstVisible];
    if (firstVisibleIndex == NSNotFound) {
        firstVisibleIndex = 0;
    }
    [selectedClipping release];
}

- (NSArray *)clippings
{
    return clippings;
}

- (NSArray *)filteredClippings
{
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:[filteredIndexes count]];
    for (NSNumber *index in filteredIndexes) {
        [result addObject:[clippings objectAtIndex:[index unsignedIntegerValue]]];
    }
    return result;
}

- (NSInteger)count
{
    return (NSInteger)[filteredIndexes count];
}

- (PastePalClipping *)clippingAtIndex:(NSInteger)index
{
    if (index < 0 || index >= (NSInteger)[filteredIndexes count]) {
        return nil;
    }
    NSInteger storeIndex = [[filteredIndexes objectAtIndex:index] integerValue];
    return [clippings objectAtIndex:storeIndex];
}

- (NSInteger)storeIndexAtIndex:(NSInteger)index
{
    if (index < 0 || index >= (NSInteger)[filteredIndexes count]) {
        return NSNotFound;
    }
    return [[filteredIndexes objectAtIndex:index] integerValue];
}

- (NSString *)query
{
    return query;
}

- (void)setQuery:(NSString *)newQuery
{
    NSString *normalized = newQuery ? [newQuery copy] : [@"" copy];
    if ([normalized isEqualToString:query]) {
        [normalized release];
        return;
    }

    BOOL wasEmpty = ( [query length] == 0 );
    BOOL willBeEmpty = ( [normalized length] == 0 );
    if (wasEmpty && !willBeEmpty) {
        // 第一次输入搜索词时保存原位置，Esc 清空后恢复
        savedSelectedIndex = selectedIndex;
        savedFirstVisibleIndex = firstVisibleIndex;
        hasSavedSearchState = YES;
    }

    [query release];
    query = normalized;
    [self rebuildFilteredIndexes];

    if (willBeEmpty && hasSavedSearchState) {
        selectedIndex = [self clampSelectedIndex:savedSelectedIndex];
        firstVisibleIndex = [self clampSelectedIndex:savedFirstVisibleIndex];
        hasSavedSearchState = NO;
    } else {
        [self resetSelectionToTop];
    }
}

- (void)clearQueryRestoringSelection
{
    [self setQuery:@""];
}

- (PastePalBezelFilter)filter
{
    return filter;
}

- (void)setFilter:(PastePalBezelFilter)newFilter
{
    // 相同筛选不重建结果也不重置选中/滚动状态；重复点击当前筛选不应跳回顶部
    if (filter == newFilter) {
        return;
    }
    filter = newFilter;
    [self rebuildFilteredIndexes];
    [self resetSelectionToTop];
}

- (NSInteger)selectedIndex
{
    return selectedIndex;
}

- (void)setSelectedIndex:(NSInteger)newIndex
{
    selectedIndex = [self clampSelectedIndex:newIndex];
}

- (PastePalClipping *)selectedClipping
{
    return [self clippingAtIndex:selectedIndex];
}

- (NSInteger)firstVisibleIndex
{
    return firstVisibleIndex;
}

- (void)setFirstVisibleIndex:(NSInteger)newIndex
{
    if ([filteredIndexes count] == 0) {
        firstVisibleIndex = 0;
        return;
    }
    NSInteger last = (NSInteger)[filteredIndexes count] - 1;
    if (newIndex < 0) {
        newIndex = 0;
    } else if (newIndex > last) {
        newIndex = last;
    }
    firstVisibleIndex = newIndex;
}

- (BOOL)moveSelectionBy:(NSInteger)delta wrap:(BOOL)wrap
{
    NSInteger count = (NSInteger)[filteredIndexes count];
    if (count == 0) {
        return NO;
    }
    NSInteger next = selectedIndex + delta;
    if (next < 0) {
        next = wrap ? count - 1 : 0;
    } else if (next >= count) {
        next = wrap ? 0 : count - 1;
    }
    if (next == selectedIndex) {
        return NO;
    }
    selectedIndex = next;
    return YES;
}

- (BOOL)moveSelectionVerticallyByDirection:(NSInteger)direction wrap:(BOOL)wrap
{
    if (direction == 0) {
        return NO;
    }
    // 图片网格同样是筛选结果的线性索引，逐项移动才能遍历左右两列
    return [self moveSelectionBy:(direction > 0 ? 1 : -1) wrap:wrap];
}

- (BOOL)pageSelectionBy:(NSInteger)rows wrap:(BOOL)wrap
{
    // 翻页不做循环，避免多次 PageUp/PageDown 后位置难以预期
    return [self moveSelectionBy:rows wrap:NO];
}

- (BOOL)moveSelectionToFirst
{
    if ([filteredIndexes count] == 0 || selectedIndex == 0) {
        return NO;
    }
    selectedIndex = 0;
    return YES;
}

- (BOOL)moveSelectionToLast
{
    NSInteger count = (NSInteger)[filteredIndexes count];
    if (count == 0 || selectedIndex == count - 1) {
        return NO;
    }
    selectedIndex = count - 1;
    return YES;
}

- (NSInteger)storeIndexForVisibleSlot:(NSInteger)slot fromFirstVisible:(NSInteger)firstVisible
{
    if (slot < 0) {
        return NSNotFound;
    }
    NSInteger index = firstVisible + slot;
    return [self storeIndexAtIndex:index];
}

- (NSInteger)indexOfClippingWithIdentifier:(unsigned long long)identifier
{
    if (identifier == 0) {
        return NSNotFound;
    }
    // 直接遍历 filteredIndexes 映射回原数组，避免构造临时 filteredClippings 数组
    NSUInteger count = [filteredIndexes count];
    for (NSUInteger i = 0; i < count; i++) {
        NSInteger storeIndex = [[filteredIndexes objectAtIndex:i] integerValue];
        PastePalClipping *clipping = [clippings objectAtIndex:storeIndex];
        if ([clipping identifier] == identifier) {
            return (NSInteger)i;
        }
    }
    return NSNotFound;
}

- (NSArray *)highlightRangesForQueryInString:(NSString *)text
{
    NSString *trimmedQuery = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableArray *ranges = [NSMutableArray array];
    if ([trimmedQuery length] == 0 || [text length] == 0) {
        return ranges;
    }

    NSRange searchRange = NSMakeRange(0, [text length]);
    while (searchRange.length > 0) {
        NSRange found = [text rangeOfString:trimmedQuery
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
