//
//  AppController.m
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

// AppController owns and interacts with the PastePalOperator, providing a user
// interface and platform-specific mechanisms.

#import "AppController.h"
#import "SGHotKey.h"
#import "SGHotKeyCenter.h"
#import "SRRecorderCell.h"
#import "UKLoginItemRegistry.h"
#import "NSWindow+TrueCenter.h"
#import "NSWindow+ULIZoomEffect.h"
#import "PastePalImageStore.h"
#import "PastePalClipping.h"
#import "PastePalClipping+Bezel.h"
#import "PastePalBezelModel.h"
#import "PastePalBezelFocusState.h"
#import "UKPrefsPanel.h"
#import <ApplicationServices/ApplicationServices.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreServices/CoreServices.h>
#import <ServiceManagement/ServiceManagement.h>
#import <Carbon/Carbon.h>

// 新界面文案以英文为默认值，中文等本地化由 Localizable.strings 提供
static NSString *PastePalLocalized(NSString *key, NSString *fallback)
{
    return NSLocalizedStringWithDefaultValue(key, nil, [NSBundle mainBundle], fallback, @"");
}

// 文本预览只排版前 2 万字符，足够填满预览区并限制超长剪贴内容的排版成本
static const NSUInteger BezelPreviewTextMaxLength = 20000;

// 当前界面语言对应的 locale，用于日期等与 App 语言一致的格式化
static NSLocale *PastePalDisplayLocale(void)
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

@interface AppController ()
-(void)buildImageHistoryPreferenceRow;
-(void)buildLanguagePreferenceRow;
-(void)buildBezelPreferenceRowsBelowY:(CGFloat)topY;
-(void)buildSearchHotkeyPreferenceRow;
-(int)checkRememberNumPref:(int)newRemember;
-(IBAction)setImageHistoryMaxBytes:(id)sender;
-(void)addClippingToPasteboard:(PastePalClipping *)clipping;
-(void)addImageToPasteboard:(PastePalClipping *)clipping;

// 浮窗数据编排
-(NSArray *)currentStoreClippings;
-(void)refreshBezelFromModel;
-(void)refreshBezelFromModelWithFirstVisibleIndex:(NSInteger)firstVisibleIndex;
-(void)syncStackPositionWithSelection;
-(NSString *)bezelIdentityForClipping:(PastePalClipping *)clipping;
-(void)rememberCurrentBezelSelection;
-(BOOL)selectBezelClippingWithIdentity:(NSString *)identity;
-(BOOL)restoreBezelSelectionForFilter:(PastePalBezelFilter)filter;
-(void)switchBezelFilterBy:(NSInteger)delta;
-(void)moveSelectionVerticallyByDirection:(NSInteger)direction wrap:(BOOL)wrap;
-(void)moveSelectionByPages:(NSInteger)pages;
-(void)pasteSelectedClipping;
-(void)pasteVisibleSlot:(NSInteger)slot;
-(void)deleteSelectedClipping;
-(void)favoriteSelectedClipping;
-(void)cancelBezelSearchOrClose;
-(void)beginBezelSearch;
-(BOOL)isSearchHotkeyEvent:(NSEvent *)theEvent;

// 预览
-(void)togglePreviewForSelected;
-(void)refreshPreviewAfterSelection;
-(BOOL)presentPreviewForClipping:(PastePalClipping *)clipping;
-(NSString *)previewTextForClipping:(PastePalClipping *)clipping;
-(NSString *)previewTitleForClipping:(PastePalClipping *)clipping;
-(NSArray *)imageMetadataPartsForClipping:(PastePalClipping *)clipping;
-(NSArray *)previewDetailsForClipping:(PastePalClipping *)clipping;
-(NSString *)formatNameForUTI:(NSString *)uti;

// 「浮窗」偏好页
-(IBAction)setBezelTruncationMode:(id)sender;
-(IBAction)setBezelRowDensity:(id)sender;
-(IBAction)toggleBezelSourceIcon:(id)sender;
-(IBAction)toggleBezelAutoScroll:(id)sender;
-(IBAction)resetBezelPreferences:(id)sender;
-(void)applyBezelPreferenceControls;

// 语言切换
-(IBAction)setPreferredLanguage:(id)sender;
-(void)relaunchApplication;
@end

// 在视图树中递归查找指定类型的子视图，用于在不改 XIB 的情况下注入图片设置
static NSView *PastePalFindSubviewOfClass(NSView *view, Class cls)
{
    for (NSView *subview in [view subviews]) {
        if ([subview isKindOfClass:cls]) {
            return subview;
        }
        NSView *found = PastePalFindSubviewOfClass(subview, cls);
        if (found) {
            return found;
        }
    }
    return nil;
}

@implementation AppController

/// Determines, through a hack of sorts, if the app is running sandboxed. The SANDBOXING define has no direct connection to being sandboxed, but this method identifies the state by looking for a directory which will have at least eight path components if sandboxed and is quite unlikely to have that many if not sandboxed. Of course, if this doesn't work for your unique case, just do a custom build with this method returning NO.
+ (BOOL)isAppSandboxed {
	// Get the Desktop directory:
	NSArray *paths = NSSearchPathForDirectoriesInDomains
	(NSDesktopDirectory, NSUserDomainMask, YES);
	NSString *desktopDirectory = [paths objectAtIndex:0];
	return ((NSArray*)[desktopDirectory componentsSeparatedByString:@"/"]).count >= 8;
}

- (id)init
{
	[[NSUserDefaults standardUserDefaults] registerDefaults:[NSDictionary dictionaryWithObjectsAndKeys:
		[NSDictionary dictionaryWithObjects:[NSArray arrayWithObjects:[NSNumber numberWithInt:9],[NSNumber numberWithLong:1179648],nil] forKeys:[NSArray arrayWithObjects:@"keyCode",@"modifierFlags",nil]],
		@"ShortcutRecorder mainHotkey",
		[NSNumber numberWithInt:10],
		@"displayNum",
		[NSNumber numberWithInt:40],
		@"displayLen",
		[NSNumber numberWithInt:0],
		@"menuIcon",
		// 浮窗外观：0 跟随系统、1 浅色、2 深色
		[NSNumber numberWithInt:0],
		@"bezelAppearance",
		[NSNumber numberWithFloat:.25],
		@"bezelAlpha",
		// 固定浮窗默认开启：新用户开箱即用，已有显式关闭的用户保持原设置
		[NSNumber numberWithBool:YES],
		@"stickyBezel",
		[NSNumber numberWithBool:NO],
		@"wraparoundBezel",
		[NSNumber numberWithBool:NO],// No by default
		@"loadOnStartup",
		[NSNumber numberWithBool:YES], 
		@"menuSelectionPastes",
        // PastePal new options
        [NSNumber numberWithFloat:500.0],
        @"bezelWidth",
        [NSNumber numberWithFloat:320.0],
        @"bezelHeight",
        [NSNumber numberWithBool:NO],
        @"popUpAnimation",
        [NSNumber numberWithBool:YES],
        @"displayClippingSource",
        [NSNumber numberWithBool:NO],
        @"saveForgottenClippings",
#ifdef SANDBOXING
        [NSNumber numberWithBool:NO],
#else
        [NSNumber numberWithBool:YES],
#endif
        @"saveForgottenFavorites",
        [NSNumber numberWithBool:NO],
        @"suppressAccessibilityAlert",
        // 多行浮窗显示偏好
        [NSNumber numberWithInt:1],
        @"bezelTruncationMode",      // 0 中间截断，1 尾部截断
        [NSNumber numberWithInt:0],
        @"bezelRowDensity",          // 0 舒适，1 紧凑
        [NSNumber numberWithBool:YES],
        @"bezelShowSourceIcon",
        [NSNumber numberWithBool:YES],
        @"bezelAutoScrollSelection",
        [NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithInt:44], @"keyCode",   // US 布局的 / 键
            [NSNumber numberWithInt:0], @"modifierFlags",
            nil],
        @"ShortcutRecorder searchHotkey",
        @"system",
        @"preferredLanguage",
        nil]];

	// 菜单刷新队列使用唯一的 C 字符串标识，避免误用 Objective-C 字面量
	menuQueue = dispatch_queue_create("io.github.aisamxu.PastePal.menuUpdateQueue", DISPATCH_QUEUE_SERIAL);

    // 浮窗各筛选的选中记忆只在本次运行内保留，与旧版的 stack position 行为一致
    bezelSelectionMemory = [[NSMutableDictionary alloc] init];

	return [super init];
}

- (void)showAccessibilityAlert {
    BOOL suppressAlert = [[NSUserDefaults standardUserDefaults] boolForKey:@"suppressAccessibilityAlert"];
    NSDictionary* options = @{(id) (kAXTrustedCheckOptionPrompt): @NO};
    if (!suppressAlert && AXIsProcessTrustedWithOptions != NULL && !AXIsProcessTrustedWithOptions((CFDictionaryRef) (options))) {
        NSAlert *alert = [NSAlert alertWithMessageText:@"PastePal"
                                        defaultButton:PastePalLocalized(@"common.ok", @"OK")
                                      alternateButton:nil
                                          otherButton:nil
                            informativeTextWithFormat:@"%@", PastePalLocalized(@"alert.accessibility.message", @"For correct functioning of the app please tick PastePal in Accessibility apps list")];
        alert.showsSuppressionButton = YES;
        [alert runModal];
        if (alert.suppressionButton.state == NSOnState) {
            [[NSUserDefaults standardUserDefaults] setValue:[NSNumber numberWithBool:YES]
                                                     forKey:@"suppressAccessibilityAlert"];
        }
        NSString *urlString = @"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility";
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:urlString]];
    }
}


- (void)awakeFromNib
{
	[self buildAppearancesPreferencePanel];
	// 搜索快捷键属于「快捷键」页；在回填 keyCombo 之前创建 recorder
	[self buildSearchHotkeyPreferenceRow];

	// We no longer get autosave from ShortcutRecorder, so let's set the recorder by hand
	if ( [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"ShortcutRecorder mainHotkey"] ) {
		[mainRecorder setKeyCombo:SRMakeKeyCombo([[[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"ShortcutRecorder mainHotkey"] objectForKey:@"keyCode"] intValue],
												 [[[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"ShortcutRecorder mainHotkey"] objectForKey:@"modifierFlags"] intValue] )
		];
	};

	// 搜索快捷键默认 /；允许无修饰键录制，才能录到单个字符
	if ( searchRecorder != nil ) {
		NSDictionary *searchCombo = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"ShortcutRecorder searchHotkey"];
		if ( searchCombo != nil ) {
			[searchRecorder setKeyCombo:SRMakeKeyCombo([[searchCombo objectForKey:@"keyCode"] intValue],
													   [[searchCombo objectForKey:@"modifierFlags"] intValue])];
		}
		[searchRecorder setDelegate:self];
		[searchRecorder setAllowsKeyOnly:YES escapeKeysRecord:NO];
	}

	bezelFocusState = [[PastePalBezelFocusState alloc] initWithSticky:[[NSUserDefaults standardUserDefaults] boolForKey:@"stickyBezel"]];

	// Initialize the PastePalOperator
	pastePalOperator = [[PastePalOperator alloc] init];
	pastePalOperator.delegate = self;
	[pastePalOperator setClippingsStoreDelegate:self];
	[pastePalOperator awakeFromNibDisplaying:[[NSUserDefaults standardUserDefaults] integerForKey:@"displayNum"]
						 withDisplayLength:[[NSUserDefaults standardUserDefaults] integerForKey:@"displayLen"]
						  withSaveSelector:@selector(savePreferencesOnDict:)
								 forTarget:self];

	// Operator 已注册图片容量默认值，此时再注入 General 面板的容量输入行与语言选择
	[self buildImageHistoryPreferenceRow];
	[self buildLanguagePreferenceRow];

	// Set up the bezel window
	[self setupBezel:nil];

	// Set up the bezel date formatter
	dateFormat = [[NSDateFormatter alloc] init];
	[dateFormat setLocale:PastePalDisplayLocale()];
	[dateFormat setDateFormat:PastePalLocalized(@"bezel.dateFormat", @"EEEE, MMMM dd 'at' h:mm a")];

	// Create our pasteboard interface
    jcPasteboard = [NSPasteboard generalPasteboard];
    [jcPasteboard declareTypes:[NSArray arrayWithObject:NSStringPboardType] owner:nil];
    pbCount = [[NSNumber numberWithInt:[jcPasteboard changeCount]] retain];

	// Build the statusbar menu
    statusItem = [[[NSStatusBar systemStatusBar]
            statusItemWithLength:NSVariableStatusItemLength] retain];
    [statusItem setHighlightMode:YES];
    [self switchMenuIconTo: [[NSUserDefaults standardUserDefaults] integerForKey:@"menuIcon"]];
	[statusItem setMenu:jcMenu];
    [jcMenu setDelegate:self];
    jcMenuBaseItemsCount = [[[[jcMenu itemArray] reverseObjectEnumerator] allObjects] count];
    [statusItem setEnabled:YES];

    // If our preferences indicate that we are saving, we may have loaded the dictionary from the
    // saved plist and should update the menu.
	if ( [[NSUserDefaults standardUserDefaults] integerForKey:@"savePreference"] >= 1 ) {
        [self updateMenu];
	}

	// Build our listener timer
	NSDate *oneSecondFromNow = [NSDate dateWithTimeIntervalSinceNow:1.0];
	pollPBTimer = [[NSTimer alloc] initWithFireDate:oneSecondFromNow
										   interval:(1.0)
											 target:self
										   selector:@selector(pollPB:)
										   userInfo:nil
											repeats:YES];
	// Assign it to NSRunLoopCommonModes so that it will still poll while the menu is open.  Using a simple NSTimer scheduledTimerWithTimeInterval: would result in polling that stops while the menu is active.  In the past this was okay but with Universal Clipboard a new clipping an arrive while the user has the menu open.
	[[NSRunLoop currentRunLoop] addTimer:pollPBTimer forMode:NSRunLoopCommonModes];

    // Finish up
	srTransformer = [[[SRKeyCodeTransformer alloc] init] retain];
    pbBlockCount = [[NSNumber numberWithInt:0] retain];
    [pollPBTimer fire];
    
    
    // The load-on-startup check can be really slow, so this will be dispatched out so our thread isn't blocked.
    dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_async(queue, ^{
        // FIXME: Should ask Gennadii if the "#ifdef SANDBOXING" should be removed and replaced with "if ([AppController isAppSandboxed])"
#ifdef SANDBOXING
        NSPredicate *predicate = [NSPredicate predicateWithFormat:@"bundleIdentifier == %@", kPastePalHelperId];
        NSArray *helperApp = [[[NSWorkspace sharedWorkspace] runningApplications] filteredArrayUsingPredicate:predicate];
        BOOL helperLaunched = ([helperApp count] != 0);
        [[NSUserDefaults standardUserDefaults] setValue:[NSNumber numberWithBool:helperLaunched]
                                                            forKey:@"loadOnStartup"];
#else

        // This can take five seconds, perhaps more, so do it in the background instead of holding up opening of the preference panel.
        int checkLoginRegistry = [UKLoginItemRegistry indexForLoginItemWithPath:[[NSBundle mainBundle] bundlePath]];
        if ( checkLoginRegistry >= 1 ) {
            [[NSUserDefaults standardUserDefaults] setValue:[NSNumber numberWithBool:YES]
                                                     forKey:@"loadOnStartup"];
        } else {
            [[NSUserDefaults standardUserDefaults] setValue:[NSNumber numberWithBool:NO]
                                                     forKey:@"loadOnStartup"];
        }
#endif
    });

    [NSApp activateIgnoringOtherApps: YES];
    
    // Check if the app has Accessibility permission
    [self showAccessibilityAlert];
}

