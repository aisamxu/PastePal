//
//  PastePalBezelViewportTests.m
//  PastePalTests
//
//  浮窗纯几何测试：列表/网格 frame、文档高度、滚动偏移、翻页、可见范围与槽位映射。
//

#import <XCTest/XCTest.h>
#import "PastePalEngine/PastePalBezelViewport.h"

@interface PastePalBezelViewportTests : XCTestCase
@end

@implementation PastePalBezelViewportTests

- (void)testRowHeightGridWidthAndSearchHeight
{
    XCTAssertEqualWithAccuracy([PastePalBezelViewport rowHeightForCompact:NO], 51.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport rowHeightForCompact:YES], 43.0, 0.0001);

    // 卡片宽度 = max(120, (主宽 - 左右 20 - 间距 12) / 2)
    XCTAssertEqualWithAccuracy([PastePalBezelViewport gridCardWidthForMainWidth:760.0], 354.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport gridCardWidthForMainWidth:300.0], 124.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport gridCardWidthForMainWidth:100.0], 120.0, 0.0001);

    // 搜索结果高度：无结果 280；少结果保持 280；多结果按完整行增长并封顶
    XCTAssertEqualWithAccuracy([PastePalBezelViewport searchWindowHeightForResultCount:0 rowHeight:51.0], 280.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport searchWindowHeightForResultCount:0 rowHeight:43.0], 280.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport searchWindowHeightForResultCount:3 rowHeight:51.0], 280.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport searchWindowHeightForResultCount:4 rowHeight:51.0], 292.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport searchWindowHeightForResultCount:10 rowHeight:51.0], 598.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport searchWindowHeightForResultCount:20 rowHeight:51.0], 598.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport searchWindowHeightForResultCount:11 rowHeight:43.0], 561.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport searchWindowHeightForResultCount:20 rowHeight:43.0], 561.0, 0.0001);
}

- (void)testListFramesMatchLegacyLayout
{
    NSRect first = [PastePalBezelViewport frameForListIndex:0 mainWidth:760.0 rowHeight:51.0];
    XCTAssertEqualWithAccuracy(NSMinX(first), 10.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSMinY(first), 8.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSWidth(first), 740.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSHeight(first), 51.0, 0.0001);

    NSRect fourth = [PastePalBezelViewport frameForListIndex:3 mainWidth:760.0 rowHeight:51.0];
    XCTAssertEqualWithAccuracy(NSMinX(fourth), 10.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSMinY(fourth), 8.0 + 3 * 51.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSWidth(fourth), 740.0, 0.0001);

    // 极窄时宽度至少 100
    NSRect narrow = [PastePalBezelViewport frameForListIndex:0 mainWidth:80.0 rowHeight:43.0];
    XCTAssertEqualWithAccuracy(NSWidth(narrow), 100.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSHeight(narrow), 43.0, 0.0001);

    NSRect compactThird = [PastePalBezelViewport frameForListIndex:2 mainWidth:760.0 rowHeight:43.0];
    XCTAssertEqualWithAccuracy(NSMinY(compactThird), 8.0 + 2 * 43.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSHeight(compactThird), 43.0, 0.0001);
}

