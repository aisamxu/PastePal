//
//  PastePalTests.m
//  PastePalTests
//
//  基础回归测试：先锁定文本剪贴条目的显示与相等行为，
//  后续图片剪贴功能会在同一 target 中继续补充测试。
//

#import <XCTest/XCTest.h>
#import "PastePalEngine/PastePalClipping.h"

@interface PastePalTests : XCTestCase
@end

@implementation PastePalTests

- (PastePalClipping *)clippingWithContents:(NSString *)contents
{
    // 引擎代码使用 MRC，测试 target 同样关闭 ARC，返回前交给自动释放池
    return [[[PastePalClipping alloc] initWithContents:contents
                                            withType:@"NSStringPboardType"
                                   withDisplayLength:40
                                withAppLocalizedName:@"Finder"
                                    withAppBundleURL:@"/System/Library/CoreServices/Finder.app"
                                       withTimestamp:0] autorelease];
}

- (void)testDisplayStringUsesFirstLine
{
    PastePalClipping *clipping = [self clippingWithContents:@"first line\nsecond line"];
    XCTAssertEqualObjects([clipping displayString], @"first line");
}

- (void)testDisplayStringTruncatesLongLine
{
    PastePalClipping *clipping = [self clippingWithContents:@"0123456789012345678901234567890123456789ABC"];
    XCTAssertEqualObjects([clipping displayString], @"0123456789012345678901234567890123456789…");
}

- (void)testClippingsWithSameContentsAreEqual
{
    PastePalClipping *first = [self clippingWithContents:@"same content"];
    PastePalClipping *second = [self clippingWithContents:@"same content"];
    PastePalClipping *different = [self clippingWithContents:@"other content"];

    XCTAssertEqualObjects(first, second);
    XCTAssertNotEqualObjects(first, different);
}

- (void)testMetadataIsRetained
{
    PastePalClipping *clipping = [self clippingWithContents:@"metadata"];
    XCTAssertEqualObjects([clipping type], @"NSStringPboardType");
    XCTAssertEqualObjects([clipping appLocalizedName], @"Finder");
    XCTAssertEqualObjects([clipping appBundleURL], @"/System/Library/CoreServices/Finder.app");
}

- (void)testRuntimeIdentifierIsUniqueAndStable
{
    PastePalClipping *first = [self clippingWithContents:@"same content"];
    PastePalClipping *second = [self clippingWithContents:@"same content"];
    PastePalClipping *image = [[[PastePalClipping alloc] initWithImageHash:@"hash"
                                                                    file:@"image.png"
                                                                     uti:@"public.png"
                                                              pixelWidth:10
                                                             pixelHeight:10
                                                                byteSize:100
                                                           displayString:@"Image 10×10 · PNG · 100 B"
                                                       appLocalizedName:@"Preview"
                                                          appBundleURL:@"file:///Applications/Preview.app"
                                                              timestamp:0] autorelease];

    // 运行时 ID 非零、进程内唯一，内容相同的条目也各有不同 ID
    XCTAssertNotEqual([first identifier], 0ULL);
    XCTAssertNotEqual([first identifier], [second identifier]);
    XCTAssertNotEqual([first identifier], [image identifier]);

    // 内容变化不影响 ID；多次读取保持稳定
    unsigned long long firstID = [first identifier];
    [first setContents:@"changed content"];
    [first setFavorite:YES];
    XCTAssertEqual([first identifier], firstID);
    XCTAssertEqual([first identifier], firstID);
}

@end
