//
//  ESBackupManager.m
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import "ESBackupManager.h"
#import "ESBackupArchive.h"
#import <ESArchiveCore/ESCoreDataStack.h>
#import <ESArchiveCore/ESLog.h>

#import <ESArchiveCore/CDMemory.h>
#import <ESArchiveCore/CDMemoryRevision.h>
#import <ESArchiveCore/CDLink.h>
#import <ESArchiveCore/CDTag.h>
#import <ESArchiveCore/CDMarginalia.h>
#import <ESArchiveCore/CDReference.h>
#import <ESArchiveCore/CDVector.h>
#import <ESArchiveCore/ESVectorEngine.h>

NSString *const ESBackupManagerErrorDomain = @"ESBackupManagerErrorDomain";

@implementation ESBackupRestoreSummary
@end

@implementation ESBackupManager

#pragma mark - Backup

+ (BOOL)writeBackupToURL:(NSURL *)url error:(NSError **)error {
    if (!url) {
        if (error) *error = [self errorWithCode:ESBackupManagerErrorInvalidURL
                                        message:@"Destination URL was nil."];
        return NO;
    }

    NSManagedObjectContext *ctx = ESCoreDataStack.shared.viewContext;

    // Sandbox: if the URL came from NSSavePanel, the file-coordination grant
    // travels with the URL; otherwise begin/end access around the write.
    BOOL usingScope = [url startAccessingSecurityScopedResource];

    __block NSError *fetchErr = nil;
    __block NSArray<CDMemory *> *memories = @[];
    __block NSArray<CDLink   *> *links    = @[];

    [ctx performBlockAndWait:^{
        NSFetchRequest *memFetch = [CDMemory fetchRequest];
        memFetch.includesSubentities = NO;   // CDMemoryRevision rides inside its parent
        NSArray *mems = [ctx executeFetchRequest:memFetch error:&fetchErr];
        if (!fetchErr) memories = mems;

        if (!fetchErr) {
            NSFetchRequest *linkFetch = [CDLink fetchRequest];
            NSArray *lks = [ctx executeFetchRequest:linkFetch error:&fetchErr];
            if (!fetchErr) links = lks;
        }
    }];

    if (fetchErr) {
        if (usingScope) [url stopAccessingSecurityScopedResource];
        if (error) *error = fetchErr;
        return NO;
    }

    ESBackupArchive *archive = [ESBackupArchive new];
    archive.schemaVersion = ESBackupArchiveCurrentSchemaVersion;
    archive.dateCreated   = [NSDate date];
    archive.appVersion    = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    archive.memories      = memories;
    archive.links         = links;

    NSError *encodeErr = nil;
    NSData *data = nil;
    @try {
        data = [NSKeyedArchiver archivedDataWithRootObject:archive
                                     requiringSecureCoding:YES
                                                     error:&encodeErr];
    } @catch (NSException *ex) {
        NSLog(@"💥 [ESBackupManager] Encode exception: %@ — %@\nuserInfo: %@",
              ex.name, ex.reason, ex.userInfo);
        if (!encodeErr) {
            encodeErr = [NSError errorWithDomain:ESBackupManagerErrorDomain
                                            code:ESBackupManagerErrorArchiveWriteFailed
                                        userInfo:@{
                NSLocalizedDescriptionKey: [NSString stringWithFormat:
                    @"Encoder raised %@: %@", ex.name, ex.reason ?: @"(no reason)"]
            }];
        }
    }
    if (!data) {
        NSLog(@"💥 [ESBackupManager] Encode failed: %@\nuserInfo: %@",
              encodeErr.localizedDescription, encodeErr.userInfo);
        if (usingScope) [url stopAccessingSecurityScopedResource];
        if (error) *error = encodeErr ?: [self errorWithCode:ESBackupManagerErrorArchiveWriteFailed
                                                     message:@"NSKeyedArchiver returned no data."];
        return NO;
    }

    NSError *writeErr = nil;
    BOOL wrote = [data writeToURL:url
                          options:NSDataWritingAtomic
                            error:&writeErr];
    if (usingScope) [url stopAccessingSecurityScopedResource];

    if (!wrote) {
        if (error) *error = writeErr ?: [self errorWithCode:ESBackupManagerErrorArchiveWriteFailed
                                                    message:@"Failed to write backup file."];
        return NO;
    }
    return YES;
}

#pragma mark - Restore

