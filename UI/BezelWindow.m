//
//  BezelWindow.m
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import "BezelWindow.h"
#import "PastePalClipping.h"
#import "PastePalClipping+Bezel.h"
#import "PastePalBezelViewport.h"
#import <AppKit/AppKit.h>
#import <CoreServices/CoreServices.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

// 预览开合的窗口尺寸动画时长；其余几何常量与公式统一放到 PastePalBezelViewport
static const NSTimeInterval BezelPreviewAnimationDuration = 0.16;
// 搜索输入防抖：连续输入时合并刷新，清空/回车/方向键/Esc 会立即 flush
static const NSTimeInterval BezelSearchDebounceDelay = 0.12;

// 文案统一通过默认值回退到英文，中文等本地化由 Localizable.strings 提供
static NSString *BezelLocalized(NSString *key, NSString *fallback)
{
    return NSLocalizedStringWithDefaultValue(key, nil, [NSBundle mainBundle], fallback, @"");
}

// 当前界面语言对应的 locale，避免短日期跟随系统而不是 App 语言
static NSLocale *BezelDisplayLocale(void)
{
    NSString *language = [[[NSBundle mainBundle] preferredLocalizations] firstObject];
    if (language.length == 0) {
        language = [[NSLocale preferredLanguages] firstObject];
    }
    if (language.length == 0) {
        language = @"en";
    }
    return [NSLocale localeWithLocaleIdentifier:language];
}

static CGFloat BezelRowHeight(void)
{
    NSInteger density = [[NSUserDefaults standardUserDefaults] integerForKey:@"bezelRowDensity"];
    return [PastePalBezelViewport rowHeightForCompact:(density == 1)];
}

static NSInteger BezelTruncationMode(void)
{
    return [[NSUserDefaults standardUserDefaults] integerForKey:@"bezelTruncationMode"];
}

static BOOL BezelShowSourceIcon(void)
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:@"bezelShowSourceIcon"] == nil) {
        return YES;
    }
    return [defaults boolForKey:@"bezelShowSourceIcon"];
}

static BOOL BezelAutoScrollSelection(void)
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:@"bezelAutoScrollSelection"] == nil) {
        return YES;
    }
    return [defaults boolForKey:@"bezelAutoScrollSelection"];
}

// 浮窗外观偏好：0 跟随系统、1 浅色、2 深色
static const NSInteger BezelAppearanceSystem = 0;
static const NSInteger BezelAppearanceLight = 1;
static const NSInteger BezelAppearanceDark = 2;

static NSInteger BezelAppearanceMode(void)
{
    NSInteger mode = [[NSUserDefaults standardUserDefaults] integerForKey:@"bezelAppearance"];
    if (mode < BezelAppearanceSystem || mode > BezelAppearanceDark) {
        mode = BezelAppearanceSystem;
    }
    return mode;
}

// 当前浮窗是否使用深色配色。跟随系统时读系统外观；
// 10.13 没有系统深色模式，保持原本的深色浮窗，避免深浅控件混搭。
static BOOL BezelUsesDarkAppearance(void)
{
    NSInteger mode = BezelAppearanceMode();
    if (mode == BezelAppearanceLight) {
        return NO;
    }
    if (mode == BezelAppearanceDark) {
        return YES;
    }
    if (@available(macOS 10.14, *)) {
        NSString *match = [[NSApp effectiveAppearance] bestMatchFromAppearancesWithNames:
                           @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
        return [match isEqualToString:NSAppearanceNameDarkAqua];
    }
    return YES;
}

// 深浅两套灰度色；两套 alpha 分开传，逐处控制对比度
static NSColor *BezelGray(CGFloat darkWhite, CGFloat darkAlpha,
                          CGFloat lightWhite, CGFloat lightAlpha)
{
    if (BezelUsesDarkAppearance()) {
        return [NSColor colorWithCalibratedWhite:darkWhite alpha:darkAlpha];
    }
    return [NSColor colorWithCalibratedWhite:lightWhite alpha:lightAlpha];
}

// 深浅两套 RGB 色，用于背景渐变、搜索高亮等非灰度色
static NSColor *BezelRGB(CGFloat darkRed, CGFloat darkGreen, CGFloat darkBlue, CGFloat darkAlpha,
                         CGFloat lightRed, CGFloat lightGreen, CGFloat lightBlue, CGFloat lightAlpha)
{
    if (BezelUsesDarkAppearance()) {
        return [NSColor colorWithCalibratedRed:darkRed green:darkGreen blue:darkBlue alpha:darkAlpha];
    }
    return [NSColor colorWithCalibratedRed:lightRed green:lightGreen blue:lightBlue alpha:lightAlpha];
}

// 选中强调色跟随系统强调色；10.13 没有 controlAccentColor，退回两种模式各自的系统蓝
static NSColor *BezelSelectionAccentColor(void)
{
    if (@available(macOS 10.14, *)) {
        NSColor *accent = [[NSColor controlAccentColor] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
        if (accent != nil) {
            return accent;
        }
    }
    if (BezelUsesDarkAppearance()) {
        return [NSColor colorWithCalibratedRed:10.0/255.0 green:132.0/255.0 blue:255.0/255.0 alpha:1.0];
    }
    return [NSColor colorWithCalibratedRed:0.0 green:122.0/255.0 blue:255.0/255.0 alpha:1.0];
}

// 系统开启「减弱动态效果」时，选中与悬停的淡入淡出直接取消
static BOOL BezelReduceMotion(void)
{
    return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceMotion];
}

// 相对时间：刚刚 / N 分钟前 / N 小时前 / N 天前，超过一周用短日期
static NSString *BezelTimeString(NSInteger timestamp)
{
    if (timestamp <= 0) {
        return @"";
    }
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)timestamp];
    NSTimeInterval elapsed = -[date timeIntervalSinceNow];
    if (elapsed < 60) {
        return BezelLocalized(@"bezel.time.now", @"just now");
    }
    if (elapsed < 3600) {
        return [NSString stringWithFormat:BezelLocalized(@"bezel.time.minutes", @"%ld min ago"),
                (long)(elapsed / 60)];
    }
    if (elapsed < 86400) {
        return [NSString stringWithFormat:BezelLocalized(@"bezel.time.hours", @"%ld hr ago"),
                (long)(elapsed / 3600)];
    }
    if (elapsed < 604800) {
        return [NSString stringWithFormat:BezelLocalized(@"bezel.time.days", @"%ld d ago"),
                (long)(elapsed / 86400)];
    }
    // 短日期只在超过一周时使用；复用 formatter，避免每次绑定行都重新创建
    static NSDateFormatter *formatter = nil;
    static NSString *formatterLocaleIdentifier = nil;
    NSLocale *locale = BezelDisplayLocale();
    NSString *localeIdentifier = [locale localeIdentifier];
    if (formatter == nil || formatterLocaleIdentifier == nil ||
        ![formatterLocaleIdentifier isEqualToString:localeIdentifier]) {
        [formatter release];
        formatter = [[NSDateFormatter alloc] init];
        [formatter setLocale:locale];
        [formatter setDateStyle:NSDateFormatterShortStyle];
        [formatter setTimeStyle:NSDateFormatterNoStyle];
        [formatterLocaleIdentifier release];
        formatterLocaleIdentifier = [localeIdentifier copy];
    }
    return [formatter stringFromDate:date];
}

// 行副标题里的紧凑字节数：保留一位小数，避免 NSByteCountFormatter 的本地化长词
static NSString *BezelByteSizeString(unsigned long long bytes)
{
    if (bytes >= 1024ULL * 1024ULL) {
        return [NSString stringWithFormat:@"%.1f MB", (double)bytes / (1024.0 * 1024.0)];
    }
    if (bytes >= 1024ULL) {
        return [NSString stringWithFormat:@"%.1f KB", (double)bytes / 1024.0];
    }
    return [NSString stringWithFormat:@"%llu B", bytes];
}

// UTI 转紧凑格式名，与菜单和预览栏保持一致
static NSString *BezelFormatNameForUTI(NSString *uti)
{
    if ([uti length] == 0) {
        return @"";
    }
    NSString *extension = [(NSString *)UTTypeCopyPreferredTagWithClass((CFStringRef)uti,
                                                                        kUTTagClassFilenameExtension) autorelease];
    if ([extension length] > 0) {
        return [extension uppercaseString];
    }
    return [[[uti componentsSeparatedByString:@"."] lastObject] uppercaseString];
}

// 图片行主文本：只显示像素尺寸，不再带 "Image" 前缀
static NSString *BezelDimensionsStringForClipping(PastePalClipping *clipping)
{
    if ([clipping imagePixelWidth] <= 0 || [clipping imagePixelHeight] <= 0) {
        return @"";
    }
    return [NSString stringWithFormat:BezelLocalized(@"bezel.row.dimensions", @"%d × %d"),
            [clipping imagePixelWidth], [clipping imagePixelHeight]];
}

// 搜索命中区间：按实际显示的主行文本计算，图片行不会把完整 contents 的
// 命中范围错误套到裁剪后的尺寸文本上
static NSArray *BezelMatchRangesInText(NSString *text, NSString *query)
{
    NSMutableArray *ranges = [NSMutableArray array];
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

// 行副标题：文本行为“来源 App · 类型 · 大小”，图片行只保留“格式 · 大小”。
// 图片行的来源 App 与尺寸已按新布局移除，缺项自动跳过
static NSString *BezelSubtitleForClipping(PastePalClipping *clipping)
{
    NSMutableArray *parts = [NSMutableArray array];

    if ([clipping isImage]) {
        NSString *format = BezelFormatNameForUTI([clipping imageUTI]);
        if ([format length] > 0) {
            [parts addObject:format];
        }
        if ([clipping imageByteSize] > 0) {
            [parts addObject:BezelByteSizeString((unsigned long long)[clipping imageByteSize])];
        }
        return [parts componentsJoinedByString:@" · "];
    }

    NSString *appName = [clipping appLocalizedName];
    if ([appName length] > 0) {
        [parts addObject:appName];
    }

    if ([clipping isLink]) {
        [parts addObject:BezelLocalized(@"bezel.subtitle.link", @"Link")];
    } else {
        [parts addObject:BezelLocalized(@"bezel.subtitle.text", @"Text")];
        NSString *contents = [clipping contents];
        NSUInteger bytes = [contents lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        if (bytes > 0) {
            [parts addObject:BezelByteSizeString((unsigned long long)bytes)];
        }
    }
    return [parts componentsJoinedByString:@" · "];
}

// 来源图标缓存：历史较长时避免每一行都去问 NSWorkspace
static NSCache *BezelIconCache(void)
{
    static NSCache *cache = nil;
    if (cache == nil) {
        cache = [[NSCache alloc] init];
        [cache setCountLimit:32];
    }
    return cache;
}

static NSImage *BezelIconForBundleURL(NSString *bundleURL)
{
    if ([bundleURL length] == 0) {
        return nil;
    }
    NSImage *cached = [BezelIconCache() objectForKey:bundleURL];
    if (cached != nil) {
        return cached;
    }
    NSImage *icon = [[NSWorkspace sharedWorkspace] iconForFile:bundleURL];
    if (icon != nil) {
        [icon setSize:NSMakeSize(28, 28)];
        [BezelIconCache() setObject:icon forKey:bundleURL];
    }
    return icon;
}

#pragma mark - 浮窗私有接口

// 固定槽位的绑定状态：窗口只保留少量槽位，数据滚动时按 index % capacity 复用
@interface BezelSlotState : NSObject {
@public
    NSView *view;
    PastePalClipping *clipping;
    NSInteger boundIndex;
    NSUInteger queryRevision;
    NSUInteger preferenceRevision;
    NSUInteger appearanceRevision;
    NSUInteger bindingGeneration;
    BOOL inViewport;
    BOOL favorite;
}
- (id)initWithView:(NSView *)aView;
@end

@implementation BezelSlotState

- (id)initWithView:(NSView *)aView
{
    self = [super init];
    if (self) {
        // 视图由槽位状态、容器共同持有；解绑时只清状态，不销毁视图
        view = [aView retain];
        boundIndex = NSNotFound;
    }
    return self;
}

- (void)dealloc
{
    [view release];
    [clipping release];
    [super dealloc];
}

@end

// 行展示数据：同一 clipping 的文本/副标题/时间/图标只计算一次，直到数据或外观缓存失效
@interface BezelRowDisplayData : NSObject {
@public
    // 持有 clipping 防止对象释放后指针被复用导致缓存命中错误条目
    PastePalClipping *clipping;
    NSString *displayText;
    NSString *subtitle;
    NSString *timeText;
    NSImage *icon;
    BOOL isImage;
}
@end

@implementation BezelRowDisplayData

- (void)dealloc
{
    [clipping release];
    [displayText release];
    [subtitle release];
    [timeText release];
    [icon release];
    [super dealloc];
}

@end

// 异步图片请求上下文：block 只强持有 context；owner/token 为 assign，由视图/预览栏持有生命周期。
// 解绑或销毁时调用 invalidate 将 owner 置 nil 并取消 token，避免回调串到新绑定或已释放对象。
@protocol BezelImageRequestOwner <NSObject>
-(void)applyRequestedImage:(NSImage *)image context:(BezelImageRequestContext *)context;
@end

@interface BezelImageRequestContext : NSObject {
@public
    id<BezelImageRequestOwner> owner; // assign：发起请求的行/卡片/窗口
    NSUInteger generation;
    PastePalImageRequest *token; // assign：当前在途请求句柄
    PastePalClipping *clipping; // retained：用于校验回调对应的条目对象
    // 请求在返回 token 前同步回调时，先暂存结果，待调用方设置 token 后立即应用
    BOOL completedBeforeToken;
    NSImage *completedImage; // retained
}
-(void)invalidate;
@end

@implementation BezelImageRequestContext

-(void)invalidate
{
    owner = nil;
    token = nil;
    [completedImage release];
    completedImage = nil;
    completedBeforeToken = NO;
}

-(void)dealloc
{
    [clipping release];
    [completedImage release];
    [super dealloc];
}

@end

// 子视图与窗口同文件，先声明窗口的内部方法，避免各自重复实现
@interface BezelWindow () <NSSearchFieldDelegate, NSAnimationDelegate, BezelImageRequestOwner>
- (void)layoutContent;
- (void)updateEmptyView;
- (void)updateDocumentGeometry;
- (BezelRowDisplayData *)rowDisplayDataForClipping:(PastePalClipping *)clipping;
- (CGFloat)scrollOffsetForFirstVisibleIndex:(NSInteger)index;
- (void)updateVisibleSlots;
- (void)unbindSlot:(BezelSlotState *)slot;
- (void)unbindAllSlots:(NSArray *)slots;
- (void)updateBoundSlotSelectionAnimated:(BOOL)animated;
- (void)rowClickedAtIndex:(NSInteger)index clickCount:(NSInteger)clickCount;
- (void)previewPasteRequested;
- (void)previewFavoriteRequested;
- (void)previewDeleteRequested;
- (void)previewCloseRequested;
- (NSImage *)cachedImageForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize;
- (PastePalImageRequest *)requestImageForClipping:(PastePalClipping *)clipping
                                    maxPixelSize:(NSInteger)maxPixelSize
                                       priority:(PastePalImageRequestPriority)priority
                                     completion:(PastePalImageCompletionBlock)completion;
- (void)cancelImageRequest:(PastePalImageRequest *)request;
- (void)invalidatePreviewImageRequest;
- (void)beginPreviewImageRequestForClipping:(PastePalClipping *)clipping;
- (CGFloat)mainWidth;
- (CGFloat)gridCardHeight;
- (NSSize)desiredWindowSize;
- (NSRect)desiredWindowFrame;
- (void)applyDesiredWindowSize;
- (void)applyDesiredWindowSizeAnimated:(BOOL)animated;
- (void)startPreviewFrameAnimationToFrame:(NSRect)targetFrame;
- (void)stopPreviewFrameAnimation;
- (void)finishPreviewFrameAnimation:(NSAnimation *)animation;
- (void)updateScrollIndicator;
- (void)revealScrollIndicator;
- (void)fadeOutScrollIndicator;
- (void)hideScrollIndicatorImmediately;
- (void)clipViewBoundsChanged:(NSNotification *)notification;
- (void)cancelPendingSearchDebounce;
- (void)invalidateSearchDebounceTimer;
- (void)commitPendingSearchQuery;
- (void)flushPendingSearchDebounce;
- (void)notifySearchQueryDidChange:(NSString *)newQuery;
- (NSTextView *)searchFieldEditor;
- (BOOL)searchFieldHasMarkedText;
- (void)scrollSelectedIntoView;
- (CGFloat)listViewportHeight;
- (NSRect)frameForIndex:(NSInteger)index;
- (void)applyAppearanceFromPreferences;
- (void)appearanceDidChange;
- (void)applyWindowAppearance;
- (void)refreshStaticThemeColors;
@end

#pragma mark - 基础视图

// 翻转坐标系：滚动内容从上往下排版，滚动原点 0 对应顶部
@interface BezelFlippedView : NSView
@end

@implementation BezelFlippedView
- (BOOL)isFlipped
{
    return YES;
}
@end

// 槽位容器始终挂载，只切换 frame 与槽位绑定，不通过 hidden 或 add/remove 复用视图
@interface BezelSlotContainerView : BezelFlippedView
@end

@implementation BezelSlotContainerView

- (NSView *)hitTest:(NSPoint)point
{
    NSView *hit = [super hitTest:point];
    if (hit == nil || hit == self) {
        return nil;
    }
    // 只有命中已绑定槽位（解绑后 frame 已置零）才返回，空白处交还给文档视图
    NSView *slotView = hit;
    while (slotView != nil && [slotView superview] != self) {
        slotView = [slotView superview];
    }
    if (slotView == nil || NSIsEmptyRect([slotView frame])) {
        return nil;
    }
    return hit;
}

@end

// 根视图负责空白处点击失焦与外观变化通知
@interface BezelRootView : NSView {
    BezelWindow *owner;
}
- (void)setOwner:(BezelWindow *)newOwner;
@end

@implementation BezelRootView
- (void)setOwner:(BezelWindow *)newOwner
{
    owner = newOwner;
}

- (void)mouseDown:(NSEvent *)event
{
    // 点击浮窗空白处时搜索框应失焦，键盘操作回到列表
    [[self window] makeFirstResponder:nil];
    [super mouseDown:event];
}

- (void)viewDidChangeEffectiveAppearance
{
    // 10.13 没有该回调；先确认 NSView 类实现了它再调用 super，
    // 否则在旧系统上会向父类发送未知消息。
    if ([NSView instancesRespondToSelector:@selector(viewDidChangeEffectiveAppearance)]) {
        [super viewDidChangeEffectiveAppearance];
    }
    [owner performSelector:@selector(appearanceDidChange)];
}
@end

// 圆角渐变底：叠在 NSVisualEffectView 上，alpha 由偏好控制
@interface BezelBackgroundView : NSView {
    CGFloat backgroundAlpha;
}
- (void)setAlpha:(CGFloat)newAlpha;
@end

@implementation BezelBackgroundView

- (id)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        backgroundAlpha = 0.25;
    }
    return self;
}

