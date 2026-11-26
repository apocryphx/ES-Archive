//
//  NSViewController+ESUIHelpers.m
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import "NSViewController+ESUIHelpers.h"

@implementation NSViewController (ESUIHelpers)

- (NSTextField *)es_labelWithString:(NSString *)string {
    NSTextField *t = [NSTextField labelWithString:string];
    t.lineBreakMode = NSLineBreakByWordWrapping;
    return t;
}

- (void)es_presentWarningTitle:(NSString *)title message:(NSString *)message {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText     = title;
    a.informativeText = message;
    a.alertStyle      = NSAlertStyleWarning;
    [a addButtonWithTitle:@"OK"];
    if (self.view.window) {
        [a beginSheetModalForWindow:self.view.window completionHandler:nil];
    } else {
        [a runModal];
    }
}

@end
