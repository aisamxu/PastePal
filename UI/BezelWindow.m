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
#import <AppKit/AppKit.h>
#import <CoreServices/CoreServices.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

// 基础尺寸：列表、搜索、图片网格共用 760 宽；预览仅在此基础上向右追加 300
static const CGFloat BezelHeaderHeight = 72.0;
static const CGFloat BezelBaseWidth = 760.0;
static const CGFloat BezelBaseHeight = 600.0;
// 搜索无结果或结果很少时的下限；有结果时按完整行数在 280...600 间自适应
static const CGFloat BezelSearchMinHeight = 280.0;
// 预览栏宽度；预览总宽 = BezelBaseWidth + BezelPreviewWidth
static const CGFloat BezelPreviewWidth = 300.0;
// 列表内容区上下内边距，需与 rebuildContent 的行布局保持一致
static const CGFloat BezelListVerticalInset = 8.0;
// 预览开合的窗口尺寸动画时长
static const NSTimeInterval BezelPreviewAnimationDuration = 0.16;
static const CGFloat BezelRowHeightComfortable = 51.0;
static const CGFloat BezelRowHeightCompact = 43.0;
static const CGFloat BezelListInset = 10.0;
static const CGFloat BezelGridCardHeight = 240.0;
static const CGFloat BezelGridGap = 12.0;
static const CGFloat BezelGridInset = 20.0;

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
    return density == 1 ? BezelRowHeightCompact : BezelRowHeightComfortable;
}