- (void)setAlpha:(CGFloat)newAlpha
{
    backgroundAlpha = newAlpha;
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect
{
    NSRect bounds = [self bounds];
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:20 yRadius:20];

    // 滑块 0 时 overlay 完全让开，只留 vibrancy 模糊，让下方内容真正透出。
    // 0.4 次幂让低端下降更快，同时默认值 0.25 的观感与旧映射基本一致。
    CGFloat clamped = MAX(0.0, MIN(1.0, backgroundAlpha));
    CGFloat effective = 0.97 * pow(clamped, 0.4);
    // 深色用暗灰渐变，浅色用暖白渐变；透明度的映射两者一致
    NSGradient *gradient = [[NSGradient alloc] initWithColorsAndLocations:
                            BezelRGB(62.0/255.0, 62.0/255.0, 68.0/255.0, 0.94 * effective,
                                     250.0/255.0, 249.0/255.0, 246.0/255.0, 0.96 * effective), (CGFloat)0.0,
                            BezelRGB(38.0/255.0, 38.0/255.0, 43.0/255.0, 0.96 * effective,
                                     243.0/255.0, 241.0/255.0, 237.0/255.0, 0.97 * effective), (CGFloat)0.48,
                            BezelRGB(26.0/255.0, 26.0/255.0, 30.0/255.0, 0.97 * effective,
                                     235.0/255.0, 232.0/255.0, 227.0/255.0, 0.98 * effective), (CGFloat)1.0,
                            nil];
    [gradient drawInBezierPath:path angle:-90.0];
    [gradient release];

    // 完全透明时只留一圈极淡的边界，仍能辨认浮窗范围
    [BezelGray(1.0, 0.12, 0.0, 0.04 + 0.08 * effective) set];
    [path setLineWidth:1.0];
    [path stroke];
}

@end

// 顶部分类胶囊：自定义绘制，让底色贴近窗口背景，只让选中段略亮
@interface BezelSegmentedControl : NSSegmentedControl
@end

@implementation BezelSegmentedControl

- (void)setSelectedSegment:(NSInteger)selectedSegment
{
    // 内容刷新时筛选通常没变，值相同不触发重绘
    if ([self selectedSegment] == selectedSegment) {
        return;
    }
    [super setSelectedSegment:selectedSegment];
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect
{
    NSRect bounds = [self bounds];
    CGFloat height = NSHeight(bounds);
    CGFloat radius = height / 2.0;

    // 整条胶囊只比窗口亮一点，避免盖过列表的选中态
    NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 0.5, 0.5)
                                                         xRadius:radius - 0.5
                                                         yRadius:radius - 0.5];
    [BezelGray(1.0, 0.045, 0.0, 0.035) setFill];
    [pill fill];
    [BezelGray(1.0, 0.07, 0.0, 0.05) setStroke];
    [pill setLineWidth:1.0];
    [pill stroke];

    NSInteger selected = [self selectedSegment];
    NSInteger count = [self segmentCount];
    NSFont *font = [self font];
    if (font == nil) {
        font = [NSFont systemFontOfSize:11.0];
    }

    CGFloat x = 0.0;
    for (NSInteger i = 0; i < count; i++) {
        CGFloat width = [self widthForSegment:i];
        NSRect segmentRect = NSMakeRect(x, 0.0, width, height);
        if (i == selected) {
            // 选中段保持略亮，但对比度低于列表选中行
            NSRect highlightRect = NSInsetRect(segmentRect, 2.0, 2.5);
            CGFloat highlightRadius = MIN(8.0, NSHeight(highlightRect) / 2.0);
            NSBezierPath *highlight =
                [NSBezierPath bezierPathWithRoundedRect:highlightRect
                                                xRadius:highlightRadius
                                                yRadius:highlightRadius];
            [BezelGray(1.0, 0.14, 0.0, 0.11) setFill];
            [highlight fill];
            [BezelGray(1.0, 0.10, 0.0, 0.07) setStroke];
            [highlight setLineWidth:1.0];
            [highlight stroke];
        }

        NSString *label = [self labelForSegment:i];
        NSColor *labelColor = (i == selected)
            ? BezelGray(1.0, 0.96, 0.0, 0.90)
            : BezelGray(1.0, 0.58, 0.0, 0.55);
        NSDictionary *attributes = [NSDictionary dictionaryWithObjectsAndKeys:
            font, NSFontAttributeName,
            labelColor, NSForegroundColorAttributeName, nil];
        NSSize labelSize = [label sizeWithAttributes:attributes];
        [label drawAtPoint:NSMakePoint(x + (width - labelSize.width) / 2.0,
                                       (height - labelSize.height) / 2.0)
            withAttributes:attributes];
        x += width;
    }
}

@end

// 3pt 悬浮细指示条：只在滚动时浮现，停止后淡出；不参与鼠标命中
@interface BezelScrollIndicatorView : NSView
@end

@implementation BezelScrollIndicatorView

- (id)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        [self setWantsLayer:YES];
        [self setHidden:YES];
        [self setAlphaValue:0.0];
    }
    return self;
}

- (NSView *)hitTest:(NSPoint)point
{
    // 纯视觉提示，点击右侧边缘仍应落到列表行上
    return nil;
}

- (void)drawRect:(NSRect)dirtyRect
{
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:[self bounds]
                                                         xRadius:1.5
                                                         yRadius:1.5];
    [BezelGray(1.0, 0.26, 0.0, 0.28) set];
    [path fill];
}

@end

// 滚动视图只用于捕捉滚轮/触控板滚动，通知窗口浮现细指示条
@interface BezelScrollView : NSScrollView {
    BezelWindow *owner; // 窗口持有滚动视图，assign 避免循环引用
}
- (void)setOwner:(BezelWindow *)newOwner;
@end

@implementation BezelScrollView

- (void)setOwner:(BezelWindow *)newOwner
{
    owner = newOwner;
}

- (void)scrollWheel:(NSEvent *)event
{
    [super scrollWheel:event];
    [owner revealScrollIndicator];
}

@end

#pragma mark - 列表行

@interface BezelRowView : NSView <BezelImageRequestOwner> {
    BezelWindow *owner; // 窗口持有行视图，assign 避免循环引用
    PastePalClipping *clipping;
    NSInteger rowIndex;
    BOOL selected;
    BOOL hovered;
    BOOL compact;
    NSInteger truncationMode;
    BOOL showSourceIcon;
    NSString *query;
    NSTextField *sequenceField;
    NSTextField *contentField;
    NSTextField *subtitleField; // 副行：文本为来源/类型/大小，图片为格式/大小
    NSTextField *timeField;
    NSTextField *starField;
    BOOL starHidden;
    NSImageView *sourceIconView;
    NSImageView *thumbnailView;
    NSTrackingArea *trackingArea;
    BOOL trackingEnabled;
    BOOL hasContentState;
    NSUInteger appearanceRevision;
    BOOL hasAppliedHighlight;
    BOOL lastAppliedSelected;
    BOOL lastAppliedHovered;
    NSUInteger lastAppliedAppearanceRevision;
    BOOL hasLayout;
    NSSize lastLayoutSize;
    BOOL lastLayoutShowSourceIcon;
    BOOL lastLayoutIsImage;
    BOOL thumbnailAttempted;
    BOOL inViewport;
    NSUInteger imageGeneration;
    PastePalImageRequest *imageRequest;
    BezelImageRequestContext *imageRequestContext;
}
- (id)initWithOwner:(BezelWindow *)aOwner
              index:(NSInteger)anIndex
            compact:(BOOL)isCompact
     truncationMode:(NSInteger)mode
     showSourceIcon:(BOOL)showIcon
              query:(NSString *)aQuery
           clipping:(PastePalClipping *)aClipping;
- (void)updateWithOwner:(BezelWindow *)aOwner
                  index:(NSInteger)anIndex
                compact:(BOOL)isCompact
         truncationMode:(NSInteger)mode
         showSourceIcon:(BOOL)showIcon
                  query:(NSString *)aQuery
               clipping:(PastePalClipping *)aClipping
     appearanceRevision:(NSUInteger)revision;
- (void)refreshAppearanceWithRevision:(NSUInteger)revision;
- (void)setInViewport:(BOOL)inViewport;
- (void)setTrackingEnabled:(BOOL)enabled;
- (void)unbind;
- (void)setSelected:(BOOL)value animated:(BOOL)animated;
- (void)setQuery:(NSString *)value;
- (void)setHovered:(BOOL)value;
- (void)applyHighlightAppearanceAnimated:(BOOL)animated;
@end

@implementation BezelRowView

- (id)initWithOwner:(BezelWindow *)aOwner
              index:(NSInteger)anIndex
            compact:(BOOL)isCompact
     truncationMode:(NSInteger)mode
     showSourceIcon:(BOOL)showIcon
              query:(NSString *)aQuery
           clipping:(PastePalClipping *)aClipping
{
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        selected = NO;
        hovered = NO;

        // 选中/悬停底色由 backing layer 绘制：1pt 描边始终画在行内侧，
        // 切换状态只改颜色，行内容不会因为边框出现而位移 1px
        [self setWantsLayer:YES];
        [[self layer] setBorderWidth:1.0];
        [[self layer] setCornerRadius:8.0];

        sequenceField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        [sequenceField setEditable:NO];
        [sequenceField setSelectable:NO];
        [sequenceField setBordered:NO];
        [sequenceField setDrawsBackground:NO];
        [sequenceField setFont:[NSFont monospacedDigitSystemFontOfSize:10.5 weight:NSFontWeightRegular]];
        [self addSubview:sequenceField];

        sourceIconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
        [sourceIconView setImageScaling:NSImageScaleProportionallyUpOrDown];
        [sourceIconView setImageAlignment:NSImageAlignCenter];
        [sourceIconView setEditable:NO];
        [self addSubview:sourceIconView];

        contentField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        [contentField setEditable:NO];
        [contentField setSelectable:NO];
        [contentField setBordered:NO];
        [contentField setDrawsBackground:NO];
        [contentField setFont:[NSFont systemFontOfSize:12.5]];
        NSTextFieldCell *contentCell = (NSTextFieldCell *)[contentField cell];
        [contentCell setWraps:NO];
        [contentCell setUsesSingleLineMode:YES];
        [contentCell setScrollable:NO];
        [contentCell setLineBreakMode:(truncationMode == 0 ? NSLineBreakByTruncatingMiddle : NSLineBreakByTruncatingTail)];
        [self addSubview:contentField];

        // 设计稿每行两行文字：主内容 + 来源/类型/大小
        subtitleField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        [subtitleField setEditable:NO];
        [subtitleField setSelectable:NO];
        [subtitleField setBordered:NO];
        [subtitleField setDrawsBackground:NO];
        [subtitleField setFont:[NSFont systemFontOfSize:10.5]];
        [[subtitleField cell] setWraps:NO];
        [[subtitleField cell] setUsesSingleLineMode:YES];
        [[subtitleField cell] setLineBreakMode:NSLineBreakByTruncatingTail];
        [self addSubview:subtitleField];

        thumbnailView = [[NSImageView alloc] initWithFrame:NSZeroRect];
        [thumbnailView setImageScaling:NSImageScaleProportionallyUpOrDown];
        [thumbnailView setImageAlignment:NSImageAlignCenter];
        [thumbnailView setEditable:NO];
        [thumbnailView setWantsLayer:YES];
        [[thumbnailView layer] setCornerRadius:4.0];
        [[thumbnailView layer] setMasksToBounds:YES];
        [self addSubview:thumbnailView];

        timeField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        [timeField setEditable:NO];
        [timeField setSelectable:NO];
        [timeField setBordered:NO];
        [timeField setDrawsBackground:NO];
        [timeField setAlignment:NSRightTextAlignment];
        [timeField setFont:[NSFont systemFontOfSize:10.0]];
        [self addSubview:timeField];

        // 收藏星标固定在时间下方；不是收藏条目时隐藏
        starField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        [starField setStringValue:@"★"];
        [starField setEditable:NO];
        [starField setSelectable:NO];
        [starField setBordered:NO];
        [starField setDrawsBackground:NO];
        [starField setAlignment:NSRightTextAlignment];
        [starField setFont:[NSFont systemFontOfSize:10.0]];
        [starField setTextColor:BezelRGB(1.0, 0.80, 0.25, 1.0,
                                          0.85, 0.60, 0.0, 1.0)];
        [starField setHidden:YES];
        [self addSubview:starField];

        starHidden = YES;
        trackingEnabled = NO;
        [self updateWithOwner:aOwner
                        index:anIndex
                      compact:isCompact
               truncationMode:mode
               showSourceIcon:showIcon
                        query:aQuery
                     clipping:aClipping
           appearanceRevision:0];
        // 初始视图还未绑定数据，首次绑定时必须重新应用一次高亮状态并完成布局
        hasContentState = NO;
        hasAppliedHighlight = NO;
        hasLayout = NO;
    }
    return self;
}

// 固定槽位复用：绑定新数据时只更新变化的内容，不重建子视图。
- (void)updateWithOwner:(BezelWindow *)aOwner
                  index:(NSInteger)anIndex
                compact:(BOOL)isCompact
         truncationMode:(NSInteger)mode
         showSourceIcon:(BOOL)showIcon
                  query:(NSString *)aQuery
               clipping:(PastePalClipping *)aClipping
     appearanceRevision:(NSUInteger)revision
{
    // 收藏状态可能在同一 clipping 上原地变化，先同步星标显示
    BOOL desiredStarHidden = !(aClipping != nil && [aClipping isFavorite]);
    if (starHidden != desiredStarHidden) {
        starHidden = desiredStarHidden;
        [starField setHidden:desiredStarHidden];
    }

    BOOL sameQuery = (query == aQuery) ||
        (query != nil && aQuery != nil && [query isEqualToString:aQuery]);
    BOOL sameClipping = (clipping == aClipping);
    BOOL sameIndex = (rowIndex == anIndex);
    BOOL sameOptions = (owner == aOwner && compact == isCompact &&
                        truncationMode == mode && showSourceIcon == showIcon);
    if (hasContentState && sameClipping && sameQuery && sameIndex && sameOptions) {
        if (appearanceRevision != revision) {
            appearanceRevision = revision;
            [self refreshAppearance];
            return;
        }
        return;
    }

    BOOL wasInitialized = hasContentState;
    BOOL clippingChanged = !sameClipping;
    BOOL queryChanged = !sameQuery;
    BOOL indexChanged = !sameIndex;
    BOOL optionsChanged = !sameOptions;
    BOOL wasImage = (clipping != nil && [clipping isImage]);

    owner = aOwner;
    rowIndex = anIndex;
    compact = isCompact;
    truncationMode = mode;
    showSourceIcon = showIcon;
    appearanceRevision = revision;

    if (queryChanged) {
        NSString *copied = [aQuery copy];
        [query release];
        query = copied;
    }
    if (clippingChanged) {
        // 换图前先取消旧请求并失效上下文，回调不会再写入新条目
        [self invalidateImageRequest];
        [aClipping retain];
        [clipping release];
        clipping = aClipping;
        thumbnailAttempted = NO;
        [thumbnailView setImage:nil];
    }

    BOOL isImage = (clipping != nil && [clipping isImage]);
    if (clippingChanged || indexChanged) {
        if (rowIndex >= 0) {
            [sequenceField setStringValue:[NSString stringWithFormat:@"%ld", (long)(rowIndex + 1)]];
        } else {
            [sequenceField setStringValue:@""];
        }
    }
    if (clippingChanged) {
        // 文本、副标题、时间和来源图标从窗口级展示缓存读取，避免滚动/搜索时重复计算
        BezelRowDisplayData *data = [owner rowDisplayDataForClipping:clipping];
        [sourceIconView setImage:(data != nil ? data->icon : nil)];
        [subtitleField setStringValue:(data != nil ? data->subtitle : @"")];
        // 图片行两行信息都靠右；文本行保持左对齐
        [subtitleField setAlignment:(isImage ? NSRightTextAlignment : NSLeftTextAlignment)];
        [timeField setStringValue:(data != nil ? data->timeText : @"")];
    }
    if (clipping == nil || !isImage) {
        [thumbnailView setImage:nil];
    }

    hasContentState = YES;
    if (!wasInitialized || clippingChanged || queryChanged || optionsChanged) {
        [self refreshAppearance];
    }
    // 只有尺寸相关条件变化才触发重新布局：文本换文本、仅索引变化都不改变子视图 frame
    if (!wasInitialized || optionsChanged || (clippingChanged && wasImage != isImage)) {
        [self setNeedsLayout:YES];
    }
}

- (void)dealloc
{
    // 视图销毁前取消在途请求，避免异步回调访问已释放视图
    [self invalidateImageRequest];
    [clipping release];
    [query release];
    [sequenceField release];
    [sourceIconView release];
    [contentField release];
    [subtitleField release];
    [thumbnailView release];
    [timeField release];
    [starField release];
    [trackingArea release];
    [super dealloc];
}

// 槽位解绑：清空内容、图片、高亮与跟踪区域，但保留视图对象本身等待下次复用
- (void)unbind
{
    // 先取消在途图片请求并失效上下文，再清 owner
    [self invalidateImageRequest];
    [self setTrackingEnabled:NO];
    owner = nil;
    rowIndex = NSNotFound;
    hovered = NO;
    selected = NO;
    inViewport = NO;
    hasContentState = NO;
    thumbnailAttempted = NO;
    hasLayout = NO;
    hasAppliedHighlight = NO;
    lastAppliedSelected = NO;
    lastAppliedHovered = NO;
    lastAppliedAppearanceRevision = 0;

    CALayer *layer = [self layer];
    if (layer != nil) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [layer setBackgroundColor:[[NSColor clearColor] CGColor]];
        [layer setBorderColor:[[NSColor clearColor] CGColor]];
        [CATransaction commit];
        [layer removeAnimationForKey:@"bezel.backgroundColor"];
        [layer removeAnimationForKey:@"bezel.borderColor"];
    }

    [clipping release];
    clipping = nil;
    [query release];
    query = nil;

    [sequenceField setStringValue:@""];
    [sourceIconView setImage:nil];
    [contentField setStringValue:@""];
    [subtitleField setStringValue:@""];
    [thumbnailView setImage:nil];
    [timeField setStringValue:@""];
    [starField setHidden:YES];
    starHidden = YES;

    [self setFrame:NSZeroRect];
    [self setNeedsLayout:YES];
}

- (void)refreshAppearance
{
    // 选中态不再反白或染蓝：主/次文字、来源图标在所有状态下保持同一套颜色
    NSColor *primary = BezelGray(1.0, 0.93, 0.0, 0.88);
    NSColor *secondary = BezelGray(1.0, 0.57, 0.0, 0.50);

    [sequenceField setTextColor:secondary];
    [subtitleField setTextColor:secondary];
    [timeField setTextColor:secondary];

    // 复用槽位新建行时还没有 clipping，先按空字符串渲染，避免 initWithString:nil
    BezelRowDisplayData *data = (owner != nil ? [owner rowDisplayDataForClipping:clipping] : nil);
    NSString *display = (data != nil ? data->displayText : @"");
    if (display == nil) {
        display = @"";
    }
    BOOL isImage = (data != nil && data->isImage);

    NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
    [paragraph setLineBreakMode:(truncationMode == 0 ? NSLineBreakByTruncatingMiddle : NSLineBreakByTruncatingTail)];
    // 图片行文字在缩略图右侧右对齐；文本行保持左对齐
    [paragraph setAlignment:(isImage ? NSRightTextAlignment : NSLeftTextAlignment)];
    NSDictionary *baseAttributes = [NSDictionary dictionaryWithObjectsAndKeys:
                                    [NSFont systemFontOfSize:12.5], NSFontAttributeName,
                                    primary, NSForegroundColorAttributeName,
                                    paragraph, NSParagraphStyleAttributeName,
                                    nil];
    [paragraph release];

    NSMutableAttributedString *attributed = [[NSMutableAttributedString alloc] initWithString:display
                                                                                   attributes:baseAttributes];
    // 搜索命中统一用黄底，选中行背景只是一层低透明度强调色，不再需要反白
    NSColor *highlightBackground = BezelRGB(1.0, 199.0/255.0, 0.0, 0.22,
                                            1.0, 190.0/255.0, 0.0, 0.30);
    NSColor *highlightText = BezelRGB(1.0, 223.0/255.0, 138.0/255.0, 1.0,
                                      120.0/255.0, 82.0/255.0, 0.0, 1.0);
    // 用实际显示文本计算命中区间：图片行显示的是尺寸，不能直接套用完整 contents 的 range
    for (NSValue *value in BezelMatchRangesInText(display, query)) {
        NSRange range = [value rangeValue];
        [attributed addAttribute:NSBackgroundColorAttributeName value:highlightBackground range:range];
        [attributed addAttribute:NSForegroundColorAttributeName value:highlightText range:range];
    }
    [contentField setAttributedStringValue:attributed];
    [attributed release];

    // 主题切换或行复用后重新按当前状态取色（状态未变时 applyHighlight 会早退）
    [self applyHighlightAppearanceAnimated:NO];
}

