//
//  PastePalImageStore.m
//  PastePal
//

#import "PastePalImageStore.h"
#import "PastePalClipping.h"
#import <Block.h>
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>

// 缓存桶：菜单 32px、列表行 120px、网格 600px、预览 1000px 各自独立，互不淘汰
enum {
    PastePalImageCacheBucketMenu = 0,
    PastePalImageCacheBucketRow = 1,
    PastePalImageCacheBucketGrid = 2,
    PastePalImageCacheBucketPreview = 3
};

static NSInteger PastePalImageCacheBucketForPixelSize(NSInteger maxPixelSize)
{
    if (maxPixelSize <= 48) {
        return PastePalImageCacheBucketMenu;
    }
    if (maxPixelSize <= 192) {
        return PastePalImageCacheBucketRow;
    }
    if (maxPixelSize <= 800) {
        return PastePalImageCacheBucketGrid;
    }
    return PastePalImageCacheBucketPreview;
}

static NSCache *PastePalCreateImageCache(NSUInteger countLimit, NSUInteger costLimit)
{
    NSCache *cache = [[NSCache alloc] init];
    [cache setCountLimit:countLimit];
    [cache setTotalCostLimit:costLimit];
    return cache;
}

// 后台解码：只接收路径与边长，返回 +1 所有权的 CGImageRef
static CGImageRef PastePalImageStoreDecodeThumbnail(NSString *path, NSInteger maxPixelSize)
{
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!source) {
        return NULL;
    }
    // 用 ImageIO 直接生成缩略图，避免把几十 MB 的原图完整解码进内存
    NSDictionary *options = [NSDictionary dictionaryWithObjectsAndKeys:
                             [NSNumber numberWithInteger:maxPixelSize], (NSString *)kCGImageSourceThumbnailMaxPixelSize,
                             [NSNumber numberWithBool:YES], (NSString *)kCGImageSourceCreateThumbnailFromImageAlways,
                             [NSNumber numberWithBool:YES], (NSString *)kCGImageSourceCreateThumbnailWithTransform,
                             [NSNumber numberWithBool:YES], (NSString *)kCGImageSourceShouldCacheImmediately,
                             nil];
    CGImageRef cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    return cgImage;
}

static NSError *PastePalImageStoreError(NSString *message)
{
    NSDictionary *info = [NSDictionary dictionaryWithObject:message forKey:NSLocalizedDescriptionKey];
    return [NSError errorWithDomain:@"io.github.aisamxu.PastePal.ImageStore" code:1 userInfo:info];
}

// 一次在途解码任务：同 cacheKey 的并发请求共享一个后台解码
@interface PastePalImageTask : NSObject {
@public
    NSString *cacheKey;
    NSString *path;
    NSInteger maxPixelSize;
    NSInteger bucketIndex;
    PastePalImageRequestPriority priority;
    NSMutableArray *waiters;
    PastePalImageDecoderBlock decoderBlock;
    BOOL cancelled;
}
- (BOOL)isCancelled;
- (void)markCancelled;
@end

@implementation PastePalImageTask

- (id)init
{
    self = [super init];
    if (self) {
        bucketIndex = PastePalImageCacheBucketMenu;
    }
    return self;
}

- (BOOL)isCancelled
{
    @synchronized(self) {
        return cancelled;
    }
}

- (void)markCancelled
{
    @synchronized(self) {
        cancelled = YES;
    }
}

- (void)dealloc
{
    [cacheKey release];
    [path release];
    [waiters release];
    if (decoderBlock != NULL) {
        Block_release(decoderBlock);
    }
    [super dealloc];
}

@end

// 单个调用方的等待项：持有取消句柄与复制到堆上的 completion block
@interface PastePalImageWaiter : NSObject {
@public
    PastePalImageRequest *request;
    PastePalImageCompletionBlock completion;
}
- (id)initWithRequest:(PastePalImageRequest *)aRequest
           completion:(PastePalImageCompletionBlock)aCompletion;