-(void)savePreferencesOnDict:(NSMutableDictionary *)saveDict
{
	[saveDict setObject:[NSNumber numberWithInt:[[NSUserDefaults standardUserDefaults] integerForKey:@"displayLen"]]
				 forKey:@"displayLen"];
	[saveDict setObject:[NSNumber numberWithInt:[[NSUserDefaults standardUserDefaults] integerForKey:@"displayNum"]]
				 forKey:@"displayNum"];
}

-(void)menuWillOpen:(NSMenu *)menu
{
    NSEvent *event = [NSApp currentEvent];
    if([event modifierFlags] & NSAlternateKeyMask) {
        [menu cancelTracking];
        bool disableStore = [self toggleMenuIconDisabled];
        if (!disableStore)
        {
            // Update the pbCount so we don't enable and have it immediately copy the thing the user was trying to avoid.
            // Code copied from pollPB, which is disabled at this point, so the "should be okay" should still be okay.
            
            // Reload pbCount with the current changeCount
            // Probably poor coding technique, but pollPB should be the only thing messing with pbCount, so it should be okay
            [pbCount release];
            pbCount = [[NSNumber numberWithInt:[jcPasteboard changeCount]] retain];
        }
        [pastePalOperator setDisableStoreTo:disableStore];
    }
    else
    {
        // We need to do a little trick to get the search box functional.  Figure out what is currently active.
        NSRunningApplication *currApp = nil;
        for (currApp in [[NSWorkspace sharedWorkspace] runningApplications])
            if ([currApp isActive])
            {
                break;
            }

        // 改为比较 bundle id，避免应用改名或本地化后误判当前应用是否为自己
        BOOL isPastePalActive = [[currApp bundleIdentifier] isEqualToString:[[NSBundle mainBundle] bundleIdentifier]];
        if ( !isPastePalActive )
        {
            // We haven't activated PastePal yet.
            currentRunningApplication = [currApp retain]; // Remember what app we came from.
            [menu cancelTracking]; // Prevent the menu from displaying, since activateIgnoringOtherApps would close it anyway.
            [NSApp activateIgnoringOtherApps: YES]; // Required to make the search field firstResponder any good.
            [self performSelector:@selector(showMenuAfterActivation) withObject:nil afterDelay:0.2 inModes:[NSArray arrayWithObject:NSRunLoopCommonModes]]; // Because we really do want the menu open.
        }
        else
        {
            // PastePal is now active, so set the first responder once the menu opens.
            [self performSelector:@selector(activateSearchBox) withObject:nil afterDelay:0.2 inModes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
        }
    }
}

-(void)menuDidClose:(NSMenu *)menu
{
    // The method the menu triggers may clear currentRunningApplication, but that method won't be called until after the menu has closed.  Queue a call to the reactivate method that will come up after the method resulting from the menu.
    [self performSelector:@selector(reactivateCurrentRunningApplication) withObject:nil afterDelay:0.0 inModes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
}

-(void)reactivateCurrentRunningApplication
{
    // Return focus to application that the menu search box stole from.
    if ( nil != currentRunningApplication )
    {
        // But only if the bezel hasn't opened since the menu closed.  This happens if the bezel hotkey is pressed while the menu is open.  The bezel won't display until the menu closes, but will then display.
        if (!isBezelDisplayed)
            [currentRunningApplication activateWithOptions: NSApplicationActivateIgnoringOtherApps];
        // Paste from the bezel in this scenario works fine, so release and forget this resource in both cases.
        [currentRunningApplication release];
        currentRunningApplication = nil;
    }
}

-(bool)toggleMenuIconDisabled
{
    // Toggles the "disabled" look of the menu icon.  Returns if the icon looks disabled or not, allowing the caller to decide if anything is actually being disabled or if they just wanted the icon to be a status display.
    if (nil == statusItemText)
    {
        statusItemText = [statusItem title];
        statusItemImage = [statusItem image];
        [statusItem setTitle: @""];
        // 置灰态同样使用单色模板，避免出现彩色像素。
        // Xcode 会把同名的 .png 与 @2x.png 合并为 .tiff，必须按不带扩展名的资源名加载
        NSImage *disabledIcon = [NSImage imageNamed:@"PastePalMenuDisabledTemplate"];
        if ( disabledIcon == nil )
            disabledIcon = [NSImage imageNamed:NSImageNameActionTemplate];
        [disabledIcon setTemplate:YES];
        [statusItem setImage: disabledIcon];
        return true;
    }
    else
    {
        [statusItem setTitle: statusItemText];
        [statusItem setImage: statusItemImage];
        statusItemText = nil;
        statusItemImage = nil;
    }
    return false;
}

- (void)showMenuAfterActivation
{
    [statusItem popUpStatusItemMenu:jcMenu];
}

- (void)activateSearchBox
{
    menuFirstResponder = [[searchBox window] firstResponder]; // So we can return control to normal menu function if the user presses an arrow key.
    [[searchBox window] makeFirstResponder:searchBox]; // So the search box works.
}

-(IBAction) activateAndOrderFrontStandardAboutPanel:(id)sender
{
    [currentRunningApplication release];
    currentRunningApplication = nil; // So it doesn't get pulled foreground atop the about panel.
    [[NSApplication sharedApplication] activateIgnoringOtherApps:YES];
    [[NSApplication sharedApplication] orderFrontStandardAboutPanel:sender];
}

-(IBAction) setBezelAlpha:(id)sender
{
	// In a masterpiece of poorly-considered design--because I want to eventually
	// allow users to select from a variety of bezels--I've decided to create the
	// bezel programatically, meaning that I have to go through AppController as
	// a cutout to allow the user interface to interact w/the bezel.
	[bezel setAlpha:[sender floatValue]];
}

-(IBAction) setBezelAppearance:(id)sender
{
	// 0 跟随系统、1 浅色、2 深色；直接用 sender 的值，避免依赖绑定写入顺序
	[[NSUserDefaults standardUserDefaults] setInteger:[sender indexOfSelectedItem]
	                                          forKey:@"bezelAppearance"];
	[bezel applyAppearanceFromPreferences];
}

-(IBAction) setupBezel:(id)sender
{
    // 新浮窗尺寸由内容状态决定（列表/搜索/空结果/预览），这里给固定初始尺寸
    NSSize defaultSize = [BezelWindow defaultWindowSize];
    NSRect windowFrame = NSMakeRect(0, 0, defaultSize.width, defaultSize.height);
    bezel = [[BezelWindow alloc] initWithContentRect:windowFrame];

    [bezel trueCenter];
    [bezel setBezelDelegate:self];
}

-(IBAction) switchMenuIcon:(id)sender
{
    [self switchMenuIconTo: [sender indexOfSelectedItem]];
}

-(void) switchMenuIconTo:(int)number
{
    if (number == 1 ) {
        // 剪刀选项使用系统字符，作为标题文本由菜单栏自动着色
        [statusItem setImage:nil];
        [statusItem setTitle:[NSString stringWithFormat:@"%C",0x2702]];
    } else {
        // 默认使用纯单色 P 模板；isTemplate 让系统按菜单栏深浅色自动反色。
        // Xcode 会把同名的 .png 与 @2x.png 合并为 .tiff，必须按不带扩展名的资源名加载
        [statusItem setTitle:@""];
        NSImage *icon = [NSImage imageNamed:@"PastePalMenuTemplate"];
        if ( icon == nil )
            icon = [NSImage imageNamed:NSImageNameActionTemplate];
        [icon setTemplate:YES];
        [statusItem setImage:icon];
    }
}

-(IBAction) setRememberNumPref:(id)sender
{
	[self checkRememberNumPref:[sender intValue]];
}

-(int) checkRememberNumPref:(int)newRemember
{
	int oldRemember = [pastePalOperator rememberNum];
	int setRemember = [pastePalOperator setRememberNum:newRemember];

	if ( setRemember == oldRemember )
	{
		[self updateMenu];
	}
	else if ( setRemember < oldRemember )
	{
		// Trim down the number displayed in the menu if it is greater than the new
		// number to remember.
		if ( setRemember < [[NSUserDefaults standardUserDefaults] integerForKey:@"displayNum"] ) {
			[[NSUserDefaults standardUserDefaults] setValue:[NSNumber numberWithInt:setRemember]
													 forKey:@"displayNum"];
			[self updateMenu];
		}
	}
	return setRemember;
}

-(IBAction) setDisplayNumPref:(id)sender
{
	[self updateMenu];
}

-(NSTextField*) preferencePanelSliderLabelForText:(NSString*)text aligned:(NSTextAlignment)alignment andFrame:(NSRect)frame
{
	NSTextField *newLabel = [[NSTextField alloc] initWithFrame:frame];
	newLabel.editable = NO;
	[newLabel setAlignment:alignment];
	[newLabel setBordered:NO];
	[newLabel setDrawsBackground:NO];
	[newLabel setFont:[NSFont labelFontOfSize:10]];
	[newLabel setStringValue:text];
	return newLabel;
}

-(NSBox*) preferencePanelSliderRowForText:(NSString*)title withTicks:(int)ticks minText:(NSString*)minText maxText:(NSString*)maxText minValue:(double)min maxValue:(double)max frameMaxY:(int)frameMaxY binding:(NSString*)keyPath action:(SEL)action
{
	NSRect panelFrame = [appearancePanel frame];

	if ( frameMaxY < 0 )
		frameMaxY = panelFrame.size.height-8;

	int height = 63;

	NSBox *newRow = [[NSBox alloc] initWithFrame:NSMakeRect(0, frameMaxY-height, panelFrame.size.width-10, height)];
	[newRow setTitlePosition:NSNoTitle];
	[newRow setBorderType:NSNoBorder];

	[newRow addSubview:[self preferencePanelSliderLabelForText:title aligned:NSNaturalTextAlignment andFrame:NSMakeRect(8, 25, 100, 25)]];

	[newRow addSubview:[self preferencePanelSliderLabelForText:minText aligned:NSLeftTextAlignment andFrame:NSMakeRect(113, 0, 151, 25)]];
	[newRow addSubview:[self preferencePanelSliderLabelForText:maxText aligned:NSRightTextAlignment andFrame:NSMakeRect(109+310-151-4, 0, 151, 25)]];

	NSSlider *newControl = [[NSSlider alloc] initWithFrame:NSMakeRect(109, 29, 310, 25)];

	newControl.numberOfTickMarks=ticks;
	[newControl setMinValue:min];
	[newControl setMaxValue:max];

	[self setBinding:@"value" forKey:keyPath andOrAction:action on:newControl];

	[newRow addSubview:newControl];

	return newRow;
}

-(NSBox*) preferencePanelPopUpRowForText:(NSString*)title items:(NSArray*)items frameMaxY:(int)frameMaxY binding:(NSString*)keyPath action:(SEL)action
{
	NSRect panelFrame = [appearancePanel frame];

	if ( frameMaxY < 0 )
		frameMaxY = panelFrame.size.height-8;

	int height = 40;

	NSBox *newRow = [[NSBox alloc] initWithFrame:NSMakeRect(0, frameMaxY-height+5, panelFrame.size.width-10, height)];
	[newRow setTitlePosition:NSNoTitle];
	[newRow setBorderType:NSNoBorder];

	[newRow addSubview:[self preferencePanelSliderLabelForText:title aligned:NSNaturalTextAlignment andFrame:NSMakeRect(8, -2, 100, 25)]];

	NSPopUpButton *newControl = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(109, 4, 150, 25) pullsDown:NO];

	[newControl addItemsWithTitles:items];

	[self setBinding:@"selectedIndex" forKey:keyPath andOrAction:action on:newControl];

	[newRow addSubview:newControl];

	return newRow;
}

-(NSBox*) preferencePanelCheckboxRowForText:(NSString*)title frameMaxY:(int)frameMaxY binding:(NSString*)keyPath action:(SEL)action
{
	NSRect panelFrame = [appearancePanel frame];

	if ( frameMaxY < 0 )
		frameMaxY = panelFrame.size.height-8;

	int height = 40;

	NSBox *newRow = [[NSBox alloc] initWithFrame:NSMakeRect(0, frameMaxY-height+5, panelFrame.size.width-10, height)];
	[newRow setTitlePosition:NSNoTitle];
	[newRow setBorderType:NSNoBorder];

	NSButton *newControl = [[NSButton alloc] initWithFrame:NSMakeRect(8, 4, panelFrame.size.width-20, 25)];

	[newControl setButtonType:NSSwitchButton];
	[newControl setTitle:title];

	[self setBinding:@"value" forKey:keyPath andOrAction:action on:newControl];

	[newRow addSubview:newControl];

	return newRow;
}

-(void)setBinding:(NSString*)binding forKey:(NSString*)keyPath andOrAction:(SEL)action on:(NSControl*)newControl
{
	[newControl bind:binding
			toObject:[NSUserDefaults standardUserDefaults]
		 withKeyPath:keyPath
			 options:[NSDictionary dictionaryWithObject:[NSNumber numberWithBool:YES]
												 forKey:@"NSContinuouslyUpdatesValue"]];
	if ( nil != action )
	{
		[newControl setTarget:self];
		[newControl setAction:action];
	}
}

-(void) buildAppearancesPreferencePanel
{
	// 「浮窗」页已并入本页：先把底框拉到整个 tab 高度，下方空间留给浮窗设置
	NSView *tabContentView = [appearancePanel superview];
	if (tabContentView != nil) {
		NSRect panelFrame = [appearancePanel frame];
		panelFrame.origin.y = 0.0;
		panelFrame.size.height = [tabContentView bounds].size.height;
		[appearancePanel setFrame:panelFrame];
	}
	CGFloat nextYMax = -1.0;
	// 浮窗外观：跟随系统 / 浅色 / 深色，默认跟随系统
	NSView *row = [self preferencePanelPopUpRowForText:PastePalLocalized(@"prefs.appearance.theme", @"Appearance")
	                                             items:[NSArray arrayWithObjects:
	                                                    PastePalLocalized(@"prefs.appearance.system", @"Follow System"),
	                                                    PastePalLocalized(@"prefs.appearance.light", @"Light"),
	                                                    PastePalLocalized(@"prefs.appearance.dark", @"Dark"), nil]
	                                         frameMaxY:nextYMax
	                                           binding:@"bezelAppearance"
	                                            action:@selector(setBezelAppearance:)];
	[appearancePanel addSubview:row];
	nextYMax = row.frame.origin.y;

	row = [self preferencePanelSliderRowForText:PastePalLocalized(@"prefs.appearance.transparency", @"Bezel transparency")
											 withTicks:16
											   minText:PastePalLocalized(@"prefs.appearance.lighter", @"Lighter")
											   maxText:PastePalLocalized(@"prefs.appearance.darker", @"Darker")
											  minValue:0.0
											  maxValue:0.9
											 frameMaxY:nextYMax
											   binding:@"bezelAlpha"
												action:@selector(setBezelAlpha:)];
	[appearancePanel addSubview:row];
	nextYMax = row.frame.origin.y;

	row = [self preferencePanelPopUpRowForText:PastePalLocalized(@"prefs.appearance.menuBarIcon", @"Menu bar icon")
										 items:[NSArray arrayWithObjects:
												@"PastePal",
												PastePalLocalized(@"prefs.appearance.scissors", @"Scissors"),nil]
									 frameMaxY:nextYMax
									   binding:@"menuIcon"
										action:@selector(switchMenuIcon:)];
	[appearancePanel addSubview:row];
	nextYMax = row.frame.origin.y;

	// 浮窗行为设置与外观同页：截断、行密度、来源图标、自动滚动、聚焦搜索
	[self buildBezelPreferenceRowsBelowY:nextYMax];

//	row = [self preferencePanelCheckboxRowForText:@"Animate bezel appearance"
//										frameMaxY:nextYMax
//										  binding:@"popUpAnimation"
//										   action:nil];
//	[appearancePanel addSubview:row];
//	nextYMax = row.frame.origin.y;

#ifdef SANDBOXING
    // Hide the Save Clippings preferences. These work fine when sandboxed. They just save to somwehere under ~/Library/Containers. If SANDBOXING isn't set, automatic saving of forgotten clippings will go somewhere under ~/Library/Containers while manual saving (s or S in the bezel) will open an NSSavePanel to prompt the user to pick.
    forgottenItemLabel.hidden = YES;
    forgottenClippingsCheckbox.hidden = YES;
    forgottenFavoritesCheckbox.hidden = YES;
    savingSectionLabel.hidden = YES;
    saveToLocationButton.hidden = YES;
    autoSaveToLocationButton.hidden = YES;
    saveFromBezelToLabel.hidden = YES;
#endif
    if ([AppController isAppSandboxed]) {
        // Saving to a prior-selected location while sandboxed would be unpleasant, so these really should be disabled always when sandboxed but can still show where the saves happen so the user knows what to expect.
        saveToLocationButton.enabled = NO;
        [saveToLocationButton setTitle:PastePalLocalized(@"prefs.appearance.askUser", @"Ask User")];
        autoSaveToLocationButton.enabled = NO;
        [autoSaveToLocationButton setTitle:PastePalLocalized(@"prefs.appearance.appSandbox", @"App Sandbox")];
    }
}

-(NSTextField *)bezelPreferenceLabel:(NSString *)text frame:(NSRect)frame bold:(BOOL)bold
{
    NSTextField *label = [[NSTextField alloc] initWithFrame:frame];
    [label setStringValue:text];
    [label setEditable:NO];
    [label setSelectable:NO];
    [label setBordered:NO];
    [label setDrawsBackground:NO];
    [label setFont:(bold ? [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium]
                         : [NSFont systemFontOfSize:11.0])];
    [label setTextColor:(bold ? [NSColor labelColor] : [NSColor secondaryLabelColor])];
    return [label autorelease];
}

// 浮窗设置作为「外观」页里的一个小节，从 topY 往下排布
-(void) buildBezelPreferenceRowsBelowY:(CGFloat)topY
{
    NSTextField *sectionLabel = [self bezelPreferenceLabel:PastePalLocalized(@"prefs.appearance.bezel", @"Bezel")
                                                     frame:NSMakeRect(8, topY - 22, 200, 16)
                                                      bold:YES];
    [appearancePanel addSubview:sectionLabel];
    CGFloat y = topY - 30.0;

    [appearancePanel addSubview:[self bezelPreferenceLabel:PastePalLocalized(@"prefs.bezel.truncation", @"Truncation:")
                                                     frame:NSMakeRect(8, y - 22, 96, 18)
                                                      bold:NO]];
    bezelTruncationControl = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(109, y - 24, 180, 24)];
    [bezelTruncationControl setSegmentCount:2];
    [bezelTruncationControl setSegmentStyle:NSSegmentStyleRounded];
    [bezelTruncationControl setLabel:PastePalLocalized(@"prefs.bezel.truncation.middle", @"Middle") forSegment:0];
    [bezelTruncationControl setLabel:PastePalLocalized(@"prefs.bezel.truncation.tail", @"Tail") forSegment:1];
    [bezelTruncationControl setTarget:self];
    [bezelTruncationControl setAction:@selector(setBezelTruncationMode:)];
    [appearancePanel addSubview:bezelTruncationControl];
    [bezelTruncationControl release];
    y -= 38.0;

    [appearancePanel addSubview:[self bezelPreferenceLabel:PastePalLocalized(@"prefs.bezel.density", @"Row density:")
                                                     frame:NSMakeRect(8, y - 22, 96, 18)
                                                      bold:NO]];
    bezelRowDensityControl = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(109, y - 24, 180, 24)];
    [bezelRowDensityControl setSegmentCount:2];
    [bezelRowDensityControl setSegmentStyle:NSSegmentStyleRounded];
    [bezelRowDensityControl setLabel:PastePalLocalized(@"prefs.bezel.density.comfortable", @"Comfortable") forSegment:0];
    [bezelRowDensityControl setLabel:PastePalLocalized(@"prefs.bezel.density.compact", @"Compact") forSegment:1];
    [bezelRowDensityControl setTarget:self];
    [bezelRowDensityControl setAction:@selector(setBezelRowDensity:)];
    [appearancePanel addSubview:bezelRowDensityControl];
    [bezelRowDensityControl release];
    y -= 38.0;

    bezelSourceIconCheckbox = [[NSButton alloc] initWithFrame:NSMakeRect(8, y - 20, 420, 20)];
    [bezelSourceIconCheckbox setButtonType:NSSwitchButton];
    [bezelSourceIconCheckbox setTitle:PastePalLocalized(@"prefs.bezel.sourceIcon", @"Show source app icon")];
    [bezelSourceIconCheckbox setTarget:self];
    [bezelSourceIconCheckbox setAction:@selector(toggleBezelSourceIcon:)];
    [appearancePanel addSubview:bezelSourceIconCheckbox];
    [bezelSourceIconCheckbox release];
    y -= 30.0;

    bezelAutoScrollCheckbox = [[NSButton alloc] initWithFrame:NSMakeRect(8, y - 20, 420, 20)];
    [bezelAutoScrollCheckbox setButtonType:NSSwitchButton];
    [bezelAutoScrollCheckbox setTitle:PastePalLocalized(@"prefs.bezel.autoScroll", @"Auto-scroll selection into view")];
    [bezelAutoScrollCheckbox setTarget:self];
    [bezelAutoScrollCheckbox setAction:@selector(toggleBezelAutoScroll:)];
    [appearancePanel addSubview:bezelAutoScrollCheckbox];
    [bezelAutoScrollCheckbox release];

    NSButton *resetButton = [[NSButton alloc] initWithFrame:NSMakeRect(8, 14, 150, 28)];
    [resetButton setTitle:PastePalLocalized(@"prefs.bezel.reset", @"Restore Defaults")];
    [resetButton setBezelStyle:NSBezelStyleRounded];
    [resetButton setTarget:self];
    [resetButton setAction:@selector(resetBezelPreferences:)];
    [appearancePanel addSubview:resetButton];
    [resetButton release];

    [self applyBezelPreferenceControls];
}

