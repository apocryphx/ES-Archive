//
//  ESArchiveCore.h
//  ESArchiveCore
//
//  Created by Kolja Wawrowsky on 12/20/26.
//

#import <Foundation/Foundation.h>

//! Project version number for ESArchiveCore.
FOUNDATION_EXPORT double ESArchiveCoreVersionNumber;

//! Project version string for ESArchiveCore.
FOUNDATION_EXPORT const unsigned char ESArchiveCoreVersionString[];

#import <ESArchiveCore/ESRequestScope.h>
#import <ESArchiveCore/ESArchiveConfiguration.h>
#import <ESArchiveCore/ESArchiveOperation.h>
#import <ESArchiveCore/ESArchiveOperationDescriptor.h>
#import <ESArchiveCore/ESArchiveVoiceProfile.h>
#import <ESArchiveCore/ESArchiveOperationRegistry.h>
#import <ESArchiveCore/ESArchive.h>

// Host-integration surface (Core Data stack, model classes, vector engine, logging).
#import <ESArchiveCore/ESArchiveCoreHost.h>