// 搜索结果窗口高度：顶栏 + 上下内边距 + 完整行高；先封顶行数，避免底部露出半行
// 舒适密度最多 10 行、紧凑最多 11 行；结果很少时用 280 兜底
static CGFloat BezelSearchWindowHeight(NSInteger resultCount, CGFloat rowHeight)
{
    if (resultCount <= 0) {
        return BezelSearchMinHeight;
    }
    CGFloat chrome = BezelHeaderHeight + BezelListVerticalInset * 2.0;
    NSInteger maxRows = (NSInteger)floor((BezelBaseHeight - chrome) / rowHeight);
    maxRows = MAX(1, maxRows);
    NSInteger rows = MIN(resultCount, maxRows);
    return MAX(BezelSearchMinHeight, MIN(BezelBaseHeight, chrome + rows * rowHeight));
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
    NSDateFormatter *formatter = [[[NSDateFormatter alloc] init] autorelease];
    [formatter setLocale:BezelDisplayLocale()];
    [formatter setDateStyle:NSDateFormatterShortStyle];
    [formatter setTimeStyle:NSDateFormatterNoStyle];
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

// 子视图与窗口同文件，先声明窗口的内部方法，避免各自重复实现
@interface BezelWindow () <NSSearchFieldDelegate, NSAnimationDelegate>
- (void)layoutContent;
- (void)rebuildContent;
- (void)rowClickedAtIndex:(NSInteger)index clickCount:(NSInteger)clickCount;
- (void)previewPasteRequested;
- (void)previewFavoriteRequested;
- (void)previewDeleteRequested;
- (void)previewCloseRequested;
- (NSImage *)thumbnailForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize;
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
- (void)deduplicateDocumentSublayers;
- (void)fadeOutScrollIndicator;
- (void)hideScrollIndicatorImmediately;
- (void)clipViewBoundsChanged:(NSNotification *)notification;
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

// 根视图只负责在尺寸变化时回调窗口重新排版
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

- (void)layout
{
    [owner performSelector:@selector(layoutContent)];
    [super layout];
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

@interface BezelRowView : NSView {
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
    NSImageView *sourceIconView;
    NSTextField *contentField;
    NSTextField *subtitleField; // 副行：文本为来源/类型/大小，图片为格式/大小
    NSImageView *thumbnailView;
    NSTextField *timeField;
    NSTextField *starField;
    NSTrackingArea *trackingArea;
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
               clipping:(PastePalClipping *)aClipping;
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

        [self updateWithOwner:aOwner
                        index:anIndex
                      compact:isCompact
               truncationMode:mode
               showSourceIcon:showIcon
                        query:aQuery
                     clipping:aClipping];
    }
    return self;
}

// 行视图会被复用：只更新内容与状态，不再重建子视图。
// 反复创建视图会让 AppKit 的布局/跟踪辅助对象累积在窗口上，内存持续上涨。
- (void)updateWithOwner:(BezelWindow *)aOwner
                  index:(NSInteger)anIndex
                compact:(BOOL)isCompact
         truncationMode:(NSInteger)mode
         showSourceIcon:(BOOL)showIcon
                  query:(NSString *)aQuery
               clipping:(PastePalClipping *)aClipping
{
    owner = aOwner;
    rowIndex = anIndex;
    compact = isCompact;
    truncationMode = mode;
    showSourceIcon = showIcon;

    if (query != aQuery && ![query isEqualToString:aQuery]) {
        NSString *copied = [aQuery copy];
        [query release];
        query = copied;
    }
    if (clipping != aClipping) {
        [aClipping retain];
        [clipping release];
        clipping = aClipping;
    }

    [sequenceField setStringValue:[NSString stringWithFormat:@"%ld", (long)(rowIndex + 1)]];
    [sourceIconView setImage:BezelIconForBundleURL([clipping appBundleURL])];
    [subtitleField setStringValue:BezelSubtitleForClipping(clipping)];
    // 图片行两行信息都靠右；文本行保持左对齐
    [subtitleField setAlignment:([clipping isImage] ? NSRightTextAlignment : NSLeftTextAlignment)];
    [timeField setStringValue:BezelTimeString([clipping timestamp])];
    // 收藏状态直接来自条目属性，不再依赖独立的收藏快照
    [starField setHidden:![clipping isFavorite]];
    if ([clipping isImage]) {
        [thumbnailView setImage:[owner thumbnailForClipping:clipping maxPixelSize:120]];
    } else {
        [thumbnailView setImage:nil];
    }
    [self refreshAppearance];
    [self setNeedsLayout:YES];
}

- (void)dealloc
{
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

- (void)refreshAppearance
{
    // 选中态不再反白或染蓝：主/次文字、来源图标在所有状态下保持同一套颜色
    NSColor *primary = BezelGray(1.0, 0.93, 0.0, 0.88);
    NSColor *secondary = BezelGray(1.0, 0.57, 0.0, 0.50);

    [sequenceField setTextColor:secondary];
    [subtitleField setTextColor:secondary];
    [timeField setTextColor:secondary];

    // 复用池新建行时还没有 clipping，先按空字符串渲染，避免 initWithString:nil
    NSString *display;
    if ([clipping isImage]) {
        // 图片行第一行只显示尺寸，信息区靠右排列
        display = BezelDimensionsStringForClipping(clipping);
    } else {
        display = [clipping bezelDisplayString];
    }
    if (display == nil) {
        display = @"";
    }

    NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
    [paragraph setLineBreakMode:(truncationMode == 0 ? NSLineBreakByTruncatingMiddle : NSLineBreakByTruncatingTail)];
    // 图片行文字在缩略图右侧右对齐；文本行保持左对齐
    [paragraph setAlignment:([clipping isImage] ? NSRightTextAlignment : NSLeftTextAlignment)];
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

    // 主题切换或行复用后重新按当前状态取色
    [self applyHighlightAppearanceAnimated:NO];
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
// 面板刚弹出时由 rebuildContent 走非动画路径，直接显示初始选中行。
- (void)applyHighlightAppearanceAnimated:(BOOL)animated
{
    CALayer *layer = [self layer];
    if (layer == nil) {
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
    CGFloat height = bounds.size.height;
    CGFloat contentX = showSourceIcon ? 76.0 : 38.0;
    CGFloat timeWidth = 80.0;
    CGFloat timeX = bounds.size.width - 10.0 - timeWidth;
    BOOL isImage = [clipping isImage];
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
}

- (void)updateTrackingAreas
{
    [super updateTrackingAreas];
    // 复用行会移动位置，InVisibleRect 让跟踪区域自动跟随当前可见范围
    if (trackingArea != nil) {
        [self removeTrackingArea:trackingArea];
        [trackingArea release];
        trackingArea = nil;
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
    [self setHovered:YES];
}

- (void)mouseExited:(NSEvent *)event
{
    [self setHovered:NO];
}

- (void)setHidden:(BOOL)hidden
{
    if (hidden) {
        // 进入复用池前清掉悬停与过渡，避免下次复用时残留灰色底或旧动画
        [self setHovered:NO];
        [[self layer] removeAnimationForKey:@"bezel.backgroundColor"];
        [[self layer] removeAnimationForKey:@"bezel.borderColor"];
    }
    [super setHidden:hidden];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (void)mouseDown:(NSEvent *)event
{
    [owner rowClickedAtIndex:rowIndex clickCount:[event clickCount]];
}

@end

#pragma mark - 图片网格卡片

@interface BezelGridItemView : NSView {
    BezelWindow *owner;
    PastePalClipping *clipping;
    NSInteger itemIndex;
    BOOL selected;
    NSImageView *imageView;
    NSTextField *timeField;
}
- (id)initWithOwner:(BezelWindow *)aOwner index:(NSInteger)anIndex clipping:(PastePalClipping *)aClipping;
- (void)updateWithOwner:(BezelWindow *)aOwner
                  index:(NSInteger)anIndex
               clipping:(PastePalClipping *)aClipping;
- (void)setSelected:(BOOL)value animated:(BOOL)animated;
- (void)applyHighlightAppearanceAnimated:(BOOL)animated;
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

        // 时间标签叠在图片右上角：带半透明圆角底板，保证纯白/纯黑图片上都清晰可读
        timeField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        [timeField setEditable:NO];
        [timeField setSelectable:NO];
        [timeField setBordered:NO];
        [timeField setDrawsBackground:YES];
        [timeField setWantsLayer:YES];
        [[timeField layer] setCornerRadius:7.0];
        [[timeField layer] setMasksToBounds:YES];
        [timeField setAlignment:NSCenterTextAlignment];
        [timeField setFont:[NSFont systemFontOfSize:9.5]];
        [timeField setTextColor:BezelGray(1.0, 0.92, 0.0, 0.72)];
        [timeField setBackgroundColor:BezelRGB(0.0, 0.0, 0.0, 0.55,
                                               1.0, 1.0, 1.0, 0.82)];
        [self addSubview:timeField];

        [self updateWithOwner:aOwner index:anIndex clipping:aClipping];
    }
    return self;
}

// 网格卡片与行视图一样池化复用，避免切筛选/搜索时反复创建卡片
- (void)updateWithOwner:(BezelWindow *)aOwner
                  index:(NSInteger)anIndex
               clipping:(PastePalClipping *)aClipping
{
    owner = aOwner;
    itemIndex = anIndex;
    if (clipping != aClipping) {
        [aClipping retain];
        [clipping release];
        clipping = aClipping;
    }
    // 复用池新建的卡片还没有 clipping，先留空图
    [imageView setImage:(clipping != nil ? [owner thumbnailForClipping:clipping maxPixelSize:600] : nil)];
    NSString *timeString = BezelTimeString([clipping timestamp]);
    [timeField setStringValue:(timeString != nil ? timeString : @"")];
    // 无时间文本时不显示空底板
    [timeField setHidden:([timeString length] == 0)];
    // 主题切换会重建卡片，这里按当前深浅模式重新取色
    [timeField setTextColor:BezelGray(1.0, 0.92, 0.0, 0.72)];
    [timeField setBackgroundColor:BezelRGB(0.0, 0.0, 0.0, 0.55,
                                           1.0, 1.0, 1.0, 0.82)];
    [self applyHighlightAppearanceAnimated:NO];
    [self setNeedsLayout:YES];
}

- (void)dealloc
{
    [clipping release];
    [imageView release];
    [timeField release];
    [super dealloc];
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
}

- (void)layout
{
    [super layout];
    NSRect bounds = [self bounds];
    [imageView setFrame:NSInsetRect(bounds, 10.0, 10.0)];
    // 右上角留 10pt 边距，84×16 的底板覆盖在图片上层
    [timeField setFrame:NSMakeRect(bounds.size.width - 94.0, bounds.size.height - 26.0, 84.0, 16.0)];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (void)mouseDown:(NSEvent *)event
{
    [owner rowClickedAtIndex:itemIndex clickCount:[event clickCount]];
}

@end

#pragma mark - 空状态

@interface BezelEmptyView : NSView {
    NSString *titleText;
    NSString *subtitleText;
    NSString *scopeText;
}
- (void)updateWithTotalCount:(NSInteger)totalCount
                      filter:(PastePalBezelFilter)filter
                       query:(NSString *)query
                 resultCount:(NSInteger)resultCount;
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
    [super dealloc];
}

- (void)updateWithTotalCount:(NSInteger)aTotalCount
                      filter:(PastePalBezelFilter)aFilter
                       query:(NSString *)aQuery
                 resultCount:(NSInteger)resultCount
{
    NSString *trimmed = [aQuery stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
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
    return NSMakeSize(BezelBaseWidth, BezelBaseHeight);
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

        rowViews = [[NSMutableArray alloc] init];
        rowPool = [[NSMutableArray alloc] init];
        gridPool = [[NSMutableArray alloc] init];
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

        [self applyWindowAppearance];
        [self relayoutAndRebuild];
    }
    return self;
}

- (void)dealloc
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self stopPreviewFrameAnimation];
    [rootView release];
    [effectView release];
    [backgroundView release];
    [brandIconView release];
    [brandLabel release];
    [searchField release];
    [filterControl release];
    [scrollView release];
    [documentView release];
    [emptyView release];
    [scrollIndicator release];
    [previewView release];
    [clippings release];
    [rowViews release];
    [rowPool release];
    [gridPool release];
    [query release];
    [super dealloc];
}

- (void)setBezelDelegate:(id<BezelWindowDelegate>)newDelegate
{
    bezelDelegate = newDelegate;
    [super setDelegate:newDelegate];
}

- (NSImage *)thumbnailForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize
{
    // 复用池新建的空行还没有 clipping
    if (clipping == nil) {
        return nil;
    }
    if (bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(bezelThumbnailForClipping:maxPixelSize:)]) {
        return [bezelDelegate bezelThumbnailForClipping:clipping maxPixelSize:maxPixelSize];
    }
    return nil;
}

#pragma mark - 对外状态

- (void)resetForDisplay
{
    suppressSearchNotifications = YES;
    [searchField setStringValue:@""];
    suppressSearchNotifications = NO;
    [self makeFirstResponder:nil];

    [query release];
    query = [@"" copy];
    filter = PastePalBezelFilterAll;
    selectedIndex = NSNotFound;
    totalCount = 0;
    previewVisible = NO;
    [previewView setHidden:YES];
    [filterControl setSelectedSegment:0];

    [clippings release];
    clippings = [[NSArray alloc] init];

    showingGrid = NO;
    [self applyDesiredWindowSize];
    [self rebuildContent];
    [self layoutContent];
    [[scrollView contentView] scrollToPoint:NSMakePoint(0.0, 0.0)];
    [scrollView reflectScrolledClipView:[scrollView contentView]];
}

- (void)updateWithClippings:(NSArray *)newClippings
              selectedIndex:(NSInteger)newSelectedIndex
                      query:(NSString *)newQuery
                     filter:(PastePalBezelFilter)newFilter
                 totalCount:(NSInteger)newTotalCount
{
    NSString *normalizedQuery = newQuery ? newQuery : @"";
    BOOL queryChanged = ![query isEqualToString:normalizedQuery];
    BOOL filterChanged = (filter != newFilter);
    BOOL gridChanged = (showingGrid != (newFilter == PastePalBezelFilterImages && [normalizedQuery length] == 0));
    BOOL resetScroll = queryChanged || filterChanged || gridChanged || !didLayoutOnce;

    [newClippings retain];
    [clippings release];
    clippings = newClippings;
    totalCount = newTotalCount;
    filter = newFilter;
    showingGrid = (newFilter == PastePalBezelFilterImages && [normalizedQuery length] == 0);

    [query release];
    query = [normalizedQuery copy];

    // 输入过程中 field editor 已有相同文字，避免 setStringValue 打断输入法组合
    if (![[searchField stringValue] isEqualToString:query]) {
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

    [self applyDesiredWindowSize];

    CGFloat savedOffset = NSMinY([[scrollView contentView] bounds]);
    [self rebuildContent];
    if (!resetScroll) {
        NSClipView *clipView = [scrollView contentView];
        CGFloat maxOffset = MAX(0.0, NSHeight([documentView frame]) - NSHeight([clipView bounds]));
        CGFloat offset = MIN(MAX(0.0, savedOffset), maxOffset);
        [clipView scrollToPoint:NSMakePoint(0.0, offset)];
        [scrollView reflectScrolledClipView:clipView];
    } else {
        [[scrollView contentView] scrollToPoint:NSMakePoint(0.0, 0.0)];
        [scrollView reflectScrolledClipView:[scrollView contentView]];
    }
    [self scrollSelectedIntoView];
    didLayoutOnce = YES;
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
    for (NSInteger i = 0; i < (NSInteger)[rowViews count]; i++) {
        id row = [rowViews objectAtIndex:i];
        [row setSelected:(selectedIndex != NSNotFound && i == selectedIndex) animated:animated];
    }
    CGFloat offsetBefore = NSMinY([[scrollView contentView] bounds]);
    [self scrollSelectedIntoView];
    CGFloat offsetAfter = NSMinY([[scrollView contentView] bounds]);
    // 只有 list 真的发生滚动时才浮现指示条，视口内移动选中不打扰
    if (fabs(offsetAfter - offsetBefore) > 0.5) {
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
    if ([clippings count] == 0) {
        return 0;
    }
    CGFloat offset = NSMinY([[scrollView contentView] bounds]);
    NSInteger first = 0;
    if (showingGrid) {
        CGFloat cardHeight = [self gridCardHeight];
        CGFloat stride = cardHeight + BezelGridGap;
        NSInteger row = (NSInteger)floor(MAX(0.0, offset - 12.0) / stride);
        first = row * 2;
    } else {
        CGFloat rowHeight = BezelRowHeight();
        first = (NSInteger)floor(MAX(0.0, offset - BezelListVerticalInset) / rowHeight);
    }
    if (first < 0) {
        first = 0;
    }
    if (first >= (NSInteger)[clippings count]) {
        first = (NSInteger)[clippings count] - 1;
    }
    return first;
}

- (void)scrollToFirstVisibleIndex:(NSInteger)index
{
    if ([clippings count] == 0) {
        return;
    }
    if (index < 0) {
        index = 0;
    }
    if (index >= (NSInteger)[clippings count]) {
        index = (NSInteger)[clippings count] - 1;
    }

    CGFloat offset = 0.0;
    if (showingGrid) {
        NSInteger row = index / 2;
        offset = 12.0 + row * ([self gridCardHeight] + BezelGridGap);
    } else {
        offset = BezelListVerticalInset + index * BezelRowHeight();
    }
    NSClipView *clipView = [scrollView contentView];
    CGFloat maxOffset = MAX(0.0, NSHeight([documentView frame]) - NSHeight([clipView bounds]));
    offset = MIN(MAX(0.0, offset), maxOffset);
    [clipView scrollToPoint:NSMakePoint(0.0, offset)];
    [scrollView reflectScrolledClipView:clipView];
}

- (NSInteger)pageStep
{
    if (showingGrid) {
        CGFloat cardHeight = [self gridCardHeight];
        NSInteger rows = (NSInteger)floor(MAX(0.0, [self listViewportHeight] - 24.0) / (cardHeight + BezelGridGap));
        rows = MAX(1, rows);
        return rows * 2;
    }
    CGFloat rowHeight = BezelRowHeight();
    NSInteger rows = (NSInteger)floor(MAX(0.0, [self listViewportHeight] - 16.0) / rowHeight);
    return MAX(1, rows);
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
    return BezelGridCardHeight;
}

- (CGFloat)mainWidth
{
    CGFloat width = NSWidth([rootView bounds]);
    if (previewVisible || previewClosing) {
        // 展开/收起全过程都按右侧预留 300 计算，列表宽度恒为 760
        return MAX(BezelBaseWidth, width - BezelPreviewWidth);
    }
    return MIN(width, BezelBaseWidth);
}

- (NSSize)desiredWindowSize
{
    CGFloat width = BezelBaseWidth;
    if (previewVisible) {
        width += BezelPreviewWidth;
    }
    CGFloat height = BezelBaseHeight;
    if (!previewVisible && [query length] > 0) {
        height = BezelSearchWindowHeight((NSInteger)[clippings count], BezelRowHeight());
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
    [self setFrame:targetFrame display:YES];
    if (!previewVisible) {
        [previewView setHidden:YES];
        [previewView updateWithImage:nil text:nil details:nil title:nil favorite:NO];
    }
    [self rebuildContent];
    [self layoutContent];
    [self scrollSelectedIntoView];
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
    [self relayoutAndRebuild];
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
    previewVisible = YES;
    previewClosing = NO;
    [previewView updateWithImage:image text:text details:details title:title favorite:favorite];
    [previewView setHidden:NO];
    // 预览固定在 x=760；窗口仍为 760 宽时完全在裁切区外，随宽度增加逐步揭示
    [self layoutContent];
    if (wasVisible) {
        // 预览已展开时只换内容，不重启尺寸动画
        return;
    }
    [self applyDesiredWindowSizeAnimated:YES];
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
    previewVisible = NO;
    // 收起动画期间列表仍按 760 布局，预览保持可见并被窗口右缘裁掉
    previewClosing = animated && !BezelReduceMotion();
    [self applyDesiredWindowSizeAnimated:animated];
}

- (void)reloadPreferences
{
    // 行密度变化会影响搜索态高度，先按最新行高重算窗口
    [self applyDesiredWindowSize];
    [self rebuildContent];
    [self layoutContent];
    [self scrollSelectedIntoView];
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
    CGFloat contentHeight = MAX(0.0, NSHeight([rootView bounds]) - BezelHeaderHeight);
    CGFloat trackHeight = MAX(0.0, contentHeight - 12.0);
    CGFloat thumbHeight = MAX(24.0, trackHeight * viewport / documentHeight);
    thumbHeight = MIN(thumbHeight, trackHeight);
    CGFloat offset = NSMinY([clipView bounds]);
    CGFloat progress = (documentHeight > viewport) ? offset / (documentHeight - viewport) : 0.0;
    progress = MAX(0.0, MIN(1.0, progress));
    CGFloat y = 6.0 + (trackHeight - thumbHeight) * (1.0 - progress);
    [scrollIndicator setFrame:NSMakeRect([self mainWidth] - 6.0, y, 3.0, thumbHeight)];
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
    // 偏移变化只同步指示条位置；是否浮现由滚动操作触发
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
    // 行、网格与空状态的颜色都在重建时按当前主题重新取色
    [self rebuildContent];
    [self layoutContent];
    applyingAppearance = NO;
}

- (void)appearanceDidChange
{
    // init 尚未创建列表时忽略：setContentView 加入窗口会先触发一次外观回调
    if (rowViews == nil) {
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

- (void)relayoutAndRebuild
{
    [rootView setNeedsLayout:YES];
    [self layoutContent];
}

- (void)layoutContent
{
    NSRect bounds = [rootView bounds];
    CGFloat height = bounds.size.height;
    CGFloat mainWidth = [self mainWidth];

    [effectView setFrame:bounds];
    [backgroundView setFrame:bounds];

    CGFloat headerBottom = height - BezelHeaderHeight;
    [brandIconView setFrame:NSMakeRect(20.0, headerBottom + 23.0, 26.0, 26.0)];
    [brandLabel setFrame:NSMakeRect(54.0, headerBottom + 27.0, 78.0, 18.0)];

    CGFloat filterTotalWidth = 260.0;
    CGFloat filterX = mainWidth - 20.0 - filterTotalWidth;
    CGFloat searchX = 132.0;
    CGFloat searchWidth = MAX(120.0, filterX - searchX - 14.0);
    [searchField setFrame:NSMakeRect(searchX, headerBottom + 20.0, searchWidth, 32.0)];
    [filterControl setFrame:NSMakeRect(filterX, headerBottom + 21.0, filterTotalWidth, 30.0)];
    CGFloat segmentWidths[5] = { 44.0, 42.0, 50.0, 42.0, 82.0 };
    for (NSInteger i = 0; i < 5; i++) {
        [filterControl setWidth:segmentWidths[i] forSegment:i];
    }

    // 没有底栏，列表与空状态一直铺到窗口底部
    CGFloat contentHeight = height - BezelHeaderHeight;
    [scrollView setFrame:NSMakeRect(0.0, 0.0, mainWidth, contentHeight)];
    [emptyView setFrame:NSMakeRect(0.0, 0.0, mainWidth, contentHeight)];

    [previewView setFrame:NSMakeRect(mainWidth, 0.0, BezelPreviewWidth, height)];
    [previewView setHidden:!(previewVisible || previewClosing)];
    [self updateScrollIndicator];
}

#pragma mark - 内容构建

- (void)rebuildContent
{
    NSInteger count = (NSInteger)[clippings count];
    [emptyView updateWithTotalCount:totalCount filter:filter query:query resultCount:count];

    // 列表与网格使用不同视图类型：切换时先把类型不匹配的视图移入各自池
    BOOL wantsGrid = showingGrid;
    NSInteger i = 0;
    while (i < (NSInteger)[rowViews count]) {
        NSView *view = [[rowViews objectAtIndex:i] retain];
        BOOL isGrid = [view isKindOfClass:[BezelGridItemView class]];
        if (isGrid == wantsGrid) {
            i++;
            [view release];
            continue;
        }
        [rowViews removeObjectAtIndex:i];
        [view setHidden:YES];
        [view setFrame:NSZeroRect];
        [(isGrid ? gridPool : rowPool) addObject:view];
        [view release];
    }

    // 行视图复用：池中的行仍挂在 documentView 上并隐藏，避免反复 add/remove 后
    // AppKit 的布局与跟踪辅助对象继续持有已移除的视图，导致内存随重建次数上涨
    while ((NSInteger)[rowViews count] < count) {
        NSView *view = wantsGrid ? [gridPool lastObject] : [rowPool lastObject];
        if (view != nil) {
            [view retain];
            [(wantsGrid ? gridPool : rowPool) removeLastObject];
            [view setHidden:NO];
            [view release];
        } else if (wantsGrid) {
            view = [[BezelGridItemView alloc] initWithOwner:self
                                                      index:(NSInteger)[rowViews count]
                                                   clipping:nil];
        } else {
            view = [[BezelRowView alloc] initWithOwner:self
                                                 index:(NSInteger)[rowViews count]
                                               compact:NO
                                        truncationMode:0
                                        showSourceIcon:YES
                                                 query:@""
                                              clipping:nil];
        }
        [documentView addSubview:view];
        [rowViews addObject:view];
        [view release];
    }
    while ((NSInteger)[rowViews count] > count) {
        NSView *view = [[rowViews lastObject] retain];
        BOOL isGrid = [view isKindOfClass:[BezelGridItemView class]];
        [view setHidden:YES];
        [view setFrame:NSZeroRect];
        [rowViews removeLastObject];
        [(isGrid ? gridPool : rowPool) addObject:view];
        [view release];
    }

    if (count == 0) {
        [scrollView setHidden:YES];
        [emptyView setHidden:NO];
        [documentView setFrame:NSMakeRect(0.0, 0.0, [self mainWidth], 0.0)];
        [self updateScrollIndicator];
        [self deduplicateDocumentSublayers];
        return;
    }

    [scrollView setHidden:NO];
    [emptyView setHidden:YES];

    CGFloat mainWidth = [self mainWidth];
    CGFloat documentHeight = 0.0;
    if (wantsGrid) {
        CGFloat cardWidth = MAX(120.0, (mainWidth - BezelGridInset * 2.0 - BezelGridGap) / 2.0);
        CGFloat cardHeight = [self gridCardHeight];
        for (i = 0; i < count; i++) {
            NSInteger gridRow = i / 2;
            NSInteger column = i % 2;
            CGFloat x = BezelGridInset + column * (cardWidth + BezelGridGap);
            CGFloat y = 12.0 + gridRow * (cardHeight + BezelGridGap);
            BezelGridItemView *item = (BezelGridItemView *)[rowViews objectAtIndex:i];
            [item updateWithOwner:self index:i clipping:[clippings objectAtIndex:i]];
            [item setFrame:NSMakeRect(x, y, cardWidth, cardHeight)];
            [item setSelected:(i == selectedIndex) animated:NO];
        }
        NSInteger gridRows = (count + 1) / 2;
        documentHeight = 12.0 + gridRows * cardHeight + MAX(0, gridRows - 1) * BezelGridGap + 12.0;
    } else {
        CGFloat rowHeight = BezelRowHeight();
        BOOL compact = (rowHeight == BezelRowHeightCompact);
        NSInteger truncationMode = BezelTruncationMode();
        BOOL showIcon = BezelShowSourceIcon();
        CGFloat y = BezelListVerticalInset;
        for (i = 0; i < count; i++) {
            PastePalClipping *clipping = [clippings objectAtIndex:i];
            BezelRowView *row = (BezelRowView *)[rowViews objectAtIndex:i];
            [row updateWithOwner:self
                           index:i
                         compact:compact
                  truncationMode:truncationMode
                  showSourceIcon:showIcon
                           query:query
                        clipping:clipping];
            [row setFrame:NSMakeRect(BezelListInset, y, MAX(100.0, mainWidth - BezelListInset * 2.0), rowHeight)];
            [row setSelected:(i == selectedIndex) animated:NO];
            y += rowHeight;
        }
        documentHeight = y + BezelListVerticalInset;
    }

    CGFloat viewportHeight = [self listViewportHeight];
    if (documentHeight < viewportHeight) {
        documentHeight = viewportHeight;
    }
    [documentView setFrame:NSMakeRect(0.0, 0.0, mainWidth, documentHeight)];
    [self updateScrollIndicator];
    [self deduplicateDocumentSublayers];
}

// AppKit（macOS 15 等版本）在行视图从隐藏切换回可见时，可能把同一个
// NSViewBackingLayer 重复插入 documentView 的 sublayers 数组。同一图层被
// Core Animation 合成多次后，文字 alpha 与选中背景 alpha 会逐层叠加：部分
// 行文字变纯黑或发白、选中行显示成早期的高饱和亮蓝。行池复用与筛选/搜索
// 结果变化都会触发 setHidden 切换，因此每次重建后按原顺序清理重复直接子层；
// 没有重复时不做任何提交，避免无谓的图层树改动。
- (void)deduplicateDocumentSublayers
{
    CALayer *hostLayer = [documentView layer];
    NSArray *sublayers = [hostLayer sublayers];
    if ([sublayers count] < 2) {
        return;
    }

    NSMutableArray *uniqueLayers = [NSMutableArray arrayWithCapacity:[sublayers count]];
    for (CALayer *sublayer in sublayers) {
        // 用指针身份比较：CALayer 的 isEqual: 语义并不保证表示同一对象
        if ([uniqueLayers indexOfObjectIdenticalTo:sublayer] == NSNotFound) {
            [uniqueLayers addObject:sublayer];
        }
    }
    if ([uniqueLayers count] == [sublayers count]) {
        return;
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [hostLayer setSublayers:uniqueLayers];
    [CATransaction commit];
}

- (NSRect)frameForIndex:(NSInteger)index
{
    if (index < 0 || index >= (NSInteger)[rowViews count]) {
        return NSZeroRect;
    }
    return [[rowViews objectAtIndex:index] frame];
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
    [documentView scrollRectToVisible:NSMakeRect(frame.origin.x, frame.origin.y - 4.0,
                                                 frame.size.width, frame.size.height + 8.0)];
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

- (void)controlTextDidChange:(NSNotification *)notification
{
    if (suppressSearchNotifications || [notification object] != searchField) {
        return;
    }
    if (bezelDelegate != nil && [bezelDelegate respondsToSelector:@selector(bezelQueryDidChange:)]) {
        [bezelDelegate bezelQueryDidChange:[searchField stringValue]];
    }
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
