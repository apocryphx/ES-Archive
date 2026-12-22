//
//  ESMemoryCLITool.h
//  ES Archive
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//
//  MCP tool: archive_cli
//
//  The Unix-pipeline surface Claude and every other client use:
//  archive_cli("lfind --tag X | w2vgrep 'concept' | head 5"). Parses the
//  expression with ESPipelineParser and runs it through the same executor
//  as archive_pipeline, with entry UUIDs stripped from the results.
//
//  Engine-side, so there is one grammar, one parser and one set of man
//  pages (design-decisions/pipeline-unification.md). The stdio host lists
//  it first among the tools.
//

#import <Foundation/Foundation.h>
#import "ESArchiveOperation.h"

NS_ASSUME_NONNULL_BEGIN

@interface ESMemoryCLITool : NSObject <ESArchiveOperation>
@end

NS_ASSUME_NONNULL_END
