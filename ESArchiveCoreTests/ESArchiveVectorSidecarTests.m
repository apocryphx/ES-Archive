//
//  ESArchiveVectorSidecarTests.m
//  ESArchiveCoreTests
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//

#import <XCTest/XCTest.h>
@import ESArchiveCore;

@interface ESArchiveVectorSidecarTests : XCTestCase
@property (nonatomic, strong) NSURL *tempDir;
@end

@implementation ESArchiveVectorSidecarTests

- (void)setUp {
    [super setUp];
    self.tempDir = [NSURL fileURLWithPath:[NSTemporaryDirectory()
        stringByAppendingPathComponent:[NSString stringWithFormat:@"ESVectorSidecarTests-%@", NSUUID.UUID.UUIDString]]];
    [[NSFileManager defaultManager] createDirectoryAtURL:self.tempDir
                             withIntermediateDirectories:YES
                                              attributes:nil
                                                   error:nil];
}

- (void)tearDown {
    [[ESVectorEngine shared] waitForPendingVectorsWithTimeout:5.0];
    if (self.tempDir) {
        [[NSFileManager defaultManager] removeItemAtURL:self.tempDir error:nil];
    }
    [super tearDown];
}

- (NSUInteger)countEntity:(NSString *)entityName inContext:(NSManagedObjectContext *)ctx {
    __block NSUInteger count = 0;
    [ctx performBlockAndWait:^{
        NSFetchRequest *req = [NSFetchRequest fetchRequestWithEntityName:entityName];
        count = [ctx countForFetchRequest:req error:nil];
    }];
    return count;
}

- (void)pumpMainRunLoopUntil:(BOOL (^)(void))condition timeout:(NSTimeInterval)timeout {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!condition() && [NSDate.date compare:deadline] == NSOrderedAscending) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
}

- (void)testVectorsLiveInLocalSidecarWithZeroCoreDataVectorWrites {
    NSError *err = nil;
    ESArchiveConfiguration *cfg = [ESArchiveConfiguration inMemoryConfiguration];
    cfg.defaultAuthor = @"Isolde";
    ESArchive *archive = [ESArchive archiveWithConfiguration:cfg error:&err];
    XCTAssertNotNil(archive);

    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    NSManagedObjectContext *ctx = [ESCoreDataStack shared].viewContext;

    XCTAssertNotNil(([archive storeBody:@"Cryogenic Mirror\n\nSuperconducting optical mount design."
                                summary:@"Superconducting optical mount for cryogenic telescopes."
                                   type:@"reference"
                                   tags:nil
                                  scope:isolde
                                  error:&err]));
    XCTAssertNotNil(([archive storeBody:@"Herb Garden\n\nGrowing thyme and rosemary indoors."
                                summary:@"Indoor herb gardening tips for thyme and rosemary."
                                   type:@"note"
                                   tags:nil
                                  scope:isolde
                                  error:&err]));
    XCTAssertTrue([archive waitForPendingVectorsWithTimeout:15.0]);

    // Update + read + search + reindex + erase must NEVER write CDVector or CDEmbedder rows
    XCTAssertNotNil(([archive updateTitle:@"Cryogenic Mirror"
                                     body:@"Cryogenic Mirror\n\nUpdated mount design."
                                   append:NO
                                  summary:@"Updated superconducting cryogenic optical mount."
                                    scope:isolde
                                    error:&err]));
    XCTAssertTrue([archive waitForPendingVectorsWithTimeout:15.0]);

    NSDictionary *search = [archive searchWithQuery:@"cold superconducting telescope mount"
                                              limit:5
                                              focus:@"none"
                                               tags:nil
                                              scope:isolde
                                              error:&err];
    XCTAssertEqualObjects([search[@"results"] firstObject][@"title"], @"Cryogenic Mirror");

    XCTAssertEqual([self countEntity:@"CDVector" inContext:ctx], (NSUInteger)0);
    XCTAssertEqual([self countEntity:@"CDEmbedder" inContext:ctx], (NSUInteger)0);

    // Reindex clears and rebuilds the sidecar without touching Core Data
    XCTAssertNotNil(([archive executeOperationNamed:@"archive_maintenance"
                                          arguments:@{ @"action": @"reindexSummaries" }
                                              scope:isolde
                                              error:&err]));
    [self pumpMainRunLoopUntil:^BOOL {
        NSDictionary *s = [archive executeOperationNamed:@"archive_maintenance" arguments:@{} scope:isolde error:nil];
        return [s[@"archive"][@"pendingVectorOperations"] unsignedIntegerValue] == 0 &&
               [s[@"archive"][@"activeVectorCount"] unsignedIntegerValue] == 2;
    } timeout:15.0];

    XCTAssertEqual([self countEntity:@"CDVector" inContext:ctx], (NSUInteger)0);
    XCTAssertEqual([self countEntity:@"CDEmbedder" inContext:ctx], (NSUInteger)0);

    [archive executeOperationNamed:@"archive_erase" arguments:@{ @"title": @"Herb Garden" } scope:isolde error:&err];
    XCTAssertEqual([[ESVectorEngine shared] activeVectorCount], (NSUInteger)1);
    XCTAssertEqual([self countEntity:@"CDVector" inContext:ctx], (NSUInteger)0);
}