+ (nullable ESBackupRestoreSummary *)restoreBackupFromURL:(NSURL *)url
                                                    error:(NSError **)error {
    if (!url) {
        if (error) *error = [self errorWithCode:ESBackupManagerErrorInvalidURL
                                        message:@"Source URL was nil."];
        return nil;
    }

    BOOL usingScope = [url startAccessingSecurityScopedResource];

    NSError *readErr = nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&readErr];
    if (!data) {
        if (usingScope) [url stopAccessingSecurityScopedResource];
        if (error) *error = readErr ?: [self errorWithCode:ESBackupManagerErrorFileAccessDenied
                                                   message:@"Could not read backup file."];
        return nil;
    }

    // Snapshot current store shape so we can diff after decode. Decoding runs
    // synchronously on the main queue — the CD* initWithCoder: implementations
    // upsert directly into ESCoreDataStack.shared.viewContext.
    NSManagedObjectContext *ctx = ESCoreDataStack.shared.viewContext;
    __block NSSet<NSUUID *> *memoryUUIDsBefore = [NSSet set];
    __block NSSet<NSUUID *> *linkUUIDsBefore   = [NSSet set];

    [ctx performBlockAndWait:^{
        memoryUUIDsBefore = [self _uuidSetForEntity:@"CDMemory" includesSubentities:NO inContext:ctx];
        linkUUIDsBefore   = [self _uuidSetForEntity:@"CDLink"   includesSubentities:NO inContext:ctx];
    }];

    NSError *decodeErr = nil;
    ESBackupArchive *archive = nil;
    @try {
        archive = [NSKeyedUnarchiver unarchivedObjectOfClass:ESBackupArchive.class
                                                    fromData:data
                                                       error:&decodeErr];
    } @catch (NSException *ex) {
        NSLog(@"💥 [ESBackupManager] Decode exception: %@ — %@\nuserInfo: %@",
              ex.name, ex.reason, ex.userInfo);
        if (!decodeErr) {
            decodeErr = [NSError errorWithDomain:ESBackupManagerErrorDomain
                                            code:ESBackupManagerErrorArchiveReadFailed
                                        userInfo:@{
                NSLocalizedDescriptionKey: [NSString stringWithFormat:
                    @"Unarchiver raised %@: %@", ex.name, ex.reason ?: @"(no reason)"]
            }];
        }
    }
    if (usingScope) [url stopAccessingSecurityScopedResource];

    if (!archive) {
        NSLog(@"💥 [ESBackupManager] Decode failed: %@\nuserInfo: %@\nfile: %@ (%lu bytes)",
              decodeErr.localizedDescription, decodeErr.userInfo,
              url.lastPathComponent, (unsigned long)data.length);
        if (error) *error = decodeErr ?: [self errorWithCode:ESBackupManagerErrorArchiveReadFailed
                                                     message:@"Backup file is corrupt or not an ES Archive archive."];
        [ctx rollback];
        return nil;
    }

    if (archive.schemaVersion > ESBackupArchiveCurrentSchemaVersion) {
        if (error) *error = [self errorWithCode:ESBackupManagerErrorUnsupportedSchema
                                        message:[NSString stringWithFormat:
                                                 @"Backup was created by a newer version (schema v%d). This build understands up to v%d.",
                                                 archive.schemaVersion, ESBackupArchiveCurrentSchemaVersion]];
        [ctx rollback];
        return nil;
    }

    // Orphan sweep: any CDLink whose source or target is still nil after the
    // memory phase means the referenced memory is in neither the archive nor
    // the pre-existing store. Drop it.
    __block NSUInteger orphanDropped = 0;
    [ctx performBlockAndWait:^{
        for (CDLink *link in archive.links) {
            if (!link.sourceMemory || !link.targetMemory) {
                [ctx deleteObject:link];
                orphanDropped++;
            }
        }
    }];

    // Save. A failure here leaves Core Data dirty — roll back so the store
    // matches what the user saw before the restore attempt.
    __block NSError *saveErr = nil;
    [ctx performBlockAndWait:^{
        if (ctx.hasChanges) {
            if (![ctx save:&saveErr]) {
                [ctx rollback];
            }
        }
    }];

    if (saveErr) {
        if (error) *error = [NSError errorWithDomain:ESBackupManagerErrorDomain
                                                code:ESBackupManagerErrorContextSaveFailed
                                            userInfo:@{
            NSLocalizedDescriptionKey: @"Failed to save restored memories to the store.",
            NSUnderlyingErrorKey: saveErr
        }];
        return nil;
    }

    // Regenerate vectors for memories without one. New inserts have no vector
    // at all; replaced memories had their stale vector deleted in the "replace"
    // branch of CDMemory initWithCoder:. Kept-existing memories retain their
    // vector and are skipped by the nil check.
    __block NSUInteger enqueued = 0;
    [ctx performBlockAndWait:^{
        for (CDMemory *m in archive.memories) {
            if (m.managedObjectContext == nil) continue;
            // Enqueue regeneration if no vector exists for the active embedder.
            // Vectors from other embedders (multi-device sync state) are
            // preserved but don't substitute for an active-embedder vector.
            if ([m vectorForActiveEmbedder] == nil) {
                [[ESVectorEngine shared] enqueueVectorForMemory:m];
                enqueued++;
            }
        }
    }];
    ESLog(@"🔁 [ESBackupManager] Enqueued %lu memories for vector regeneration",
          (unsigned long)enqueued);

    ESBackupRestoreSummary *summary = [ESBackupRestoreSummary new];

    NSUInteger incomingMemCount  = archive.memories.count;
    NSUInteger incomingLinkCount = archive.links.count;

    // A memory counts as "restored" when its UUID did not exist before OR when
    // decode replaced the existing row (which we observe as dateModified moving
    // forward — but simpler here: new-UUIDs vs. overlap-and-newer). To avoid a
    // second pass, approximate: memories whose UUIDs weren't in `before` are new;
    // the rest are "replaced or kept". We refine by comparing dateModified sets.
    __block NSUInteger newMemories    = 0;
    __block NSUInteger replacedOrKept = 0;
    [ctx performBlockAndWait:^{
        for (CDMemory *m in archive.memories) {
            if ([memoryUUIDsBefore containsObject:m.uuid]) {
                replacedOrKept++;
            } else {
                newMemories++;
            }
        }
    }];
    summary.memoriesRestored = newMemories + replacedOrKept; // bulk count surfaced to user
    summary.memoriesSkipped  = 0;                            // refined below if needed

    __block NSUInteger newLinks  = 0;
    __block NSUInteger keptLinks = 0;
    [ctx performBlockAndWait:^{
        for (CDLink *l in archive.links) {
            if (l.managedObjectContext == nil) continue; // deleted by orphan sweep
            if ([linkUUIDsBefore containsObject:l.uuid]) {
                keptLinks++;
            } else {
                newLinks++;
            }
        }
    }];
    summary.linksRestored     = newLinks;
    summary.linksSkipped      = keptLinks;
    summary.linksOrphanDropped = orphanDropped;

    ESLog(@"✅ [ESBackupManager] Restored from %@: memories=%lu (new=%lu overlap=%lu) links=%lu (new=%lu kept=%lu orphan=%lu) total in archive: memories=%lu links=%lu",
          url.lastPathComponent,
          (unsigned long)summary.memoriesRestored,
          (unsigned long)newMemories,
          (unsigned long)replacedOrKept,
          (unsigned long)(summary.linksRestored + summary.linksSkipped),
          (unsigned long)summary.linksRestored,
          (unsigned long)summary.linksSkipped,
          (unsigned long)summary.linksOrphanDropped,
          (unsigned long)incomingMemCount,
          (unsigned long)incomingLinkCount);

    return summary;
}

