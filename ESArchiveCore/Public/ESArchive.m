//
//  ESArchive.m
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//

#import "ESArchive.h"
#import "ESCoreDataStack.h"
#import "ESWriteGuard.h"
#import "ESVectorEngine.h"
#import "EmbeddingGemmaEmbedder.h"
#import "CDMemory.h"

NSErrorDomain const ESArchiveErrorDomain = @"com.elarity.ESArchiveCore";

@implementation ESArchive

+ (nullable instancetype)archiveWithConfiguration:(ESArchiveConfiguration *)configuration
                                            error:(NSError **)error {
    ESArchiveConfiguration *cfg = [configuration copy] ?: [ESArchiveConfiguration defaultConfiguration];

    [CDMemory setDefaultAuthorOverride:cfg.defaultAuthor];
    [EmbeddingGemmaEmbedder setOverrideModelURL:cfg.embedderModelURL
                               tokenizerJSONURL:cfg.embedderTokenizerURL];

    [[ESVectorEngine shared] cancelPendingVectors];
    NSError *stackError = nil;
    BOOL loaded = [[ESCoreDataStack shared] configureWithConfiguration:cfg error:&stackError];
    if (!loaded) {
        if (error) {
            *error = stackError ?: [NSError errorWithDomain:ESArchiveErrorDomain
                                                       code:ESArchiveErrorStoreLoadFailed
                                                   userInfo:@{ NSLocalizedDescriptionKey: @"Failed to initialize Core Data stack" }];
        }
        return nil;
    }

    ESArchive *archive = [[self alloc] initWithConfiguration:cfg];
    [[ESVectorEngine shared] attachToPersistentContainer:[ESCoreDataStack shared].persistentContainer];
    [archive warmVectorCache];
    return archive;
}

- (instancetype)initWithConfiguration:(ESArchiveConfiguration *)configuration {
    self = [super init];
    if (self) {
        _configuration = [configuration copy];
        _registry = [ESArchiveOperationRegistry sharedRegistry];
    }
    return self;
}

#pragma mark - Dynamic Surface

- (NSArray<ESArchiveOperationDescriptor *> *)descriptorsForProfile:(nullable ESArchiveVoiceProfile *)profile {
    return [self.registry descriptorsForProfile:profile];
}

- (NSArray<ESArchiveOperationDescriptor *> *)descriptorsForProfile:(nullable ESArchiveVoiceProfile *)profile
                                                          override:(nullable ESArchiveDescriptorOverrideBlock)overrideBlock {
    return [self.registry descriptorsForProfile:profile override:overrideBlock];
}

