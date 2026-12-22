//
//  ESVectorEngine.m
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import "ESVectorEngine.h"
#import "ESVectorStore.h"
#import "ESVectorCacheEntry.h"
#import "ESVectorSearchResult.h"
#import "ESCoreDataStack.h"
#import "ESLog.h"
#import "ESTopKScores.h"
#import "CDMemory.h"
#import "ESSummaryEmbedder.h"
#import <objc/runtime.h>
#import <stdatomic.h>

@import Accelerate;

NSNotificationName const ESVectorCacheReadyNotification = @"ESVectorCacheReady";

static const void *kESVectorEngineCoordinatorKey = &kESVectorEngineCoordinatorKey;

@interface _ESWeakVectorEngineBox : NSObject
@property (nonatomic, weak) ESVectorEngine *engine;
@end

@implementation _ESWeakVectorEngineBox
@end

@interface ESVectorEngine () {
    dispatch_queue_t _isolationQueue;
    atomic_int _pendingFenceOps;
    atomic_int _reindexOpsInFlight;
    atomic_uint_fast64_t _storeGeneration;

    id _didSaveObserver;
    id _remoteChangeObserver;
    BOOL _remoteSyncScheduled;
}

@property (nonatomic, strong) NSMutableDictionary<NSManagedObjectID *, ESVectorCacheEntry *> *entriesByMemoryID;
@property (nonatomic, strong) NSMutableDictionary<NSManagedObjectID *, NSData *> *hashByMemoryID;
@property (nonatomic, strong) NSMutableDictionary<NSManagedObjectID *, NSString *> *uuidByMemoryID;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSManagedObjectID *> *memoryIDByUUID;
@property (nonatomic, strong) NSOperationQueue *vectorQueue;
@property (nonatomic, strong, nullable) ESVectorStore *vectorStore;
@property (nonatomic, weak, nullable) NSPersistentContainer *attachedContainer;
@property (nonatomic) NSUInteger dimension;
@property (nonatomic, strong, nullable) id<ESSummaryEmbedder> summaryEmbedder;

@end

@implementation ESVectorEngine

#pragma mark - Singleton & Coordinator Association

+ (instancetype)shared {
    static ESVectorEngine *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[ESVectorEngine alloc] initPrivate];
    });
    return instance;
}

+ (nullable instancetype)engineForCoordinator:(nullable NSPersistentStoreCoordinator *)coordinator {
    if (!coordinator) return nil;
    _ESWeakVectorEngineBox *box = objc_getAssociatedObject(coordinator, kESVectorEngineCoordinatorKey);
    return box.engine;
}

- (instancetype)initPrivate {
    self = [super init];
    if (self) {
        _entriesByMemoryID = [NSMutableDictionary dictionary];
        _hashByMemoryID = [NSMutableDictionary dictionary];
        _uuidByMemoryID = [NSMutableDictionary dictionary];
        _memoryIDByUUID = [NSMutableDictionary dictionary];
        _isolationQueue = dispatch_queue_create("com.esarchive.vectorengine.isolation", DISPATCH_QUEUE_CONCURRENT);
        _dimension = 0;

        _vectorQueue = [[NSOperationQueue alloc] init];
        _vectorQueue.maxConcurrentOperationCount = 1;
        _vectorQueue.name = @"com.esarchive.vectorengine.vectorqueue";
        _vectorQueue.qualityOfService = NSQualityOfServiceUtility;

        _summaryEmbedder = ESSummaryEmbedderForCurrentLocale();
        if (!_summaryEmbedder) {
            NSLog(@"ESVectorEngine: no summary embedder registered — "
                  @"check that EmbeddingGemmaEmbedder is linked and its assets are bundled");
        }
    }
    return self;
}

- (void)dealloc {
    [self removeStoreObservers];
}

#pragma mark - Store Attachment & Observers

- (void)removeStoreObservers {
    if (_didSaveObserver) {
        [NSNotificationCenter.defaultCenter removeObserver:_didSaveObserver];
        _didSaveObserver = nil;
    }
    if (_remoteChangeObserver) {
        [NSNotificationCenter.defaultCenter removeObserver:_remoteChangeObserver];
        _remoteChangeObserver = nil;
    }
}

- (void)attachToPersistentContainer:(NSPersistentContainer *)container {
    if (!container) return;

    [self removeStoreObservers];
    [self cancelPendingVectors];
    atomic_fetch_add_explicit(&_storeGeneration, 1, memory_order_relaxed);

    ESVectorStore *oldStore = self.vectorStore;
    self.vectorStore = nil;
    [oldStore close];

    dispatch_barrier_sync(_isolationQueue, ^{
        [self.entriesByMemoryID removeAllObjects];
        [self.hashByMemoryID removeAllObjects];
        [self.uuidByMemoryID removeAllObjects];
        [self.memoryIDByUUID removeAllObjects];
        self.dimension = 0;
    });

    NSURL *coreDataURL = container.persistentStoreCoordinator.persistentStores.firstObject.URL
        ?: container.persistentStoreDescriptions.firstObject.URL;
    NSURL *sidecarURL = [ESVectorStore sidecarURLForCoreDataStoreURL:coreDataURL];

    NSError *openErr = nil;
    ESVectorStore *store = [[ESVectorStore alloc] initWithURL:sidecarURL error:&openErr];
    if (!store) {
        NSLog(@"ESVectorEngine: failed to open local vector sidecar at %@: %@",
              sidecarURL.path ?: @":memory:", openErr.localizedDescription);
    }
    self.vectorStore = store;
    self.attachedContainer = container;

    NSPersistentStoreCoordinator *psc = container.persistentStoreCoordinator;
    if (psc) {
        _ESWeakVectorEngineBox *box = [[_ESWeakVectorEngineBox alloc] init];
        box.engine = self;
        objc_setAssociatedObject(psc, kESVectorEngineCoordinatorKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    __weak typeof(self) weakSelf = self;
    _didSaveObserver = [NSNotificationCenter.defaultCenter
        addObserverForName:NSManagedObjectContextDidSaveNotification
                    object:container.viewContext
                     queue:nil
                usingBlock:^(NSNotification *note) {
        [weakSelf handleContextDidSave:note];
    }];

    if (psc) {
        _remoteChangeObserver = [NSNotificationCenter.defaultCenter
            addObserverForName:NSPersistentStoreRemoteChangeNotification
                        object:psc
                         queue:nil
                    usingBlock:^(NSNotification *note) {
            [weakSelf scheduleRemoteChangeSync];
        }];
    }
}

- (void)ensureAttached {
    NSPersistentContainer *current = [ESCoreDataStack shared].persistentContainer;
    if (current && current != self.attachedContainer) {
        [self attachToPersistentContainer:current];
    }
}

- (void)handleContextDidSave:(NSNotification *)note {
    NSDictionary *info = note.userInfo;
    if (!info) return;

    // 1. Deleted CDMemory rows (non-revision): remove immediately.
    NSMutableArray<NSManagedObjectID *> *deletedIDs = [NSMutableArray array];
    for (NSManagedObject *obj in info[NSDeletedObjectsKey]) {
        if ([obj.entity.name isEqualToString:@"CDMemory"] && !obj.objectID.isTemporaryID) {
            [deletedIDs addObject:obj.objectID];
        }
    }
    if (deletedIDs.count > 0) {
        [self removeEntriesForMemoryIDs:deletedIDs];
    }

    // 2. Inserted / updated CDMemory rows: capture lightweight values after
    //    the calling method finishes (so archive_store's storeVectorData: lands
    //    before we check whether an embedding is missing).
    NSMutableArray<NSManagedObjectID *> *touchedIDs = [NSMutableArray array];
    for (NSManagedObject *obj in info[NSInsertedObjectsKey]) {
        if ([obj.entity.name isEqualToString:@"CDMemory"] && !obj.objectID.isTemporaryID) {
            [touchedIDs addObject:obj.objectID];
        }
    }
    for (NSManagedObject *obj in info[NSUpdatedObjectsKey]) {
        if ([obj.entity.name isEqualToString:@"CDMemory"] && !obj.objectID.isTemporaryID) {
            [touchedIDs addObject:obj.objectID];
        }
    }
    if (touchedIDs.count == 0) return;

    uint64_t gen = atomic_load_explicit(&_storeGeneration, memory_order_relaxed);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gen != atomic_load_explicit(&self->_storeGeneration, memory_order_relaxed)) return;
        [self syncMemoryIDsIfChanged:touchedIDs];
    });
}