- (void)testGridFramesHandleColumnsAndOddTail
{
    // 760 宽下卡片宽 354，间距 12
    NSRect leftTop = [PastePalBezelViewport frameForGridIndex:0 mainWidth:760.0 cardHeight:240.0];
    XCTAssertEqualWithAccuracy(NSMinX(leftTop), 20.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSMinY(leftTop), 12.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSWidth(leftTop), 354.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSHeight(leftTop), 240.0, 0.0001);

    NSRect rightTop = [PastePalBezelViewport frameForGridIndex:1 mainWidth:760.0 cardHeight:240.0];
    XCTAssertEqualWithAccuracy(NSMinX(rightTop), 20.0 + 354.0 + 12.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSMinY(rightTop), 12.0, 0.0001);

    NSRect leftSecondRow = [PastePalBezelViewport frameForGridIndex:2 mainWidth:760.0 cardHeight:240.0];
    XCTAssertEqualWithAccuracy(NSMinX(leftSecondRow), 20.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSMinY(leftSecondRow), 12.0 + 240.0 + 12.0, 0.0001);

    NSRect rightSecondRow = [PastePalBezelViewport frameForGridIndex:3 mainWidth:760.0 cardHeight:240.0];
    XCTAssertEqualWithAccuracy(NSMinX(rightSecondRow), 386.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSMinY(rightSecondRow), 264.0, 0.0001);

    // 窄宽度触发最小卡片宽 120
    NSRect narrowRight = [PastePalBezelViewport frameForGridIndex:1 mainWidth:200.0 cardHeight:240.0];
    XCTAssertEqualWithAccuracy(NSWidth(narrowRight), 120.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSMinX(narrowRight), 20.0 + 120.0 + 12.0, 0.0001);

    // 奇数最后一项只占左列
    NSRect oddLast = [PastePalBezelViewport frameForGridIndex:4 mainWidth:760.0 cardHeight:240.0];
    XCTAssertEqualWithAccuracy(NSMinX(oddLast), 20.0, 0.0001);
    XCTAssertEqualWithAccuracy(NSMinY(oddLast), 12.0 + 2 * (240.0 + 12.0), 0.0001);
}

- (void)testDocumentHeightsClampToViewport
{
    // 列表：8 + count*rowHeight + 8，再与视口取大
    XCTAssertEqualWithAccuracy([PastePalBezelViewport listDocumentHeightForCount:20 rowHeight:51.0 viewportHeight:528.0], 1036.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport listDocumentHeightForCount:2 rowHeight:51.0 viewportHeight:528.0], 528.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport listDocumentHeightForCount:1 rowHeight:43.0 viewportHeight:100.0], 100.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport listDocumentHeightForCount:0 rowHeight:51.0 viewportHeight:528.0], 528.0, 0.0001);

    // 网格：12 + rows*240 + (rows-1)*12 + 12，再与视口取大
    XCTAssertEqualWithAccuracy([PastePalBezelViewport gridDocumentHeightForCount:1 cardHeight:240.0 viewportHeight:528.0], 528.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport gridDocumentHeightForCount:3 cardHeight:240.0 viewportHeight:200.0], 516.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport gridDocumentHeightForCount:3 cardHeight:240.0 viewportHeight:528.0], 528.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport gridDocumentHeightForCount:2 cardHeight:240.0 viewportHeight:200.0], 264.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport gridDocumentHeightForCount:10 cardHeight:240.0 viewportHeight:528.0], 1272.0, 0.0001);
}

- (void)testFirstVisibleListIndexBoundaries
{
    // 51pt 行高：offset=8 时从 0 开始，offset=8+51=59 时进入第 2 行
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:0.0 rowHeight:51.0 count:100], 0);
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:8.0 rowHeight:51.0 count:100], 0);
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:58.99 rowHeight:51.0 count:100], 0);
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:59.0 rowHeight:51.0 count:100], 1);
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:60.0 rowHeight:51.0 count:100], 1);
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:364.99 rowHeight:51.0 count:100], 6);
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:365.0 rowHeight:51.0 count:100], 7);

    // 43pt 紧凑行高边界
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:50.99 rowHeight:43.0 count:100], 0);
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:51.0 rowHeight:43.0 count:100], 1);

    // 越界夹取：空列表返回 0，超出末条夹到最后一条
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:0.0 rowHeight:51.0 count:0], 0);
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:1000.0 rowHeight:51.0 count:5], 4);
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:-20.0 rowHeight:51.0 count:5], 0);
}

