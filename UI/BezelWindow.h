//
//  BezelWindow.h
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import <Cocoa/Cocoa.h>
#import "PastePalBezelModel.h"

@class PastePalClipping;
@class BezelRowView;
@class BezelGridItemView;
@class BezelPreviewView;
@class BezelEmptyView;
@class BezelScrollIndicatorView;
@class BezelRootView;

@protocol BezelWindowDelegate <NSWindowDelegate>

// 列表态按键；搜索框聚焦时可打印字符不会走到这里
-(void)processBezelKeyDown:(NSEvent *)theEvent;
-(void)metaKeysReleased;
// 返回 YES 表示窗口快捷键已处理（⌘1–0、⌘,），否则交回 AppKit
-(BOOL)processBezelKeyEquivalent:(NSEvent *)theEvent;

-(void)bezelFilterDidChange:(PastePalBezelFilter)filter;
-(void)bezelQueryDidChange:(NSString *)query;
-(void)bezelSearchFieldDidBeginEditing;

// 搜索框内的方向键/翻页/回车/Esc 路由
-(void)bezelSearchMoveBy:(NSInteger)delta;
-(void)bezelSearchPageBy:(NSInteger)rows;
-(void)bezelSearchCommit;
-(void)bezelSearchCancel;

-(void)bezelDidSelectIndex:(NSInteger)index;
-(void)bezelDidActivateIndex:(NSInteger)index;

-(void)bezelPreviewDidRequestPaste;
-(void)bezelPreviewDidRequestFavorite;
-(void)bezelPreviewDidRequestDelete;
-(void)bezelPreviewDidRequestClose;

-(NSImage *)bezelThumbnailForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize;
-(NSImage *)bezelPreviewImageForClipping:(PastePalClipping *)clipping;

@end

/**
 * 多行剪贴板浮窗。
 *
 * 只负责渲染与输入转发：条目筛选、选中位置和 store 映射由 PastePalBezelModel
 * 与 AppController 维护。窗口完全由代码创建，不依赖 nib。
 */
@interface BezelWindow : NSPanel {
    id<BezelWindowDelegate> bezelDelegate;

    BezelRootView *rootView;
    NSVisualEffectView *effectView;
    NSView *backgroundView;
    NSImageView *brandIconView;
    NSTextField *brandLabel;
    NSSearchField *searchField;
    NSSegmentedControl *filterControl;
    NSScrollView *scrollView;
    NSView *documentView;
    BezelEmptyView *emptyView;
    BezelPreviewView *previewView;
    BezelScrollIndicatorView *scrollIndicator;

    NSArray *clippings;
    // 收藏条目：只用于行内星标显示，不参与列表与导航
    NSArray *favoriteClippings;
    NSMutableArray *rowViews;
    // 已创建但暂不使用的行/网格视图，复用而不是销毁后重建
    NSMutableArray *rowPool;
    NSMutableArray *gridPool;
    NSInteger selectedIndex;
    NSString *query;
    PastePalBezelFilter filter;
    NSInteger totalCount;
    BOOL showingGrid;
    BOOL previewVisible;
    // 预览收起动画进行中：列表仍按 760 布局，预览保持可见直到动画结束
    BOOL previewClosing;
    // 预览开合的窗口尺寸动画；窗口持有，delegate 为 assign
    NSAnimation *frameAnimation;
    BOOL suppressSearchNotifications;
    BOOL didLayoutOnce;
    BOOL applyingAppearance;
}

// 列表/搜索/图片网格共用的基础窗口尺寸（760×600）
+ (NSSize)defaultWindowSize;

- (id)initWithContentRect:(NSRect)contentRect;

- (void)setBezelDelegate:(id<BezelWindowDelegate>)newDelegate;

// 打开浮窗前重置：清空搜索、筛选归全部、关闭预览、回到第 1 条
- (void)resetForDisplay;

- (void)updateWithClippings:(NSArray *)newClippings
                  favorites:(NSArray *)newFavorites
              selectedIndex:(NSInteger)newSelectedIndex
                      query:(NSString *)newQuery
                     filter:(PastePalBezelFilter)newFilter
                 totalCount:(NSInteger)newTotalCount;

- (void)setSelectedIndex:(NSInteger)newIndex;
- (NSInteger)selectedIndex;

- (void)setAlpha:(float)newValue;

- (void)focusSearchField;
- (void)unfocusSearchField;
- (BOOL)isSearchFieldFocused;

// 可见区域第一条的筛选后下标，用于 ⌘1–0 映射
- (NSInteger)firstVisibleIndex;
// 把筛选后第 index 条滚到视口顶部；用于清空搜索后恢复原滚动位置
- (void)scrollToFirstVisibleIndex:(NSInteger)index;
// 一屏可移动的条目数
- (NSInteger)pageStep;
- (BOOL)isShowingImageGrid;
- (BOOL)isPreviewVisible;

- (void)showPreviewForClipping:(PastePalClipping *)clipping
                         image:(NSImage *)image
                          text:(NSString *)text
                       details:(NSArray *)details
                         title:(NSString *)title;
// 默认带动画；搜索词/筛选变化时用 hidePreviewAnimated:NO 立即让位
- (void)hidePreview;
- (void)hidePreviewAnimated:(BOOL)animated;

// 偏好变化后重新读取截断方式、行密度等并刷新
- (void)reloadPreferences;
// 外观偏好变化后重新应用深浅主题、模糊材质并刷新内容
- (void)applyAppearanceFromPreferences;

@end
