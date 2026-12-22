//
//  ESVectorEngine.h
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//
//  Local-only vector embedding generation, SQLite sidecar persistence
//  (ESVectorStore), in-memory cache keyed by CDMemory.objectID, and semantic
//  search for the memory-summary corpus.
//
//  Vectors are deterministic derived data of (uuid, title, summary) + the
//  active embedder. They are never written to Core Data or synced through
//  CloudKit; CDVector/CDEmbedder remain dormant in the model for backwards
//  compatibility and one-time warm seeding of the local sidecar.
//

#import <Foundation/Foundation.h>
#import <ESArchiveCore/ESSummaryEmbedder.h>   // id<ESSummaryEmbedder>, ESEmbeddingTask

@class CDMemory, ESVectorSearchResult, NSManagedObjectID, NSManagedObjectContext;
@class NSPersistentContainer, NSPersistentStoreCoordinator, ESVectorCacheEntry;

NS_ASSUME_NONNULL_BEGIN

@interface ESVectorEngine : NSObject

+ (instancetype)shared;

/// Retrieve the engine attached to `coordinator`, if any (zero retaining).
+ (nullable instancetype)engineForCoordinator:(nullable NSPersistentStoreCoordinator *)coordinator;

/// Attach this engine to `container`: opens the sibling local SQLite sidecar
/// (or `:memory:` for in-memory stores), associates self weakly with the
/// coordinator, and registers post-commit save / remote-change observers.
- (void)attachToPersistentContainer:(NSPersistentContainer *)container;

#pragma mark - Fault-Free Vector Lookup

/// O(1) RAM lookup keyed by CDMemory.objectID. Does NOT touch Core Data or fire faults.
- (nullable NSData *)cachedVectorForMemoryID:(NSManagedObjectID *)memoryID;

/// O(1) RAM lookup keyed by CDMemory.uuid.UUIDString (fallback for unsaved temporary IDs).
- (nullable NSData *)cachedVectorForMemoryUUID:(nullable NSString *)uuidString;

#pragma mark - Embedding Generation

+ (nullable NSData *)vectorDataFromString:(NSString *)text;
+ (nullable NSData *)vectorDataFromString:(NSString *)text task:(ESEmbeddingTask)task;
+ (nullable NSData *)vectorDataFromString:(NSString *)text
                                    title:(nullable NSString *)title
                                     task:(ESEmbeddingTask)task;

#pragma mark - Vector Queue & Direct Cache Write

/// Enqueue async vector generation for a memory into the local sidecar.
/// Safe to call from any thread. Never writes to Core Data.
- (void)enqueueVectorForMemory:(CDMemory *)memory;

/// Store a precomputed embedding (e.g. from archive_store's similarity flare)
/// directly into the local sidecar + RAM cache without re-encoding or writing
/// to Core Data.
- (void)storeVectorData:(NSData *)vectorData forMemory:(CDMemory *)memory;

/// Number of operations pending in the vector queue (including active reindex).
@property (nonatomic, readonly) NSUInteger pendingVectorOperations;

/// Cancel queued vector operations (used when reconfiguring the Core Data store).
- (void)cancelPendingVectors;

/// Wait up to `timeout` seconds for pending vector operations to complete, pumping
/// the main run loop if called on the main thread. Returns YES if drained.
- (BOOL)waitForPendingVectorsWithTimeout:(NSTimeInterval)timeout;

/// Rebuild the in-memory vector cache from the local sidecar (seeding once from
/// legacy local CDVector rows if the sidecar is empty). Never writes to Core Data.
- (void)reloadVectorCache;

/// Posted on the main queue once the vector cache finishes loading or reindexing.
/// userInfo: @{ @"count": NSNumber (vector count) }
FOUNDATION_EXPORT NSNotificationName const ESVectorCacheReadyNotification;

#pragma mark - Cache Management

- (void)warmCache;

/// Immutable copy of the retrieval cache (CDMemory objectID -> entry).
/// Safe to hand to any thread.
- (NSDictionary<NSManagedObjectID *, ESVectorCacheEntry *> *)cacheSnapshot;

/// Dimension of the vectors in the cache (0 while empty). Thread-safe.
- (NSUInteger)cacheDimension;

/// Number of active vectors currently indexed in RAM. Thread-safe.
- (NSUInteger)activeVectorCount;

/// Count of non-revision CDMemory rows that have a non-empty summary but no
/// active cached vector matching their current (title, summary) hash.
- (NSUInteger)entriesWithoutActiveVectorCountInContext:(NSManagedObjectContext *)ctx;

#pragma mark - Embedder

+ (nullable id<ESSummaryEmbedder>)summaryEmbedder;