- (void)scheduleRemoteChangeSync {
    if (_remoteSyncScheduled) return;
    _remoteSyncScheduled = YES;
    uint64_t gen = atomic_load_explicit(&_storeGeneration, memory_order_relaxed);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self->_remoteSyncScheduled = NO;
        if (gen != atomic_load_explicit(&self->_storeGeneration, memory_order_relaxed)) return;
        [self reconcileAgainstStoreAndEnqueueChanges:YES];
    });
}

- (void)syncMemoryIDsIfChanged:(NSArray<NSManagedObjectID *> *)memoryIDs {
    NSPersistentContainer *container = self.attachedContainer ?: [ESCoreDataStack shared].persistentContainer;
    if (!container || memoryIDs.count == 0) return;

    NSManagedObjectContext *ctx = container.viewContext;
    [ctx performBlock:^{
        NSExpressionDescription *oidExpr = [[NSExpressionDescription alloc] init];
        oidExpr.name = @"oid";
        oidExpr.expression = [NSExpression expressionForEvaluatedObject];
        oidExpr.expressionResultType = NSObjectIDAttributeType;

        NSFetchRequest *req = [NSFetchRequest fetchRequestWithEntityName:@"CDMemory"];
        req.includesSubentities = NO;
        req.resultType = NSDictionaryResultType;
        req.predicate = [NSPredicate predicateWithFormat:@"SELF IN %@", memoryIDs];
        req.propertiesToFetch = @[oidExpr, @"uuid", @"title", @"summary", @"dateCreated", @"dateAccessed", @"accessCount"];

        NSArray<NSDictionary *> *rows = [ctx executeFetchRequest:req error:nil];
        if (rows.count == 0) return;

        for (NSDictionary *row in rows) {
            NSManagedObjectID *oid = row[@"oid"];
            NSString *summary = [row[@"summary"] isKindOfClass:NSString.class] ? row[@"summary"] : @"";
            NSString *title = [row[@"title"] isKindOfClass:NSString.class] ? row[@"title"] : @"";
            NSUUID *uuidObj = [row[@"uuid"] isKindOfClass:NSUUID.class] ? row[@"uuid"] : nil;
            NSString *uuidStr = uuidObj.UUIDString;
            if (!oid || uuidStr.length == 0) continue;

            if (summary.length == 0) {
                [self removeEntriesForMemoryIDs:@[oid]];
                continue;
            }

            NSData *newHash = [ESVectorStore contentHashForTitle:title summary:summary];
            __block NSData *existingHash = nil;
            __block ESVectorCacheEntry *existingEntry = nil;
            dispatch_sync(_isolationQueue, ^{
                existingHash = self.hashByMemoryID[oid];
                existingEntry = self.entriesByMemoryID[oid];
            });

            NSUInteger accessCount = [row[@"accessCount"] unsignedIntegerValue];
            NSTimeInterval lastTs = [row[@"dateAccessed"] isKindOfClass:NSDate.class]
                ? [(NSDate *)row[@"dateAccessed"] timeIntervalSinceReferenceDate] : 0.0;
            NSTimeInterval createTs = [row[@"dateCreated"] isKindOfClass:NSDate.class]
                ? [(NSDate *)row[@"dateCreated"] timeIntervalSinceReferenceDate] : 0.0;

            if (existingEntry && existingHash && [existingHash isEqualToData:newHash]) {
                // Metadata-only update (e.g. accessCount, tags, body without summary/title change).
                dispatch_barrier_async(_isolationQueue, ^{
                    ESVectorCacheEntry *e = self.entriesByMemoryID[oid];
                    if (e) {
                        e.accessCount = accessCount;
                        e.lastAccessedTimestamp = lastTs;
                    }
                });
                continue;
            }

            [self enqueueRowWithMemoryID:oid
                                    uuid:uuidStr
                                   title:title
                                 summary:summary
                             contentHash:newHash
                             accessCount:accessCount
                   lastAccessedTimestamp:lastTs
                       creationTimestamp:createTs];
        }
    }];
}

#pragma mark - Fault-Free Vector Lookup

- (nullable NSData *)cachedVectorForMemoryID:(NSManagedObjectID *)memoryID {
    if (!memoryID) return nil;
    __block NSData *data = nil;
    dispatch_sync(_isolationQueue, ^{
        data = self.entriesByMemoryID[memoryID].vectorData;
    });
    return data;
}

- (nullable NSData *)cachedVectorForMemoryUUID:(nullable NSString *)uuidString {
    if (uuidString.length == 0) return nil;
    __block NSData *data = nil;
    dispatch_sync(_isolationQueue, ^{
        NSManagedObjectID *oid = self.memoryIDByUUID[uuidString];
        if (oid) {
            data = self.entriesByMemoryID[oid].vectorData;
        }
    });
    return data;
}

#pragma mark - Decay Presets

+ (NSArray<NSString *> *)decayLevels {
    return @[@"day", @"week", @"month", @"none"];
}

+ (NSDictionary<NSString *, NSDictionary<NSString *, NSNumber *> *> *)decayPresets {
    static NSDictionary *presets;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        presets = @{
            @"day":   @{@"d": @0.855f, @"slope": @3.19f, @"shift": @(-10.0f), @"period": @1.0f},
            @"week":  @{@"d": @0.7f,   @"slope": @2.15f, @"shift": @(-9.0f),  @"period": @7.0f},
            @"month": @{@"d": @0.3f,   @"slope": @1.0f,  @"shift": @(3.0f),   @"period": @30.0f},
            @"none":  @{@"d": @0.0f,   @"slope": @0.0f,  @"shift": @(0.0f),   @"period": @0.0f}
        };
    });
    return presets;
}

+ (NSDictionary<NSString *, NSString *> *)decayLevelDescriptions {
    static NSDictionary *descs;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        descs = @{
            @"day":   @"day — today's session, full presence.",
            @"week":  @"week — the current sprint.",
            @"month": @"month — the full project arc.",
            @"none":  @"none — pure cosine, the full landscape."
        };
    });
    return descs;
}

+ (NSString *)defaultDecayLevel {
    return @"none";
}

#pragma mark - Embedder & Encoding

+ (id<ESSummaryEmbedder>)summaryEmbedder {
    return [ESVectorEngine shared].summaryEmbedder;
}

+ (NSData *)vectorDataFromString:(NSString *)flatText {
    return [self vectorDataFromString:flatText title:nil task:ESEmbeddingTaskDocument];
}

+ (NSData *)vectorDataFromString:(NSString *)flatText task:(ESEmbeddingTask)task {
    return [self vectorDataFromString:flatText title:nil task:task];
}

+ (NSData *)vectorDataFromString:(NSString *)flatText
                           title:(NSString *)title
                            task:(ESEmbeddingTask)task {
    if (flatText.length == 0) return nil;
    id<ESSummaryEmbedder> embedder = [self summaryEmbedder];
    if (!embedder) return nil;
    NSError *err = nil;
    NSData *vec = [embedder encodeString:flatText title:title task:task error:&err];
    if (!vec && err) {
        NSLog(@"ESVectorEngine: encode failed: %@", err.localizedDescription);
    }
    return vec;
}

#pragma mark - Cache Inspection

- (NSDictionary<NSManagedObjectID *, ESVectorCacheEntry *> *)cacheSnapshot {
    __block NSDictionary *snapshot;
    dispatch_sync(_isolationQueue, ^{
        snapshot = [self.entriesByMemoryID copy];
    });
    return snapshot ?: @{};
}

- (NSUInteger)cacheDimension {
    __block NSUInteger dim = 0;
    dispatch_sync(_isolationQueue, ^{
        dim = self.dimension;
    });
    return dim;
}