- (void)refreshAppearanceWithRevision:(NSUInteger)revision
{
    appearanceRevision = revision;
    [self refreshAppearance];
}

// 取消当前缩略图请求并让旧回调失效；已显示的图片保留到换绑定/解绑时清空
- (void)invalidateImageRequest
{
    imageGeneration += 1;
    if (imageRequestContext != nil) {
        [imageRequestContext invalidate];
        [imageRequestContext release];
        imageRequestContext = nil;
    }
    if (imageRequest != nil) {
        PastePalImageRequest *token = imageRequest;
        imageRequest = nil;
        if (owner != nil) {
            [owner cancelImageRequest:token];
        } else {
            [token cancel];
        }
        [token release];
    }
}

// 只有进入视口才加载缩略图；缓冲行先只渲染文本，避免滚动时批量解码
- (void)setInViewport:(BOOL)inViewportValue
{
    if (inViewport == inViewportValue) {
        if (inViewportValue) {
            [self startThumbnailLoadIfNeeded];
        }
        return;
    }
    inViewport = inViewportValue;
    if (!inViewport) {
        // 离开视口时取消在途请求，并允许再次进入视口时重新发起
        if (imageRequest != nil) {
            [self invalidateImageRequest];
            thumbnailAttempted = NO;
        }
        return;
    }
    [self startThumbnailLoadIfNeeded];
}

- (void)startThumbnailLoadIfNeeded
{
    if (!inViewport || owner == nil || clipping == nil || ![clipping isImage] || thumbnailAttempted) {
        return;
    }
    thumbnailAttempted = YES;
    NSInteger maxPixelSize = 120;
    NSImage *cached = [owner cachedImageForClipping:clipping maxPixelSize:maxPixelSize];
    if (cached != nil) {
        [thumbnailView setImage:cached];
        return;
    }
    BezelImageRequestContext *context = [[BezelImageRequestContext alloc] init];
    context->owner = self;
    context->generation = imageGeneration;
    context->clipping = [clipping retain];
    // block 只强持有 context；context 内的 owner/token 为 assign，不形成循环引用
    PastePalImageRequest *token = [owner requestImageForClipping:clipping
                                                     maxPixelSize:maxPixelSize
                                                        priority:PastePalImageRequestPriorityLow
                                                      completion:^(NSImage *image) {
        BezelImageRequestContext *ctx = context;
        if (ctx->owner == nil) {
            return;
        }
        if (ctx->token == nil) {
            // 请求在返回 token 前同步回调：暂存结果，交给调用方在设置 token 后应用
            [ctx->completedImage release];
            ctx->completedImage = [image retain];
            ctx->completedBeforeToken = YES;
            return;
        }
        if ([ctx->token isCancelled]) {
            return;
        }
        [ctx->owner applyRequestedImage:image context:ctx];
    }];
    if (token == nil) {
        [context invalidate];
        [context release];
        thumbnailAttempted = NO;
        return;
    }
    context->token = token;
    imageRequestContext = context;
    imageRequest = [token retain];
    if (context->completedBeforeToken) {
        NSImage *completedImage = [context->completedImage retain];
        [self applyRequestedImage:completedImage context:context];
        [completedImage release];
    }
}

// 异步图片回调：generation、当前 clipping、当前 token 三重校验通过后才应用
- (void)applyRequestedImage:(NSImage *)image context:(BezelImageRequestContext *)context
{
    if (context == nil || context != imageRequestContext || context->owner != self) {
        return;
    }
    if (context->generation != imageGeneration || context->clipping != clipping) {
        return;
    }
    PastePalImageRequest *token = imageRequest;
    if (token == nil || token != context->token || [token isCancelled]) {
        return;
    }
    [imageRequestContext invalidate];
    [imageRequestContext release];
    imageRequestContext = nil;
    [imageRequest release];
    imageRequest = nil;
    if (clipping != nil && [clipping isImage]) {
        [thumbnailView setImage:image];
    }
}

- (void)setSelected:(BOOL)value animated:(BOOL)animated
{
    if (selected == value) {
        return;
    }
    selected = value;
    [self applyHighlightAppearanceAnimated:animated];
}

- (void)setHovered:(BOOL)value
{
    if (hovered == value) {
        return;
    }
    hovered = value;
    // 选中态优先；悬停变化不覆盖选中色，也不打断进行中的选中过渡
    if (!selected) {
        [self applyHighlightAppearanceAnimated:NO];
    }
}

// 选中：强调色填充 + 1pt 内侧描边；悬停：中性灰填充，无描边。
// 淡入 120ms / 淡出 100ms，进入 ease-out、离开 ease-in；
// 面板刚弹出时由首次 updateWithClippings 走非动画路径，直接显示初始选中行。
- (void)applyHighlightAppearanceAnimated:(BOOL)animated
{
    CALayer *layer = [self layer];
    if (layer == nil) {
        return;
    }
    // 状态与外观版本都没变时不写 layer，避免刷新文本时重复提交图层属性
    if (hasAppliedHighlight &&
        lastAppliedSelected == selected &&
        lastAppliedHovered == hovered &&
        lastAppliedAppearanceRevision == appearanceRevision) {
        return;
    }

    BOOL dark = BezelUsesDarkAppearance();
    NSColor *accent = BezelSelectionAccentColor();
    NSColor *fillColor = [NSColor clearColor];
    NSColor *strokeColor = [NSColor clearColor];
    if (selected) {
        // 浅色模式蓝底在白底上的视觉重量更大，透明度要比深色模式更低
        fillColor = [accent colorWithAlphaComponent:(dark ? 0.20 : 0.12)];
        strokeColor = [accent colorWithAlphaComponent:(dark ? 0.55 : 0.40)];
    } else if (hovered) {
        fillColor = BezelGray(1.0, 0.05, 0.0, 0.04);
    }

    // 连续按方向键时从当前呈现值起步，避免动画从上一帧跳变
    CALayer *presentation = [layer presentationLayer];
    id fromFill = (id)(presentation ? presentation.backgroundColor : layer.backgroundColor);
    id fromStroke = (id)(presentation ? presentation.borderColor : layer.borderColor);
    if (fromFill != NULL) {
        CFRetain(fromFill);
    }
    if (fromStroke != NULL) {
        CFRetain(fromStroke);
    }

    CFTimeInterval duration = 0.0;
    if (animated && !BezelReduceMotion()) {
        duration = selected ? 0.12 : 0.10;
    }

    // 先写模型值，再用显式动画从旧色过渡到目标色
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [layer setBorderWidth:1.0];
    [layer setCornerRadius:8.0];
    [layer setBackgroundColor:[fillColor CGColor]];
    [layer setBorderColor:[strokeColor CGColor]];
    [CATransaction commit];

    if (duration > 0.0) {
        CAMediaTimingFunction *timing = [CAMediaTimingFunction functionWithName:
                                         (selected ? kCAMediaTimingFunctionEaseOut
                                                   : kCAMediaTimingFunctionEaseIn)];
        CABasicAnimation *fillAnimation = [CABasicAnimation animationWithKeyPath:@"backgroundColor"];
        [fillAnimation setFromValue:(fromFill != NULL ? fromFill : (id)[[NSColor clearColor] CGColor])];
        [fillAnimation setToValue:(id)[fillColor CGColor]];
        [fillAnimation setDuration:duration];
        [fillAnimation setTimingFunction:timing];
        [layer addAnimation:fillAnimation forKey:@"bezel.backgroundColor"];

        CABasicAnimation *strokeAnimation = [CABasicAnimation animationWithKeyPath:@"borderColor"];
        [strokeAnimation setFromValue:(fromStroke != NULL ? fromStroke : (id)[[NSColor clearColor] CGColor])];
        [strokeAnimation setToValue:(id)[strokeColor CGColor]];
        [strokeAnimation setDuration:duration];
        [strokeAnimation setTimingFunction:timing];
        [layer addAnimation:strokeAnimation forKey:@"bezel.borderColor"];
    } else {
        // 立即切换时清掉上一轮可能仍在进行的过渡，避免旧动画继续修改表现层
        [layer removeAnimationForKey:@"bezel.backgroundColor"];
        [layer removeAnimationForKey:@"bezel.borderColor"];
    }

    if (fromFill != NULL) {
        CFRelease(fromFill);
    }
    if (fromStroke != NULL) {
        CFRelease(fromStroke);
    }

    hasAppliedHighlight = YES;
    lastAppliedSelected = selected;
    lastAppliedHovered = hovered;
    lastAppliedAppearanceRevision = appearanceRevision;
}

- (void)setQuery:(NSString *)value
{
    if (query == value || [query isEqualToString:value]) {
        return;
    }
    NSString *copied = [value copy];
    [query release];
    query = copied;
    [self refreshAppearance];
}

- (void)layout
{
    [super layout];
    NSRect bounds = [self bounds];
    // 尺寸与显示条件都没变时无需逐项重设子视图 frame
    BOOL isImage = (clipping != nil && [clipping isImage]);
    if (hasLayout &&
        NSEqualSizes(bounds.size, lastLayoutSize) &&
        lastLayoutShowSourceIcon == showSourceIcon &&
        lastLayoutIsImage == isImage) {
        return;
    }
    CGFloat height = bounds.size.height;
    CGFloat contentX = showSourceIcon ? 76.0 : 38.0;
    CGFloat timeWidth = 80.0;
    CGFloat timeX = bounds.size.width - 10.0 - timeWidth;
    // 图片行：缩略图在左，信息区从缩略图右侧 12pt 开始，右边界停在时间列前；
    // 文本行没有缩略图，正文仍从 contentX 开始并延伸到时间列
    CGFloat thumbWidth = isImage ? 60.0 : 0.0;
    CGFloat thumbHeight = MIN(36.0, height - 12.0);
    CGFloat textX = isImage ? contentX + thumbWidth + 12.0 : contentX;
    CGFloat contentWidth = MAX(40.0, timeX - 10.0 - textX);

    // 两行文字整体垂直居中：主行占上半，副行占下半，间距 3
    CGFloat mainY = height / 2.0;
    CGFloat subtitleY = mainY - 16.0;

    [sequenceField setFrame:NSMakeRect(10.0, (height - 14.0) / 2.0, 18.0, 14.0)];
    [sourceIconView setFrame:NSMakeRect(38.0, (height - 28.0) / 2.0, 28.0, 28.0)];
    [sourceIconView setHidden:!showSourceIcon];
    [contentField setFrame:NSMakeRect(textX, mainY, contentWidth, 16.0)];
    [subtitleField setFrame:NSMakeRect(textX, subtitleY, contentWidth, 13.0)];
    [thumbnailView setFrame:NSMakeRect(contentX, (height - thumbHeight) / 2.0, thumbWidth, thumbHeight)];
    [thumbnailView setHidden:!isImage];
    [timeField setFrame:NSMakeRect(timeX, mainY + 1.0, timeWidth, 13.0)];
    [starField setFrame:NSMakeRect(timeX, subtitleY, timeWidth, 13.0)];

    hasLayout = YES;
    lastLayoutSize = bounds.size;
    lastLayoutShowSourceIcon = showSourceIcon;
    lastLayoutIsImage = isImage;
}

- (void)setTrackingEnabled:(BOOL)enabled
{
    if (trackingEnabled == enabled) {
        return;
    }
    trackingEnabled = enabled;
    if (!enabled) {
        if (trackingArea != nil) {
            [self removeTrackingArea:trackingArea];
            [trackingArea release];
            trackingArea = nil;
        }
    } else {
        [self updateTrackingAreas];
    }
}

- (void)updateTrackingAreas
{
    [super updateTrackingAreas];
    // 槽位会在 document 内移动位置，InVisibleRect 让跟踪区域自动跟随当前可见范围
    if (trackingArea != nil) {
        [self removeTrackingArea:trackingArea];
        [trackingArea release];
        trackingArea = nil;
    }
    if (!trackingEnabled) {
        return;
    }
    trackingArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                options:(NSTrackingMouseEnteredAndExited |
                                                         NSTrackingActiveInKeyWindow |
                                                         NSTrackingInVisibleRect)
                                                  owner:self
                                               userInfo:nil];
    [self addTrackingArea:trackingArea];
}

- (void)mouseEntered:(NSEvent *)event
{
    if (rowIndex == NSNotFound || owner == nil) {
        return;
    }
    [self setHovered:YES];
}

- (void)mouseExited:(NSEvent *)event
{
    if (rowIndex == NSNotFound || owner == nil) {
        return;
    }
    [self setHovered:NO];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (void)mouseDown:(NSEvent *)event
{
    // 槽位可能刚被解绑/复用，点击前再次确认当前仍有有效绑定
    if (rowIndex == NSNotFound || owner == nil) {
        return;
    }
    [owner rowClickedAtIndex:rowIndex clickCount:[event clickCount]];
}

@end

#pragma mark - 图片网格卡片

@interface BezelGridItemView : NSView <BezelImageRequestOwner> {
    BezelWindow *owner;
    PastePalClipping *clipping;
    NSInteger itemIndex;
    BOOL selected;
    NSImageView *imageView;
    BOOL hasContentState;
    NSUInteger appearanceRevision;
    BOOL hasAppliedHighlight;
    BOOL lastAppliedSelected;
    NSUInteger lastAppliedAppearanceRevision;
    BOOL hasLayout;
    NSRect lastLayoutBounds;
    BOOL imageAttempted;
    BOOL inViewport;
    NSUInteger imageGeneration;
    PastePalImageRequest *imageRequest;
    BezelImageRequestContext *imageRequestContext;
}
- (id)initWithOwner:(BezelWindow *)aOwner index:(NSInteger)anIndex clipping:(PastePalClipping *)aClipping;
- (void)updateWithOwner:(BezelWindow *)aOwner
                  index:(NSInteger)anIndex
               clipping:(PastePalClipping *)aClipping
     appearanceRevision:(NSUInteger)revision;
- (void)refreshAppearanceWithRevision:(NSUInteger)revision;
- (void)setInViewport:(BOOL)inViewport;
- (void)unbind;
- (void)setSelected:(BOOL)value animated:(BOOL)animated;
- (void)applyHighlightAppearanceAnimated:(BOOL)animated;
- (void)invalidateImageRequest;
- (void)startImageLoadIfNeeded;
@end

@implementation BezelGridItemView

- (id)initWithOwner:(BezelWindow *)aOwner index:(NSInteger)anIndex clipping:(PastePalClipping *)aClipping
{
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        selected = NO;

        // 卡片底色与选中描边同样交给 layer，选中的 1pt 描边画在卡片内侧
        [self setWantsLayer:YES];
        [[self layer] setBorderWidth:1.0];
        [[self layer] setCornerRadius:12.0];

        imageView = [[NSImageView alloc] initWithFrame:NSZeroRect];
        [imageView setImageScaling:NSImageScaleProportionallyUpOrDown];
        [imageView setImageAlignment:NSImageAlignCenter];
        [imageView setEditable:NO];
        [self addSubview:imageView];

        [self updateWithOwner:aOwner
                        index:anIndex
                     clipping:aClipping
           appearanceRevision:0];
        // 初始卡片还未绑定数据，首次绑定时必须重新应用一次高亮状态并完成布局
        hasContentState = NO;
        hasAppliedHighlight = NO;
        hasLayout = NO;
    }
    return self;
}

// 固定槽位复用：只有 clipping 变化时才清空图片，真正的解码在进入视口后触发
- (void)updateWithOwner:(BezelWindow *)aOwner
                  index:(NSInteger)anIndex
               clipping:(PastePalClipping *)aClipping
     appearanceRevision:(NSUInteger)revision
{
    if (hasContentState &&
        owner == aOwner &&
        itemIndex == anIndex &&
        clipping == aClipping) {
        if (appearanceRevision != revision) {
            appearanceRevision = revision;
            [self applyHighlightAppearanceAnimated:NO];
        }
        return;
    }

    BOOL wasInitialized = hasContentState;
    if (clipping != aClipping) {
        // 换图前先取消旧请求并失效上下文，回调不会再写入新条目
        [self invalidateImageRequest];
    }
    owner = aOwner;
    itemIndex = anIndex;
    appearanceRevision = revision;
    if (clipping != aClipping) {
        [aClipping retain];
        [clipping release];
        clipping = aClipping;
        imageAttempted = NO;
        [imageView setImage:nil];
    }
    hasContentState = YES;
    [self applyHighlightAppearanceAnimated:NO];
    // 换图不改变卡片内部布局，只有首次绑定时需要标记 layout
    if (!wasInitialized) {
        [self setNeedsLayout:YES];
    }
}

- (void)dealloc
{
    // 视图销毁前取消在途请求，避免异步回调访问已释放视图
    [self invalidateImageRequest];
    [clipping release];
    [imageView release];
    [super dealloc];
}

// 槽位解绑：清空图片、高亮与选中状态，frame 归零，视图保留给后续复用
- (void)unbind
{
    // 先取消在途图片请求并失效上下文，再清 owner
    [self invalidateImageRequest];
    owner = nil;
    itemIndex = NSNotFound;
    selected = NO;
    inViewport = NO;
    hasContentState = NO;
    imageAttempted = NO;
    hasLayout = NO;
    hasAppliedHighlight = NO;
    lastAppliedSelected = NO;
    lastAppliedAppearanceRevision = 0;

    CALayer *layer = [self layer];
    if (layer != nil) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [layer setBackgroundColor:[[NSColor clearColor] CGColor]];
        [layer setBorderColor:[[NSColor clearColor] CGColor]];
        [CATransaction commit];
        [layer removeAnimationForKey:@"bezel.backgroundColor"];
        [layer removeAnimationForKey:@"bezel.borderColor"];
    }

    [clipping release];
    clipping = nil;
    [imageView setImage:nil];

    [self setFrame:NSZeroRect];
    [self setNeedsLayout:YES];
}

- (void)refreshAppearanceWithRevision:(NSUInteger)revision
{
    appearanceRevision = revision;
    [self applyHighlightAppearanceAnimated:NO];
}

// 取消当前图片请求并让旧回调失效；已显示的图片保留到换绑定/解绑时清空
- (void)invalidateImageRequest
{
    imageGeneration += 1;
    if (imageRequestContext != nil) {
        [imageRequestContext invalidate];
        [imageRequestContext release];
        imageRequestContext = nil;
    }
    if (imageRequest != nil) {
        PastePalImageRequest *token = imageRequest;
        imageRequest = nil;
        if (owner != nil) {
            [owner cancelImageRequest:token];
        } else {
            [token cancel];
        }
        [token release];
    }
}

