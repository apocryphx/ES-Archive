//
//  ESWriteGuard.h
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//
//  Every tool call shares one long-lived context. A save that fails leaves its
//  changes pending there: a later read shows them as if stored, and the next
//  good save — anyone's — commits them. The guard runs between a tool and its
//  reply, so a failed write is reported as failed and leaves nothing behind.
//

#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>

NS_ASSUME_NONNULL_BEGIN

@interface ESWriteGuard : NSObject

/// Leave `context` clean after a tool ran. Call on the context's queue.
///
/// - `toolError` set: the tool reported failure. Its pending changes are
///   discarded; returns NO with that error.
/// - Changes still pending: the tool's own save failed without being reported,
///   or never ran. They are saved now; if that fails they are discarded and the
///   call returns NO. That covers what was pending: a tool that saves more than
///   once may already have stored an earlier step. Unsaved access statistics alone
///   (a read) are discarded without failing the call.
/// - Nothing pending: returns YES.
+ (BOOL)settleContext:(NSManagedObjectContext *)context
            toolError:(nullable NSError *)toolError
                error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
