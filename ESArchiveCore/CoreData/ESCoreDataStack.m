//
//  ESCoreDataStack.m
//  ES Archive
//
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import "ESCoreDataStack.h"
#import "ESArchiveConfiguration.h"
#import "ESLog.h"
#import <CloudKit/CloudKit.h>

NSNotificationName const ESCoreDataStackErrorNotification = @"ESCoreDataStackError";

static void ESPostCoreDataStackError(NSString *message) {
    if (message.length == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter]
            postNotificationName:ESCoreDataStackErrorNotification
                          object:nil
                        userInfo:@{ @"message": message }];
    });
}

#pragma mark - Main Thread Helper

id _Nullable ExecuteOnMainThread(id _Nullable (^block)(void)) {
    if ([NSThread isMainThread]) {
        return block();
    } else {
        __block id result = nil;
        dispatch_sync(dispatch_get_main_queue(), ^{
            result = block();
        });
        return result;
    }
}

@implementation ESCoreDataStack {
    id _cloudKitEventObserver;
    ESArchiveConfiguration *_configuration;
}

@synthesize persistentContainer = _persistentContainer;

#pragma mark - Singleton

+ (ESCoreDataStack *)shared {
    static ESCoreDataStack *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[ESCoreDataStack alloc] init];
    });
    return instance;
}

#pragma mark - Model Resolution

+ (nullable NSManagedObjectModel *)loadManagedObjectModel:(NSError **)error {
    NSBundle *frameworkBundle = [NSBundle bundleForClass:self];
    NSURL *modelURL = [frameworkBundle URLForResource:@"Electric_Sheep" withExtension:@"momd"];
    if (!modelURL) {
        modelURL = [[NSBundle mainBundle] URLForResource:@"Electric_Sheep" withExtension:@"momd"];
    }
    if (!modelURL) {
        if (error) {
            *error = [NSError errorWithDomain:@"ESArchiveCore"
                                         code:1001
                                     userInfo:@{NSLocalizedDescriptionKey: @"Electric_Sheep.momd not found in ESArchiveCore or main bundle"}];
        }
        return nil;
    }
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    if (!model && error) {
        *error = [NSError errorWithDomain:@"ESArchiveCore"
                                     code:1002
                                 userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Failed to initialize NSManagedObjectModel from %@", modelURL.path]}];
    }
    return model;
}

#pragma mark - Configuration

- (BOOL)configureWithConfiguration:(ESArchiveConfiguration *)configuration
                             error:(NSError **)error {
    @synchronized (self) {
        [self stopObservingCloudKitEvents];
        _persistentContainer = nil;
        _configuration = [configuration copy] ?: [ESArchiveConfiguration defaultConfiguration];

        NSManagedObjectModel *model = [ESCoreDataStack loadManagedObjectModel:error];
        if (!model) {
            return NO;
        }

        NSPersistentContainer *container = nil;
        if (_configuration.storeMode == ESArchiveStoreModeCloudKit) {
            container = [[NSPersistentCloudKitContainer alloc] initWithName:@"Electric_Sheep"
                                                       managedObjectModel:model];
        } else {
            container = [[NSPersistentContainer alloc] initWithName:@"Electric_Sheep"
                                                 managedObjectModel:model];
        }

        NSPersistentStoreDescription *desc = container.persistentStoreDescriptions.firstObject
            ?: [[NSPersistentStoreDescription alloc] init];

        if (_configuration.storeMode == ESArchiveStoreModeInMemory) {
            desc.type = NSSQLiteStoreType;
            desc.URL = [NSURL fileURLWithPath:@"/dev/null"];
        } else if (_configuration.storeURL) {
            NSURL *dir = _configuration.storeURL.URLByDeletingLastPathComponent;
            if (dir) {
                [[NSFileManager defaultManager] createDirectoryAtURL:dir
                                         withIntermediateDirectories:YES
                                                          attributes:nil
                                                               error:nil];
            }
            desc.URL = _configuration.storeURL;
        } else if (_configuration.storeMode == ESArchiveStoreModeLocalSQLite) {
            NSURL *appSupport = [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                                                       inDomains:NSUserDomainMask].firstObject;
            NSURL *dir = [appSupport URLByAppendingPathComponent:@"ESArchiveCore" isDirectory:YES];
            [[NSFileManager defaultManager] createDirectoryAtURL:dir
                                     withIntermediateDirectories:YES
                                                      attributes:nil
                                                           error:nil];
            desc.URL = [dir URLByAppendingPathComponent:@"Electric_Sheep.sqlite"];
        }
        // In ESArchiveStoreModeCloudKit with storeURL == nil, keep Core Data's
        // default container URL so existing Mac App Store installs open untouched.

        if (_configuration.storeMode == ESArchiveStoreModeCloudKit &&
            _configuration.cloudKitContainerIdentifier.length > 0) {
            desc.cloudKitContainerOptions = [[NSPersistentCloudKitContainerOptions alloc]
                initWithContainerIdentifier:_configuration.cloudKitContainerIdentifier];
        }
        // In ESArchiveStoreModeCloudKit with cloudKitContainerIdentifier == nil/empty,
        // leave cloudKitContainerOptions at default so app entitlements drive the container.

        [desc setOption:@YES forKey:NSPersistentHistoryTrackingKey];
        [desc setOption:@YES forKey:NSPersistentStoreRemoteChangeNotificationPostOptionKey];
        container.persistentStoreDescriptions = @[ desc ];

        if (_configuration.storeMode == ESArchiveStoreModeCloudKit) {
            // Observe BEFORE loading stores so the one-shot Setup event is captured.
            [self startObservingCloudKitEvents];
        }

        __block NSError *loadError = nil;
        [container loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *storeDescription, NSError *err) {
            if (err) {
                loadError = err;
                NSLog(@"ESCoreDataStack load error %@, %@", err, err.userInfo);
                NSString *url = storeDescription.URL.path ?: @"(no url)";
                NSString *msg = [NSString stringWithFormat:
                    @"Core Data load failed: %@ (code %ld, domain %@) — store: %@",
                    err.localizedDescription, (long)err.code, err.domain, url];
                ESPostCoreDataStackError(msg);
                if (err.userInfo.count > 0) {
                    ESPostCoreDataStackError([NSString stringWithFormat:@"userInfo: %@", err.userInfo]);
                }
            }
        }];

        if (loadError) {
            if (error) *error = loadError;
            return NO;
        }

        container.viewContext.automaticallyMergesChangesFromParent = YES;
        container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy;
        // No undo manager on the view context (see note in persistentContainer).
        _persistentContainer = container;
        return YES;
    }
}

