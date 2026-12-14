//
//  PastePalBezelViewport.m
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import "PastePalBezelViewport.h"
#import <math.h>

const CGFloat PastePalBezelHeaderHeight = 72.0;
const CGFloat PastePalBezelBaseWidth = 760.0;
const CGFloat PastePalBezelBaseHeight = 600.0;
const CGFloat PastePalBezelSearchMinHeight = 280.0;
const CGFloat PastePalBezelPreviewWidth = 300.0;
const CGFloat PastePalBezelListVerticalInset = 8.0;
const CGFloat PastePalBezelRowHeightComfortable = 51.0;
const CGFloat PastePalBezelRowHeightCompact = 43.0;
const CGFloat PastePalBezelListInset = 10.0;
const CGFloat PastePalBezelGridCardHeight = 240.0;
const CGFloat PastePalBezelGridGap = 12.0;
const CGFloat PastePalBezelGridInset = 20.0;
const CGFloat PastePalBezelGridVerticalInset = 12.0;

// 把可能越界的起止索引夹回 [0, count-1]；没有可见条目时返回长度 0 的范围
static NSRange PastePalBezelClampedRange(NSInteger first, NSInteger last, NSInteger count)
{
    if (count <= 0) {
        return NSMakeRange(0, 0);
    }
    if (first < 0) {
        first = 0;
    }
    if (last >= count) {
        last = count - 1;
    }
    if (last < first) {
        return NSMakeRange(0, 0);
    }
    return NSMakeRange((NSUInteger)first, (NSUInteger)(last - first + 1));
}

@implementation PastePalBezelViewport

+ (CGFloat)rowHeightForCompact:(BOOL)compact
{
    return compact ? PastePalBezelRowHeightCompact : PastePalBezelRowHeightComfortable;
}

+ (CGFloat)gridCardWidthForMainWidth:(CGFloat)mainWidth
{
    // 两列等宽卡片，最小宽度与旧实现一致
    return MAX(120.0, (mainWidth - PastePalBezelGridInset * 2.0 - PastePalBezelGridGap) / 2.0);
}

+ (CGFloat)searchWindowHeightForResultCount:(NSInteger)resultCount rowHeight:(CGFloat)rowHeight
{
    if (resultCount <= 0) {
        return PastePalBezelSearchMinHeight;
    }
    CGFloat chrome = PastePalBezelHeaderHeight + PastePalBezelListVerticalInset * 2.0;
    NSInteger maxRows = (NSInteger)floor((PastePalBezelBaseHeight - chrome) / rowHeight);
    maxRows = MAX(1, maxRows);
    NSInteger rows = MIN(resultCount, maxRows);
    return MAX(PastePalBezelSearchMinHeight,
               MIN(PastePalBezelBaseHeight, chrome + rows * rowHeight));
}

+ (NSRect)frameForListIndex:(NSInteger)index
                  mainWidth:(CGFloat)mainWidth
                  rowHeight:(CGFloat)rowHeight
{
    CGFloat y = PastePalBezelListVerticalInset + index * rowHeight;
    CGFloat width = MAX(100.0, mainWidth - PastePalBezelListInset * 2.0);
    return NSMakeRect(PastePalBezelListInset, y, width, rowHeight);
}

+ (NSRect)frameForGridIndex:(NSInteger)index
                  mainWidth:(CGFloat)mainWidth
                 cardHeight:(CGFloat)cardHeight
{
    CGFloat cardWidth = [self gridCardWidthForMainWidth:mainWidth];
    NSInteger gridRow = index / 2;
    NSInteger column = index % 2;
    CGFloat x = PastePalBezelGridInset + column * (cardWidth + PastePalBezelGridGap);
    CGFloat y = PastePalBezelGridVerticalInset + gridRow * (cardHeight + PastePalBezelGridGap);
    return NSMakeRect(x, y, cardWidth, cardHeight);
}

