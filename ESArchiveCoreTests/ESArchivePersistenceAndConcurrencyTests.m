//
//  ESArchivePersistenceAndConcurrencyTests.m
//  ESArchiveCoreTests
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//

#import <XCTest/XCTest.h>
@import ESArchiveCore;

@interface ESArchivePersistenceAndConcurrencyTests : XCTestCase
@property (nonatomic, strong) NSURL *tempDir;
@end

@implementation ESArchivePersistenceAndConcurrencyTests

- (void)setUp {
    [super setUp];
    self.tempDir = [NSURL fileURLWithPath:[NSTemporaryDirectory()
        stringByAppendingPathComponent:[NSString stringWithFormat:@"ESArchiveCoreTests-%@", NSUUID.UUID.UUIDString]]];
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

- (void)testLocalSQLiteRestartRoundTripPreservesDataAndSemanticSearch {
    NSURL *storeURL = [self.tempDir URLByAppendingPathComponent:@"Electric_Sheep.sqlite"];
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    NSError *err = nil;

    ESArchiveConfiguration *cfg1 = [ESArchiveConfiguration defaultConfiguration];
    cfg1.storeMode = ESArchiveStoreModeLocalSQLite;
    cfg1.storeURL = storeURL;
    cfg1.defaultAuthor = @"Isolde";

    ESArchive *archive1 = [ESArchive archiveWithConfiguration:cfg1 error:&err];
    XCTAssertNotNil(archive1, @"Failed to open LocalSQLite store: %@", err);

    XCTAssertNotNil(([archive1 storeBody:@"Quantum Optics\n\nInterferometry and squeezed light states."
                                summary:@"Quantum optics interferometry and squeezed light."
                                   type:@"reference"
                                   tags:@[@{ @"name": @"physics", @"kind": @"topic" }]
                                  scope:isolde
                                  error:&err]));
    XCTAssertNotNil([archive1 storeBody:@"Botanical Sketchbook\n\nDrawing fern fronds with charcoal."
                                summary:@"Botanical drawing guide for fern fronds."
                                   type:@"note"
                                   tags:nil
                                  scope:isolde
                                  error:&err]);
    XCTAssertNotNil(([archive1 executeOperationNamed:@"archive_link"
                                          arguments:@{
                                              @"sourceTitle": @"Quantum Optics",
                                              @"targetTitle": @"Botanical Sketchbook",
                                              @"edge": @"contrasts"
                                          }
                                              scope:isolde
                                              error:&err]));

    XCTAssertTrue([archive1 waitForPendingVectorsWithTimeout:15.0]);
    [archive1 saveContext];
    archive1 = nil;

    // Reopen a brand new ESArchive instance at the exact same SQLite file
    ESArchiveConfiguration *cfg2 = [ESArchiveConfiguration defaultConfiguration];
    cfg2.storeMode = ESArchiveStoreModeLocalSQLite;
    cfg2.storeURL = storeURL;
    cfg2.defaultAuthor = @"Isolde";

    ESArchive *archive2 = [ESArchive archiveWithConfiguration:cfg2 error:&err];
    XCTAssertNotNil(archive2, @"Failed to reopen LocalSQLite store: %@", err);

    NSDictionary *rd = [archive2 readTitle:@"Quantum Optics" author:nil index:nil scope:isolde error:&err];
    XCTAssertEqualObjects(rd[@"title"], @"Quantum Optics");
    XCTAssertEqual([rd[@"connections"] count], (NSUInteger)1);
    XCTAssertTrue([[rd[@"tags"] valueForKey:@"name"] containsObject:@"physics"]);

    NSDictionary *search = [archive2 searchWithQuery:@"photon squeezing interferometer"
                                               limit:5
                                               focus:@"none"
                                                tags:nil
                                               scope:isolde
                                               error:&err];
    XCTAssertNil(err);
    XCTAssertEqualObjects([search[@"results"] firstObject][@"title"], @"Quantum Optics");
}

- (void)testDefaultAuthorOverrideAndClearFallback {
    NSError *err = nil;
    ESArchiveConfiguration *cfg1 = [ESArchiveConfiguration inMemoryConfiguration];
    cfg1.defaultAuthor = @"CustomPersona";
    XCTAssertNotNil([ESArchive archiveWithConfiguration:cfg1 error:&err]);
    XCTAssertEqualObjects([CDMemory defaultAuthor], @"CustomPersona");

    ESArchiveConfiguration *cfg2 = [ESArchiveConfiguration inMemoryConfiguration];
    cfg2.defaultAuthor = nil;
    XCTAssertNotNil([ESArchive archiveWithConfiguration:cfg2 error:&err]);
    XCTAssertNotEqualObjects([CDMemory defaultAuthor], @"CustomPersona");
    XCTAssertGreaterThan([CDMemory defaultAuthor].length, (NSUInteger)0);
}

- (void)testModelLoadsAll8EntitiesFromFrameworkBundle {
    NSBundle *frameworkBundle = [NSBundle bundleForClass:[ESArchive class]];
    NSURL *modelURL = [frameworkBundle URLForResource:@"Electric_Sheep" withExtension:@"momd"];
    XCTAssertNotNil(modelURL, @"Electric_Sheep.momd missing from ESArchiveCore.framework bundle");

    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    XCTAssertNotNil(model);

    NSSet<NSString *> *expected = [NSSet setWithArray:@[
        @"CDEmbedder", @"CDLink", @"CDMarginalia", @"CDMemory",
        @"CDMemoryRevision", @"CDReference", @"CDTag", @"CDVector"
    ]];
    NSSet<NSString *> *actual = [NSSet setWithArray:model.entitiesByName.allKeys];
    XCTAssertEqualObjects(actual, expected);
}

- (void)testConcurrentBackgroundDispatchCompletesWithoutDeadlock {
    NSError *err = nil;
    ESArchiveConfiguration *cfg = [ESArchiveConfiguration inMemoryConfiguration];
    cfg.defaultAuthor = @"Isolde";
    ESArchive *archive = [ESArchive archiveWithConfiguration:cfg error:&err];
    XCTAssertNotNil(archive);

    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    [archive storeBody:@"Seed A\n\nConcurrent seed A." summary:@"Seed A summary." type:@"note" tags:nil scope:isolde error:&err];
    [archive storeBody:@"Seed B\n\nConcurrent seed B." summary:@"Seed B summary." type:@"note" tags:nil scope:isolde error:&err];
    XCTAssertTrue([archive waitForPendingVectorsWithTimeout:15.0]);

    dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    NSMutableArray<XCTestExpectation *> *expectations = [NSMutableArray array];
    NSMutableArray<NSError *> *errors = [NSMutableArray array];

    for (NSUInteger i = 0; i < 8; i++) {
        XCTestExpectation *exp = [self expectationWithDescription:[NSString stringWithFormat:@"bg-%lu", (unsigned long)i]];
        [expectations addObject:exp];
        dispatch_async(q, ^{
            NSError *opErr = nil;
            switch (i % 4) {
                case 0:
                    [archive storeBody:[NSString stringWithFormat:@"BG %lu\n\nBackground write.", (unsigned long)i]
                               summary:@"Background write summary."
                                  type:@"note"
                                  tags:nil
                                 scope:isolde
                                 error:&opErr];
                    break;
                case 1:
                    [archive readTitle:@"Seed A" author:nil index:nil scope:isolde error:&opErr];
                    break;
                case 2:
                    [archive runCLI:@"lfind | wc" scope:isolde error:&opErr];
                    break;
                case 3:
                    [archive searchWithQuery:@"concurrent seed" limit:5 focus:@"none" tags:nil scope:isolde error:&opErr];
                    break;
            }
            if (opErr) {
                @synchronized (errors) { [errors addObject:opErr]; }
            }
            [exp fulfill];
        });
    }

    [self waitForExpectations:expectations timeout:15.0];
    XCTAssertEqual(errors.count, (NSUInteger)0, @"Background operations failed: %@", errors);
    XCTAssertTrue([archive waitForPendingVectorsWithTimeout:15.0]);

    NSDictionary *wc = [archive runCLI:@"lfind | wc" scope:isolde error:&err];
    XCTAssertEqualObjects(wc[@"count"], @4);
}

- (void)testRapidStoreReconfigurationDuringInFlightEmbeddingsDoesNotCrash {
    NSError *err = nil;
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];

    ESArchiveConfiguration *cfg1 = [ESArchiveConfiguration inMemoryConfiguration];
    cfg1.defaultAuthor = @"Isolde";
    ESArchive *archive1 = [ESArchive archiveWithConfiguration:cfg1 error:&err];
    XCTAssertNotNil(archive1);

    // Enqueue 4 embeddings rapidly, then immediately replace the store
    for (int i = 0; i < 4; i++) {
        [archive1 storeBody:[NSString stringWithFormat:@"Transient %d\n\nWill be abandoned.", i]
                    summary:@"Transient embedding test entry."
                       type:@"note"
                       tags:nil
                      scope:isolde
                      error:&err];
    }

    ESArchiveConfiguration *cfg2 = [ESArchiveConfiguration inMemoryConfiguration];
    cfg2.defaultAuthor = @"Isolde";
    ESArchive *archive2 = [ESArchive archiveWithConfiguration:cfg2 error:&err];
    XCTAssertNotNil(archive2);

    [archive2 storeBody:@"Fresh Entry\n\nLives in the new store."
                summary:@"Fresh entry after store switch."
                   type:@"note"
                   tags:nil
                  scope:isolde
                  error:&err];
    XCTAssertTrue([archive2 waitForPendingVectorsWithTimeout:15.0]);

    NSDictionary *wc = [archive2 runCLI:@"lfind | wc" scope:isolde error:&err];
    XCTAssertEqualObjects(wc[@"count"], @1);
}

@end