- (NSUInteger)activeVectorCount {
    __block NSUInteger count = 0;
    dispatch_sync(_isolationQueue, ^{
        count = self.entriesByMemoryID.count;
    });
    return count;
}

- (NSUInteger)entriesWithoutActiveVectorCountInContext:(NSManagedObjectContext *)ctx {
    if (!ctx) return 0;
    NSExpressionDescription *oidExpr = [[NSExpressionDescription alloc] init];
    oidExpr.name = @"oid";
    oidExpr.expression = [NSExpression expressionForEvaluatedObject];
    oidExpr.expressionResultType = NSObjectIDAttributeType;

    NSFetchRequest *req = [NSFetchRequest fetchRequestWithEntityName:@"CDMemory"];
    req.includesSubentities = NO;
    req.resultType = NSDictionaryResultType;
    req.predicate = [NSPredicate predicateWithFormat:@"summary != nil AND summary != %@", @""];
    req.propertiesToFetch = @[oidExpr];

    NSArray<NSDictionary *> *rows = [ctx executeFetchRequest:req error:nil] ?: @[];
    __block NSUInteger missing = 0;
    dispatch_sync(_isolationQueue, ^{
        for (NSDictionary *row in rows) {
            NSManagedObjectID *oid = row[@"oid"];
            if (!oid || !self.entriesByMemoryID[oid]) missing++;
        }
    });
    return missing;
}

#pragma mark - Cache Load / Reconcile / Warm-Seed

- (void)warmCache {
    [self reloadVectorCache];
}

- (void)reloadVectorCache {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self reloadVectorCache];
        });
        return;
    }

    [self ensureAttached];
    [self backfillMemoryLanguage];
    [self reconcileAgainstStoreAndEnqueueChanges:NO];
}

- (NSArray<NSDictionary *> *)fetchMemoryProjectionInContext:(NSManagedObjectContext *)ctx {
    NSExpressionDescription *oidExpr = [[NSExpressionDescription alloc] init];
    oidExpr.name = @"oid";
    oidExpr.expression = [NSExpression expressionForEvaluatedObject];
    oidExpr.expressionResultType = NSObjectIDAttributeType;

    NSFetchRequest *req = [NSFetchRequest fetchRequestWithEntityName:@"CDMemory"];
    req.includesSubentities = NO;
    req.resultType = NSDictionaryResultType;
    req.propertiesToFetch = @[oidExpr, @"uuid", @"title", @"summary", @"dateCreated", @"dateAccessed", @"accessCount"];
    return [ctx executeFetchRequest:req error:nil] ?: @[];
}

- (void)reconcileAgainstStoreAndEnqueueChanges:(BOOL)enqueueMissing {
    NSPersistentContainer *container = self.attachedContainer ?: [ESCoreDataStack shared].persistentContainer;
    ESVectorStore *store = self.vectorStore;
    id<ESSummaryEmbedder> active = self.summaryEmbedder;
    NSString *activeID = active.identifier;
    if (!container || !store || activeID.length == 0) return;

    NSManagedObjectContext *ctx = container.viewContext;
    NSArray<NSDictionary *> *memRows = [self fetchMemoryProjectionInContext:ctx];

    NSDictionary<NSString *, NSDictionary<NSString *, id> *> *cached = [store loadAllForEmbedderIdentifier:activeID];

    // One-time read-only warm seed from pre-existing local CDVector rows when
    // upgrading an existing install whose sidecar is empty. Never writes to Core Data.
    if (cached.count == 0 && memRows.count > 0) {
        NSFetchRequest *countReq = [NSFetchRequest fetchRequestWithEntityName:@"CDVector"];
        countReq.predicate = [NSPredicate predicateWithFormat:@"embedderIdentifier == %@", activeID];
        NSUInteger legacyCount = [ctx countForFetchRequest:countReq error:nil];
        if (legacyCount > 0 && legacyCount != NSNotFound) {
            NSMutableDictionary<NSManagedObjectID *, NSDictionary *> *memByOID =
                [NSMutableDictionary dictionaryWithCapacity:memRows.count];
            for (NSDictionary *r in memRows) {
                if (r[@"oid"]) memByOID[r[@"oid"]] = r;
            }

            NSFetchRequest *vecReq = [NSFetchRequest fetchRequestWithEntityName:@"CDVector"];
            vecReq.resultType = NSDictionaryResultType;
            vecReq.predicate = [NSPredicate predicateWithFormat:@"embedderIdentifier == %@", activeID];
            vecReq.propertiesToFetch = @[@"memory", @"data"];
            NSArray<NSDictionary *> *vecRows = [ctx executeFetchRequest:vecReq error:nil] ?: @[];

            NSMutableArray<NSDictionary *> *seedBatch = [NSMutableArray arrayWithCapacity:vecRows.count];
            for (NSDictionary *vr in vecRows) {
                NSManagedObjectID *memOID = vr[@"memory"];
                NSData *vecData = vr[@"data"];
                if (!memOID || !vecData || vecData.length == 0 || vecData.length % sizeof(float) != 0) continue;
                NSDictionary *mr = memByOID[memOID];
                if (!mr) continue;
                NSUUID *uuidObj = [mr[@"uuid"] isKindOfClass:NSUUID.class] ? mr[@"uuid"] : nil;
                NSString *summary = [mr[@"summary"] isKindOfClass:NSString.class] ? mr[@"summary"] : @"";
                NSString *title = [mr[@"title"] isKindOfClass:NSString.class] ? mr[@"title"] : @"";
                if (!uuidObj || summary.length == 0) continue;
                NSUInteger dim = vecData.length / sizeof(float);
                if (active.vectorDimension > 0 && dim != active.vectorDimension) continue;
                NSData *hash = [ESVectorStore contentHashForTitle:title summary:summary];
                [seedBatch addObject:@{
                    @"uuid": uuidObj.UUIDString,
                    @"embedderID": activeID,
                    @"contentHash": hash,
                    @"dim": @(dim),
                    @"vector": vecData
                }];
            }

            if (seedBatch.count > 0) {
                [store upsertBatch:seedBatch];
                cached = [store loadAllForEmbedderIdentifier:activeID];
                ESLog(@"ESVectorEngine: warm-seeded %lu vectors into local sidecar from legacy CDVector rows",
                      (unsigned long)seedBatch.count);
            }
        }
    }

    NSUInteger expectedDim = active.vectorDimension;
    NSMutableSet<NSString *> *liveUUIDs = [NSMutableSet setWithCapacity:memRows.count];
    NSMutableDictionary<NSManagedObjectID *, ESVectorCacheEntry *> *newEntries = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSManagedObjectID *, NSData *> *newHashes = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSManagedObjectID *, NSString *> *newUUIDByID = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSManagedObjectID *> *newIDByUUID = [NSMutableDictionary dictionary];
    NSMutableArray<NSDictionary *> *toEnqueue = enqueueMissing ? [NSMutableArray array] : nil;

    NSUInteger actualDim = expectedDim;
    for (NSDictionary *row in memRows) {
        NSManagedObjectID *oid = row[@"oid"];
        NSUUID *uuidObj = [row[@"uuid"] isKindOfClass:NSUUID.class] ? row[@"uuid"] : nil;
        NSString *uuidStr = uuidObj.UUIDString;
        if (!oid || uuidStr.length == 0) continue;
        [liveUUIDs addObject:uuidStr];

        NSString *title = [row[@"title"] isKindOfClass:NSString.class] ? row[@"title"] : @"";
        NSString *summary = [row[@"summary"] isKindOfClass:NSString.class] ? row[@"summary"] : @"";
        if (summary.length == 0) continue;

        NSData *hash = [ESVectorStore contentHashForTitle:title summary:summary];
        NSDictionary *hit = cached[uuidStr];
        NSData *cachedHash = hit[@"contentHash"];
        NSData *vecData = hit[@"vector"];
        NSUInteger dim = [hit[@"dim"] unsignedIntegerValue];

        if (hit && cachedHash && [cachedHash isEqualToData:hash] && vecData.length > 0 &&
            (actualDim == 0 || dim == actualDim)) {
            if (actualDim == 0) actualDim = dim;
            NSUInteger accessCount = [row[@"accessCount"] unsignedIntegerValue];
            NSTimeInterval lastTs = [row[@"dateAccessed"] isKindOfClass:NSDate.class]
                ? [(NSDate *)row[@"dateAccessed"] timeIntervalSinceReferenceDate] : 0.0;
            NSTimeInterval createTs = [row[@"dateCreated"] isKindOfClass:NSDate.class]
                ? [(NSDate *)row[@"dateCreated"] timeIntervalSinceReferenceDate] : 0.0;

            ESVectorCacheEntry *entry = [[ESVectorCacheEntry alloc] initWithVectorData:vecData
                                                                           accessCount:accessCount
                                                                 lastAccessedTimestamp:lastTs
                                                                     creationTimestamp:createTs];
            newEntries[oid] = entry;
            newHashes[oid] = hash;
            newUUIDByID[oid] = uuidStr;
            newIDByUUID[uuidStr] = oid;
        } else if (toEnqueue) {
            [toEnqueue addObject:row];
        }
    }

    [store deleteVectorsNotInUUIDSet:liveUUIDs];

    NSUInteger count = newEntries.count;
    dispatch_barrier_sync(_isolationQueue, ^{
        self.entriesByMemoryID = newEntries;
        self.hashByMemoryID = newHashes;
        self.uuidByMemoryID = newUUIDByID;
        self.memoryIDByUUID = newIDByUUID;
        self.dimension = actualDim;
    });

    if (toEnqueue.count > 0) {
        for (NSDictionary *row in toEnqueue) {
            NSUUID *uuidObj = row[@"uuid"];
            NSString *title = [row[@"title"] isKindOfClass:NSString.class] ? row[@"title"] : @"";
            NSString *summary = [row[@"summary"] isKindOfClass:NSString.class] ? row[@"summary"] : @"";
            NSData *hash = [ESVectorStore contentHashForTitle:title summary:summary];
            [self enqueueRowWithMemoryID:row[@"oid"]
                                    uuid:uuidObj.UUIDString
                                   title:title
                                 summary:summary
                             contentHash:hash
                             accessCount:[row[@"accessCount"] unsignedIntegerValue]
                   lastAccessedTimestamp:([row[@"dateAccessed"] isKindOfClass:NSDate.class] ? [(NSDate *)row[@"dateAccessed"] timeIntervalSinceReferenceDate] : 0.0)
                       creationTimestamp:([row[@"dateCreated"] isKindOfClass:NSDate.class] ? [(NSDate *)row[@"dateCreated"] timeIntervalSinceReferenceDate] : 0.0)];
        }
    }

    ESLog(@"ESVectorEngine: sidecar cache ready (%lu vectors, dim=%lu)",
          (unsigned long)count, (unsigned long)actualDim);

    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:ESVectorCacheReadyNotification
                                                          object:self
                                                        userInfo:@{ @"count": @(count) }];
    });
}

