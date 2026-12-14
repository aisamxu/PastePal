//
//  PastePalImageStore.h
//  PastePal
//
//  图片剪贴板的磁盘存储：按 SHA-256 命名、原子写入、缩略图与粘贴格式生成。
//

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>

@class PastePalClipping;
@class PastePalImageStore;

// 图片请求优先级：预览大图优先于列表/网格缩略图
typedef enum {
    PastePalImageRequestPriorityLow = 0,
    PastePalImageRequestPriorityHigh = 1
} PastePalImageRequestPriority;

typedef void (^PastePalImageCompletionBlock)(NSImage *image);

// 测试注入的后台解码器：返回带 +1 所有权的 CGImageRef（由存储层释放），nil 表示解码失败
typedef CGImageRef (^PastePalImageDecoderBlock)(NSString *path, NSInteger maxPixelSize);

// 异步图片请求的可取消句柄；由调用方 retain 保存，取消/完成后可安全释放
@interface PastePalImageRequest : NSObject {
@public
    // assign：请求所属存储层；取消、完成或存储层销毁后置 nil
    PastePalImageStore *store;
    NSString *cacheKey;
    BOOL cancelled;
    BOOL finished;
}
// 取消请求：尚未完成时不再回调；可重复调用；必须在主线程调用
-(void) cancel;
-(BOOL) isCancelled;
@end

@interface PastePalImageStore : NSObject {
// 图片文件根目录，默认 ~/Library/Application Support/PastePal/Images
    NSString *rootDirectory;
// 按用途/尺寸分桶的缩略图缓存，避免网格与预览互相淘汰
    NSCache *menuImageCache;
    NSCache *rowImageCache;
    NSCache *gridImageCache;
    NSCache *previewImageCache;
// 粘贴格式缓存，避免每次粘贴重复编码大图
    NSCache *representationCache;
// 串行队列，保证写入与孤儿清扫互斥
    dispatch_queue_t ioQueue;
// 主线程串行维护的在途任务表（cacheKey -> PastePalImageTask）
    NSMutableDictionary *pendingImageTasks;
// 后台解码队列：高/低优先级各一条串行队列，限制并发并保证预览不被缩略图阻塞
    dispatch_queue_t decodeQueueHigh;
    dispatch_queue_t decodeQueueLow;
// 测试可注入的后台解码器；nil 使用 ImageIO
    PastePalImageDecoderBlock decoderBlock;
}

// 测试可注入临时目录，避免污染真实的 Application Support
-(id) initWithRootDirectory:(NSString *)directory;
-(NSString *) rootDirectory;

// SHA-256 十六进制摘要，用于图片去重
+(NSString *) sha256HexForData:(NSData *)data;
// UTI 到存储扩展名的映射：png/tiff/jpeg/heic
+(NSString *) fileExtensionForUTI:(NSString *)uti;
// 读取图片像素尺寸；数据无效时返回 NO
+(BOOL) pixelSizeForImageData:(NSData *)data width:(int *)width height:(int *)height;

// 原子写入，返回文件名；相同 hash 已存在时直接复用
-(NSString *) saveData:(NSData *)data hash:(NSString *)hash uti:(NSString *)uti error:(NSError **)error;
-(NSData *) dataForClipping:(PastePalClipping *)clipping;
-(BOOL) fileExistsForImageFile:(NSString *)file;
-(NSString *) pathForImageFile:(NSString *)file;

// 同步生成等比缩略图/预览图；maxPixelSize 为最大边长（像素）；保留兼容旧路径与测试
-(NSImage *) thumbnailForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize;
-(NSImage *) imageForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize;

// 只查询内存缓存，不访问磁盘、不触发解码；未命中返回 nil
-(NSImage *) cachedImageForClipping:(PastePalClipping *)clipping maxPixelSize:(NSInteger)maxPixelSize;
// 异步请求缩略图/预览图；completion 在主线程回调（图片缺失/失败时 image 为 nil）；
// 返回 autoreleased 的请求句柄，调用方需要保留时自行 retain；必须在主线程调用
-(PastePalImageRequest *) requestImageForClipping:(PastePalClipping *)clipping
                                     maxPixelSize:(NSInteger)maxPixelSize
                                        priority:(PastePalImageRequestPriority)priority
                                      completion:(PastePalImageCompletionBlock)completion;
// 测试注入：替换后台解码器；传入 nil 恢复默认 ImageIO 解码
-(void) setImageDecoderBlock:(PastePalImageDecoderBlock)block;

// 返回 类型 -> NSData 的粘贴板表示，包含 PNG/TIFF/JPEG/HEIC 中可成功生成的格式
-(NSDictionary *) pasteboardRepresentationsForClipping:(PastePalClipping *)clipping;

// mark-and-sweep：删除不被引用的图片文件；minimumAge 用于避开正在写入的新文件
-(void) deleteUnreferencedFilesKeepingHashes:(NSSet *)hashes olderThan:(NSTimeInterval)minimumAge;

@end
