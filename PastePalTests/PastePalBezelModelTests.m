//
//  PastePalBezelModelTests.m
//  PastePalTests
//
//  浮窗纯逻辑测试：筛选、搜索、链接识别、导航、可见序号映射与高亮。
//

#import <XCTest/XCTest.h>
#import "PastePalEngine/PastePalBezelModel.h"
#import "PastePalEngine/PastePalClipping.h"
#import "PastePalEngine/PastePalClipping+Bezel.h"

@interface PastePalBezelModelTests : XCTestCase
@end

@implementation PastePalBezelModelTests

- (PastePalClipping *)textClipping:(NSString *)contents app:(NSString *)app
{
    return [[[PastePalClipping alloc] initWithContents:contents
                                             withType:@"NSStringPboardType"
                                    withDisplayLength:40
                                  withAppLocalizedName:app
                                     withAppBundleURL:@"file:///Applications/Test.app"
                                        withTimestamp:0] autorelease];
}

- (PastePalClipping *)imageClipping:(NSString *)display
{
    return [[[PastePalClipping alloc] initWithImageHash:@"hash"
                                                   file:@"image.png"
                                                    uti:@"public.png"
                                             pixelWidth:100
                                            pixelHeight:80
                                               byteSize:2048
                                          displayString:display
                                      appLocalizedName:@"Preview"
                                         appBundleURL:@"file:///Applications/Preview.app"
                                             timestamp:0] autorelease];
}

- (NSArray *)sampleClippings
{
    return [NSArray arrayWithObjects:
            [self textClipping:@"https://example.com/path" app:@"Safari"],
            [self textClipping:@"Hello World" app:@"Notes"],
            [self imageClipping:@"Image 100×80 · PNG · 2 KB"],
            [self textClipping:@"hello again" app:@"Xcode"],
            [self textClipping:@"plain text" app:@"Terminal"],
            nil];
}

- (void)testInitSelectsFirstFilteredItem
{
    PastePalBezelModel *model = [[[PastePalBezelModel alloc] initWithClippings:[self sampleClippings]] autorelease];
    XCTAssertEqual([model count], 5);
    XCTAssertEqual([model selectedIndex], 0);
    XCTAssertEqualObjects([[model selectedClipping] contents], @"https://example.com/path");
}

- (void)testFilterByKindAndLinks
{
    NSArray *sample = [self sampleClippings];
    // 收藏是条目属性：只把链接和图片标记为收藏
    [[sample objectAtIndex:0] setFavorite:YES];
    [[sample objectAtIndex:2] setFavorite:YES];
    PastePalBezelModel *model = [[[PastePalBezelModel alloc] initWithClippings:sample] autorelease];

    [model setFilter:PastePalBezelFilterText];
    XCTAssertEqual([model count], 4);
    XCTAssertFalse([[model clippingAtIndex:0] isImage]);

    [model setFilter:PastePalBezelFilterImages];
    XCTAssertEqual([model count], 1);
    XCTAssertTrue([[model clippingAtIndex:0] isImage]);

    [model setFilter:PastePalBezelFilterLinks];
    XCTAssertEqual([model count], 1);
    XCTAssertEqualObjects([[model clippingAtIndex:0] contents], @"https://example.com/path");

    // 收藏筛选直接在唯一时间线上按 isFavorite 过滤
    [model setFilter:PastePalBezelFilterFavorites];
    XCTAssertEqual([model count], 2);
    XCTAssertTrue([[model clippingAtIndex:0] isFavorite]);
    XCTAssertTrue([[model clippingAtIndex:1] isFavorite]);
    XCTAssertTrue([[model clippingAtIndex:1] isImage]);
}

- (void)testSearchMatchesContentsAndAppNameCaseInsensitively
{
    PastePalBezelModel *model = [[[PastePalBezelModel alloc] initWithClippings:[self sampleClippings]] autorelease];

    [model setQuery:@"HELLO"];
    XCTAssertEqual([model count], 2);
    XCTAssertEqual([model selectedIndex], 0);

    [model setQuery:@"safari"];
    XCTAssertEqual([model count], 1);
    XCTAssertEqualObjects([[model selectedClipping] appLocalizedName], @"Safari");

    [model setQuery:@"png"];
    XCTAssertEqual([model count], 1);
    XCTAssertTrue([[model selectedClipping] isImage]);

    [model setQuery:@"no such item"];
    XCTAssertEqual([model count], 0);
    XCTAssertEqual([model selectedIndex], NSNotFound);
    XCTAssertNil([model selectedClipping]);
}

