//
//  ESArchiveOperationsAndRevisionsTests.m
//  ESArchiveCoreTests
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//

#import <XCTest/XCTest.h>
@import ESArchiveCore;

@interface ESArchiveOperationsAndRevisionsTests : XCTestCase
@property (nonatomic, strong) ESArchive *archive;
@end

@implementation ESArchiveOperationsAndRevisionsTests

- (void)setUp {
    [super setUp];
    NSError *err = nil;
    ESArchiveConfiguration *cfg = [ESArchiveConfiguration inMemoryConfiguration];
    cfg.defaultAuthor = @"Isolde";
    self.archive = [ESArchive archiveWithConfiguration:cfg error:&err];
    XCTAssertNotNil(self.archive, @"Failed to open in-memory archive: %@", err);
    XCTAssertNil(err);
}

- (void)tearDown {
    [self.archive waitForPendingVectorsWithTimeout:5.0];
    [super tearDown];
}

#pragma mark - Helpers

- (void)pumpMainRunLoopUntil:(BOOL (^)(void))condition timeout:(NSTimeInterval)timeout {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!condition() && [NSDate.date compare:deadline] == NSOrderedAscending) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
}

- (void)collectForbiddenKeysInNode:(id)node
                              path:(NSString *)path
                      isProperties:(BOOL)isProperties
                         forbidden:(NSSet<NSString *> *)forbidden
                              hits:(NSMutableArray<NSString *> *)hits {
    if ([node isKindOfClass:NSDictionary.class]) {
        [(NSDictionary *)node enumerateKeysAndObjectsUsingBlock:^(NSString *key, id value, BOOL *stop) {
            NSString *childPath = [path stringByAppendingFormat:@".%@", key];
            // Keys directly inside "properties" are parameter names (e.g. "title"), not JSON Schema keywords.
            if (!isProperties && [forbidden containsObject:key]) {
                [hits addObject:childPath];
            }
            [self collectForbiddenKeysInNode:value
                                        path:childPath
                                isProperties:(!isProperties && [key isEqualToString:@"properties"])
                                   forbidden:forbidden
                                        hits:hits];
        }];
    } else if ([node isKindOfClass:NSArray.class]) {
        NSArray *arr = node;
        for (NSUInteger i = 0; i < arr.count; i++) {
            [self collectForbiddenKeysInNode:arr[i]
                                        path:[path stringByAppendingFormat:@"[%lu]", (unsigned long)i]
                                isProperties:NO
                                   forbidden:forbidden
                                        hits:hits];
        }
    }
}

#pragma mark - 1. Comments, References, Tags, Unlink & Erase