- (void)testSummaryVectorPropertyDoesNotFireCoreDataFault {
    NSError *err = nil;
    ESArchiveConfiguration *cfg = [ESArchiveConfiguration inMemoryConfiguration];
    cfg.defaultAuthor = @"Isolde";
    ESArchive *archive = [ESArchive archiveWithConfiguration:cfg error:&err];
    XCTAssertNotNil(archive);

    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    XCTAssertNotNil(([archive storeBody:@"Fault Test\n\nBody text that must stay unfaulted."
                                summary:@"Vector lookup must not fault the managed object."
                                   type:@"note"
                                   tags:nil
                                  scope:isolde
                                  error:&err]));
    XCTAssertTrue([archive waitForPendingVectorsWithTimeout:15.0]);

    NSManagedObjectContext *ctx = [ESCoreDataStack shared].viewContext;
    [ctx performBlockAndWait:^{
        NSFetchRequest *req = [CDMemory fetchRequest];
        req.predicate = [NSPredicate predicateWithFormat:@"title == %@", @"Fault Test"];
        CDMemory *mem = [ctx executeFetchRequest:req error:nil].firstObject;
        XCTAssertNotNil(mem);

        [ctx refreshObject:mem mergeChanges:NO];
        XCTAssertTrue(mem.isFault, @"Expected object to start as a Core Data fault");

        XCTAssertTrue(mem.hasSummaryVector);
        NSData *vec = mem.summaryVector;
        XCTAssertNotNil(vec);
        XCTAssertEqual(vec.length, (NSUInteger)(768 * sizeof(float)));
        XCTAssertTrue(mem.isFault, @"Reading summaryVector/hasSummaryVector must NOT fire a Core Data fault");
    }];
}

- (void)testSidecarFilePersistsAcrossRestartAndDeletesOrphans {
    NSURL *storeURL = [self.tempDir URLByAppendingPathComponent:@"Electric_Sheep.sqlite"];
    NSURL *sidecarURL = [self.tempDir URLByAppendingPathComponent:@"Electric_Sheep.vectors.sqlite"];
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    NSError *err = nil;

    ESArchiveConfiguration *cfg1 = [ESArchiveConfiguration defaultConfiguration];
    cfg1.storeMode = ESArchiveStoreModeLocalSQLite;
    cfg1.storeURL = storeURL;
    cfg1.defaultAuthor = @"Isolde";
    ESArchive *archive1 = [ESArchive archiveWithConfiguration:cfg1 error:&err];
    XCTAssertNotNil(archive1);

    XCTAssertNotNil(([archive1 storeBody:@"Kept Entry\n\nRadio astronomy receiver array."
                                 summary:@"Radio astronomy interferometer receiver array design."
                                    type:@"reference"
                                    tags:nil
                                   scope:isolde
                                   error:&err]));
    XCTAssertNotNil(([archive1 storeBody:@"Deleted Entry\n\nTemporary note."
                                 summary:@"Temporary note to be erased before restart."
                                    type:@"note"
                                    tags:nil
                                   scope:isolde
                                   error:&err]));
    XCTAssertTrue([archive1 waitForPendingVectorsWithTimeout:15.0]);
    XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:sidecarURL.path],
                  @"Expected local vector sidecar at %@", sidecarURL.path);

    // Erase one entry before reopening
    XCTAssertNotNil(([archive1 executeOperationNamed:@"archive_erase"
                                           arguments:@{ @"title": @"Deleted Entry" }
                                               scope:isolde
                                               error:&err]));
    [archive1 saveContext];
    archive1 = nil;

    // Reopen fresh archive at the same SQLite store
    ESArchiveConfiguration *cfg2 = [ESArchiveConfiguration defaultConfiguration];
    cfg2.storeMode = ESArchiveStoreModeLocalSQLite;
    cfg2.storeURL = storeURL;
    cfg2.defaultAuthor = @"Isolde";
    ESArchive *archive2 = [ESArchive archiveWithConfiguration:cfg2 error:&err];
    XCTAssertNotNil(archive2);

    XCTAssertEqual([[ESVectorEngine shared] activeVectorCount], (NSUInteger)1);
    NSDictionary *search = [archive2 searchWithQuery:@"radio interferometer antenna"
                                               limit:5
                                               focus:@"none"
                                                tags:nil
                                               scope:isolde
                                               error:&err];
    XCTAssertEqualObjects([search[@"results"] firstObject][@"title"], @"Kept Entry");
}

