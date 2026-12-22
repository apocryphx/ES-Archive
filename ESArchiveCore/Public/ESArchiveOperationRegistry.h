//
//  ESArchiveOperationRegistry.h
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//
//  Discovers all classes conforming to <ESArchiveOperation> via the Objective-C
//  runtime and resolves them into ESArchiveOperationDescriptor objects using an
//  ESArchiveVoiceProfile (and optional programmatic override block).
//

#import <Foundation/Foundation.h>
#import <ESArchiveCore/ESArchiveOperation.h>
#import <ESArchiveCore/ESArchiveOperationDescriptor.h>
#import <ESArchiveCore/ESArchiveVoiceProfile.h>

NS_ASSUME_NONNULL_BEGIN

typedef ESArchiveOperationDescriptor * _Nonnull (^ESArchiveDescriptorOverrideBlock)(ESArchiveOperationDescriptor *descriptor);

@interface ESArchiveOperationRegistry : NSObject

+ (instancetype)sharedRegistry;

/// Sorted list of all discovered canonical operation names.
@property (nonatomic, readonly, copy) NSArray<NSString *> *registeredOperationNames;

/// Lookup an operation class by its canonical name.
- (nullable Class<ESArchiveOperation>)operationClassNamed:(NSString *)name;

/// Resolve a single operation descriptor under `profile` (nil = codeDefaultProfile).
- (nullable ESArchiveOperationDescriptor *)descriptorForOperationNamed:(NSString *)name
                                                               profile:(nullable ESArchiveVoiceProfile *)profile;

/// Resolve all visible operation descriptors for `profile` (respecting include/exclude
/// and schemaStyle). When `profile.includedOperations` is set, its order is preserved;
/// otherwise descriptors are sorted deterministically by operation name.
- (NSArray<ESArchiveOperationDescriptor *> *)descriptorsForProfile:(nullable ESArchiveVoiceProfile *)profile;

/// Same as above with a final programmatic override block (e.g. per-persona tweaks).
- (NSArray<ESArchiveOperationDescriptor *> *)descriptorsForProfile:(nullable ESArchiveVoiceProfile *)profile
                                                          override:(nullable ESArchiveDescriptorOverrideBlock)overrideBlock;

@end

NS_ASSUME_NONNULL_END
