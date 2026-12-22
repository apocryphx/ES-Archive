//
//  CDMemoryRevision.h
//  
//
//  Created by Kolja Wawrowsky on 2/28/26.
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import <Foundation/Foundation.h>
#import <ESArchiveCore/CDMemory.h>

NS_ASSUME_NONNULL_BEGIN

@interface CDMemoryRevision : CDMemory

#pragma mark - Core Data Properties

+ (NSFetchRequest<CDMemoryRevision *> *)fetchRequest NS_SWIFT_NAME(fetchRequest());

@property (nullable, nonatomic, copy) NSString *reason;
@property (nullable, nonatomic, retain) CDMemory *memory;

@end

NS_ASSUME_NONNULL_END