- (void)backfillMemoryLanguage {
    NSManagedObjectContext *ctx = (self.attachedContainer ?: [ESCoreDataStack shared].persistentContainer).viewContext;
    if (!ctx) return;

    NSFetchRequest *req = [CDMemory fetchRequest];
    req.includesSubentities = NO;
    req.predicate = [NSPredicate predicateWithFormat:@"language == nil"];

    NSError *fetchErr = nil;
    NSArray<CDMemory *> *unlabeled = [ctx executeFetchRequest:req error:&fetchErr];
    if (fetchErr || unlabeled.count == 0) return;

    NSString *def = self.summaryEmbedder.language ?: @"en";
    for (CDMemory *m in unlabeled) {
        m.language = def;
    }

    NSError *saveErr = nil;
    if (![ctx save:&saveErr]) {
        NSLog(@"ESVectorEngine: language backfill save failed: %@", saveErr);
    }
}

#pragma mark - Vector Queue & Direct Writes

- (NSUInteger)pendingVectorOperations {
    NSUInteger total = self.vectorQueue.operationCount;
    int fences = atomic_load_explicit(&_pendingFenceOps, memory_order_relaxed);
    if (fences < 0) fences = 0;
    NSUInteger queued = total > (NSUInteger)fences ? total - (NSUInteger)fences : 0;
    int reindexing = atomic_load_explicit(&_reindexOpsInFlight, memory_order_relaxed);
    if (reindexing < 0) reindexing = 0;
    return queued + (NSUInteger)reindexing;
}

- (void)cancelPendingVectors {
    [self.vectorQueue cancelAllOperations];
}

- (BOOL)waitForPendingVectorsWithTimeout:(NSTimeInterval)timeout {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (self.pendingVectorOperations > 0) {
        if ([NSDate.date compare:deadline] == NSOrderedDescending) {
            return NO;
        }
        if ([NSThread isMainThread]) {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                     beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        } else {
            [NSThread sleepForTimeInterval:0.01];
        }
    }
    if ([NSThread isMainThread]) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    return YES;
}

- (void)insertEntryInRAM:(ESVectorCacheEntry *)entry
                    hash:(NSData *)hash
                    uuid:(NSString *)uuidStr
                memoryID:(NSManagedObjectID *)memoryID
                     dim:(NSUInteger)dim {
    dispatch_barrier_sync(_isolationQueue, ^{
        if (self.dimension == 0) {
            self.dimension = dim;
        }
        self.entriesByMemoryID[memoryID] = entry;
        self.hashByMemoryID[memoryID] = hash;
        self.uuidByMemoryID[memoryID] = uuidStr;
        self.memoryIDByUUID[uuidStr] = memoryID;
    });
}

- (void)removeEntriesForMemoryIDs:(NSArray<NSManagedObjectID *> *)memoryIDs {
    if (memoryIDs.count == 0) return;
    NSMutableArray<NSString *> *uuids = [NSMutableArray array];
    dispatch_barrier_sync(_isolationQueue, ^{
        for (NSManagedObjectID *oid in memoryIDs) {
            NSString *uuid = self.uuidByMemoryID[oid];
            if (uuid) {
                [uuids addObject:uuid];
                [self.memoryIDByUUID removeObjectForKey:uuid];
                [self.uuidByMemoryID removeObjectForKey:oid];
            }
            [self.entriesByMemoryID removeObjectForKey:oid];
            [self.hashByMemoryID removeObjectForKey:oid];
        }
    });
    ESVectorStore *store = self.vectorStore;
    for (NSString *uuid in uuids) {
        [store deleteVectorForMemoryUUID:uuid];
    }
}

- (void)storeVectorData:(NSData *)vectorData forMemory:(CDMemory *)memory {
    if (!vectorData || vectorData.length == 0 || vectorData.length % sizeof(float) != 0 || !memory) return;
    NSString *activeID = self.summaryEmbedder.identifier;
    NSString *uuidStr = memory.uuid.UUIDString;
    if (activeID.length == 0 || uuidStr.length == 0) return;

    NSUInteger dim = vectorData.length / sizeof(float);
    NSData *hash = [ESVectorStore contentHashForTitle:memory.title summary:memory.summary];
    NSTimeInterval lastTs = memory.dateAccessed ? [memory.dateAccessed timeIntervalSinceReferenceDate] : 0.0;
    NSTimeInterval createTs = memory.dateCreated ? [memory.dateCreated timeIntervalSinceReferenceDate] : 0.0;

    [self.vectorStore upsertVector:vectorData
                               dim:dim
                       contentHash:hash
                embedderIdentifier:activeID
                     forMemoryUUID:uuidStr];

    ESVectorCacheEntry *entry = [[ESVectorCacheEntry alloc] initWithVectorData:vectorData
                                                                   accessCount:(NSUInteger)memory.accessCount
                                                         lastAccessedTimestamp:lastTs
                                                             creationTimestamp:createTs];
    [self insertEntryInRAM:entry hash:hash uuid:uuidStr memoryID:memory.objectID dim:dim];
}