+ (CGFloat)listDocumentHeightForCount:(NSInteger)count
                            rowHeight:(CGFloat)rowHeight
                       viewportHeight:(CGFloat)viewportHeight
{
    // 顶部 inset + 全部行 + 底部 inset，再与视口高度取大
    CGFloat contentHeight = PastePalBezelListVerticalInset
        + MAX(0, count) * rowHeight
        + PastePalBezelListVerticalInset;
    return MAX(contentHeight, viewportHeight);
}

+ (CGFloat)gridDocumentHeightForCount:(NSInteger)count
                           cardHeight:(CGFloat)cardHeight
                       viewportHeight:(CGFloat)viewportHeight
{
    NSInteger gridRows = (count + 1) / 2;
    if (gridRows < 0) {
        gridRows = 0;
    }
    CGFloat contentHeight = PastePalBezelGridVerticalInset
        + gridRows * cardHeight
        + MAX(0, gridRows - 1) * PastePalBezelGridGap
        + PastePalBezelGridVerticalInset;
    return MAX(contentHeight, viewportHeight);
}

+ (NSInteger)firstVisibleListIndexForOffset:(CGFloat)offset
                                  rowHeight:(CGFloat)rowHeight
                                      count:(NSInteger)count
{
    if (count <= 0) {
        return 0;
    }
    NSInteger first = (NSInteger)floor(MAX(0.0, offset - PastePalBezelListVerticalInset) / rowHeight);
    if (first < 0) {
        first = 0;
    }
    if (first >= count) {
        first = count - 1;
    }
    return first;
}

+ (NSInteger)firstVisibleGridIndexForOffset:(CGFloat)offset
                                 cardHeight:(CGFloat)cardHeight
                                     count:(NSInteger)count
{
    if (count <= 0) {
        return 0;
    }
    // 与旧实现一致：按行步长（卡片高度 + 间距）估算首行，再映射到左列索引
    CGFloat stride = cardHeight + PastePalBezelGridGap;
    NSInteger row = (NSInteger)floor(MAX(0.0, offset - PastePalBezelGridVerticalInset) / stride);
    NSInteger first = row * 2;
    if (first < 0) {
        first = 0;
    }
    if (first >= count) {
        first = count - 1;
    }
    return first;
}

+ (CGFloat)listScrollOffsetForIndex:(NSInteger)index rowHeight:(CGFloat)rowHeight
{
    return PastePalBezelListVerticalInset + index * rowHeight;
}

+ (CGFloat)gridScrollOffsetForIndex:(NSInteger)index cardHeight:(CGFloat)cardHeight
{
    NSInteger row = index / 2;
    return PastePalBezelGridVerticalInset + row * (cardHeight + PastePalBezelGridGap);
}

+ (CGFloat)clampedScrollOffset:(CGFloat)offset
                documentHeight:(CGFloat)documentHeight
                viewportHeight:(CGFloat)viewportHeight
{
    CGFloat maxOffset = MAX(0.0, documentHeight - viewportHeight);
    return MIN(MAX(0.0, offset), maxOffset);
}

+ (NSInteger)listPageStepForViewportHeight:(CGFloat)viewportHeight
                                 rowHeight:(CGFloat)rowHeight
{
    NSInteger rows = (NSInteger)floor(MAX(0.0, viewportHeight - PastePalBezelListVerticalInset * 2.0) / rowHeight);
    return MAX(1, rows);
}

+ (NSInteger)gridPageStepForViewportHeight:(CGFloat)viewportHeight
                                cardHeight:(CGFloat)cardHeight
{
    NSInteger rows = (NSInteger)floor(MAX(0.0, viewportHeight - PastePalBezelGridVerticalInset * 2.0)
                                      / (cardHeight + PastePalBezelGridGap));
    rows = MAX(1, rows);
    return rows * 2;
}

