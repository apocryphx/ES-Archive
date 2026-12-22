//
//  ESMemoryReadTool.m
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//
//  MCP tool: archive_read
//  "Full content. Includes similar memories with scores and connections."
//  Increments accessCount and updates dateAccessed.
//

#import "ESMemoryReadTool.h"
#import "CDMemory.h"
#import "CDMemoryRevision.h"
#import "CDVector.h"
#import "CDReference.h"
#import "CDMarginalia.h"
#import "CDMemoryLookup.h"
#import "CDTag.h"
#import "ESVectorEngine.h"
#import "ESVectorSearchResult.h"
#import "ESCoreDataStack.h"
#import "ESMemoryToolBase.h"
#import "ESRelativeDate.h"

@implementation ESMemoryReadTool

+ (NSString *)operationName {
    return @"archive_read";
}

+ (NSDictionary *)defaultDefinition {
    return @{
        @"name": @"archive_read",
        @"description": @"Full content. Includes similar entries with scores and connections. When a topic feels familiar — search. You've almost certainly been here before. Previous sessions left breadcrumbs. Follow them.",
        @"annotations": @{
            @"readOnlyHint": @YES,
            @"destructiveHint": @NO
        },
        @"inputSchema": @{
            @"type": @"object",
            @"properties": @{
                @"title": @{@"type": @"string", @"description": @"Entry title."},
                @"author": @{@"type": @"string", @"description": @"Optional author scope to read from another persona's archive (read-only). Defaults to this connection's author."},
                @"index": @{@"description": @"Disambiguation index from ambiguous response.", @"oneOf": @[@{@"type": @"integer"}, @{@"type": @"string"}]}
            },
            @"required": @[@"title"]
        }
    };
}

