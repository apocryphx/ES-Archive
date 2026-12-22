//
//  ESArchiveCoreHost.h
//  ESArchiveCore
//
//  Copyright © 2026 Elarity Systems. All rights reserved.
//
//  Host-integration surface for ES Archive MCP.app (and other hosts that need
//  direct access to Core Data managed objects, vector engine internals,
//  deduplication, tag sweeping, notifications, or logging).
//
//  External embedders such as Apertura should prefer the lean facade in
//  ESArchive.h / ESArchiveOperation*.h / ESArchiveVoiceProfile.h.
//

#import <Foundation/Foundation.h>

// Core Data stack, lifecycle & integrity
#import <ESArchiveCore/ESCoreDataStack.h>
#import <ESArchiveCore/ESWriteGuard.h>
#import <ESArchiveCore/ESDeduplicator.h>
#import <ESArchiveCore/ESTagJanitor.h>
#import <ESArchiveCore/ESUUIDStampedObject.h>

// Vector engine & embedder protocol
#import <ESArchiveCore/ESSummaryEmbedder.h>
#import <ESArchiveCore/ESVectorCacheEntry.h>
#import <ESArchiveCore/ESVectorSearchResult.h>
#import <ESArchiveCore/ESVectorEngine.h>

// Support
#import <ESArchiveCore/ESLog.h>
#import <ESArchiveCore/ESMemoryNotifications.h>

// Core Data model classes
#import <ESArchiveCore/CDEmbedder.h>
#import <ESArchiveCore/CDLink.h>
#import <ESArchiveCore/CDMarginalia.h>
#import <ESArchiveCore/CDMemory.h>
#import <ESArchiveCore/CDMemoryRevision.h>
#import <ESArchiveCore/CDReference.h>
#import <ESArchiveCore/CDTag.h>
#import <ESArchiveCore/CDVector.h>