- (void)testCommentsReferencesTagsUnlinkAndErase {
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    NSError *err = nil;

    XCTAssertNotNil([self.archive storeBody:@"Alpha\n\nPrimary entry."
                                    summary:@"Primary alpha entry."
                                       type:@"note"
                                       tags:nil
                                      scope:isolde
                                      error:&err]);
    XCTAssertNotNil([self.archive storeBody:@"Beta\n\nSecondary entry."
                                    summary:@"Secondary beta entry."
                                       type:@"note"
                                       tags:nil
                                      scope:isolde
                                      error:&err]);

    // Comment add + read + remove
    NSDictionary *commentAdd = [self.archive executeOperationNamed:@"archive_comment"
                                                         arguments:@{
                                                             @"op": @"add",
                                                             @"title": @"Alpha",
                                                             @"note": @"Follow up on mirror timing."
                                                         }
                                                             scope:isolde
                                                             error:&err];
    XCTAssertEqualObjects(commentAdd[@"status"], @"noted", @"%@", err);
    NSString *commentDate = commentAdd[@"dateCreated"];
    XCTAssertGreaterThan(commentDate.length, (NSUInteger)0);

    NSDictionary *readAfterComment = [self.archive readTitle:@"Alpha" author:nil index:nil scope:isolde error:&err];
    XCTAssertEqual([readAfterComment[@"comments"] count], (NSUInteger)1);

    NSDictionary *commentRm = [self.archive executeOperationNamed:@"archive_comment"
                                                        arguments:@{
                                                            @"op": @"remove",
                                                            @"title": @"Alpha",
                                                            @"date": commentDate
                                                        }
                                                            scope:isolde
                                                            error:&err];
    XCTAssertEqualObjects(commentRm[@"status"], @"removed");

    // Reference add + list + remove
    NSDictionary *refAdd = [self.archive executeOperationNamed:@"archive_reference"
                                                     arguments:@{
                                                         @"op": @"add",
                                                         @"title": @"Alpha",
                                                         @"type": @"url",
                                                         @"handle": @"https://example.com/spec",
                                                         @"note": @"Spec"
                                                     }
                                                         scope:isolde
                                                         error:&err];
    XCTAssertEqualObjects(refAdd[@"status"], @"added", @"%@", err);
    NSString *refDate = refAdd[@"dateCreated"];

    NSDictionary *refList = [self.archive executeOperationNamed:@"archive_reference"
                                                      arguments:@{ @"op": @"list", @"title": @"Alpha" }
                                                          scope:isolde
                                                          error:&err];
    XCTAssertEqualObjects(refList[@"status"], @"ok");
    XCTAssertEqual([refList[@"references"] count], (NSUInteger)1);

    NSDictionary *refRm = [self.archive executeOperationNamed:@"archive_reference"
                                                    arguments:@{
                                                        @"op": @"remove",
                                                        @"title": @"Alpha",
                                                        @"date": refDate
                                                    }
                                                        scope:isolde
                                                        error:&err];
    XCTAssertEqualObjects(refRm[@"status"], @"removed");

    // Tag + tagged + untag
    NSDictionary *tagRes = [self.archive executeOperationNamed:@"archive_tag"
                                                     arguments:@{ @"title": @"Alpha", @"tags": @[@"optics"] }
                                                         scope:isolde
                                                         error:&err];
    XCTAssertEqualObjects(tagRes[@"status"], @"tagged");

    NSDictionary *taggedRes = [self.archive executeOperationNamed:@"archive_tagged"
                                                        arguments:@{
                                                            @"tag": @"optics",
                                                            @"include_summary": @YES,
                                                            @"sort": @"alphabetical"
                                                        }
                                                            scope:isolde
                                                            error:&err];
    XCTAssertEqualObjects(taggedRes[@"total"], @1);

    NSDictionary *untagRes = [self.archive executeOperationNamed:@"archive_untag"
                                                       arguments:@{ @"title": @"Alpha", @"tags": @[@"optics"] }
                                                           scope:isolde
                                                           error:&err];
    XCTAssertEqualObjects(untagRes[@"status"], @"untagged");

    // Link + links (with edge_filter) + unlink
    NSDictionary *lnk = [self.archive executeOperationNamed:@"archive_link"
                                                  arguments:@{
                                                      @"sourceTitle": @"Alpha",
                                                      @"targetTitle": @"Beta",
                                                      @"edge": @"extends",
                                                      @"linkTitle": @"main"
                                                  }
                                                      scope:isolde
                                                      error:&err];
    XCTAssertEqualObjects(lnk[@"status"], @"linked");

    NSDictionary *linksMatch = [self.archive executeOperationNamed:@"archive_links"
                                                         arguments:@{ @"title": @"Alpha", @"edge_filter": @[@"extends"] }
                                                             scope:isolde
                                                             error:&err];
    XCTAssertEqual([linksMatch[@"links"] count], (NSUInteger)1);

    NSDictionary *linksMiss = [self.archive executeOperationNamed:@"archive_links"
                                                        arguments:@{ @"title": @"Alpha", @"edge_filter": @[@"contradicts"] }
                                                            scope:isolde
                                                            error:&err];
    XCTAssertEqual([linksMiss[@"links"] count], (NSUInteger)0);

    NSDictionary *unlinkRes = [self.archive executeOperationNamed:@"archive_unlink"
                                                        arguments:@{
                                                            @"sourceTitle": @"Alpha",
                                                            @"targetTitle": @"Beta"
                                                        }
                                                            scope:isolde
                                                            error:&err];
    XCTAssertEqualObjects(unlinkRes[@"status"], @"unlinked");

    // Erase Beta and confirm not_found
    NSDictionary *eraseRes = [self.archive executeOperationNamed:@"archive_erase"
                                                       arguments:@{ @"title": @"Beta" }
                                                           scope:isolde
                                                           error:&err];
    XCTAssertEqualObjects(eraseRes[@"status"], @"erased");
    NSDictionary *readBeta = [self.archive readTitle:@"Beta" author:nil index:nil scope:isolde error:&err];
    XCTAssertEqualObjects(readBeta[@"status"], @"not_found");
}

