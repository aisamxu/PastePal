//
//  PastePalBezelFocusStateTests.m
//  PastePalTests
//
//  focus latch 生命周期测试：搜索锁存必须保持到粘贴/关闭，sticky 模式不误触发。
//

#import <XCTest/XCTest.h>
#import "PastePalEngine/PastePalBezelFocusState.h"

@interface PastePalBezelFocusStateTests : XCTestCase
@end

@implementation PastePalBezelFocusStateTests

- (void)testNormalReleasePastes
{
    PastePalBezelFocusState *state = [[[PastePalBezelFocusState alloc] initWithSticky:NO] autorelease];
    XCTAssertTrue([state shouldPasteOnModifierRelease]);
    XCTAssertFalse([state isLatched]);
}

- (void)testSearchFocusLatchesUntilReset
{
    PastePalBezelFocusState *state = [[[PastePalBezelFocusState alloc] initWithSticky:NO] autorelease];
    [state beginSearchFocus];
    XCTAssertTrue([state isLatched]);
    XCTAssertFalse([state shouldPasteOnModifierRelease]);

    // 清空搜索不重置 latch，只有粘贴/关闭才调用 reset
    [state reset];
    XCTAssertFalse([state isLatched]);
    XCTAssertTrue([state shouldPasteOnModifierRelease]);
}

- (void)testStickyNeverPastesOnRelease
{
    PastePalBezelFocusState *state = [[[PastePalBezelFocusState alloc] initWithSticky:YES] autorelease];
    [state beginSearchFocus];
    XCTAssertFalse([state shouldPasteOnModifierRelease]);

    // sticky 模式下 beginSearchFocus 不需要额外锁存
    XCTAssertFalse([state isLatched]);
    [state reset];
    XCTAssertFalse([state shouldPasteOnModifierRelease]);
}

- (void)testSetStickyUpdatesBehavior
{
    PastePalBezelFocusState *state = [[[PastePalBezelFocusState alloc] initWithSticky:NO] autorelease];
    [state setSticky:YES];
    XCTAssertFalse([state shouldPasteOnModifierRelease]);
    [state setSticky:NO];
    XCTAssertTrue([state shouldPasteOnModifierRelease]);
}

@end