// 聚焦搜索快捷键在「快捷键」页的 Main Hotkey 行下方，程序化插入以保持
// 中英文 XIB 结构同步；recorder 右端保持在既有帮助文字 x=247 之前
-(void)buildSearchHotkeyPreferenceRow
{
    NSTabView *tabView = (NSTabView *)PastePalFindSubviewOfClass([prefsPanel contentView], [NSTabView class]);
    if (!tabView) {
        return;
    }
    NSView *hotkeyView = nil;
    for (NSTabViewItem *item in [tabView tabViewItems]) {
        if ([[item identifier] isEqualToString:@"io.github.aisamxu.PastePal.preferences.hotkey"]) {
            hotkeyView = [item view];
            break;
        }
    }
    if (!hotkeyView) {
        return;
    }
    NSBox *box = (NSBox *)PastePalFindSubviewOfClass(hotkeyView, [NSBox class]);
    NSView *container = box ? [box contentView] : hotkeyView;
    if (!container) {
        return;
    }
    // 防止 awakeFromNib 重入时重复插入
    for (NSView *subview in [container subviews]) {
        if ([subview isKindOfClass:[SRRecorderControl class]] && [subview tag] == 20261214) {
            searchRecorder = (SRRecorderControl *)subview;
            return;
        }
    }

    NSTextField *label = [[NSTextField alloc] initWithFrame:NSMakeRect(16, 52, 78, 18)];
    [label setStringValue:PastePalLocalized(@"prefs.bezel.searchHotkey", @"Focus search:")];
    [label setEditable:NO];
    [label setSelectable:NO];
    [label setBordered:NO];
    [label setDrawsBackground:NO];
    [label setFont:[NSFont systemFontOfSize:10]];
    [container addSubview:label];
    [label release];

    searchRecorder = [[SRRecorderControl alloc] initWithFrame:NSMakeRect(96, 49, 143, 22)];
    [searchRecorder setTag:20261214];
    [searchRecorder setAllowsKeyOnly:YES escapeKeysRecord:NO];
    [searchRecorder setDelegate:self];
    [container addSubview:searchRecorder];
    [searchRecorder release];
}