- (void)testClearQueryRestoresSelection
{
    PastePalBezelModel *model = [[[PastePalBezelModel alloc] initWithClippings:[self sampleClippings]] autorelease];
    [model setSelectedIndex:4];
    [model setFirstVisibleIndex:3];

    [model setQuery:@"hello"];
    XCTAssertEqual([model selectedIndex], 0);
    XCTAssertEqual([model firstVisibleIndex], 0);

    [model clearQueryRestoringSelection];
    XCTAssertEqual([model count], 5);
    XCTAssertEqual([model selectedIndex], 4);
    XCTAssertEqual([model firstVisibleIndex], 3);

    // 再次搜索再清空，仍应恢复最新一次搜索前的位置
    [model setSelectedIndex:1];
    [model setQuery:@"plain"];
    [model clearQueryRestoringSelection];
    XCTAssertEqual([model selectedIndex], 1);
}

- (void)testNavigationClampsAndWraps
{
    PastePalBezelModel *model = [[[PastePalBezelModel alloc] initWithClippings:[self sampleClippings]] autorelease];

    // 已在第一条，向上移动不循环时应保持原地并返回 NO
    XCTAssertFalse([model moveSelectionBy:-1 wrap:NO]);
    XCTAssertEqual([model selectedIndex], 0);
    XCTAssertFalse([model moveSelectionBy:-1 wrap:NO]);

    XCTAssertTrue([model moveSelectionBy:-1 wrap:YES]);
    XCTAssertEqual([model selectedIndex], 4);
    XCTAssertTrue([model moveSelectionBy:1 wrap:YES]);
    XCTAssertEqual([model selectedIndex], 0);

    XCTAssertTrue([model moveSelectionToLast]);
    XCTAssertEqual([model selectedIndex], 4);
    XCTAssertFalse([model moveSelectionToLast]);
    XCTAssertTrue([model moveSelectionToFirst]);
    XCTAssertEqual([model selectedIndex], 0);

    XCTAssertTrue([model pageSelectionBy:2 wrap:YES]);
    XCTAssertEqual([model selectedIndex], 2);
    XCTAssertTrue([model pageSelectionBy:10 wrap:YES]);
    XCTAssertEqual([model selectedIndex], 4);
}

- (void)testImageGridVerticalNavigationMovesItemByItem
{
    NSMutableArray *images = [NSMutableArray array];
    for (NSInteger i = 0; i < 6; i++) {
        [images addObject:[self imageClipping:[NSString stringWithFormat:@"Image %ld", (long)i]]];
    }
    PastePalBezelModel *model = [[[PastePalBezelModel alloc] initWithClippings:images] autorelease];
    [model setFilter:PastePalBezelFilterImages];
    XCTAssertEqual([model count], 6);
    XCTAssertEqual([model selectedIndex], 0);

    // 两列网格按索引顺序逐项向下：0→1→2→3→4→5，可到达右列
    for (NSInteger expected = 1; expected < 6; expected++) {
        XCTAssertTrue([model moveSelectionVerticallyByDirection:1 wrap:NO]);
        XCTAssertEqual([model selectedIndex], expected);
    }
    XCTAssertFalse([model moveSelectionVerticallyByDirection:1 wrap:NO]);
    XCTAssertEqual([model selectedIndex], 5);

    for (NSInteger expected = 4; expected >= 0; expected--) {
        XCTAssertTrue([model moveSelectionVerticallyByDirection:-1 wrap:NO]);
        XCTAssertEqual([model selectedIndex], expected);
    }
    XCTAssertFalse([model moveSelectionVerticallyByDirection:-1 wrap:NO]);

    // 循环模式首尾相连
    XCTAssertTrue([model moveSelectionVerticallyByDirection:-1 wrap:YES]);
    XCTAssertEqual([model selectedIndex], 5);
    XCTAssertTrue([model moveSelectionVerticallyByDirection:1 wrap:YES]);
    XCTAssertEqual([model selectedIndex], 0);

    // 0 方向不产生移动
    XCTAssertFalse([model moveSelectionVerticallyByDirection:0 wrap:YES]);
    XCTAssertEqual([model selectedIndex], 0);
}

- (void)testVerticalNavigationFollowsFilteredOrder
{
    NSArray *sample = [self sampleClippings];
    PastePalBezelModel *model = [[[PastePalBezelModel alloc] initWithClippings:sample] autorelease];

    // All 筛选下逐项移动，经过图片条目
    XCTAssertTrue([model moveSelectionVerticallyByDirection:1 wrap:NO]);
    XCTAssertEqual([model selectedIndex], 1);
    XCTAssertTrue([model moveSelectionVerticallyByDirection:1 wrap:NO]);
    XCTAssertEqual([model selectedIndex], 2);
    XCTAssertTrue([[model selectedClipping] isImage]);
    XCTAssertTrue([model moveSelectionVerticallyByDirection:-1 wrap:NO]);
    XCTAssertEqual([model selectedIndex], 1);

    // Images 筛选下只有一张图，无法继续移动
    [model setFilter:PastePalBezelFilterImages];
    XCTAssertEqual([model count], 1);
    XCTAssertEqual([model selectedIndex], 0);
    XCTAssertFalse([model moveSelectionVerticallyByDirection:1 wrap:NO]);
    XCTAssertFalse([model moveSelectionVerticallyByDirection:-1 wrap:NO]);

    // 搜索过滤后也按筛选结果的索引逐项移动
    [model setFilter:PastePalBezelFilterAll];
    [model setQuery:@"hello"];
    XCTAssertEqual([model count], 2);
    XCTAssertTrue([model moveSelectionVerticallyByDirection:1 wrap:NO]);
    XCTAssertEqual([model selectedIndex], 1);
    XCTAssertTrue([model moveSelectionVerticallyByDirection:-1 wrap:NO]);
    XCTAssertEqual([model selectedIndex], 0);
}