@end

@implementation PastePalImageWaiter

- (id)initWithRequest:(PastePalImageRequest *)aRequest
           completion:(PastePalImageCompletionBlock)aCompletion
{
    self = [super init];
    if (self) {
        request = [aRequest retain];
        completion = (aCompletion != NULL ? (PastePalImageCompletionBlock)Block_copy(aCompletion) : NULL);
    }
    return self;
}

- (void)dealloc
{
    [request release];
    if (completion != NULL) {
        Block_release(completion);
    }
    [super dealloc];
}

@end

@interface PastePalImageStore (Private)
-(BOOL) ensureRootDirectory:(NSError **)error;
-(NSData *) encodedDataForCGImage:(CGImageRef)image uti:(NSString *)uti;
-(NSCache *) cacheForBucketIndex:(NSInteger)bucketIndex;
-(NSString *) cacheKeyForImageHash:(NSString *)hash maxPixelSize:(NSInteger)maxPixelSize;
-(NSInteger) normalizedPixelSize:(NSInteger)maxPixelSize;
-(void) scheduleDecodeTask:(PastePalImageTask *)task;
-(void) completeDecodeTask:(PastePalImageTask *)task cgImage:(CGImageRef)cgImage;
-(void) cancelRequest:(PastePalImageRequest *)request;
-(void) cancelAllPendingImageRequests;
@end

@implementation PastePalImageRequest

- (void)cancel
{
    // 所有状态变更都在主线程串行；已取消/已完成重复调用安全
    if (cancelled || finished) {
        return;
    }
    [self retain];
    cancelled = YES;
    finished = YES;
    PastePalImageStore *ownerStore = store;
    store = nil;
    if (ownerStore != nil) {
        [ownerStore cancelRequest:self];
    }
    [self release];
}

- (BOOL)isCancelled
{
    return cancelled;
}

- (void)dealloc
{
    [cacheKey release];
    [super dealloc];
}

@end

@implementation PastePalImageStore

-(id) init
{
    // 默认目录位于用户的 Application Support，不硬编码 ~/Library
    NSString *base = [[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) objectAtIndex:0]
                      stringByAppendingPathComponent:@"PastePal"];
    return [self initWithRootDirectory:[base stringByAppendingPathComponent:@"Images"]];
}

-(id) initWithRootDirectory:(NSString *)directory
{
    self = [super init];
    if (self) {
        rootDirectory = [directory copy];
        // 分桶缓存分别按条目数与解码像素字节计费，限制各用途内存上限
        menuImageCache = PastePalCreateImageCache(120, 4 * 1024 * 1024);
        rowImageCache = PastePalCreateImageCache(200, 12 * 1024 * 1024);
        gridImageCache = PastePalCreateImageCache(80, 32 * 1024 * 1024);
        previewImageCache = PastePalCreateImageCache(12, 48 * 1024 * 1024);
        representationCache = [[NSCache alloc] init];
        // 只缓存最近一次粘贴的编码结果，避免多张大图同时占用大量内存
        representationCache.countLimit = 1;
        ioQueue = dispatch_queue_create("io.github.aisamxu.PastePal.ImageStore", DISPATCH_QUEUE_SERIAL);
        pendingImageTasks = [[NSMutableDictionary alloc] init];
        // 高低优先级各一条串行队列：总并发最多 2，预览大图不会排在网格缩略图后面
        decodeQueueHigh = dispatch_queue_create("io.github.aisamxu.PastePal.ImageStore.decode.high", DISPATCH_QUEUE_SERIAL);
        decodeQueueLow = dispatch_queue_create("io.github.aisamxu.PastePal.ImageStore.decode.low", DISPATCH_QUEUE_SERIAL);
        decoderBlock = NULL;
        [self ensureRootDirectory:NULL];
    }
    return self;
}

