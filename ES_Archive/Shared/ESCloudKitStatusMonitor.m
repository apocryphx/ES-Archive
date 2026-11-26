//
//  ESCloudKitStatusMonitor.m
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import "ESCloudKitStatusMonitor.h"
#import <CoreData/CoreData.h>

NSNotificationName const ESCloudKitStatusDidChangeNotification = @"ESCloudKitStatusDidChange";
NSString * const ESCloudKitStatusChannelKey = @"channel";
NSNotificationName const ESCloudKitLinkDidBecomeActiveNotification = @"ESCloudKitLinkDidBecomeActive";

@implementation ESCloudKitChannelStatus

- (instancetype)initWithState:(ESCloudKitState)state date:(nullable NSDate *)date error:(nullable NSError *)error {
    if ((self = [super init])) {
        _state = state;
        _date = date;
        _error = error;
    }
    return self;
}

@end

@interface ESCloudKitStatusMonitor ()
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, ESCloudKitChannelStatus *> *statuses;
@property (nonatomic, readwrite) BOOL linkActive;
@end

@implementation ESCloudKitStatusMonitor

+ (instancetype)shared {
    static ESCloudKitStatusMonitor *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[ESCloudKitStatusMonitor alloc] init]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _statuses = [NSMutableDictionary dictionary];
        // ESCoreDataStack observes the same notification for logging; this is a
        // parallel observer that keeps the latest state per channel.
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(eventChanged:)
                                                   name:NSPersistentCloudKitContainerEventChangedNotification
                                                 object:nil];
    }
    return self;
}

- (ESCloudKitChannelStatus *)statusForChannel:(ESCloudKitChannel)channel {
    return self.statuses[@(channel)]
        ?: [[ESCloudKitChannelStatus alloc] initWithState:ESCloudKitStateIdle date:nil error:nil];
}

- (void)eventChanged:(NSNotification *)note {
    NSPersistentCloudKitContainerEvent *event = note.userInfo[NSPersistentCloudKitContainerEventUserInfoKey];
    if (!event) return;

    ESCloudKitChannel channel;
    switch (event.type) {
        case NSPersistentCloudKitContainerEventTypeSetup:  channel = ESCloudKitChannelLink;   break;
        case NSPersistentCloudKitContainerEventTypeImport: channel = ESCloudKitChannelImport; break;
        case NSPersistentCloudKitContainerEventTypeExport: channel = ESCloudKitChannelExport; break;
        default: return;
    }

    ESCloudKitState state = event.error     ? ESCloudKitStateError
                          : event.succeeded ? ESCloudKitStateSuccess
                          :                   ESCloudKitStateActive;
    NSDate *date = event.endDate ?: event.startDate ?: [NSDate now];
    NSError *error = event.error;

    // The one-shot Setup event fires early and is easy to miss, but a successful
    // Import or Export is itself proof the link is live, so either lights it.
    BOOL provesLink = (state == ESCloudKitStateSuccess);

    // These notifications can arrive off the main queue; state and the
    // notifications derived from it are main-queue only.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (provesLink && channel != ESCloudKitChannelLink) {
            [self setState:ESCloudKitStateSuccess date:date error:nil forChannel:ESCloudKitChannelLink];
        }
        [self setState:state date:date error:error forChannel:channel];

        if (provesLink && !self.linkActive) {
            self.linkActive = YES;
            [NSNotificationCenter.defaultCenter postNotificationName:ESCloudKitLinkDidBecomeActiveNotification
                                                              object:self];
        }
    });
}

- (void)setState:(ESCloudKitState)state
            date:(NSDate *)date
           error:(nullable NSError *)error
      forChannel:(ESCloudKitChannel)channel {
    self.statuses[@(channel)] = [[ESCloudKitChannelStatus alloc] initWithState:state date:date error:error];
    [NSNotificationCenter.defaultCenter postNotificationName:ESCloudKitStatusDidChangeNotification
                                                      object:self
                                                    userInfo:@{ESCloudKitStatusChannelKey: @(channel)}];
}

@end
