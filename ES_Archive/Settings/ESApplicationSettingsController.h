//
//  ESApplicationSettingsController.h
//  ES Archive MCP
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//
//  Created by Kolja Wawrowsky on 4/20/26.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The app-settings window: Dock vs Menu-bar mode, launch at login, and the
/// iCloud sync status. Built in code by -loadView — there is no NIB and no
/// storyboard. Backed by ESAppConfig.
@interface ESApplicationSettingsController : NSViewController

// Activation-mode radio pair (Dock / Menu-bar only)
@property (nonatomic, strong) NSButton *dockModeRadio;
@property (nonatomic, strong) NSButton *menuBarModeRadio;

// Launch behavior checkboxes
@property (nonatomic, strong) NSButton *launchAtLoginCheckbox;
@property (nonatomic, strong) NSButton *showMainWindowCheckbox;

// Action
@property (nonatomic, strong) NSButton *applyButton;

/// Present the settings window (creating it once), bringing the app forward.
+ (void)showSettings;

@end

NS_ASSUME_NONNULL_END