-(void) dealloc
{
    // 取消所有在途请求并失效 token，避免释放期间仍有回调访问调用方
    [self cancelAllPendingImageRequests];
    [pendingImageTasks release];
    if (decoderBlock != NULL) {
        Block_release(decoderBlock);
    }
    dispatch_release(decodeQueueHigh);
    dispatch_release(decodeQueueLow);
    [rootDirectory release];
    [menuImageCache release];
    [rowImageCache release];
    [gridImageCache release];
    [previewImageCache release];
    [representationCache release];
    dispatch_release(ioQueue);
    [super dealloc];
}

-(NSString *) rootDirectory
{
    return rootDirectory;
}

-(BOOL) ensureRootDirectory:(NSError **)error
{
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDirectory = NO;
    if ([fm fileExistsAtPath:rootDirectory isDirectory:&isDirectory] && isDirectory) {
        return YES;
    }
    return [fm createDirectoryAtPath:rootDirectory
         withIntermediateDirectories:YES
                          attributes:nil
                               error:error];
}

+(NSString *) sha256HexForData:(NSData *)data
{
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256([data bytes], (CC_LONG)[data length], digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

+(NSString *) fileExtensionForUTI:(NSString *)uti
{
    if ([uti isEqualToString:@"public.png"]) {
        return @"png";
    }
    if ([uti isEqualToString:@"public.tiff"]) {
        return @"tiff";
    }
    if ([uti isEqualToString:@"public.jpeg"]) {
        return @"jpeg";
    }
    if ([uti isEqualToString:@"public.heic"]) {
        return @"heic";
    }
    // 未知类型仍给出稳定扩展名，避免文件名缺失后缀
    return @"img";
}

+(BOOL) pixelSizeForImageData:(NSData *)data width:(int *)width height:(int *)height
{
    if ([data length] == 0) {
        return NO;
    }
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) {
        return NO;
    }
    CFDictionaryRef properties = CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
    BOOL valid = NO;
    if (properties) {
        NSNumber *pixelWidth = (NSNumber *)CFDictionaryGetValue(properties, kCGImagePropertyPixelWidth);
        NSNumber *pixelHeight = (NSNumber *)CFDictionaryGetValue(properties, kCGImagePropertyPixelHeight);
        if (pixelWidth && pixelHeight && [pixelWidth intValue] > 0 && [pixelHeight intValue] > 0) {
            if (width) {
                *width = [pixelWidth intValue];
            }
            if (height) {
                *height = [pixelHeight intValue];
            }
            valid = YES;
        }
        CFRelease(properties);
    }
    CFRelease(source);
    return valid;
}

-(NSString *) pathForImageFile:(NSString *)file
{
    if ([file length] == 0) {
        return nil;
    }
    return [rootDirectory stringByAppendingPathComponent:file];
}

-(BOOL) fileExistsForImageFile:(NSString *)file
{
    NSString *path = [self pathForImageFile:file];
    return path != nil && [[NSFileManager defaultManager] fileExistsAtPath:path];
}

-(NSString *) saveData:(NSData *)data hash:(NSString *)hash uti:(NSString *)uti error:(NSError **)error
{
    if ([data length] == 0 || [hash length] == 0) {
        if (error) {
            *error = PastePalImageStoreError(@"Image data and hash are required");
        }
        return nil;
    }

    NSString *file = [NSString stringWithFormat:@"%@.%@", hash, [[self class] fileExtensionForUTI:uti]];
    NSString *path = [rootDirectory stringByAppendingPathComponent:file];
    __block NSString *savedFile = nil;
    __block NSError *writeError = nil;

    // 串行队列保证同一文件不会被并发写入或清扫
    dispatch_sync(ioQueue, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        if ([fm fileExistsAtPath:path]) {
            savedFile = [file copy];
            return;
        }
        if (![self ensureRootDirectory:&writeError]) {
            return;
        }
        // 先写临时文件再原子替换，避免中途退出留下半张图片
        if ([data writeToFile:path options:NSDataWritingAtomic error:&writeError]) {
            savedFile = [file copy];
        }
    });

    if (!savedFile && error) {
        *error = writeError ? writeError : PastePalImageStoreError(@"Could not save image data");
    }
    return [savedFile autorelease];
}