#pragma mark - JSON Export

static NSString * _Nullable esISOString(NSDate * _Nullable date, NSISO8601DateFormatter *fmt) {
    return date ? [fmt stringFromDate:date] : nil;
}

static NSComparisonResult esCompareByDateThenUUID(NSDate * _Nullable d1, NSUUID * _Nullable u1,
                                                  NSDate * _Nullable d2, NSUUID * _Nullable u2) {
    if (d1 && d2) {
        NSComparisonResult r = [d1 compare:d2];
        if (r != NSOrderedSame) return r;
    } else if (d1 && !d2) {
        return NSOrderedAscending;
    } else if (!d1 && d2) {
        return NSOrderedDescending;
    }
    NSString *s1 = u1.UUIDString ?: @"";
    NSString *s2 = u2.UUIDString ?: @"";
    return [s1 compare:s2];
}

static NSDictionary *esSerializeMemoryForJSON(CDMemory *m, NSISO8601DateFormatter *iso) {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"uuid"]        = m.uuid.UUIDString ?: @"";
    dict[@"title"]       = m.title ?: @"";
    dict[@"body"]        = m.body ?: @"";
    dict[@"author"]      = m.author.length ? m.author : @"Unknown";
    if (m.type.length)    dict[@"type"]    = m.type;
    if (m.summary.length) dict[@"summary"] = m.summary;
    dict[@"locked"]      = @(m.locked);
    dict[@"private"]     = @(m.private);
    dict[@"accessCount"] = @(m.accessCount);
    NSString *created  = esISOString(m.dateCreated, iso);
    NSString *modified = esISOString(m.dateModified, iso);
    NSString *accessed = esISOString(m.dateAccessed, iso);
    if (created)  dict[@"dateCreated"]  = created;
    if (modified) dict[@"dateModified"] = modified;
    if (accessed) dict[@"dateAccessed"] = accessed;

    // Tags (sorted by name)
    NSArray<CDTag *> *sortedTags = [m.tags.allObjects sortedArrayUsingComparator:^NSComparisonResult(CDTag *a, CDTag *b) {
        return [a.name ?: @"" localizedCaseInsensitiveCompare:b.name ?: @""];
    }];
    NSMutableArray<NSDictionary *> *tagsArr = [NSMutableArray arrayWithCapacity:sortedTags.count];
    for (CDTag *tag in sortedTags) {
        if (tag.name.length == 0) continue;
        [tagsArr addObject:@{
            @"name": tag.name,
            @"kind": tag.kind.length ? tag.kind : @"thing",
        }];
    }
    dict[@"tags"] = tagsArr;

    // Marginalia (sorted chronologically)
    NSArray<CDMarginalia *> *sortedMarg = [m.marginalia.allObjects sortedArrayUsingComparator:^NSComparisonResult(CDMarginalia *a, CDMarginalia *b) {
        return esCompareByDateThenUUID(a.dateCreated, a.uuid, b.dateCreated, b.uuid);
    }];
    NSMutableArray<NSDictionary *> *margArr = [NSMutableArray arrayWithCapacity:sortedMarg.count];
    for (CDMarginalia *note in sortedMarg) {
        NSMutableDictionary *nd = [NSMutableDictionary dictionary];
        nd[@"uuid"]   = note.uuid.UUIDString ?: @"";
        nd[@"body"]   = note.body ?: @"";
        if (note.author.length) nd[@"author"] = note.author;
        NSString *ndCreated = esISOString(note.dateCreated, iso);
        if (ndCreated) nd[@"dateCreated"] = ndCreated;
        [margArr addObject:nd];
    }
    dict[@"marginalia"] = margArr;

    // References (sorted chronologically; omit opaque binary bookmark data)
    NSArray<CDReference *> *sortedRefs = [m.references.allObjects sortedArrayUsingComparator:^NSComparisonResult(CDReference *a, CDReference *b) {
        return esCompareByDateThenUUID(a.dateCreated, a.uuid, b.dateCreated, b.uuid);
    }];
    NSMutableArray<NSDictionary *> *refsArr = [NSMutableArray arrayWithCapacity:sortedRefs.count];
    for (CDReference *ref in sortedRefs) {
        NSMutableDictionary *rd = [NSMutableDictionary dictionary];
        rd[@"uuid"] = ref.uuid.UUIDString ?: @"";
        if (ref.type.length)        rd[@"type"]        = ref.type;
        if (ref.handle.length)      rd[@"handle"]      = ref.handle;
        if (ref.title.length)       rd[@"title"]       = ref.title;
        if (ref.url.length)         rd[@"url"]         = ref.url;
        if (ref.contentType.length) rd[@"contentType"] = ref.contentType;
        if (ref.note.length)        rd[@"note"]        = ref.note;
        if (ref.author.length)      rd[@"author"]      = ref.author;
        NSString *rdCreated  = esISOString(ref.dateCreated, iso);
        NSString *rdResolved = esISOString(ref.dateLastResolved, iso);
        if (rdCreated)  rd[@"dateCreated"]      = rdCreated;
        if (rdResolved) rd[@"dateLastResolved"] = rdResolved;
        [refsArr addObject:rd];
    }
    dict[@"references"] = refsArr;

    // Revisions (sorted chronologically)
    NSArray<CDMemoryRevision *> *sortedRevs = [m.revisions.allObjects sortedArrayUsingComparator:^NSComparisonResult(CDMemoryRevision *a, CDMemoryRevision *b) {
        return esCompareByDateThenUUID(a.dateCreated, a.uuid, b.dateCreated, b.uuid);
    }];
    NSMutableArray<NSDictionary *> *revsArr = [NSMutableArray arrayWithCapacity:sortedRevs.count];
    for (CDMemoryRevision *rev in sortedRevs) {
        NSMutableDictionary *rvd = [NSMutableDictionary dictionary];
        rvd[@"uuid"]  = rev.uuid.UUIDString ?: @"";
        rvd[@"title"] = rev.title ?: @"";
        rvd[@"body"]  = rev.body ?: @"";
        if (rev.summary.length) rvd[@"summary"] = rev.summary;
        if (rev.author.length)  rvd[@"author"]  = rev.author;
        if (rev.reason.length)  rvd[@"reason"]  = rev.reason;
        NSString *rvCreated  = esISOString(rev.dateCreated, iso);
        NSString *rvModified = esISOString(rev.dateModified, iso);
        if (rvCreated)  rvd[@"dateCreated"]  = rvCreated;
        if (rvModified) rvd[@"dateModified"] = rvModified;
        [revsArr addObject:rvd];
    }
    dict[@"revisions"] = revsArr;

    return dict;
}