#pragma mark - Core Data Stack

- (NSPersistentContainer *)persistentContainer {
    @synchronized (self) {
        if (_persistentContainer == nil) {
            NSError *modelErr = nil;
            NSManagedObjectModel *model = [ESCoreDataStack loadManagedObjectModel:&modelErr];
            if (!model) {
                NSLog(@"ESCoreDataStack: failed to load model: %@", modelErr);
                ESPostCoreDataStackError(modelErr.localizedDescription ?: @"Electric_Sheep.momd missing");
                return nil;
            }
            _persistentContainer = [[NSPersistentCloudKitContainer alloc] initWithName:@"Electric_Sheep"
                                                                    managedObjectModel:model];

            // Must be set BEFORE loading stores
            NSPersistentStoreDescription *desc = _persistentContainer.persistentStoreDescriptions.firstObject;
            [desc setOption:@YES forKey:NSPersistentHistoryTrackingKey];
            [desc setOption:@YES forKey:NSPersistentStoreRemoteChangeNotificationPostOptionKey];

            [self startObservingCloudKitEvents];

            [_persistentContainer loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *storeDescription, NSError *error) {
                if (error != nil) {
                    NSLog(@"NSPersistentCloudKitContainer error %@, %@", error, error.userInfo);
                    NSString *url = storeDescription.URL.path ?: @"(no url)";
                    NSString *msg = [NSString stringWithFormat:
                        @"Core Data load failed: %@ (code %ld, domain %@) — store: %@",
                        error.localizedDescription, (long)error.code, error.domain, url];
                    ESPostCoreDataStackError(msg);
                    if (error.userInfo.count > 0) {
                        ESPostCoreDataStackError([NSString stringWithFormat:@"userInfo: %@", error.userInfo]);
                    }
                    return;
                }
                [NSOperationQueue.mainQueue addOperationWithBlock:^{
                    NSManagedObjectContext *context = self->_persistentContainer.viewContext;
                    context.automaticallyMergesChangesFromParent = YES;
                    context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy;
                    // No undo manager on the view context: nothing in the app undoes,
                    // and an uncapped NSUndoManager retains every inserted object
                    // for the life of the process (~140 KB per stored entry under
                    // bulk import). Core Data's default is nil.
                }];
            }];
        }
    }
    return _persistentContainer;
}

