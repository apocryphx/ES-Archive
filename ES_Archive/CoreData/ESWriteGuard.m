//
//  ESWriteGuard.m
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import "ESWriteGuard.h"

@implementation ESWriteGuard

/// YES when everything pending is bookkeeping about reading: losing it costs a
/// count, not content.
+ (BOOL)onlyAccessStatsPendingIn:(NSManagedObjectContext *)context {
    if (context.insertedObjects.count > 0 || context.deletedObjects.count > 0) return NO;
    NSSet<NSString *> *stats = [NSSet setWithObjects:@"accessCount", @"dateAccessed", @"lastAccessed", nil];
    for (NSManagedObject *object in context.updatedObjects) {
        if (![[NSSet setWithArray:object.changedValues.allKeys] isSubsetOfSet:stats]) return NO;
    }
    return YES;
}

+ (BOOL)settleContext:(NSManagedObjectContext *)context
            toolError:(NSError *)toolError
                error:(NSError **)error {
    if (toolError) {
        [context rollback];
        if (error) *error = toolError;
        return NO;
    }
    if (!context.hasChanges) return YES;

    BOOL onlyStats = [self onlyAccessStatsPendingIn:context];
    NSError *saveError = nil;
    if ([context save:&saveError]) return YES;

    NSLog(@"[ESWriteGuard] save failed, discarding pending changes: %@", saveError);
    [context rollback];
    if (onlyStats) return YES;

    if (error) {
        NSMutableDictionary *info = [NSMutableDictionary dictionary];
        info[NSLocalizedDescriptionKey] = [NSString stringWithFormat:
            @"Not saved: %@ The unsaved changes were discarded.",
            saveError.localizedDescription ?: @"the store refused the write."];
        info[NSUnderlyingErrorKey] = saveError;
        *error = [NSError errorWithDomain:saveError.domain ?: NSCocoaErrorDomain
                                     code:saveError ? saveError.code : NSPersistentStoreSaveError
                                 userInfo:info];
    }
    return NO;
}

@end