-(void) applyBezelPreferenceControls
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [bezelTruncationControl setSelectedSegment:([defaults integerForKey:@"bezelTruncationMode"] == 0 ? 0 : 1)];
    [bezelRowDensityControl setSelectedSegment:([defaults integerForKey:@"bezelRowDensity"] == 1 ? 1 : 0)];
    [bezelSourceIconCheckbox setState:([defaults boolForKey:@"bezelShowSourceIcon"] ? NSOnState : NSOffState)];
    [bezelAutoScrollCheckbox setState:([defaults boolForKey:@"bezelAutoScrollSelection"] ? NSOnState : NSOffState)];
}

-(IBAction)setBezelTruncationMode:(id)sender
{
    NSInteger mode = ([sender selectedSegment] == 0 ? 0 : 1);
    [[NSUserDefaults standardUserDefaults] setInteger:mode forKey:@"bezelTruncationMode"];
    [bezel reloadPreferences];
}

-(IBAction)setBezelRowDensity:(id)sender
{
    NSInteger density = ([sender selectedSegment] == 1 ? 1 : 0);
    [[NSUserDefaults standardUserDefaults] setInteger:density forKey:@"bezelRowDensity"];
    [bezel reloadPreferences];
}

-(IBAction)toggleBezelSourceIcon:(id)sender
{
    BOOL enabled = ([sender state] == NSOnState);
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:@"bezelShowSourceIcon"];
    [bezel reloadPreferences];
}

-(IBAction)toggleBezelAutoScroll:(id)sender
{
    BOOL enabled = ([sender state] == NSOnState);
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:@"bezelAutoScrollSelection"];
    [bezel reloadPreferences];
}

-(IBAction)resetBezelPreferences:(id)sender
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setInteger:1 forKey:@"bezelTruncationMode"];
    [defaults setInteger:0 forKey:@"bezelRowDensity"];
    [defaults setBool:YES forKey:@"bezelShowSourceIcon"];
    [defaults setBool:YES forKey:@"bezelAutoScrollSelection"];
    // 搜索快捷键已移到「快捷键」页，恢复浮窗默认值不再影响它
    [self applyBezelPreferenceControls];
    [bezel reloadPreferences];
}

-(void) buildImageHistoryPreferenceRow
{
    // General 面板底部约有 55pt 空闲区域，程序化注入，避免直接改 XIB 的高风险
    NSTabView *tabView = (NSTabView *)PastePalFindSubviewOfClass([prefsPanel contentView], [NSTabView class]);
    if (!tabView || [tabView numberOfTabViewItems] == 0) {
        return;
    }
    NSView *generalView = [[tabView tabViewItemAtIndex:0] view];
    NSBox *box = (NSBox *)PastePalFindSubviewOfClass(generalView, [NSBox class]);
    NSView *container = box ? [box contentView] : generalView;
    if (!container) {
        return;
    }

    NSInteger maxBytes = [[NSUserDefaults standardUserDefaults] integerForKey:@"imageHistoryMaxBytes"];
    if (maxBytes <= 0) {
        maxBytes = 524288000;
    }

    NSTextField *label = [[NSTextField alloc] initWithFrame:NSMakeRect(14, 10, 140, 16)];
    [label setStringValue:PastePalLocalized(@"prefs.imageHistory.label", @"Image history limit:")];
    [label setEditable:NO];
    [label setSelectable:NO];
    [label setBordered:NO];
    [label setDrawsBackground:NO];
    [label setFont:[NSFont systemFontOfSize:12]];
    [container addSubview:label];
    [label release];

    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(158, 6, 60, 22)];
    [field setStringValue:[NSString stringWithFormat:@"%ld", (long)(maxBytes / (1024 * 1024))]];
    [field setToolTip:PastePalLocalized(@"prefs.imageHistory.tooltip", @"Total disk space for image history. Favorites are never removed automatically.")];
    [field setTarget:self];
    [field setAction:@selector(setImageHistoryMaxBytes:)];
    [container addSubview:field];
    [field release];

    NSTextField *unit = [[NSTextField alloc] initWithFrame:NSMakeRect(222, 10, 30, 16)];
    [unit setStringValue:@"MB"];
    [unit setEditable:NO];
    [unit setSelectable:NO];
    [unit setBordered:NO];
    [unit setDrawsBackground:NO];
    [unit setFont:[NSFont systemFontOfSize:12]];
    [container addSubview:unit];
    [unit release];
}

-(IBAction)setImageHistoryMaxBytes:(id)sender
{
    NSInteger megabytes = [[sender stringValue] integerValue];
    // 下限 10MB，避免误输入直接清空全部图片历史
    if (megabytes < 10) {
        megabytes = 10;
    }
    [[NSUserDefaults standardUserDefaults] setInteger:megabytes * 1024 * 1024
                                               forKey:@"imageHistoryMaxBytes"];
    [sender setStringValue:[NSString stringWithFormat:@"%ld", (long)megabytes]];
    [pastePalOperator enforceImageHistoryLimit];
    [pastePalOperator sweepUnreferencedImages];
    [self updateMenu];
}

-(void)buildLanguagePreferenceRow
{
    // 与图片历史上限同一行，放在 General 面板右下角，避免改动 XIB 布局
    NSTabView *tabView = (NSTabView *)PastePalFindSubviewOfClass([prefsPanel contentView], [NSTabView class]);
    if (!tabView || [tabView numberOfTabViewItems] == 0) {
        return;
    }
    NSView *generalView = [[tabView tabViewItemAtIndex:0] view];
    NSBox *box = (NSBox *)PastePalFindSubviewOfClass(generalView, [NSBox class]);
    NSView *container = box ? [box contentView] : generalView;
    if (!container) {
        return;
    }

    // 已经注入过就不再重复添加（awakeFromNib 理论上只执行一次）
    for (NSView *subview in [container subviews]) {
        if ([subview isKindOfClass:[NSPopUpButton class]] && [subview tag] == 20261211) {
            return;
        }
    }

    NSTextField *label = [[NSTextField alloc] initWithFrame:NSMakeRect(280, 10, 66, 16)];
    [label setStringValue:PastePalLocalized(@"prefs.language.label", @"Language:")];
    [label setEditable:NO];
    [label setSelectable:NO];
    [label setBordered:NO];
    [label setDrawsBackground:NO];
    [label setFont:[NSFont systemFontOfSize:12]];
    [container addSubview:label];
    [label release];

    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(352, 4, 140, 26) pullsDown:NO];
    [popup addItemsWithTitles:[NSArray arrayWithObjects:
                               PastePalLocalized(@"prefs.language.system", @"Follow System"),
                               PastePalLocalized(@"prefs.language.zhHans", @"简体中文"),
                               PastePalLocalized(@"prefs.language.english", @"English"),
                               nil]];
    [popup setTag:20261211];
    [popup setTarget:self];
    [popup setAction:@selector(setPreferredLanguage:)];

    NSString *current = [[NSUserDefaults standardUserDefaults] stringForKey:@"preferredLanguage"];
    NSInteger index = 0;
    if ([current isEqualToString:@"zh-Hans"]) {
        index = 1;
    } else if ([current isEqualToString:@"en"]) {
        index = 2;
    }
    [popup selectItemAtIndex:index];
    [container addSubview:popup];
    [popup release];
}

-(IBAction)setPreferredLanguage:(id)sender
{
    NSArray *languages = [NSArray arrayWithObjects:@"system", @"zh-Hans", @"en", nil];
    NSInteger index = [sender indexOfSelectedItem];
    if (index < 0 || index >= (NSInteger)[languages count]) {
        return;
    }
    NSString *language = [languages objectAtIndex:index];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *current = [defaults stringForKey:@"preferredLanguage"];
    if (current == nil) {
        current = @"system";
    }
    if ([current isEqualToString:language]) {
        return;
    }

    [defaults setObject:language forKey:@"preferredLanguage"];
    if ([language isEqualToString:@"system"]) {
        // 交还给系统语言：移除覆盖项，下一次启动由系统决定
        [defaults removeObjectForKey:@"AppleLanguages"];
    } else {
        [defaults setObject:[NSArray arrayWithObject:language] forKey:@"AppleLanguages"];
    }

    // nib 与 .strings 只在启动时解析，因此切换语言必须重启才能生效
    NSAlert *alert = [[NSAlert alloc] init];
    [alert setMessageText:PastePalLocalized(@"language.restart.title", @"Restart PastePal")];
    [alert setInformativeText:PastePalLocalized(@"language.restart.message", @"PastePal needs to restart to apply the language change.")];
    [alert addButtonWithTitle:PastePalLocalized(@"language.restart.restart", @"Restart Now")];
    [alert addButtonWithTitle:PastePalLocalized(@"language.restart.later", @"Later")];
    NSInteger result = [alert runModal];
    [alert release];

    if (result == NSAlertFirstButtonReturn) {
        [self relaunchApplication];
    }
}

