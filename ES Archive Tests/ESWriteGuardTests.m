//
//  ESWriteGuardTests.m
//  ES Archive Tests
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//
//  Real save failures on a throwaway store: the file is reopened read-only, or
//  a required value is missing, and Core Data refuses the save.
//

#import <XCTest/XCTest.h>
#import "../ESArchiveCore/CoreData/ESWriteGuard.h"
#import "../ESArchiveCore/CoreData/ESWriteGuard.m"

@interface ESWriteGuardTests : XCTestCase
@property NSURL *directory;
@property NSManagedObjectContext *context;
@end

@implementation ESWriteGuardTests

- (NSManagedObjectModel *)model {
    NSAttributeDescription *(^attribute)(NSString *, NSAttributeType, BOOL) = ^(NSString *name, NSAttributeType type, BOOL optional) {
        NSAttributeDescription *a = [NSAttributeDescription new];
        a.name = name; a.attributeType = type; a.optional = optional;
        return a;
    };
    NSEntityDescription *entry = [NSEntityDescription new];
    entry.name = @"Entry";
    entry.managedObjectClassName = @"NSManagedObject";
    entry.properties = @[ attribute(@"body", NSStringAttributeType, NO),
                          attribute(@"accessCount", NSInteger64AttributeType, YES) ];
    NSManagedObjectModel *model = [NSManagedObjectModel new];
    model.entities = @[ entry ];
    return model;
}

- (NSManagedObjectContext *)openReadOnly:(BOOL)readOnly {
    NSPersistentStoreCoordinator *psc = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:self.model];
    NSError *error = nil;
    XCTAssertNotNil([psc addPersistentStoreWithType:NSSQLiteStoreType configuration:nil
                                                URL:[self.directory URLByAppendingPathComponent:@"t.sqlite"]
                                            options:@{NSReadOnlyPersistentStoreOption: @(readOnly)} error:&error], @"%@", error);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    context.persistentStoreCoordinator = psc;
    return context;
}

- (NSManagedObject *)insertBody:(NSString *)body {
    NSManagedObject *entry = [NSEntityDescription insertNewObjectForEntityForName:@"Entry" inManagedObjectContext:self.context];
    [entry setValue:body forKey:@"body"];
    return entry;
}

- (NSArray<NSString *> *)storedBodies {
    NSManagedObjectContext *fresh = [self openReadOnly:YES];
    NSArray *rows = [fresh executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Entry"] error:NULL];
    return [[rows valueForKey:@"body"] sortedArrayUsingSelector:@selector(compare:)];
}

- (NSManagedObject *)existing {
    return [self.context executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Entry"] error:NULL].firstObject;
}

- (void)setUp {
    self.directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    [NSFileManager.defaultManager createDirectoryAtURL:self.directory withIntermediateDirectories:YES attributes:nil error:NULL];
    self.context = [self openReadOnly:NO];
    [self insertBody:@"kept"];
    XCTAssertTrue([self.context save:NULL]);
}

- (void)tearDown {
    self.context = nil;
    [NSFileManager.defaultManager removeItemAtURL:self.directory error:NULL];
}

- (void)testNothingPendingPasses {
    XCTAssertTrue([ESWriteGuard settleContext:self.context toolError:nil error:NULL]);
}

- (void)testUnsavedChangeIsSaved {
    [self insertBody:@"new"];
    XCTAssertTrue([ESWriteGuard settleContext:self.context toolError:nil error:NULL]);
    XCTAssertEqualObjects(self.storedBodies, (@[@"kept", @"new"]));
}

/// The bug itself: a failed append stayed in the context, was shown by the next
/// read, and was committed by the next good save.
- (void)testFailedSaveIsReportedAndNeverCommittedLater {
    [self existing];
    [self.existing setValue:@"kept\nghost" forKey:@"body"];
    NSManagedObject *invalid = [self insertBody:@"x"];
    [invalid setValue:nil forKey:@"body"];                 // required: the save fails
    NSError *toolError = nil;
    XCTAssertFalse([self.context save:&toolError]);
    NSError *error = nil;
    XCTAssertFalse([ESWriteGuard settleContext:self.context toolError:toolError error:&error]);
    XCTAssertEqualObjects(error, toolError);
    XCTAssertEqualObjects([self.existing valueForKey:@"body"], @"kept");
    [self insertBody:@"later"];
    XCTAssertTrue([self.context save:NULL]);
    XCTAssertEqualObjects(self.storedBodies, (@[@"kept", @"later"]));
}

/// A tool whose save failed silently (comment, tag, reference) must not succeed.
- (void)testSwallowedFailureBecomesAnError {
    self.context = [self openReadOnly:YES];
    [self.existing setValue:@"kept\nghost" forKey:@"body"];
    NSError *error = nil;
    XCTAssertFalse([ESWriteGuard settleContext:self.context toolError:nil error:&error]);
    XCTAssertTrue([error.localizedDescription hasPrefix:@"Not saved:"], @"%@", error);
    XCTAssertFalse(self.context.hasChanges);
    XCTAssertEqualObjects([self.existing valueForKey:@"body"], @"kept");
}

- (void)testFailedInsertAndDeleteAreUndone {
    self.context = [self openReadOnly:YES];
    [self insertBody:@"ghost"];
    [self.context deleteObject:[self.context executeFetchRequest:({
        NSFetchRequest *f = [NSFetchRequest fetchRequestWithEntityName:@"Entry"];
        f.predicate = [NSPredicate predicateWithFormat:@"body == 'kept'"]; f;
    }) error:NULL].firstObject];
    XCTAssertFalse([ESWriteGuard settleContext:self.context toolError:nil error:NULL]);
    XCTAssertFalse(self.context.hasChanges);
    XCTAssertEqualObjects([self.existing valueForKey:@"body"], @"kept");
}

/// A read must still answer when only its access count cannot be written.
- (void)testUnsavableAccessCountDoesNotFailARead {
    self.context = [self openReadOnly:YES];
    [self.existing setValue:@7 forKey:@"accessCount"];
    XCTAssertTrue([ESWriteGuard settleContext:self.context toolError:nil error:NULL]);
    XCTAssertFalse(self.context.hasChanges);
}

@end