// 缓冲卡片不请求图片；进入视口后补一次异步加载
- (void)setInViewport:(BOOL)inViewportValue
{
    if (inViewport == inViewportValue) {
        if (inViewportValue) {
            [self startImageLoadIfNeeded];
        }
        return;
    }
    inViewport = inViewportValue;
    if (!inViewport) {
        // 离开视口时取消在途请求，并允许再次进入视口时重新发起
        if (imageRequest != nil) {
            [self invalidateImageRequest];
            imageAttempted = NO;
        }
        return;
    }
    [self startImageLoadIfNeeded];
}

- (void)startImageLoadIfNeeded
{
    if (!inViewport || owner == nil || clipping == nil || ![clipping isImage] || imageAttempted) {
        return;
    }
    imageAttempted = YES;
    NSInteger maxPixelSize = 600;
    NSImage *cached = [owner cachedImageForClipping:clipping maxPixelSize:maxPixelSize];
    if (cached != nil) {
        [imageView setImage:cached];
        return;
    }
    BezelImageRequestContext *context = [[BezelImageRequestContext alloc] init];
    context->owner = self;
    context->generation = imageGeneration;
    context->clipping = [clipping retain];
    // block 只强持有 context；context 内的 owner/token 为 assign，不形成循环引用
    PastePalImageRequest *token = [owner requestImageForClipping:clipping
                                                     maxPixelSize:maxPixelSize
                                                        priority:PastePalImageRequestPriorityLow
                                                      completion:^(NSImage *image) {
        BezelImageRequestContext *ctx = context;
        if (ctx->owner == nil) {
            return;
        }
        if (ctx->token == nil) {
            // 请求在返回 token 前同步回调：暂存结果，交给调用方在设置 token 后应用
            [ctx->completedImage release];
            ctx->completedImage = [image retain];
            ctx->completedBeforeToken = YES;
            return;
        }
        if ([ctx->token isCancelled]) {
            return;
        }
        [ctx->owner applyRequestedImage:image context:ctx];
    }];
    if (token == nil) {
        [context invalidate];
        [context release];
        imageAttempted = NO;
        return;
    }
    context->token = token;
    imageRequestContext = context;
    imageRequest = [token retain];
    if (context->completedBeforeToken) {
        NSImage *completedImage = [context->completedImage retain];
        [self applyRequestedImage:completedImage context:context];
        [completedImage release];
    }
}

// 异步图片回调：generation、当前 clipping、当前 token 三重校验通过后才应用
- (void)applyRequestedImage:(NSImage *)image context:(BezelImageRequestContext *)context
{
    if (context == nil || context != imageRequestContext || context->owner != self) {
        return;
    }
    if (context->generation != imageGeneration || context->clipping != clipping) {
        return;
    }
    PastePalImageRequest *token = imageRequest;
    if (token == nil || token != context->token || [token isCancelled]) {
        return;
    }
    [imageRequestContext invalidate];
    [imageRequestContext release];
    imageRequestContext = nil;
    [imageRequest release];
    imageRequest = nil;
    if (clipping != nil && [clipping isImage]) {
        [imageView setImage:image];
    }
}

- (void)setSelected:(BOOL)value animated:(BOOL)animated
{
    if (selected == value) {
        return;
    }
    selected = value;
    [self applyHighlightAppearanceAnimated:animated];
}

// 网格卡片沿用与列表行相同的强调色与过渡时长，圆角保持卡片自己的 12pt
- (void)applyHighlightAppearanceAnimated:(BOOL)animated
{
    CALayer *layer = [self layer];
    if (layer == nil) {
        return;
    }
    if (hasAppliedHighlight &&
        lastAppliedSelected == selected &&
        lastAppliedAppearanceRevision == appearanceRevision) {
        return;
    }

    BOOL dark = BezelUsesDarkAppearance();
    NSColor *accent = BezelSelectionAccentColor();
    NSColor *fillColor = BezelGray(1.0, 0.045, 0.0, 0.04);
    NSColor *strokeColor = BezelGray(1.0, 0.07, 0.0, 0.10);
    if (selected) {
        fillColor = [accent colorWithAlphaComponent:(dark ? 0.20 : 0.12)];
        strokeColor = [accent colorWithAlphaComponent:(dark ? 0.55 : 0.40)];
    }

    CALayer *presentation = [layer presentationLayer];
    id fromFill = (id)(presentation ? presentation.backgroundColor : layer.backgroundColor);
    id fromStroke = (id)(presentation ? presentation.borderColor : layer.borderColor);
    if (fromFill != NULL) {
        CFRetain(fromFill);
    }
    if (fromStroke != NULL) {
        CFRetain(fromStroke);
    }

    CFTimeInterval duration = 0.0;
    if (animated && !BezelReduceMotion()) {
        duration = selected ? 0.12 : 0.10;
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [layer setBorderWidth:1.0];
    [layer setCornerRadius:12.0];
    [layer setBackgroundColor:[fillColor CGColor]];
    [layer setBorderColor:[strokeColor CGColor]];
    [CATransaction commit];

    if (duration > 0.0) {
        CAMediaTimingFunction *timing = [CAMediaTimingFunction functionWithName:
                                         (selected ? kCAMediaTimingFunctionEaseOut
                                                   : kCAMediaTimingFunctionEaseIn)];
        CABasicAnimation *fillAnimation = [CABasicAnimation animationWithKeyPath:@"backgroundColor"];
        [fillAnimation setFromValue:(fromFill != NULL ? fromFill : (id)[fillColor CGColor])];
        [fillAnimation setToValue:(id)[fillColor CGColor]];
        [fillAnimation setDuration:duration];
        [fillAnimation setTimingFunction:timing];
        [layer addAnimation:fillAnimation forKey:@"bezel.backgroundColor"];

        CABasicAnimation *strokeAnimation = [CABasicAnimation animationWithKeyPath:@"borderColor"];
        [strokeAnimation setFromValue:(fromStroke != NULL ? fromStroke : (id)[strokeColor CGColor])];
        [strokeAnimation setToValue:(id)[strokeColor CGColor]];
        [strokeAnimation setDuration:duration];
        [strokeAnimation setTimingFunction:timing];
        [layer addAnimation:strokeAnimation forKey:@"bezel.borderColor"];
    } else {
        [layer removeAnimationForKey:@"bezel.backgroundColor"];
        [layer removeAnimationForKey:@"bezel.borderColor"];
    }

    if (fromFill != NULL) {
        CFRelease(fromFill);
    }
    if (fromStroke != NULL) {
        CFRelease(fromStroke);
    }

    hasAppliedHighlight = YES;
    lastAppliedSelected = selected;
    lastAppliedAppearanceRevision = appearanceRevision;
}

- (void)layout
{
    [super layout];
    NSRect bounds = [self bounds];
    if (hasLayout && NSEqualRects(bounds, lastLayoutBounds)) {
        return;
    }
    // 网格卡片只展示图片本身，不叠加时间等文字
    [imageView setFrame:NSInsetRect(bounds, 10.0, 10.0)];
    hasLayout = YES;
    lastLayoutBounds = bounds;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (void)mouseDown:(NSEvent *)event
{
    // 槽位可能刚被解绑/复用，点击前再次确认当前仍有有效绑定
    if (itemIndex == NSNotFound || owner == nil) {
        return;
    }
    [owner rowClickedAtIndex:itemIndex clickCount:[event clickCount]];
}

@end

#pragma mark - 空状态

@interface BezelEmptyView : NSView {
    NSString *titleText;
    NSString *subtitleText;
    NSString *scopeText;
    BOOL hasUpdateState;
    NSInteger lastTotalCount;
    PastePalBezelFilter lastFilter;
    NSString *lastQuery;
    NSInteger lastResultCount;
}
- (void)updateWithTotalCount:(NSInteger)totalCount
                      filter:(PastePalBezelFilter)filter
                       query:(NSString *)query
                 resultCount:(NSInteger)resultCount;
- (void)invalidateUpdateCache;
@end

@implementation BezelEmptyView

- (id)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        titleText = [@"" copy];
        subtitleText = [@"" copy];
        scopeText = [@"" copy];
    }
    return self;
}

- (void)dealloc
{
    [titleText release];
    [subtitleText release];
    [scopeText release];
    [lastQuery release];
    [super dealloc];
}

- (void)invalidateUpdateCache
{
    hasUpdateState = NO;
}