-(void)relaunchApplication
{
    NSString *bundlePath = [[NSBundle mainBundle] bundlePath];
#ifdef SANDBOXING
    // 沙盒中不能派生子进程，直接请求一个全新实例，再退出当前实例
    NSURL *bundleURL = [NSURL fileURLWithPath:bundlePath];
    [[NSWorkspace sharedWorkspace] launchApplicationAtURL:bundleURL
                                                  options:NSWorkspaceLaunchNewInstance
                                            configuration:nil
                                                    error:NULL];
    [NSApp terminate:nil];
#else
    // 退出后再重新打开，避免 open 只是激活仍在运行的旧实例
    NSString *escapedPath = [bundlePath stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
    NSString *command = [NSString stringWithFormat:@"sleep 1; /usr/bin/open '%@'", escapedPath];
    [NSTask launchedTaskWithLaunchPath:@"/bin/sh"
                             arguments:[NSArray arrayWithObjects:@"-c", command, nil]];
    [NSApp terminate:nil];
#endif
}

-(IBAction) showPreferencePanel:(id)sender
{
    [currentRunningApplication release];
    currentRunningApplication = nil; // So it doesn't get pulled foreground atop the preference panel.
	if ([prefsPanel respondsToSelector:@selector(setCollectionBehavior:)])
		[prefsPanel setCollectionBehavior:NSWindowCollectionBehaviorCanJoinAllSpaces];
	[NSApp activateIgnoringOtherApps: YES];
	[prefsPanel makeKeyAndOrderFront:self];
	NSString *fileRoot = [[NSBundle mainBundle] pathForResource:@"acknowledgements" ofType:@"txt"];
	NSString *contents = [NSString stringWithContentsOfFile:fileRoot
												   encoding:NSUTF8StringEncoding
													  error:NULL];
	[acknowledgementsView setString:contents];
	if (![AppController isAppSandboxed]) {
		NSURL* saveToLocation = [[NSUserDefaults standardUserDefaults] URLForKey:@"saveToLocation"];
		if (saveToLocation) {
			[saveToLocationButton setTitle:[saveToLocation lastPathComponent]];
		}
		NSURL* autoSaveToLocation = [[NSUserDefaults standardUserDefaults] URLForKey:@"autoSaveToLocation"];
		if (autoSaveToLocation) {
			[autoSaveToLocationButton setTitle:[autoSaveToLocation lastPathComponent]];
		}
	}
	[pastePalOperator willShowPreferences];
}

-(IBAction)toggleLoadOnStartup:(id)sender {
	// Since the control in Interface Builder is bound to User Defaults and sends this action, this method is called after User Defaults already reflects the newly-selected state and merely conveys that value to the relevant mechanisms rather than acting to negate the User Defaults state.
	if ( [[NSUserDefaults standardUserDefaults] boolForKey:@"loadOnStartup"] ) {
        // FIXME: Should ask Gennadii if the "#ifdef SANDBOXING" should be removed and replaced with "if ([AppController isAppSandboxed])"
#ifdef SANDBOXING
        SMLoginItemSetEnabled((__bridge CFStringRef)kPastePalHelperId, YES);
#else
    [UKLoginItemRegistry addLoginItemWithPath:[[NSBundle mainBundle] bundlePath] hideIt:NO];
#endif
	} else {
        // FIXME: Should ask Gennadii if the "#ifdef SANDBOXING" should be removed and replaced with "if ([AppController isAppSandboxed])"
#ifdef SANDBOXING
        SMLoginItemSetEnabled((__bridge CFStringRef)kPastePalHelperId, NO);
#else
		[UKLoginItemRegistry removeLoginItemWithPath:[[NSBundle mainBundle] bundlePath]];
#endif
	}
}

- (void)pasteFromStack
{
	// 修饰键释放可能产生重复的 flagsChanged 事件；同一次浮窗会话只粘贴一次
	if ( bezelPasteScheduled ) {
		return;
	}
	bezelPasteScheduled = YES;
	PastePalClipping *clipping = [pastePalOperator getClippingFromStackPosition];
	if ( nil != clipping ) {
		[self addClippingToPasteboard:clipping];
		[self performSelector:@selector(hideApp) withObject:nil afterDelay:0.2];
		[self performSelector:@selector(fakeCommandV) withObject:nil afterDelay:0.2];
	} else {
		[self performSelector:@selector(hideApp) withObject:nil afterDelay:0.2];
	}
}

- (void)moveItemAtStackPositionToTopOfStack
{
	if ( [pastePalOperator stackPositionIsInBounds] ) {
		[self pasteIndexAndUpdate: [pastePalOperator stackPosition]];
		[self performSelector:@selector(hideApp) withObject:nil afterDelay:0.2];
	} else {
		[self performSelector:@selector(hideApp) withObject:nil afterDelay:0.2];
	}
}

- (void)pasteIndexAndUpdate:(int) position {
    // If there is an active search, we need to map the menu index to the stack position.
    NSString* search = [searchBox stringValue];
    if ( nil != search && 0 != search.length )
    {
        NSArray *mapping = [pastePalOperator previousIndexes:[[NSUserDefaults standardUserDefaults] integerForKey:@"displayNum"] containing:search];
        position = [mapping[position] intValue];
    }

    PastePalClipping *clipping = [pastePalOperator getClippingFromIndex: position];
    if ( nil != clipping )
    {
        [self addClippingToPasteboard:clipping];
        [self updateMenu];
	}
}

- (void)metaKeysReleased
{
	if ( ! isBezelPinned && [bezelFocusState shouldPasteOnModifierRelease] ) {
		[self pasteFromStack];
	}
}

- (void)windowDidResignKey:(NSNotification *)notification {
	if ( ! isBezelDisplayed ) {
		return;
	}
	// 聚焦搜索是一次性固定；点击外部与 sticky 一样关闭
	if ( isBezelPinned || [bezelFocusState isLatched] ) {
		[self hideApp];
	}
}

-(void)fakeKey:(NSNumber*) keyCode withCommandFlag:(BOOL) setFlag
	/*" +fakeKey synthesizes keyboard events. "*/
{     
    CGEventSourceRef sourceRef = CGEventSourceCreate(kCGEventSourceStateCombinedSessionState);
    if (!sourceRef)
    {
        DLog(@"No event source");
        return;
    }
    CGKeyCode veeCode = (CGKeyCode)[keyCode intValue];
    CGEventRef eventDown = CGEventCreateKeyboardEvent(sourceRef, veeCode, true);
    if ( setFlag )
        CGEventSetFlags(eventDown, kCGEventFlagMaskCommand|0x000008); // some apps want bit set for one of the command keys
    CGEventRef eventUp = CGEventCreateKeyboardEvent(sourceRef, veeCode, false);
    CGEventPost(kCGHIDEventTap, eventDown);
    CGEventPost(kCGHIDEventTap, eventUp);
    CFRelease(eventDown);
    CFRelease(eventUp);
    CFRelease(sourceRef);
}

/*" +fakeCommandV synthesizes keyboard events for Cmd-v Paste shortcut. "*/
-(void)fakeCommandV { [self fakeKey:@(kVK_ANSI_V) withCommandFlag:TRUE]; }

/*" +fakeDownArrow synthesizes keyboard events for the down-arrow key. "*/
-(void)fakeDownArrow { [self fakeKey:@125 withCommandFlag:FALSE]; }

/*" +fakeUpArrow synthesizes keyboard events for the up-arrow key. "*/
-(void)fakeUpArrow { [self fakeKey:@126 withCommandFlag:FALSE]; }

// Perform the search and display updated results when the user types.
-(void)controlTextDidChange:(NSNotification *)aNotification
{
    NSString* search = [searchBox stringValue];
    [self updateMenuContaining:search];
}

// Perform the search and display updated results when the search field performs its action.
-(IBAction)searchItems:(id)sender
{
    NSString* search = [searchBox stringValue];
    [self updateMenuContaining:search];
}

// Catch keystrokes in the search field and look for arrows.
-(BOOL)control:(NSControl *)control textView:(NSTextView *)fieldEditor doCommandBySelector:(SEL)commandSelector
{
    if( commandSelector == @selector(moveUp:) )
    {
        [[searchBox window] makeFirstResponder:menuFirstResponder];
        [self fakeUpArrow];
        return YES;    // We handled this command; don't pass it on
    }
    if( commandSelector == @selector(moveDown:) )
    {
        [[searchBox window] makeFirstResponder:menuFirstResponder];
        [self fakeDownArrow];
        return YES;    // We handled this command; don't pass it on
    }

    return NO;    // Default handling of the command
}

-(void)pollPB:(NSTimer *)timer
{
    // 只有剪贴板变化且未被禁用时才处理
    if ( [pbCount intValue] == [jcPasteboard changeCount] || [pastePalOperator storeDisabled] ) {
        return;
    }

    // 先记录新的 changeCount；后台读取期间若又有新复制，提交前会被 pbCount 校验拦下
    [pbCount release];
    pbCount = [[NSNumber numberWithInt:[jcPasteboard changeCount]] retain];

    // 文本优先：同时带文本和 TIFF 的复制不应被误记为图片
    NSString *type = [jcPasteboard availableTypeFromArray:[NSArray arrayWithObject:NSStringPboardType]];
    if ( type != nil ) {
        NSRunningApplication *currRunningApp = nil;
        for (NSRunningApplication *currApp in [[NSWorkspace sharedWorkspace] runningApplications])
            if ([currApp isActive])
                currRunningApp = currApp;
        bool largeCopyRisk = nil != currRunningApp && [[currRunningApp localizedName] rangeOfString:@"Remote Desktop Connection"].location != NSNotFound;

        // Microsoft's Remote Desktop Connection has an issue with large copy actions, which appears to be in the time it takes to transer them over the network.  The copy starts being registered with OS X prior to completion of the transfer, and if the active application changes during the transfer the copy will be lost.  Indicate this time period by toggling the menu icon at the beginning of all RDC trasfers and back at the end.  Apple's Screen Sharing does not demonstrate this problem.
        if (largeCopyRisk)
            [self toggleMenuIconDisabled];

        // In case we need to do a status visual, this will be dispatched out so our thread isn't blocked.
        dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
        dispatch_async(queue, ^{

            // This operation blocks until the transfer is complete, though it was was here before the RDC issue was discovered.  Convenient.
            NSString *contents = [jcPasteboard stringForType:type];

            // Toggle back if dealing with the RDC issue.
            if (largeCopyRisk) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self toggleMenuIconDisabled];
                });
            }

            if ( contents == nil || [pastePalOperator shouldSkip:contents ofType:[jcPasteboard availableTypeFromArray:[NSArray arrayWithObject:NSStringPboardType]] fromAvailableTypes:[jcPasteboard types]] ) {
                DLog(@"Contents: Empty or skipped");
            } else {
                // Dispatch back to main queue to safely modify the clipping store and update UI.
                // jcList (NSMutableArray) is not thread-safe, and concurrent access from this
                // background queue and the main thread (e.g. showing the bezel) causes crashes.
                dispatch_async(dispatch_get_main_queue(), ^{
                    if ( ! [pbCount isEqualTo:pbBlockCount] ) {
                        // 真正接受本次复制后置位：即使内容与栈顶相同（未实际插入），
                        // 下次唤起也要定位到最新条目
                        bezelHasPendingNewClipping = YES;
                        [pastePalOperator addClipping:contents ofType:type fromApp:[currRunningApp localizedName] withAppBundleURL:currRunningApp.bundleURL.path target:self clippingAddedSelector:@selector(updateMenu)];
                    }
                });
            }
        });
        return;
    }

    // 没有文本时按 PNG > TIFF > JPEG > HEIC 的优先级读取一种图片格式
    NSArray *imageTypes = [NSArray arrayWithObjects:
                           NSPasteboardTypePNG,
                           NSPasteboardTypeTIFF,
                           @"public.jpeg",
                           @"public.heic",
                           nil];
    NSString *imageType = [jcPasteboard availableTypeFromArray:imageTypes];
    if ( imageType == nil ) {
        return;
    }

    NSRunningApplication *currRunningApp = nil;
    for (NSRunningApplication *currApp in [[NSWorkspace sharedWorkspace] runningApplications])
        if ([currApp isActive])
            currRunningApp = currApp;
    NSArray *availableTypes = [jcPasteboard types];

    dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_async(queue, ^{
        // 图片可能很大，读取、哈希和尺寸解析全部放在后台
        NSData *data = [jcPasteboard dataForType:imageType];
        if ( data == nil || [data length] == 0 ) {
            return;
        }

        NSInteger maxItemBytes = [[NSUserDefaults standardUserDefaults] integerForKey:@"imageMaxItemBytes"];
        if ( maxItemBytes <= 0 ) {
            maxItemBytes = 52428800;
        }
        if ( (NSInteger)[data length] > maxItemBytes ) {
            DLog(@"Skipping oversized image: %lu bytes", (unsigned long)[data length]);
            return;
        }
        if ( [pastePalOperator shouldSkipImageOfType:imageType fromAvailableTypes:availableTypes] ) {
            DLog(@"Image pasteboard type skipped");
            return;
        }

        int pixelWidth = 0;
        int pixelHeight = 0;
        if ( ![PastePalImageStore pixelSizeForImageData:data width:&pixelWidth height:&pixelHeight] ) {
            DLog(@"Unreadable image data");
            return;
        }
        NSString *hash = [PastePalImageStore sha256HexForData:data];
        NSString *displayString = [PastePalClipping imageDisplayStringForUTI:imageType
                                                               pixelWidth:pixelWidth
                                                              pixelHeight:pixelHeight
                                                                 byteSize:(NSInteger)[data length]];

        dispatch_async(dispatch_get_main_queue(), ^{
            // 后台读取期间用户又复制了其他内容，则放弃这次图片
            if ( [pbCount isEqualTo:pbBlockCount] ) {
                return;
            }
            // 图片复制被接受后同样置位，保证下次唤起定位到最新条目
            bezelHasPendingNewClipping = YES;
            [pastePalOperator addImageClippingWithData:data
                                                hash:hash
                                                 uti:imageType
                                          pixelWidth:pixelWidth
                                         pixelHeight:pixelHeight
                                            byteSize:(NSInteger)[data length]
                                       displayString:displayString
                                             fromApp:[currRunningApp localizedName]
                                   withAppBundleURL:currRunningApp.bundleURL.path
                                              target:self
                               clippingAddedSelector:@selector(updateMenu)];
        });
    });
}

- (BOOL)processBezelKeyEquivalent:(NSEvent *)theEvent
{
    NSUInteger modifiers = [theEvent modifierFlags];
    if ( (modifiers & NSCommandKeyMask) == 0 ) {
        return NO;
    }
    NSString *characters = [theEvent charactersIgnoringModifiers];
    if ( [characters length] != 1 ) {
        return NO;
    }
    unichar pressed = [characters characterAtIndex:0];
    if ( pressed >= '0' && pressed <= '9' ) {
        // ⌘1–9 对应当前可见第 1–9 条，⌘0 对应第 10 条
        NSInteger slot = (pressed == '0') ? 9 : (NSInteger)(pressed - '1');
        [self pasteVisibleSlot:slot];
        return YES;
    }
    if ( pressed == ',' ) {
        [self showPreferencePanel:nil];
        return YES;
    }
    return NO;
}