+ (NSRange)visibleListRangeForOffset:(CGFloat)offset
                      viewportHeight:(CGFloat)viewportHeight
                               count:(NSInteger)count
                           rowHeight:(CGFloat)rowHeight
{
    if (count <= 0 || rowHeight <= 0.0) {
        return NSMakeRange(0, 0);
    }
    CGFloat top = MAX(0.0, offset);
    CGFloat bottom = top + MAX(0.0, viewportHeight);

    // 行底部严格大于 top 才算相交；offset=0 时第一行从 inset 开始依然可见
    NSInteger first = (NSInteger)floor(MAX(0.0, top - PastePalBezelListVerticalInset) / rowHeight);
    if (first < 0) {
        first = 0;
    }
    // 行顶部严格小于 bottom 才算相交；ceil-1 处理恰好对齐底部边界的情况
    NSInteger last = -1;
    if (bottom > PastePalBezelListVerticalInset) {
        last = (NSInteger)ceil((bottom - PastePalBezelListVerticalInset) / rowHeight) - 1;
    }
    return PastePalBezelClampedRange(first, last, count);
}

+ (NSRange)visibleGridRangeForOffset:(CGFloat)offset
                      viewportHeight:(CGFloat)viewportHeight
                               count:(NSInteger)count
                          cardHeight:(CGFloat)cardHeight
{
    if (count <= 0 || cardHeight <= 0.0) {
        return NSMakeRange(0, 0);
    }
    CGFloat top = MAX(0.0, offset);
    CGFloat bottom = top + MAX(0.0, viewportHeight);
    CGFloat stride = cardHeight + PastePalBezelGridGap;

    // 卡片底部严格大于 top 的首行：floor((top - inset - cardHeight)/stride) + 1
    NSInteger firstRow = (NSInteger)floor((top - PastePalBezelGridVerticalInset - cardHeight) / stride) + 1;
    if (firstRow < 0) {
        firstRow = 0;
    }
    // 卡片顶部严格小于 bottom 的末行：ceil((bottom - inset)/stride) - 1
    NSInteger lastRow = -1;
    if (bottom > PastePalBezelGridVerticalInset) {
        lastRow = (NSInteger)ceil((bottom - PastePalBezelGridVerticalInset) / stride) - 1;
    }
    NSInteger lastItem = lastRow * 2 + 1;
    return PastePalBezelClampedRange(firstRow * 2, lastItem, count);
}

+ (NSRange)bufferedListRangeForOffset:(CGFloat)offset
                       viewportHeight:(CGFloat)viewportHeight
                                count:(NSInteger)count
                            rowHeight:(CGFloat)rowHeight
                           bufferRows:(NSInteger)bufferRows
{
    NSRange visible = [self visibleListRangeForOffset:offset
                                       viewportHeight:viewportHeight
                                                count:count
                                            rowHeight:rowHeight];
    if (visible.length == 0) {
        return visible;
    }
    NSInteger buffer = MAX(0, bufferRows);
    NSInteger first = (NSInteger)visible.location - buffer;
    NSInteger last = (NSInteger)(visible.location + visible.length - 1) + buffer;
    return PastePalBezelClampedRange(first, last, count);
}

+ (NSRange)bufferedGridRangeForOffset:(CGFloat)offset
                       viewportHeight:(CGFloat)viewportHeight
                                count:(NSInteger)count
                           cardHeight:(CGFloat)cardHeight
                           bufferRows:(NSInteger)bufferRows
{
    NSRange visible = [self visibleGridRangeForOffset:offset
                                       viewportHeight:viewportHeight
                                                count:count
                                           cardHeight:cardHeight];
    if (visible.length == 0) {
        return visible;
    }
    NSInteger buffer = MAX(0, bufferRows);
    NSInteger firstRow = (NSInteger)visible.location / 2;
    NSInteger lastRow = (NSInteger)(visible.location + visible.length - 1) / 2;
    NSInteger lastGridRow = (count - 1) / 2;
    firstRow = MAX(0, firstRow - buffer);
    lastRow = MIN(lastGridRow, lastRow + buffer);
    // 保持按整行扩展，且奇数尾行不会越过最后一条有效数据
    return PastePalBezelClampedRange(firstRow * 2, lastRow * 2 + 1, count);
}

+ (NSInteger)slotIndexForDataIndex:(NSInteger)dataIndex capacity:(NSInteger)capacity
{
    if (dataIndex < 0 || capacity <= 0) {
        return NSNotFound;
    }
    return dataIndex % capacity;
}

@end