#pragma mark - Scoring

/// Ordered focus presets: @[@"day", @"week", @"month", @"none"].
+ (NSArray<NSString *> *)decayLevels;

/// Maps level name -> sigmoid parameters { d, slope, shift }.
+ (NSDictionary<NSString *, NSDictionary<NSString *, NSNumber *> *> *)decayPresets;

/// Maps level name -> short description assembled from preset values.
+ (NSDictionary<NSString *, NSString *> *)decayLevelDescriptions;

/// Default decay level used when a caller passes nil / no `focus` argument.
+ (NSString *)defaultDecayLevel;

#pragma mark - Access Tracking Push

/// Update in-RAM decay metadata for `memory` without touching Core Data vectors.
- (void)pushAccessStatsForMemory:(CDMemory *)memory;

#pragma mark - Search

- (NSArray<ESVectorSearchResult *> *)topK:(NSUInteger)k forQuery:(NSData *)queryVector;
- (NSArray<ESVectorSearchResult *> *)searchWithQuery:(NSString *)query limit:(NSUInteger)k;

/// Semantic search with per-call focus override. nil = use defaultDecayLevel.
- (NSArray<ESVectorSearchResult *> *)searchWithQuery:(NSString *)query
                                               limit:(NSUInteger)k
                                          decayLevel:(nullable NSString *)decayLevel;

/// Semantic search restricted to an explicit set of CDMemory objectIDs.
- (NSArray<ESVectorSearchResult *> *)searchWithQuery:(NSString *)query
                                               limit:(NSUInteger)k
                                          decayLevel:(nullable NSString *)decayLevel
                                    allowedMemoryIDs:(nullable NSSet<NSManagedObjectID *> *)allowed;

- (NSArray<ESVectorSearchResult *> *)similarToMemory:(CDMemory *)memory limit:(NSUInteger)k;

/// Similarity restricted to an explicit set of CDMemory objectIDs.
- (NSArray<ESVectorSearchResult *> *)similarToMemory:(CDMemory *)memory
                                               limit:(NSUInteger)k
                                    allowedMemoryIDs:(nullable NSSet<NSManagedObjectID *> *)allowed;

/// Pure cosine similarity (no decay weighting). For graph topology.
- (NSArray<ESVectorSearchResult *> *)cosineSimilarToMemory:(CDMemory *)memory limit:(NSUInteger)k;

/// Store-time similarity flare excluding `excludedMemoryID`.
/// Returns dictionaries: @{ title, score, rawScore, dateCreated?, dateModified? }.
- (NSArray<NSDictionary *> *)topKSimilarToVector:(NSData *)vector
                                           limit:(NSInteger)limit
                               excludingMemoryID:(nullable NSManagedObjectID *)excludedMemoryID;

/// Store-time similarity flare restricted to an explicit set of CDMemory objectIDs.
- (NSArray<NSDictionary *> *)topKSimilarToVector:(NSData *)vector
                                           limit:(NSInteger)limit
                               excludingMemoryID:(nullable NSManagedObjectID *)excludedMemoryID
                                allowedMemoryIDs:(nullable NSSet<NSManagedObjectID *> *)allowed;

#pragma mark - Visualization

- (NSArray<NSDictionary *> *)curveDataPointsForDecayLevel:(NSString *)decayLevel;

#pragma mark - Statistics

- (NSDictionary *)cacheStatistics;

#pragma mark - Bulk Reindex

/// Wipe the local sidecar for the active embedder and re-encode every embeddable
/// CDMemory summary asynchronously on the background queue. Zero Core Data writes.
- (void)recomputeAllVectorsWithCompletion:(void(^)(BOOL success, NSUInteger count, NSError * _Nullable error))completion;

#pragma mark - Startup Integrity

/// Diff live CDMemory rows against the local sidecar and enqueue missing or
/// hash-changed summaries.
- (void)backfillMissingVectorsWithCompletion:(void(^)(NSUInteger backfilledCount))completion;

#pragma mark - Maintenance surface

- (nullable NSString *)pendingEmbedderIdentifier;

/// Diagnostic compatibility report. Since vectors live in the local sidecar,
/// Core Data never accumulates stale synced vector rows.
- (NSDictionary *)staleVectorReport;

/// Synchronously clear all vectors for the active embedder from the local sidecar
/// and RAM cache. Returns the deleted count. Zero Core Data writes.
- (NSUInteger)eraseVectorsForActiveEmbedder;

/// Synchronously remove empty non-locked CDMemory rows and prune orphan UUIDs
/// from the local sidecar. Does not touch CDVector or CDEmbedder.
- (NSDictionary *)cleanArchive;

@end

NS_ASSUME_NONNULL_END
