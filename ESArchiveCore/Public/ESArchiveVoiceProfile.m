//
//  ESArchiveVoiceProfile.m
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//

#import "ESArchiveVoiceProfile.h"
#import "ESArchiveOperationRegistry.h"
#import "ESArchiveOperation.h"

static NSError *ESProfileError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"ESArchiveVoiceProfile"
                               code:code
                           userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@implementation ESArchiveVoiceProfile

+ (instancetype)codeDefaultProfile {
    return [[self alloc] initWithName:@"code-default"
                          schemaStyle:ESArchiveSchemaStyleFull
                        responseStyle:ESArchiveResponseStyleFull
                   includedOperations:nil
                   excludedOperations:nil
                        toolOverrides:@{}];
}

+ (nullable NSURL *)bundledURLForProfileNamed:(NSString *)name {
    NSBundle *frameworkBundle = [NSBundle bundleForClass:self];
    NSArray<NSBundle *> *bundles = @[ frameworkBundle, [NSBundle mainBundle] ];
    NSArray<NSString *> *subdirs = @[ @"Profiles", @"Resources/Profiles", @"" ];
    for (NSBundle *b in bundles) {
        for (NSString *sub in subdirs) {
            NSURL *url = sub.length > 0
                ? [b URLForResource:name withExtension:@"json" subdirectory:sub]
                : [b URLForResource:name withExtension:@"json"];
            if (url) return url;
        }
    }
    return nil;
}

+ (nullable instancetype)bundledProfileNamed:(NSString *)name error:(NSError **)error {
    if (name.length == 0) {
        if (error) *error = ESProfileError(1, @"Profile name must not be empty");
        return nil;
    }
    NSURL *url = [self bundledURLForProfileNamed:name];
    if (!url) {
        if (error) *error = ESProfileError(2, [NSString stringWithFormat:@"Bundled voice profile '%@' not found", name]);
        return nil;
    }
    return [self profileWithContentsOfURL:url error:error];
}

+ (nullable instancetype)profileWithContentsOfURL:(NSURL *)url error:(NSError **)error {
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
    if (!data) return nil;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (![json isKindOfClass:NSDictionary.class]) {
        if (error && !*error) {
            *error = ESProfileError(3, [NSString stringWithFormat:@"Voice profile at %@ is not a JSON object", url.path]);
        }
        return nil;
    }
    NSString *name = url.URLByDeletingPathExtension.lastPathComponent ?: @"custom";
    return [self profileWithDictionary:json name:name visited:[NSMutableSet setWithObject:name] error:error];
}

+ (nullable instancetype)profileWithDictionary:(NSDictionary<NSString *, id> *)dictionary
                                          name:(NSString *)name
                                         error:(NSError **)error {
    return [self profileWithDictionary:dictionary
                                  name:name
                               visited:[NSMutableSet setWithObject:(name ?: @"custom")]
                                 error:error];
}