- (void)enqueueVectorForMemory:(CDMemory *)memory {
    if (!memory) return;
    NSString *summary = memory.summary;
    NSString *title = memory.title ?: @"";
    NSString *uuidStr = memory.uuid.UUIDString;
    if (summary.length == 0) {
        if (!memory.objectID.isTemporaryID) {
            [self removeEntriesForMemoryIDs:@[memory.objectID]];
        }
        return;
    }
    if (uuidStr.length == 0) return;

    NSData *hash = [ESVectorStore contentHashForTitle:title summary:summary];
    NSUInteger accessCount = (NSUInteger)memory.accessCount;
    NSTimeInterval lastTs = memory.dateAccessed ? [memory.dateAccessed timeIntervalSinceReferenceDate] : 0.0;
    NSTimeInterval createTs = memory.dateCreated ? [memory.dateCreated timeIntervalSinceReferenceDate] : 0.0;

    [self enqueueRowWithMemoryID:memory.objectID
                            uuid:uuidStr
                           title:title
                         summary:summary
                     contentHash:hash
                     accessCount:accessCount
           lastAccessedTimestamp:lastTs
               creationTimestamp:createTs];
}

- (void)enqueueRowWithMemoryID:(NSManagedObjectID *)memoryID
                          uuid:(NSString *)uuidStr
                         title:(NSString *)title
                       summary:(NSString *)summary
                   contentHash:(NSData *)hash
                   accessCount:(NSUInteger)accessCount
         lastAccessedTimestamp:(NSTimeInterval)lastTs
             creationTimestamp:(NSTimeInterval)createTs {
    NSString *activeID = self.summaryEmbedder.identifier;
    ESVectorStore *capturedStore = self.vectorStore;
    if (!memoryID || uuidStr.length == 0 || summary.length == 0 || activeID.length == 0 || !capturedStore) return;

    uint64_t capturedGen = atomic_load_explicit(&_storeGeneration, memory_order_relaxed);
    __weak typeof(self) weakSelf = self;

    [self.vectorQueue addOperationWithBlock:^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (capturedGen != atomic_load_explicit(&self->_storeGeneration, memory_order_relaxed)) return;

        NSData *vectorData = [ESVectorEngine vectorDataFromString:summary title:title task:ESEmbeddingTaskDocument];
        if (!vectorData || vectorData.length == 0 || vectorData.length % sizeof(float) != 0) return;
        if (capturedGen != atomic_load_explicit(&self->_storeGeneration, memory_order_relaxed)) return;

        NSUInteger dim = vectorData.length / sizeof(float);
        [capturedStore upsertVector:vectorData
                                dim:dim
                        contentHash:hash
                 embedderIdentifier:activeID
                      forMemoryUUID:uuidStr];

        ESVectorCacheEntry *entry = [[ESVectorCacheEntry alloc] initWithVectorData:vectorData
                                                                       accessCount:accessCount
                                                             lastAccessedTimestamp:lastTs
                                                                 creationTimestamp:createTs];
        [self insertEntryInRAM:entry hash:hash uuid:uuidStr memoryID:memoryID dim:dim];
        ESLog(@"[VectorQueue] cached '%@' (%lu-dim)", title, (unsigned long)dim);
    }];
}

#pragma mark - Access Tracking Push

- (void)pushAccessStatsForMemory:(CDMemory *)memory {
    if (!memory) return;
    NSManagedObjectID *memoryID = memory.objectID;
    if (memoryID.isTemporaryID) return;

    NSUInteger newAccessCount = (NSUInteger)memory.accessCount;
    NSTimeInterval newTimestamp = memory.dateAccessed
        ? [memory.dateAccessed timeIntervalSinceReferenceDate] : 0.0;

    dispatch_barrier_async(_isolationQueue, ^{
        ESVectorCacheEntry *existing = self.entriesByMemoryID[memoryID];
        if (existing) {
            existing.accessCount = newAccessCount;
            existing.lastAccessedTimestamp = newTimestamp;
        }
    });
}

#pragma mark - Decay Scoring

- (float)weightedScore:(float)cosineSimilarity
              forEntry:(ESVectorCacheEntry *)entry
            decayLevel:(NSString *)decayLevel {
    NSDictionary *preset = [[self class] decayPresets][decayLevel];
    float d = [preset[@"d"] floatValue];
    if (d == 0.0f) return cosineSimilarity;

    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    float daysSinceAccess;
    if (entry.lastAccessedTimestamp == 0.0) {
        daysSinceAccess = (float)((now - entry.creationTimestamp) / 86400.0);
    } else {
        daysSinceAccess = (float)((now - entry.lastAccessedTimestamp) / 86400.0);
        if (daysSinceAccess < 0.0f) daysSinceAccess = 0.0f;
    }

    float slope = [preset[@"slope"] floatValue];
    float shift = [preset[@"shift"] floatValue];
    float recencyFactor = [self sigmoidRecency:daysSinceAccess rate:d slope:slope shift:shift];
    return cosineSimilarity * recencyFactor;
}

- (float)sigmoidRecency:(float)t rate:(float)d slope:(float)slope shift:(float)shift {
    static const float kFloor = 0.20f;
    float mid = fmaxf(0.0f, 10.0f / fmaxf(d, 0.001f) + shift);
    float k = d * slope;
    float s = 1.0f / (1.0f + expf(k * (t - mid)));
    return kFloor + (1.0f - kFloor) * s;
}

#pragma mark - Search

- (NSArray<ESVectorSearchResult *> *)topK:(NSUInteger)k forQuery:(NSData *)queryVectorData {
    return [self topK:k forQuery:queryVectorData decayLevel:nil allowedMemoryIDs:nil];
}

- (NSArray<ESVectorSearchResult *> *)topK:(NSUInteger)k
                                 forQuery:(NSData *)queryVectorData
                               decayLevel:(nullable NSString *)decayLevel
                         allowedMemoryIDs:(nullable NSSet<NSManagedObjectID *> *)allowed {
    if (!queryVectorData || queryVectorData.length == 0 || queryVectorData.length % sizeof(float) != 0) return @[];

    NSString *effectiveDecay = decayLevel ?: [[self class] defaultDecayLevel];
    NSUInteger queryDim = queryVectorData.length / sizeof(float);

    __block NSUInteger cacheDim = 0;
    __block NSDictionary<NSManagedObjectID *, ESVectorCacheEntry *> *snapshot = nil;
    dispatch_sync(_isolationQueue, ^{
        cacheDim = self.dimension;
        snapshot = [self.entriesByMemoryID copy];
    });

    if (snapshot.count == 0) return @[];
    if (cacheDim != 0 && queryDim != cacheDim) {
        NSLog(@"ESVectorEngine: dimension mismatch (query %lu vs cache %lu)",
              (unsigned long)queryDim, (unsigned long)cacheDim);
        return @[];
    }

    const float *queryVec = (const float *)queryVectorData.bytes;
    ESTopKScores *tracker = [[ESTopKScores alloc] initWithCapacity:k];

    void (^scoreEntry)(NSManagedObjectID *, ESVectorCacheEntry *) = ^(NSManagedObjectID *objID, ESVectorCacheEntry *entry) {
        NSData *blob = entry.vectorData;
        if (blob.length / sizeof(float) != queryDim) return;
        float cosine = 0.0f;
        vDSP_dotpr(queryVec, 1, (const float *)blob.bytes, 1, &cosine, queryDim);
        float score = [self weightedScore:cosine forEntry:entry decayLevel:effectiveDecay];
        [tracker addScore:score cosine:cosine forObjectID:objID];
    };

    if (allowed) {
        for (NSManagedObjectID *objID in allowed) {
            ESVectorCacheEntry *entry = snapshot[objID];
            if (entry) scoreEntry(objID, entry);
        }
    } else {
        [snapshot enumerateKeysAndObjectsUsingBlock:^(NSManagedObjectID *objID, ESVectorCacheEntry *entry, BOOL *stop) {
            scoreEntry(objID, entry);
        }];
    }

    NSArray<NSDictionary *> *topEntries = [tracker topEntries];
    if (topEntries.count == 0) return @[];

    NSMutableArray<NSManagedObjectID *> *topIDs = [NSMutableArray arrayWithCapacity:topEntries.count];
    for (NSDictionary *dict in topEntries) {
        [topIDs addObject:dict[@"objectID"]];
    }

    NSManagedObjectContext *context = (self.attachedContainer ?: [ESCoreDataStack shared].persistentContainer).viewContext;
    NSFetchRequest *fetchRequest = [CDMemory fetchRequest];
    fetchRequest.predicate = [NSPredicate predicateWithFormat:@"SELF IN %@", topIDs];
    fetchRequest.includesSubentities = NO;

    NSError *error = nil;
    NSArray<CDMemory *> *topMemories = [context executeFetchRequest:fetchRequest error:&error];
    if (error) {
        NSLog(@"ESVectorEngine: hydration fetch failed: %@", error);
        return @[];
    }

    NSMutableDictionary<NSManagedObjectID *, CDMemory *> *memoryMap =
        [NSMutableDictionary dictionaryWithCapacity:topMemories.count];
    for (CDMemory *m in topMemories) {
        memoryMap[m.objectID] = m;
    }

    NSMutableArray<ESVectorSearchResult *> *finalResults = [NSMutableArray arrayWithCapacity:topEntries.count];
    for (NSDictionary *entry in topEntries) {
        CDMemory *mem = memoryMap[entry[@"objectID"]];
        if (!mem) continue;
        ESVectorSearchResult *result = [ESVectorSearchResult new];
        result.memory = mem;
        result.rawScore = [entry[@"score"] floatValue];
        result.cosine = [entry[@"cosine"] floatValue];
        result.score = result.cosine;
        [finalResults addObject:result];
    }
    return finalResults;
}