- (void)updateWithTotalCount:(NSInteger)aTotalCount
                      filter:(PastePalBezelFilter)aFilter
                       query:(NSString *)aQuery
                 resultCount:(NSInteger)resultCount
{
    NSString *normalizedQuery = aQuery ? aQuery : @"";
    if (hasUpdateState &&
        lastTotalCount == aTotalCount &&
        lastFilter == aFilter &&
        lastResultCount == resultCount &&
        [lastQuery isEqualToString:normalizedQuery]) {
        // 输入未变化时不重建本地化文案、不触发重绘（删除/收藏后常见）
        return;
    }
    hasUpdateState = YES;
    lastTotalCount = aTotalCount;
    lastFilter = aFilter;
    lastResultCount = resultCount;
    NSString *copiedQuery = [normalizedQuery copy];
    [lastQuery release];
    lastQuery = copiedQuery;

    NSString *trimmed = [normalizedQuery stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *newTitle = nil;
    NSString *newSubtitle = nil;
    NSString *newScope = nil;

    if ([trimmed length] > 0) {
        newTitle = [NSString stringWithFormat:BezelLocalized(@"bezel.empty.query.title", @"No results for “%@”"), trimmed];
        newSubtitle = BezelLocalized(@"bezel.empty.query.subtitle", @"Try a different keyword, or clear the search.");
        newScope = BezelLocalized(@"bezel.empty.query.scope", @"Searches text, image descriptions, and source app names.");
    } else if (aTotalCount == 0) {
        newTitle = BezelLocalized(@"bezel.empty.history.title", @"No clippings yet");
        newSubtitle = BezelLocalized(@"bezel.empty.history.subtitle", @"Copy something and it will show up here.");
    } else {
        switch (aFilter) {
            case PastePalBezelFilterText:
                newTitle = BezelLocalized(@"bezel.empty.text.title", @"No text clippings");
                break;
            case PastePalBezelFilterImages:
                newTitle = BezelLocalized(@"bezel.empty.images.title", @"No image clippings");
                break;
            case PastePalBezelFilterLinks:
                newTitle = BezelLocalized(@"bezel.empty.links.title", @"No links yet");
                break;
            case PastePalBezelFilterFavorites:
                newTitle = BezelLocalized(@"bezel.empty.favorites.title", @"No favorites yet");
                break;
            case PastePalBezelFilterAll:
            default:
                newTitle = BezelLocalized(@"bezel.empty.history.title", @"No clippings yet");
                break;
        }
        newSubtitle = BezelLocalized(@"bezel.empty.filter.subtitle", @"Try another filter or copy something new.");
    }

    [newTitle retain];
    [titleText release];
    titleText = newTitle;
    [newSubtitle retain];
    [subtitleText release];
    subtitleText = newSubtitle;
    [newScope retain];
    [scopeText release];
    scopeText = newScope;
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect
{
    NSRect bounds = NSInsetRect([self bounds], 30.0, 20.0);
    NSMutableParagraphStyle *center = [[NSMutableParagraphStyle alloc] init];
    [center setAlignment:NSCenterTextAlignment];
    [center setLineBreakMode:NSLineBreakByWordWrapping];

    NSDictionary *titleAttributes = [NSDictionary dictionaryWithObjectsAndKeys:
                                     [NSFont systemFontOfSize:15.0 weight:NSFontWeightSemibold], NSFontAttributeName,
                                     BezelGray(1.0, 0.90, 0.0, 0.85), NSForegroundColorAttributeName,
                                     center, NSParagraphStyleAttributeName, nil];
    NSDictionary *subtitleAttributes = [NSDictionary dictionaryWithObjectsAndKeys:
                                        [NSFont systemFontOfSize:11.5], NSFontAttributeName,
                                        BezelGray(1.0, 0.48, 0.0, 0.55), NSForegroundColorAttributeName,
                                        center, NSParagraphStyleAttributeName, nil];
    NSDictionary *scopeAttributes = [NSDictionary dictionaryWithObjectsAndKeys:
                                     [NSFont systemFontOfSize:10.5], NSFontAttributeName,
                                     BezelGray(1.0, 0.32, 0.0, 0.45), NSForegroundColorAttributeName,
                                     center, NSParagraphStyleAttributeName, nil];
    [center release];

    CGFloat titleHeight = [titleText boundingRectWithSize:NSMakeSize(bounds.size.width, 44.0)
                                                  options:NSStringDrawingUsesLineFragmentOrigin
                                               attributes:titleAttributes].size.height;
    CGFloat subtitleHeight = [subtitleText boundingRectWithSize:NSMakeSize(bounds.size.width, 44.0)
                                                         options:NSStringDrawingUsesLineFragmentOrigin
                                                      attributes:subtitleAttributes].size.height;
    CGFloat scopeHeight = [scopeText length] > 0 ? [scopeText boundingRectWithSize:NSMakeSize(bounds.size.width, 40.0)
                                                                            options:NSStringDrawingUsesLineFragmentOrigin
                                                                         attributes:scopeAttributes].size.height : 0.0;
    CGFloat gap = 8.0;
    CGFloat total = titleHeight + gap + subtitleHeight + (scopeHeight > 0 ? gap + scopeHeight : 0.0);
    CGFloat y = NSMidY(bounds) + total / 2.0;

    y -= titleHeight;
    [titleText drawInRect:NSMakeRect(bounds.origin.x, y, bounds.size.width, titleHeight)
               withAttributes:titleAttributes];
    y -= gap + subtitleHeight;
    [subtitleText drawInRect:NSMakeRect(bounds.origin.x, y, bounds.size.width, subtitleHeight)
                  withAttributes:subtitleAttributes];
    if (scopeHeight > 0) {
        y -= gap + scopeHeight;
        [scopeText drawInRect:NSMakeRect(bounds.origin.x, y, bounds.size.width, scopeHeight)
                   withAttributes:scopeAttributes];
    }
}

@end

#pragma mark - 预览栏

// 文本预览：固定槽位内按行排版，超出最后可见行时截断并追加省略号
@interface BezelPreviewTextView : BezelFlippedView {
    NSString *text;
}
- (void)setText:(NSString *)newText;
@end

@implementation BezelPreviewTextView

- (void)dealloc
{
    [text release];
    [super dealloc];
}

- (void)setText:(NSString *)newText
{
    NSString *copied = [newText copy];
    [text release];
    text = copied;
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect
{
    if ([text length] == 0) {
        return;
    }
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    [style setLineBreakMode:NSLineBreakByWordWrapping];
    // 固定行高，末行省略位置在不同文本间保持稳定
    [style setMinimumLineHeight:18.0];
    [style setMaximumLineHeight:18.0];
    NSDictionary *attributes = [NSDictionary dictionaryWithObjectsAndKeys:
        [NSFont systemFontOfSize:12.5], NSFontAttributeName,
        BezelGray(1.0, 0.88, 0.0, 0.82), NSForegroundColorAttributeName,
        style, NSParagraphStyleAttributeName, nil];
    [style release];
    // 末行截断必须同时带 UsesLineFragmentOrigin 与 TruncatesLastVisibleLine
    [text drawWithRect:[self bounds]
               options:(NSStringDrawingUsesLineFragmentOrigin |
                        NSStringDrawingTruncatesLastVisibleLine |
                        NSStringDrawingUsesFontLeading)
            attributes:attributes];
}

@end

@interface BezelPreviewView : NSView {
    NSImageView *imageView;
    BezelPreviewTextView *textView;
    NSTextField *titleField;
    NSTextField *detailsField;
    NSButton *pasteButton;
    NSButton *favoriteButton;
    NSButton *deleteButton;
    NSButton *closeButton;
}
- (void)updateWithImage:(NSImage *)image
                   text:(NSString *)text
                details:(NSArray *)details
                  title:(NSString *)title
               favorite:(BOOL)favorite;
// 仅替换媒体槽位图片：异步预览图片到达时调用，不重建标题/详情/按钮
- (void)updateImageOnly:(NSImage *)image;
@end

@implementation BezelPreviewView

- (id)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        imageView = [[NSImageView alloc] initWithFrame:NSZeroRect];
        [imageView setImageScaling:NSImageScaleProportionallyUpOrDown];
        [imageView setImageAlignment:NSImageAlignCenter];
        [imageView setEditable:NO];
        [self addSubview:imageView];

        // 文本与图片共用同一个媒体槽位，同一时间只显示其一
        textView = [[BezelPreviewTextView alloc] initWithFrame:NSZeroRect];
        [textView setHidden:YES];
        [self addSubview:textView];

        titleField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        [titleField setEditable:NO];
        [titleField setSelectable:NO];
        [titleField setBordered:NO];
        [titleField setDrawsBackground:NO];
        [titleField setFont:[NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold]];
        [titleField setTextColor:BezelGray(1.0, 0.92, 0.0, 0.85)];
        [[titleField cell] setWraps:YES];
        [[titleField cell] setLineBreakMode:NSLineBreakByTruncatingTail];
        [self addSubview:titleField];

        detailsField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        [detailsField setEditable:NO];
        [detailsField setSelectable:NO];
        [detailsField setBordered:NO];
        [detailsField setDrawsBackground:NO];
        [detailsField setFont:[NSFont systemFontOfSize:10.5]];
        [detailsField setTextColor:BezelGray(1.0, 0.52, 0.0, 0.50)];
        [[detailsField cell] setWraps:YES];
        [self addSubview:detailsField];

        pasteButton = [[NSButton alloc] initWithFrame:NSZeroRect];
        [pasteButton setTitle:BezelLocalized(@"bezel.preview.paste", @"Paste")];
        [pasteButton setBezelStyle:NSBezelStyleRounded];
        [pasteButton setTarget:self];
        [pasteButton setAction:@selector(pasteClicked:)];
        [pasteButton setFont:[NSFont systemFontOfSize:11.5]];
        [self addSubview:pasteButton];

        favoriteButton = [[NSButton alloc] initWithFrame:NSZeroRect];
        [favoriteButton setTitle:BezelLocalized(@"bezel.preview.favorite", @"Favorite")];
        [favoriteButton setBezelStyle:NSBezelStyleRounded];
        [favoriteButton setTarget:self];
        [favoriteButton setAction:@selector(favoriteClicked:)];
        [favoriteButton setFont:[NSFont systemFontOfSize:11.5]];
        [self addSubview:favoriteButton];

        deleteButton = [[NSButton alloc] initWithFrame:NSZeroRect];
        [deleteButton setTitle:BezelLocalized(@"bezel.preview.delete", @"Delete")];
        [deleteButton setBezelStyle:NSBezelStyleRounded];
        [deleteButton setTarget:self];
        [deleteButton setAction:@selector(deleteClicked:)];
        [deleteButton setFont:[NSFont systemFontOfSize:11.5]];
        [self addSubview:deleteButton];

        closeButton = [[NSButton alloc] initWithFrame:NSZeroRect];
        [closeButton setTitle:@"×"];
        [closeButton setBezelStyle:NSRecessedBezelStyle];
        [closeButton setBordered:NO];
        [closeButton setTarget:self];
        [closeButton setAction:@selector(closeClicked:)];
        [closeButton setFont:[NSFont systemFontOfSize:16.0]];
        [closeButton setToolTip:BezelLocalized(@"bezel.preview.close", @"Close preview")];
        [self addSubview:closeButton];
    }
    return self;
}

- (void)dealloc
{
    [imageView release];
    [textView release];
    [titleField release];
    [detailsField release];
    [pasteButton release];
    [favoriteButton release];
    [deleteButton release];
    [closeButton release];
    [super dealloc];
}

- (void)updateWithImage:(NSImage *)image
                   text:(NSString *)text
                details:(NSArray *)details
                  title:(NSString *)title
               favorite:(BOOL)favorite
{
    BOOL hasImage = (image != nil);
    BOOL hasText = (!hasImage && [text length] > 0);
    [imageView setImage:image];
    [imageView setHidden:!hasImage];
    [textView setText:hasText ? text : @""];
    [textView setHidden:!hasText];
    [titleField setStringValue:title ? title : @""];
    [detailsField setStringValue:[(details ? details : [NSArray array]) componentsJoinedByString:@"\n"]];
    // 已收藏时按钮变为“取消收藏”，未收藏时显示“收藏”
    [favoriteButton setTitle:(favorite ? BezelLocalized(@"bezel.preview.unfavorite", @"Unfavorite")
                                       : BezelLocalized(@"bezel.preview.favorite", @"Favorite"))];
}

- (void)updateImageOnly:(NSImage *)image
{
    BOOL hasImage = (image != nil);
    [imageView setImage:image];
    [imageView setHidden:!hasImage];
    // 文本与图片共用媒体槽位，同一时间只显示其一；图片到达后隐藏文本占位
    if (hasImage) {
        [textView setHidden:YES];
    }
}

- (void)refreshAppearance
{
    // 预览栏文字颜色在创建时设置，切换深浅主题后需要重新应用
    [titleField setTextColor:BezelGray(1.0, 0.92, 0.0, 0.85)];
    [detailsField setTextColor:BezelGray(1.0, 0.52, 0.0, 0.50)];
    [textView setNeedsDisplay:YES];
    [self setNeedsDisplay:YES];
}

- (void)layout
{
    [super layout];
    NSRect bounds = [self bounds];
    CGFloat pad = 20.0;
    CGFloat imageHeight = 280.0;
    CGFloat buttonHeight = 30.0;

    [closeButton setFrame:NSMakeRect(bounds.size.width - 34.0, bounds.size.height - 30.0, 20.0, 20.0)];
    // 图片与文本共用媒体槽位；文本再内缩 10pt 留出可读边距
    NSRect mediaFrame = NSMakeRect(pad, bounds.size.height - pad - imageHeight,
                                   bounds.size.width - pad * 2.0, imageHeight);
    [imageView setFrame:mediaFrame];
    [textView setFrame:NSInsetRect(mediaFrame, 10.0, 10.0)];
    [titleField setFrame:NSMakeRect(pad, bounds.size.height - pad - imageHeight - 10.0 - 38.0,
                                    bounds.size.width - pad * 2.0, 38.0)];
    [detailsField setFrame:NSMakeRect(pad, bounds.size.height - pad - imageHeight - 10.0 - 38.0 - 10.0 - 78.0,
                                      bounds.size.width - pad * 2.0, 78.0)];

    CGFloat buttonWidth = (bounds.size.width - pad * 2.0 - 16.0) / 3.0;
    [pasteButton setFrame:NSMakeRect(pad, pad, buttonWidth, buttonHeight)];
    [favoriteButton setFrame:NSMakeRect(pad + buttonWidth + 8.0, pad, buttonWidth, buttonHeight)];
    [deleteButton setFrame:NSMakeRect(pad + (buttonWidth + 8.0) * 2.0, pad, buttonWidth, buttonHeight)];
}

- (void)drawRect:(NSRect)dirtyRect
{
    // NSRectFill 默认是 copy 合成，会把下层浮窗背景盖掉；预览栏是半透明覆层，必须用 source-over
    [BezelGray(1.0, 0.035, 0.0, 0.03) set];
    NSRectFillUsingOperation([self bounds], NSCompositeSourceOver);
    [BezelGray(1.0, 0.10, 0.0, 0.10) set];
    NSRectFillUsingOperation(NSMakeRect(0.0, 0.0, 1.0, [self bounds].size.height),
                             NSCompositeSourceOver);

    NSRect imageFrame = NSInsetRect([imageView frame], -4.0, -4.0);
    NSBezierPath *framePath = [NSBezierPath bezierPathWithRoundedRect:imageFrame xRadius:12.0 yRadius:12.0];
    [BezelGray(1.0, 0.05, 0.0, 0.04) set];
    [framePath fill];
    [BezelGray(1.0, 0.08, 0.0, 0.08) set];
    [framePath setLineWidth:1.0];
    [framePath stroke];
}

- (void)pasteClicked:(id)sender
{
    [(BezelWindow *)[self window] previewPasteRequested];
}

- (void)favoriteClicked:(id)sender
{
    [(BezelWindow *)[self window] previewFavoriteRequested];
}

- (void)deleteClicked:(id)sender
{
    [(BezelWindow *)[self window] previewDeleteRequested];
}

- (void)closeClicked:(id)sender
{
    [(BezelWindow *)[self window] previewCloseRequested];
}

@end

#pragma mark - 预览尺寸动画

// 逐帧插值窗口 frame：手写布局依赖确定性的 setFrame:display: 回调，
// 不依赖 NSWindow animator 的内部实现；NSAnimationEaseOut 即 160ms 的 ease-out
@interface BezelWindowFrameAnimation : NSAnimation {
    BezelWindow *owner; // assign：动画由窗口持有，避免循环引用
    NSRect startFrame;
    NSRect targetFrame;
}
- (id)initWithWindow:(BezelWindow *)window
          startFrame:(NSRect)start
         targetFrame:(NSRect)target;
- (NSRect)targetFrame;
@end

@implementation BezelWindowFrameAnimation

- (id)initWithWindow:(BezelWindow *)window
          startFrame:(NSRect)start
         targetFrame:(NSRect)target
{
    self = [super initWithDuration:BezelPreviewAnimationDuration
                  animationCurve:NSAnimationEaseOut];
    if (self) {
        owner = window;
        startFrame = start;
        targetFrame = target;
        [self setAnimationBlockingMode:NSAnimationNonblocking];
        [self setFrameRate:60.0];
    }
    return self;
}

- (NSRect)targetFrame
{
    return targetFrame;
}

- (void)setCurrentProgress:(NSAnimationProgress)progress
{
    [super setCurrentProgress:progress];
    if (owner == nil) {
        return;
    }
    // currentValue 已按 NSAnimationEaseOut 曲线换算
    CGFloat t = (CGFloat)[self currentValue];
    NSRect frame = startFrame;
    frame.origin.x += (targetFrame.origin.x - startFrame.origin.x) * t;
    frame.origin.y += (targetFrame.origin.y - startFrame.origin.y) * t;
    frame.size.width += (targetFrame.size.width - startFrame.size.width) * t;
    frame.size.height += (targetFrame.size.height - startFrame.size.height) * t;
    [owner setFrame:frame display:YES];
}

@end

#pragma mark - 浮窗

@implementation BezelWindow

+ (NSSize)defaultWindowSize
{
    return NSMakeSize(PastePalBezelBaseWidth, PastePalBezelBaseHeight);
}

- (id)initWithContentRect:(NSRect)contentRect
{
    self = [super initWithContentRect:contentRect
                            styleMask:(NSNonactivatingPanelMask | NSBorderlessWindowMask)
                              backing:NSBackingStoreBuffered
                                defer:NO];
    if (self) {
        [self setLevel:NSScreenSaverWindowLevel];
        [self setOpaque:NO];
        [self setBackgroundColor:[NSColor clearColor]];
        [self setHasShadow:NO];
        [self setMovableByWindowBackground:NO];
        [self setReleasedWhenClosed:NO];
        if ([self respondsToSelector:@selector(setCollectionBehavior:)]) {
            [self setCollectionBehavior:NSWindowCollectionBehaviorCanJoinAllSpaces];
        }
        // 窗口外观与模糊材质在控件创建后由 applyWindowAppearance 统一设置

        // 只有用户从未设置过透明度时才用 0.25；滑块拉到 0（完全透明）是有效值
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        float alpha = 0.25;
        if ([defaults objectForKey:@"bezelAlpha"] != nil) {
            alpha = [defaults floatForKey:@"bezelAlpha"];
        }

        rootView = [[BezelRootView alloc] initWithFrame:contentRect];
        [rootView setOwner:self];
        [self setContentView:rootView];

        effectView = [[NSVisualEffectView alloc] initWithFrame:[rootView bounds]];
        [effectView setMaterial:(BezelUsesDarkAppearance() ? NSVisualEffectMaterialDark
                                                           : NSVisualEffectMaterialLight)];
        [effectView setBlendingMode:NSVisualEffectBlendingModeBehindWindow];
        [effectView setState:NSVisualEffectStateActive];
        [effectView setAutoresizingMask:(NSViewWidthSizable | NSViewHeightSizable)];
        [effectView setWantsLayer:YES];
        [[effectView layer] setCornerRadius:20.0];
        [[effectView layer] setMasksToBounds:YES];
        [rootView addSubview:effectView];

        backgroundView = [[BezelBackgroundView alloc] initWithFrame:[rootView bounds]];
        [self setAlpha:alpha];
        [backgroundView setAutoresizingMask:(NSViewWidthSizable | NSViewHeightSizable)];
        [rootView addSubview:backgroundView];

        brandIconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
        NSImage *appIcon = [[NSWorkspace sharedWorkspace] iconForFile:[[NSBundle mainBundle] bundlePath]];
        [brandIconView setImage:appIcon];
        [brandIconView setImageScaling:NSImageScaleProportionallyUpOrDown];
        [brandIconView setEditable:NO];
        [rootView addSubview:brandIconView];

        brandLabel = [[NSTextField alloc] initWithFrame:NSZeroRect];
        [brandLabel setStringValue:@"PastePal"];
        [brandLabel setEditable:NO];
        [brandLabel setSelectable:NO];
        [brandLabel setBordered:NO];
        [brandLabel setDrawsBackground:NO];
        [brandLabel setFont:[NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold]];
        [brandLabel setTextColor:BezelGray(1.0, 0.90, 0.0, 0.80)];
        [rootView addSubview:brandLabel];

        searchField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
        [searchField setPlaceholderString:BezelLocalized(@"bezel.search.placeholder", @"Search clips")];
        [searchField setFont:[NSFont systemFontOfSize:12.5]];
        // 浮窗自带圆角背景，系统焦点环会叠出突兀的蓝白描边，这里关闭
        [searchField setFocusRingType:NSFocusRingTypeNone];
        [searchField setDelegate:self];
        [searchField setSendsWholeSearchString:NO];
        [searchField setSendsSearchStringImmediately:YES];
        [rootView addSubview:searchField];

        filterControl = [[BezelSegmentedControl alloc] initWithFrame:NSZeroRect];
        [filterControl setSegmentCount:5];
        [filterControl setTrackingMode:NSSegmentSwitchTrackingSelectOne];
        [filterControl setFont:[NSFont systemFontOfSize:11.0]];
        [filterControl setLabel:BezelLocalized(@"bezel.filter.all", @"All") forSegment:0];
        [filterControl setLabel:BezelLocalized(@"bezel.filter.text", @"Text") forSegment:1];
        [filterControl setLabel:BezelLocalized(@"bezel.filter.images", @"Images") forSegment:2];
        [filterControl setLabel:BezelLocalized(@"bezel.filter.links", @"Links") forSegment:3];
        [filterControl setLabel:BezelLocalized(@"bezel.filter.favorites", @"★ Favorites") forSegment:4];
        [filterControl setSelectedSegment:0];
        // 段宽固定，只在初始化时写一次，避免每次布局循环 5 次 setWidth
        CGFloat segmentWidths[5] = { 44.0, 42.0, 50.0, 42.0, 82.0 };
        for (NSInteger i = 0; i < 5; i++) {
            [filterControl setWidth:segmentWidths[i] forSegment:i];
        }
        [filterControl setTarget:self];
        [filterControl setAction:@selector(filterChanged:)];
        [rootView addSubview:filterControl];

        scrollView = [[BezelScrollView alloc] initWithFrame:NSZeroRect];
        [(BezelScrollView *)scrollView setOwner:self];
        [scrollView setDrawsBackground:NO];
        [scrollView setBorderType:NSNoBorder];
        // 系统滚动条完全隐藏，改由 3pt 细指示条在滚动时提示内容位置
        [scrollView setHasVerticalScroller:NO];
        [scrollView setHasHorizontalScroller:NO];
        // 宽度只由 layoutContent 控制，避免动画中 AppKit 先把列表拉进预览区
        [scrollView setAutoresizingMask:NSViewHeightSizable];
        documentView = [[BezelFlippedView alloc] initWithFrame:NSMakeRect(0.0, 0.0, contentRect.size.width, 0.0)];
        [scrollView setDocumentView:documentView];
        // 两个槽位容器始终挂载在 documentView 上，只切换 frame 与绑定，不反复隐藏/增删
        listSlotContainer = [[BezelSlotContainerView alloc] initWithFrame:NSZeroRect];
        [listSlotContainer setWantsLayer:YES];
        [documentView addSubview:listSlotContainer];
        gridSlotContainer = [[BezelSlotContainerView alloc] initWithFrame:NSZeroRect];
        [gridSlotContainer setWantsLayer:YES];
        [documentView addSubview:gridSlotContainer];
        [scrollView setHidden:YES];
        [rootView addSubview:scrollView];
        // 滚动偏移变化时只更新细条位置；是否显示由滚动/键盘操作决定
        [[scrollView contentView] setPostsBoundsChangedNotifications:YES];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(clipViewBoundsChanged:)
                                                     name:NSViewBoundsDidChangeNotification
                                                   object:[scrollView contentView]];

        emptyView = [[BezelEmptyView alloc] initWithFrame:NSZeroRect];
        [emptyView setAutoresizingMask:NSViewHeightSizable];
        [rootView addSubview:emptyView];

        scrollIndicator = [[BezelScrollIndicatorView alloc] initWithFrame:NSZeroRect];
        [rootView addSubview:scrollIndicator];

        previewView = [[BezelPreviewView alloc] initWithFrame:NSZeroRect];
        [previewView setHidden:YES];
        [rootView addSubview:previewView];

        // 行展示数据缓存需在槽位创建前就绪，供行视图首次绑定读取
        displayCache = [[NSCache alloc] init];
        [displayCache setCountLimit:256];
        [displayCache setTotalCostLimit:4 * 1024 * 1024];

        // 固定槽位只创建一次：列表 18 行、网格 14 卡片；之后只改绑定与 frame
        listSlotBindings = [[NSMutableArray alloc] initWithCapacity:PastePalBezelListSlotCapacity];
        for (NSInteger i = 0; i < PastePalBezelListSlotCapacity; i++) {
            BezelRowView *row = [[BezelRowView alloc] initWithOwner:self
                                                              index:NSNotFound
                                                            compact:NO
                                                     truncationMode:0
                                                     showSourceIcon:YES
                                                              query:@""
                                                           clipping:nil];
            [listSlotContainer addSubview:row];
            BezelSlotState *slot = [[BezelSlotState alloc] initWithView:row];
            [listSlotBindings addObject:slot];
            [slot release];
            [row release];
        }
        gridSlotBindings = [[NSMutableArray alloc] initWithCapacity:PastePalBezelGridSlotCapacity];
        for (NSInteger i = 0; i < PastePalBezelGridSlotCapacity; i++) {
            BezelGridItemView *item = [[BezelGridItemView alloc] initWithOwner:self
                                                                        index:NSNotFound
                                                                     clipping:nil];
            [gridSlotContainer addSubview:item];
            BezelSlotState *slot = [[BezelSlotState alloc] initWithView:item];
            [gridSlotBindings addObject:slot];
            [slot release];
            [item release];
        }
        clippings = [[NSArray alloc] init];
        query = [@"" copy];
        filter = PastePalBezelFilterAll;
        selectedIndex = NSNotFound;
        totalCount = 0;
        showingGrid = NO;
        previewVisible = NO;
        previewClosing = NO;
        frameAnimation = nil;
        suppressSearchNotifications = NO;
        queryRevision = 0;
        appearanceRevision = 0;
        preferenceRevision = 0;
        suppressSlotUpdates = NO;
        updatingVisibleSlots = NO;

        [self applyWindowAppearance];
        [self layoutContent];
    }
    return self;
}

- (void)dealloc
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [self cancelPendingSearchDebounce];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    // 销毁窗口前先取消所有在途图片请求并失效回调上下文，再释放视图/数据；
    // 先断开 delegate，取消请求走 token 自身 cancel，避免回调到正在销毁的外部对象
    bezelDelegate = nil;
    [super setDelegate:nil];
    [self invalidatePreviewImageRequest];
    [self unbindAllSlots:listSlotBindings];
    [self unbindAllSlots:gridSlotBindings];
    [self stopPreviewFrameAnimation];
    [previewClipping release];
    previewClipping = nil;
    [previewImage release];
    previewImage = nil;
    [rootView release];
    [effectView release];
    [backgroundView release];
    [brandIconView release];
    [brandLabel release];
    [searchField release];
    [filterControl release];
    [scrollView release];
    [documentView release];
    [listSlotContainer release];
    [gridSlotContainer release];
    [emptyView release];
    [scrollIndicator release];
    [previewView release];
    [clippings release];
    [listSlotBindings release];
    [gridSlotBindings release];
    [displayCache release];
    [query release];
    [super dealloc];
}

- (void)setBezelDelegate:(id<BezelWindowDelegate>)newDelegate
{
    bezelDelegate = newDelegate;
    [super setDelegate:newDelegate];
}

- (NSImage *)cachedImageForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize
{
    // 未绑定或非图片条目直接返回；只查内存缓存，不做磁盘读取/解码
    if (clipping == nil) {
        return nil;
    }
    if (bezelDelegate != nil &&
        [bezelDelegate respondsToSelector:@selector(bezelCachedImageForClipping:maxPixelSize:)]) {
        return [bezelDelegate bezelCachedImageForClipping:clipping maxPixelSize:maxPixelSize];
    }
    return nil;
}

- (PastePalImageRequest *)requestImageForClipping:(PastePalClipping *)clipping
                                     maxPixelSize:(NSInteger)maxPixelSize
                                        priority:(PastePalImageRequestPriority)priority
                                      completion:(PastePalImageCompletionBlock)completion
{
    if (clipping == nil) {
        return nil;
    }
    if (bezelDelegate != nil &&
        [bezelDelegate respondsToSelector:@selector(bezelRequestImageForClipping:maxPixelSize:priority:completion:)]) {
        return [bezelDelegate bezelRequestImageForClipping:clipping
                                              maxPixelSize:maxPixelSize
                                                 priority:priority
                                               completion:completion];
    }
    return nil;
}

- (void)cancelImageRequest:(PastePalImageRequest *)request
{
    if (request == nil) {
        return;
    }
    if (bezelDelegate != nil &&
        [bezelDelegate respondsToSelector:@selector(bezelCancelImageRequest:)]) {
        [bezelDelegate bezelCancelImageRequest:request];
        return;
    }
    [request cancel];
}

// 取消当前预览图片请求并失效旧回调：generation 递增保证旧结果不会落到新内容上
- (void)invalidatePreviewImageRequest
{
    previewGeneration += 1;
    if (previewImageRequestContext != nil) {
        [previewImageRequestContext invalidate];
        [previewImageRequestContext release];
        previewImageRequestContext = nil;
    }
    if (previewImageRequest != nil) {
        PastePalImageRequest *token = previewImageRequest;
        previewImageRequest = nil;
        [self cancelImageRequest:token];
        [token release];
    }
}

