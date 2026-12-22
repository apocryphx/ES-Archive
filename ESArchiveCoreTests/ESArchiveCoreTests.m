//
//  ESArchiveCoreTests.m
//  ESArchiveCoreTests
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//

#import <XCTest/XCTest.h>
@import ESArchiveCore;

@interface ESArchiveCoreTests : XCTestCase
@property (nonatomic, strong) ESArchive *archive;
@end

@implementation ESArchiveCoreTests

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

#pragma mark - 1. Dynamic Operation Discovery

- (void)testOperationDiscoveryFindsAll22Operations {
    NSArray<NSString *> *names = self.archive.registry.registeredOperationNames;
    XCTAssertEqual(names.count, (NSUInteger)22, @"Expected 22 dynamically discovered operations, got %lu: %@",
                   (unsigned long)names.count, names);
    XCTAssertTrue([names containsObject:@"archive_search"]);
    XCTAssertTrue([names containsObject:@"archive_read"]);
    XCTAssertTrue([names containsObject:@"archive_store"]);
    XCTAssertTrue([names containsObject:@"archive_update"]);
    XCTAssertTrue([names containsObject:@"archive_cli"]);
    XCTAssertTrue([names containsObject:@"archive_link"]);
}

#pragma mark - 2. Voice Profiles & Schema Enforcement

- (void)testBundledVoiceProfilesLoadAndValidateCleanly {
    for (NSString *profileName in @[ @"default", @"claude", @"gemma4", @"gemma4-npu", @"gemini" ]) {
        NSError *err = nil;
        ESArchiveVoiceProfile *profile = [ESArchiveVoiceProfile bundledProfileNamed:profileName error:&err];
        XCTAssertNotNil(profile, @"Profile '%@' failed to load: %@", profileName, err);
        XCTAssertNil(err);

        NSArray<NSString *> *warnings = [profile validateAgainstRegistry:self.archive.registry];
        XCTAssertEqual(warnings.count, (NSUInteger)0, @"Profile '%@' had validation warnings: %@",
                       profileName, warnings);
    }

    // Verify gemma4 curation + compact schema + hidden optional param
    ESArchiveVoiceProfile *gemma4 = [ESArchiveVoiceProfile bundledProfileNamed:@"gemma4" error:nil];
    NSArray<ESArchiveOperationDescriptor *> *gemmaDescs = [self.archive descriptorsForProfile:gemma4];
    XCTAssertEqual(gemmaDescs.count, (NSUInteger)6);
    XCTAssertEqualObjects(gemmaDescs[0].name, @"archive_search");
    XCTAssertEqualObjects(gemmaDescs[1].name, @"archive_read");

    // CompactLLM collapses oneOf on archive_search.limit into a plain integer type
    NSDictionary *searchProps = gemmaDescs[0].parameterSchema[@"properties"];
    NSDictionary *limitProp = searchProps[@"limit"];
    XCTAssertEqualObjects(limitProp[@"type"], @"integer");
    XCTAssertNil(limitProp[@"oneOf"], @"CompactLLM schema should collapse oneOf");

    // gemma4 hides optional `author` on archive_read while preserving required `title`
    NSDictionary *readProps = gemmaDescs[1].parameterSchema[@"properties"];
    XCTAssertNil(readProps[@"author"]);
    XCTAssertNotNil(readProps[@"title"]);

    // claude keeps full 22 tools and preserves oneOf
    ESArchiveVoiceProfile *claude = [ESArchiveVoiceProfile bundledProfileNamed:@"claude" error:nil];
    NSArray<ESArchiveOperationDescriptor *> *claudeDescs = [self.archive descriptorsForProfile:claude];
    XCTAssertEqual(claudeDescs.count, (NSUInteger)22);
    ESArchiveOperationDescriptor *claudeSearch =
        [self.archive.registry descriptorForOperationNamed:@"archive_search" profile:claude];
    XCTAssertNotNil(claudeSearch.parameterSchema[@"properties"][@"limit"][@"oneOf"]);
}

- (void)testVoiceProfileValidationCatchesTyposAndEnforcesRequiredParams {
    NSDictionary *badProfileDict = @{
        @"name": @"broken-test",
        @"include": @[ @"archive_read", @"archive_nonexistent" ],
        @"tools": @{
            @"archive_read": @{
                @"description": @"Custom read description.",
                @"params": @{ @"bogus_param": @"Does not exist." },
                @"hideParams": @[ @"title" ] // required — must NOT be hidden!
            }
        }
    };
    NSError *err = nil;
    ESArchiveVoiceProfile *profile = [ESArchiveVoiceProfile profileWithDictionary:badProfileDict
                                                                             name:@"broken-test"
                                                                            error:&err];
    XCTAssertNotNil(profile);
    NSArray<NSString *> *warnings = [profile validateAgainstRegistry:self.archive.registry];
    XCTAssertEqual(warnings.count, (NSUInteger)3, @"Expected 3 validation warnings, got: %@", warnings);

    // Schema contract is enforced even when the profile tries to hide a required parameter
    ESArchiveOperationDescriptor *readDesc =
        [self.archive.registry descriptorForOperationNamed:@"archive_read" profile:profile];
    XCTAssertEqualObjects(readDesc.operationDescription, @"Custom read description.");
    XCTAssertNotNil(readDesc.parameterSchema[@"properties"][@"title"],
                    @"Required parameter 'title' must never be removed by a profile");
}