- (NSArray<NSDictionary *> *)topKSimilarToVector:(NSData *)vector
                                           limit:(NSInteger)limit
                               excludingMemoryID:(nullable NSManagedObjectID *)excludedMemoryID {
    return [self topKSimilarToVector:vector limit:limit excludingMemoryID:excludedMemoryID allowedMemoryIDs:nil];
}

- (NSArray<NSDictionary *> *)topKSimilarToVector:(NSData *)vector
                                           limit:(NSInteger)limit
                               excludingMemoryID:(nullable NSManagedObjectID *)excludedMemoryID
                                allowedMemoryIDs:(nullable NSSet<NSManagedObjectID *> *)allowed {
    if (!vector || vector.length == 0 || vector.length % sizeof(float) != 0) return @[];

    NSUInteger queryDim = vector.length / sizeof(float);
    __block NSUInteger cacheDim = 0;
    __block NSDictionary<NSManagedObjectID *, ESVectorCacheEntry *> *snapshot = nil;
    dispatch_sync(_isolationQueue, ^{
        cacheDim = self.dimension;
        snapshot = [self.entriesByMemoryID copy];
    });

    if (snapshot.count == 0) return @[];
    if (cacheDim != 0 && queryDim != cacheDim) return @[];

    const float *queryVec = (const float *)vector.bytes;
    ESTopKScores *tracker = [[ESTopKScores alloc] initWithCapacity:(NSUInteger)(MAX(0, limit) + 1)];

    NSString *defaultDecay = [ESVectorEngine defaultDecayLevel];
    [snapshot enumerateKeysAndObjectsUsingBlock:^(NSManagedObjectID *objID, ESVectorCacheEntry *entry, BOOL *stop) {
        if (allowed && ![allowed containsObject:objID]) return;
        if (excludedMemoryID && [objID isEqual:excludedMemoryID]) return;
        NSData *blob = entry.vectorData;
        if (blob.length / sizeof(float) != queryDim) return;
        float cosine = 0.0f;
        vDSP_dotpr(queryVec, 1, (const float *)blob.bytes, 1, &cosine, queryDim);
        float score = [self weightedScore:cosine forEntry:entry decayLevel:defaultDecay];
        [tracker addScore:score cosine:cosine forObjectID:objID];
    }];

    NSArray<NSDictionary *> *topEntries = [tracker topEntries];
    if (topEntries.count == 0) return @[];

    NSMutableArray<NSManagedObjectID *> *topIDs = [NSMutableArray arrayWithCapacity:topEntries.count];
    for (NSDictionary *dict in topEntries) {
        [topIDs addObject:dict[@"objectID"]];
    }

    NSManagedObjectContext *context = (self.attachedContainer ?: [ESCoreDataStack shared].persistentContainer).viewContext;
    NSFetchRequest *fetchRequest = [CDMemory fetchRequest];
    fetchRequest.predicate = [NSPredicate predicateWithFormat:@"SELF IN %@", topIDs];
    fetchRequest.includesSubentities = NO;

    NSError *error = nil;
    NSArray<CDMemory *> *topMemories = [context executeFetchRequest:fetchRequest error:&error];
    if (error) return @[];

    NSMutableDictionary<NSManagedObjectID *, CDMemory *> *memoryMap =
        [NSMutableDictionary dictionaryWithCapacity:topMemories.count];
    for (CDMemory *m in topMemories) {
        memoryMap[m.objectID] = m;
    }

    NSMutableArray<NSDictionary *> *results = [NSMutableArray array];
    for (NSDictionary *entry in topEntries) {
        if ((NSInteger)results.count >= limit) break;
        CDMemory *m = memoryMap[entry[@"objectID"]];
        if (!m) continue;
        float raw = [entry[@"score"] floatValue];
        NSMutableDictionary *row = [@{
            @"title": m.title ?: @"Untitled",
            @"score": @(raw),
            @"rawScore": @(raw)
        } mutableCopy];
        if (m.dateCreated)  row[@"dateCreated"]  = m.dateCreated;
        if (m.dateModified) row[@"dateModified"] = m.dateModified;
        [results addObject:row];
    }
    return results;
}

- (NSArray<ESVectorSearchResult *> *)searchWithQuery:(NSString *)query limit:(NSUInteger)k {
    return [self searchWithQuery:query limit:k decayLevel:nil allowedMemoryIDs:nil];
}

- (NSArray<ESVectorSearchResult *> *)searchWithQuery:(NSString *)query
                                               limit:(NSUInteger)k
                                          decayLevel:(nullable NSString *)decayLevel {
    return [self searchWithQuery:query limit:k decayLevel:decayLevel allowedMemoryIDs:nil];
}

- (NSArray<ESVectorSearchResult *> *)searchWithQuery:(NSString *)query
                                               limit:(NSUInteger)k
                                          decayLevel:(nullable NSString *)decayLevel
                                    allowedMemoryIDs:(nullable NSSet<NSManagedObjectID *> *)allowed {
    NSData *queryVector = [ESVectorEngine vectorDataFromString:query task:ESEmbeddingTaskQuery];
    if (!queryVector) return @[];
    return [self topK:k forQuery:queryVector decayLevel:decayLevel allowedMemoryIDs:allowed];
}

- (NSArray<ESVectorSearchResult *> *)similarToMemory:(CDMemory *)memory limit:(NSUInteger)k {
    NSData *vec = memory.summaryVector;
    if (!vec) return @[];
    return [self topK:k forQuery:vec];
}

- (NSArray<ESVectorSearchResult *> *)similarToMemory:(CDMemory *)memory
                                               limit:(NSUInteger)k
                                    allowedMemoryIDs:(nullable NSSet<NSManagedObjectID *> *)allowed {
    NSData *vec = memory.summaryVector;
    if (!vec) return @[];
    return [self topK:k forQuery:vec decayLevel:nil allowedMemoryIDs:allowed];
}

- (NSArray<ESVectorSearchResult *> *)cosineSimilarToMemory:(CDMemory *)memory limit:(NSUInteger)k {
    NSData *vec = memory.summaryVector;
    if (!vec) return @[];
    return [self cosineTopK:k forQuery:vec excludingMemoryID:memory.objectID];
}

