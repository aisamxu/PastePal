//
//  RoundRecTextField.h
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import <AppKit/AppKit.h>


@interface RoundRecTextField : NSView

@property (nonatomic, nonnull, readonly) NSTextField *textField;
@property (nonatomic, nonnull, readonly) NSView *background;

@end
