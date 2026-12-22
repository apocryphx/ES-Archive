//
//  ESCoreDataStack.h
//  ES Archive
//
//  Singleton wrapper for NSPersistentCloudKitContainer.
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>

NS_ASSUME_NONNULL_BEGIN

/// Posted when the persistent store fails to load. `userInfo[@"message"]`
/// is a human-readable NSString describing the failure. Nothing observes it
/// at present; it is the hook for surfacing store failures in the UI.
FOUNDATION_EXPORT NSNotificationName const ESCoreDataStackErrorNotification;

/// Runs a block synchronously on the main thread and returns its result.
/// If already on the main thread, the block executes immediately.
/// Use this for all Core Data viewContext access from background threads.
FOUNDATION_EXPORT id _Nullable ExecuteOnMainThread(id _Nullable (^block)(void));

@class ESArchiveConfiguration;

@interface ESCoreDataStack : NSObject

@property (class, readonly, strong) ESCoreDataStack *shared;
@property (readonly, strong) NSPersistentContainer *persistentContainer;
@property (readonly, strong) NSManagedObjectContext *viewContext;

/// Configure and load the persistent store according to `configuration`.
/// Safe to call again (replaces any prior container — useful for tests).
- (BOOL)configureWithConfiguration:(ESArchiveConfiguration *)configuration
                             error:(NSError * _Nullable * _Nullable)error;

- (void)saveContext;
- (void)resetPersistentContainer;
- (void)triggerCloudKitSync;
- (void)startObservingCloudKitEvents;
- (void)stopObservingCloudKitEvents;

@end

NS_ASSUME_NONNULL_END
