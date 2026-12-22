//
//  ESArchiveConfiguration.m
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//

#import "ESArchiveConfiguration.h"

@implementation ESArchiveConfiguration

+ (instancetype)defaultConfiguration {
    return [[self alloc] init];
}

+ (instancetype)inMemoryConfiguration {
    ESArchiveConfiguration *cfg = [[self alloc] init];
    cfg.storeMode = ESArchiveStoreModeInMemory;
    return cfg;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _storeMode = ESArchiveStoreModeLocalSQLite;
        _defaultAuthor = nil;
        _lazyLoadEmbedder = YES;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    ESArchiveConfiguration *copy = [[[self class] allocWithZone:zone] init];
    copy.storeMode = self.storeMode;
    copy.storeURL = self.storeURL;
    copy.cloudKitContainerIdentifier = self.cloudKitContainerIdentifier;
    copy.defaultAuthor = self.defaultAuthor;
    copy.embedderModelURL = self.embedderModelURL;
    copy.embedderTokenizerURL = self.embedderTokenizerURL;
    copy.lazyLoadEmbedder = self.lazyLoadEmbedder;
    return copy;
}

@end
