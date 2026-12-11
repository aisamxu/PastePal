//
//  PastePalBezelFocusState.h
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import <Foundation/Foundation.h>

/**
 * 浮窗的“松开修饰键是否粘贴”状态机。
 *
 * 按住 ⇧⌘V 打开浮窗后，如果用户按 / 进入搜索，松开修饰键时不能立即粘贴，
 * 否则搜索框还没输入就关闭了。latched 一旦置位会保持到粘贴或关闭浮窗，
 * 清空搜索不会重新触发粘贴。sticky 模式本来就不在松开时粘贴。
 */
@interface PastePalBezelFocusState : NSObject {
    BOOL sticky;
    BOOL latched;
}

- (id)initWithSticky:(BOOL)isSticky;

- (BOOL)isSticky;
- (void)setSticky:(BOOL)isSticky;

// 进入搜索时锁存；sticky 模式下无需 latched
- (void)beginSearchFocus;

- (BOOL)isLatched;
- (BOOL)shouldPasteOnModifierRelease;

// 粘贴或关闭浮窗后重置
- (void)reset;

@end
