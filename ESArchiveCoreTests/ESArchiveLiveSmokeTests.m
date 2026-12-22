//
//  ESArchiveLiveSmokeTests.m
//  ESArchiveCoreTests
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//
//  Opt-in Tier 3 smoke test against the live CloudKit store under the
//  "Testing" persona. Skipped by default; enable with ES_LIVE_SMOKE_TEST=1
//  (and optionally ES_LIVE_SMOKE_STORE_PATH=/path/to/Electric_Sheep.sqlite).
//
//  Safety rules:
//  - Uses the "Testing" persona exclusively.
//  - Creates NO tags (CDTag is global across personas).
//  - Never runs archive_maintenance or touches any other persona.
//  - Erases its uniquely titled entry in @finally.
//

#import <XCTest/XCTest.h>
@import ESArchiveCore;

@interface ESArchiveLiveSmokeTests : XCTestCase
@end

@implementation ESArchiveLiveSmokeTests

- (void)testLiveCloudKitRoundTripUnderTestingPersona {
    NSString *flag = NSProcessInfo.processInfo.environment[@"ES_LIVE_SMOKE_TEST"];
    if (![flag isEqualToString:@"1"]) {
        XCTSkip(@"Opt-in live smoke test; set ES_LIVE_SMOKE_TEST=1 to run against the live store under the 'Testing' persona.");
    }

    NSError *err = nil;
    ESArchiveConfiguration *cfg = [ESArchiveConfiguration defaultConfiguration];
    cfg.storeMode = ESArchiveStoreModeCloudKit;
    cfg.cloudKitContainerIdentifier = @"iCloud.com.elarity.electric-sheep";
    cfg.defaultAuthor = @"Testing";

    NSString *customPath = NSProcessInfo.processInfo.environment[@"ES_LIVE_SMOKE_STORE_PATH"];
    if (customPath.length > 0) {
        cfg.storeURL = [NSURL fileURLWithPath:customPath.stringByExpandingTildeInPath];
    }

    ESArchive *archive = [ESArchive archiveWithConfiguration:cfg error:&err];
    XCTAssertNotNil(archive, @"Failed to open live CloudKit store: %@", err);

    ESRequestScope *testing = [ESRequestScope scopeWithAuthor:@"Testing"];
    NSString *title = [NSString stringWithFormat:@"ESArchiveCore Live Smoke %@", NSUUID.UUID.UUIDString];

    @try {
        NSString *body = [NSString stringWithFormat:@"%@\n\nLive CloudKit smoke entry.", title];
        NSDictionary *stored = [archive storeBody:body
                                          summary:@"Temporary live smoke test entry for ESArchiveCore."
                                             type:@"note"
                                             tags:nil
                                            scope:testing
                                            error:&err];
        XCTAssertEqualObjects(stored[@"status"], @"created", @"%@", err);

        NSDictionary *read = [archive readTitle:title author:nil index:nil scope:testing error:&err];
        XCTAssertEqualObjects(read[@"title"], title, @"%@", err);

        NSDictionary *updated = [archive updateTitle:title
                                                body:@"Updated smoke line."
                                              append:YES
                                             summary:nil
                                               scope:testing
                                               error:&err];
        XCTAssertEqualObjects(updated[@"status"], @"updated", @"%@", err);

        XCTAssertTrue([archive waitForPendingVectorsWithTimeout:20.0]);

        NSDictionary *search = [archive searchWithQuery:@"temporary live smoke test ESArchiveCore"
                                                  limit:5
                                                  focus:@"day"
                                                   tags:nil
                                                  scope:testing
                                                  error:&err];
        XCTAssertNotNil(search, @"%@", err);
        NSArray *titles = [search[@"results"] valueForKey:@"title"];
        XCTAssertTrue([titles containsObject:title], @"Expected live smoke entry in search results: %@", search);
    } @finally {
        NSError *eraseErr = nil;
        NSDictionary *erased = [archive executeOperationNamed:@"archive_erase"
                                                    arguments:@{ @"title": title }
                                                        scope:testing
                                                        error:&eraseErr];
        XCTAssertEqualObjects(erased[@"status"], @"erased", @"Failed to clean up live smoke entry '%@': %@", title, eraseErr);
        [archive saveContext];
    }
}

@end
