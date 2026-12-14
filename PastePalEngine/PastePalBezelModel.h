//
//  PastePalBezelModel.h
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import <Foundation/Foundation.h>

@class PastePalClipping;

typedef enum {
    PastePalBezelFilterAll = 0,
    PastePalBezelFilterText = 1,
    PastePalBezelFilterImages = 2,
    PastePalBezelFilterLinks = 3,
    PastePalBezelFilterFavorites = 4
} PastePalBezelFilter;

/**
 * 浮窗的纯逻辑状态：保存当前 store 快照、筛选/搜索结果和选中位置。
 *
 * UI 只负责渲染；导航、搜索过滤、可见序号到 store 下标的映射都在这里完成，
 * 便于用 XCTest 和本地 harness 覆盖。所有 index 默认指“筛选结果数组”的下标，
 * storeIndexAtIndex: 才返回底层 store 的真实下标。
 */
@interface PastePalBezelModel : NSObject {
    NSArray *clippings;
    NSMutableArray *filteredIndexes;
    NSString *query;
    PastePalBezelFilter filter;
    NSInteger selectedIndex;
    NSInteger firstVisibleIndex;
    NSInteger savedSelectedIndex;
    NSInteger savedFirstVisibleIndex;
    BOOL hasSavedSearchState;
}

- (id)initWithClippings:(NSArray *)newClippings;

// 重新装载 store 快照；尽量按对象身份保留当前选中项
- (void)reloadWithClippings:(NSArray *)newClippings;

- (NSArray *)clippings;
- (NSArray *)filteredClippings;
- (NSInteger)count;
- (PastePalClipping *)clippingAtIndex:(NSInteger)index;
- (NSInteger)storeIndexAtIndex:(NSInteger)index;

- (NSString *)query;
- (void)setQuery:(NSString *)newQuery;
// 清空搜索并恢复到搜索前的选中项与滚动位置
- (void)clearQueryRestoringSelection;

- (PastePalBezelFilter)filter;
- (void)setFilter:(PastePalBezelFilter)newFilter;

- (NSInteger)selectedIndex;
- (void)setSelectedIndex:(NSInteger)newIndex;
- (PastePalClipping *)selectedClipping;

- (NSInteger)firstVisibleIndex;
- (void)setFirstVisibleIndex:(NSInteger)newIndex;

- (BOOL)moveSelectionBy:(NSInteger)delta wrap:(BOOL)wrap;
// 上下键/主快捷键/搜索方向键统一入口：direction > 0 向下，< 0 向上。
// 列表与图片网格都按筛选结果索引顺序逐项移动（两列网格 0→1→2→3…）。
- (BOOL)moveSelectionVerticallyByDirection:(NSInteger)direction wrap:(BOOL)wrap;
- (BOOL)pageSelectionBy:(NSInteger)rows wrap:(BOOL)wrap;
- (BOOL)moveSelectionToFirst;
- (BOOL)moveSelectionToLast;

// 可见第 slot 条（0 起）对应的真实 store 下标；越界返回 NSNotFound
- (NSInteger)storeIndexForVisibleSlot:(NSInteger)slot fromFirstVisible:(NSInteger)firstVisible;

// 在当前筛选/搜索结果中按运行时唯一 ID 查找可见下标；找不到返回 NSNotFound
- (NSInteger)indexOfClippingWithIdentifier:(unsigned long long)identifier;

// 返回 query 在 text 中的全部非重叠命中区间（NSValue 包裹 NSRange）
- (NSArray *)highlightRangesForQueryInString:(NSString *)text;

@end