- (void)testFirstVisibleGridIndexBoundaries
{
    // 卡片高 240、间距 12、行步长 252；首索引始终返回该行左列
    XCTAssertEqual([PastePalBezelViewport firstVisibleGridIndexForOffset:0.0 cardHeight:240.0 count:100], 0);
    XCTAssertEqual([PastePalBezelViewport firstVisibleGridIndexForOffset:12.0 cardHeight:240.0 count:100], 0);
    XCTAssertEqual([PastePalBezelViewport firstVisibleGridIndexForOffset:251.0 cardHeight:240.0 count:100], 0);
    XCTAssertEqual([PastePalBezelViewport firstVisibleGridIndexForOffset:252.0 cardHeight:240.0 count:100], 0);
    XCTAssertEqual([PastePalBezelViewport firstVisibleGridIndexForOffset:263.99 cardHeight:240.0 count:100], 0);
    XCTAssertEqual([PastePalBezelViewport firstVisibleGridIndexForOffset:264.0 cardHeight:240.0 count:100], 2);
    XCTAssertEqual([PastePalBezelViewport firstVisibleGridIndexForOffset:12.0 + 2 * 252.0 cardHeight:240.0 count:100], 4);

    // 奇数尾行与空列表夹取
    XCTAssertEqual([PastePalBezelViewport firstVisibleGridIndexForOffset:12.0 + 2 * 252.0 cardHeight:240.0 count:5], 4);
    XCTAssertEqual([PastePalBezelViewport firstVisibleGridIndexForOffset:12.0 + 2 * 252.0 cardHeight:240.0 count:4], 3);
    XCTAssertEqual([PastePalBezelViewport firstVisibleGridIndexForOffset:500.0 cardHeight:240.0 count:1], 0);
    XCTAssertEqual([PastePalBezelViewport firstVisibleGridIndexForOffset:0.0 cardHeight:240.0 count:0], 0);
}

- (void)testScrollOffsetRoundTripAndClamping
{
    // 列表偏移 = 8 + index * rowHeight
    XCTAssertEqualWithAccuracy([PastePalBezelViewport listScrollOffsetForIndex:0 rowHeight:51.0], 8.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport listScrollOffsetForIndex:4 rowHeight:51.0], 212.0, 0.0001);
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:8.0 rowHeight:51.0 count:100], 0);
    XCTAssertEqual([PastePalBezelViewport firstVisibleListIndexForOffset:212.0 rowHeight:51.0 count:100], 4);

    // 网格偏移按行计算：同一行左右两列偏移相同
    XCTAssertEqualWithAccuracy([PastePalBezelViewport gridScrollOffsetForIndex:0 cardHeight:240.0], 12.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport gridScrollOffsetForIndex:1 cardHeight:240.0], 12.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport gridScrollOffsetForIndex:2 cardHeight:240.0], 264.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport gridScrollOffsetForIndex:5 cardHeight:240.0], 516.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport gridScrollOffsetForIndex:6 cardHeight:240.0], 768.0, 0.0001);
    XCTAssertEqual([PastePalBezelViewport firstVisibleGridIndexForOffset:12.0 cardHeight:240.0 count:100], 0);
    XCTAssertEqual([PastePalBezelViewport firstVisibleGridIndexForOffset:264.0 cardHeight:240.0 count:100], 2);

    // 滚动偏移夹取到 [0, docHeight - viewport]；内容不足时最大偏移为 0
    XCTAssertEqualWithAccuracy([PastePalBezelViewport clampedScrollOffset:-5.0 documentHeight:1000.0 viewportHeight:528.0], 0.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport clampedScrollOffset:200.0 documentHeight:1000.0 viewportHeight:528.0], 200.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport clampedScrollOffset:1000.0 documentHeight:1000.0 viewportHeight:528.0], 472.0, 0.0001);
    XCTAssertEqualWithAccuracy([PastePalBezelViewport clampedScrollOffset:100.0 documentHeight:400.0 viewportHeight:528.0], 0.0, 0.0001);
}