-(NSData *) dataForClipping:(PastePalClipping *)clipping
{
    if (![clipping isImage]) {
        return nil;
    }
    NSString *path = [self pathForImageFile:[clipping imageFile]];
    if (!path) {
        return nil;
    }
    // 原子写入保证这里读到的要么是完整旧文件，要么是完整新文件
    return [NSData dataWithContentsOfFile:path];
}

#pragma mark - 缓存查询

-(NSCache *) cacheForBucketIndex:(NSInteger)bucketIndex
{
    switch (bucketIndex) {
        case PastePalImageCacheBucketMenu:
            return menuImageCache;
        case PastePalImageCacheBucketRow:
            return rowImageCache;
        case PastePalImageCacheBucketGrid:
            return gridImageCache;
        case PastePalImageCacheBucketPreview:
            return previewImageCache;
        default:
            return gridImageCache;
    }
}

-(NSInteger) normalizedPixelSize:(NSInteger)maxPixelSize
{
    return (maxPixelSize <= 0 ? 1024 : maxPixelSize);
}

-(NSString *) cacheKeyForImageHash:(NSString *)hash maxPixelSize:(NSInteger)maxPixelSize
{
    return [NSString stringWithFormat:@"%@:%ld", hash, (long)maxPixelSize];
}

-(NSImage *) cachedImageForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize
{
    // 纯内存查询：不检查文件存在、不触发任何 IO 或解码
    if (![clipping isImage] || [[clipping imageHash] length] == 0) {
        return nil;
    }
    NSInteger size = [self normalizedPixelSize:maxPixelSize];
    NSString *cacheKey = [self cacheKeyForImageHash:[clipping imageHash] maxPixelSize:size];
    NSCache *cache = [self cacheForBucketIndex:PastePalImageCacheBucketForPixelSize(size)];
    return [cache objectForKey:cacheKey];
}

#pragma mark - 同步生成（保留兼容旧路径与测试）

-(NSImage *) imageForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize
{
    if (![clipping isImage] || [[clipping imageHash] length] == 0) {
        return nil;
    }
    NSInteger size = [self normalizedPixelSize:maxPixelSize];
    NSString *cacheKey = [self cacheKeyForImageHash:[clipping imageHash] maxPixelSize:size];
    NSInteger bucketIndex = PastePalImageCacheBucketForPixelSize(size);
    NSCache *cache = [self cacheForBucketIndex:bucketIndex];
    NSImage *cached = [cache objectForKey:cacheKey];
    if (cached) {
        return cached;
    }

    NSString *path = [self pathForImageFile:[clipping imageFile]];
    if (!path || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        return nil;
    }

    CGImageRef cgImage = PastePalImageStoreDecodeThumbnail(path, size);
    if (!cgImage) {
        return nil;
    }
    NSImage *image = [[NSImage alloc] initWithCGImage:cgImage
                                                 size:NSMakeSize(CGImageGetWidth(cgImage), CGImageGetHeight(cgImage))];
    // 以解码后的像素字节数计费，NSCache 才能在超出 totalCostLimit 时驱逐
    NSUInteger cost = (NSUInteger)(CGImageGetHeight(cgImage) * CGImageGetBytesPerRow(cgImage));
    CGImageRelease(cgImage);
    [cache setObject:image forKey:cacheKey cost:cost];
    return [image autorelease];
}

-(NSImage *) thumbnailForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize
{
    return [self imageForClipping:clipping maxPixelSize:maxPixelSize];
}

#pragma mark - 异步请求

