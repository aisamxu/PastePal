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
#import "PastePalImageStore.h"

@class PastePalClipping;
@class BezelRowView;
@class BezelGridItemView;
@class BezelPreviewView;
@class BezelEmptyView;
@class BezelScrollIndicatorView;
@class BezelRootView;
@class BezelImageRequestContext;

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

// 纯缓存查询：不访问磁盘/不触发解码
-(NSImage *)bezelCachedImageForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize;
// 异步请求缩略图/预览图：completion 在主线程回调，返回可取消句柄
-(PastePalImageRequest *)bezelRequestImageForClipping:(PastePalClipping *)clipping
                                          maxPixelSize:(NSInteger)maxPixelSize
                                             priority:(PastePalImageRequestPriority)priority
                                           completion:(PastePalImageCompletionBlock)completion;
-(void)bezelCancelImageRequest:(PastePalImageRequest *)request;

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
    // 搜索防抖：等待提交的最新查询文本与单次定时器
    NSString *pendingSearchQuery;
    NSTimer *searchDebounceTimer;
    NSSegmentedControl *filterControl;
    NSScrollView *scrollView;
    NSView *documentView;
    BezelEmptyView *emptyView;
    BezelPreviewView *previewView;
    BezelScrollIndicatorView *scrollIndicator;

    // 固定槽位虚拟化：两个容器始终挂在 documentView 上，互不隐藏
    NSView *listSlotContainer;
    NSView *gridSlotContainer;
    NSArray *clippings;
    // 固定数量的槽位绑定状态（列表 18、网格 14），视图只创建一次
    NSMutableArray *listSlotBindings;
    NSMutableArray *gridSlotBindings;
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
    // 当前预览内容与异步图片请求状态：切换/关闭预览时取消旧请求并递增 generation
    PastePalClipping *previewClipping;
    NSImage *previewImage;
    PastePalImageRequest *previewImageRequest;
    BezelImageRequestContext *previewImageRequestContext;
    NSUInteger previewGeneration;
    BOOL suppressSearchNotifications;
    BOOL didLayoutOnce;
    BOOL applyingAppearance;
    // 数据/外观/偏好版本号：槽位据此判断是否需要重绑或刷新
    NSUInteger queryRevision;
    NSUInteger appearanceRevision;
    NSUInteger preferenceRevision;
    BOOL suppressSlotUpdates;
    BOOL updatingVisibleSlots;

    // 行展示数据缓存：避免滚动/搜索/筛选时重复扫描全文、解析 URL/UTI 与格式化时间
    NSCache *displayCache;
    // 布局缓存：预览宽度动画期间 mainWidth 恒为 760，可跳过逐帧全量布局
    BOOL hasLayoutCache;
    CGFloat cachedLayoutWidth;
    CGFloat cachedLayoutHeight;
    CGFloat cachedLayoutMainWidth;
    BOOL cachedLayoutPreviewShown;
    // 滚动指示条几何缓存：滚动时只更新 thumb 位置
    BOOL hasScrollIndicatorGeometry;
    CGFloat scrollIndicatorX;
    CGFloat scrollIndicatorTrackHeight;
    CGFloat scrollIndicatorThumbHeight;
    CGFloat scrollIndicatorDocumentHeight;
    CGFloat scrollIndicatorViewportHeight;
    BOOL hasLastScrollIndicatorFrame;
    NSRect lastScrollIndicatorFrame;
}

// 列表/搜索/图片网格共用的基础窗口尺寸（760×600）
+ (NSSize)defaultWindowSize;

- (id)initWithContentRect:(NSRect)contentRect;

- (void)setBezelDelegate:(id<BezelWindowDelegate>)newDelegate;

// 打开浮窗前重置：清空搜索、筛选归全部、关闭预览、回到第 1 条
- (void)resetForDisplay;

- (void)updateWithClippings:(NSArray *)newClippings
              selectedIndex:(NSInteger)newSelectedIndex
                      query:(NSString *)newQuery
                     filter:(PastePalBezelFilter)newFilter
                 totalCount:(NSInteger)newTotalCount;

// 与上面相同，但同一批处理内把首条可见索引定位到 firstVisibleIndex（NSNotFound 表示沿用原滚动逻辑），
// 用于清空搜索恢复滚动位置/搜索时回顶部，避免刷新后再独立滚动一次
- (void)updateWithClippings:(NSArray *)newClippings
              selectedIndex:(NSInteger)newSelectedIndex
                      query:(NSString *)newQuery
                     filter:(PastePalBezelFilter)newFilter
                 totalCount:(NSInteger)newTotalCount
          firstVisibleIndex:(NSInteger)firstVisibleIndex;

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
                         title:(NSString *)title
                      favorite:(BOOL)favorite;
// 默认带动画；搜索词/筛选变化时用 hidePreviewAnimated:NO 立即让位
- (void)hidePreview;
- (void)hidePreviewAnimated:(BOOL)animated;

// 偏好变化后重新读取截断方式、行密度等并刷新
- (void)reloadPreferences;
// 外观偏好变化后重新应用深浅主题、模糊材质并刷新内容
- (void)applyAppearanceFromPreferences;

@end
