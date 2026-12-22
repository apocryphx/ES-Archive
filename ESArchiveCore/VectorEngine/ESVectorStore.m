//
//  ESVectorStore.m
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//

#import "ESVectorStore.h"
#import "ESLog.h"
#import <sqlite3.h>
#import <CommonCrypto/CommonDigest.h>

@implementation ESVectorStore {
    sqlite3 *_db;
    dispatch_queue_t _queue;
}

+ (nullable NSURL *)sidecarURLForCoreDataStoreURL:(nullable NSURL *)storeURL {
    if (!storeURL || !storeURL.isFileURL) return nil;
    NSString *path = storeURL.path;
    if (path.length == 0 || [path isEqualToString:@"/dev/null"]) return nil;

    NSURL *dir = storeURL.URLByDeletingLastPathComponent;
    NSString *stem = storeURL.lastPathComponent.stringByDeletingPathExtension;
    if (stem.length == 0) stem = @"Electric_Sheep";
    return [dir URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.vectors.sqlite", stem]];
}

+ (NSData *)contentHashForTitle:(nullable NSString *)title
                        summary:(nullable NSString *)summary {
    NSString *combined = [NSString stringWithFormat:@"%@\x00%@", title ?: @"", summary ?: @""];
    NSData *utf8 = [combined dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(utf8.bytes, (CC_LONG)utf8.length, digest);
    return [NSData dataWithBytes:digest length:CC_SHA256_DIGEST_LENGTH];
}

- (nullable instancetype)initWithURL:(nullable NSURL *)url
                               error:(NSError **)error {
    self = [super init];
    if (!self) return nil;

    _storeURL = [url copy];
    _queue = dispatch_queue_create("com.elarity.esarchivecore.vectorstore", DISPATCH_QUEUE_SERIAL);

    NSString *dbPath = @":memory:";
    if (url && url.isFileURL && url.path.length > 0 && ![url.path isEqualToString:@"/dev/null"]) {
        NSURL *dir = url.URLByDeletingLastPathComponent;
        if (dir) {
            [[NSFileManager defaultManager] createDirectoryAtURL:dir
                                     withIntermediateDirectories:YES
                                                      attributes:nil
                                                           error:nil];
        }
        dbPath = url.path;
    }

    int rc = sqlite3_open_v2(dbPath.UTF8String,
                             &_db,
                             SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
                             NULL);
    if (rc != SQLITE_OK) {
        NSString *msg = _db ? [NSString stringWithUTF8String:sqlite3_errmsg(_db)] : @"sqlite3_open_v2 failed";
        if (_db) { sqlite3_close(_db); _db = NULL; }
        if (error) {
            *error = [NSError errorWithDomain:@"ESVectorStore"
                                         code:rc
                                     userInfo:@{ NSLocalizedDescriptionKey: msg }];
        }
        return nil;
    }

    sqlite3_busy_timeout(_db, 5000);

    const char *schemaSQL =
        "CREATE TABLE IF NOT EXISTS vectors ("
        "  memory_uuid  TEXT PRIMARY KEY,"
        "  embedder_id  TEXT NOT NULL,"
        "  content_hash BLOB NOT NULL,"
        "  dim          INTEGER NOT NULL,"
        "  vector       BLOB NOT NULL,"
        "  updated_at   REAL NOT NULL"
        ");";
    char *errMsg = NULL;
    if (![dbPath isEqualToString:@":memory:"]) {
        sqlite3_exec(_db, "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;", NULL, NULL, NULL);
    }
    rc = sqlite3_exec(_db, schemaSQL, NULL, NULL, &errMsg);
    if (rc != SQLITE_OK) {
        NSString *msg = errMsg ? [NSString stringWithUTF8String:errMsg] : @"schema creation failed";
        sqlite3_free(errMsg);
        sqlite3_close(_db);
        _db = NULL;
        if (error) {
            *error = [NSError errorWithDomain:@"ESVectorStore"
                                         code:rc
                                     userInfo:@{ NSLocalizedDescriptionKey: msg }];
        }
        return nil;
    }

    return self;
}

- (void)dealloc {
    if (_db) {
        sqlite3_close(_db);
        _db = NULL;
    }
}

- (void)close {
    dispatch_sync(_queue, ^{
        if (self->_db) {
            sqlite3_close(self->_db);
            self->_db = NULL;
        }
    });
}

- (NSDictionary<NSString *, NSDictionary<NSString *, id> *> *)loadAllForEmbedderIdentifier:(NSString *)embedderID {
    if (embedderID.length == 0) return @{};
    __block NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *out = [NSMutableDictionary dictionary];
    dispatch_sync(_queue, ^{
        if (!self->_db) return;
        const char *sql = "SELECT memory_uuid, content_hash, dim, vector FROM vectors WHERE embedder_id = ?;";
        sqlite3_stmt *stmt = NULL;
        if (sqlite3_prepare_v2(self->_db, sql, -1, &stmt, NULL) != SQLITE_OK) return;
        sqlite3_bind_text(stmt, 1, embedderID.UTF8String, -1, SQLITE_TRANSIENT);
        while (sqlite3_step(stmt) == SQLITE_ROW) {
            const unsigned char *uuidText = sqlite3_column_text(stmt, 0);
            const void *hashBytes = sqlite3_column_blob(stmt, 1);
            int hashLen = sqlite3_column_bytes(stmt, 1);
            int dim = sqlite3_column_int(stmt, 2);
            const void *vecBytes = sqlite3_column_blob(stmt, 3);
            int vecLen = sqlite3_column_bytes(stmt, 3);
            if (!uuidText || !hashBytes || hashLen <= 0 || !vecBytes || vecLen <= 0 || dim <= 0) continue;

            NSString *uuid = [NSString stringWithUTF8String:(const char *)uuidText];
            NSData *hash = [NSData dataWithBytes:hashBytes length:(NSUInteger)hashLen];
            NSData *vec = [NSData dataWithBytes:vecBytes length:(NSUInteger)vecLen];
            if (uuid.length > 0 && vec.length == (NSUInteger)dim * sizeof(float)) {
                out[uuid] = @{ @"contentHash": hash, @"dim": @(dim), @"vector": vec };
            }
        }
        sqlite3_finalize(stmt);
    });
    return [out copy];
}

- (BOOL)upsertVector:(NSData *)vector
                 dim:(NSUInteger)dim
         contentHash:(NSData *)hash
  embedderIdentifier:(NSString *)embedderID
       forMemoryUUID:(NSString *)uuidString {
    if (!vector || vector.length == 0 || dim == 0 || !hash || hash.length == 0 ||
        embedderID.length == 0 || uuidString.length == 0) {
        return NO;
    }
    __block BOOL ok = NO;
    dispatch_sync(_queue, ^{
        ok = [self _upsertLockedVector:vector dim:dim contentHash:hash embedderID:embedderID uuid:uuidString];
    });
    return ok;
}

- (BOOL)_upsertLockedVector:(NSData *)vector
                        dim:(NSUInteger)dim
                contentHash:(NSData *)hash
                 embedderID:(NSString *)embedderID
                       uuid:(NSString *)uuidString {
    if (!_db) return NO;
    const char *sql =
        "INSERT OR REPLACE INTO vectors (memory_uuid, embedder_id, content_hash, dim, vector, updated_at)"
        " VALUES (?, ?, ?, ?, ?, ?);";
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(_db, sql, -1, &stmt, NULL) != SQLITE_OK) return NO;
    sqlite3_bind_text(stmt, 1, uuidString.UTF8String, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 2, embedderID.UTF8String, -1, SQLITE_TRANSIENT);
    sqlite3_bind_blob(stmt, 3, hash.bytes, (int)hash.length, SQLITE_TRANSIENT);
    sqlite3_bind_int(stmt, 4, (int)dim);
    sqlite3_bind_blob(stmt, 5, vector.bytes, (int)vector.length, SQLITE_TRANSIENT);
    sqlite3_bind_double(stmt, 6, [NSDate timeIntervalSinceReferenceDate]);
    int rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    if (rc != SQLITE_DONE) {
        ESLog(@"[ESVectorStore] upsert failed for %@: %s", uuidString, sqlite3_errmsg(_db));
        return NO;
    }
    return YES;
}

- (void)upsertBatch:(NSArray<NSDictionary<NSString *, id> *> *)rows {
    if (rows.count == 0) return;
    dispatch_sync(_queue, ^{
        if (!self->_db) return;
        sqlite3_exec(self->_db, "BEGIN IMMEDIATE;", NULL, NULL, NULL);
        for (NSDictionary<NSString *, id> *row in rows) {
            NSString *uuid = row[@"uuid"];
            NSString *embedderID = row[@"embedderID"];
            NSData *hash = row[@"contentHash"];
            NSNumber *dimNum = row[@"dim"];
            NSData *vec = row[@"vector"];
            if (!uuid || !embedderID || !hash || !dimNum || !vec) continue;
            [self _upsertLockedVector:vec
                                  dim:dimNum.unsignedIntegerValue
                          contentHash:hash
                           embedderID:embedderID
                                 uuid:uuid];
        }
        sqlite3_exec(self->_db, "COMMIT;", NULL, NULL, NULL);
    });
}

- (BOOL)deleteVectorForMemoryUUID:(NSString *)uuidString {
    if (uuidString.length == 0) return NO;
    __block BOOL ok = NO;
    dispatch_sync(_queue, ^{
        if (!self->_db) return;
        const char *sql = "DELETE FROM vectors WHERE memory_uuid = ?;";
        sqlite3_stmt *stmt = NULL;
        if (sqlite3_prepare_v2(self->_db, sql, -1, &stmt, NULL) != SQLITE_OK) return;
        sqlite3_bind_text(stmt, 1, uuidString.UTF8String, -1, SQLITE_TRANSIENT);
        ok = (sqlite3_step(stmt) == SQLITE_DONE);
        sqlite3_finalize(stmt);
    });
    return ok;
}

- (NSUInteger)deleteAllForEmbedderIdentifier:(nullable NSString *)embedderID {
    __block NSUInteger changes = 0;
    dispatch_sync(_queue, ^{
        if (!self->_db) return;
        if (embedderID.length == 0) {
            if (sqlite3_exec(self->_db, "DELETE FROM vectors;", NULL, NULL, NULL) == SQLITE_OK) {
                changes = (NSUInteger)MAX(0, sqlite3_changes(self->_db));
            }
            return;
        }
        const char *sql = "DELETE FROM vectors WHERE embedder_id = ?;";
        sqlite3_stmt *stmt = NULL;
        if (sqlite3_prepare_v2(self->_db, sql, -1, &stmt, NULL) != SQLITE_OK) return;
        sqlite3_bind_text(stmt, 1, embedderID.UTF8String, -1, SQLITE_TRANSIENT);
        if (sqlite3_step(stmt) == SQLITE_DONE) {
            changes = (NSUInteger)MAX(0, sqlite3_changes(self->_db));
        }
        sqlite3_finalize(stmt);
    });
    return changes;
}

- (NSUInteger)deleteVectorsNotInUUIDSet:(NSSet<NSString *> *)liveUUIDs {
    __block NSUInteger deleted = 0;
    dispatch_sync(_queue, ^{
        if (!self->_db) return;
        NSMutableArray<NSString *> *orphans = [NSMutableArray array];
        const char *selectSQL = "SELECT memory_uuid FROM vectors;";
        sqlite3_stmt *selStmt = NULL;
        if (sqlite3_prepare_v2(self->_db, selectSQL, -1, &selStmt, NULL) != SQLITE_OK) return;
        while (sqlite3_step(selStmt) == SQLITE_ROW) {
            const unsigned char *text = sqlite3_column_text(selStmt, 0);
            if (!text) continue;
            NSString *uuid = [NSString stringWithUTF8String:(const char *)text];
            if (uuid && ![liveUUIDs containsObject:uuid]) {
                [orphans addObject:uuid];
            }
        }
        sqlite3_finalize(selStmt);

        if (orphans.count == 0) return;

        sqlite3_exec(self->_db, "BEGIN IMMEDIATE;", NULL, NULL, NULL);
        const char *delSQL = "DELETE FROM vectors WHERE memory_uuid = ?;";
        sqlite3_stmt *delStmt = NULL;
        if (sqlite3_prepare_v2(self->_db, delSQL, -1, &delStmt, NULL) == SQLITE_OK) {
            for (NSString *uuid in orphans) {
                sqlite3_reset(delStmt);
                sqlite3_bind_text(delStmt, 1, uuid.UTF8String, -1, SQLITE_TRANSIENT);
                if (sqlite3_step(delStmt) == SQLITE_DONE) {
                    deleted += (NSUInteger)MAX(0, sqlite3_changes(self->_db));
                }
            }
            sqlite3_finalize(delStmt);
        }
        sqlite3_exec(self->_db, "COMMIT;", NULL, NULL, NULL);
    });
    return deleted;
}

- (NSUInteger)countForEmbedderIdentifier:(NSString *)embedderID {
    if (embedderID.length == 0) return 0;
    __block NSUInteger count = 0;
    dispatch_sync(_queue, ^{
        if (!self->_db) return;
        const char *sql = "SELECT COUNT(*) FROM vectors WHERE embedder_id = ?;";
        sqlite3_stmt *stmt = NULL;
        if (sqlite3_prepare_v2(self->_db, sql, -1, &stmt, NULL) != SQLITE_OK) return;
        sqlite3_bind_text(stmt, 1, embedderID.UTF8String, -1, SQLITE_TRANSIENT);
        if (sqlite3_step(stmt) == SQLITE_ROW) {
            count = (NSUInteger)MAX(0, sqlite3_column_int64(stmt, 0));
        }
        sqlite3_finalize(stmt);
    });
    return count;
}

@end
