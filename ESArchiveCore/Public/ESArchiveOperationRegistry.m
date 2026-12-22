//
//  ESArchiveOperationRegistry.m
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//

#import "ESArchiveOperationRegistry.h"
#import <objc/runtime.h>

@implementation ESArchiveOperationRegistry {
    NSDictionary<NSString *, Class<ESArchiveOperation>> *_operationsByName;
    NSArray<NSString *> *_sortedNames;
}

+ (instancetype)sharedRegistry {
    static ESArchiveOperationRegistry *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[self alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [self discoverOperations];
    }
    return self;
}

- (void)discoverOperations {
    NSMutableDictionary<NSString *, Class<ESArchiveOperation>> *map = [NSMutableDictionary dictionary];
    int count = objc_getClassList(NULL, 0);
    if (count > 0) {
        Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
        if (classes) {
            count = objc_getClassList(classes, count);
            for (int i = 0; i < count; i++) {
                Class cls = classes[i];
                if (class_conformsToProtocol(cls, @protocol(ESArchiveOperation))) {
                    Class<ESArchiveOperation> opClass = cls;
                    NSString *name = [opClass operationName];
                    if (name.length > 0) {
                        map[name] = opClass;
                    }
                }
            }
            free(classes);
        }
    }
    _operationsByName = [map copy];
    _sortedNames = [[map.allKeys sortedArrayUsingSelector:@selector(compare:)] copy];
}

- (NSArray<NSString *> *)registeredOperationNames {
    return _sortedNames;
}

- (nullable Class<ESArchiveOperation>)operationClassNamed:(NSString *)name {
    if (name.length == 0) return nil;
    return _operationsByName[name];
}

#pragma mark - Schema Compacting (Gemma-4 / Gemini API safe)

/// Recursively simplifies a JSON Schema property node for compact LLM consumption:
/// - Collapses `oneOf` coercion unions like `[{"type":"integer","minimum":1}, {"type":"string"}]`
///   to the primary typed branch (e.g. `{"type":"integer"}`).
/// - Strips noisy/unsupported keywords (`$schema`, `additionalProperties`, `title`,
///   `minimum`, `maximum`, `default`).
+ (NSDictionary<NSString *, id> *)compactSchemaNode:(NSDictionary<NSString *, id> *)node {
    NSMutableDictionary<NSString *, id> *out = [NSMutableDictionary dictionary];

    // Collapse oneOf coercion union (e.g. integer|string) into its primary non-string type
    // or first typed branch, preserving description.
    if ([node[@"oneOf"] isKindOfClass:NSArray.class]) {
        NSArray *branches = node[@"oneOf"];
        NSDictionary *chosen = nil;
        for (id b in branches) {
            if ([b isKindOfClass:NSDictionary.class] && [b[@"type"] isKindOfClass:NSString.class]) {
                chosen = b;
                if (![b[@"type"] isEqualToString:@"string"]) break; // prefer integer/boolean/array
            }
        }
        if (chosen) {
            out[@"type"] = chosen[@"type"];
            if (chosen[@"items"]) {
                out[@"items"] = [chosen[@"items"] isKindOfClass:NSDictionary.class]
                    ? [self compactSchemaNode:chosen[@"items"]]
                    : chosen[@"items"];
            }
            if (chosen[@"enum"]) out[@"enum"] = chosen[@"enum"];
        }
    }

    static NSSet<NSString *> *sStrippedKeys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sStrippedKeys = [NSSet setWithArray:@[
            @"$schema", @"additionalProperties", @"title", @"default",
            @"minimum", @"maximum", @"minItems", @"maxItems", @"oneOf"
        ]];
    });

    [node enumerateKeysAndObjectsUsingBlock:^(NSString *key, id value, BOOL *stop) {
        if ([sStrippedKeys containsObject:key]) return;
        if ([key isEqualToString:@"properties"] && [value isKindOfClass:NSDictionary.class]) {
            NSMutableDictionary *cleanProps = [NSMutableDictionary dictionary];
            [(NSDictionary *)value enumerateKeysAndObjectsUsingBlock:^(NSString *pKey, id pVal, BOOL *pStop) {
                cleanProps[pKey] = [pVal isKindOfClass:NSDictionary.class]
                    ? [self compactSchemaNode:pVal]
                    : pVal;
            }];
            out[key] = [cleanProps copy];
        } else if ([key isEqualToString:@"items"] && [value isKindOfClass:NSDictionary.class]) {
            out[key] = [self compactSchemaNode:value];
        } else {
            out[key] = value;
        }
    }];

    return [out copy];
}

#pragma mark - Descriptor Resolution