- (void)processBezelKeyDown:(NSEvent *)theEvent
{
    if ( [theEvent type] != NSKeyDown ) {
        return;
    }

    NSUInteger modifiers = [theEvent modifierFlags];
    NSString *characters = [theEvent charactersIgnoringModifiers];
    unichar pressed = ([characters length] > 0) ? [characters characterAtIndex:0] : 0;
    // 上下键逐项移动；图片网格与列表一致，按索引顺序遍历全部条目
    // 「循环浮窗」偏好：上下键在首尾循环；翻页仍按页夹取，避免位置难以预期
    BOOL wrapsAround = [[NSUserDefaults standardUserDefaults] boolForKey:@"wraparoundBezel"];

    // ⌘数字/⌘, 正常走 performKeyEquivalent；这里兜底处理
    if ( (modifiers & NSCommandKeyMask) && pressed >= '0' && pressed <= '9' ) {
        [self pasteVisibleSlot:(pressed == '0' ? 9 : (NSInteger)(pressed - '1'))];
        return;
    }
    if ( (modifiers & NSCommandKeyMask) && pressed == ',' ) {
        [self showPreferencePanel:nil];
        return;
    }

    if ( [self isSearchHotkeyEvent:theEvent] ) {
        [self beginBezelSearch];
        return;
    }

    switch ( pressed ) {
        case 0x1B: // Esc
            [self cancelBezelSearchOrClose];
            break;
        case 0xD: // Return
        case 0x3: // Enter
            [self pasteSelectedClipping];
            break;
        case NSUpArrowFunctionKey:
        case 0x6B: // k
            [self moveSelectionVerticallyByDirection:-1 wrap:wrapsAround];
            break;
        case NSDownArrowFunctionKey:
        case 0x6A: // j
            [self moveSelectionVerticallyByDirection:1 wrap:wrapsAround];
            break;
        case NSLeftArrowFunctionKey:
            // 左右键切换筛选：全部 → 文本 → 图片 → 链接 → 收藏
            [self switchBezelFilterBy:-1];
            break;
        case NSRightArrowFunctionKey:
            [self switchBezelFilterBy:1];
            break;
        case NSHomeFunctionKey:
            if ( [bezelModel moveSelectionToFirst] ) {
                [self syncStackPositionWithSelection];
                [bezel setSelectedIndex:[bezelModel selectedIndex]];
                [self refreshPreviewAfterSelection];
            }
            break;
        case NSEndFunctionKey:
            if ( [bezelModel moveSelectionToLast] ) {
                [self syncStackPositionWithSelection];
                [bezel setSelectedIndex:[bezelModel selectedIndex]];
                [self refreshPreviewAfterSelection];
            }
            break;
        case NSPageUpFunctionKey:
            [self moveSelectionByPages:-1];
            break;
        case NSPageDownFunctionKey:
            [self moveSelectionByPages:1];
            break;
        case 0x20: // Space
            [self togglePreviewForSelected];
            break;
        case 'f': case 'F':
            [self favoriteSelectedClipping];
            break;
        case NSBackspaceCharacter:
        case NSDeleteCharacter:
        case NSDeleteFunctionKey:
            [self deleteSelectedClipping];
            break;
        case 's': case 'S': {
            bool success = [pastePalOperator saveFromStack];
            if ( success && (modifiers & NSShiftKeyMask) ) {
                [self deleteSelectedClipping];
            }
            [self performSelector:@selector(hideApp) withObject:nil afterDelay:0.2];
            break;
        }
        default:
            break;
    }
}

- (BOOL)isSearchHotkeyEvent:(NSEvent *)theEvent
{
    NSDictionary *recorded = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"ShortcutRecorder searchHotkey"];
    NSInteger keyCode = recorded ? [[recorded objectForKey:@"keyCode"] integerValue] : 44;
    NSUInteger expected = recorded ? [[recorded objectForKey:@"modifierFlags"] unsignedIntegerValue] : 0;
    if ( [theEvent keyCode] != keyCode ) {
        return NO;
    }
    NSUInteger relevant = [theEvent modifierFlags] &
        (NSCommandKeyMask | NSAlternateKeyMask | NSControlKeyMask | NSShiftKeyMask);
    // 未录制修饰键时允许 Shift（/ 键在美式布局上 Shift 后是 ?），
    // 也允许 Command：⇧⌘V 唤出后用户往往仍按着修饰键，
    // 此时按 / 必须能进入搜索并锁存焦点，否则一松开修饰键浮窗就粘贴关闭。
    if ( expected == 0 ) {
        return (relevant & (NSAlternateKeyMask | NSControlKeyMask)) == 0;
    }
    return relevant == expected;
}

- (void)beginBezelSearch
{
    // 必须先锁存，再让搜索框获得焦点；否则松开 ⇧⌘V 会立即粘贴
    [bezelFocusState beginSearchFocus];
    [bezel focusSearchField];
}

- (void)moveSelectionVerticallyByDirection:(NSInteger)direction wrap:(BOOL)wrap
{
    if ( [bezelModel moveSelectionVerticallyByDirection:direction wrap:wrap] ) {
        [self syncStackPositionWithSelection];
        [bezel setSelectedIndex:[bezelModel selectedIndex]];
        [self refreshPreviewAfterSelection];
    }
}

- (void)moveSelectionByPages:(NSInteger)pages
{
    NSInteger rows = [bezel pageStep];
    if ( [bezelModel pageSelectionBy:pages * rows wrap:NO] ) {
        [self syncStackPositionWithSelection];
        [bezel setSelectedIndex:[bezelModel selectedIndex]];
        [self refreshPreviewAfterSelection];
    }
}

- (void)pasteVisibleSlot:(NSInteger)slot
{
    if ( bezelModel == nil || slot < 0 ) {
        return;
    }
    NSInteger index = [bezel firstVisibleIndex] + slot;
    if ( index < 0 || index >= [bezelModel count] ) {
        return;
    }
    [bezelModel setSelectedIndex:index];
    [bezel setSelectedIndex:index];
    [self pasteSelectedClipping];
}

- (void)pasteSelectedClipping
{
    // 粘贴前记录当前选中，下次唤起恢复到这一条
    [self rememberCurrentBezelSelection];
    NSInteger storeIndex = [bezelModel storeIndexAtIndex:[bezelModel selectedIndex]];
    if ( storeIndex == NSNotFound ) {
        return;
    }
    [pastePalOperator setStackPositionTo:(int)storeIndex];
    [self pasteFromStack];
}

- (void)deleteSelectedClipping
{
    NSInteger storeIndex = [bezelModel storeIndexAtIndex:[bezelModel selectedIndex]];
    if ( storeIndex == NSNotFound ) {
        return;
    }
    if ( [pastePalOperator clearItemAtIndex:(int)storeIndex] ) {
        // store 的 endUpdates 已触发一次 updateBezel，这里不再重复刷新
        [self updateMenu];
    }
}

- (void)favoriteSelectedClipping
{
    NSInteger storeIndex = [bezelModel storeIndexAtIndex:[bezelModel selectedIndex]];
    if ( storeIndex == NSNotFound ) {
        return;
    }
    // F 键在已收藏/未收藏之间切换；条目始终留在同一历史时间线上
    if ( [pastePalOperator toggleFavoriteAtIndex:(int)storeIndex] ) {
        [self updateBezel];
        [self updateMenu];
    }
}

- (void)cancelBezelSearchOrClose
{
    if ( [[bezelModel query] length] > 0 ) {
        [bezelModel clearQueryRestoringSelection];
        // 搜索期间选中会停在结果顶部；清空后把 stack position 与记忆
        // 同步回搜索前的选中项，避免松开修饰键时粘贴错条目
        [self syncStackPositionWithSelection];
        // 恢复搜索前的滚动位置合并进同一次刷新，避免列表更新后又独立滚动一次
        [self refreshBezelFromModelWithFirstVisibleIndex:[bezelModel firstVisibleIndex]];
    } else {
        [self hideApp];
    }
}

- (void)bezelFilterDidChange:(PastePalBezelFilter)newFilter
{
    // 切筛选立即收起预览，避免与列表重建、窗口高度变化叠加动画
    [bezel hidePreviewAnimated:NO];
    // 离开当前筛选前先记下它的选中项；搜索词存在时保留该筛选原有的记忆
    if ( [[bezelModel query] length] == 0 ) {
        [self rememberCurrentBezelSelection];
    }

    // 收藏在唯一历史时间线上过滤，不再切换 store；记住本次筛选并在下次唤起时恢复
    lastBezelFilter = newFilter;
    [bezelModel setFilter:newFilter];
    [self restoreBezelSelectionForFilter:newFilter];
    [self syncStackPositionWithSelection];
    [self refreshBezelFromModel];
}

- (void)bezelQueryDidChange:(NSString *)newQuery
{
    // 打字过程中预览立即让位，窗口高度变化不走 160ms 动画
    [bezel hidePreviewAnimated:NO];
    [bezelModel setQuery:newQuery];
    [self syncStackPositionWithSelection];
    // 清空查询时模型会恢复搜索前的 firstVisible；搜索时回到顶部；合并为单次批量刷新
    [self refreshBezelFromModelWithFirstVisibleIndex:[bezelModel firstVisibleIndex]];
}

- (void)bezelSearchFieldDidBeginEditing
{
    [bezelFocusState beginSearchFocus];
}

- (void)bezelSearchMoveBy:(NSInteger)delta
{
    BOOL wrapsAround = [[NSUserDefaults standardUserDefaults] boolForKey:@"wraparoundBezel"];
    [self moveSelectionVerticallyByDirection:(delta > 0 ? 1 : -1) wrap:wrapsAround];
}

- (void)bezelSearchPageBy:(NSInteger)pages
{
    [self moveSelectionByPages:pages];
}

- (void)bezelSearchCommit
{
    [self pasteSelectedClipping];
}

- (void)bezelSearchCancel
{
    [self cancelBezelSearchOrClose];
}

- (void)bezelDidSelectIndex:(NSInteger)index
{
    [bezelModel setSelectedIndex:index];
    [self syncStackPositionWithSelection];
    [bezel setSelectedIndex:[bezelModel selectedIndex]];
    [self refreshPreviewAfterSelection];
}

- (void)bezelDidActivateIndex:(NSInteger)index
{
    [self pasteSelectedClipping];
}

- (void)bezelPreviewDidRequestPaste
{
    [self pasteSelectedClipping];
}

- (void)bezelPreviewDidRequestFavorite
{
    [self favoriteSelectedClipping];
}

- (void)bezelPreviewDidRequestDelete
{
    [self deleteSelectedClipping];
}

- (void)bezelPreviewDidRequestClose
{
    [bezel hidePreview];
}

- (NSImage *)bezelCachedImageForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize
{
    // 浮窗只同步查内存缓存，磁盘读取与解码统一走异步请求
    return [[pastePalOperator imageStore] cachedImageForClipping:clipping maxPixelSize:maxPixelSize];
}

- (PastePalImageRequest *)bezelRequestImageForClipping:(PastePalClipping *)clipping
                                          maxPixelSize:(NSInteger)maxPixelSize
                                             priority:(PastePalImageRequestPriority)priority
                                           completion:(PastePalImageCompletionBlock)completion
{
    return [[pastePalOperator imageStore] requestImageForClipping:clipping
                                                     maxPixelSize:maxPixelSize
                                                        priority:priority
                                                      completion:completion];
}

- (void)bezelCancelImageRequest:(PastePalImageRequest *)request
{
    [request cancel];
}

- (void)togglePreviewForSelected
{
    PastePalClipping *clipping = [bezelModel selectedClipping];
    if ( clipping == nil ) {
        return;
    }
    if ( [bezel isPreviewVisible] ) {
        [bezel hidePreview];
        return;
    }
    [self presentPreviewForClipping:clipping];
}

- (void)refreshPreviewAfterSelection
{
    if ( ! [bezel isPreviewVisible] ) {
        return;
    }
    PastePalClipping *clipping = [bezelModel selectedClipping];
    // 文本/链接预览同样支持；只有图片取图失败或选中项消失时收起
    if ( clipping == nil || ![self presentPreviewForClipping:clipping] ) {
        [bezel hidePreview];
    }
}

- (BOOL)presentPreviewForClipping:(PastePalClipping *)clipping
{
    if ( clipping == nil ) {
        return NO;
    }

    NSString *text = nil;
    if ( ![clipping isImage] ) {
        text = [self previewTextForClipping:clipping];
    }
    // 图片由浮窗先查内存缓存、未命中时异步加载；文件缺失或解码失败时由异步回调收起预览，
    // 不阻塞主线程也不退化成文本占位
    [bezel showPreviewForClipping:clipping
                            image:nil
                             text:text
                          details:[self previewDetailsForClipping:clipping]
                            title:[self previewTitleForClipping:clipping]
                         favorite:[clipping isFavorite]];
    return YES;
}