- (void)testPageStepsMatchLegacyFormula
{
    // 列表：floor((viewport - 16) / rowHeight)，至少 1
    XCTAssertEqual([PastePalBezelViewport listPageStepForViewportHeight:528.0 rowHeight:51.0], 10);
    XCTAssertEqual([PastePalBezelViewport listPageStepForViewportHeight:528.0 rowHeight:43.0], 11);
    XCTAssertEqual([PastePalBezelViewport listPageStepForViewportHeight:100.0 rowHeight:51.0], 1);
    XCTAssertEqual([PastePalBezelViewport listPageStepForViewportHeight:10.0 rowHeight:51.0], 1);

    // 网格：max(1, floor((viewport - 24) / 252)) 行，再乘以 2 列
    XCTAssertEqual([PastePalBezelViewport gridPageStepForViewportHeight:528.0 cardHeight:240.0], 4);
    XCTAssertEqual([PastePalBezelViewport gridPageStepForViewportHeight:280.0 cardHeight:240.0], 2);
    XCTAssertEqual([PastePalBezelViewport gridPageStepForViewportHeight:200.0 cardHeight:240.0], 2);
    XCTAssertEqual([PastePalBezelViewport gridPageStepForViewportHeight:530.0 cardHeight:240.0], 4);
    XCTAssertEqual([PastePalBezelViewport gridPageStepForViewportHeight:1000.0 cardHeight:240.0], 6);
}

- (void)testVisibleListRangeIntersections
{
    // 528 视口、51 行高：行 0..10 与视口相交（第 10 行顶部 518 < 528）
    NSRange comfortable = [PastePalBezelViewport visibleListRangeForOffset:0.0 viewportHeight:528.0 count:100 rowHeight:51.0];
    XCTAssertEqual(comfortable.location, 0u);
    XCTAssertEqual(comfortable.length, 11u);

    // 紧凑 43 行高：最多露出 13 行
    NSRange compact = [PastePalBezelViewport visibleListRangeForOffset:0.0 viewportHeight:528.0 count:100 rowHeight:43.0];
    XCTAssertEqual(compact.location, 0u);
    XCTAssertEqual(compact.length, 13u);

    // 底部恰好对齐下一行顶部时，不把下一行算作可见
    NSRange oneRow = [PastePalBezelViewport visibleListRangeForOffset:8.0 viewportHeight:51.0 count:100 rowHeight:51.0];
    XCTAssertEqual(oneRow.location, 0u);
    XCTAssertEqual(oneRow.length, 1u);

    NSRange middleRow = [PastePalBezelViewport visibleListRangeForOffset:59.0 viewportHeight:51.0 count:100 rowHeight:51.0];
    XCTAssertEqual(middleRow.location, 1u);
    XCTAssertEqual(middleRow.length, 1u);

    // 条目数不足时夹到末条
    NSRange tail = [PastePalBezelViewport visibleListRangeForOffset:0.0 viewportHeight:528.0 count:5 rowHeight:51.0];
    XCTAssertEqual(tail.location, 0u);
    XCTAssertEqual(tail.length, 5u);

    // 空列表与零视口返回空范围
    XCTAssertEqual([PastePalBezelViewport visibleListRangeForOffset:0.0 viewportHeight:528.0 count:0 rowHeight:51.0].length, 0u);
    XCTAssertEqual([PastePalBezelViewport visibleListRangeForOffset:0.0 viewportHeight:0.0 count:100 rowHeight:51.0].length, 0u);

    // 从第 3 行顶部开始，可见行 3..13
    NSRange scrolled = [PastePalBezelViewport visibleListRangeForOffset:161.0 viewportHeight:528.0 count:100 rowHeight:51.0];
    XCTAssertEqual(scrolled.location, 3u);
    XCTAssertEqual(scrolled.length, 11u);
}