static NSDictionary *esSerializeLinkForJSON(CDLink *l,
                                            NSString * _Nullable srcAuthor,
                                            NSString * _Nullable tgtAuthor,
                                            BOOL includeAuthors,
                                            NSISO8601DateFormatter *iso) {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"uuid"]       = l.uuid.UUIDString ?: @"";
    dict[@"sourceUUID"] = l.sourceMemory.uuid.UUIDString ?: @"";
    dict[@"targetUUID"] = l.targetMemory.uuid.UUIDString ?: @"";
    if (l.edge.length)      dict[@"edge"]      = l.edge;
    if (l.linkType.length)  dict[@"linkType"]  = l.linkType;
    if (l.linkTitle.length) dict[@"linkTitle"] = l.linkTitle;
    if (l.tone.length)      dict[@"tone"]      = l.tone;
    NSString *created = esISOString(l.dateCreated, iso);
    if (created) dict[@"dateCreated"] = created;
    if (includeAuthors) {
        if (srcAuthor.length) dict[@"sourceAuthor"] = srcAuthor;
        if (tgtAuthor.length) dict[@"targetAuthor"] = tgtAuthor;
    }
    return dict;
}

+ (nullable NSData *)jsonExportDataFromContext:(NSManagedObjectContext *)ctx
                                         error:(NSError **)error {
    if (!ctx) {
        if (error) *error = [self errorWithCode:ESBackupManagerErrorArchiveWriteFailed
                                        message:@"Managed object context was nil."];
        return nil;
    }

    __block NSError *fetchErr = nil;
    __block NSDictionary *payload = nil;

    [ctx performBlockAndWait:^{
        NSFetchRequest *memFetch = [CDMemory fetchRequest];
        memFetch.includesSubentities = NO;
        NSArray<CDMemory *> *memories = [ctx executeFetchRequest:memFetch error:&fetchErr];
        if (fetchErr) return;

        NSFetchRequest *linkFetch = [CDLink fetchRequest];
        NSArray<CDLink *> *links = [ctx executeFetchRequest:linkFetch error:&fetchErr];
        if (fetchErr) return;

        NSISO8601DateFormatter *iso = [[NSISO8601DateFormatter alloc] init];
        iso.formatOptions = NSISO8601DateFormatWithInternetDateTime;

        // Sort all memories chronologically so each author bucket is already in order.
        NSArray<CDMemory *> *sortedMemories = [memories sortedArrayUsingComparator:^NSComparisonResult(CDMemory *a, CDMemory *b) {
            return esCompareByDateThenUUID(a.dateCreated, a.uuid, b.dateCreated, b.uuid);
        }];

        NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *memsByAuthor = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *linksByAuthor = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSUUID *, NSString *> *authorByUUID = [NSMutableDictionary dictionaryWithCapacity:sortedMemories.count];

        for (CDMemory *m in sortedMemories) {
            NSString *author = m.author.length ? m.author : @"Unknown";
            if (m.uuid) authorByUUID[m.uuid] = author;
            NSMutableArray *bucket = memsByAuthor[author];
            if (!bucket) {
                bucket = [NSMutableArray array];
                memsByAuthor[author] = bucket;
                linksByAuthor[author] = [NSMutableArray array];
            }
            [bucket addObject:esSerializeMemoryForJSON(m, iso)];
        }

        NSArray<CDLink *> *sortedLinks = [links sortedArrayUsingComparator:^NSComparisonResult(CDLink *a, CDLink *b) {
            return esCompareByDateThenUUID(a.dateCreated, a.uuid, b.dateCreated, b.uuid);
        }];
        NSMutableArray<NSDictionary *> *crossAuthorLinks = [NSMutableArray array];

        for (CDLink *l in sortedLinks) {
            NSUUID *srcID = l.sourceMemory.uuid;
            NSUUID *tgtID = l.targetMemory.uuid;
            NSString *srcAuthor = srcID ? authorByUUID[srcID] : nil;
            NSString *tgtAuthor = tgtID ? authorByUUID[tgtID] : nil;
            if (srcAuthor && tgtAuthor && [srcAuthor isEqualToString:tgtAuthor]) {
                [linksByAuthor[srcAuthor] addObject:esSerializeLinkForJSON(l, srcAuthor, tgtAuthor, NO, iso)];
            } else {
                [crossAuthorLinks addObject:esSerializeLinkForJSON(l, srcAuthor, tgtAuthor, YES, iso)];
            }
        }

        NSMutableDictionary<NSString *, NSDictionary *> *authorsDict = [NSMutableDictionary dictionaryWithCapacity:memsByAuthor.count];
        for (NSString *author in memsByAuthor) {
            authorsDict[author] = @{
                @"memories": memsByAuthor[author],
                @"links":    linksByAuthor[author] ?: @[],
            };
        }

        NSString *appVersion = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"";
        payload = @{
            @"schemaVersion":    @(1),
            @"exportedAt":       [iso stringFromDate:[NSDate date]],
            @"appVersion":       appVersion,
            @"authors":          authorsDict,
            @"crossAuthorLinks": crossAuthorLinks,
        };
    }];

    if (fetchErr) {
        if (error) *error = fetchErr;
        return nil;
    }

    NSError *jsonErr = nil;
    NSJSONWritingOptions opts = NSJSONWritingPrettyPrinted
                              | NSJSONWritingSortedKeys
                              | NSJSONWritingWithoutEscapingSlashes;
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:opts error:&jsonErr];
    if (!data) {
        if (error) *error = jsonErr ?: [self errorWithCode:ESBackupManagerErrorArchiveWriteFailed
                                                   message:@"JSON serialization failed."];
        return nil;
    }
    return data;
}

