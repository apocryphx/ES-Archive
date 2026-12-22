//
//  ToolsDispatcher MCPToolDispatcher.m
//  ES Archive
//
//  Created by Kolja Wawrowsky on 9/13/25.
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import "MCPToolDispatcher.h"
#import "ESEngine.h"
#import <ESArchiveCore/ESArchiveCore.h>

@implementation MCPToolDispatcher

+ (NSArray<NSString *> *)methodNames {
    return @[@"tools/list", @"tools/call"];
}

- (nonnull NSDictionary *)handleMethod:(nonnull NSString *)method
                                params:(nonnull NSDictionary *)params
                                 scope:(ESRequestScope *)scope
                                 error:(NSError *__autoreleasing  _Nullable * _Nullable)error {

    if ([method isEqualToString:@"tools/list"]) {
        return [self handleToolsList];
    }
    else if ([method isEqualToString:@"tools/call"]) {
        return [self handleToolsCallWithParams:params scope:scope error:error];
    }

    if (error) {
        *error = [NSError errorWithDomain:@"MCPError"
                                     code:-32601
                                 userInfo:@{NSLocalizedDescriptionKey: @"Method not found"}];
    }
    return @{};
}

- (NSDictionary *)handleToolsList {
    ESArchiveOperationRegistry *registry = [ESArchiveOperationRegistry sharedRegistry];
    NSArray<ESArchiveOperationDescriptor *> *descriptors =
        [registry descriptorsForProfile:[ESArchiveVoiceProfile codeDefaultProfile]];
    NSMutableArray<NSDictionary *> *tools = [NSMutableArray arrayWithCapacity:descriptors.count];
    for (ESArchiveOperationDescriptor *descriptor in descriptors) {
        [tools addObject:[descriptor MCPToolPayload]];
    }
    return @{@"tools": tools};
}

- (NSDictionary *)handleToolsCallWithParams:(NSDictionary *)params scope:(ESRequestScope *)scope error:(NSError **)error {
    NSString *toolName = params[@"name"];
    NSDictionary *arguments = params[@"arguments"];

    if (!toolName || ![toolName isKindOfClass:NSString.class]) {
        if (error) {
            *error = [NSError errorWithDomain:@"MCPError"
                                         code:-32602
                                     userInfo:@{NSLocalizedDescriptionKey: @"Missing or invalid 'name' parameter"}];
        }
        return @{};
    }

    if (!arguments) {
        arguments = @{};
    }

    ESArchiveOperationRegistry *registry = [ESArchiveOperationRegistry sharedRegistry];
    if (![registry operationClassNamed:toolName]) {
        if (error) {
            *error = [NSError errorWithDomain:@"MCPError"
                                         code:-32602
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Unknown tool: %@", toolName]}];
        }
        return @{};
    }

    ESArchive *archive = [ESEngine shared].archive;
    if (!archive) {
        if (error) {
            *error = [NSError errorWithDomain:@"MCPError"
                                         code:-32603
                                     userInfo:@{NSLocalizedDescriptionKey: @"ES Archive core is not initialized"}];
        }
        return @{};
    }

    // ESArchive wraps execution in viewContext performBlockAndWait: and runs
    // ESWriteGuard before and after the operation so failed saves are always
    // rolled back and reported.
    NSError *callError = nil;
    NSDictionary *result = [archive executeOperationNamed:toolName
                                                arguments:arguments
                                                    scope:scope
                                                    error:&callError];
    if (!result && callError) {
        if (error) *error = callError;
        return @{};
    }

    return @{@"content": @[
        @{
            @"type": @"text",
            @"text": result ? [self jsonStringFromDictionary:result] : @"{}"
        }
    ]};
}

- (NSString *)jsonStringFromDictionary:(NSDictionary *)dict {
    NSError *error = nil;
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:dict
                                                       options:NSJSONWritingPrettyPrinted
                                                         error:&error];
    if (error || !jsonData) {
        return @"{}";
    }
    return [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
}

+ (NSSet<NSString *> *)toolNames {
    return [NSSet setWithArray:[ESArchiveOperationRegistry sharedRegistry].registeredOperationNames];
}

@end