#pragma mark - 2. Grep, Discover, Timeline & Structured Pipeline

- (void)testGrepDiscoverTimelineAndStructuredPipeline {
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    NSError *err = nil;

    [self.archive storeBody:@"Clockwork Tale\n\nA short fiction piece with gears 42."
                    summary:@"Fiction about clockwork gears."
                       type:@"fiction"
                       tags:@[@{ @"name": @"story", @"kind": @"topic" }]
                      scope:isolde
                      error:&err];
    [self.archive storeBody:@"Field Log\n\nMeasured 123 lumens under clear sky."
                    summary:@"Clear sky luminance measurement."
                       type:@"note"
                       tags:@[@{ @"name": @"story", @"kind": @"topic" }]
                      scope:isolde
                      error:&err];
    [self.archive storeBody:@"Hub Note\n\nCentral index connecting other entries."
                    summary:@"Central hub note."
                       type:@"note"
                       tags:nil
                      scope:isolde
                      error:&err];

    [self.archive updateTitle:@"Field Log" body:@"Field Log\n\nMeasured 128 lumens." append:NO summary:@"Updated luminance." scope:isolde error:&err];
    [self.archive executeOperationNamed:@"archive_comment" arguments:@{ @"op": @"add", @"title": @"Hub Note", @"note": @"Check weekly" } scope:isolde error:&err];
    [self.archive executeOperationNamed:@"archive_link" arguments:@{ @"sourceTitle": @"Hub Note", @"targetTitle": @"Field Log", @"edge": @"cites" } scope:isolde error:&err];
    [self.archive readTitle:@"Hub Note" author:nil index:nil scope:isolde error:&err];

    // Grep: literal, regex, files_with_matches, count
    NSDictionary *grepLit = [self.archive executeOperationNamed:@"archive_grep"
                                                      arguments:@{ @"pattern": @"clockwork" }
                                                          scope:isolde
                                                          error:&err];
    XCTAssertEqualObjects(grepLit[@"status"], @"ok");
    XCTAssertGreaterThanOrEqual([grepLit[@"match_count"] unsignedIntegerValue], (NSUInteger)1);

    NSDictionary *grepRegex = [self.archive executeOperationNamed:@"archive_grep"
                                                        arguments:@{
                                                            @"pattern": @"\\b12[0-9]\\s+lumens",
                                                            @"regex": @YES,
                                                            @"output_mode": @"files_with_matches"
                                                        }
                                                            scope:isolde
                                                            error:&err];
    XCTAssertEqualObjects(grepRegex[@"status"], @"ok");
    XCTAssertGreaterThanOrEqual([grepRegex[@"match_count"] unsignedIntegerValue], (NSUInteger)1);

    NSDictionary *grepCount = [self.archive executeOperationNamed:@"archive_grep"
                                                        arguments:@{ @"pattern": @"Note|Log", @"regex": @YES, @"output_mode": @"count" }
                                                            scope:isolde
                                                            error:&err];
    XCTAssertEqualObjects(grepCount[@"status"], @"ok");

    // Discover modes
    for (NSString *mode in @[ @"fiction", @"revised", @"discussed", @"hubs", @"popular" ]) {
        NSDictionary *d = [self.archive executeOperationNamed:@"archive_discover"
                                                    arguments:@{ @"mode": mode, @"include_summary": @YES }
                                                        scope:isolde
                                                        error:&err];
        XCTAssertNotNil(d, @"discover(%@) failed: %@", mode, err);
        NSArray *rows = d[@"entries"] ?: d[@"results"];
        XCTAssertGreaterThanOrEqual(rows.count, (NSUInteger)1, @"discover(%@) returned empty: %@", mode, d);
    }

    // Timeline exact ISO-8601
    NSDictionary *tl = [self.archive executeOperationNamed:@"archive_timeline"
                                                 arguments:@{ @"order": @"oldest", @"by": @"created", @"exact": @YES }
                                                     scope:isolde
                                                     error:&err];
    NSArray<NSDictionary *> *tlRows = tl[@"entries"] ?: tl[@"results"];
    XCTAssertEqual(tlRows.count, (NSUInteger)3);
    XCTAssertNotNil(tlRows.firstObject[@"dateCreated"]);
    XCTAssertTrue([tlRows.firstObject[@"dateCreated"] containsString:@"T"]);

    // Structured pipeline
    NSDictionary *pipe = [self.archive executeOperationNamed:@"archive_pipeline"
                                                   arguments:@{
                                                       @"stages": @[
                                                           @{ @"name": @"lfind", @"flags": @{ @"tag": @"story" } },
                                                           @{ @"name": @"sort", @"positional": @[@"oldest"] },
                                                           @{ @"name": @"head", @"positional": @[@"2"] },
                                                           @{ @"name": @"tail", @"positional": @[@"1"] },
                                                           @{ @"name": @"wc" }
                                                       ]
                                                   }
                                                       scope:isolde
                                                       error:&err];
    XCTAssertNil(err);
    XCTAssertEqualObjects(pipe[@"count"], @1);
}