#pragma mark - 3. CRUD, Revisions, Tags, Links & Pipeline CLI

- (void)testCRUDRevisionsTagsLinksAndPipelineCLI {
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    NSError *err = nil;

    // Store two entries via typed convenience API (line 1 = title)
    NSDictionary *s1 = [self.archive storeBody:@"Palimpsest Notes\n\nInitial observation on kRaw memory."
                                       summary:@"Initial observation on Palimpsest kRaw memory."
                                          type:@"note"
                                          tags:@[ @{ @"name": @"palimpsest", @"kind": @"project" } ]
                                         scope:isolde
                                         error:&err];
    XCTAssertNotNil(s1, @"store 1 failed: %@", err);
    XCTAssertEqualObjects(s1[@"status"], @"created");

    NSDictionary *s2 = [self.archive storeBody:@"Apertura Architecture\n\nPure Obj-C framework over MLX."
                                       summary:@"Overview of Apertura's Objective-C framework design."
                                          type:@"reference"
                                          tags:@[ @{ @"name": @"apertura", @"kind": @"project" } ]
                                         scope:isolde
                                         error:&err];
    XCTAssertNotNil(s2, @"store 2 failed: %@", err);

    // Update entry 1 (replace creates a revision)
    NSDictionary *upd = [self.archive updateTitle:@"Palimpsest Notes"
                                             body:@"Palimpsest Notes\n\nUpdated observation after L41 probe."
                                           append:NO
                                          summary:@"Updated Palimpsest kRaw memory observation."
                                            scope:isolde
                                            error:&err];
    XCTAssertNotNil(upd, @"update failed: %@", err);
    XCTAssertEqualObjects(upd[@"status"], @"updated");

    // Link entry 1 -> entry 2 via dynamic dispatch
    NSDictionary *lnk = [self.archive executeOperationNamed:@"archive_link"
                                                  arguments:@{
                                                      @"sourceTitle": @"Palimpsest Notes",
                                                      @"targetTitle": @"Apertura Architecture",
                                                      @"edge": @"extends"
                                                  }
                                                      scope:isolde
                                                      error:&err];
    XCTAssertNotNil(lnk, @"link failed: %@", err);

    // Read entry 1 back and verify updated body, revision count, and connection
    NSDictionary *rd = [self.archive readTitle:@"Palimpsest Notes" author:nil index:nil scope:isolde error:&err];
    XCTAssertNotNil(rd, @"read failed: %@", err);
    XCTAssertTrue([rd[@"body"] containsString:@"L41 probe"]);
    XCTAssertEqualObjects(rd[@"revisions"], @1);
    NSArray *connections = rd[@"connections"];
    XCTAssertEqual(connections.count, (NSUInteger)1);

    // Run pipeline CLI via typed convenience API
    NSDictionary *cli = [self.archive runCLI:@"lfind | wc" scope:isolde error:&err];
    XCTAssertNotNil(cli, @"cli failed: %@", err);

    // Verify JSON serialization helper
    NSString *json = [self.archive executeOperationNamedAsJSON:@"archive_tags"
                                                     arguments:@{ @"mode": @"list" }
                                                         scope:isolde
                                                         error:&err];
    XCTAssertNotNil(json, @"executeOperationNamedAsJSON failed: %@", err);
    XCTAssertTrue([[json lowercaseString] containsString:@"palimpsest"], @"Unexpected tags JSON: %@", json);
}

#pragma mark - 4. Persona Author Scoping

- (void)testPersonaAuthorScopingIsolation {
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    ESRequestScope *gemini = [ESRequestScope scopeWithAuthor:@"Gemini"];
    NSError *err = nil;

    [self.archive storeBody:@"Isolde Secret\n\nOnly Isolde should see this."
                    summary:@"Private note for Isolde."
                       type:@"note"
                       tags:nil
                      scope:isolde
                      error:&err];
    XCTAssertNil(err);

    NSDictionary *byIsolde = [self.archive readTitle:@"Isolde Secret" author:nil index:nil scope:isolde error:&err];
    XCTAssertEqualObjects(byIsolde[@"title"], @"Isolde Secret");

    NSDictionary *byGemini = [self.archive readTitle:@"Isolde Secret" author:nil index:nil scope:gemini error:&err];
    XCTAssertEqualObjects(byGemini[@"status"], @"not_found",
                          @"Persona 'Gemini' must not read persona 'Isolde' entries");
}

