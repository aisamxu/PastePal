//
//  PastePalBezelViewport.h
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import <Foundation/Foundation.h>

// 浮窗几何常量统一收口在这里，UI 层直接引用，避免布局公式散落多处
extern const CGFloat PastePalBezelHeaderHeight;
extern const CGFloat PastePalBezelBaseWidth;
extern const CGFloat PastePalBezelBaseHeight;
extern const CGFloat PastePalBezelSearchMinHeight;
extern const CGFloat PastePalBezelPreviewWidth;
extern const CGFloat PastePalBezelListVerticalInset;
extern const CGFloat PastePalBezelRowHeightComfortable;
extern const CGFloat PastePalBezelRowHeightCompact;
extern const CGFloat PastePalBezelListInset;
extern const CGFloat PastePalBezelGridCardHeight;
extern const CGFloat PastePalBezelGridGap;
extern const CGFloat PastePalBezelGridInset;
extern const CGFloat PastePalBezelGridVerticalInset;

// 固定可见槽位虚拟化参数：列表最多 18 个槽位、网格最多 14 个槽位
// 列表：ceil(528/43) 个完整行 + 1 个半行 + 上下各 2 行缓冲 = 18
// 网格：ceil(528/252)+1 个完整行 + 上下各 1 行缓冲 + 额外 1 行余量 = 7 行 × 2 = 14
enum {
    PastePalBezelListSlotBufferRows = 2,
    PastePalBezelGridSlotBufferRows = 1,
    PastePalBezelListSlotCapacity = 18,
    PastePalBezelGridSlotCapacity = 14
};

/**
 * 浮窗列表与图片网格的纯几何/视口计算。
 *
 * 所有公式与 BezelWindow 原实现保持逐字等价（x=10/y=8 列表，x=20/y=12 网格等），
 * 只依赖 Foundation，便于 XCTest 锁定布局并在虚拟化槽位映射中复用。
 * index 均为当前筛选结果下标；返回的 NSRange 中 location 为数据索引、length 为条目数。
 */
@interface PastePalBezelViewport : NSObject

+ (CGFloat)rowHeightForCompact:(BOOL)compact;
+ (CGFloat)gridCardWidthForMainWidth:(CGFloat)mainWidth;
+ (CGFloat)searchWindowHeightForResultCount:(NSInteger)resultCount rowHeight:(CGFloat)rowHeight;

// 条目在 documentView 中的 frame
+ (NSRect)frameForListIndex:(NSInteger)index
                  mainWidth:(CGFloat)mainWidth
                  rowHeight:(CGFloat)rowHeight;
+ (NSRect)frameForGridIndex:(NSInteger)index
                  mainWidth:(CGFloat)mainWidth
                 cardHeight:(CGFloat)cardHeight;

// documentView 高度：内容不足时至少铺满视口
+ (CGFloat)listDocumentHeightForCount:(NSInteger)count
                            rowHeight:(CGFloat)rowHeight
                       viewportHeight:(CGFloat)viewportHeight;
+ (CGFloat)gridDocumentHeightForCount:(NSInteger)count
                           cardHeight:(CGFloat)cardHeight
                       viewportHeight:(CGFloat)viewportHeight;

// 滚动偏移 → 首条可见索引（与现有 firstVisibleIndex 公式完全一致）
+ (NSInteger)firstVisibleListIndexForOffset:(CGFloat)offset
                                  rowHeight:(CGFloat)rowHeight
                                      count:(NSInteger)count;
+ (NSInteger)firstVisibleGridIndexForOffset:(CGFloat)offset
                                 cardHeight:(CGFloat)cardHeight
                                     count:(NSInteger)count;

// 索引 → 目标滚动偏移（未夹取到内容末尾）
+ (CGFloat)listScrollOffsetForIndex:(NSInteger)index rowHeight:(CGFloat)rowHeight;
+ (CGFloat)gridScrollOffsetForIndex:(NSInteger)index cardHeight:(CGFloat)cardHeight;

// 夹取滚动偏移到 [0, documentHeight - viewportHeight]
+ (CGFloat)clampedScrollOffset:(CGFloat)offset
                documentHeight:(CGFloat)documentHeight
                viewportHeight:(CGFloat)viewportHeight;

// PageUp/PageDown 步长
+ (NSInteger)listPageStepForViewportHeight:(CGFloat)viewportHeight
                                 rowHeight:(CGFloat)rowHeight;
+ (NSInteger)gridPageStepForViewportHeight:(CGFloat)viewportHeight
                                cardHeight:(CGFloat)cardHeight;

// 与视口相交的可见条目范围（可能为空）
+ (NSRange)visibleListRangeForOffset:(CGFloat)offset
                      viewportHeight:(CGFloat)viewportHeight
                               count:(NSInteger)count
                           rowHeight:(CGFloat)rowHeight;
+ (NSRange)visibleGridRangeForOffset:(CGFloat)offset
                      viewportHeight:(CGFloat)viewportHeight
                               count:(NSInteger)count
                          cardHeight:(CGFloat)cardHeight;

// 在可见范围基础上向上下各扩展 bufferRows 行后的槽位绑定范围
+ (NSRange)bufferedListRangeForOffset:(CGFloat)offset
                       viewportHeight:(CGFloat)viewportHeight
                                count:(NSInteger)count
                            rowHeight:(CGFloat)rowHeight
                           bufferRows:(NSInteger)bufferRows;
+ (NSRange)bufferedGridRangeForOffset:(CGFloat)offset
                       viewportHeight:(CGFloat)viewportHeight
                                count:(NSInteger)count
                           cardHeight:(CGFloat)cardHeight
                           bufferRows:(NSInteger)bufferRows;

// 数据索引环形映射到固定槽位；连续范围长度 ≤ capacity 时保证单射
+ (NSInteger)slotIndexForDataIndex:(NSInteger)dataIndex capacity:(NSInteger)capacity;

@end