- (void)beginPreviewImageRequestForClipping:(PastePalClipping *)clipping
{
    if (clipping == nil || !previewVisible || previewClipping != clipping) {
        return;
    }
    if (previewImageRequest != nil || previewImageRequestContext != nil) {
        return;
    }
    BezelImageRequestContext *context = [[BezelImageRequestContext alloc] init];
    context->owner = self;
    context->generation = previewGeneration;
    context->clipping = [clipping retain];
    // block 只强持有 context；context 内的 owner/token 为 assign，不形成循环引用
    PastePalImageRequest *token = [self requestImageForClipping:clipping
                                                  maxPixelSize:1000
                                                     priority:PastePalImageRequestPriorityHigh
                                                   completion:^(NSImage *image) {
        BezelImageRequestContext *ctx = context;
        if (ctx->owner == nil) {
            return;
        }
        if (ctx->token == nil) {
            // 请求在返回 token 前同步回调：暂存结果，交给调用方在设置 token 后应用
            [ctx->completedImage release];
            ctx->completedImage = [image retain];
            ctx->completedBeforeToken = YES;
            return;
        }
        if ([ctx->token isCancelled]) {
            return;
        }
        [ctx->owner applyRequestedImage:image context:ctx];
    }];
    if (token == nil) {
        [context invalidate];
        [context release];
        // 无法发起请求（例如 delegate 缺失）：按图片缺失语义收起预览
        if (previewVisible && previewClipping == clipping && previewImage == nil) {
            [self hidePreviewAnimated:YES];
        }
        return;
    }
    context->token = token;
    previewImageRequestContext = context;
    previewImageRequest = [token retain];
    if (context->completedBeforeToken) {
        NSImage *completedImage = [context->completedImage retain];
        [self applyRequestedImage:completedImage context:context];
        [completedImage release];
    }
}

// 异步预览图回调：owner/generation/clipping/token 全部一致且未取消才应用
- (void)applyRequestedImage:(NSImage *)image context:(BezelImageRequestContext *)context
{
    if (context == nil || context != previewImageRequestContext || context->owner != self) {
        return;
    }
    if (context->generation != previewGeneration || context->clipping != previewClipping) {
        return;
    }
    PastePalImageRequest *token = previewImageRequest;
    if (token == nil || token != context->token || [token isCancelled]) {
        return;
    }
    BOOL stillCurrent = (previewVisible && previewClipping == context->clipping);
    [previewImageRequestContext invalidate];
    [previewImageRequestContext release];
    previewImageRequestContext = nil;
    [previewImageRequest release];
    previewImageRequest = nil;

    if (image != nil) {
        if (!stillCurrent) {
            return;
        }
        // 只替换预览 imageView 图片，不重建列表、不重设标题/详情/按钮
        NSImage *retained = [image retain];
        [previewImage release];
        previewImage = retained;
        [previewView updateImageOnly:image];
        return;
    }
    // 图片文件缺失/解码失败：不保留空预览，按原有语义收起
    if (stillCurrent) {
        [previewImage release];
        previewImage = nil;
        [self hidePreviewAnimated:YES];
    }
}

#pragma mark - 对外状态

// 行展示数据缓存：text 首行、副标题（含字节数/链接/格式）、时间与来源图标按 clipping 缓存，
// 数据刷新、主题/偏好变化或窗口重置时清空
- (BezelRowDisplayData *)rowDisplayDataForClipping:(PastePalClipping *)clipping
{
    if (clipping == nil) {
        return nil;
    }
    if (displayCache == nil) {
        displayCache = [[NSCache alloc] init];
        [displayCache setCountLimit:256];
        [displayCache setTotalCostLimit:4 * 1024 * 1024];
    }
    NSValue *key = [NSValue valueWithPointer:clipping];
    BezelRowDisplayData *data = [displayCache objectForKey:key];
    if (data != nil && data->clipping == clipping) {
        return data;
    }

    data = [[BezelRowDisplayData alloc] init];
    data->clipping = [clipping retain];
    data->isImage = [clipping isImage];
    NSString *display = data->isImage ? BezelDimensionsStringForClipping(clipping)
                                      : [clipping bezelDisplayString];
    data->displayText = [(display != nil ? display : @"") copy];
    data->subtitle = [BezelSubtitleForClipping(clipping) copy];
    data->timeText = [BezelTimeString([clipping timestamp]) copy];
    data->icon = [BezelIconForBundleURL([clipping appBundleURL]) retain];

    NSUInteger cost = 64
        + [data->displayText length] * 2
        + [data->subtitle length] * 2
        + [data->timeText length] * 2;
    [displayCache setObject:data forKey:key cost:cost];
    return [data autorelease];
}

- (void)updateEmptyView
{
    [emptyView updateWithTotalCount:totalCount
                              filter:filter
                               query:query
                         resultCount:(NSInteger)[clippings count]];
}

// 计算按当前首条可见索引应滚动到的偏移（已夹取到文档范围内）
- (CGFloat)scrollOffsetForFirstVisibleIndex:(NSInteger)index
{
    NSInteger count = (NSInteger)[clippings count];
    if (count == 0) {
        return 0.0;
    }
    NSInteger clamped = index;
    if (clamped < 0) {
        clamped = 0;
    } else if (clamped >= count) {
        clamped = count - 1;
    }
    CGFloat offset = 0.0;
    if (showingGrid) {
        offset = [PastePalBezelViewport gridScrollOffsetForIndex:clamped
                                                     cardHeight:[self gridCardHeight]];
    } else {
        offset = [PastePalBezelViewport listScrollOffsetForIndex:clamped rowHeight:BezelRowHeight()];
    }
    NSClipView *clipView = [scrollView contentView];
    return [PastePalBezelViewport clampedScrollOffset:offset
                                       documentHeight:NSHeight([documentView frame])
                                       viewportHeight:NSHeight([clipView bounds])];
}

- (void)resetForDisplay
{
    // 关闭/隐藏浮窗时取消尚未提交的搜索防抖，避免定时器在重置后再提交旧文本
    [self cancelPendingSearchDebounce];
    suppressSearchNotifications = YES;
    [searchField setStringValue:@""];
    suppressSearchNotifications = NO;
    [self makeFirstResponder:nil];

    BOOL queryWasNonEmpty = ([query length] > 0);
    [query release];
    query = [@"" copy];
    if (queryWasNonEmpty) {
        queryRevision += 1;
    }
    filter = PastePalBezelFilterAll;
    selectedIndex = NSNotFound;
    totalCount = 0;
    previewVisible = NO;
    previewClosing = NO;
    [self invalidatePreviewImageRequest];
    [previewClipping release];
    previewClipping = nil;
    [previewImage release];
    previewImage = nil;
    [self stopPreviewFrameAnimation];
    [previewView setHidden:YES];
    [previewView updateWithImage:nil text:nil details:nil title:nil favorite:NO];
    [filterControl setSelectedSegment:0];

    [clippings release];
    clippings = [[NSArray alloc] init];
    showingGrid = NO;
    didLayoutOnce = NO;
    [displayCache removeAllObjects];

    // 轻量重置：只清状态、解绑槽位并归零滚动，不重建内容也不触发布局；
    // 随后 showBezel 的首次 refreshBezelFromModel 会在窗口显示前完成唯一一次首屏绑定
    BOOL previousSuppress = suppressSlotUpdates;
    suppressSlotUpdates = YES;
    [self unbindAllSlots:listSlotBindings];
    [self unbindAllSlots:gridSlotBindings];
    [listSlotContainer setFrame:NSZeroRect];
    [gridSlotContainer setFrame:NSZeroRect];
    [[scrollView contentView] scrollToPoint:NSMakePoint(0.0, 0.0)];
    [scrollView reflectScrolledClipView:[scrollView contentView]];
    suppressSlotUpdates = previousSuppress;
    hasLayoutCache = NO;
    hasScrollIndicatorGeometry = NO;
    hasLastScrollIndicatorFrame = NO;
    [self hideScrollIndicatorImmediately];
}

- (void)updateWithClippings:(NSArray *)newClippings
              selectedIndex:(NSInteger)newSelectedIndex
                      query:(NSString *)newQuery
                     filter:(PastePalBezelFilter)newFilter
                 totalCount:(NSInteger)newTotalCount
{
    [self updateWithClippings:newClippings
                selectedIndex:newSelectedIndex
                        query:newQuery
                       filter:newFilter
                   totalCount:newTotalCount
            firstVisibleIndex:NSNotFound];
}

- (void)updateWithClippings:(NSArray *)newClippings
              selectedIndex:(NSInteger)newSelectedIndex
                      query:(NSString *)newQuery
                     filter:(PastePalBezelFilter)newFilter
                 totalCount:(NSInteger)newTotalCount
          firstVisibleIndex:(NSInteger)firstVisibleIndex
{
    NSString *normalizedQuery = newQuery ? newQuery : @"";
    BOOL queryChanged = ![query isEqualToString:normalizedQuery];
    if (queryChanged && pendingSearchQuery != nil &&
        ![pendingSearchQuery isEqualToString:normalizedQuery]) {
        // 外部刷新带来了不同的正式查询：以外部查询为准，作废尚未提交的防抖输入
        [self cancelPendingSearchDebounce];
    }
    BOOL filterChanged = (filter != newFilter);
    BOOL gridChanged = (showingGrid != (newFilter == PastePalBezelFilterImages && [normalizedQuery length] == 0));
    BOOL resetScroll = queryChanged || filterChanged || gridChanged || !didLayoutOnce;
    if (queryChanged) {
        // 查询变化后命中高亮必须重新计算，版本号递增让已绑定槽位原地刷新查询
        queryRevision += 1;
    }

    [newClippings retain];
    [clippings release];
    clippings = newClippings;
    totalCount = newTotalCount;
    filter = newFilter;
    showingGrid = (newFilter == PastePalBezelFilterImages && [normalizedQuery length] == 0);

    [query release];
    query = [normalizedQuery copy];

    // 输入过程中 field editor 已有相同文字，避免 setStringValue 打断输入法组合；
    // 防抖等待期间或输入法组合期间也不覆盖用户正在编辑的文本
    if (pendingSearchQuery == nil && ![self searchFieldHasMarkedText] &&
        ![[searchField stringValue] isEqualToString:query]) {
        suppressSearchNotifications = YES;
        [searchField setStringValue:query];
        suppressSearchNotifications = NO;
    }

    [filterControl setSelectedSegment:(NSInteger)filter];

    NSInteger count = (NSInteger)[clippings count];
    if (count == 0) {
        selectedIndex = NSNotFound;
    } else if (newSelectedIndex == NSNotFound || newSelectedIndex < 0) {
        selectedIndex = 0;
    } else if (newSelectedIndex >= count) {
        selectedIndex = count - 1;
    } else {
        selectedIndex = newSelectedIndex;
    }

    [self updateEmptyView];

    // 单次批处理：字段/空状态就绪后更新窗口尺寸与布局、文档几何，再一次性落到最终滚动偏移
    BOOL previousSuppress = suppressSlotUpdates;
    suppressSlotUpdates = YES;
    [self applyDesiredWindowSize];

    CGFloat savedOffset = NSMinY([[scrollView contentView] bounds]);
    [self updateDocumentGeometry];

    NSClipView *clipView = [scrollView contentView];
    CGFloat viewportHeight = NSHeight([clipView bounds]);
    CGFloat documentHeight = NSHeight([documentView frame]);
    BOOL hasTargetFirstVisible = (firstVisibleIndex != NSNotFound);
    CGFloat targetOffset = 0.0;
    if (hasTargetFirstVisible) {
        // 与旧实现 refresh 后再 scrollToFirstVisibleIndex 的最终偏移完全一致
        targetOffset = (count > 0 ? [self scrollOffsetForFirstVisibleIndex:firstVisibleIndex] : 0.0);
    } else if (!resetScroll) {
        targetOffset = [PastePalBezelViewport clampedScrollOffset:savedOffset
                                                   documentHeight:documentHeight
                                                   viewportHeight:viewportHeight];
    }
    [clipView scrollToPoint:NSMakePoint(0.0, targetOffset)];
    [scrollView reflectScrolledClipView:clipView];
    if (!hasTargetFirstVisible) {
        [self scrollSelectedIntoView];
    }
    suppressSlotUpdates = previousSuppress;
    if (!previousSuppress) {
        [self updateVisibleSlots];
        [self updateScrollIndicator];
    }
    didLayoutOnce = YES;
}

// 按当前模式/条目数更新文档高度、容器 frame 与滚动/空状态可见性；不更新空状态文案也不同步槽位
- (void)updateDocumentGeometry
{
    NSInteger count = (NSInteger)[clippings count];
    BOOL wantsGrid = showingGrid;
    NSArray *activeSlots = wantsGrid ? gridSlotBindings : listSlotBindings;
    NSArray *inactiveSlots = wantsGrid ? listSlotBindings : gridSlotBindings;
    NSView *activeContainer = wantsGrid ? gridSlotContainer : listSlotContainer;
    NSView *inactiveContainer = wantsGrid ? listSlotContainer : gridSlotContainer;

    // 模式切换只解绑非活动容器并收成零尺寸，不增删子视图也不使用 setHidden
    [self unbindAllSlots:inactiveSlots];
    [inactiveContainer setFrame:NSZeroRect];

    if (count == 0) {
        [self unbindAllSlots:activeSlots];
        [activeContainer setFrame:NSZeroRect];
        [scrollView setHidden:YES];
        [emptyView setHidden:NO];
        [documentView setFrame:NSMakeRect(0.0, 0.0, [self mainWidth], 0.0)];
        return;
    }

    [scrollView setHidden:NO];
    [emptyView setHidden:YES];

    CGFloat mainWidth = [self mainWidth];
    CGFloat viewportHeight = [self listViewportHeight];
    CGFloat documentHeight = 0.0;
    if (wantsGrid) {
        CGFloat cardHeight = [self gridCardHeight];
        documentHeight = [PastePalBezelViewport gridDocumentHeightForCount:count
                                                                 cardHeight:cardHeight
                                                             viewportHeight:viewportHeight];
    } else {
        CGFloat rowHeight = BezelRowHeight();
        documentHeight = [PastePalBezelViewport listDocumentHeightForCount:count
                                                                 rowHeight:rowHeight
                                                            viewportHeight:viewportHeight];
    }
    [documentView setFrame:NSMakeRect(0.0, 0.0, mainWidth, documentHeight)];
    [activeContainer setFrame:[documentView bounds]];
}

- (void)setSelectedIndex:(NSInteger)newIndex
{
    NSInteger count = (NSInteger)[clippings count];
    if (count == 0) {
        selectedIndex = NSNotFound;
    } else if (newIndex < 0) {
        selectedIndex = 0;
    } else if (newIndex >= count) {
        selectedIndex = count - 1;
    } else {
        selectedIndex = newIndex;
    }

    // 键盘/点击切换选中时才播放淡入淡出；窗口打开和内容重建走非动画路径
    BOOL animated = [self isVisible];
    [self updateBoundSlotSelectionAnimated:animated];
    CGFloat offsetBefore = NSMinY([[scrollView contentView] bounds]);
    BOOL previousSuppress = suppressSlotUpdates;
    suppressSlotUpdates = YES;
    [self scrollSelectedIntoView];
    CGFloat offsetAfter = NSMinY([[scrollView contentView] bounds]);
    suppressSlotUpdates = previousSuppress;
    BOOL didScroll = (fabs(offsetAfter - offsetBefore) > 0.5);
    if (!previousSuppress && didScroll) {
        // 先完成滚动再同步槽位，确保新进入视口的选中行直接带上高亮
        [self updateVisibleSlots];
        [self updateScrollIndicator];
    }
    // 只有 list 真的发生滚动时才浮现指示条，视口内移动选中不打扰
    if (didScroll) {
        [self revealScrollIndicator];
    }
}

- (NSInteger)selectedIndex
{
    return selectedIndex;
}

- (void)setAlpha:(float)newValue
{
    [(BezelBackgroundView *)backgroundView setAlpha:newValue];
    // vibrancy 材质本身偏不透明，只调渐变 overlay 仍看不到下层内容；
    // 低透明度时同步削弱模糊层，默认值 0.25 及以上保持满强度，不改变现有观感
    CGFloat clamped = MAX(0.0, MIN(1.0, newValue));
    [effectView setAlphaValue:MIN(1.0, clamped / 0.25)];
}

- (void)focusSearchField
{
    [self makeFirstResponder:searchField];
}

- (void)unfocusSearchField
{
    [self makeFirstResponder:nil];
}

- (BOOL)isSearchFieldFocused
{
    NSResponder *responder = [self firstResponder];
    if ([responder isKindOfClass:[NSTextView class]]) {
        return (id)[(NSTextView *)responder delegate] == (id)searchField;
    }
    return responder == searchField;
}

- (CGFloat)listViewportHeight
{
    return MAX(0.0, NSHeight([scrollView frame]));
}

- (NSInteger)firstVisibleIndex
{
    NSInteger count = (NSInteger)[clippings count];
    if (count == 0) {
        return 0;
    }
    CGFloat offset = NSMinY([[scrollView contentView] bounds]);
    if (showingGrid) {
        return [PastePalBezelViewport firstVisibleGridIndexForOffset:offset
                                                         cardHeight:[self gridCardHeight]
                                                             count:count];
    }
    return [PastePalBezelViewport firstVisibleListIndexForOffset:offset
                                                       rowHeight:BezelRowHeight()
                                                           count:count];
}

- (void)scrollToFirstVisibleIndex:(NSInteger)index
{
    if ([clippings count] == 0) {
        return;
    }
    CGFloat offset = [self scrollOffsetForFirstVisibleIndex:index];
    NSClipView *clipView = [scrollView contentView];
    BOOL previousSuppress = suppressSlotUpdates;
    suppressSlotUpdates = YES;
    [clipView scrollToPoint:NSMakePoint(0.0, offset)];
    [scrollView reflectScrolledClipView:clipView];
    suppressSlotUpdates = previousSuppress;
    if (!previousSuppress) {
        [self updateVisibleSlots];
        [self updateScrollIndicator];
    }
}

- (NSInteger)pageStep
{
    if (showingGrid) {
        return [PastePalBezelViewport gridPageStepForViewportHeight:[self listViewportHeight]
                                                        cardHeight:[self gridCardHeight]];
    }
    return [PastePalBezelViewport listPageStepForViewportHeight:[self listViewportHeight]
                                                      rowHeight:BezelRowHeight()];
}

- (BOOL)isShowingImageGrid
{
    return showingGrid;
}

- (BOOL)isPreviewVisible
{
    return previewVisible;
}

- (CGFloat)gridCardHeight
{
    return PastePalBezelGridCardHeight;
}

- (CGFloat)mainWidth
{
    CGFloat width = NSWidth([rootView bounds]);
    if (previewVisible || previewClosing) {
        // 展开/收起全过程都按右侧预留 300 计算，列表宽度恒为 760
        return MAX(PastePalBezelBaseWidth, width - PastePalBezelPreviewWidth);
    }
    return MIN(width, PastePalBezelBaseWidth);
}

- (NSSize)desiredWindowSize
{
    CGFloat width = PastePalBezelBaseWidth;
    if (previewVisible) {
        width += PastePalBezelPreviewWidth;
    }
    CGFloat height = PastePalBezelBaseHeight;
    if (!previewVisible && [query length] > 0) {
        height = [PastePalBezelViewport searchWindowHeightForResultCount:(NSInteger)[clippings count]
                                                                rowHeight:BezelRowHeight()];
    }
    return NSMakeSize(width, height);
}

