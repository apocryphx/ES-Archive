//
//  ESCloudKitStatusMonitor.h
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//
//  The CloudKit sync state of this process, kept from the moment the monitor is
//  created. Extracted from System Pulse, where the same observation lived inside
//  the dashboard's view controller and therefore only began once the dashboard
//  was opened — routinely after the one-shot Setup event had already fired.
//
//  Foundation and Core Data only, so the engine can start it before the
//  persistent container exists. ESCloudKitStatusView draws it.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The three things NSPersistentCloudKitContainer reports on.
typedef NS_ENUM(NSInteger, ESCloudKitChannel) {
    ESCloudKitChannelLink,     // Setup; also proven by any successful Import/Export
    ESCloudKitChannelImport,
    ESCloudKitChannelExport,
};

typedef NS_ENUM(NSInteger, ESCloudKitState) {
    ESCloudKitStateIdle,       // nothing seen yet
    ESCloudKitStateActive,     // an event started and has not finished
    ESCloudKitStateSuccess,
    ESCloudKitStateError,
};

/// The latest event seen on one channel. Immutable.
@interface ESCloudKitChannelStatus : NSObject
@property (nonatomic, readonly) ESCloudKitState state;
@property (nonatomic, readonly, nullable) NSDate *date;
@property (nonatomic, readonly, nullable) NSError *error;
@end

/// Posted on the main queue whenever a channel's status changes. userInfo
/// carries ESCloudKitStatusChannelKey (an NSNumber wrapping ESCloudKitChannel).
extern NSNotificationName const ESCloudKitStatusDidChangeNotification;
extern NSString * const ESCloudKitStatusChannelKey;

/// Posted on the main queue once per process, the first time the link is known
/// to be live.
extern NSNotificationName const ESCloudKitLinkDidBecomeActiveNotification;

@interface ESCloudKitStatusMonitor : NSObject

/// Creating the monitor starts the observation. Call early (before the
/// persistent container loads) to catch the Setup event; a later first call
/// still works, since a successful Import or Export also proves the link.
+ (instancetype)shared;

/// Main queue only.
- (ESCloudKitChannelStatus *)statusForChannel:(ESCloudKitChannel)channel;

/// YES once the link has been seen live. Main queue only.
@property (nonatomic, readonly) BOOL linkActive;

@end

NS_ASSUME_NONNULL_END
