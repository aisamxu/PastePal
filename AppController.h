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

#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import "BezelWindow.h"
#import "SRRecorderControl.h"
#import "SRKeyCodeTransformer.h"
#import "PastePalOperator.h"
#import "SGHotKey.h"

@class SGHotKey;
@class PastePalBezelModel;
@class PastePalBezelFocusState;

@interface AppController : NSObject <NSMenuDelegate, NSApplicationDelegate, PastePalStoreDelegate, PastePalOperatorDelegate, BezelWindowDelegate> {
    BezelWindow					*bezel;
	SGHotKey					*mainHotKey;
	IBOutlet SRRecorderControl	*mainRecorder;
	SRRecorderControl			*searchRecorder;
	IBOutlet NSPanel			*prefsPanel;
	IBOutlet NSTextView			*acknowledgementsView;
	IBOutlet NSBox			  *appearancePanel;
	int							mainHotkeyModifiers;
	SRKeyCodeTransformer        *srTransformer;
	BOOL						isBezelDisplayed;
	BOOL						isBezelPinned; // stickyBezel 打开时为 YES，窗口失焦不自动关闭
	// 一次浮窗会话只允许粘贴一次，防止重复的修饰键释放事件造成双粘贴
	BOOL						bezelPasteScheduled;
	NSString					*currentKeycodeCharacter;
    NSDateFormatter*            dateFormat;

    PastePalOperator				*pastePalOperator;
    PastePalBezelModel           *bezelModel;
    PastePalBezelFocusState      *bezelFocusState;
    // 浮窗按筛选分别记住上次选中的条目；lastBezelSelectionIdentifier 供下次唤起时恢复
    NSMutableDictionary          *bezelSelectionMemory;
    NSNumber                     *lastBezelSelectionIdentifier;
    // 上次使用的筛选（仅在本次运行内保留）；下次唤起若无新复制则恢复
    PastePalBezelFilter          lastBezelFilter;
    // 复制事件到达后置位：下次唤起必须定位到最新条目，而不是上次选中项
    BOOL                         bezelHasPendingNewClipping;
    // 「浮窗」偏好页控件，恢复默认设置时需要直接更新
    NSSegmentedControl          *bezelTruncationControl;
    NSSegmentedControl          *bezelRowDensityControl;
    NSButton                    *bezelSourceIconCheckbox;
    NSButton                    *bezelAutoScrollCheckbox;

    // Status item -- the little icon in the menu bar
    NSStatusItem *statusItem;
    NSString *statusItemText;
    NSImage *statusItemImage;
    
    IBOutlet NSTextField *savingSectionLabel;
    IBOutlet NSTextField *saveFromBezelToLabel;
    IBOutlet NSTextField *forgottenItemLabel;
    IBOutlet NSButton *forgottenFavoritesCheckbox;
    IBOutlet NSButton *forgottenClippingsCheckbox;
    IBOutlet NSButton *saveToLocationButton;
    IBOutlet NSButton *autoSaveToLocationButton;
    // The menu attatched to same
    IBOutlet NSMenu *jcMenu;
    int jcMenuBaseItemsCount;
    IBOutlet NSSearchField *searchBox;
    NSResponder *menuFirstResponder;
    dispatch_queue_t menuQueue;
    NSRunningApplication *currentRunningApplication;
    IBOutlet NSSlider * heightSlider;
    IBOutlet NSSlider * widthSlider;
    
    // A timer which will let us check the pasteboard;
    // this should default to every .5 seconds but be user-configurable
    NSTimer *pollPBTimer;
    // We want an interface to the pasteboard
    NSPasteboard *jcPasteboard;
    // Track the clipboard count so we only act when its contents change
    NSNumber *pbCount;
    //stores PasteboardCount for internal PastePal pasteboard actions so they don't trigger any events
    NSNumber *pbBlockCount;
    //Preferences
	NSDictionary *standardPreferences;
    int jcDisplayNum;
	BOOL needBezelUpdate;
	BOOL needMenuUpdate;
}

+ (BOOL)isAppSandboxed;

// Basic functionality
-(void) pollPB:(NSTimer *)timer;
-(void) addClipToPasteboard:(NSString*)pbFullText;
-(void) setPBBlockCount:(NSNumber *)newPBBlockCount;
-(void) hideApp;
-(void) fakeCommandV;
-(IBAction)clearClippingList:(id)sender;
-(IBAction)mergeClippingList:(id)sender;
-(void)controlTextDidChange:(NSNotification *)aNotification;
-(BOOL)control:(NSControl *)control textView:(NSTextView *)fieldEditor doCommandBySelector:(SEL)commandSelector;
-(IBAction)searchItems:(id)sender;

// Hotkey related
-(void)hitMainHotKey:(SGHotKey *)hotKey;

// Bezel related
-(void) updateBezel;
-(void) showBezel;
-(void) hideBezel;
-(void) processBezelKeyDown:(NSEvent *)theEvent;
-(BOOL) processBezelKeyEquivalent:(NSEvent *)theEvent;
-(void) metaKeysReleased;
-(void) windowDidResignKey:(NSNotification *)notification;
-(void) bezelFilterDidChange:(PastePalBezelFilter)filter;
-(void) bezelQueryDidChange:(NSString *)query;
-(void) bezelSearchFieldDidBeginEditing;
-(void) bezelSearchMoveBy:(NSInteger)delta;
-(void) bezelSearchPageBy:(NSInteger)rows;
-(void) bezelSearchCommit;
-(void) bezelSearchCancel;
-(void) bezelDidSelectIndex:(NSInteger)index;
-(void) bezelDidActivateIndex:(NSInteger)index;
-(void) bezelPreviewDidRequestPaste;
-(void) bezelPreviewDidRequestFavorite;
-(void) bezelPreviewDidRequestDelete;
-(void) bezelPreviewDidRequestClose;
-(NSImage *) bezelCachedImageForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize;
-(PastePalImageRequest *) bezelRequestImageForClipping:(PastePalClipping *)clipping
                                          maxPixelSize:(NSInteger)maxPixelSize
                                             priority:(PastePalImageRequestPriority)priority
                                           completion:(PastePalImageCompletionBlock)completion;
-(void) bezelCancelImageRequest:(PastePalImageRequest *)request;

// Menu related
-(void) updateMenu;
-(IBAction) processMenuClippingSelection:(id)sender;
-(IBAction) activateAndOrderFrontStandardAboutPanel:(id)sender;

// Preference related
-(IBAction) showPreferencePanel:(id)sender;
-(IBAction) setRememberNumPref:(id)sender;
-(IBAction) setDisplayNumPref:(id)sender;
-(IBAction) setBezelAlpha:(id)sender;
-(IBAction) setBezelAppearance:(id)sender;
-(IBAction) switchMenuIcon:(id)sender;
-(IBAction) toggleLoadOnStartup:(id)sender;
-(IBAction) toggleMainHotKey:(id)sender;
-(IBAction) setSavePreference:(id)sender;
-(void) setHotKeyPreferenceForRecorder:(SRRecorderControl *)aRecorder;

@end