- (nullable NSDictionary<NSString *, id> *)executeOperationNamed:(NSString *)name
                                                       arguments:(nullable NSDictionary<NSString *, id> *)arguments
                                                           scope:(ESRequestScope *)scope
                                                           error:(NSError **)error {
    Class<ESArchiveOperation> opClass = [self.registry operationClassNamed:name];
    if (!opClass) {
        if (error) {
            *error = [NSError errorWithDomain:ESArchiveErrorDomain
                                         code:ESArchiveErrorUnknownOperation
                                     userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Unknown archive operation: %@", name ?: @"(nil)"] }];
        }
        return nil;
    }

    NSDictionary<NSString *, id> *args = arguments ?: @{};
    ESRequestScope *effectiveScope = scope ?: [ESRequestScope scopeWithAuthor:self.configuration.defaultAuthor];
    NSPersistentContainer *store = [ESCoreDataStack shared].persistentContainer;

    __block NSDictionary<NSString *, id> *result = nil;
    __block NSError *opError = nil;
    __block BOOL settled = YES;
    [store.viewContext performBlockAndWait:^{
        // Settle anything left pending from outside this call (read stats,
        // reindex batch, prior failed background save) before running.
        [ESWriteGuard settleContext:store.viewContext toolError:nil error:NULL];
        result = [opClass executeWithArguments:args
                               persistentStore:store
                                         scope:effectiveScope
                                         error:&opError];
        NSError *guardError = nil;
        settled = [ESWriteGuard settleContext:store.viewContext
                                    toolError:opError
                                        error:&guardError];
        if (!settled) {
            opError = guardError;
            result = nil;
        }
    }];

    if (opError && error) {
        *error = opError;
    }
    return result;
}

- (nullable NSString *)executeOperationNamedAsJSON:(NSString *)name
                                         arguments:(nullable NSDictionary<NSString *, id> *)arguments
                                             scope:(ESRequestScope *)scope
                                             error:(NSError **)error {
    NSDictionary<NSString *, id> *result = [self executeOperationNamed:name
                                                             arguments:arguments
                                                                 scope:scope
                                                                 error:error];
    if (!result) return nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:result options:0 error:error];
    if (!data) return nil;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

#pragma mark - Typed Convenience Surface

- (nullable NSDictionary<NSString *, id> *)searchWithQuery:(NSString *)query
                                                     limit:(NSUInteger)limit
                                                     focus:(nullable NSString *)focus
                                                      tags:(nullable NSArray<NSString *> *)tags
                                                     scope:(ESRequestScope *)scope
                                                     error:(NSError **)error {
    NSMutableDictionary *args = [NSMutableDictionary dictionary];
    if (query) args[@"query"] = query;
    if (limit > 0) args[@"limit"] = @(limit);
    if (focus.length > 0) args[@"focus"] = focus;
    if (tags.count > 0) args[@"tags"] = tags;
    return [self executeOperationNamed:@"archive_search" arguments:args scope:scope error:error];
}

- (nullable NSDictionary<NSString *, id> *)readTitle:(NSString *)title
                                              author:(nullable NSString *)author
                                               index:(nullable NSNumber *)index
                                               scope:(ESRequestScope *)scope
                                               error:(NSError **)error {
    NSMutableDictionary *args = [NSMutableDictionary dictionary];
    if (title) args[@"title"] = title;
    if (author.length > 0) args[@"author"] = author;
    if (index) args[@"index"] = index;
    return [self executeOperationNamed:@"archive_read" arguments:args scope:scope error:error];
}

- (nullable NSDictionary<NSString *, id> *)storeBody:(NSString *)body
                                             summary:(nullable NSString *)summary
                                                type:(nullable NSString *)type
                                                tags:(nullable NSArray *)tags
                                               scope:(ESRequestScope *)scope
                                               error:(NSError **)error {
    NSMutableDictionary *args = [NSMutableDictionary dictionary];
    if (body) args[@"body"] = body;
    if (summary.length > 0) args[@"summary"] = summary;
    if (type.length > 0) args[@"type"] = type;
    if (tags.count > 0) args[@"tags"] = tags;
    return [self executeOperationNamed:@"archive_store" arguments:args scope:scope error:error];
}

- (nullable NSDictionary<NSString *, id> *)updateTitle:(NSString *)title
                                                  body:(nullable NSString *)body
                                                append:(BOOL)append
                                               summary:(nullable NSString *)summary
                                                 scope:(ESRequestScope *)scope
                                                 error:(NSError **)error {
    NSMutableDictionary *args = [NSMutableDictionary dictionary];
    if (title) args[@"title"] = title;
    if (body) args[@"body"] = body;
    if (append) args[@"append"] = @YES;
    if (summary.length > 0) args[@"summary"] = summary;
    return [self executeOperationNamed:@"archive_update" arguments:args scope:scope error:error];
}

- (nullable NSDictionary<NSString *, id> *)runCLI:(NSString *)expression
                                            scope:(ESRequestScope *)scope
                                            error:(NSError **)error {
    NSDictionary *args = expression ? @{ @"expression": expression } : @{};
    return [self executeOperationNamed:@"archive_cli" arguments:args scope:scope error:error];
}

#pragma mark - Lifecycle & Maintenance

- (void)warmVectorCache {
    [[ESCoreDataStack shared].viewContext performBlockAndWait:^{
        [[ESVectorEngine shared] reloadVectorCache];
    }];
}

- (BOOL)waitForPendingVectorsWithTimeout:(NSTimeInterval)timeout {
    return [[ESVectorEngine shared] waitForPendingVectorsWithTimeout:timeout];
}

- (void)saveContext {
    [[ESCoreDataStack shared].viewContext performBlockAndWait:^{
        [[ESCoreDataStack shared] saveContext];
    }];
}

@end
