//
//  PastePalImageStoreTests.m
//  PastePalTests
//
//  图片落盘、去重、缩略图、粘贴格式与孤儿清扫的单元测试。
//

#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import "PastePalEngine/PastePalImageStore.h"
#import "PastePalEngine/PastePalClipping.h"

// 用 CoreGraphics 生成纯色 PNG，避免依赖测试资源文件
static NSData *PastePalTestPNGData(int width, int height, CGFloat red, CGFloat green, CGFloat blue)
{
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, (size_t)width, (size_t)height, 8, 0, colorSpace,
                                                 (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(colorSpace);
    if (context == NULL) {
        return nil;
    }
    CGContextSetRGBFillColor(context, red, green, blue, 1.0);
    CGContextFillRect(context, CGRectMake(0, 0, width, height));
    // 叠加逐像素噪点，避免纯色 PNG 被压得过小，容量/上限测试才有意义
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            CGFloat fx = (CGFloat)((x * 37 + y * 17 + (int)(red * 255)) % 256) / 255.0;
            CGFloat fy = (CGFloat)((x * 11 + y * 29 + (int)(green * 255)) % 256) / 255.0;
            CGFloat fz = (CGFloat)((x * 23 + y * 41 + (int)(blue * 255)) % 256) / 255.0;
            CGContextSetRGBFillColor(context, fx, fy, fz, 1.0);
            CGContextFillRect(context, CGRectMake(x, y, 1, 1));
        }
    }
    CGImageRef cgImage = CGBitmapContextCreateImage(context);
    CGContextRelease(context);

    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData((CFMutableDataRef)data, CFSTR("public.png"), 1, NULL);
    if (destination == NULL) {
        CGImageRelease(cgImage);
        return nil;
    }
    CGImageDestinationAddImage(destination, cgImage, NULL);
    BOOL succeeded = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    CGImageRelease(cgImage);
    return succeeded ? data : nil;
}

// 用 CoreGraphics 生成指定像素尺寸的 +1 所有权 CGImageRef，供测试解码器注入
static CGImageRef PastePalTestCreateCGImage(int width, int height, CGFloat red, CGFloat green, CGFloat blue)
{
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, (size_t)width, (size_t)height, 8, 0, colorSpace,
                                                 (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(colorSpace);
    if (context == NULL) {
        return NULL;
    }
    CGContextSetRGBFillColor(context, red, green, blue, 1.0);
    CGContextFillRect(context, CGRectMake(0, 0, width, height));
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return image;
}

@interface PastePalImageStoreTests : XCTestCase {
    NSString *tempDirectory;
    PastePalImageStore *imageStore;
}
@end

@implementation PastePalImageStoreTests

- (void)setUp
{
    [super setUp];
    // 每个测试使用独立临时目录，绝不写入真实的 Application Support
    tempDirectory = [[NSTemporaryDirectory() stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"PastePalTests-%@", [[NSUUID UUID] UUIDString]]] retain];
    imageStore = [[PastePalImageStore alloc] initWithRootDirectory:tempDirectory];
}

- (void)tearDown
{
    [[NSFileManager defaultManager] removeItemAtPath:tempDirectory error:NULL];
    [imageStore release];
    imageStore = nil;
    [tempDirectory release];
    tempDirectory = nil;
    [super tearDown];
}

- (PastePalClipping *)clippingForData:(NSData *)data file:(NSString *)file
{
    NSString *hash = [PastePalImageStore sha256HexForData:data];
    return [[[PastePalClipping alloc] initWithImageHash:hash
                                                 file:file
                                                  uti:@"public.png"
                                           pixelWidth:1
                                          pixelHeight:1
                                             byteSize:(NSInteger)[data length]
                                        displayString:@"Image"
                                    appLocalizedName:@"Tests"
                                       appBundleURL:nil
                                           timestamp:0] autorelease];
}