+ (nullable instancetype)profileWithDictionary:(NSDictionary<NSString *, id> *)dict
                                          name:(NSString *)name
                                       visited:(NSMutableSet<NSString *> *)visited
                                         error:(NSError **)error {
    ESArchiveVoiceProfile *base = [self codeDefaultProfile];
    NSString *extendsName = [dict[@"extends"] isKindOfClass:NSString.class] ? dict[@"extends"] : nil;
    if (extendsName.length > 0) {
        if ([visited containsObject:extendsName]) {
            if (error) *error = ESProfileError(4, [NSString stringWithFormat:@"Circular voice profile inheritance involving '%@'", extendsName]);
            return nil;
        }
        [visited addObject:extendsName];
        NSURL *parentURL = [self bundledURLForProfileNamed:extendsName];
        if (!parentURL) {
            if (error) *error = ESProfileError(5, [NSString stringWithFormat:@"Parent voice profile '%@' not found", extendsName]);
            return nil;
        }
        NSData *parentData = [NSData dataWithContentsOfURL:parentURL options:0 error:error];
        if (!parentData) return nil;
        id parentJSON = [NSJSONSerialization JSONObjectWithData:parentData options:0 error:error];
        if (![parentJSON isKindOfClass:NSDictionary.class]) {
            if (error && !*error) *error = ESProfileError(3, @"Parent voice profile is not a JSON object");
            return nil;
        }
        base = [self profileWithDictionary:parentJSON name:extendsName visited:visited error:error];
        if (!base) return nil;
    }

    ESArchiveSchemaStyle schemaStyle = base.schemaStyle;
    if ([dict[@"schemaStyle"] isKindOfClass:NSString.class]) {
        NSString *s = [(NSString *)dict[@"schemaStyle"] lowercaseString];
        if ([s isEqualToString:@"compact"] || [s isEqualToString:@"compactllm"]) {
            schemaStyle = ESArchiveSchemaStyleCompactLLM;
        } else if ([s isEqualToString:@"full"]) {
            schemaStyle = ESArchiveSchemaStyleFull;
        }
    }

    ESArchiveResponseStyle responseStyle = base.responseStyle;
    if ([dict[@"responseStyle"] isKindOfClass:NSString.class]) {
        NSString *s = [(NSString *)dict[@"responseStyle"] lowercaseString];
        if ([s isEqualToString:@"compact"]) {
            responseStyle = ESArchiveResponseStyleCompact;
        } else if ([s isEqualToString:@"full"]) {
            responseStyle = ESArchiveResponseStyleFull;
        }
    }

    NSArray<NSString *> *included = base.includedOperations;
    if ([dict[@"include"] isKindOfClass:NSArray.class]) {
        NSMutableArray<NSString *> *arr = [NSMutableArray array];
        for (id item in (NSArray *)dict[@"include"]) {
            if ([item isKindOfClass:NSString.class] && [(NSString *)item length] > 0) {
                [arr addObject:item];
            }
        }
        included = [arr copy];
    }

    NSMutableSet<NSString *> *excluded = base.excludedOperations ? [base.excludedOperations mutableCopy] : [NSMutableSet set];
    if ([dict[@"exclude"] isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)dict[@"exclude"]) {
            if ([item isKindOfClass:NSString.class] && [(NSString *)item length] > 0) {
                [excluded addObject:item];
            }
        }
    }

    // Merge tool overrides on top of base
    NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *mergedTools =
        [NSMutableDictionary dictionaryWithDictionary:base.toolOverrides];
    if ([dict[@"tools"] isKindOfClass:NSDictionary.class]) {
        NSDictionary *childTools = dict[@"tools"];
        [childTools enumerateKeysAndObjectsUsingBlock:^(NSString *opName, id obj, BOOL *stop) {
            if (![obj isKindOfClass:NSDictionary.class]) return;
            NSDictionary *childOverride = (NSDictionary *)obj;
            NSMutableDictionary *combined = mergedTools[opName]
                ? [mergedTools[opName] mutableCopy]
                : [NSMutableDictionary dictionary];
            if ([childOverride[@"description"] isKindOfClass:NSString.class]) {
                combined[@"description"] = childOverride[@"description"];
            }
            if ([childOverride[@"params"] isKindOfClass:NSDictionary.class]) {
                NSMutableDictionary *params = [combined[@"params"] isKindOfClass:NSDictionary.class]
                    ? [combined[@"params"] mutableCopy]
                    : [NSMutableDictionary dictionary];
                [params addEntriesFromDictionary:childOverride[@"params"]];
                combined[@"params"] = [params copy];
            }
            if ([childOverride[@"hideParams"] isKindOfClass:NSArray.class]) {
                NSMutableSet *hidden = [combined[@"hideParams"] isKindOfClass:NSArray.class]
                    ? [NSMutableSet setWithArray:combined[@"hideParams"]]
                    : [NSMutableSet set];
                for (id p in (NSArray *)childOverride[@"hideParams"]) {
                    if ([p isKindOfClass:NSString.class]) [hidden addObject:p];
                }
                combined[@"hideParams"] = hidden.allObjects;
            }
            mergedTools[opName] = [combined copy];
        }];
    }

    return [[self alloc] initWithName:([dict[@"name"] isKindOfClass:NSString.class] ? dict[@"name"] : (name ?: @"custom"))
                          schemaStyle:schemaStyle
                        responseStyle:responseStyle
                   includedOperations:included
                   excludedOperations:(excluded.count > 0 ? [excluded copy] : nil)
                        toolOverrides:[mergedTools copy]];
}

