//
//  ESVectorStore.h
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//
//  Local-only SQLite sidecar index for summary embedding vectors.
//  Vectors are deterministic derived data and never sync through CloudKit.
//
//  Disk rows are keyed by durable CDMemory.uuid plus SHA-256(title + "\0" + summary)
//  so unchanged entries never re-embed across launches or remote syncs.
//  For in-memory Core Data stores (/dev/null or nil URL), opens ":memory:".
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ESVectorStore : NSObject

/// Sibling `<basename>.vectors.sqlite` URL for a Core Data SQLite store URL.
/// Returns nil for nil or `/dev/null` (in-memory) store URLs.
+ (nullable NSURL *)sidecarURLForCoreDataStoreURL:(nullable NSURL *)storeURL;

/// SHA-256 digest of UTF-8 `(title ?: "") + "\0" + (summary ?: "")`.
+ (NSData *)contentHashForTitle:(nullable NSString *)title
                        summary:(nullable NSString *)summary;

/// Open (or create) the sidecar database at `url`, or `:memory:` when `url` is nil.
- (nullable instancetype)initWithURL:(nullable NSURL *)url
                               error:(NSError * _Nullable * _Nullable)error NS_DESIGNATED_INITIALIZER;

- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly, nullable) NSURL *storeURL;

- (void)close;

/// Load every cached row for `embedderID`.
/// Returns map: `memoryUUIDString -> @{ @"contentHash": NSData, @"vector": NSData, @"dim": NSNumber }`.
- (NSDictionary<NSString *, NSDictionary<NSString *, id> *> *)loadAllForEmbedderIdentifier:(NSString *)embedderID;

- (BOOL)upsertVector:(NSData *)vector
                 dim:(NSUInteger)dim
         contentHash:(NSData *)hash
  embedderIdentifier:(NSString *)embedderID
       forMemoryUUID:(NSString *)uuidString;

/// Batch-upsert rows in a single transaction. Each dict expects keys:
///   `uuid` (NSString), `embedderID` (NSString), `contentHash` (NSData),
///   `dim` (NSNumber), `vector` (NSData).
- (void)upsertBatch:(NSArray<NSDictionary<NSString *, id> *> *)rows;

- (BOOL)deleteVectorForMemoryUUID:(NSString *)uuidString;

/// Delete all rows for `embedderID` (or ALL rows when `embedderID` is nil).
- (NSUInteger)deleteAllForEmbedderIdentifier:(nullable NSString *)embedderID;

/// Delete rows whose `memory_uuid` is not in `liveUUIDs`.
- (NSUInteger)deleteVectorsNotInUUIDSet:(NSSet<NSString *> *)liveUUIDs;

- (NSUInteger)countForEmbedderIdentifier:(NSString *)embedderID;

@end

NS_ASSUME_NONNULL_END