- (nullable ESArchiveOperationDescriptor *)descriptorForOperationNamed:(NSString *)name
                                                               profile:(nullable ESArchiveVoiceProfile *)profile {
    Class<ESArchiveOperation> opClass = [self operationClassNamed:name];
    if (!opClass) return nil;

    ESArchiveVoiceProfile *effectiveProfile = profile ?: [ESArchiveVoiceProfile codeDefaultProfile];
    NSDictionary<NSString *, id> *def = [opClass defaultDefinition];

    // 1. Base prose + annotations from code
    NSString *description = [def[@"description"] isKindOfClass:NSString.class] ? def[@"description"] : @"";
    NSDictionary *annotations = [def[@"annotations"] isKindOfClass:NSDictionary.class] ? def[@"annotations"] : @{};
    BOOL readOnly = [annotations[@"readOnlyHint"] respondsToSelector:@selector(boolValue)]
        ? [annotations[@"readOnlyHint"] boolValue] : NO;
    BOOL destructive = [annotations[@"destructiveHint"] respondsToSelector:@selector(boolValue)]
        ? [annotations[@"destructiveHint"] boolValue] : NO;

    // 2. Deep-copy structural schema from code
    NSDictionary *rawSchema = [def[@"inputSchema"] isKindOfClass:NSDictionary.class]
        ? def[@"inputSchema"]
        : @{ @"type": @"object", @"properties": @{} };
    NSMutableDictionary<NSString *, id> *schema = [rawSchema mutableCopy];
    NSMutableDictionary<NSString *, id> *props = [rawSchema[@"properties"] isKindOfClass:NSDictionary.class]
        ? [rawSchema[@"properties"] mutableCopy]
        : [NSMutableDictionary dictionary];
    NSSet<NSString *> *requiredSet = [rawSchema[@"required"] isKindOfClass:NSArray.class]
        ? [NSSet setWithArray:rawSchema[@"required"]]
        : [NSSet set];

    // 3. Apply profile overlay (prose + optional param hiding; never mutates types/required)
    NSDictionary<NSString *, id> *override = effectiveProfile.toolOverrides[name];
    if (override) {
        if ([override[@"description"] isKindOfClass:NSString.class]) {
            description = override[@"description"];
        }
        NSDictionary *paramOverrides = [override[@"params"] isKindOfClass:NSDictionary.class] ? override[@"params"] : nil;
        [paramOverrides enumerateKeysAndObjectsUsingBlock:^(NSString *paramKey, id paramDesc, BOOL *stop) {
            if (![paramDesc isKindOfClass:NSString.class]) return;
            if (![props[paramKey] isKindOfClass:NSDictionary.class]) return;
            NSMutableDictionary *propCopy = [props[paramKey] mutableCopy];
            propCopy[@"description"] = paramDesc;
            props[paramKey] = [propCopy copy];
        }];

        NSArray *hideParams = [override[@"hideParams"] isKindOfClass:NSArray.class] ? override[@"hideParams"] : nil;
        for (id hidden in hideParams) {
            if ([hidden isKindOfClass:NSString.class] && ![requiredSet containsObject:hidden]) {
                [props removeObjectForKey:hidden];
            }
        }
    }

    schema[@"properties"] = [props copy];

    NSDictionary<NSString *, id> *finalSchema = (effectiveProfile.schemaStyle == ESArchiveSchemaStyleCompactLLM)
        ? [ESArchiveOperationRegistry compactSchemaNode:schema]
        : [schema copy];

    return [[ESArchiveOperationDescriptor alloc] initWithName:name
                                         operationDescription:description
                                              parameterSchema:finalSchema
                                                     readOnly:readOnly
                                                  destructive:destructive];
}

- (NSArray<ESArchiveOperationDescriptor *> *)descriptorsForProfile:(nullable ESArchiveVoiceProfile *)profile {
    return [self descriptorsForProfile:profile override:nil];
}

- (NSArray<ESArchiveOperationDescriptor *> *)descriptorsForProfile:(nullable ESArchiveVoiceProfile *)profile
                                                          override:(nullable ESArchiveDescriptorOverrideBlock)overrideBlock {
    ESArchiveVoiceProfile *effectiveProfile = profile ?: [ESArchiveVoiceProfile codeDefaultProfile];
    NSArray<NSString *> *candidateNames = effectiveProfile.includedOperations ?: _sortedNames;
    NSSet<NSString *> *excluded = effectiveProfile.excludedOperations;

    NSMutableArray<ESArchiveOperationDescriptor *> *results = [NSMutableArray arrayWithCapacity:candidateNames.count];
    for (NSString *opName in candidateNames) {
        if (excluded && [excluded containsObject:opName]) continue;
        ESArchiveOperationDescriptor *desc = [self descriptorForOperationNamed:opName profile:effectiveProfile];
        if (!desc) continue;
        if (overrideBlock) {
            desc = overrideBlock(desc) ?: desc;
        }
        [results addObject:desc];
    }
    return [results copy];
}

@end