- (NSManagedObjectContext *)viewContext {
    return self.persistentContainer.viewContext;
}

#pragma mark - Saving

- (void)saveContext {
    NSManagedObjectContext *context = self.persistentContainer.viewContext;
    if (![context hasChanges]) {
        return;
    }
    NSError *error = nil;
    if (![context save:&error]) {
        NSLog(@"Unresolved Core Data save error: %@, %@", error, error.userInfo);
    }
}

#pragma mark - Reset

- (void)resetPersistentContainer {
    NSPersistentContainer *container = self.persistentContainer;
    NSPersistentStoreCoordinator *coordinator = container.persistentStoreCoordinator;

    for (NSPersistentStore *store in coordinator.persistentStores) {
        NSURL *storeURL = store.URL;
        NSError *removeError = nil;

        [coordinator removePersistentStore:store error:&removeError];
        if (removeError) {
            NSLog(@"Failed to remove store: %@", removeError);
            continue;
        }

        NSError *fileError = nil;
        [[NSFileManager defaultManager] removeItemAtURL:storeURL error:&fileError];
        if (fileError) {
            NSLog(@"Failed to delete store file: %@", fileError);
        }

        NSError *addError = nil;
        [coordinator addPersistentStoreWithType:NSSQLiteStoreType
                                  configuration:nil
                                            URL:storeURL
                                        options:nil
                                          error:&addError];
        if (addError) {
            NSLog(@"Failed to re-add store: %@", addError);
        } else {
            ESLog(@"Persistent store reset successfully.");
        }
    }
}

#pragma mark - CloudKit Sync

- (void)triggerCloudKitSync {
    ESLog(@"Triggering CloudKit sync...");
    [self saveContext];
    NSManagedObjectContext *context = self.viewContext;
    [context performBlock:^{
        [context refreshAllObjects];
        ESLog(@"CloudKit sync refresh completed");
    }];
}

- (void)startObservingCloudKitEvents {
    if (_cloudKitEventObserver) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    _cloudKitEventObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:NSPersistentCloudKitContainerEventChangedNotification
                    object:nil
                     queue:nil
                usingBlock:^(NSNotification *notification) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        NSPersistentCloudKitContainerEvent *event = notification.userInfo[NSPersistentCloudKitContainerEventUserInfoKey];
        if (event) {
            [strongSelf handleCloudKitEvent:event];
        }
    }];
    ESLog(@"Started observing CloudKit sync events");
}

- (void)stopObservingCloudKitEvents {
    if (_cloudKitEventObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:_cloudKitEventObserver];
        _cloudKitEventObserver = nil;
        ESLog(@"Stopped observing CloudKit sync events");
    }
}

- (void)handleCloudKitEvent:(NSPersistentCloudKitContainerEvent *)event {
    NSString *eventType = @"Unknown";
    if (event.type == NSPersistentCloudKitContainerEventTypeSetup) {
        eventType = @"Setup";
    } else if (event.type == NSPersistentCloudKitContainerEventTypeImport) {
        eventType = @"Import";
    } else if (event.type == NSPersistentCloudKitContainerEventTypeExport) {
        eventType = @"Export";
    }
    if (event.error) {
        // CloudKit sync state is shown to the user by the iCloud Sync dots in
        // Settings (ESCloudKitStatusView), so sync errors are not also posted
        // as store errors. Just log them for diagnosis — the local Core Data
        // store works regardless of whether CloudKit is reachable.
        NSLog(@"CloudKit %@ event error: %@ userInfo=%@", eventType, event.error, event.error.userInfo);
        NSError *underlying = event.error.userInfo[NSUnderlyingErrorKey];
        if (underlying) {
            NSLog(@"CloudKit %@ underlying error: %@ (code %ld, domain %@)",
                  eventType, underlying.localizedDescription,
                  (long)underlying.code, underlying.domain);
        }
        NSNumber *retryAfter = event.error.userInfo[CKErrorRetryAfterKey];
        if (retryAfter != nil) {
            NSLog(@"CloudKit %@ retry after: %@s", eventType, retryAfter);
        }
    } else if (event.succeeded) {
        ESLog(@"CloudKit %@ event succeeded", eventType);
    } else {
        ESLog(@"CloudKit %@ event started", eventType);
    }
}

- (void)dealloc {
    [self stopObservingCloudKitEvents];
}

@end