- (void)testWarmSeedsFromLegacyCDVectorRowsWithoutMutatingCoreData {
    NSError *err = nil;
    ESArchiveConfiguration *cfg = [ESArchiveConfiguration inMemoryConfiguration];
    cfg.defaultAuthor = @"Isolde";
    ESArchive *archive = [ESArchive archiveWithConfiguration:cfg error:&err];
    XCTAssertNotNil(archive);

    NSManagedObjectContext *ctx = [ESCoreDataStack shared].viewContext;
    NSString *activeID = [ESVectorEngine summaryEmbedder].identifier;
    XCTAssertNotNil(activeID);

    NSData *legacyVec = [ESVectorEngine vectorDataFromString:@"Warm seeded legacy vector summary."
                                                       title:@"Legacy Seed"
                                                        task:ESEmbeddingTaskDocument];
    XCTAssertNotNil(legacyVec);

    // Insert a CDMemory + legacy CDVector directly (bypassing sidecar).
    [ctx performBlockAndWait:^{
        CDMemory *mem = [NSEntityDescription insertNewObjectForEntityForName:@"CDMemory" inManagedObjectContext:ctx];
        mem.uuid = [NSUUID UUID];
        mem.title = @"Legacy Seed";
        mem.body = @"Legacy Seed\n\nBody.";
        mem.summary = @"Warm seeded legacy vector summary.";
        mem.author = @"Isolde";
        mem.type = @"note";
        mem.dateCreated = [NSDate date];
        mem.dateModified = [NSDate date];

        CDVector *vec = [NSEntityDescription insertNewObjectForEntityForName:@"CDVector" inManagedObjectContext:ctx];
        vec.embedderIdentifier = activeID;
        vec.data = legacyVec;
        vec.dateCreated = [NSDate date];
        vec.memory = mem;

        XCTAssertTrue([ctx save:nil]);
    }];

    // Re-attach fresh empty sidecar for the same Core Data store -> triggers one-time warm seed
    [[ESVectorEngine shared] eraseVectorsForActiveEmbedder];
    [[ESVectorEngine shared] reloadVectorCache];

    XCTAssertEqual([[ESVectorEngine shared] activeVectorCount], (NSUInteger)1);
    XCTAssertEqual([self countEntity:@"CDVector" inContext:ctx], (NSUInteger)1,
                   @"Warm seeding must never mutate or delete legacy CDVector rows in Core Data");

    [ctx performBlockAndWait:^{
        NSFetchRequest *req = [CDMemory fetchRequest];
        req.predicate = [NSPredicate predicateWithFormat:@"title == %@", @"Legacy Seed"];
        CDMemory *mem = [ctx executeFetchRequest:req error:nil].firstObject;
        XCTAssertTrue(mem.hasSummaryVector);
    }];
}

- (void)testEngineAttachedToCoordinatorLookup {
    NSError *err = nil;
    ESArchiveConfiguration *cfg = [ESArchiveConfiguration inMemoryConfiguration];
    cfg.defaultAuthor = @"Isolde";
    ESArchive *archive = [ESArchive archiveWithConfiguration:cfg error:&err];
    XCTAssertNotNil(archive);

    NSPersistentStoreCoordinator *psc = [ESCoreDataStack shared].persistentContainer.persistentStoreCoordinator;
    XCTAssertEqual([ESVectorEngine engineForCoordinator:psc], [ESVectorEngine shared]);
}

@end
