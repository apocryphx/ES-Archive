//
//  ESArchive.h
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//
//  Primary public facade for ESArchiveCore. Exposes both:
//    1. Dynamic Obj-C operation discovery & dispatch (for LLM tool bridges,
//       MCP 1.0/2.0 adapters, and CLIs), parameterized by ESArchiveVoiceProfile.
//    2. Typed convenience methods (thin wrappers over the same operations).
//

#import <Foundation/Foundation.h>
#import <ESArchiveCore/ESArchiveConfiguration.h>
#import <ESArchiveCore/ESArchiveOperationDescriptor.h>
#import <ESArchiveCore/ESArchiveOperationRegistry.h>
#import <ESArchiveCore/ESArchiveVoiceProfile.h>
#import <ESArchiveCore/ESRequestScope.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const ESArchiveErrorDomain;

typedef NS_ERROR_ENUM(ESArchiveErrorDomain, ESArchiveErrorCode) {
    ESArchiveErrorUnknownOperation = 1001,
    ESArchiveErrorStoreLoadFailed  = 1002,
    ESArchiveErrorInvalidArgument  = 1003,
};

@interface ESArchive : NSObject

/// Configure and open the archive with `configuration`.
/// Safe to call multiple times in tests (reconfigures the underlying stack).
+ (nullable instancetype)archiveWithConfiguration:(ESArchiveConfiguration *)configuration
                                            error:(NSError * _Nullable * _Nullable)error;

- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly, copy) ESArchiveConfiguration *configuration;
@property (nonatomic, readonly) ESArchiveOperationRegistry *registry;

#pragma mark - Dynamic Surface (Obj-C Runtime Dispatch)

/// All resolved operation descriptors for the given voice profile (nil = codeDefaultProfile).
- (NSArray<ESArchiveOperationDescriptor *> *)descriptorsForProfile:(nullable ESArchiveVoiceProfile *)profile;

/// Same as above with an optional per-descriptor programmatic override block.
- (NSArray<ESArchiveOperationDescriptor *> *)descriptorsForProfile:(nullable ESArchiveVoiceProfile *)profile
                                                          override:(nullable ESArchiveDescriptorOverrideBlock)overrideBlock;

/// Execute any registered ESArchiveOperation by canonical name.
/// Thread-safe: funnels Core Data work onto the main queue internally when called from
/// a background thread (e.g. Apertura's engine thread).
- (nullable NSDictionary<NSString *, id> *)executeOperationNamed:(NSString *)name
                                                       arguments:(nullable NSDictionary<NSString *, id> *)arguments
                                                           scope:(ESRequestScope *)scope
                                                           error:(NSError * _Nullable * _Nullable)error;

/// Same as above, serialized as compact UTF-8 JSON (handy for LLM tool responses).
- (nullable NSString *)executeOperationNamedAsJSON:(NSString *)name
                                         arguments:(nullable NSDictionary<NSString *, id> *)arguments
                                             scope:(ESRequestScope *)scope
                                             error:(NSError * _Nullable * _Nullable)error;

#pragma mark - Typed Convenience Surface

- (nullable NSDictionary<NSString *, id> *)searchWithQuery:(NSString *)query
                                                     limit:(NSUInteger)limit
                                                     focus:(nullable NSString *)focus
                                                      tags:(nullable NSArray<NSString *> *)tags
                                                     scope:(ESRequestScope *)scope
                                                     error:(NSError * _Nullable * _Nullable)error;

- (nullable NSDictionary<NSString *, id> *)readTitle:(NSString *)title
                                              author:(nullable NSString *)author
                                               index:(nullable NSNumber *)index
                                               scope:(ESRequestScope *)scope
                                               error:(NSError * _Nullable * _Nullable)error;

- (nullable NSDictionary<NSString *, id> *)storeBody:(NSString *)body
                                             summary:(nullable NSString *)summary
                                                type:(nullable NSString *)type
                                                tags:(nullable NSArray *)tags
                                               scope:(ESRequestScope *)scope
                                               error:(NSError * _Nullable * _Nullable)error;

- (nullable NSDictionary<NSString *, id> *)updateTitle:(NSString *)title
                                                  body:(nullable NSString *)body
                                                append:(BOOL)append
                                               summary:(nullable NSString *)summary
                                                 scope:(ESRequestScope *)scope
                                                 error:(NSError * _Nullable * _Nullable)error;

- (nullable NSDictionary<NSString *, id> *)runCLI:(NSString *)expression
                                            scope:(ESRequestScope *)scope
                                            error:(NSError * _Nullable * _Nullable)error;

#pragma mark - Lifecycle & Maintenance

/// Warm the in-memory vector cache (loads EmbeddingGemma if needed).
- (void)warmVectorCache;

/// Wait up to `timeout` seconds for queued embedding operations to finish.
- (BOOL)waitForPendingVectorsWithTimeout:(NSTimeInterval)timeout;

/// Persist any pending Core Data changes.
- (void)saveContext;

@end

NS_ASSUME_NONNULL_END
