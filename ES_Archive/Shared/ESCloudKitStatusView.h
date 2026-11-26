//
//  ESCloudKitStatusView.h
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//
//  Three status dots — Link, Import, Export — drawn from
//  ESCloudKitStatusMonitor. Gray is idle, pulsing blue is in progress, green is
//  success, red is an error; clicking a dot opens a popover with the details.
//  Extracted from System Pulse so any window can show it.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface ESCloudKitStatusView : NSView

/// A self-sizing row; place it with Auto Layout.
- (instancetype)init;

@end

NS_ASSUME_NONNULL_END