- (NSRect)desiredWindowFrame
{
    NSSize size = [self desiredWindowSize];
    NSRect oldFrame = [self frame];
    // 固定左边缘与顶边：宽度增加只向右生长，高度变化时底边移动
    NSRect newFrame = NSMakeRect(oldFrame.origin.x,
                                 NSMaxY(oldFrame) - size.height,
                                 size.width, size.height);

    NSScreen *screen = [self screen] ? [self screen] : [NSScreen mainScreen];
    NSRect visible = [screen visibleFrame];
    if (NSMaxX(newFrame) > NSMaxX(visible)) {
        newFrame.origin.x = NSMaxX(visible) - size.width;
    }
    if (newFrame.origin.x < NSMinX(visible)) {
        newFrame.origin.x = NSMinX(visible);
    }
    if (newFrame.origin.y < NSMinY(visible)) {
        newFrame.origin.y = NSMinY(visible);
    }
    if (NSMaxY(newFrame) > NSMaxY(visible)) {
        newFrame.origin.y = NSMaxY(visible) - size.height;
    }
    return newFrame;
}

- (void)stopPreviewFrameAnimation
{
    if (frameAnimation == nil) {
        return;
    }
    // 先清 delegate 与引用，避免 stopAnimation 回调重入完成逻辑
    [frameAnimation setDelegate:nil];
    NSAnimation *animation = frameAnimation;
    frameAnimation = nil;
    [animation stopAnimation];
    [animation release];
}

- (void)startPreviewFrameAnimationToFrame:(NSRect)targetFrame
{
    [self stopPreviewFrameAnimation];
    BezelWindowFrameAnimation *animation =
        [[BezelWindowFrameAnimation alloc] initWithWindow:self
                                              startFrame:[self frame]
                                             targetFrame:targetFrame];
    [animation setDelegate:self];
    frameAnimation = animation;
    [animation startAnimation];
}

- (void)finishPreviewFrameAnimation:(NSAnimation *)animation
{
    NSRect targetFrame = [(BezelWindowFrameAnimation *)animation targetFrame];
    [animation setDelegate:nil];
    frameAnimation = nil;
    [animation autorelease];
    previewClosing = NO;
    // 落位到精确目标，避免插值末帧的浮点误差
    BOOL previousSuppress = suppressSlotUpdates;
    suppressSlotUpdates = YES;
    [self setFrame:targetFrame display:YES];
    if (!previewVisible) {
        [previewView setHidden:YES];
        [previewView updateWithImage:nil text:nil details:nil title:nil favorite:NO];
    }
    // 预览开合不重建列表：frame 已按目标尺寸布局，只需同步文档高度与最终选中项位置
    [self layoutContent];
    [self updateDocumentGeometry];
    [self scrollSelectedIntoView];
    suppressSlotUpdates = previousSuppress;
    if (!previousSuppress) {
        [self updateVisibleSlots];
        [self updateScrollIndicator];
    }
}

- (void)animationDidEnd:(NSAnimation *)animation
{
    if (animation != frameAnimation) {
        return;
    }
    [self finishPreviewFrameAnimation:animation];
}

- (void)animationDidStop:(NSAnimation *)animation
{
    if (animation != frameAnimation) {
        return;
    }
    [self finishPreviewFrameAnimation:animation];
}

- (void)applyDesiredWindowSize
{
    NSRect target = [self desiredWindowFrame];

    // 预览展开动画进行中且目标尺寸未变时不要打断（如收藏/删除后的内容刷新）
    if (previewVisible && frameAnimation != nil &&
        NSEqualSizes(target.size, [(BezelWindowFrameAnimation *)frameAnimation targetFrame].size)) {
        [self layoutContent];
        return;
    }

    [self stopPreviewFrameAnimation];
    previewClosing = NO;
    if (!previewVisible) {
        [previewView setHidden:YES];
        [previewView updateWithImage:nil text:nil details:nil title:nil favorite:NO];
    }
    if (!NSEqualRects([self frame], target)) {
        [self setFrame:target display:YES];
    }
    [self layoutContent];
}

- (void)applyDesiredWindowSizeAnimated:(BOOL)animated
{
    NSRect target = [self desiredWindowFrame];
    if (NSEqualRects([self frame], target)) {
        [self layoutContent];
        return;
    }
    if (!animated || BezelReduceMotion()) {
        [self applyDesiredWindowSize];
        return;
    }
    [self startPreviewFrameAnimationToFrame:target];
    // 第一帧就按新尺寸排版，避免沿用旧宽度
    [self layoutContent];
}

- (void)showPreviewForClipping:(PastePalClipping *)clipping
                         image:(NSImage *)image
                          text:(NSString *)text
                       details:(NSArray *)details
                         title:(NSString *)title
                      favorite:(BOOL)favorite
{
    BOOL wasVisible = previewVisible;
    BOOL isImage = (clipping != nil && [clipping isImage]);
    NSImage *displayImage = nil;
    BOOL shouldRequestImage = NO;

    previewVisible = YES;
    previewClosing = NO;

    if (isImage) {
        BOOL samePreviewItem = (previewClipping == clipping);
        if (samePreviewItem && (previewImage != nil || previewImageRequest != nil)) {
            // 同一图片条目原地刷新（如收藏切换）：保留已显示图片或在途请求，不重新解码
            displayImage = previewImage;
        } else {
            // 切换条目：先取消旧请求并清掉旧图，避免异步回调串图
            [self invalidatePreviewImageRequest];
            [clipping retain];
            [previewClipping release];
            previewClipping = clipping;
            [previewImage release];
            previewImage = nil;

            NSImage *resolved = image;
            if (resolved == nil) {
                // 只同步查内存缓存；未命中先显示预览框架并异步解码 1000px 大图
                resolved = [self cachedImageForClipping:clipping maxPixelSize:1000];
            }
            if (resolved != nil) {
                previewImage = [resolved retain];
                displayImage = previewImage;
            } else {
                shouldRequestImage = YES;
            }
        }
    } else {
        // 文本/链接或空条目：取消图片请求并清空图片状态
        if (previewClipping != clipping || previewImageRequest != nil ||
            previewImageRequestContext != nil || previewImage != nil) {
            [self invalidatePreviewImageRequest];
            [clipping retain];
            [previewClipping release];
            previewClipping = clipping;
            [previewImage release];
            previewImage = nil;
        }
        displayImage = image;
    }

    [previewView updateWithImage:displayImage
                             text:text
                          details:details
                            title:title
                         favorite:favorite];
    [previewView setHidden:NO];
    // 预览固定在 x=760；窗口仍为 760 宽时完全在裁切区外，随宽度增加逐步揭示
    [self layoutContent];
    if (wasVisible) {
        // 预览已展开时只换内容，不重启尺寸动画
        if (shouldRequestImage) {
            [self beginPreviewImageRequestForClipping:clipping];
        }
        return;
    }
    [self applyDesiredWindowSizeAnimated:YES];
    if (shouldRequestImage) {
        [self beginPreviewImageRequestForClipping:clipping];
    }
}

- (void)hidePreview
{
    [self hidePreviewAnimated:YES];
}

- (void)hidePreviewAnimated:(BOOL)animated
{
    if (!previewVisible) {
        return;
    }
    // 关闭预览时立即取消在途请求并释放当前预览图引用；
    // 收起动画期间 previewView 保留旧画面直到动画结束再清空
    [self invalidatePreviewImageRequest];
    [previewClipping release];
    previewClipping = nil;
    [previewImage release];
    previewImage = nil;
    previewVisible = NO;
    // 收起动画期间列表仍按 760 布局，预览保持可见并被窗口右缘裁掉
    previewClosing = animated && !BezelReduceMotion();
    [self applyDesiredWindowSizeAnimated:animated];
}

- (void)reloadPreferences
{
    // 行密度/显示选项变化后槽位需要重新按最新偏好绑定
    preferenceRevision += 1;
    [displayCache removeAllObjects];
    [emptyView invalidateUpdateCache];
    // 行密度变化会影响搜索态高度，先按最新行高重算窗口，再更新文档高度与选中滚动
    BOOL previousSuppress = suppressSlotUpdates;
    suppressSlotUpdates = YES;
    [self applyDesiredWindowSize];
    [self updateDocumentGeometry];
    [self scrollSelectedIntoView];
    suppressSlotUpdates = previousSuppress;
    if (!previousSuppress) {
        [self updateVisibleSlots];
        [self updateScrollIndicator];
    }
}

#pragma mark - 滚动指示条

- (void)updateScrollIndicator
{
    if (scrollIndicator == nil) {
        return;
    }
    if ([clippings count] == 0 || [scrollView isHidden]) {
        [self hideScrollIndicatorImmediately];
        return;
    }

    NSClipView *clipView = [scrollView contentView];
    CGFloat viewport = NSHeight([clipView bounds]);
    CGFloat documentHeight = NSHeight([documentView frame]);
    if (documentHeight <= viewport + 0.5) {
        [self hideScrollIndicatorImmediately];
        return;
    }

    // 指示条只在列表区内浮动：上下各留 6pt，高度随可见比例变化
    CGFloat contentHeight = MAX(0.0, NSHeight([rootView bounds]) - PastePalBezelHeaderHeight);
    CGFloat trackHeight = MAX(0.0, contentHeight - 12.0);
    CGFloat x = [self mainWidth] - 6.0;
    // 只有几何输入变化时才重算 thumb 高度；滚动过程只更新 y 位置
    if (!hasScrollIndicatorGeometry ||
        scrollIndicatorX != x ||
        scrollIndicatorTrackHeight != trackHeight ||
        scrollIndicatorDocumentHeight != documentHeight ||
        scrollIndicatorViewportHeight != viewport) {
        CGFloat thumbHeight = MAX(24.0, trackHeight * viewport / documentHeight);
        thumbHeight = MIN(thumbHeight, trackHeight);
        scrollIndicatorX = x;
        scrollIndicatorTrackHeight = trackHeight;
        scrollIndicatorThumbHeight = thumbHeight;
        scrollIndicatorDocumentHeight = documentHeight;
        scrollIndicatorViewportHeight = viewport;
        hasScrollIndicatorGeometry = YES;
    }
    CGFloat offset = NSMinY([clipView bounds]);
    CGFloat progress = (documentHeight > viewport) ? offset / (documentHeight - viewport) : 0.0;
    progress = MAX(0.0, MIN(1.0, progress));
    CGFloat y = 6.0 + (scrollIndicatorTrackHeight - scrollIndicatorThumbHeight) * (1.0 - progress);
    NSRect frame = NSMakeRect(scrollIndicatorX, y, 3.0, scrollIndicatorThumbHeight);
    if (!hasLastScrollIndicatorFrame || !NSEqualRects(lastScrollIndicatorFrame, frame)) {
        lastScrollIndicatorFrame = frame;
        hasLastScrollIndicatorFrame = YES;
        [scrollIndicator setFrame:frame];
    }
}

- (void)revealScrollIndicator
{
    if (scrollIndicator == nil || [clippings count] == 0 || [scrollView isHidden]) {
        return;
    }
    NSClipView *clipView = [scrollView contentView];
    if (NSHeight([documentView frame]) <= NSHeight([clipView bounds]) + 0.5) {
        return;
    }

    [self updateScrollIndicator];
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(fadeOutScrollIndicator)
                                               object:nil];
    // 取消上一次淡出，重新从完全不透明开始计时
    [scrollIndicator.layer removeAllAnimations];
    [scrollIndicator setAlphaValue:1.0];
    [scrollIndicator setHidden:NO];
    [self performSelector:@selector(fadeOutScrollIndicator)
               withObject:nil
               afterDelay:0.9];
}

- (void)fadeOutScrollIndicator
{
    if ([scrollIndicator isHidden]) {
        return;
    }
    if (BezelReduceMotion()) {
        [scrollIndicator setHidden:YES];
        return;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        [context setDuration:0.25];
        [[scrollIndicator animator] setAlphaValue:0.0];
    } completionHandler:^{
        // 淡出期间又发生滚动时，reveal 已把 alpha 拉回 1，这里不要误隐藏
        if ([scrollIndicator alphaValue] < 0.01) {
            [scrollIndicator setHidden:YES];
        }
    }];
}

- (void)hideScrollIndicatorImmediately
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(fadeOutScrollIndicator)
                                               object:nil];
    [scrollIndicator.layer removeAllAnimations];
    [scrollIndicator setAlphaValue:0.0];
    [scrollIndicator setHidden:YES];
}

- (void)clipViewBoundsChanged:(NSNotification *)notification
{
    // 程序性滚动/批量刷新期间不响应中间通知，结束后统一同步
    if (suppressSlotUpdates) {
        return;
    }
    [self updateVisibleSlots];
    // 偏移变化同步指示条位置；是否浮现由滚动操作触发
    [self updateScrollIndicator];
}

#pragma mark - 外观

- (void)applyWindowAppearance
{
    BOOL dark = BezelUsesDarkAppearance();
    BOOL followSystem = (BezelAppearanceMode() == BezelAppearanceSystem);
    // 10.13 没有系统深色模式，跟随系统也固定为深色 vibrancy 外观
    BOOL canFollowSystem = NO;
    if (@available(macOS 10.14, *)) {
        canFollowSystem = YES;
    }
    if (followSystem && canFollowSystem) {
        // 不固定窗口外观，NSSearchField / NSSegmentedControl 随系统深浅切换
        [self setAppearance:nil];
    } else {
        [self setAppearance:[NSAppearance appearanceNamed:(dark ? NSAppearanceNameVibrantDark
                                                                 : NSAppearanceNameVibrantLight)]];
    }
    [effectView setMaterial:(dark ? NSVisualEffectMaterialDark : NSVisualEffectMaterialLight)];
    // 背景、分类胶囊与滚动指示条按当前主题重绘
    [backgroundView setNeedsDisplay:YES];
    [filterControl setNeedsDisplay:YES];
    [scrollIndicator setNeedsDisplay:YES];
}

- (void)refreshStaticThemeColors
{
    // 品牌与预览栏的文字颜色在创建时写入，切换主题后需要重新应用
    [brandLabel setTextColor:BezelGray(1.0, 0.90, 0.0, 0.80)];
    [previewView refreshAppearance];
    [emptyView setNeedsDisplay:YES];
}

- (void)applyAppearanceFromPreferences
{
    // setAppearance: 会间接触发 viewDidChangeEffectiveAppearance，重入时直接返回
    if (applyingAppearance) {
        return;
    }
    applyingAppearance = YES;
    [self applyWindowAppearance];
    [self refreshStaticThemeColors];
    // 主题切换后清空行展示缓存，颜色类派生数据按新主题重新生成
    [displayCache removeAllObjects];
    // 主题切换只刷新已绑定槽位的高亮/文字颜色，不重建视图对象
    appearanceRevision += 1;
    [self updateVisibleSlots];
    [self layoutContent];
    applyingAppearance = NO;
}

- (void)appearanceDidChange
{
    // init 尚未创建槽位时忽略：setContentView 加入窗口会先触发一次外观回调
    if (listSlotBindings == nil || documentView == nil) {
        return;
    }
    [self applyAppearanceFromPreferences];
}

#pragma mark - 布局

- (void)setFrame:(NSRect)frameRect display:(BOOL)flag
{
    [super setFrame:frameRect display:flag];
    // 预览动画逐帧修改窗口 frame；手写布局不依赖 AppKit 的布局时机
    if (rootView != nil) {
        [self layoutContent];
    }
}

- (void)layoutContent
{
    NSRect bounds = [rootView bounds];
    CGFloat height = bounds.size.height;
    CGFloat width = bounds.size.width;
    CGFloat mainWidth = [self mainWidth];
    BOOL previewShown = (previewVisible || previewClosing);

    // 预览纯宽度动画期间 mainWidth/height/previewShown 不变，可跳过逐帧全量布局
    if (hasLayoutCache &&
        cachedLayoutHeight == height &&
        cachedLayoutMainWidth == mainWidth &&
        cachedLayoutPreviewShown == previewShown &&
        (previewShown || cachedLayoutWidth == width)) {
        return;
    }
    hasLayoutCache = YES;
    cachedLayoutHeight = height;
    cachedLayoutWidth = width;
    cachedLayoutMainWidth = mainWidth;
    cachedLayoutPreviewShown = previewShown;

    [effectView setFrame:bounds];
    [backgroundView setFrame:bounds];

    CGFloat headerBottom = height - PastePalBezelHeaderHeight;
    [brandIconView setFrame:NSMakeRect(20.0, headerBottom + 23.0, 26.0, 26.0)];
    [brandLabel setFrame:NSMakeRect(54.0, headerBottom + 27.0, 78.0, 18.0)];

    CGFloat filterTotalWidth = 260.0;
    CGFloat filterX = mainWidth - 20.0 - filterTotalWidth;
    CGFloat searchX = 132.0;
    CGFloat searchWidth = MAX(120.0, filterX - searchX - 14.0);
    [searchField setFrame:NSMakeRect(searchX, headerBottom + 20.0, searchWidth, 32.0)];
    [filterControl setFrame:NSMakeRect(filterX, headerBottom + 21.0, filterTotalWidth, 30.0)];

    // 没有底栏，列表与空状态一直铺到窗口底部
    CGFloat contentHeight = height - PastePalBezelHeaderHeight;
    [scrollView setFrame:NSMakeRect(0.0, 0.0, mainWidth, contentHeight)];
    [emptyView setFrame:NSMakeRect(0.0, 0.0, mainWidth, contentHeight)];

    [previewView setFrame:NSMakeRect(mainWidth, 0.0, PastePalBezelPreviewWidth, height)];
    [previewView setHidden:!(previewVisible || previewClosing)];

    // 容器 frame 由 updateDocumentGeometry 随文档尺寸/模式统一维护
    [self updateScrollIndicator];
}

#pragma mark - 内容构建

// 槽位解绑：清空视图内容与绑定状态，保留视图对象等待下次复用
- (void)unbindSlot:(BezelSlotState *)slot
{
    if (slot == nil || slot->boundIndex == NSNotFound) {
        return;
    }
    slot->bindingGeneration += 1;
    if ([slot->view isKindOfClass:[BezelGridItemView class]]) {
        [(BezelGridItemView *)slot->view unbind];
    } else if ([slot->view isKindOfClass:[BezelRowView class]]) {
        [(BezelRowView *)slot->view unbind];
    }
    [slot->clipping release];
    slot->clipping = nil;
    slot->boundIndex = NSNotFound;
    slot->queryRevision = 0;
    slot->preferenceRevision = 0;
    slot->appearanceRevision = 0;
    slot->inViewport = NO;
    slot->favorite = NO;
}

- (void)unbindAllSlots:(NSArray *)slots
{
    for (BezelSlotState *slot in slots) {
        [self unbindSlot:slot];
    }
}

