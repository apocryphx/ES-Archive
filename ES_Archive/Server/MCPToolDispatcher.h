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
#import <ESArchiveCore/ESRequestScope.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface MCPToolDispatcher : NSObject <MCPDispatching>

/// Names of every tool this build has. Needs no engine.
+ (NSSet<NSString *> *)toolNames;

@end

NS_ASSUME_NONNULL_END