- (void)testVisibleGridRangeIntersectionsAndOddTail
{
    // 行 0..2 可见（第 2 行顶部 516 < 528），共 3 行 6 条
    NSRange top = [PastePalBezelViewport visibleGridRangeForOffset:0.0 viewportHeight:528.0 count:100 cardHeight:240.0];
    XCTAssertEqual(top.location, 0u);
    XCTAssertEqual(top.length, 6u);

    // 卡片底部恰好等于视口顶部时不算可见：offset=252 从第 2 行开始
    NSRange afterCardZero = [PastePalBezelViewport visibleGridRangeForOffset:252.0 viewportHeight:528.0 count:100 cardHeight:240.0];
    XCTAssertEqual(afterCardZero.location, 2u);
    XCTAssertEqual(afterCardZero.length, 6u);

    // offset=250 时第 0 行仍有 2pt 可见，因此可见 4 行 8 条
    NSRange worstVisible = [PastePalBezelViewport visibleGridRangeForOffset:250.0 viewportHeight:528.0 count:100 cardHeight:240.0];
    XCTAssertEqual(worstVisible.location, 0u);
    XCTAssertEqual(worstVisible.length, 8u);

    // 视口底部恰好对齐第 3 行顶部 768 时，只可见行 0..2
    NSRange exactBottom = [PastePalBezelViewport visibleGridRangeForOffset:240.0 viewportHeight:528.0 count:100 cardHeight:240.0];
    XCTAssertEqual(exactBottom.location, 0u);
    XCTAssertEqual(exactBottom.length, 6u);

    // 视口底部恰好对齐第 2 行顶部 516 时，只可见行 0..1
    NSRange twoRows = [PastePalBezelViewport visibleGridRangeForOffset:12.0 viewportHeight:504.0 count:100 cardHeight:240.0];
    XCTAssertEqual(twoRows.location, 0u);
    XCTAssertEqual(twoRows.length, 4u);

    // 奇数尾行：最后一行只有左列有效，范围不包含越界的 ghost 项
    NSRange oddTail = [PastePalBezelViewport visibleGridRangeForOffset:240.0 viewportHeight:528.0 count:5 cardHeight:240.0];
    XCTAssertEqual(oddTail.location, 0u);
    XCTAssertEqual(oddTail.length, 5u);

    XCTAssertEqual([PastePalBezelViewport visibleGridRangeForOffset:0.0 viewportHeight:0.0 count:100 cardHeight:240.0].length, 0u);
    XCTAssertEqual([PastePalBezelViewport visibleGridRangeForOffset:0.0 viewportHeight:528.0 count:0 cardHeight:240.0].length, 0u);
}