#pragma mark - 3. Revisions & Summary Preservation

- (void)testRevisionAndSummaryPreservation {
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    NSError *err = nil;

    XCTAssertNotNil([self.archive storeBody:@"Memo\n\nV1"
                                    summary:@"Summary V1"
                                       type:@"note"
                                       tags:nil
                                      scope:isolde
                                      error:&err]);

    // Plain append -> no revision
    [self.archive updateTitle:@"Memo" body:@"Added line" append:YES summary:nil scope:isolde error:&err];
    XCTAssertEqualObjects([self.archive readTitle:@"Memo" author:nil index:nil scope:isolde error:nil][@"revisions"], @0);

    // Append repeating identical summary -> no revision
    [self.archive updateTitle:@"Memo" body:@"Line 2" append:YES summary:@"Summary V1" scope:isolde error:&err];
    XCTAssertEqualObjects([self.archive readTitle:@"Memo" author:nil index:nil scope:isolde error:nil][@"revisions"], @0);

    // Append with changed summary -> creates revision preserving Summary V1
    [self.archive executeOperationNamed:@"archive_update"
                              arguments:@{
                                  @"title": @"Memo",
                                  @"body": @"Line 3",
                                  @"append": @YES,
                                  @"summary": @"Summary V2",
                                  @"reason": @"shifted focus"
                              }
                                  scope:isolde
                                  error:&err];
    XCTAssertEqualObjects([self.archive readTitle:@"Memo" author:nil index:nil scope:isolde error:nil][@"revisions"], @1);

    // Replace with Summary V3 -> revision count 2
    [self.archive updateTitle:@"Memo" body:@"Memo\n\nV3 replaced" append:NO summary:@"Summary V3" scope:isolde error:&err];

    NSDictionary *revs = [self.archive executeOperationNamed:@"archive_revisions"
                                                   arguments:@{ @"title": @"Memo" }
                                                       scope:isolde
                                                       error:&err];
    NSArray<NSDictionary *> *revRows = revs[@"revisions"];
    XCTAssertEqual(revRows.count, (NSUInteger)2);
    NSArray<NSString *> *summaries = [revRows valueForKey:@"summary"];
    XCTAssertTrue([summaries containsObject:@"Summary V1"], @"Expected Summary V1 in %@", revRows);
    XCTAssertTrue([summaries containsObject:@"Summary V2"], @"Expected Summary V2 in %@", revRows);
}

