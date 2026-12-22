//
//  ESMemoryAuthorListTool.m
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//
//  MCP tool: archive_author_list
//  Builds a distinct author list directly from CDMemory records.
//  No external dependencies.
//

#import "ESMemoryAuthorListTool.h"
#import "CDMemory.h"

@implementation ESMemoryAuthorListTool

+ (NSString *)operationName {
    return @"archive_author_list";
}

+ (NSDictionary *)defaultDefinition {
    return @{
        @"name": @"archive_author_list",
        @"description": @"List all authors present in the Archive along with this connection's current author scope. Any listed author can be passed to read-only tools via the `author` parameter.",
        @"annotations": @{
            @"readOnlyHint": @YES,
            @"destructiveHint": @NO
        },
        @"inputSchema": @{
            @"type": @"object",
            @"properties": @{}
        }
    };
}


+ (NSDictionary *)executeWithArguments:(NSDictionary *)arguments
                       persistentStore:(NSPersistentContainer *)store
                                 scope:(ESRequestScope *)scope
                                 error:(NSError **)error {

    NSManagedObjectContext *ctx = store.viewContext;
    NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:@"CDMemory"];
    fetch.includesSubentities = NO;
    fetch.resultType = NSDictionaryResultType;
    fetch.propertiesToFetch = @[@"author"];
    fetch.returnsDistinctResults = YES;

    NSError *fetchError = nil;
    NSArray<NSDictionary *> *rows = [ctx executeFetchRequest:fetch error:&fetchError];
    if (fetchError) {
        if (error) *error = fetchError;
        return nil;
    }

    NSMutableSet<NSString *> *authorSet = [NSMutableSet set];
    for (NSDictionary *row in rows) {
        NSString *a = row[@"author"];
        if ([a isKindOfClass:NSString.class] && a.length > 0) {
            [authorSet addObject:a];
        }
    }
    if (scope.author.length > 0) {
        [authorSet addObject:scope.author];
    }

    NSArray<NSString *> *authors = [[authorSet allObjects] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    return @{
        @"current": scope.author ?: @"",
        @"authors": authors,
        @"count": @(authors.count)
    };
}

@end