- (void)testVisibleSlotMapsToStoreIndex
{
    PastePalBezelModel *model = [[[PastePalBezelModel alloc] initWithClippings:[self sampleClippings]] autorelease];
    [model setFilter:PastePalBezelFilterText];

    XCTAssertEqual([model storeIndexAtIndex:0], 0);
    XCTAssertEqual([model storeIndexAtIndex:1], 1);
    XCTAssertEqual([model storeIndexAtIndex:2], 3);

    XCTAssertEqual([model storeIndexForVisibleSlot:0 fromFirstVisible:1], 1);
    XCTAssertEqual([model storeIndexForVisibleSlot:2 fromFirstVisible:1], 4);
    XCTAssertEqual([model storeIndexForVisibleSlot:9 fromFirstVisible:0], NSNotFound);
    XCTAssertEqual([model storeIndexForVisibleSlot:-1 fromFirstVisible:0], NSNotFound);
}

- (void)testReloadPreservesSelectedObject
{
    NSMutableArray *clippings = [NSMutableArray arrayWithArray:[self sampleClippings]];
    PastePalBezelModel *model = [[[PastePalBezelModel alloc] initWithClippings:clippings] autorelease];
    [model setSelectedIndex:2];
    PastePalClipping *selected = [model selectedClipping];

    // 删除当前选中项：刷新后应退回到夹取后的位置，而不是崩溃
    [clippings removeObjectAtIndex:0];
    [model reloadWithClippings:clippings];
    XCTAssertEqual([model selectedIndex], 1);
    XCTAssertTrue([model selectedClipping] == selected);

    // 选中项被删除时按原下标夹取（删除第 2 条后，原位置由下一条补上）
    [clippings removeObject:selected];
    [model reloadWithClippings:clippings];
    XCTAssertEqual([model selectedIndex], 1);
    XCTAssertTrue([model selectedClipping] != nil);
}

- (void)testHighlightRangesAreNonOverlapping
{
    PastePalBezelModel *model = [[[PastePalBezelModel alloc] initWithClippings:[self sampleClippings]] autorelease];
    [model setQuery:@"hello"];

    NSArray *ranges = [model highlightRangesForQueryInString:@"Hello hello HELLO"];
    XCTAssertEqual([ranges count], 3);
    NSUInteger expectedLocations[3] = {0, 6, 12};
    for (NSUInteger i = 0; i < [ranges count]; i++) {
        NSRange range = [[ranges objectAtIndex:i] rangeValue];
        XCTAssertEqual(range.location, expectedLocations[i]);
        XCTAssertEqual(range.length, 5);
    }

    NSArray *chinese = [model highlightRangesForQueryInString:@"无关内容"];
    XCTAssertEqual([chinese count], 0);
}

- (void)testLinkDetection
{
    XCTAssertTrue([[self textClipping:@"https://example.com" app:@"Safari"] isLink]);
    XCTAssertTrue([[self textClipping:@"  HTTP://EXAMPLE.COM  " app:@"Safari"] isLink]);
    XCTAssertFalse([[self textClipping:@"http://example.com extra words" app:@"Safari"] isLink]);
    XCTAssertFalse([[self textClipping:@"https://" app:@"Safari"] isLink]);
    XCTAssertFalse([[self textClipping:@"ftp://example.com" app:@"Safari"] isLink]);
    XCTAssertFalse([[self textClipping:@"plain text" app:@"Safari"] isLink]);
    XCTAssertFalse([[self imageClipping:@"Image 100×80 · PNG · 2 KB"] isLink]);
}

- (void)testBezelDisplayStringUsesFirstNonEmptyLine
{
    // 多行文本在首行末尾加省略号，提示还有未显示的内容
    PastePalClipping *clipping = [self textClipping:@"\n  \nFirst   line\nsecond line" app:@"Notes"];
    XCTAssertEqualObjects([clipping bezelDisplayString], @"First line…");

    // 单行文本（含末尾空行）不应出现省略号
    PastePalClipping *single = [self textClipping:@"Only line\n  \n" app:@"Notes"];
    XCTAssertEqualObjects([single bezelDisplayString], @"Only line");

    PastePalClipping *image = [self imageClipping:@"Image 100×80 · PNG · 2 KB"];
    XCTAssertEqualObjects([image bezelDisplayString], @"Image 100×80 · PNG · 2 KB");
}

@end
