//
//  ESArchiveConfiguration.h
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, ESArchiveStoreMode) {
    /// Local SQLite store via NSPersistentContainer (no CloudKit sync).
    ESArchiveStoreModeLocalSQLite = 0,
    /// CloudKit-backed store via NSPersistentCloudKitContainer.
    ESArchiveStoreModeCloudKit    = 1,
    /// Ephemeral in-memory SQLite store (/dev/null) for unit tests and previews.
    ESArchiveStoreModeInMemory    = 2,
};

@interface ESArchiveConfiguration : NSObject <NSCopying>

/// Local SQLite configuration with sensible defaults (lazy embedder, defaultAuthor nil -> Info.plist ESDefaultAuthor or @"AI").
+ (instancetype)defaultConfiguration;

/// Ephemeral in-memory configuration for tests.
+ (instancetype)inMemoryConfiguration;

/// Persistence backing mode. Default: ESArchiveStoreModeLocalSQLite.
@property (nonatomic) ESArchiveStoreMode storeMode;

/// Store file URL for LocalSQLite (optional override for CloudKit; ignored for InMemory).
/// When nil in LocalSQLite mode, defaults to Application Support/ESArchiveCore/Electric_Sheep.sqlite.
/// When nil in CloudKit mode, uses Core Data's default container URL (preserving App Store installs).
@property (nonatomic, copy, nullable) NSURL *storeURL;

/// Optional CloudKit container identifier when storeMode == ESArchiveStoreModeCloudKit.
/// When nil/empty, app entitlements drive the container identifier.
@property (nonatomic, copy, nullable) NSString *cloudKitContainerIdentifier;

/// Fallback author override when ESRequestScope is created with nil/empty author.
/// Default nil (falls back to mainBundle Info.plist `ESDefaultAuthor`, then @"AI").
@property (nonatomic, copy, nullable) NSString *defaultAuthor;

/// Optional override URL for EmbeddingGemmaEncoder.{mlmodelc,mlpackage}.
/// When nil, loaded from ESArchiveCore.framework's bundle (falling back to mainBundle).
@property (nonatomic, copy, nullable) NSURL *embedderModelURL;

/// Optional override URL for embeddinggemma.tokenizer.json.
/// When nil, loaded alongside embedderModelURL or from ESArchiveCore.framework's bundle.
@property (nonatomic, copy, nullable) NSURL *embedderTokenizerURL;

/// Defer loading EmbeddingGemma until the first semantic operation. Default YES.
@property (nonatomic) BOOL lazyLoadEmbedder;

@end

NS_ASSUME_NONNULL_END