// 固定槽位虚拟化核心：只绑定可见范围 + 缓冲行对应的槽位，其余槽位每轮末尾回收
- (void)updateVisibleSlots
{
    if (suppressSlotUpdates || updatingVisibleSlots) {
        return;
    }
    updatingVisibleSlots = YES;

    NSInteger count = (NSInteger)[clippings count];
    if (count <= 0) {
        [self unbindAllSlots:listSlotBindings];
        [self unbindAllSlots:gridSlotBindings];
        updatingVisibleSlots = NO;
        return;
    }

    BOOL wantsGrid = showingGrid;
    NSArray *slots = wantsGrid ? gridSlotBindings : listSlotBindings;
    NSInteger capacity = (NSInteger)[slots count];
    NSClipView *clipView = [scrollView contentView];
    CGFloat viewportHeight = [self listViewportHeight];
    // 弹性滚动回弹时 offset 可能越过 [0, max]，先夹取再计算范围避免整屏槽位被误回收
    CGFloat offset = [PastePalBezelViewport clampedScrollOffset:NSMinY([clipView bounds])
                                                 documentHeight:NSHeight([documentView frame])
                                                 viewportHeight:viewportHeight];
    CGFloat mainWidth = [self mainWidth];

    NSRange visibleRange = NSMakeRange(0, 0);
    NSRange bufferedRange = NSMakeRange(0, 0);
    CGFloat rowHeight = 0.0;
    CGFloat cardHeight = 0.0;
    BOOL compact = NO;
    NSInteger truncationMode = 0;
    BOOL showIcon = YES;
    if (wantsGrid) {
        cardHeight = [self gridCardHeight];
        visibleRange = [PastePalBezelViewport visibleGridRangeForOffset:offset
                                                         viewportHeight:viewportHeight
                                                                  count:count
                                                             cardHeight:cardHeight];
        bufferedRange = [PastePalBezelViewport bufferedGridRangeForOffset:offset
                                                           viewportHeight:viewportHeight
                                                                    count:count
                                                               cardHeight:cardHeight
                                                               bufferRows:PastePalBezelGridSlotBufferRows];
    } else {
        rowHeight = BezelRowHeight();
        compact = (rowHeight == PastePalBezelRowHeightCompact);
        truncationMode = BezelTruncationMode();
        showIcon = BezelShowSourceIcon();
        visibleRange = [PastePalBezelViewport visibleListRangeForOffset:offset
                                                         viewportHeight:viewportHeight
                                                                  count:count
                                                              rowHeight:rowHeight];
        bufferedRange = [PastePalBezelViewport bufferedListRangeForOffset:offset
                                                           viewportHeight:viewportHeight
                                                                    count:count
                                                                rowHeight:rowHeight
                                                               bufferRows:PastePalBezelListSlotBufferRows];
    }

    // 连续范围长度不得超过固定槽位数，否则 index % capacity 会冲突
    NSAssert(bufferedRange.length <= (NSUInteger)capacity,
             @"bezel slot range %lu exceeds capacity %ld (grid=%d viewport=%.1f)",
             (unsigned long)bufferedRange.length, (long)capacity, (int)wantsGrid, viewportHeight);
    if (bufferedRange.length > (NSUInteger)capacity) {
        NSInteger start = (NSInteger)visibleRange.location;
        NSInteger end = (NSInteger)NSMaxRange(visibleRange);
        if (end - start > capacity) {
            end = start + capacity;
        } else {
            NSInteger spare = capacity - (end - start);
            NSInteger before = MIN(start, spare / 2);
            start -= before;
            spare -= before;
            NSInteger after = MIN(count - end, spare);
            end += after;
            spare -= after;
            start = MAX(0, start - spare);
        }
        bufferedRange = NSMakeRange((NSUInteger)start, (NSUInteger)(end - start));
    }

    NSInteger visibleStart = (NSInteger)visibleRange.location;
    NSInteger visibleEnd = (NSInteger)NSMaxRange(visibleRange);
    NSUInteger bufferedStart = bufferedRange.location;
    NSUInteger bufferedEnd = NSMaxRange(bufferedRange);

    for (NSUInteger idx = bufferedStart; idx < bufferedEnd; idx++) {
        NSInteger index = (NSInteger)idx;
        NSInteger slotIndex = [PastePalBezelViewport slotIndexForDataIndex:index capacity:capacity];
        if (slotIndex == NSNotFound || slotIndex < 0 || slotIndex >= capacity) {
            continue;
        }
        BezelSlotState *slot = [slots objectAtIndex:(NSUInteger)slotIndex];
        PastePalClipping *item = [clippings objectAtIndex:idx];
        BOOL inViewport = (index >= visibleStart && index < visibleEnd);
        BOOL favorite = [item isFavorite];

        // 同一个 clipping 仍绑定在原索引与原槽位时，只原地同步查询词/偏好/收藏/外观变化，
        // 不解绑、不重载缩略图；文本展示数据由窗口级缓存保证无需重复计算
        BOOL sameItem = (slot->boundIndex == index && slot->clipping == item);
        if (sameItem) {
            NSView *view = slot->view;
            BOOL queryStale = (slot->queryRevision != queryRevision);
            BOOL preferenceStale = !wantsGrid &&
                (slot->preferenceRevision != preferenceRevision || slot->favorite != favorite);
            BOOL appearanceStale = (slot->appearanceRevision != appearanceRevision);
            if (wantsGrid) {
                slot->queryRevision = queryRevision;
                if (appearanceStale) {
                    slot->appearanceRevision = appearanceRevision;
                    [(BezelGridItemView *)view refreshAppearanceWithRevision:appearanceRevision];
                }
            } else if (preferenceStale || queryStale) {
                slot->queryRevision = queryRevision;
                slot->preferenceRevision = preferenceRevision;
                slot->appearanceRevision = appearanceRevision;
                slot->favorite = favorite;
                [(BezelRowView *)view updateWithOwner:self
                                                index:index
                                              compact:compact
                                       truncationMode:truncationMode
                                       showSourceIcon:showIcon
                                                query:query
                                             clipping:item
                                   appearanceRevision:appearanceRevision];
            } else if (appearanceStale) {
                slot->appearanceRevision = appearanceRevision;
                [(BezelRowView *)view refreshAppearanceWithRevision:appearanceRevision];
            }
            // 窗口宽度等几何变化后 frame 可能不同，逐槽位比较后再写入
            NSRect targetFrame = NSZeroRect;
            if (wantsGrid) {
                targetFrame = [PastePalBezelViewport frameForGridIndex:index
                                                             mainWidth:mainWidth
                                                            cardHeight:cardHeight];
            } else {
                targetFrame = [PastePalBezelViewport frameForListIndex:index
                                                             mainWidth:mainWidth
                                                             rowHeight:rowHeight];
            }
            if (!NSEqualRects([view frame], targetFrame)) {
                [view setFrame:targetFrame];
            }
            BOOL selectedNow = (selectedIndex == index);
            if (wantsGrid) {
                [(BezelGridItemView *)view setSelected:selectedNow animated:NO];
            } else {
                [(BezelRowView *)view setSelected:selectedNow animated:NO];
            }
            if (slot->inViewport != inViewport) {
                slot->inViewport = inViewport;
                if (wantsGrid) {
                    [(BezelGridItemView *)view setInViewport:inViewport];
                } else {
                    [(BezelRowView *)view setInViewport:inViewport];
                }
            }
            continue;
        }

        // 槽位被新数据复用：先完整回收旧绑定，再绑定新内容
        [self unbindSlot:slot];
        slot->boundIndex = index;
        slot->clipping = [item retain];
        slot->queryRevision = queryRevision;
        slot->preferenceRevision = preferenceRevision;
        slot->appearanceRevision = appearanceRevision;
        slot->inViewport = inViewport;
        slot->favorite = favorite;
        BOOL selectedNow = (selectedIndex == index);

        if (wantsGrid) {
            BezelGridItemView *view = (BezelGridItemView *)slot->view;
            [view updateWithOwner:self index:index clipping:item appearanceRevision:appearanceRevision];
            [view setFrame:[PastePalBezelViewport frameForGridIndex:index
                                                         mainWidth:mainWidth
                                                        cardHeight:cardHeight]];
            [view setSelected:selectedNow animated:NO];
            [view setInViewport:inViewport];
        } else {
            BezelRowView *view = (BezelRowView *)slot->view;
            [view updateWithOwner:self
                            index:index
                          compact:compact
                   truncationMode:truncationMode
                   showSourceIcon:showIcon
                            query:query
                         clipping:item
               appearanceRevision:appearanceRevision];
            [view setFrame:[PastePalBezelViewport frameForListIndex:index
                                                         mainWidth:mainWidth
                                                         rowHeight:rowHeight]];
            [view setSelected:selectedNow animated:NO];
            [view setTrackingEnabled:YES];
            [view setInViewport:inViewport];
        }
    }

    // 回收本轮目标范围之外的旧绑定，防止筛选变化或奇数尾行残留幽灵槽位
    for (BezelSlotState *slot in slots) {
        if (slot->boundIndex == NSNotFound) {
            continue;
        }
        NSUInteger bound = (NSUInteger)slot->boundIndex;
        BOOL stillWanted = (bufferedRange.length > 0 &&
                            bound >= bufferedStart && bound < bufferedEnd);
        if (!stillWanted) {
            [self unbindSlot:slot];
        }
    }
    updatingVisibleSlots = NO;
}

- (void)updateBoundSlotSelectionAnimated:(BOOL)animated
{
    NSArray *slots = showingGrid ? gridSlotBindings : listSlotBindings;
    for (BezelSlotState *slot in slots) {
        if (slot->boundIndex == NSNotFound) {
            continue;
        }
        BOOL selectedNow = (slot->boundIndex == selectedIndex);
        if (showingGrid) {
            [(BezelGridItemView *)slot->view setSelected:selectedNow animated:animated];
        } else {
            [(BezelRowView *)slot->view setSelected:selectedNow animated:animated];
        }
    }
}

- (NSRect)frameForIndex:(NSInteger)index
{
    NSInteger count = (NSInteger)[clippings count];
    if (index < 0 || index >= count) {
        return NSZeroRect;
    }
    if (showingGrid) {
        return [PastePalBezelViewport frameForGridIndex:index
                                              mainWidth:[self mainWidth]
                                             cardHeight:[self gridCardHeight]];
    }
    return [PastePalBezelViewport frameForListIndex:index
                                         mainWidth:[self mainWidth]
                                         rowHeight:BezelRowHeight()];
}

- (void)scrollSelectedIntoView
{
    if (selectedIndex == NSNotFound || !BezelAutoScrollSelection()) {
        return;
    }
    NSRect frame = [self frameForIndex:selectedIndex];
    if (NSIsEmptyRect(frame)) {
        return;
    }
    BOOL previousSuppress = suppressSlotUpdates;
    suppressSlotUpdates = YES;
    [documentView scrollRectToVisible:NSMakeRect(frame.origin.x, frame.origin.y - 4.0,
                                                 frame.size.width, frame.size.height + 8.0)];
    suppressSlotUpdates = previousSuppress;
    if (!previousSuppress) {
        [self updateVisibleSlots];
        [self updateScrollIndicator];
    }
}

#pragma mark - 交互

- (void)rowClickedAtIndex:(NSInteger)index clickCount:(NSInteger)clickCount
{
    // 点击条目同时结束搜索输入，避免焦点留在搜索框
    [self makeFirstResponder:nil];
    if (index < 0 || index >= (NSInteger)[clippings count]) {
        return;
    }
    if (bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(bezelDidSelectIndex:)]) {
        [bezelDelegate bezelDidSelectIndex:index];
    }
    if (clickCount >= 2 && bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(bezelDidActivateIndex:)]) {
        [bezelDelegate bezelDidActivateIndex:index];
    }
}

- (void)previewPasteRequested
{
    [self makeFirstResponder:nil];
    if (bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(bezelPreviewDidRequestPaste)]) {
        [bezelDelegate bezelPreviewDidRequestPaste];
    }
}

- (void)previewFavoriteRequested
{
    [self makeFirstResponder:nil];
    if (bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(bezelPreviewDidRequestFavorite)]) {
        [bezelDelegate bezelPreviewDidRequestFavorite];
    }
}

- (void)previewDeleteRequested
{
    [self makeFirstResponder:nil];
    if (bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(bezelPreviewDidRequestDelete)]) {
        [bezelDelegate bezelPreviewDidRequestDelete];
    }
}

- (void)previewCloseRequested
{
    if (bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(bezelPreviewDidRequestClose)]) {
        [bezelDelegate bezelPreviewDidRequestClose];
    }
}

- (void)filterChanged:(id)sender
{
    // 切换筛选时结束搜索输入，键盘焦点回到列表
    [self makeFirstResponder:nil];
    NSInteger segment = [filterControl selectedSegment];
    if (segment < 0 || segment > 4) {
        segment = 0;
    }
    if (bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(bezelFilterDidChange:)]) {
        [bezelDelegate bezelFilterDidChange:(PastePalBezelFilter)segment];
    }
}

#pragma mark - 搜索框 delegate

- (NSTextView *)searchFieldEditor
{
    id editor = [searchField currentEditor];
    if ([editor isKindOfClass:[NSTextView class]]) {
        return (NSTextView *)editor;
    }
    return nil;
}

- (BOOL)searchFieldHasMarkedText
{
    NSTextView *editor = [self searchFieldEditor];
    return editor != nil && [editor hasMarkedText];
}

- (void)notifySearchQueryDidChange:(NSString *)newQuery
{
    NSString *text = newQuery != nil ? newQuery : @"";
    if ([text isEqualToString:query]) {
        return;
    }
    if (bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(bezelQueryDidChange:)]) {
        [bezelDelegate bezelQueryDidChange:text];
    }
}

- (void)invalidateSearchDebounceTimer
{
    if (searchDebounceTimer != nil) {
        [searchDebounceTimer invalidate];
        [searchDebounceTimer release];
        searchDebounceTimer = nil;
    }
}

- (void)cancelPendingSearchDebounce
{
    [self invalidateSearchDebounceTimer];
    [pendingSearchQuery release];
    pendingSearchQuery = nil;
}

- (void)commitPendingSearchQuery
{
    // 定时器已触发：先释放 ivar 持有的引用，避免回调内重入时误操作
    NSTimer *timer = searchDebounceTimer;
    searchDebounceTimer = nil;
    if (timer != nil) {
        [timer invalidate];
        [timer release];
    }
    if (pendingSearchQuery == nil) {
        return;
    }
    [pendingSearchQuery release];
    pendingSearchQuery = nil;
    if ([self searchFieldHasMarkedText]) {
        // 输入法组合仍在进行：不提交 marked text，组合结束后的文本变化会重新计时
        return;
    }
    [self notifySearchQueryDidChange:[searchField stringValue]];
}

- (void)flushPendingSearchDebounce
{
    [self invalidateSearchDebounceTimer];
    if (pendingSearchQuery == nil) {
        return;
    }
    [pendingSearchQuery release];
    pendingSearchQuery = nil;
    if ([self searchFieldHasMarkedText]) {
        return;
    }
    [self notifySearchQueryDidChange:[searchField stringValue]];
}

- (void)controlTextDidChange:(NSNotification *)notification
{
    if (suppressSearchNotifications || [notification object] != searchField) {
        return;
    }
    NSTextView *fieldEditor = [[notification userInfo] objectForKey:@"NSFieldEditor"];
    if (![fieldEditor isKindOfClass:[NSTextView class]]) {
        fieldEditor = [self searchFieldEditor];
    }
    if (fieldEditor != nil && [fieldEditor hasMarkedText]) {
        // 输入法组合期间不提交、不搜索；取消之前排队的防抖，等组合结束后重新计时
        [self cancelPendingSearchDebounce];
        return;
    }
    NSString *text = [searchField stringValue];
    if ([text isEqualToString:query]) {
        // 已提交查询没变：取消可能排队的旧文本，避免之后误提交
        [self cancelPendingSearchDebounce];
        return;
    }
    if ([text length] == 0) {
        // 清空立即生效，不等待防抖
        [self cancelPendingSearchDebounce];
        [self notifySearchQueryDidChange:@""];
        return;
    }
    [pendingSearchQuery release];
    pendingSearchQuery = [text copy];
    // 连续输入重新计时，最后一次输入停止 120ms 后才提交；
    // 不用 performSelector：窗口改 frame/尺寸时 AppKit 可能取消挂在 NSWindow 上的延迟调用
    [self invalidateSearchDebounceTimer];
    NSTimer *timer = [[NSTimer alloc] initWithFireDate:[NSDate dateWithTimeIntervalSinceNow:BezelSearchDebounceDelay]
                                              interval:0.0
                                                target:self
                                              selector:@selector(commitPendingSearchQuery)
                                              userInfo:nil
                                               repeats:NO];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    searchDebounceTimer = timer;
}

- (void)controlTextDidEndEditing:(NSNotification *)notification
{
    if (suppressSearchNotifications || [notification object] != searchField) {
        return;
    }
    // 失焦（点击列表/筛选、切换应用等）前提交最新查询，保持与即时搜索一致的最终结果
    [self flushPendingSearchDebounce];
}

- (void)controlTextDidBeginEditing:(NSNotification *)notification
{
    if ([notification object] != searchField) {
        return;
    }
    if (bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(bezelSearchFieldDidBeginEditing)]) {
        [bezelDelegate bezelSearchFieldDidBeginEditing];
    }
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector
{
    if (control != searchField) {
        return NO;
    }
    // 中文/日文输入法组合期间，方向键和回车属于候选词选择，全部放行
    if ([textView hasMarkedText]) {
        return NO;
    }
    if (bezelDelegate == nil) {
        return NO;
    }
    BOOL isBezelSearchCommand =
        commandSelector == @selector(moveUp:) ||
        commandSelector == @selector(moveDown:) ||
        commandSelector == @selector(pageUp:) ||
        commandSelector == @selector(pageDown:) ||
        commandSelector == @selector(insertNewline:) ||
        commandSelector == @selector(cancelOperation:);
    if (!isBezelSearchCommand) {
        return NO;
    }
    // 导航/提交/取消前先提交防抖中的最新查询，避免在旧结果上移动或粘贴
    [self flushPendingSearchDebounce];
    if (commandSelector == @selector(moveUp:)) {
        [bezelDelegate bezelSearchMoveBy:-1];
        return YES;
    }
    if (commandSelector == @selector(moveDown:)) {
        [bezelDelegate bezelSearchMoveBy:1];
        return YES;
    }
    if (commandSelector == @selector(pageUp:)) {
        [bezelDelegate bezelSearchPageBy:-1];
        return YES;
    }
    if (commandSelector == @selector(pageDown:)) {
        [bezelDelegate bezelSearchPageBy:1];
        return YES;
    }
    if (commandSelector == @selector(insertNewline:)) {
        [bezelDelegate bezelSearchCommit];
        return YES;
    }
    if (commandSelector == @selector(cancelOperation:)) {
        [bezelDelegate bezelSearchCancel];
        return YES;
    }
    return NO;
}

#pragma mark - 事件路由

- (BOOL)canBecomeKeyWindow
{
    return YES;
}

- (void)sendEvent:(NSEvent *)theEvent
{
    if ([theEvent type] == NSFlagsChanged) {
        NSUInteger modifiers = [theEvent modifierFlags] &
            (NSCommandKeyMask | NSAlternateKeyMask | NSControlKeyMask | NSShiftKeyMask);
        if (modifiers == 0 && bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(metaKeysReleased)]) {
            [bezelDelegate metaKeysReleased];
        }
        [super sendEvent:theEvent];
        return;
    }

    if ([theEvent type] == NSKeyDown) {
        // 搜索框聚焦时让 field editor 处理可打印字符、退格与输入法
        if ([self isSearchFieldFocused]) {
            [super sendEvent:theEvent];
            return;
        }
        if (bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(processBezelKeyDown:)]) {
            [bezelDelegate processBezelKeyDown:theEvent];
        }
        return;
    }

    [super sendEvent:theEvent];
}

- (BOOL)performKeyEquivalent:(NSEvent *)theEvent
{
    if (bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(processBezelKeyEquivalent:)]) {
        if ([bezelDelegate processBezelKeyEquivalent:theEvent]) {
            return YES;
        }
    }
    return [super performKeyEquivalent:theEvent];
}

- (void)keyDown:(NSEvent *)theEvent
{
    if (bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(processBezelKeyDown:)]) {
        [bezelDelegate processBezelKeyDown:theEvent];
    }
}

- (void)flagsChanged:(NSEvent *)theEvent
{
    NSUInteger modifiers = [theEvent modifierFlags] &
        (NSCommandKeyMask | NSAlternateKeyMask | NSControlKeyMask | NSShiftKeyMask);
    if (modifiers == 0 && bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(metaKeysReleased)]) {
        [bezelDelegate metaKeysReleased];
    }
}

@end
