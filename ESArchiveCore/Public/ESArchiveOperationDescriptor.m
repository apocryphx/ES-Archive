//
//  ESArchiveOperationDescriptor.m
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//

#import "ESArchiveOperationDescriptor.h"

@implementation ESArchiveOperationDescriptor

- (instancetype)initWithName:(NSString *)name
        operationDescription:(NSString *)operationDescription
             parameterSchema:(NSDictionary<NSString *, id> *)parameterSchema
                    readOnly:(BOOL)readOnly
                 destructive:(BOOL)destructive {
    self = [super init];
    if (self) {
        _name = [name copy];
        _operationDescription = [operationDescription copy] ?: @"";
        _parameterSchema = [parameterSchema copy] ?: @{ @"type": @"object", @"properties": @{} };
        _readOnly = readOnly;
        _destructive = destructive;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    return self; // immutable
}

- (NSDictionary<NSString *, id> *)MCPToolPayload {
    return @{
        @"name": self.name,
        @"description": self.operationDescription,
        @"annotations": @{
            @"readOnlyHint": @(self.readOnly),
            @"destructiveHint": @(self.destructive)
        },
        @"inputSchema": self.parameterSchema
    };
}

@end