#pragma mark - Pipeline cat by title

// The executor seeds the first stage with the persona's whole population, and
// cat used to return that before looking at its title, so `cat "Title"` dumped
// every entry.
- (void)testPipelineCatReadsTheTitledEntryOnly {
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    ESRequestScope *gemini = [ESRequestScope scopeWithAuthor:@"Gemini"];
    for (NSString *body in @[ @"Alpha\n\nAlpha body.", @"Beta\n\nBeta body.",
                              @"Twin\n\nFirst twin.", @"Twin\n\nSecond twin." ]) {
        NSError *err = nil;
        NSDictionary *stored = [self.archive storeBody:body summary:body type:@"note" tags:nil scope:isolde error:&err];
        XCTAssertEqualObjects(stored[@"status"], @"created", @"%@", err);
    }
    NSDictionary *(^cli)(NSString *, ESRequestScope *) = ^(NSString *expression, ESRequestScope *scope) {
        return [self.archive runCLI:expression scope:scope error:nil];
    };
    NSArray *(^titles)(NSDictionary *) = ^(NSDictionary *response) {
        return [response[@"results"] valueForKey:@"title"];
    };

    NSDictionary *one = cli(@"cat \"Alpha\"", isolde);
    XCTAssertEqualObjects(titles(one), @[ @"Alpha" ]);
    XCTAssertTrue([[one[@"results"] firstObject][@"body"] containsString:@"Alpha body."]);
    XCTAssertEqualObjects(titles(cli(@"cat \"aLPHA\"", isolde)), @[ @"Alpha" ], @"case must not matter");

    // Shared title: every match, oldest first; --index picks one.
    XCTAssertEqualObjects(titles(cli(@"cat \"Twin\"", isolde)), (@[ @"Twin", @"Twin" ]));
    NSDictionary *second = cli(@"cat \"Twin\" --index 1", isolde);
    XCTAssertEqualObjects(titles(second), @[ @"Twin" ]);
    XCTAssertTrue([[second[@"results"] firstObject][@"body"] containsString:@"Second twin."]);

    // Piped cat reads the population, unless it is given a title of its own.
    XCTAssertEqualObjects(titles(cli(@"grep \"Beta\" --title | cat", isolde)), @[ @"Beta" ]);
    XCTAssertEqualObjects(titles(cli(@"grep \"Beta\" --title | cat \"Alpha\"", isolde)), @[ @"Alpha" ]);

    // Unknown titles, and another persona's, read as missing.
    for (NSDictionary *missing in @[ cli(@"cat \"No such entry\"", isolde) ?: @{}, cli(@"cat \"Alpha\"", gemini) ?: @{} ]) {
        XCTAssertEqualObjects(missing[@"error"], @"apply_failed", @"%@", missing);
        XCTAssertNil(missing[@"results"]);
    }
}

#pragma mark - 5. Bundled EmbeddingGemma Semantic Search

- (void)testBundledEmbeddingGemmaSemanticSearch {
    ESRequestScope *isolde = [ESRequestScope scopeWithAuthor:@"Isolde"];
    NSError *err = nil;

    [self.archive storeBody:@"Metal Shader Dispatch\n\nOptimizing GPU threadgroup memory and SIMD matrix kernels."
                    summary:@"GPU kernel optimization with Metal threadgroup memory and SIMD matmul."
                       type:@"reference"
                       tags:nil
                      scope:isolde
                      error:&err];
    XCTAssertNil(err);

    [self.archive storeBody:@"Sourdough Bread Recipe\n\nFerment flour, water, and wild yeast starter overnight."
                    summary:@"Artisan sourdough baking guide using wild yeast fermentation."
                       type:@"note"
                       tags:nil
                      scope:isolde
                      error:&err];
    XCTAssertNil(err);

    // Wait for async EmbeddingGemma vector generation + cache update
    XCTAssertTrue([self.archive waitForPendingVectorsWithTimeout:15.0],
                  @"Timed out waiting for EmbeddingGemma vector generation");

    // Run semantic search using bundled EmbeddingGemmaEncoder.mlmodelc + embeddinggemma.tokenizer.json
    NSDictionary *res = [self.archive searchWithQuery:@"GPU matrix multiplication performance"
                                                limit:5
                                                focus:@"none"
                                                 tags:nil
                                                scope:isolde
                                                error:&err];
    XCTAssertNotNil(res, @"search failed: %@", err);
    NSArray<NSDictionary *> *results = res[@"results"];
    XCTAssertGreaterThanOrEqual(results.count, (NSUInteger)2, @"Expected ranked semantic results, got: %@", res);
    XCTAssertEqualObjects(results.firstObject[@"title"], @"Metal Shader Dispatch",
                          @"Expected Metal Shader Dispatch to rank #1, got: %@", results);
}

@end