- (NSArray<ESVectorSearchResult *> *)cosineTopK:(NSUInteger)k
                                       forQuery:(NSData *)queryVectorData
                              excludingMemoryID:(NSManagedObjectID *)excludeID {
    if (!queryVectorData || queryVectorData.length == 0) return @[];
    NSUInteger queryDim = queryVectorData.length / sizeof(float);

    __block NSDictionary<NSManagedObjectID *, ESVectorCacheEntry *> *snapshot = nil;
    dispatch_sync(_isolationQueue, ^{
        snapshot = [self.entriesByMemoryID copy];
    });
    if (snapshot.count == 0) return @[];

    const float *queryVec = (const float *)queryVectorData.bytes;
    ESTopKScores *tracker = [[ESTopKScores alloc] initWithCapacity:k];

    [snapshot enumerateKeysAndObjectsUsingBlock:^(NSManagedObjectID *objID, ESVectorCacheEntry *entry, BOOL *stop) {
        if ([objID isEqual:excludeID]) return;
        NSData *blob = entry.vectorData;
        if (blob.length / sizeof(float) != queryDim) return;
        float score = 0.0f;
        vDSP_dotpr(queryVec, 1, (const float *)blob.bytes, 1, &score, queryDim);
        [tracker addScore:score forObjectID:objID];
    }];

    NSArray<NSDictionary *> *topEntries = [tracker topEntries];
    if (topEntries.count == 0) return @[];

    NSMutableArray<NSManagedObjectID *> *topIDs = [NSMutableArray arrayWithCapacity:topEntries.count];
    for (NSDictionary *dict in topEntries) {
        [topIDs addObject:dict[@"objectID"]];
    }

    NSManagedObjectContext *context = (self.attachedContainer ?: [ESCoreDataStack shared].persistentContainer).viewContext;
    NSFetchRequest *fetchRequest = [CDMemory fetchRequest];
    fetchRequest.predicate = [NSPredicate predicateWithFormat:@"SELF IN %@", topIDs];
    fetchRequest.includesSubentities = NO;

    NSArray<CDMemory *> *topMemories = [context executeFetchRequest:fetchRequest error:nil] ?: @[];
    NSMutableDictionary<NSManagedObjectID *, CDMemory *> *memoryMap =
        [NSMutableDictionary dictionaryWithCapacity:topMemories.count];
    for (CDMemory *m in topMemories) {
        memoryMap[m.objectID] = m;
    }

    NSMutableArray<ESVectorSearchResult *> *results = [NSMutableArray arrayWithCapacity:topEntries.count];
    for (NSDictionary *entry in topEntries) {
        CDMemory *mem = memoryMap[entry[@"objectID"]];
        if (!mem) continue;
        ESVectorSearchResult *result = [ESVectorSearchResult new];
        result.memory = mem;
        result.cosine = [entry[@"score"] floatValue];
        result.score = result.cosine;
        [results addObject:result];
    }
    return results;
}

#pragma mark - Visualization & Statistics

- (NSArray<NSDictionary *> *)curveDataPointsForDecayLevel:(NSString *)decayLevel {
    __block NSDictionary *snapshot;
    dispatch_sync(_isolationQueue, ^{
        snapshot = [self.entriesByMemoryID copy];
    });
    if (snapshot.count == 0) return @[];

    NSDictionary *preset = [[self class] decayPresets][decayLevel ?: [[self class] defaultDecayLevel]];
    float d = [preset[@"d"] floatValue];
    float slope = [preset[@"slope"] floatValue];
    float shift = [preset[@"shift"] floatValue];
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];

    int64_t maxAccess = 1;
    for (ESVectorCacheEntry *entry in snapshot.allValues) {
        if ((int64_t)entry.accessCount > maxAccess) maxAccess = (int64_t)entry.accessCount;
    }

    NSMutableArray *points = [NSMutableArray arrayWithCapacity:snapshot.count];
    for (ESVectorCacheEntry *entry in snapshot.allValues) {
        float daysSinceAccess;
        if (entry.lastAccessedTimestamp == 0.0) {
            daysSinceAccess = (float)((now - entry.creationTimestamp) / 86400.0);
        } else {
            daysSinceAccess = (float)((now - entry.lastAccessedTimestamp) / 86400.0);
            if (daysSinceAccess < 0.0f) daysSinceAccess = 0.0f;
        }
        float recency = (d == 0.0f) ? 1.0f : [self sigmoidRecency:daysSinceAccess rate:d slope:slope shift:shift];
        float heat = (float)entry.accessCount / (float)maxAccess;
        [points addObject:@{ @"age": @(daysSinceAccess), @"score": @(recency), @"heat": @(heat) }];
    }
    return points;
}

- (NSDictionary *)cacheStatistics {
    __block NSUInteger count = 0;
    __block NSUInteger dim = 0;
    dispatch_sync(_isolationQueue, ^{
        count = self.entriesByMemoryID.count;
        dim = self.dimension;
    });
    double memoryMB = (count > 0 && dim > 0) ? (double)(count * dim * sizeof(float)) / (1024.0 * 1024.0) : 0.0;
    return @{
        @"vectorCount": @(count),
        @"dimension": @(dim),
        @"memoryMB": @(memoryMB),
        @"status": count > 0 ? @"ready" : @"empty"
    };
}

#pragma mark - Bulk Reindex & Backfill

- (void)recomputeAllVectorsWithCompletion:(void(^)(BOOL success, NSUInteger count, NSError * _Nullable error))completion {
    atomic_fetch_add_explicit(&_reindexOpsInFlight, 1, memory_order_relaxed);
    [self cancelPendingVectors];

    NSString *activeID = self.summaryEmbedder.identifier;
    ESVectorStore *capturedStore = self.vectorStore;
    uint64_t capturedGen = atomic_load_explicit(&_storeGeneration, memory_order_relaxed);
    NSPersistentContainer *container = self.attachedContainer ?: [ESCoreDataStack shared].persistentContainer;

    if (!container || !capturedStore || activeID.length == 0) {
        atomic_fetch_sub_explicit(&_reindexOpsInFlight, 1, memory_order_relaxed);
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(NO, 0, nil); });
        }
        return;
    }

    [capturedStore deleteAllForEmbedderIdentifier:activeID];
    dispatch_barrier_sync(_isolationQueue, ^{
        [self.entriesByMemoryID removeAllObjects];
        [self.hashByMemoryID removeAllObjects];
        [self.uuidByMemoryID removeAllObjects];
        [self.memoryIDByUUID removeAllObjects];
    });

    NSArray<NSDictionary *> *memRows = [self fetchMemoryProjectionInContext:container.viewContext];

    __weak typeof(self) weakSelf = self;
    [self.vectorQueue addOperationWithBlock:^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;

        NSMutableArray<NSDictionary *> *batch = [NSMutableArray array];
        NSMutableDictionary<NSManagedObjectID *, ESVectorCacheEntry *> *newEntries = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSManagedObjectID *, NSData *> *newHashes = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSManagedObjectID *, NSString *> *newUUIDByID = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, NSManagedObjectID *> *newIDByUUID = [NSMutableDictionary dictionary];
        NSUInteger dim = 0;

        for (NSDictionary *row in memRows) {
            if (capturedGen != atomic_load_explicit(&self->_storeGeneration, memory_order_relaxed)) break;
            NSString *summary = [row[@"summary"] isKindOfClass:NSString.class] ? row[@"summary"] : @"";
            NSString *title = [row[@"title"] isKindOfClass:NSString.class] ? row[@"title"] : @"";
            NSUUID *uuidObj = [row[@"uuid"] isKindOfClass:NSUUID.class] ? row[@"uuid"] : nil;
            NSManagedObjectID *oid = row[@"oid"];
            if (summary.length == 0 || !uuidObj || !oid) continue;

            NSData *vecData = [ESVectorEngine vectorDataFromString:summary title:title task:ESEmbeddingTaskDocument];
            if (!vecData || vecData.length == 0 || vecData.length % sizeof(float) != 0) continue;

            NSUInteger vdim = vecData.length / sizeof(float);
            if (dim == 0) dim = vdim;
            NSData *hash = [ESVectorStore contentHashForTitle:title summary:summary];
            NSString *uuidStr = uuidObj.UUIDString;

            [batch addObject:@{
                @"uuid": uuidStr,
                @"embedderID": activeID,
                @"contentHash": hash,
                @"dim": @(vdim),
                @"vector": vecData
            }];

            ESVectorCacheEntry *entry = [[ESVectorCacheEntry alloc] initWithVectorData:vecData
                                                                           accessCount:[row[@"accessCount"] unsignedIntegerValue]
                                                                 lastAccessedTimestamp:([row[@"dateAccessed"] isKindOfClass:NSDate.class] ? [(NSDate *)row[@"dateAccessed"] timeIntervalSinceReferenceDate] : 0.0)
                                                                     creationTimestamp:([row[@"dateCreated"] isKindOfClass:NSDate.class] ? [(NSDate *)row[@"dateCreated"] timeIntervalSinceReferenceDate] : 0.0)];
            newEntries[oid] = entry;
            newHashes[oid] = hash;
            newUUIDByID[oid] = uuidStr;
            newIDByUUID[uuidStr] = oid;
        }

        BOOL sameStore = (capturedGen == atomic_load_explicit(&self->_storeGeneration, memory_order_relaxed));
        if (sameStore && batch.count > 0) {
            [capturedStore upsertBatch:batch];
            dispatch_barrier_sync(self->_isolationQueue, ^{
                self.entriesByMemoryID = newEntries;
                self.hashByMemoryID = newHashes;
                self.uuidByMemoryID = newUUIDByID;
                self.memoryIDByUUID = newIDByUUID;
                self.dimension = dim;
            });
        }

        NSUInteger processed = batch.count;
        dispatch_async(dispatch_get_main_queue(), ^{
            atomic_fetch_sub_explicit(&self->_reindexOpsInFlight, 1, memory_order_relaxed);
            if (sameStore) {
                [NSNotificationCenter.defaultCenter postNotificationName:ESVectorCacheReadyNotification
                                                                  object:self
                                                                userInfo:@{ @"count": @(processed) }];
            }
            if (completion) {
                completion(sameStore, processed, nil);
            }
        });
    }];
}

