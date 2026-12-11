//
//  main.m
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//

#import <Cocoa/Cocoa.h>

int main(int argc, char *argv[])
{
    @autoreleasepool {
        // 语言偏好必须在 MainMenu.xib 加载前写入 AppleLanguages，
        // 这样 nib、Localizable.strings 与 InfoPlist.strings 才会选中对应语言。
        NSString *preferredLanguage = [[NSUserDefaults standardUserDefaults] stringForKey:@"preferredLanguage"];
        if (preferredLanguage.length > 0) {
            if ([preferredLanguage isEqualToString:@"system"]) {
                [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"AppleLanguages"];
            } else {
                [[NSUserDefaults standardUserDefaults] setObject:[NSArray arrayWithObject:preferredLanguage]
                                                          forKey:@"AppleLanguages"];
            }
        }
    }
    return NSApplicationMain(argc, (const char **)argv);
}