- (void)testBufferedRangesRespectSlotCapacity
{
    // 列表最坏对齐：14 行可见 + 上下各 2 行 = 18，正好等于槽位容量
    NSRange listWorst = [PastePalBezelViewport bufferedListRangeForOffset:480.999
                                                        viewportHeight:528.0
                                                                 count:100
                                                             rowHeight:43.0
                                                            bufferRows:PastePalBezelListSlotBufferRows];
    XCTAssertEqual(listWorst.location, 8u);
    XCTAssertEqual(listWorst.length, 18u);
    XCTAssertEqual(listWorst.length, (NSUInteger)PastePalBezelListSlotCapacity);

    // 顶部缓冲被 0 夹取
    NSRange listTop = [PastePalBezelViewport bufferedListRangeForOffset:0.0
                                                      viewportHeight:528.0
                                                               count:100
                                                           rowHeight:51.0
                                                          bufferRows:PastePalBezelListSlotBufferRows];
    XCTAssertEqual(listTop.location, 0u);
    XCTAssertEqual(listTop.length, 13u);

    // 网格最坏对齐：4 行可见 + 上下各 1 行 = 6 行 12 条
    NSRange gridWorst = [PastePalBezelViewport bufferedGridRangeForOffset:750.0
                                                        viewportHeight:528.0
                                                                 count:100
                                                            cardHeight:240.0
                                                            bufferRows:PastePalBezelGridSlotBufferRows];
    XCTAssertEqual(gridWorst.location, 2u);
    XCTAssertEqual(gridWorst.length, 12u);
    XCTAssertLessThanOrEqual(gridWorst.length, (NSUInteger)PastePalBezelGridSlotCapacity);

    // 奇数尾行网格缓冲不越界
    NSRange gridOddTail = [PastePalBezelViewport bufferedGridRangeForOffset:240.0
                                                          viewportHeight:528.0
                                                                   count:5
                                                              cardHeight:240.0
                                                              bufferRows:PastePalBezelGridSlotBufferRows];
    XCTAssertEqual(gridOddTail.location, 0u);
    XCTAssertEqual(gridOddTail.length, 5u);

    // 扫描多种偏移（含小数）确认缓冲范围始终不超容量且包含可见范围
    NSUInteger maxListLength = 0;
    NSUInteger maxGridLength = 0;
    for (NSInteger step = 0; step <= 20000; step++) {
        CGFloat offset = (CGFloat)step * 0.5;
        NSRange listVisible = [PastePalBezelViewport visibleListRangeForOffset:offset
                                                              viewportHeight:528.0
                                                                       count:1000
                                                                   rowHeight:43.0];
        NSRange listBuffered = [PastePalBezelViewport bufferedListRangeForOffset:offset
                                                                 viewportHeight:528.0
                                                                          count:1000
                                                                      rowHeight:43.0
                                                                     bufferRows:PastePalBezelListSlotBufferRows];
        if (listBuffered.length > maxListLength) {
            maxListLength = listBuffered.length;
        }
        XCTAssertLessThanOrEqual(listBuffered.length, (NSUInteger)PastePalBezelListSlotCapacity);
        if (listVisible.length > 0) {
            XCTAssertLessThanOrEqual(listBuffered.location, listVisible.location);
            XCTAssertGreaterThanOrEqual(NSMaxRange(listBuffered), NSMaxRange(listVisible));
        }

        NSRange gridVisible = [PastePalBezelViewport visibleGridRangeForOffset:offset
                                                               viewportHeight:528.0
                                                                        count:1000
                                                                   cardHeight:240.0];
        NSRange gridBuffered = [PastePalBezelViewport bufferedGridRangeForOffset:offset
                                                                 viewportHeight:528.0
                                                                          count:1000
                                                                     cardHeight:240.0
                                                                     bufferRows:PastePalBezelGridSlotBufferRows];
        if (gridBuffered.length > maxGridLength) {
            maxGridLength = gridBuffered.length;
        }
        XCTAssertLessThanOrEqual(gridBuffered.length, (NSUInteger)PastePalBezelGridSlotCapacity);
        if (gridVisible.length > 0) {
            XCTAssertLessThanOrEqual(gridBuffered.location, gridVisible.location);
            XCTAssertGreaterThanOrEqual(NSMaxRange(gridBuffered), NSMaxRange(gridVisible));
        }
    }
    XCTAssertEqual(maxListLength, (NSUInteger)PastePalBezelListSlotCapacity);
    XCTAssertLessThanOrEqual(maxGridLength, (NSUInteger)PastePalBezelGridSlotCapacity);
}

- (void)testSlotIndexMappingIsInjectiveWithinCapacity
{
    XCTAssertEqual([PastePalBezelViewport slotIndexForDataIndex:0 capacity:18], 0);
    XCTAssertEqual([PastePalBezelViewport slotIndexForDataIndex:17 capacity:18], 17);
    XCTAssertEqual([PastePalBezelViewport slotIndexForDataIndex:18 capacity:18], 0);
    XCTAssertEqual([PastePalBezelViewport slotIndexForDataIndex:37 capacity:18], 1);
    XCTAssertEqual([PastePalBezelViewport slotIndexForDataIndex:-1 capacity:18], NSNotFound);
    XCTAssertEqual([PastePalBezelViewport slotIndexForDataIndex:5 capacity:0], NSNotFound);

    NSInteger capacities[2] = { PastePalBezelListSlotCapacity, PastePalBezelGridSlotCapacity };
    for (NSInteger c = 0; c < 2; c++) {
        NSInteger capacity = capacities[c];
        NSInteger starts[4] = { 0, 5, capacity - 1, 100 };
        for (NSInteger s = 0; s < 4; s++) {
            NSInteger start = starts[s];
            NSMutableSet *slots = [NSMutableSet set];
            for (NSInteger i = 0; i < capacity; i++) {
                NSInteger slot = [PastePalBezelViewport slotIndexForDataIndex:(start + i) capacity:capacity];
                XCTAssertTrue(slot >= 0 && slot < capacity);
                [slots addObject:[NSNumber numberWithInteger:slot]];
            }
            // 连续长度等于容量时，所有槽位一一对应
            XCTAssertEqual([slots count], (NSUInteger)capacity);
            // 再往后一个条目就会与首条冲突，因此范围长度必须 ≤ capacity
            XCTAssertEqual([PastePalBezelViewport slotIndexForDataIndex:start capacity:capacity],
                           [PastePalBezelViewport slotIndexForDataIndex:(start + capacity) capacity:capacity]);
        }
    }
}