- (void)backfillMissingVectorsWithCompletion:(void(^)(NSUInteger backfilledCount))completion {
    [self ensureAttached];
    NSPersistentContainer *container = self.attachedContainer ?: [ESCoreDataStack shared].persistentContainer;
    if (!container) {
        if (completion) completion(0);
        return;
    }

    NSArray<NSDictionary *> *rows = [self fetchMemoryProjectionInContext:container.viewContext];
    __block NSUInteger enqueued = 0;

    for (NSDictionary *row in rows) {
        NSString *summary = [row[@"summary"] isKindOfClass:NSString.class] ? row[@"summary"] : @"";
        NSString *title = [row[@"title"] isKindOfClass:NSString.class] ? row[@"title"] : @"";
        NSUUID *uuidObj = [row[@"uuid"] isKindOfClass:NSUUID.class] ? row[@"uuid"] : nil;
        NSManagedObjectID *oid = row[@"oid"];
        if (summary.length == 0 || !uuidObj || !oid) continue;

        NSData *hash = [ESVectorStore contentHashForTitle:title summary:summary];
        __block BOOL upToDate = NO;
        dispatch_sync(_isolationQueue, ^{
            NSData *existing = self.hashByMemoryID[oid];
            upToDate = (existing && [existing isEqualToData:hash] && self.entriesByMemoryID[oid] != nil);
        });
        if (upToDate) continue;

        [self enqueueRowWithMemoryID:oid
                                uuid:uuidObj.UUIDString
                               title:title
                             summary:summary
                         contentHash:hash
                         accessCount:[row[@"accessCount"] unsignedIntegerValue]
               lastAccessedTimestamp:([row[@"dateAccessed"] isKindOfClass:NSDate.class] ? [(NSDate *)row[@"dateAccessed"] timeIntervalSinceReferenceDate] : 0.0)
                   creationTimestamp:([row[@"dateCreated"] isKindOfClass:NSDate.class] ? [(NSDate *)row[@"dateCreated"] timeIntervalSinceReferenceDate] : 0.0)];
        enqueued++;
    }

    if (enqueued == 0) {
        if (completion) completion(0);
        return;
    }

    atomic_fetch_add_explicit(&_pendingFenceOps, 1, memory_order_relaxed);
    [self.vectorQueue addOperationWithBlock:^{
        atomic_fetch_sub_explicit(&self->_pendingFenceOps, 1, memory_order_relaxed);
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(enqueued);
            });
        }
    }];
}

#pragma mark - Maintenance

- (nullable NSString *)pendingEmbedderIdentifier {
    return self.pendingVectorOperations > 0 ? self.summaryEmbedder.identifier : nil;
}

- (NSDictionary *)staleVectorReport {
    return @{ @"count": @0, @"embedderIDs": @[] };
}

- (NSUInteger)eraseVectorsForActiveEmbedder {
    NSString *activeID = self.summaryEmbedder.identifier;
    if (activeID.length == 0) return 0;

    NSUInteger erased = [self.vectorStore deleteAllForEmbedderIdentifier:activeID];
    dispatch_barrier_sync(_isolationQueue, ^{
        [self.entriesByMemoryID removeAllObjects];
        [self.hashByMemoryID removeAllObjects];
        [self.uuidByMemoryID removeAllObjects];
        [self.memoryIDByUUID removeAllObjects];
    });

    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:ESVectorCacheReadyNotification
                                                          object:self
                                                        userInfo:@{ @"count": @0 }];
    });
    return erased;
}

- (NSDictionary *)cleanArchive {
    NSManagedObjectContext *ctx = (self.attachedContainer ?: [ESCoreDataStack shared].persistentContainer).viewContext;
    if (!ctx) {
        return @{
            @"staleVectorsRemoved": @0,
            @"staleEmbedderIDs": @[],
            @"emptyEntriesRemoved": @0,
            @"emptyEntryTitles": @[],
        };
    }

    // Delete empty non-locked CDMemory rows (never touches CDVector/CDEmbedder).
    NSFetchRequest *emptyReq = [NSFetchRequest fetchRequestWithEntityName:@"CDMemory"];
    emptyReq.includesSubentities = NO;
    emptyReq.predicate = [NSPredicate predicateWithFormat:
        @"(body == nil OR body == %@) AND (summary == nil OR summary == %@) AND (locked == NO OR locked == nil)",
        @"", @""];

    NSError *emptyErr = nil;
    NSArray<NSManagedObject *> *empties = [ctx executeFetchRequest:emptyReq error:&emptyErr] ?: @[];

    NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithCapacity:MIN(empties.count, 50u)];
    for (NSManagedObject *m in empties) {
        if (titles.count >= 50) break;
        NSString *t = [m valueForKey:@"title"];
        [titles addObject:(t.length > 0 ? t : @"(untitled)")];
    }
    NSUInteger emptyRemoved = empties.count;
    for (NSManagedObject *m in empties) [ctx deleteObject:m];

    NSError *saveErr = nil;
    if (emptyRemoved > 0 && ![ctx save:&saveErr]) {
        NSLog(@"ESVectorEngine: clean save failed: %@", saveErr);
    }

    // Prune orphaned UUIDs from local sidecar.
    NSArray<NSDictionary *> *liveRows = [self fetchMemoryProjectionInContext:ctx];
    NSMutableSet<NSString *> *liveUUIDs = [NSMutableSet setWithCapacity:liveRows.count];
    for (NSDictionary *row in liveRows) {
        NSUUID *uuidObj = [row[@"uuid"] isKindOfClass:NSUUID.class] ? row[@"uuid"] : nil;
        if (uuidObj) [liveUUIDs addObject:uuidObj.UUIDString];
    }
    NSUInteger sidecarOrphans = [self.vectorStore deleteVectorsNotInUUIDSet:liveUUIDs];

    return @{
        @"staleVectorsRemoved": @(sidecarOrphans),
        @"staleEmbedderIDs":    @[],
        @"emptyEntriesRemoved": @(emptyRemoved),
        @"emptyEntryTitles":    [titles copy],
    };
}

@end
