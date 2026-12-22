//
//  ESArchiveOperationDescriptor.h
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Resolved, immutable descriptor for one ESArchiveOperation after applying a
/// voice profile (prose overlay, hidden optional params, schema style).
@interface ESArchiveOperationDescriptor : NSObject <NSCopying>

- (instancetype)initWithName:(NSString *)name
        operationDescription:(NSString *)operationDescription
             parameterSchema:(NSDictionary<NSString *, id> *)parameterSchema
                    readOnly:(BOOL)readOnly
                 destructive:(BOOL)destructive NS_DESIGNATED_INITIALIZER;

- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *operationDescription;
/// Validated JSON Schema describing the operation's arguments object.
@property (nonatomic, readonly, copy) NSDictionary<NSString *, id> *parameterSchema;
@property (nonatomic, readonly) BOOL readOnly;
@property (nonatomic, readonly) BOOL destructive;

/// Standard MCP tools/list entry dictionary (@{ name, description, annotations, inputSchema }).
- (NSDictionary<NSString *, id> *)MCPToolPayload;

@end

NS_ASSUME_NONNULL_END