-(void) setImageDecoderBlock:(PastePalImageDecoderBlock)block
{
    PastePalImageDecoderBlock copied = (block != NULL ? (PastePalImageDecoderBlock)Block_copy(block) : NULL);
    if (decoderBlock != NULL) {
        Block_release(decoderBlock);
    }
    decoderBlock = copied;
}

-(PastePalImageRequest *) requestImageForClipping:(PastePalClipping *)clipping
                                     maxPixelSize:(NSInteger)maxPixelSize
                                        priority:(PastePalImageRequestPriority)priority
                                      completion:(PastePalImageCompletionBlock)completion
{
    if (completion == NULL) {
        return nil;
    }
    // 非法条目没有可请求的图片：直接返回已完成的句柄并回调 nil
    if (![clipping isImage] || [[clipping imageHash] length] == 0) {
        PastePalImageRequest *request = [[[PastePalImageRequest alloc] init] autorelease];
        request->finished = YES;
        completion(nil);
        return request;
    }
    NSInteger size = [self normalizedPixelSize:maxPixelSize];
    NSString *cacheKey = [self cacheKeyForImageHash:[clipping imageHash] maxPixelSize:size];

    NSImage *cached = [self cachedImageForClipping:clipping maxPixelSize:size];
    PastePalImageRequest *request = [[[PastePalImageRequest alloc] init] autorelease];
    request->cacheKey = [cacheKey copy];
    if (cached != nil) {
        request->finished = YES;
        completion(cached);
        return request;
    }

    NSString *path = [self pathForImageFile:[clipping imageFile]];
    if (path == nil) {
        request->finished = YES;
        completion(nil);
        return request;
    }

    request->store = self;
    PastePalImageTask *task = [pendingImageTasks objectForKey:cacheKey];
    if (task == nil) {
        task = [[PastePalImageTask alloc] init];
        task->cacheKey = [cacheKey copy];
        task->path = [path copy];
        task->maxPixelSize = size;
        task->bucketIndex = PastePalImageCacheBucketForPixelSize(size);
        task->priority = priority;
        task->waiters = [[NSMutableArray alloc] init];
        task->decoderBlock = (decoderBlock != NULL ? (PastePalImageDecoderBlock)Block_copy(decoderBlock) : NULL);
        [pendingImageTasks setObject:task forKey:cacheKey];
        PastePalImageWaiter *waiter = [[PastePalImageWaiter alloc] initWithRequest:request completion:completion];
        [task->waiters addObject:waiter];
        [waiter release];
        [self scheduleDecodeTask:task];
        [task release];
    } else {
        // 同 key 的并发请求合并到同一个解码任务，完成后统一分发
        PastePalImageWaiter *waiter = [[PastePalImageWaiter alloc] initWithRequest:request completion:completion];
        [task->waiters addObject:waiter];
        [waiter release];
        if (priority > task->priority) {
            task->priority = priority;
        }
    }
    return request;
}

-(void) scheduleDecodeTask:(PastePalImageTask *)task
{
    dispatch_queue_t queue = (task->priority == PastePalImageRequestPriorityHigh ? decodeQueueHigh : decodeQueueLow);
    // block 捕获 self 与 task 会在 GCD 复制 block 时自动 retain，后台任务与主线程投递期间都安全
    dispatch_async(queue, ^{
        @autoreleasepool {
            if ([task isCancelled]) {
                return;
            }
            if (task->path == nil || ![[NSFileManager defaultManager] fileExistsAtPath:task->path]) {
                if ([task isCancelled]) {
                    return;
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self completeDecodeTask:task cgImage:NULL];
                });
                return;
            }
            CGImageRef cgImage = NULL;
            if (task->decoderBlock != NULL) {
                cgImage = task->decoderBlock(task->path, task->maxPixelSize);
            } else {
                cgImage = PastePalImageStoreDecodeThumbnail(task->path, task->maxPixelSize);
            }
            if ([task isCancelled]) {
                if (cgImage != NULL) {
                    CGImageRelease(cgImage);
                }
                return;
            }
            // CGImageRef 所有权随结果转移到主线程 block，由 completeDecodeTask 释放
            dispatch_async(dispatch_get_main_queue(), ^{
                [self completeDecodeTask:task cgImage:cgImage];
            });
        }
    });
}

