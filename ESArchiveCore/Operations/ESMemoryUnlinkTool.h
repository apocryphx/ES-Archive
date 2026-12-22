//
//  ESMemoryUnlinkTool.h
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//
//  MCP tool: archive_unlink — the counterpart to archive_link. Removes edges.
//

#import <Foundation/Foundation.h>
#import "ESArchiveOperation.h"

NS_ASSUME_NONNULL_BEGIN

@interface ESMemoryUnlinkTool : NSObject <ESArchiveOperation>

@end

NS_ASSUME_NONNULL_END
