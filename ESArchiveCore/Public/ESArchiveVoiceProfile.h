//
//  ESArchiveVoiceProfile.h
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//
//  Per-LLM prose & curation overlay. Code owns the structural parameter schema
//  (names, types, required fields); a voice profile customizes descriptions,
//  operation visibility, hidden optional parameters, and schema compactness.
//

#import <Foundation/Foundation.h>

@class ESArchiveOperationRegistry;

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, ESArchiveSchemaStyle) {
    /// Preserve full JSON Schema (e.g. oneOf integer|string, min/max) for MCP/Claude.
    ESArchiveSchemaStyleFull       = 0,
    /// Simplify oneOf coercion unions and strip noisy keywords for local/Gemini LLMs.
    ESArchiveSchemaStyleCompactLLM = 1,
};

typedef NS_ENUM(NSInteger, ESArchiveResponseStyle) {
    ESArchiveResponseStyleFull    = 0,
    ESArchiveResponseStyleCompact = 1,
};

@interface ESArchiveVoiceProfile : NSObject <NSCopying>

/// Pure code defaults (no resource overlay, all operations, full schema).
+ (instancetype)codeDefaultProfile;

/// Load a bundled JSON profile by name (e.g. @"default", @"claude", @"gemma4", @"gemini").
+ (nullable instancetype)bundledProfileNamed:(NSString *)name
                                       error:(NSError * _Nullable * _Nullable)error;

/// Load a custom JSON profile from disk. Supports `"extends": "<bundledName>"` inheritance.
+ (nullable instancetype)profileWithContentsOfURL:(NSURL *)url
                                            error:(NSError * _Nullable * _Nullable)error;

/// Build directly from an in-memory dictionary (great for tests or programmatic overrides).
+ (nullable instancetype)profileWithDictionary:(NSDictionary<NSString *, id> *)dictionary
                                          name:(NSString *)name
                                         error:(NSError * _Nullable * _Nullable)error;

@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly) ESArchiveSchemaStyle schemaStyle;
@property (nonatomic, readonly) ESArchiveResponseStyle responseStyle;

/// Optional allowlist of canonical operation names (preserving order). nil = all operations.
@property (nonatomic, readonly, copy, nullable) NSArray<NSString *> *includedOperations;
/// Optional denylist of canonical operation names.
@property (nonatomic, readonly, copy, nullable) NSSet<NSString *> *excludedOperations;

/// Per-tool overrides keyed by canonical operation name:
///   @{ @"description": NSString,
///      @"params": @{ @"paramName": NSString },
///      @"hideParams": @[ @"optionalParamName" ] }
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSDictionary<NSString *, id> *> *toolOverrides;

/// Validate all operation names and parameter keys referenced by this profile against
/// the live ESArchiveOperationRegistry. Missing keys are fine (they fall back to code
/// defaults); unknown/typo keys or attempts to hide required params produce warnings.
- (NSArray<NSString *> *)validateAgainstRegistry:(ESArchiveOperationRegistry *)registry;

@end

NS_ASSUME_NONNULL_END