+ (NSDictionary *)executeWithArguments:(NSDictionary *)arguments
                       persistentStore:(NSPersistentContainer *)store
                                 scope:(ESRequestScope *)scope
                                 error:(NSError **)error {

    NSManagedObjectContext *ctx = store.viewContext;
    NSString *readAuthor = [ESMemoryToolBase readAuthorForScope:scope.author
                                                       explicit:[ESMemoryToolBase stringFromArgs:arguments key:@"author"]];
    CDMemoryLookupResult *lookup = [CDMemoryLookup findScopedMemoryWithTitle:arguments[@"title"]
                                                                scopeAuthor:readAuthor
                                                              disambiguator:nil
                                                                      index:arguments[@"index"]
                                                                    context:ctx];

    if (lookup.status == CDMemoryLookupNotFound) {
        return @{@"status": @"not_found"};
    }

    if (lookup.status == CDMemoryLookupAmbiguous) {
        return @{@"status": @"ambiguous",
                 @"matches": [CDMemoryLookup disambiguationRowsForMatches:lookup.matches]};
    }

    // Found
    CDMemory *memory = lookup.memory;
    // Cross-persona reads are strictly read-only: do not distort another
    // persona's accessCount / dateAccessed (which drive discover modes).
    if ([readAuthor isEqualToString:scope.author]) {
        [memory recordAccess];
        [[ESCoreDataStack shared] saveContext];
        [[ESVectorEngine shared] pushAccessStatsForMemory:memory];
    }

    NSISO8601DateFormatter *df = [CDMemoryLookup sharedFormatter];
    // Comments and references carry their age on the recall ladder ("3 days
    // ago", "Mar 15"; see ESRelativeDate), not an ISO stamp the reader would
    // have to subtract from a "now" it only roughly knows. The entry's own
    // dateCreated / dateModified stay exact: they are data a caller may feed
    // back (a dateCreated override, timeline from/to).
    NSDate *now = [NSDate date];

    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    result[@"title"] = memory.title ?: @"Untitled";
    result[@"author"] = memory.author ?: [CDMemory defaultAuthor];
    result[@"type"] = memory.type ?: @"memory";
    result[@"locked"] = @(memory.locked);
    result[@"private"] = @(memory.private);
    result[@"dateCreated"] = memory.dateCreated ? [df stringFromDate:memory.dateCreated] : @"";
    result[@"dateModified"] = memory.dateModified ? [df stringFromDate:memory.dateModified] : @"";
    result[@"accessCount"] = @(memory.accessCount);
    result[@"revisions"] = @(memory.revisions.count);
    result[@"body"] = memory.body ?: @"";
    if (memory.summary.length > 0) {
        result[@"summary"] = memory.summary;
    }

    // Tags
    NSMutableArray *tags = [NSMutableArray array];
    for (CDTag *tag in memory.tags) {
        [tags addObject:@{
            @"name": tag.name ?: @"",
            @"kind": tag.kind ?: @"thing"
        }];
    }
    result[@"tags"] = tags;

    // References — typed pointers to external sources (no content held here)
    NSSortDescriptor *refSort = [NSSortDescriptor sortDescriptorWithKey:@"dateCreated" ascending:YES];
    NSArray<CDReference *> *sortedRefs = [memory.references sortedArrayUsingDescriptors:@[refSort]];
    NSMutableArray *references = [NSMutableArray array];
    for (CDReference *ref in sortedRefs) {
        NSMutableDictionary *entry = [NSMutableDictionary dictionary];
        entry[@"type"] = ref.type ?: @"";
        if (ref.handle.length)      entry[@"handle"]      = ref.handle;
        if (ref.title.length)       entry[@"title"]       = ref.title;
        if (ref.url.length)         entry[@"url"]         = ref.url;
        if (ref.contentType.length) entry[@"contentType"] = ref.contentType;
        if (ref.note.length)        entry[@"note"]        = ref.note;
        if (ref.bookmark)           entry[@"bookmark"]    = @YES;
        entry[@"author"] = ref.author ?: @"";
        entry[@"date"]   = ref.dateCreated ? ESRelativeDateDescription(ref.dateCreated, now) : @"";
        [references addObject:entry];
    }
    result[@"references"] = references;

    // Comments (marginalia)
    NSSortDescriptor *noteSort = [NSSortDescriptor sortDescriptorWithKey:@"dateCreated" ascending:YES];
    NSArray<CDMarginalia *> *sortedNotes = [memory.marginalia sortedArrayUsingDescriptors:@[noteSort]];
    NSMutableArray *comments = [NSMutableArray array];
    for (CDMarginalia *note in sortedNotes) {
        [comments addObject:@{
            @"body": note.body ?: @"",
            @"author": note.author ?: @"",
            @"date": note.dateCreated ? ESRelativeDateDescription(note.dateCreated, now) : @""
        }];
    }
    result[@"comments"] = comments;

    // Similar memories (vector search), scoped to the read target's vectors so
    // the flare stays inside the archive being read.
    NSMutableSet<NSManagedObjectID *> *scopedVectorIDs = [NSMutableSet set];
    {
        NSFetchRequest *vfetch = [CDMemory fetchRequest];
        vfetch.predicate = [ESMemoryToolBase scopePredicateForAuthor:readAuthor];
        vfetch.includesSubentities = NO;
        vfetch.relationshipKeyPathsForPrefetching = @[@"vector"];
        NSArray<CDMemory *> *scoped = [ctx executeFetchRequest:vfetch error:nil];
        for (CDMemory *sm in scoped) {
            CDVector *sv = [sm vectorForActiveEmbedder];
            if (sv) [scopedVectorIDs addObject:sv.objectID];
        }
    }
    NSArray<ESVectorSearchResult *> *similar = [[ESVectorEngine shared] similarToMemory:memory
                                                                                  limit:5
                                                                       allowedVectorIDs:scopedVectorIDs];
    NSMutableArray *similarOut = [NSMutableArray array];
    for (ESVectorSearchResult *r in similar) {
        if ([r.memory.uuid isEqual:memory.uuid]) continue; // Skip self
        // Rescaled score only — raw cosine is too compressed to be useful
        // at the LLM surface. Internal callers can read rawScore directly.
        // Two decimals, as in the store flare on the same summary-vs-summary
        // scale: seventeen digits are noise to a reader. A decimal number,
        // because a rounded double still serializes as 0.67000000000000004.
        NSString *rounded = [NSString stringWithFormat:@"%.2f", r.score];
        [similarOut addObject:@{
            @"title": r.memory.title ?: @"",
            @"score": [NSDecimalNumber decimalNumberWithString:rounded]
        }];
    }
    result[@"similar"] = similarOut;

    // Connections (graph)
    result[@"connections"] = [memory connectedMemorySummaries];

    [ESMemoryToolBase postAccessNotification:ESMemoryAccessTypeRead
                                   objectIDs:@[memory.objectID]
                                      scores:nil
                                    originID:nil];

    return result;
}

@end