- (NSString *)previewTextForClipping:(PastePalClipping *)clipping
{
    NSString *contents = [clipping contents];
    if ( [contents length] <= BezelPreviewTextMaxLength ) {
        return contents ? contents : @"";
    }
    // 按组合字符序列截断，避免切开 emoji 的组合字符或代理对
    NSRange range = [contents rangeOfComposedCharacterSequencesForRange:
                     NSMakeRange(0, BezelPreviewTextMaxLength)];
    return [contents substringWithRange:range];
}

- (NSString *)previewTitleForClipping:(PastePalClipping *)clipping
{
    if ( [clipping isImage] ) {
        NSString *title = [clipping bezelDisplayString];
        return [title length] > 0 ? title : PastePalLocalized(@"bezel.preview.imageTitle", @"Image");
    }
    if ( [clipping isLink] ) {
        return PastePalLocalized(@"bezel.preview.linkTitle", @"Link");
    }
    return PastePalLocalized(@"bezel.preview.textTitle", @"Text");
}

- (NSArray *)imageMetadataPartsForClipping:(PastePalClipping *)clipping
{
    // 尺寸、格式、大小：图片行下方的紧凑信息与预览栏共用同一份数据
    NSMutableArray *parts = [NSMutableArray array];
    if ( [clipping imagePixelWidth] > 0 && [clipping imagePixelHeight] > 0 ) {
        [parts addObject:[NSString stringWithFormat:
            PastePalLocalized(@"bezel.preview.dimensions", @"%d × %d px"),
            [clipping imagePixelWidth], [clipping imagePixelHeight]]];
    }
    NSString *format = [self formatNameForUTI:[clipping imageUTI]];
    if ( [format length] > 0 ) {
        [parts addObject:format];
    }
    if ( [clipping imageByteSize] > 0 ) {
        NSByteCountFormatter *formatter = [[[NSByteCountFormatter alloc] init] autorelease];
        [formatter setCountStyle:NSByteCountFormatterCountStyleFile];
        [parts addObject:[formatter stringFromByteCount:[clipping imageByteSize]]];
    }
    return parts;
}

- (NSArray *)previewDetailsForClipping:(PastePalClipping *)clipping
{
    NSMutableArray *details = [NSMutableArray arrayWithArray:[self imageMetadataPartsForClipping:clipping]];
    NSString *source = [clipping appLocalizedName];
    if ( [source length] > 0 ) {
        [details addObject:[NSString stringWithFormat:
            PastePalLocalized(@"bezel.preview.source", @"From %@"), source]];
    }
    if ( [clipping timestamp] > 0 ) {
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:[clipping timestamp]];
        [details addObject:[dateFormat stringFromDate:date]];
    }
    return details;
}

- (NSString *)formatNameForUTI:(NSString *)uti
{
    if ( [uti length] == 0 ) {
        return @"";
    }
    NSString *extension = [(NSString *)UTTypeCopyPreferredTagWithClass((CFStringRef)uti,
                                                                        kUTTagClassFilenameExtension) autorelease];
    if ( [extension length] > 0 ) {
        return [extension uppercaseString];
    }
    NSString *lastComponent = [[uti componentsSeparatedByString:@"."] lastObject];
    return [lastComponent uppercaseString];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
	//Create our hot key
	[self toggleMainHotKey:[NSNull null]];
}

- (NSArray *)currentStoreClippings
{
    int count = [pastePalOperator jcListCount];
    if ( count <= 0 ) {
        return [NSArray array];
    }
    return [pastePalOperator previousClippings:count containing:nil];
}

- (void)syncStackPositionWithSelection
{
    NSInteger storeIndex = [bezelModel storeIndexAtIndex:[bezelModel selectedIndex]];
    if ( storeIndex != NSNotFound ) {
        [pastePalOperator setStackPositionTo:(int)storeIndex];
    }
    // 搜索是临时视图：输入过程中选中会重置到结果顶部，
    // 不能用它覆盖该筛选真正的选中记忆；粘贴时会另行显式记录
    if ( [[bezelModel query] length] == 0 ) {
        [self rememberCurrentBezelSelection];
    }
}

// 文本用内容、图片用内容哈希作为稳定标识，store 重新加载后仍能找回同一条目
- (NSString *)bezelIdentityForClipping:(PastePalClipping *)clipping
{
    if ( clipping == nil ) {
        return nil;
    }
    if ( [clipping isImage] ) {
        NSString *hash = [clipping imageHash];
        return [hash length] > 0 ? [@"image:" stringByAppendingString:hash] : nil;
    }
    NSString *contents = [clipping contents];
    return [contents length] > 0 ? [@"text:" stringByAppendingString:contents] : nil;
}

- (void)rememberCurrentBezelSelection
{
    if ( bezelModel == nil ) {
        return;
    }
    PastePalClipping *clipping = [bezelModel selectedClipping];
    NSString *identity = [self bezelIdentityForClipping:clipping];
    if ( identity == nil ) {
        return;
    }
    // 每个筛选各记一份，浮窗内切换筛选时按各自记忆恢复
    [bezelSelectionMemory setObject:identity
                             forKey:[NSNumber numberWithInteger:(NSInteger)[bezelModel filter]]];
    // 最近一次选中用于下次唤起：即使当时在文本/图片筛选，也能在「全部」里找到它
    [lastBezelSelectionIdentity release];
    lastBezelSelectionIdentity = [identity copy];
}

- (BOOL)selectBezelClippingWithIdentity:(NSString *)identity
{
    if ( [identity length] == 0 || bezelModel == nil ) {
        return NO;
    }
    NSArray *visible = [bezelModel filteredClippings];
    for ( NSInteger i = 0; i < (NSInteger)[visible count]; i++ ) {
        PastePalClipping *clipping = [visible objectAtIndex:i];
        if ( [[self bezelIdentityForClipping:clipping] isEqualToString:identity] ) {
            [bezelModel setSelectedIndex:i];
            return YES;
        }
    }
    return NO;
}

- (BOOL)restoreBezelSelectionForFilter:(PastePalBezelFilter)filter
{
    NSString *identity = [bezelSelectionMemory objectForKey:
                          [NSNumber numberWithInteger:(NSInteger)filter]];
    return [self selectBezelClippingWithIdentity:identity];
}

- (void)switchBezelFilterBy:(NSInteger)delta
{
    if ( bezelModel == nil ) {
        return;
    }
    NSInteger current = (NSInteger)[bezelModel filter];
    NSInteger next = current + delta;
    // 左右键在首尾筛选处停住，不循环，避免误触后跳到另一端
    if ( next < (NSInteger)PastePalBezelFilterAll ) {
        next = (NSInteger)PastePalBezelFilterAll;
    }
    if ( next > (NSInteger)PastePalBezelFilterFavorites ) {
        next = (NSInteger)PastePalBezelFilterFavorites;
    }
    if ( next != current ) {
        [self bezelFilterDidChange:(PastePalBezelFilter)next];
    }
}

- (void)refreshBezelFromModel
{
    [self refreshBezelFromModelWithFirstVisibleIndex:NSNotFound];
}

- (void)refreshBezelFromModelWithFirstVisibleIndex:(NSInteger)firstVisibleIndex
{
    if ( ! isBezelDisplayed || bezelModel == nil ) {
        return;
    }
    [bezel updateWithClippings:[bezelModel filteredClippings]
                 selectedIndex:[bezelModel selectedIndex]
                         query:[bezelModel query]
                        filter:[bezelModel filter]
                    totalCount:[[bezelModel clippings] count]
             firstVisibleIndex:firstVisibleIndex];
    [self refreshPreviewAfterSelection];
}

- (void)updateBezel
{
    if ( ! isBezelDisplayed ) {
        return;
    }
    NSArray *items = [self currentStoreClippings];
    if ( bezelModel == nil ) {
        bezelModel = [[PastePalBezelModel alloc] initWithClippings:items];
    } else {
        [bezelModel reloadWithClippings:items];
    }
    if ( [bezelModel count] > 0 && [bezelModel selectedIndex] == NSNotFound ) {
        [bezelModel setSelectedIndex:0];
    }
    [self syncStackPositionWithSelection];
    [self refreshBezelFromModel];
}

- (void)showBezel
{
    bezelPasteScheduled = NO;

    [bezelModel release];
    bezelModel = [[PastePalBezelModel alloc] initWithClippings:[self currentStoreClippings]];
    // 先恢复上次筛选，再判断新复制内容在该筛选下是否可见
    [bezelModel setFilter:lastBezelFilter];

    [bezelFocusState setSticky:[[NSUserDefaults standardUserDefaults] boolForKey:@"stickyBezel"]];
    [bezelFocusState reset];
    [bezel resetForDisplay];

    isBezelDisplayed = YES;
    if ( bezelHasPendingNewClipping ) {
        bezelHasPendingNewClipping = NO;
        // 有新复制内容时优先定位最新条目：若当前筛选能看到它（同一对象），
        // 保留筛选并选中第 1 项；否则（例如停留在图片筛选时复制了文本）
        // 回到「全部」并选中第 1 项
        PastePalClipping *latest = [[bezelModel clippings] firstObject];
        PastePalClipping *firstVisible = [[bezelModel filteredClippings] firstObject];
        if ( latest != nil && firstVisible == latest ) {
            [bezelModel setSelectedIndex:0];
        } else {
            lastBezelFilter = PastePalBezelFilterAll;
            [bezelModel setFilter:PastePalBezelFilterAll];
            [bezelModel setSelectedIndex:0];
        }
    } else {
        // 没有新复制时恢复上次选中项；跨筛选时退回该筛选自己的记忆，最后兜底第 1 条
        if ( ![self selectBezelClippingWithIdentity:lastBezelSelectionIdentity] ) {
            [self restoreBezelSelectionForFilter:lastBezelFilter];
        }
        if ( [bezelModel count] > 0 && [bezelModel selectedIndex] == NSNotFound ) {
            [bezelModel setSelectedIndex:0];
        }
    }
    [self syncStackPositionWithSelection];
    [self refreshBezelFromModel];

    [bezel trueCenter];
    if ([bezel respondsToSelector:@selector(setCollectionBehavior:)])
        [bezel setCollectionBehavior:NSWindowCollectionBehaviorCanJoinAllSpaces];
    [bezel makeKeyAndOrderFront:self];
    // 窗口成为 key 后 AppKit 会重新选中搜索框；这里显式失焦，
    // 保证唤出时方向键直接切换列表，搜索框只在按 / 或点击时聚焦。
    // 自动聚焦还可能触发 begin editing 锁存，一并清掉，
    // 否则松开 ⌘ 时不会按旧行为粘贴当前条目。
    [bezel unfocusSearchField];
    [bezelFocusState reset];
}

- (void) hideBezel
{
    // 先落标志，避免 orderOut 触发的 windowDidResignKey: 递归调用 hideApp
    isBezelDisplayed = NO;
    bezelPasteScheduled = NO;
	[bezel orderOut:nil];
	[bezel resetForDisplay];
    [bezelFocusState reset];
    [bezelModel release];
    bezelModel = nil;
}

-(void)hideApp
{
	isBezelPinned = NO;
	[self hideBezel];
	[NSApp hide:self];
}

- (void) applicationWillResignActive:(NSApplication *)app; {
	// This should be hidden anyway, but just in case it's not.
	[self hideBezel];
}


- (void)hitMainHotKey:(SGHotKey *)hotKey
{
	if ( ! isBezelDisplayed ) {
		//Do NOT activate the app so focus stays on app the user is interacting with
		// 兼容旧版粘贴板行为
		//[NSApp activateIgnoringOtherApps:YES];
		if ( [[NSUserDefaults standardUserDefaults] boolForKey:@"stickyBezel"] ) {
			isBezelPinned = YES;
		}
		[self showBezel];
	} else {
        BOOL wrapsAround = [[NSUserDefaults standardUserDefaults] boolForKey:@"wraparoundBezel"];
        [self moveSelectionVerticallyByDirection:1 wrap:wrapsAround];
	}
}

- (IBAction)toggleMainHotKey:(id)sender
{
	if (mainHotKey != nil)
	{
		[[SGHotKeyCenter sharedCenter] unregisterHotKey:mainHotKey];
		[mainHotKey release];
		mainHotKey = nil;
	}
	mainHotKey = [[SGHotKey alloc] initWithIdentifier:@"mainHotKey"
											   keyCombo:[SGKeyCombo keyComboWithKeyCode:[mainRecorder keyCombo].code
																			  modifiers:[mainRecorder cocoaToCarbonFlags: [mainRecorder keyCombo].flags]]];
	[mainHotKey setName: @"Activate PastePal HotKey"]; //This is typically used by PTKeyComboPanel
	[mainHotKey setTarget: self];
	[mainHotKey setAction: @selector(hitMainHotKey:)];
	[[SGHotKeyCenter sharedCenter] registerHotKey:mainHotKey];
}

