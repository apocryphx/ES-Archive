//
//  ESArchiveOperation.h
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//
//  Transport-free Objective-C protocol for dynamically discovered archive
//  operations. Each conforming class owns its immutable parameter schema and
//  fallback default descriptions; voice profiles overlay prose and curation on
//  top without being able to break the structural contract.
//

#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>
#import <ESArchiveCore/ESRequestScope.h>

NS_ASSUME_NONNULL_BEGIN

@protocol ESArchiveOperation <NSObject>
@required

/// Canonical operation name (e.g. @"archive_read", @"archive_search").
+ (NSString *)operationName;

/// Code-owned structural contract + fallback default prose:
///   @{ @"name": ...,
///      @"description": ...,
///      @"annotations": @{ @"readOnlyHint": @(BOOL), @"destructiveHint": @(BOOL) },
///      @"inputSchema": @{ @"type": @"object", @"properties": ..., @"required": ... } }
+ (NSDictionary<NSString *, id> *)defaultDefinition;

/// Execute the operation. `scope` carries the caller's persona identity.
+ (nullable NSDictionary<NSString *, id> *)executeWithArguments:(NSDictionary<NSString *, id> *)arguments
                                                persistentStore:(NSPersistentContainer *)store
                                                          scope:(ESRequestScope *)scope
                                                          error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