+ (BOOL)writeJSONExportToURL:(NSURL *)url error:(NSError **)error {
    if (!url) {
        if (error) *error = [self errorWithCode:ESBackupManagerErrorInvalidURL
                                        message:@"Destination URL was nil."];
        return NO;
    }

    BOOL usingScope = [url startAccessingSecurityScopedResource];
    NSError *exportErr = nil;
    NSData *data = [self jsonExportDataFromContext:ESCoreDataStack.shared.viewContext error:&exportErr];
    if (!data) {
        if (usingScope) [url stopAccessingSecurityScopedResource];
        if (error) *error = exportErr;
        return NO;
    }

    NSError *writeErr = nil;
    BOOL wrote = [data writeToURL:url options:NSDataWritingAtomic error:&writeErr];
    if (usingScope) [url stopAccessingSecurityScopedResource];

    if (!wrote) {
        if (error) *error = writeErr ?: [self errorWithCode:ESBackupManagerErrorArchiveWriteFailed
                                                    message:@"Failed to write JSON export file."];
        return NO;
    }
    return YES;
}

#pragma mark - Helpers

+ (NSSet<NSUUID *> *)_uuidSetForEntity:(NSString *)entityName
                   includesSubentities:(BOOL)includesSub
                             inContext:(NSManagedObjectContext *)ctx {
    NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:entityName];
    fetch.includesSubentities = includesSub;
    fetch.resultType = NSDictionaryResultType;
    fetch.propertiesToFetch = @[@"uuid"];

    NSArray *rows = [ctx executeFetchRequest:fetch error:nil] ?: @[];
    NSMutableSet<NSUUID *> *set = [NSMutableSet setWithCapacity:rows.count];
    for (NSDictionary *row in rows) {
        NSUUID *u = row[@"uuid"];
        if ([u isKindOfClass:NSUUID.class]) [set addObject:u];
    }
    return set;
}

+ (NSError *)errorWithCode:(ESBackupManagerErrorCode)code message:(NSString *)message {
    return [NSError errorWithDomain:ESBackupManagerErrorDomain
                               code:code
                           userInfo:@{ NSLocalizedDescriptionKey: message ?: @"" }];
}

@end