- (instancetype)initWithName:(NSString *)name
                 schemaStyle:(ESArchiveSchemaStyle)schemaStyle
               responseStyle:(ESArchiveResponseStyle)responseStyle
          includedOperations:(nullable NSArray<NSString *> *)includedOperations
          excludedOperations:(nullable NSSet<NSString *> *)excludedOperations
               toolOverrides:(NSDictionary<NSString *, NSDictionary<NSString *, id> *> *)toolOverrides {
    self = [super init];
    if (self) {
        _name = [name copy];
        _schemaStyle = schemaStyle;
        _responseStyle = responseStyle;
        _includedOperations = [includedOperations copy];
        _excludedOperations = [excludedOperations copy];
        _toolOverrides = [toolOverrides copy] ?: @{};
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    return self; // immutable
}

- (NSArray<NSString *> *)validateAgainstRegistry:(ESArchiveOperationRegistry *)registry {
    NSMutableArray<NSString *> *warnings = [NSMutableArray array];
    NSSet<NSString *> *knownOps = [NSSet setWithArray:registry.registeredOperationNames];

    for (NSString *opName in self.includedOperations) {
        if (![knownOps containsObject:opName]) {
            [warnings addObject:[NSString stringWithFormat:@"Profile '%@': include references unknown operation '%@'", self.name, opName]];
        }
    }
    for (NSString *opName in self.excludedOperations) {
        if (![knownOps containsObject:opName]) {
            [warnings addObject:[NSString stringWithFormat:@"Profile '%@': exclude references unknown operation '%@'", self.name, opName]];
        }
    }

    [self.toolOverrides enumerateKeysAndObjectsUsingBlock:^(NSString *opName, NSDictionary<NSString *, id> *override, BOOL *stop) {
        Class<ESArchiveOperation> opClass = [registry operationClassNamed:opName];
        if (!opClass) {
            [warnings addObject:[NSString stringWithFormat:@"Profile '%@': tool override references unknown operation '%@'", self.name, opName]];
            return;
        }
        NSDictionary *def = [opClass defaultDefinition];
        NSDictionary *schema = [def[@"inputSchema"] isKindOfClass:NSDictionary.class] ? def[@"inputSchema"] : @{};
        NSDictionary *props = [schema[@"properties"] isKindOfClass:NSDictionary.class] ? schema[@"properties"] : @{};
        NSSet<NSString *> *required = [schema[@"required"] isKindOfClass:NSArray.class]
            ? [NSSet setWithArray:schema[@"required"]]
            : [NSSet set];

        NSDictionary *paramOverrides = [override[@"params"] isKindOfClass:NSDictionary.class] ? override[@"params"] : nil;
        for (NSString *paramKey in paramOverrides) {
            if (!props[paramKey]) {
                [warnings addObject:[NSString stringWithFormat:@"Profile '%@': operation '%@' references unknown parameter '%@'", self.name, opName, paramKey]];
            }
        }
        NSArray *hideParams = [override[@"hideParams"] isKindOfClass:NSArray.class] ? override[@"hideParams"] : nil;
        for (NSString *hidden in hideParams) {
            if (!props[hidden]) {
                [warnings addObject:[NSString stringWithFormat:@"Profile '%@': operation '%@' hides unknown parameter '%@'", self.name, opName, hidden]];
            } else if ([required containsObject:hidden]) {
                [warnings addObject:[NSString stringWithFormat:@"Profile '%@': operation '%@' cannot hide required parameter '%@'", self.name, opName, hidden]];
            }
        }
    }];

    return [warnings copy];
}

@end
