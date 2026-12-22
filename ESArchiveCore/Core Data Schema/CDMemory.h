//
//  CDMemory.h
//  
//
//  Created by Kolja Wawrowsky on 2/28/26.
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>
#import <ESArchiveCore/ESUUIDStampedObject.h>

@class CDLink, CDMemoryRevision, CDTag, CDVector, CDMarginalia, CDReference;

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const CDMemoryErrorDomain;

typedef NS_ENUM(NSInteger, CDMemoryErrorCode) {
    CDMemoryErrorInvalidContext = 3000,
    CDMemoryErrorMissingBody,
    CDMemoryErrorSaveFailed
};


@interface CDMemory : ESUUIDStampedObject <NSSecureCoding>

#pragma mark - Identity

/// The default author stamped on memories, comments, and attachments created
/// through this build when the caller supplies no explicit author. Each app
/// target carries its own identity in its Info.plist under the `ESDefaultAuthor`
/// key ("Claude" for ES Archive MCP, "Isolde" for Isoldes Sheep); this reads it
/// once and caches it, falling back to a neutral "AI" if the key is absent.
+ (NSString *)defaultAuthor;

/// Override the default author (configured by ESArchiveConfiguration). Pass nil to clear.
+ (void)setDefaultAuthorOverride:(nullable NSString *)author;

#pragma mark - Factory

/// Create a new memory. Title is extracted from the first line of body.
+ (nullable CDMemory *)createWithBody:(NSString *)body
                                 type:(nullable NSString *)type
                               locked:(BOOL)locked
                              private:(BOOL)isPrivate
                                 tags:(nullable NSArray<NSDictionary *> *)tagDicts
                              context:(NSManagedObjectContext *)ctx
                                error:(NSError **)error;

#pragma mark - Title Extraction

/// Extract the first line of body as the title. Call before save.
- (void)extractTitleFromBody;

#pragma mark - Access Tracking

/// Increment accessCount, update dateAccessed.
- (void)recordAccess;

#pragma mark - Graph Traversal

- (NSArray<CDLink *> *)outgoingLinks;
- (NSArray<CDLink *> *)incomingLinks;
- (NSArray<NSDictionary *> *)connectedMemorySummaries;

#pragma mark - Vector Generation & Lookup

/// Cached summary embedding vector from the local sidecar index (O(1),
/// does NOT fire a Core Data fault for saved objects).
@property (nonatomic, readonly, nullable) NSData *summaryVector;

/// YES if a summary embedding vector is cached locally for this memory
/// (O(1), does NOT fire a Core Data fault for saved objects).
@property (nonatomic, readonly) BOOL hasSummaryVector;

/// Generate vector embedding from summary text into the local sidecar.
- (void)generateVector;

#pragma mark - Vector Selection (legacy multi-embedder compatibility)

/// Deprecated legacy Core Data lookup — kept only for compatibility.
/// Prefer `memory.summaryVector`.
- (nullable CDVector *)vectorForEmbedderIdentifier:(NSString *)identifier;

/// Deprecated legacy Core Data lookup — kept only for compatibility.
/// Prefer `memory.summaryVector`.
- (nullable CDVector *)vectorForActiveEmbedder;

#pragma mark - Core Data Properties

+ (NSFetchRequest<CDMemory *> *)fetchRequest;

@property (nonatomic) int64_t accessCount;
@property (nullable, nonatomic, copy) NSString *author;
@property (nullable, nonatomic, copy) NSString *body;
@property (nullable, nonatomic, copy) NSDate *dateAccessed;
@property (nullable, nonatomic, copy) NSDate *dateCreated;
@property (nullable, nonatomic, copy) NSDate *dateModified;
@property (nullable, nonatomic, copy) NSString *language;
@property (nonatomic) BOOL locked;
#ifndef __cplusplus
@property (nonatomic) BOOL private;
#endif
@property (nullable, nonatomic, copy) NSString *summary;
@property (nullable, nonatomic, copy) NSString *title;
@property (nullable, nonatomic, copy) NSString *type;
@property (nullable, nonatomic, copy) NSUUID *uuid;
@property (nullable, nonatomic, retain) NSSet<CDMarginalia *> *marginalia;
@property (nullable, nonatomic, retain) NSSet<CDReference *> *references;
@property (nullable, nonatomic, retain) NSSet<CDMemoryRevision *> *revisions;
@property (nullable, nonatomic, retain) NSSet<CDLink *> *sourceLinks;
@property (nullable, nonatomic, retain) NSSet<CDTag *> *tags;
@property (nullable, nonatomic, retain) NSSet<CDLink *> *targetLinks;
@property (nullable, nonatomic, retain) NSSet<CDVector *> *vectors;

@end

@interface CDMemory (CoreDataGeneratedAccessors)

- (void)addMarginaliaObject:(CDMarginalia *)value;
- (void)removeMarginaliaObject:(CDMarginalia *)value;
- (void)addMarginalia:(NSSet<CDMarginalia *> *)values;
- (void)removeMarginalia:(NSSet<CDMarginalia *> *)values;

- (void)addReferencesObject:(CDReference *)value;
- (void)removeReferencesObject:(CDReference *)value;
- (void)addReferences:(NSSet<CDReference *> *)values;
- (void)removeReferences:(NSSet<CDReference *> *)values;

- (void)addRevisionsObject:(CDMemoryRevision *)value;
- (void)removeRevisionsObject:(CDMemoryRevision *)value;
- (void)addRevisions:(NSSet<CDMemoryRevision *> *)values;
- (void)removeRevisions:(NSSet<CDMemoryRevision *> *)values;

- (void)addSourceLinksObject:(CDLink *)value;
- (void)removeSourceLinksObject:(CDLink *)value;
- (void)addSourceLinks:(NSSet<CDLink *> *)values;
- (void)removeSourceLinks:(NSSet<CDLink *> *)values;

- (void)addTagsObject:(CDTag *)value;
- (void)removeTagsObject:(CDTag *)value;
- (void)addTags:(NSSet<CDTag *> *)values;
- (void)removeTags:(NSSet<CDTag *> *)values;

- (void)addTargetLinksObject:(CDLink *)value;
- (void)removeTargetLinksObject:(CDLink *)value;
- (void)addTargetLinks:(NSSet<CDLink *> *)values;
- (void)removeTargetLinks:(NSSet<CDLink *> *)values;

- (void)addVectorsObject:(CDVector *)value;
- (void)removeVectorsObject:(CDVector *)value;
- (void)addVectors:(NSSet<CDVector *> *)values;
- (void)removeVectors:(NSSet<CDVector *> *)values;

@end

NS_ASSUME_NONNULL_END