#pragma mark - 4. Ambiguity & Disambiguation

- (void)testAmbiguousTitleDisambiguation {
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    NSError *err = nil;

    [self.archive storeBody:@"Duplicate\n\nFirst" summary:@"First duplicate." type:@"note" tags:nil scope:isolde error:&err];
    [self.archive storeBody:@"Duplicate\n\nSecond" summary:@"Second duplicate." type:@"note" tags:nil scope:isolde error:&err];
    [self.archive storeBody:@"Target\n\nLink target." summary:@"Target entry." type:@"note" tags:nil scope:isolde error:&err];

    NSDictionary *ambRead = [self.archive readTitle:@"Duplicate" author:nil index:nil scope:isolde error:&err];
    XCTAssertEqualObjects(ambRead[@"status"], @"ambiguous");
    XCTAssertEqual([ambRead[@"matches"] count], (NSUInteger)2);

    NSDictionary *readSecond = [self.archive readTitle:@"Duplicate" author:nil index:@1 scope:isolde error:&err];
    XCTAssertTrue([readSecond[@"body"] containsString:@"Second"]);

    NSDictionary *ambUpd = [self.archive updateTitle:@"Duplicate" body:@"Duplicate\n\nNope" append:NO summary:nil scope:isolde error:&err];
    XCTAssertEqualObjects(ambUpd[@"status"], @"ambiguous");

    NSDictionary *ambErase = [self.archive executeOperationNamed:@"archive_erase" arguments:@{ @"title": @"Duplicate" } scope:isolde error:&err];
    XCTAssertEqualObjects(ambErase[@"status"], @"ambiguous");

    NSDictionary *ambLink = [self.archive executeOperationNamed:@"archive_link"
                                                      arguments:@{ @"sourceTitle": @"Duplicate", @"targetTitle": @"Target", @"edge": @"cites" }
                                                          scope:isolde
                                                          error:&err];
    XCTAssertEqualObjects(ambLink[@"status"], @"ambiguous_source");

    NSDictionary *okLink = [self.archive executeOperationNamed:@"archive_link"
                                                     arguments:@{
                                                         @"sourceTitle": @"Duplicate",
                                                         @"sourceIndex": @0,
                                                         @"targetTitle": @"Target",
                                                         @"edge": @"cites"
                                                     }
                                                         scope:isolde
                                                         error:&err];
    XCTAssertEqualObjects(okLink[@"status"], @"linked");

    // Erase only index 1; index 0 ("First") remains intact
    NSDictionary *eraseOne = [self.archive executeOperationNamed:@"archive_erase"
                                                       arguments:@{ @"title": @"Duplicate", @"index": @1 }
                                                           scope:isolde
                                                           error:&err];
    XCTAssertEqualObjects(eraseOne[@"status"], @"erased");

    NSDictionary *remaining = [self.archive readTitle:@"Duplicate" author:nil index:nil scope:isolde error:&err];
    XCTAssertTrue([remaining[@"body"] containsString:@"First"]);
}

#pragma mark - 5. WriteGuard Through ESArchive