-(void) completeDecodeTask:(PastePalImageTask *)task cgImage:(CGImageRef)cgImage
{
    // 主线程串行：先确认任务仍是在途任务且未被取消，再写缓存和回调
    PastePalImageTask *pending = [pendingImageTasks objectForKey:task->cacheKey];
    BOOL valid = (pending == task);
    if (valid && [task isCancelled]) {
        [pendingImageTasks removeObjectForKey:task->cacheKey];
        valid = NO;
    }
    NSImage *image = nil;
    if (valid) {
        [pendingImageTasks removeObjectForKey:task->cacheKey];
        if (cgImage != NULL) {
            size_t pixelWidth = CGImageGetWidth(cgImage);
            size_t pixelHeight = CGImageGetHeight(cgImage);
            image = [[NSImage alloc] initWithCGImage:cgImage
                                                 size:NSMakeSize((CGFloat)pixelWidth, (CGFloat)pixelHeight)];
            NSUInteger cost = (NSUInteger)(pixelHeight * CGImageGetBytesPerRow(cgImage));
            if (image != nil) {
                NSCache *cache = [self cacheForBucketIndex:task->bucketIndex];
                [cache setObject:image forKey:task->cacheKey cost:cost];
            }
            [image autorelease];
        }
    }
    if (cgImage != NULL) {
        CGImageRelease(cgImage);
    }
    if (!valid) {
        return;
    }

    // 先摘除等待者再回调，回调内重入取消/新请求不会修改当前遍历
    NSMutableArray *waiters = task->waiters;
    task->waiters = nil;
    for (PastePalImageWaiter *waiter in waiters) {
        PastePalImageRequest *request = waiter->request;
        if (request == nil || request->cancelled || request->finished) {
            continue;
        }
        request->finished = YES;
        request->store = nil;
        PastePalImageCompletionBlock completion = waiter->completion;
        if (completion != NULL) {
            completion(image);
        }
    }
    [waiters release];
}

-(void) cancelRequest:(PastePalImageRequest *)request
{
    if (request == nil || request->cacheKey == nil) {
        return;
    }
    PastePalImageTask *task = [pendingImageTasks objectForKey:request->cacheKey];
    if (task == nil || task->waiters == nil) {
        return;
    }
    NSMutableArray *waiters = task->waiters;
    NSUInteger matchIndex = NSNotFound;
    for (NSUInteger i = 0; i < [waiters count]; i++) {
        PastePalImageWaiter *waiter = [waiters objectAtIndex:i];
        if (waiter->request == request) {
            matchIndex = i;
            break;
        }
    }
    if (matchIndex == NSNotFound) {
        return;
    }
    PastePalImageWaiter *removed = [[waiters objectAtIndex:matchIndex] retain];
    [waiters removeObjectAtIndex:matchIndex];
    [removed release];
    if ([waiters count] == 0) {
        // 所有等待者都已取消：标记任务作废；尚未开始的解码会直接跳过，已开始的解码结果会被丢弃
        [task markCancelled];
        [pendingImageTasks removeObjectForKey:task->cacheKey];
    }
}

-(void) cancelAllPendingImageRequests
{
    NSArray *tasks = [pendingImageTasks allValues];
    for (PastePalImageTask *task in tasks) {
        [task markCancelled];
        if (task->waiters != nil) {
            for (PastePalImageWaiter *waiter in task->waiters) {
                PastePalImageRequest *request = waiter->request;
                request->cancelled = YES;
                request->finished = YES;
                request->store = nil;
            }
            [task->waiters removeAllObjects];
        }
    }
    [pendingImageTasks removeAllObjects];
}

