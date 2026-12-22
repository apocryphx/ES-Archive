//
//  ESArchiveCrossAuthorTests.m
//  ESArchiveCoreTests
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//

#import <XCTest/XCTest.h>
@import ESArchiveCore;

@interface ESArchiveCrossAuthorTests : XCTestCase
@property (nonatomic, strong) ESArchive *archive;
@end

@implementation ESArchiveCrossAuthorTests

- (void)setUp {
    [super setUp];
    NSError *err = nil;
    ESArchiveConfiguration *cfg = [ESArchiveConfiguration inMemoryConfiguration];
    cfg.defaultAuthor = @"Gemini";
    self.archive = [ESArchive archiveWithConfiguration:cfg error:&err];
    XCTAssertNotNil(self.archive, @"Failed to open in-memory archive: %@", err);
    XCTAssertNil(err);
}

- (void)tearDown {
    [self.archive waitForPendingVectorsWithTimeout:5.0];
    [super tearDown];
}

- (void)testCrossAuthorReadOnlyToolsAccessTargetPersonaWithoutSideEffects {
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    ESRequestScope *gemini = [ESRequestScope scopeWithAuthor:@"Gemini"];
    NSError *err = nil;

    // Seed two linked, tagged, revised entries for Isolde
    XCTAssertNotNil(([self.archive storeBody:@"Observatory Charter\n\nGuiding notes on starlight and patience."
                                    summary:@"Charter describing the observatory philosophy and starlight."
                                       type:@"note"
                                       tags:@[@{ @"name": @"observatory", @"kind": @"project" }]
                                      scope:isolde
                                      error:&err]));
    XCTAssertNil(err);

    XCTAssertNotNil(([self.archive storeBody:@"Telescope Calibration\n\nMirror alignment and starlight drift notes."
                                    summary:@"Optical telescope calibration and mirror alignment guide."
                                       type:@"reference"
                                       tags:@[@{ @"name": @"observatory", @"kind": @"project" }]
                                      scope:isolde
                                      error:&err]));
    XCTAssertNil(err);

    // Update one entry so archive_revisions and discover(revised) have data
    XCTAssertNotNil([self.archive updateTitle:@"Observatory Charter"
                                         body:@"Observatory Charter\n\nRevised notes on starlight, patience, and brass dials."
                                       append:NO
                                      summary:@"Revised charter covering starlight, patience, and brass dials."
                                        scope:isolde
                                        error:&err]);
    XCTAssertNil(err);

    // Link Isolde's entries
    XCTAssertNotNil(([self.archive executeOperationNamed:@"archive_link"
                                              arguments:@{
                                                  @"sourceTitle": @"Observatory Charter",
                                                  @"targetTitle": @"Telescope Calibration",
                                                  @"edge": @"references"
                                              }
                                                  scope:isolde
                                                  error:&err]));
    XCTAssertNil(err);

    // Seed a semantically similar entry for Gemini to confirm neighbor isolation
    XCTAssertNotNil(([self.archive storeBody:@"Gemini Starlight Notes\n\nParallel notes on starlight and observatory optics."
                                    summary:@"Gemini notes on starlight and observatory telescope optics."
                                       type:@"note"
                                       tags:@[@{ @"name": @"observatory", @"kind": @"project" }]
                                      scope:gemini
                                      error:&err]));
    XCTAssertNil(err);

    XCTAssertTrue([self.archive waitForPendingVectorsWithTimeout:15.0],
                  @"Timed out waiting for EmbeddingGemma vectors");

    // 1. Cross-author archive_read must succeed without incrementing accessCount
    NSDictionary *read1 = [self.archive readTitle:@"Observatory Charter" author:@"Isolde" index:nil scope:gemini error:&err];
    XCTAssertNil(err);
    XCTAssertEqualObjects(read1[@"title"], @"Observatory Charter");
    XCTAssertTrue([read1[@"body"] containsString:@"brass dials"]);
    XCTAssertEqualObjects(read1[@"accessCount"], @0);

    // Similar neighbors must come only from Isolde's scope, never Gemini's
    NSArray<NSDictionary *> *similar = read1[@"similar"];
    for (NSDictionary *neighbor in similar) {
        NSString *nTitle = neighbor[@"title"] ?: @"";
        XCTAssertFalse([nTitle containsString:@"Gemini Starlight Notes"],
                       @"Cross-author read leaked caller's entry in similar neighbors: %@", similar);
    }

    // Second cross-author read must still leave accessCount == 0
    NSDictionary *read2 = [self.archive readTitle:@"Observatory Charter" author:@"Isolde" index:nil scope:gemini error:&err];
    XCTAssertEqualObjects(read2[@"accessCount"], @0);

    // Self-read increments accessCount to 1; subsequent cross-author read keeps it at 1
    NSDictionary *selfRead = [self.archive readTitle:@"Observatory Charter" author:nil index:nil scope:isolde error:&err];
    XCTAssertEqualObjects(selfRead[@"accessCount"], @1);
    NSDictionary *read3 = [self.archive readTitle:@"Observatory Charter" author:@"Isolde" index:nil scope:gemini error:&err];
    XCTAssertEqualObjects(read3[@"accessCount"], @1);

    // 2. archive_search with author:@"Isolde"
    NSDictionary *searchRes = [self.archive executeOperationNamed:@"archive_search"
                                                        arguments:@{
                                                            @"query": @"telescope mirror calibration optics",
                                                            @"focus": @"none",
                                                            @"limit": @5,
                                                            @"author": @"Isolde"
                                                        }
                                                            scope:gemini
                                                            error:&err];
    XCTAssertNil(err);
    NSArray<NSDictionary *> *searchRows = searchRes[@"results"];
    XCTAssertGreaterThanOrEqual(searchRows.count, (NSUInteger)1);
    XCTAssertEqualObjects(searchRows.firstObject[@"title"], @"Telescope Calibration");
    for (NSDictionary *row in searchRows) {
        XCTAssertFalse([row[@"title"] containsString:@"Gemini Starlight Notes"]);
    }

    // 3. archive_grep with author:@"Isolde"
    NSDictionary *grepRes = [self.archive executeOperationNamed:@"archive_grep"
                                                      arguments:@{ @"pattern": @"brass dials", @"author": @"Isolde" }
                                                          scope:gemini
                                                          error:&err];
    XCTAssertNil(err);
    XCTAssertEqualObjects(grepRes[@"status"], @"ok");
    XCTAssertGreaterThanOrEqual([grepRes[@"match_count"] unsignedIntegerValue], (NSUInteger)1);

    // 4. archive_timeline with author:@"Isolde"
    NSDictionary *timelineRes = [self.archive executeOperationNamed:@"archive_timeline"
                                                          arguments:@{ @"author": @"Isolde", @"exact": @YES }
                                                              scope:gemini
                                                              error:&err];
    XCTAssertNil(err);
    NSArray *timelineEntries = timelineRes[@"entries"] ?: timelineRes[@"results"];
    XCTAssertEqual(timelineEntries.count, (NSUInteger)2);

    // 5. archive_tagged with author:@"Isolde"
    NSDictionary *taggedRes = [self.archive executeOperationNamed:@"archive_tagged"
                                                        arguments:@{ @"tag": @"observatory", @"author": @"Isolde" }
                                                            scope:gemini
                                                            error:&err];
    XCTAssertNil(err);
    XCTAssertEqualObjects(taggedRes[@"total"], @2);

    // 6. archive_discover with author:@"Isolde"
    NSDictionary *discoverRes = [self.archive executeOperationNamed:@"archive_discover"
                                                          arguments:@{ @"mode": @"revised", @"author": @"Isolde" }
                                                              scope:gemini
                                                              error:&err];
    XCTAssertNil(err);
    NSArray *discoverRows = discoverRes[@"entries"] ?: discoverRes[@"results"];
    XCTAssertGreaterThanOrEqual(discoverRows.count, (NSUInteger)1);

    // 7. archive_links with author:@"Isolde"
    NSDictionary *linksRes = [self.archive executeOperationNamed:@"archive_links"
                                                       arguments:@{ @"title": @"Observatory Charter", @"author": @"Isolde" }
                                                           scope:gemini
                                                           error:&err];
    XCTAssertNil(err);
    XCTAssertGreaterThanOrEqual([linksRes[@"links"] count], (NSUInteger)1);

    // 8. archive_revisions with author:@"Isolde"
    NSDictionary *revRes = [self.archive executeOperationNamed:@"archive_revisions"
                                                     arguments:@{ @"title": @"Observatory Charter", @"author": @"Isolde" }
                                                         scope:gemini
                                                         error:&err];
    XCTAssertNil(err);
    XCTAssertEqual([revRes[@"revisions"] count], (NSUInteger)1);

    // 9. archive_cli with top-level author AND inline lfind --author
    NSDictionary *cliTop = [self.archive executeOperationNamed:@"archive_cli"
                                                     arguments:@{ @"expression": @"lfind | wc", @"author": @"Isolde" }
                                                         scope:gemini
                                                         error:&err];
    XCTAssertNil(err);
    XCTAssertEqualObjects(cliTop[@"count"], @2);

    NSDictionary *cliInline = [self.archive runCLI:@"lfind --author \"Isolde\" | wc" scope:gemini error:&err];
    XCTAssertNil(err);
    XCTAssertEqualObjects(cliInline[@"count"], @2);

    // 10. archive_pipeline structured form with author:@"Isolde"
    NSDictionary *pipeRes = [self.archive executeOperationNamed:@"archive_pipeline"
                                                      arguments:@{
                                                          @"stages": @[ @{ @"name": @"lfind" }, @{ @"name": @"wc" } ],
                                                          @"author": @"Isolde"
                                                      }
                                                          scope:gemini
                                                          error:&err];
    XCTAssertNil(err);
    XCTAssertEqualObjects(pipeRes[@"count"], @2);

    // 11. archive_author_list returns current + distinct authors
    NSDictionary *authorsRes = [self.archive executeOperationNamed:@"archive_author_list"
                                                         arguments:@{}
                                                             scope:gemini
                                                             error:&err];
    XCTAssertNil(err);
    XCTAssertEqualObjects(authorsRes[@"current"], @"Gemini");
    NSArray<NSString *> *authors = authorsRes[@"authors"];
    XCTAssertTrue([authors containsObject:@"Gemini"]);
    XCTAssertTrue([authors containsObject:@"Isolde"]);
}