- (void)testSHA256MatchesKnownVector
{
    NSData *data = [@"abc" dataUsingEncoding:NSUTF8StringEncoding];
    XCTAssertEqualObjects([PastePalImageStore sha256HexForData:data],
                          @"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
}

- (void)testUTIExtensionMapping
{
    XCTAssertEqualObjects([PastePalImageStore fileExtensionForUTI:@"public.png"], @"png");
    XCTAssertEqualObjects([PastePalImageStore fileExtensionForUTI:@"public.tiff"], @"tiff");
    XCTAssertEqualObjects([PastePalImageStore fileExtensionForUTI:@"public.jpeg"], @"jpeg");
    XCTAssertEqualObjects([PastePalImageStore fileExtensionForUTI:@"public.heic"], @"heic");
    // 未知类型也要有稳定扩展名
    XCTAssertEqualObjects([PastePalImageStore fileExtensionForUTI:@"com.example.unknown"], @"img");
}

- (void)testPixelSizeForPNGData
{
    NSData *data = PastePalTestPNGData(7, 3, 1.0, 0.0, 0.0);
    XCTAssertNotNil(data);

    int width = 0;
    int height = 0;
    XCTAssertTrue([PastePalImageStore pixelSizeForImageData:data width:&width height:&height]);
    XCTAssertEqual(width, 7);
    XCTAssertEqual(height, 3);

    // 非图片数据必须安全返回 NO
    XCTAssertFalse([PastePalImageStore pixelSizeForImageData:[@"not an image" dataUsingEncoding:NSUTF8StringEncoding]
                                                       width:&width
                                                      height:&height]);
}

- (void)testSaveDataIsIdempotentAndReadable
{
    NSData *data = PastePalTestPNGData(4, 4, 0.0, 1.0, 0.0);
    XCTAssertNotNil(data);
    NSString *hash = [PastePalImageStore sha256HexForData:data];

    NSError *error = nil;
    NSString *file = [imageStore saveData:data hash:hash uti:@"public.png" error:&error];
    XCTAssertEqualObjects(file, [hash stringByAppendingString:@".png"]);
    XCTAssertNil(error);
    XCTAssertTrue([imageStore fileExistsForImageFile:file]);

    // 相同 hash 再写一次应复用同一文件
    NSString *again = [imageStore saveData:data hash:hash uti:@"public.png" error:&error];
    XCTAssertEqualObjects(again, file);

    PastePalClipping *clipping = [self clippingForData:data file:file];
    XCTAssertEqualObjects([imageStore dataForClipping:clipping], data);
    XCTAssertEqualObjects([imageStore pathForImageFile:file],
                          [tempDirectory stringByAppendingPathComponent:file]);
}

- (void)testThumbnailRespectsMaxPixelSize
{
    NSData *data = PastePalTestPNGData(40, 20, 0.0, 0.0, 1.0);
    NSError *error = nil;
    NSString *file = [imageStore saveData:data
                                     hash:[PastePalImageStore sha256HexForData:data]
                                      uti:@"public.png"
                                    error:&error];
    XCTAssertNotNil(file);

    PastePalClipping *clipping = [self clippingForData:data file:file];
    NSImage *thumbnail = [imageStore thumbnailForClipping:clipping maxPixelSize:8];
    XCTAssertNotNil(thumbnail);
    // 40x20 等比缩放到最大边 8，宽应为 8、高为 4
    XCTAssertLessThanOrEqual(thumbnail.size.width, 8.0);
    XCTAssertLessThanOrEqual(thumbnail.size.height, 8.0);
}

- (void)testPasteboardRepresentationsAreDecodable
{
    NSData *data = PastePalTestPNGData(6, 6, 0.5, 0.5, 0.5);
    NSError *error = nil;
    NSString *file = [imageStore saveData:data
                                     hash:[PastePalImageStore sha256HexForData:data]
                                      uti:@"public.png"
                                    error:&error];
    PastePalClipping *clipping = [self clippingForData:data file:file];

    NSDictionary *representations = [imageStore pasteboardRepresentationsForClipping:clipping];
    XCTAssertNotNil(representations);
    // 原 PNG 数据应直接复用，TIFF 必须能从原图生成
    XCTAssertEqualObjects([representations objectForKey:@"public.png"], data);
    XCTAssertNotNil([representations objectForKey:@"public.tiff"]);

    for (NSString *uti in representations) {
        NSData *encoded = [representations objectForKey:uti];
        CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)encoded, NULL);
        XCTAssertTrue(source != NULL, @"Format %@ should decode", uti);
        if (source != NULL) {
            CFRelease(source);
        }
    }
}