#pragma mark - 粘贴格式

-(NSData *) encodedDataForCGImage:(CGImageRef)image uti:(NSString *)uti
{
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
                                                                         (__bridge CFStringRef)uti, 1, NULL);
    if (!destination) {
        return nil;
    }
    NSDictionary *options = nil;
    if ([uti isEqualToString:@"public.jpeg"] || [uti isEqualToString:@"public.heic"]) {
        options = [NSDictionary dictionaryWithObject:[NSNumber numberWithDouble:0.9]
                                              forKey:(NSString *)kCGImageDestinationLossyCompressionQuality];
    }
    CGImageDestinationAddImage(destination, image, (__bridge CFDictionaryRef)options);
    BOOL succeeded = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    if (!succeeded || [data length] == 0) {
        return nil;
    }
    return data;
}

-(NSDictionary *) pasteboardRepresentationsForClipping:(PastePalClipping *)clipping
{
    if (![clipping isImage] || [[clipping imageHash] length] == 0) {
        return nil;
    }
    NSString *hash = [clipping imageHash];
    NSDictionary *cached = [representationCache objectForKey:hash];
    if (cached) {
        return cached;
    }

    NSData *original = [self dataForClipping:clipping];
    if (!original) {
        return nil;
    }

    NSArray *targetUTIs = [NSArray arrayWithObjects:
                           @"public.png", @"public.tiff", @"public.jpeg", @"public.heic", nil];
    NSMutableDictionary *representations = [NSMutableDictionary dictionaryWithCapacity:4];
    NSString *originalUTI = [clipping imageUTI];

    // 原格式直接复用磁盘数据，避免无谓的重新编码
    if ([targetUTIs containsObject:originalUTI]) {
        [representations setObject:original forKey:originalUTI];
    }

    NSMutableArray *missingUTIs = [NSMutableArray array];
    for (NSString *uti in targetUTIs) {
        if (![representations objectForKey:uti]) {
            [missingUTIs addObject:uti];
        }
    }

    if ([missingUTIs count] > 0) {
        CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)original, NULL);
        CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
        if (image) {
            for (NSString *uti in missingUTIs) {
                // 单个格式编码失败（例如系统不支持 HEIC 编码）只跳过该格式
                NSData *encoded = [self encodedDataForCGImage:image uti:uti];
                if (encoded) {
                    [representations setObject:encoded forKey:uti];
                }
            }
            CGImageRelease(image);
        }
        if (source) {
            CFRelease(source);
        }
    }

    if ([representations count] == 0) {
        return nil;
    }
    [representationCache setObject:representations forKey:hash];
    return representations;
}

-(void) deleteUnreferencedFilesKeepingHashes:(NSSet *)hashes olderThan:(NSTimeInterval)minimumAge
{
    NSSet *keptHashes = hashes ? hashes : [NSSet set];
    dispatch_sync(ioQueue, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray *files = [fm contentsOfDirectoryAtPath:rootDirectory error:NULL];
        NSDate *now = [NSDate date];
        for (NSString *file in files) {
            // 跳过隐藏文件（例如 .DS_Store）
            if ([file hasPrefix:@"."]) {
                continue;
            }
            NSString *hash = [file stringByDeletingPathExtension];
            // 只清理 SHA-256 命名的图片文件，避免误删目录中的其他内容
            if ([hash length] != 64 || [keptHashes containsObject:hash]) {
                continue;
            }
            NSString *path = [rootDirectory stringByAppendingPathComponent:file];
            NSDictionary *attributes = [fm attributesOfItemAtPath:path error:NULL];
            NSDate *modified = [attributes objectForKey:NSFileModificationDate];
            // 新文件可能刚被写入但尚未登记到 store，留出最小保留时间
            if (modified && [now timeIntervalSinceDate:modified] < minimumAge) {
                continue;
            }
            [fm removeItemAtPath:path error:NULL];
        }
    });
}

@end