- (void)testWriteGuardRollsBackDirtyContextThroughESArchive {
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    NSError *err = nil;

    XCTAssertNotNil([self.archive storeBody:@"Baseline\n\nSaved entry."
                                    summary:@"Baseline summary."
                                       type:@"note"
                                       tags:nil
                                      scope:isolde
                                      error:&err]);

    // Calling an unknown operation returns an error cleanly without dirtying viewContext
    NSDictionary *bad = [self.archive executeOperationNamed:@"archive_does_not_exist"
                                                  arguments:@{}
                                                      scope:isolde
                                                      error:&err];
    XCTAssertNil(bad);
    XCTAssertNotNil(err);
    XCTAssertFalse([ESCoreDataStack shared].viewContext.hasChanges);

    // Trigger a real Core Data save refusal inside ESWriteGuard's settlement path:
    // insert a CDLink or modify baseline, verify rollback leaves stored state clean.
    NSManagedObjectContext *ctx = [ESCoreDataStack shared].viewContext;
    [ctx performBlockAndWait:^{
        NSFetchRequest *req = [CDMemory fetchRequest];
        req.predicate = [NSPredicate predicateWithFormat:@"title == %@", @"Baseline"];
        CDMemory *baseline = [ctx executeFetchRequest:req error:nil].firstObject;
        XCTAssertNotNil(baseline);
        baseline.body = @"Baseline\n\nGhost edit.";
        NSError *forcedErr = [NSError errorWithDomain:@"TestDomain" code:42 userInfo:@{ NSLocalizedDescriptionKey: @"forced tool failure" }];
        NSError *guardErr = nil;
        XCTAssertFalse([ESWriteGuard settleContext:ctx toolError:forcedErr error:&guardErr]);
        XCTAssertEqualObjects(guardErr, forcedErr);
        XCTAssertFalse(ctx.hasChanges);
    }];

    // Subsequent clean operation succeeds and never sees or commits the ghost edit
    NSDictionary *after = [self.archive readTitle:@"Baseline" author:nil index:nil scope:isolde error:&err];
    XCTAssertTrue([after[@"body"] containsString:@"Saved entry."]);
    XCTAssertFalse([after[@"body"] containsString:@"Ghost edit."]);
}

#pragma mark - 6. Tag Janitor, Dedupe & Async Reindex