- (void)testSweepDeletesOnlyUnreferencedImageFiles
{
    NSData *keptData = PastePalTestPNGData(5, 5, 1.0, 0.0, 0.0);
    NSData *orphanData = PastePalTestPNGData(5, 5, 0.0, 0.0, 1.0);
    NSString *keptFile = [imageStore saveData:keptData
                                         hash:[PastePalImageStore sha256HexForData:keptData]
                                          uti:@"public.png"
                                        error:NULL];
    NSString *orphanFile = [imageStore saveData:orphanData
                                           hash:[PastePalImageStore sha256HexForData:orphanData]
                                            uti:@"public.png"
                                          error:NULL];
    XCTAssertNotNil(keptFile);
    XCTAssertNotNil(orphanFile);

    // 目录中的非 hash 文件与隐藏文件不属于清扫范围
    NSString *notesPath = [tempDirectory stringByAppendingPathComponent:@"notes.txt"];
    NSString *hiddenPath = [tempDirectory stringByAppendingPathComponent:@".DS_Store"];
    [[@"keep me" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:notesPath atomically:YES];
    [[NSData data] writeToFile:hiddenPath atomically:YES];

    NSString *keptHash = [PastePalImageStore sha256HexForData:keptData];
    [imageStore deleteUnreferencedFilesKeepingHashes:[NSSet setWithObject:keptHash] olderThan:0];

    XCTAssertTrue([imageStore fileExistsForImageFile:keptFile]);
    XCTAssertFalse([imageStore fileExistsForImageFile:orphanFile]);
    XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:notesPath]);
    XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:hiddenPath]);
}

#pragma mark - 异步图片请求

- (void)testAsyncRequestMissDecodesOnBackgroundAndCaches
{
    NSData *data = PastePalTestPNGData(40, 20, 0.2, 0.6, 0.9);
    NSError *error = nil;
    NSString *file = [imageStore saveData:data
                                     hash:[PastePalImageStore sha256HexForData:data]
                                      uti:@"public.png"
                                    error:&error];
    XCTAssertNotNil(file);
    PastePalClipping *clipping = [self clippingForData:data file:file];

    // 未命中缓存：应走异步解码，completion 必须回到主线程
    __block BOOL returned = NO;
    __block BOOL callbackOnMainThread = NO;
    __block BOOL callbackAfterReturn = NO;
    __block NSImage *receivedImage = nil;
    XCTestExpectation *expectation = [self expectationWithDescription:@"异步解码完成"];
    PastePalImageRequest *request = [imageStore requestImageForClipping:clipping
                                                           maxPixelSize:8
                                                              priority:PastePalImageRequestPriorityLow
                                                            completion:^(NSImage *image) {
        callbackOnMainThread = [[NSThread currentThread] isMainThread];
        callbackAfterReturn = returned;
        if (image != nil) {
            receivedImage = [image retain];
        }
        [expectation fulfill];
    }];
    returned = YES;
    XCTAssertNotNil(request);

    [self waitForExpectationsWithTimeout:5.0 handler:nil];

    XCTAssertTrue(callbackOnMainThread);
    XCTAssertTrue(callbackAfterReturn);
    XCTAssertNotNil(receivedImage);
    // 40x20 等比缩放到最大边 8，宽 8、高 4
    XCTAssertEqualWithAccuracy([receivedImage size].width, 8.0, 0.01);
    XCTAssertEqualWithAccuracy([receivedImage size].height, 4.0, 0.01);
    XCTAssertNotNil([imageStore cachedImageForClipping:clipping maxPixelSize:8]);
    [receivedImage release];
    receivedImage = nil;
}