- (void)testOverlappingRangesKeepStableSlotMapping
{
    // 滚动前后范围重叠的数据索引必须落到同一槽位，便于保留已绑定内容
    NSRange listA = [PastePalBezelViewport bufferedListRangeForOffset:0.0
                                                      viewportHeight:528.0
                                                               count:100
                                                           rowHeight:51.0
                                                          bufferRows:PastePalBezelListSlotBufferRows];
    NSRange listB = [PastePalBezelViewport bufferedListRangeForOffset:100.0
                                                      viewportHeight:528.0
                                                               count:100
                                                           rowHeight:51.0
                                                          bufferRows:PastePalBezelListSlotBufferRows];
    NSInteger listOverlap = 0;
    for (NSInteger i = (NSInteger)MAX(listA.location, listB.location);
         i < (NSInteger)MIN(NSMaxRange(listA), NSMaxRange(listB)); i++) {
        NSInteger slotA = [PastePalBezelViewport slotIndexForDataIndex:i capacity:PastePalBezelListSlotCapacity];
        NSInteger slotB = [PastePalBezelViewport slotIndexForDataIndex:i capacity:PastePalBezelListSlotCapacity];
        XCTAssertEqual(slotA, slotB);
        XCTAssertEqual(slotA, i % PastePalBezelListSlotCapacity);
        listOverlap++;
    }
    XCTAssertGreaterThan(listOverlap, 0);

    NSRange gridA = [PastePalBezelViewport bufferedGridRangeForOffset:0.0
                                                      viewportHeight:528.0
                                                               count:100
                                                          cardHeight:240.0
                                                          bufferRows:PastePalBezelGridSlotBufferRows];
    NSRange gridB = [PastePalBezelViewport bufferedGridRangeForOffset:250.0
                                                      viewportHeight:528.0
                                                               count:100
                                                          cardHeight:240.0
                                                          bufferRows:PastePalBezelGridSlotBufferRows];
    NSInteger gridOverlap = 0;
    for (NSInteger i = (NSInteger)MAX(gridA.location, gridB.location);
         i < (NSInteger)MIN(NSMaxRange(gridA), NSMaxRange(gridB)); i++) {
        NSInteger slotA = [PastePalBezelViewport slotIndexForDataIndex:i capacity:PastePalBezelGridSlotCapacity];
        NSInteger slotB = [PastePalBezelViewport slotIndexForDataIndex:i capacity:PastePalBezelGridSlotCapacity];
        XCTAssertEqual(slotA, slotB);
        XCTAssertEqual(slotA, i % PastePalBezelGridSlotCapacity);
        gridOverlap++;
    }
    XCTAssertGreaterThan(gridOverlap, 0);

    // 缓冲范围长度不超过容量时，范围内每个条目映射到唯一槽位
    NSMutableSet *gridSlots = [NSMutableSet set];
    for (NSUInteger i = gridB.location; i < NSMaxRange(gridB); i++) {
        [gridSlots addObject:[NSNumber numberWithUnsignedInteger:
            (NSUInteger)[PastePalBezelViewport slotIndexForDataIndex:(NSInteger)i
                                                             capacity:PastePalBezelGridSlotCapacity]]];
    }
    XCTAssertEqual([gridSlots count], (NSUInteger)gridB.length);
}

@end
