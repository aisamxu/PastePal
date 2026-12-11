//
//  PastePalClipping+Bezel.h
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import <Foundation/Foundation.h>
#import "PastePalClipping.h"

/**
 * 浮窗展示用的派生信息。
 *
 * 现有 displayString 会被菜单的 40 字预截断，浮窗需要完整首行，所以单独提供
 * bezelDisplayString；链接判定与搜索匹配也集中在这里，避免 UI 层重复实现。
 */
@interface PastePalClipping (Bezel)

// 文本取第一个非空行并折叠空白，不做长度预截断；图片沿用 contents 中的描述
- (NSString *)bezelDisplayString;

// 仅 http/https 且可解析出 host 的文本算链接；图片永远为 NO
- (BOOL)isLink;

// 忽略大小写匹配正文与来源 App 名
- (BOOL)matchesQuery:(NSString *)query;

// query 在 bezelDisplayString 中的全部非重叠命中区间（NSValue 包裹 NSRange）
- (NSArray *)matchRangesForQuery:(NSString *)query;

@end
