//
//  ToolsDispatcher MCPToolDispatcher.h
//  ES Archive
//
//  Created by Kolja Wawrowsky on 9/13/25.
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import "MCPDispatchProtocol.h"
#import "ESRequestScope.h"
#import <Foundation/Foundation.h>
@import CoreData;

NS_ASSUME_NONNULL_BEGIN

@protocol MCPTooling
@required
+ (NSDictionary *)requestJSON;
/// Execute the tool. `scope` carries the connecting persona's identity (see
/// ESRequestScope): tools scope reads/mutations to `scope.author` and stamp
/// writes through it. The MCP-facing argument schema is unchanged — identity is
/// injected server-side from the connection, never asserted by the caller.
+ (NSDictionary * _Nullable)executeWithArguments:(NSDictionary *)arguments
                                  persistentStore:(NSPersistentCloudKitContainer *)store
                                            scope:(ESRequestScope *)scope
                                            error:(NSError **)error;

@end

@interface MCPToolDispatcher : NSObject <MCPDispatching>

/// Names of every tool this build has. Needs no engine.
+ (NSSet<NSString *> *)toolNames;

@end

NS_ASSUME_NONNULL_END