- (void)testAsyncRequestCacheHitDoesNotDecodeAgain
{
    NSData *data = PastePalTestPNGData(32, 16, 0.8, 0.3, 0.1);
    NSError *error = nil;
    NSString *file = [imageStore saveData:data
                                     hash:[PastePalImageStore sha256HexForData:data]
                                      uti:@"public.png"
                                    error:&error];
    XCTAssertNotNil(file);
    PastePalClipping *clipping = [self clippingForData:data file:file];

    // 先用同步接口预热缓存，再注入会计数的解码器；命中缓存时绝不能调用解码器
    NSImage *primed = [imageStore thumbnailForClipping:clipping maxPixelSize:120];
    XCTAssertNotNil(primed);

    NSLock *countLock = [[NSLock alloc] init];
    __block NSUInteger decodeCalls = 0;
    [imageStore setImageDecoderBlock:^CGImageRef(NSString *path, NSInteger maxPixelSize) {
        [countLock lock];
        decodeCalls += 1;
        [countLock unlock];
        return NULL;
    }];

    __block BOOL callbackOnMainThread = NO;
    __block NSImage *receivedImage = nil;
    XCTestExpectation *expectation = [self expectationWithDescription:@"命中缓存回调"];
    [imageStore requestImageForClipping:clipping
                           maxPixelSize:120
                              priority:PastePalImageRequestPriorityHigh
                            completion:^(NSImage *image) {
        callbackOnMainThread = [[NSThread currentThread] isMainThread];
        if (image != nil) {
            receivedImage = [image retain];
        }
        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:5.0 handler:nil];

    XCTAssertTrue(callbackOnMainThread);
    XCTAssertNotNil(receivedImage);
    XCTAssertEqual([receivedImage size].width, [primed size].width);
    [countLock lock];
    NSUInteger calls = decodeCalls;
    [countLock unlock];
    XCTAssertEqual(calls, (NSUInteger)0);
    [receivedImage release];
    receivedImage = nil;
    [countLock release];
}

- (void)testCancelAfterDecodeStartedDropsResultWithoutCacheOrCallback
{
    NSData *data = PastePalTestPNGData(24, 12, 0.1, 0.5, 0.8);
    NSError *error = nil;
    NSString *file = [imageStore saveData:data
                                     hash:[PastePalImageStore sha256HexForData:data]
                                      uti:@"public.png"
                                    error:&error];
    XCTAssertNotNil(file);
    PastePalClipping *clipping = [self clippingForData:data file:file];

    // 用信号量卡住后台解码，确保取消发生在解码已开始之后
    dispatch_semaphore_t decodeStarted = dispatch_semaphore_create(0);
    dispatch_semaphore_t releaseDecode = dispatch_semaphore_create(0);
    dispatch_semaphore_t decodeFinished = dispatch_semaphore_create(0);
    [imageStore setImageDecoderBlock:^CGImageRef(NSString *path, NSInteger maxPixelSize) {
        dispatch_semaphore_signal(decodeStarted);
        dispatch_semaphore_wait(releaseDecode, DISPATCH_TIME_FOREVER);
        CGImageRef image = PastePalTestCreateCGImage(24, 12, 0.1, 0.5, 0.8);
        dispatch_semaphore_signal(decodeFinished);
        return image;
    }];

    __block BOOL callbackFired = NO;
    XCTestExpectation *unexpectedCallback = [self expectationWithDescription:@"取消后不应回调"];
    [unexpectedCallback setInverted:YES];
    PastePalImageRequest *request = [[imageStore requestImageForClipping:clipping
                                                            maxPixelSize:120
                                                               priority:PastePalImageRequestPriorityLow
                                                             completion:^(NSImage *image) {
        callbackFired = YES;
        [unexpectedCallback fulfill];
    }] retain];
    XCTAssertNotNil(request);

    long started = dispatch_semaphore_wait(decodeStarted,
                                           dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)));
    XCTAssertEqual(started, (long)0);
    [request cancel];
    XCTAssertTrue([request isCancelled]);
    dispatch_semaphore_signal(releaseDecode);
    long finished = dispatch_semaphore_wait(decodeFinished,
                                            dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)));
    XCTAssertEqual(finished, (long)0);

    // 等待一小段时间让主线程处理任何不应出现的回调
    [self waitForExpectationsWithTimeout:0.3 handler:nil];

    XCTAssertFalse(callbackFired);
    // 已开始解码但已取消的任务：结果必须丢弃，不写缓存
    XCTAssertNil([imageStore cachedImageForClipping:clipping maxPixelSize:120]);
    [request release];
    dispatch_release(decodeStarted);
    dispatch_release(releaseDecode);
    dispatch_release(decodeFinished);
}