- (void)testCrossAuthorMutationsAreRefusedAndLeaveTargetUntouched {
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    ESRequestScope *gemini = [ESRequestScope scopeWithAuthor:@"Gemini"];
    NSError *err = nil;

    XCTAssertNotNil(([self.archive storeBody:@"Protected Note\n\nOriginal untouched body."
                                    summary:@"Protected note belonging to Isolde."
                                       type:@"note"
                                       tags:@[@{ @"name": @"keep-me", @"kind": @"project" }]
                                      scope:isolde
                                      error:&err]));
    XCTAssertNil(err);

    XCTAssertNotNil([self.archive storeBody:@"Second Protected\n\nTarget note."
                                    summary:@"Second note belonging to Isolde."
                                       type:@"note"
                                       tags:nil
                                      scope:isolde
                                      error:&err]);
    XCTAssertNil(err);

    // Mutating pipelines across authors must fail with scope_violation
    NSDictionary *tagPipe = [self.archive runCLI:@"lfind --author \"Isolde\" | tag \"intrusion\""
                                           scope:gemini
                                           error:&err];
    XCTAssertEqualObjects(tagPipe[@"error"], @"scope_violation", @"Expected scope_violation, got: %@", tagPipe);

    NSDictionary *untagPipe = [self.archive executeOperationNamed:@"archive_cli"
                                                        arguments:@{
                                                            @"expression": @"lfind | untag \"keep-me\"",
                                                            @"author": @"Isolde"
                                                        }
                                                            scope:gemini
                                                            error:&err];
    XCTAssertEqualObjects(untagPipe[@"error"], @"scope_violation", @"Expected scope_violation, got: %@", untagPipe);

    // Direct mutating tools called as Gemini with author:@"Isolde" must not touch Isolde's entries
    NSDictionary *upd = [self.archive executeOperationNamed:@"archive_update"
                                                  arguments:@{
                                                      @"title": @"Protected Note",
                                                      @"body": @"Tampered",
                                                      @"author": @"Isolde"
                                                  }
                                                      scope:gemini
                                                      error:&err];
    XCTAssertEqualObjects(upd[@"status"], @"not_found");

    NSDictionary *erase = [self.archive executeOperationNamed:@"archive_erase"
                                                    arguments:@{ @"title": @"Protected Note", @"author": @"Isolde" }
                                                        scope:gemini
                                                        error:&err];
    XCTAssertEqualObjects(erase[@"status"], @"not_found");

    NSDictionary *tagRes = [self.archive executeOperationNamed:@"archive_tag"
                                                     arguments:@{
                                                         @"title": @"Protected Note",
                                                         @"tags": @[@"intrusion"],
                                                         @"author": @"Isolde"
                                                     }
                                                         scope:gemini
                                                         error:&err];
    XCTAssertEqualObjects(tagRes[@"status"], @"not_found");

    NSDictionary *untagRes = [self.archive executeOperationNamed:@"archive_untag"
                                                       arguments:@{
                                                           @"title": @"Protected Note",
                                                           @"tags": @[@"keep-me"],
                                                           @"author": @"Isolde"
                                                       }
                                                           scope:gemini
                                                           error:&err];
    XCTAssertEqualObjects(untagRes[@"status"], @"not_found");

    NSDictionary *linkRes = [self.archive executeOperationNamed:@"archive_link"
                                                      arguments:@{
                                                          @"sourceTitle": @"Protected Note",
                                                          @"targetTitle": @"Second Protected",
                                                          @"edge": @"hijack"
                                                      }
                                                          scope:gemini
                                                          error:&err];
    XCTAssertEqualObjects(linkRes[@"status"], @"source_not_found");

    // Re-read Isolde's entry and verify completely intact
    NSDictionary *check = [self.archive readTitle:@"Protected Note" author:nil index:nil scope:isolde error:&err];
    XCTAssertNil(err);
    XCTAssertEqualObjects(check[@"title"], @"Protected Note");
    XCTAssertTrue([check[@"body"] containsString:@"Original untouched body."]);
    NSArray<NSString *> *tagNames = [check[@"tags"] valueForKey:@"name"];
    XCTAssertTrue([tagNames containsObject:@"keep-me"]);
    XCTAssertFalse([tagNames containsObject:@"intrusion"]);
}

@end