- (void)testTagJanitorAndMaintenanceDedupeAndAsyncReindex {
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    NSError *err = nil;

    [self.archive storeBody:@"Entry One\n\nSolar flare observation."
                    summary:@"Solar flare observation notes."
                       type:@"note"
                       tags:@[@{ @"name": @"active-tag", @"kind": @"project" }]
                      scope:isolde
                      error:&err];
    [self.archive storeBody:@"Entry Two\n\nLunar crater chart."
                    summary:@"Lunar crater mapping chart."
                       type:@"note"
                       tags:nil
                      scope:isolde
                      error:&err];

    XCTAssertTrue([self.archive waitForPendingVectorsWithTimeout:15.0]);

    // Tag janitor setup
    NSManagedObjectContext *ctx = [ESCoreDataStack shared].viewContext;
    [ctx performBlockAndWait:^{
        CDTag *expired = [CDTag findOrCreateByName:@"old-scratch" kind:@"session" context:ctx];
        expired.dateExpired = [NSDate dateWithTimeIntervalSinceNow:-10 * 86400];

        CDTag *futureEphemeral = [CDTag findOrCreateByName:@"live-scratch" kind:@"session" context:ctx];
        futureEphemeral.dateExpired = [NSDate dateWithTimeIntervalSinceNow:86400];

        (void)[CDTag findOrCreateByName:@"orphan-perm" kind:@"topic" context:ctx];
        XCTAssertTrue([ctx save:nil]);

        NSArray<NSString *> *pruned = [ESTagJanitor pruneExpiredTagsWithGraceDays:1 context:ctx];
        XCTAssertTrue([pruned containsObject:@"old-scratch"]);
        XCTAssertNil([CDTag findByName:@"old-scratch" context:ctx]);
        XCTAssertNotNil([CDTag findByName:@"live-scratch" context:ctx]);
        XCTAssertNotNil([CDTag findByName:@"active-tag" context:ctx]);

        NSArray<NSString *> *swept = [ESTagJanitor sweepOrphanedTagsInContext:ctx];
        XCTAssertTrue([swept containsObject:@"orphan-perm"]);
        XCTAssertNil([CDTag findByName:@"orphan-perm" context:ctx]);
        XCTAssertNotNil([CDTag findByName:@"live-scratch" context:ctx], @"Future ephemeral tag must be exempt from orphan sweep");
        XCTAssertNotNil([CDTag findByName:@"active-tag" context:ctx]);
        XCTAssertTrue([ctx save:nil]);
    }];

    // Duplicate entries + duplicate tags for archive_maintenance dedupe
    [ctx performBlockAndWait:^{
        CDMemory *dup = [NSEntityDescription insertNewObjectForEntityForName:@"CDMemory" inManagedObjectContext:ctx];
        dup.uuid = [NSUUID UUID];
        dup.title = @"Entry One";
        dup.body = @"Entry One\n\nSolar flare observation.";
        dup.summary = @"Solar flare observation notes.";
        dup.author = @"Isolde";
        dup.type = @"note";
        dup.dateCreated = [NSDate date];
        dup.dateModified = [NSDate date];

        CDTag *extraTag = [CDTag findOrCreateByName:@"dup-keep" kind:@"topic" context:ctx];
        [dup addTagsObject:extraTag];

        // Two distinct CDTag rows differing only by case
        CDTag *t1 = [NSEntityDescription insertNewObjectForEntityForName:@"CDTag" inManagedObjectContext:ctx];
        t1.uuid = [NSUUID UUID]; t1.name = @"ProjectX"; t1.kind = @"project"; t1.dateCreated = [NSDate dateWithTimeIntervalSinceNow:-100];
        CDTag *t2 = [NSEntityDescription insertNewObjectForEntityForName:@"CDTag" inManagedObjectContext:ctx];
        t2.uuid = [NSUUID UUID]; t2.name = @"projectx"; t2.kind = @"thing"; t2.dateCreated = [NSDate date];

        XCTAssertTrue([ctx save:nil]);
    }];

    XCTAssertTrue([self.archive waitForPendingVectorsWithTimeout:15.0]);

    NSDictionary *dedupeEntries = [self.archive executeOperationNamed:@"archive_maintenance"
                                                              arguments:@{ @"action": @"dedupeEntries" }
                                                                  scope:isolde
                                                                  error:&err];
    XCTAssertNil(err);
    XCTAssertGreaterThanOrEqual([dedupeEntries[@"entriesDeleted"] unsignedIntegerValue], (NSUInteger)1, @"%@", dedupeEntries);

    NSDictionary *entryOne = [self.archive readTitle:@"Entry One" author:nil index:nil scope:isolde error:&err];
    XCTAssertTrue([[entryOne[@"tags"] valueForKey:@"name"] containsObject:@"dup-keep"]);

    NSDictionary *dedupeTags = [self.archive executeOperationNamed:@"archive_maintenance"
                                                           arguments:@{ @"action": @"dedupeTags" }
                                                               scope:isolde
                                                               error:&err];
    XCTAssertNil(err);
    XCTAssertGreaterThanOrEqual([dedupeTags[@"tagsDeleted"] unsignedIntegerValue], (NSUInteger)1, @"%@", dedupeTags);

    // Erase + async reindexSummaries on main thread (must NOT deadlock)
    NSDictionary *statusBefore = [self.archive executeOperationNamed:@"archive_maintenance" arguments:@{} scope:isolde error:&err];
    XCTAssertGreaterThanOrEqual([statusBefore[@"archive"][@"activeVectorCount"] unsignedIntegerValue], (NSUInteger)2);

    NSDictionary *erased = [self.archive executeOperationNamed:@"archive_maintenance" arguments:@{ @"action": @"erase" } scope:isolde error:&err];
    XCTAssertEqualObjects(erased[@"archive"][@"activeVectorCount"], @0);

    NSDictionary *reidx = [self.archive executeOperationNamed:@"archive_maintenance" arguments:@{ @"action": @"reindexSummaries" } scope:isolde error:&err];
    XCTAssertEqualObjects(reidx[@"status"], @"reindex_started");

    [self pumpMainRunLoopUntil:^BOOL {
        NSDictionary *s = [self.archive executeOperationNamed:@"archive_maintenance" arguments:@{} scope:isolde error:nil];
        return [s[@"archive"][@"pendingVectorOperations"] unsignedIntegerValue] == 0 &&
               [s[@"archive"][@"activeVectorCount"] unsignedIntegerValue] >= 2;
    } timeout:20.0];

    NSDictionary *statusAfter = [self.archive executeOperationNamed:@"archive_maintenance" arguments:@{} scope:isolde error:&err];
    XCTAssertGreaterThanOrEqual([statusAfter[@"archive"][@"activeVectorCount"] unsignedIntegerValue], (NSUInteger)2);

    NSDictionary *searchAfter = [self.archive searchWithQuery:@"lunar crater map" limit:5 focus:@"none" tags:nil scope:isolde error:&err];
    XCTAssertEqualObjects([searchAfter[@"results"] firstObject][@"title"], @"Entry Two");
}