- (void)testConcurrentRequestsForSameKeyDecodeOnlyOnce
{
    NSData *data = PastePalTestPNGData(16, 8, 0.9, 0.4, 0.2);
    NSError *error = nil;
    NSString *file = [imageStore saveData:data
                                     hash:[PastePalImageStore sha256HexForData:data]
                                      uti:@"public.png"
                                    error:&error];
    XCTAssertNotNil(file);
    PastePalClipping *clipping = [self clippingForData:data file:file];

    NSLock *countLock = [[NSLock alloc] init];
    __block NSUInteger decodeCalls = 0;
    [imageStore setImageDecoderBlock:^CGImageRef(NSString *path, NSInteger maxPixelSize) {
        [countLock lock];
        decodeCalls += 1;
        [countLock unlock];
        return PastePalTestCreateCGImage(12, 6, 0.9, 0.4, 0.2);
    }];

    XCTestExpectation *first = [self expectationWithDescription:@"第一个请求"];
    XCTestExpectation *second = [self expectationWithDescription:@"第二个请求"];
    __block BOOL firstOnMain = NO;
    __block BOOL secondOnMain = NO;
    __block NSImage *firstImage = nil;
    __block NSImage *secondImage = nil;
    [imageStore requestImageForClipping:clipping
                           maxPixelSize:120
                              priority:PastePalImageRequestPriorityLow
                            completion:^(NSImage *image) {
        firstOnMain = [[NSThread currentThread] isMainThread];
        if (image != nil) {
            firstImage = [image retain];
        }
        [first fulfill];
    }];
    // 主线程尚未让出运行循环，第二个同 key 请求必定合并到在途任务
    [imageStore requestImageForClipping:clipping
                           maxPixelSize:120
                              priority:PastePalImageRequestPriorityHigh
                            completion:^(NSImage *image) {
        secondOnMain = [[NSThread currentThread] isMainThread];
        if (image != nil) {
            secondImage = [image retain];
        }
        [second fulfill];
    }];

    [self waitForExpectationsWithTimeout:5.0 handler:nil];

    XCTAssertTrue(firstOnMain);
    XCTAssertTrue(secondOnMain);
    XCTAssertNotNil(firstImage);
    XCTAssertNotNil(secondImage);
    XCTAssertEqual([firstImage size].width, 12.0);
    XCTAssertEqual([secondImage size].width, 12.0);
    [countLock lock];
    NSUInteger calls = decodeCalls;
    [countLock unlock];
    XCTAssertEqual(calls, (NSUInteger)1);
    [firstImage release];
    firstImage = nil;
    [secondImage release];
    secondImage = nil;
    [countLock release];
}