- (IBAction)setSavePreference:(id)sender
{
	// 保存策略仅影响本地自动保存，云同步移除后无需额外处理。
}

- (IBAction)selectSaveLocation:(id)sender {
	// Create and configure the panel.
	NSOpenPanel* panel = [NSOpenPanel openPanel];
	[panel retain];
	[panel setCanChooseFiles:NO];
	[panel setCanChooseDirectories:YES];
	[panel setCanCreateDirectories:YES];
	[panel setAllowsMultipleSelection:NO];
	[panel setMessage:PastePalLocalized(@"prefs.saveLocation.message", @"Select a directory.")];

	// Display the panel attached to the document's window.
	[panel beginSheetModalForWindow:prefsPanel completionHandler:^(NSInteger result){
		if (result == NSFileHandlingPanelOKButton) {
			NSURL* url = [[panel URLs] firstObject];

			[panel release];

			if (!url) { return; }

			if (sender == saveToLocationButton) {
				[[NSUserDefaults standardUserDefaults] setURL:url forKey:@"saveToLocation"];
			}
			else if (sender == autoSaveToLocationButton) {
				[[NSUserDefaults standardUserDefaults] setURL:url forKey:@"autoSaveToLocation"];
			}
			[sender setTitle:[url lastPathComponent]];
		}

	}];
}

-(IBAction)clearClippingList:(id)sender {
    int choice;
	
	[NSApp activateIgnoringOtherApps:YES];
    choice = NSRunAlertPanel(PastePalLocalized(@"alert.clear.title", @"Clear Clipping List"),
							 @"%@",
							 PastePalLocalized(@"alert.clear.clear", @"Clear"),
							 PastePalLocalized(@"common.cancel", @"Cancel"), nil,
							 PastePalLocalized(@"alert.clear.message", @"Do you want to clear all recent clippings?"));
	
    // on clear, zap the non-favorite list and redraw the menu
    if ( choice == NSAlertDefaultReturn ) {
        // 全部清除只删除未收藏条目，收藏必须保留
        [pastePalOperator clearList];
        [self updateMenu];
		if ( [[NSUserDefaults standardUserDefaults] integerForKey:@"savePreference"] >= 1 ) {
			[pastePalOperator saveEngine];
		}
		[self updateBezel];
    }
}

-(IBAction)mergeClippingList:(id)sender {
    [pastePalOperator mergeList];
    [self updateMenu];
}

- (void)updateMenu {
    dispatch_async(dispatch_get_main_queue(), ^{
    if ( !statusItem || !statusItem.isEnabled )
        return;

        [self updateMenuContaining:nil];
        // Clear the search box whenever the is reason for updateMenu to be called, since the nil call will produce non-searched results.
        [searchBox setStringValue:@""];
        [[[searchBox cell] cancelButtonCell] performClick:self];
    });
}

- (void)updateMenuContaining:(NSString*)search {
	// Use GDC to prevent concurrent modification of the menu, since that would be messy.
	dispatch_async(dispatch_get_main_queue(), ^{
		[jcMenu setMenuChangedMessagesEnabled:NO];

		NSArray *returnedClippings = [pastePalOperator previousClippings:[[NSUserDefaults standardUserDefaults] integerForKey:@"displayNum"] containing:search];

		NSArray *menuItems = [[[jcMenu itemArray] reverseObjectEnumerator] allObjects];

		NSArray *clipItems = [[returnedClippings reverseObjectEnumerator] allObjects];

		// Figure out if the number of menu items is changing and add or remove entries as necessary.
		// If we remove all of them and add all new ones, the menu won't redraw if the count is unchanged, so just reuse them by changing their title.
		int oldItems = [menuItems count]-jcMenuBaseItemsCount;
		int newItems = [clipItems count];
        DLog(@"list=%@, oldItems=%d, newItems=%d", returnedClippings, oldItems, newItems);

        for ( int i = 0; i < oldItems; i++ )
            [jcMenu removeItemAtIndex:0];

        for ( int i = 0; i < newItems; i++ )
        {
            PastePalClipping *clipping = [clipItems objectAtIndex:i];
            NSMenuItem *item;
            item = [[NSMenuItem alloc] initWithTitle:[clipping displayString]
                                              action:@selector(processMenuClippingSelection:)
                                       keyEquivalent:@""];
            [item setTarget:self];
            [item setEnabled:YES];
            // 图片条目显示 32px 缩略图；设为 16pt 以适配菜单并在 Retina 上清晰
            if ( [clipping isImage] ) {
                NSImage *thumbnail = [[pastePalOperator imageStore] thumbnailForClipping:clipping maxPixelSize:32];
                if ( thumbnail ) {
                    // 缓存里的缩略图是共享不可变对象，改尺寸必须用副本，避免影响其它调用方
                    NSImage *menuImage = [[thumbnail copy] autorelease];
                    [menuImage setSize:NSMakeSize(16, 16)];
                    [item setImage:menuImage];
                }
            }
            [jcMenu insertItem:item atIndex:0];
            // Way back in 0.2, failure to release the new item here was causing a quite atrocious memory leak.
            [item release];
        }
    });
}

-(IBAction)processMenuClippingSelection:(id)sender
{
	int index=[[sender menu] indexOfItem:sender];
	[self pasteIndexAndUpdate:index];

	if ( [[NSUserDefaults standardUserDefaults] boolForKey:@"menuSelectionPastes"] ) {
		[self performSelector:@selector(hideApp) withObject:nil];
		[self performSelector:@selector(fakeCommandV) withObject:nil afterDelay:0.2];
	}
}

-(void) setPBBlockCount:(NSNumber *)newPBBlockCount
{
    [newPBBlockCount retain];
    [pbBlockCount release];
    pbBlockCount = newPBBlockCount;
}

-(void)addClipToPasteboard:(NSString*)pbFullText
{
    NSArray *pbTypes;
    pbTypes = [NSArray arrayWithObjects:@"NSStringPboardType",NULL];

    [jcPasteboard declareTypes:pbTypes owner:NULL];

    [jcPasteboard setString:pbFullText forType:@"NSStringPboardType"];
    [self setPBBlockCount:[NSNumber numberWithInt:[jcPasteboard changeCount]]];
}

-(void)addClippingToPasteboard:(PastePalClipping *)clipping
{
    if ( [clipping isImage] ) {
        [self addImageToPasteboard:clipping];
    } else {
        [self addClipToPasteboard:[clipping contents]];
    }
}

-(void)addImageToPasteboard:(PastePalClipping *)clipping
{
    NSDictionary *representations = [[pastePalOperator imageStore] pasteboardRepresentationsForClipping:clipping];
    if ( [representations count] == 0 ) {
        DLog(@"No pasteboard representation could be generated for image");
        return;
    }

    // 固定声明顺序，让接收方优先选择无损 PNG；JPG 与 JPEG 是同一 UTI，只声明一次
    NSArray *preferredTypes = [NSArray arrayWithObjects:
                               @"public.png", @"public.tiff", @"public.jpeg", @"public.heic", nil];
    NSMutableArray *declaredTypes = [NSMutableArray arrayWithCapacity:4];
    for ( NSString *type in preferredTypes ) {
        if ( [representations objectForKey:type] ) {
            [declaredTypes addObject:type];
        }
    }

    [jcPasteboard declareTypes:declaredTypes owner:NULL];
    BOOL wroteAny = NO;
    for ( NSString *type in declaredTypes ) {
        if ( [jcPasteboard setData:[representations objectForKey:type] forType:type] ) {
            wroteAny = YES;
        }
    }

    // 至少成功写入一种格式才屏蔽轮询，避免吞掉用户接下来的真实复制
    if ( wroteAny ) {
        [self setPBBlockCount:[NSNumber numberWithInt:[jcPasteboard changeCount]]];
    }
}

- (void)setHotKeyPreferenceForRecorder:(SRRecorderControl *)aRecorder {
	if (aRecorder == mainRecorder) {
		[[NSUserDefaults standardUserDefaults] setObject:
			[NSDictionary dictionaryWithObjects:[NSArray arrayWithObjects:[NSNumber numberWithInt:[mainRecorder keyCombo].code],[NSNumber numberWithInt:[mainRecorder keyCombo].flags],nil] forKeys:[NSArray arrayWithObjects:@"keyCode",@"modifierFlags",nil]]
		forKey:@"ShortcutRecorder mainHotkey"];
	} else if (aRecorder == searchRecorder) {
		[[NSUserDefaults standardUserDefaults] setObject:
			[NSDictionary dictionaryWithObjects:[NSArray arrayWithObjects:[NSNumber numberWithInt:[searchRecorder keyCombo].code],[NSNumber numberWithInt:[searchRecorder keyCombo].flags],nil] forKeys:[NSArray arrayWithObjects:@"keyCode",@"modifierFlags",nil]]
		forKey:@"ShortcutRecorder searchHotkey"];
	}
}

- (BOOL)shortcutRecorder:(SRRecorderControl *)aRecorder isKeyCode:(NSInteger)keyCode andFlagsTaken:(NSUInteger)flags reason:(NSString **)aReason {
	return NO;
}

- (void)shortcutRecorder:(SRRecorderControl *)aRecorder keyComboDidChange:(KeyCombo)newKeyCombo {
	if (aRecorder == mainRecorder) {
		[self toggleMainHotKey: aRecorder];
	}
	// 搜索热键只需保存，下一次浮窗按键时立即生效
	[self setHotKeyPreferenceForRecorder: aRecorder];
	DLog(@"code: %ld, flags: %lu", (long)newKeyCombo.code, (unsigned long)newKeyCombo.flags);
}

- (NSString*)alertWithMessageText:(NSString*)message informationText:(NSString*)information buttonsTexts:(NSArray*)buttons {
	NSAlert *alert = [[NSAlert alloc] init];
	[alert setMessageText:message];
	[buttons enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
		[alert addButtonWithTitle:obj];
	}];
	[alert setInformativeText:information];
	NSInteger result = [alert runModal];
	[alert release];
	if ( result < NSAlertFirstButtonReturn || result >= NSAlertFirstButtonReturn + [buttons count] )
		return nil;
	return buttons[result - NSAlertFirstButtonReturn];
}

- (void)beginUpdates {
	needBezelUpdate = NO;
	needMenuUpdate = NO;
}

- (void)endUpdates {
	DLog(@"ending updates");
	if ( needBezelUpdate && isBezelDisplayed )
		[self updateBezel];
	if ( needMenuUpdate )
	{
		DLog(@"launching updateMenu");
		// Timers attach to the run loop of the process, which isn't present on all processes, so we must dispatch to the main queue to ensure we have a run loop for the timer.
		dispatch_async(dispatch_get_main_queue(), ^{
			// Menu updates need to be in NSRunLoopCommonModes to reliably happen.
			[[NSRunLoop currentRunLoop] performSelector:@selector(updateMenu) target:self argument:nil order:0 modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
		});
	}
	needBezelUpdate = needMenuUpdate = NO;
}

- (void)insertClippingAtIndex:(int)index {
	[self noteChangeAtIndex:index];
}

- (void)deleteClippingAtIndex:(int)index {
	[self noteChangeAtIndex:index];
}

- (void)reloadClippingAtIndex:(int)index {
	[self noteChangeAtIndex:index];
}

- (void)moveClippingAtIndex:(int)index toIndex:(int)newIndex {
	[self noteChangeAtIndex:index];
	[self noteChangeAtIndex:newIndex];
}

- (void)noteChangeAtIndex:(int)index {
	// Always give bezel update, since the count may need updating and the possibility of concurrent user bezel navigation and store changes make need detection risky.
	needBezelUpdate = YES;
	if ( index < [[NSUserDefaults standardUserDefaults] integerForKey:@"displayNum"] )
		needMenuUpdate = YES;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
	[pastePalOperator applicationWillTerminate];
	//Unregister our hot key (not required)
	[[SGHotKeyCenter sharedCenter] unregisterHotKey: mainHotKey];
	[mainHotKey release];
	mainHotKey = nil;
	[self hideBezel];
	[[NSDistributedNotificationCenter defaultCenter]
		removeObserver:self
        		  name:@"AppleKeyboardPreferencesChangedNotification"
				object:nil];
	[[NSDistributedNotificationCenter defaultCenter]
		removeObserver:self
				  name:@"AppleSelectedInputSourcesChangedNotification"
				object:nil];
}

- (void) dealloc {
	[bezel release];
	[srTransformer release];
    [bezelSelectionMemory release];
    [lastBezelSelectionIdentity release];
	[super dealloc];
}

@end