#pragma mark - 7. CompactLLM Profile Contract & Inheritance

- (void)testCompactLLMProfileContractAcrossAll22OperationsAndOverrides {
    NSError *err = nil;
    ESArchiveVoiceProfile *compactAll = [ESArchiveVoiceProfile profileWithDictionary:@{
        @"name": @"compact-all",
        @"schemaStyle": @"compact",
        @"responseStyle": @"compact",
        @"tools": @{}
    } name:@"compact-all" error:&err];
    XCTAssertNotNil(compactAll);
    XCTAssertNil(err);

    NSSet<NSString *> *forbidden = [NSSet setWithArray:@[
        @"$schema", @"additionalProperties", @"oneOf", @"minimum", @"maximum",
        @"minItems", @"maxItems", @"default", @"title"
    ]];

    NSArray<ESArchiveOperationDescriptor *> *descs = [self.archive descriptorsForProfile:compactAll];
    XCTAssertEqual(descs.count, (NSUInteger)22);

    for (ESArchiveOperationDescriptor *desc in descs) {
        NSMutableArray<NSString *> *hits = [NSMutableArray array];
        [self collectForbiddenKeysInNode:desc.parameterSchema path:desc.name isProperties:NO forbidden:forbidden hits:hits];
        XCTAssertEqual(hits.count, (NSUInteger)0,
                       @"CompactLLM schema for '%@' leaked forbidden keys: %@", desc.name, hits);
    }

    // Verify gemma4-npu inherits gemma4 curation & overrides
    ESArchiveVoiceProfile *npu = [ESArchiveVoiceProfile bundledProfileNamed:@"gemma4-npu" error:&err];
    XCTAssertNotNil(npu);
    NSArray<ESArchiveOperationDescriptor *> *npuDescs = [self.archive descriptorsForProfile:npu];
    XCTAssertEqual(npuDescs.count, (NSUInteger)3);
    NSArray<NSString *> *npuNames = [npuDescs valueForKey:@"name"];
    XCTAssertEqualObjects(npuNames, (@[@"archive_store", @"archive_update", @"archive_link"]));

    // Verify programmatic override block transforms descriptor
    NSArray<ESArchiveOperationDescriptor *> *overridden =
        [self.archive descriptorsForProfile:npu override:^ESArchiveOperationDescriptor *(ESArchiveOperationDescriptor *d) {
            if ([d.name isEqualToString:@"archive_store"]) {
                return [[ESArchiveOperationDescriptor alloc] initWithName:d.name
                                                     operationDescription:@"OVERRIDDEN"
                                                          parameterSchema:d.parameterSchema
                                                                 readOnly:d.readOnly
                                                              destructive:d.destructive];
            }
            return d;
        }];
    XCTAssertEqualObjects(overridden.firstObject.operationDescription, @"OVERRIDDEN");

    // Verify exclude filtering
    ESArchiveVoiceProfile *excluded = [ESArchiveVoiceProfile profileWithDictionary:@{
        @"name": @"no-erase",
        @"exclude": @[@"archive_erase"],
        @"tools": @{}
    } name:@"no-erase" error:&err];
    XCTAssertNotNil(excluded);
    NSArray<NSString *> *excludedNames = [[self.archive descriptorsForProfile:excluded] valueForKey:@"name"];
    XCTAssertEqual(excludedNames.count, (NSUInteger)21);
    XCTAssertFalse([excludedNames containsObject:@"archive_erase"]);
}

@end