- (void)testDifferentPixelSizesUseIsolatedCacheEntries
{
    NSData *data = PastePalTestPNGData(20, 10, 0.3, 0.7, 0.2);
    NSError *error = nil;
    NSString *file = [imageStore saveData:data
                                     hash:[PastePalImageStore sha256HexForData:data]
                                      uti:@"public.png"
                                    error:&error];
    XCTAssertNotNil(file);
    PastePalClipping *clipping = [self clippingForData:data file:file];

    // 注入按请求边长返回不同尺寸的解码器，直接验证不同尺寸使用独立缓存键/分桶
    [imageStore setImageDecoderBlock:^CGImageRef(NSString *path, NSInteger maxPixelSize) {
        int width = (int)maxPixelSize;
        int height = (int)(maxPixelSize / 2);
        return PastePalTestCreateCGImage(width, height, 0.3, 0.7, 0.2);
    }];

    __block NSImage *smallImage = nil;
    XCTestExpectation *smallExpectation = [self expectationWithDescription:@"120px 缩略图"];
    [imageStore requestImageForClipping:clipping
                           maxPixelSize:120
                              priority:PastePalImageRequestPriorityLow
                            completion:^(NSImage *image) {
        if (image != nil) {
            smallImage = [image retain];
        }
        [smallExpectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:5.0 handler:nil];
    XCTAssertNotNil(smallImage);
    XCTAssertEqualWithAccuracy([smallImage size].width, 120.0, 0.01);
    XCTAssertEqualWithAccuracy([smallImage size].height, 60.0, 0.01);

    __block NSImage *largeImage = nil;
    XCTestExpectation *largeExpectation = [self expectationWithDescription:@"1000px 预览图"];
    [imageStore requestImageForClipping:clipping
                           maxPixelSize:1000
                              priority:PastePalImageRequestPriorityHigh
                            completion:^(NSImage *image) {
        if (image != nil) {
            largeImage = [image retain];
        }
        [largeExpectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:5.0 handler:nil];
    XCTAssertNotNil(largeImage);
    XCTAssertEqualWithAccuracy([largeImage size].width, 1000.0, 0.01);
    XCTAssertEqualWithAccuracy([largeImage size].height, 500.0, 0.01);

    NSImage *cachedSmall = [imageStore cachedImageForClipping:clipping maxPixelSize:120];
    NSImage *cachedLarge = [imageStore cachedImageForClipping:clipping maxPixelSize:1000];
    XCTAssertNotNil(cachedSmall);
    XCTAssertNotNil(cachedLarge);
    XCTAssertEqualWithAccuracy([cachedSmall size].width, 120.0, 0.01);
    XCTAssertEqualWithAccuracy([cachedLarge size].width, 1000.0, 0.01);
    XCTAssertNil([imageStore cachedImageForClipping:clipping maxPixelSize:600]);

    [smallImage release];
    smallImage = nil;
    [largeImage release];
    largeImage = nil;
}

- (void)testAsyncRequestMissingFileReturnsNilWithoutDecoding
{
    NSData *data = PastePalTestPNGData(10, 10, 1.0, 0.5, 0.0);
    // 不写入磁盘，只构造引用不存在文件的 clipping
    PastePalClipping *clipping = [self clippingForData:data file:@"missing.png"];

    NSLock *countLock = [[NSLock alloc] init];
    __block NSUInteger decodeCalls = 0;
    [imageStore setImageDecoderBlock:^CGImageRef(NSString *path, NSInteger maxPixelSize) {
        [countLock lock];
        decodeCalls += 1;
        [countLock unlock];
        return NULL;
    }];

    __block BOOL callbackCalled = NO;
    __block BOOL callbackOnMainThread = NO;
    __block BOOL receivedNonNilImage = YES;
    XCTestExpectation *expectation = [self expectationWithDescription:@"缺失文件回调"];
    [imageStore requestImageForClipping:clipping
                           maxPixelSize:120
                              priority:PastePalImageRequestPriorityLow
                            completion:^(NSImage *image) {
        callbackCalled = YES;
        callbackOnMainThread = [[NSThread currentThread] isMainThread];
        receivedNonNilImage = (image != nil);
        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:5.0 handler:nil];

    XCTAssertTrue(callbackCalled);
    XCTAssertTrue(callbackOnMainThread);
    XCTAssertFalse(receivedNonNilImage);
    XCTAssertNil([imageStore cachedImageForClipping:clipping maxPixelSize:120]);
    [countLock lock];
    NSUInteger calls = decodeCalls;
    [countLock unlock];
    XCTAssertEqual(calls, (NSUInteger)0);
    [countLock release];
}

@end
