//
//  CDMarginalia.h
//  
//
//  Created by Kolja Wawrowsky on 3/4/26.
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>
#import <ESArchiveCore/ESUUIDStampedObject.h>

@class CDMemory;

NS_ASSUME_NONNULL_BEGIN

@interface CDMarginalia : ESUUIDStampedObject <NSSecureCoding>

/// Create a marginal note on a memory.
+ (instancetype)createOnMemory:(CDMemory *)memory
                          body:(NSString *)body
                        author:(NSString *)author
                       context:(NSManagedObjectContext *)context;

#pragma mark - Core Data Properties

+ (NSFetchRequest<CDMarginalia *> *)fetchRequest NS_SWIFT_NAME(fetchRequest());

@property (nullable, nonatomic, copy) NSString *author;
@property (nullable, nonatomic, copy) NSString *body;
@property (nullable, nonatomic, copy) NSDate *dateCreated;
@property (nullable, nonatomic, copy) NSUUID *uuid;
@property (nullable, nonatomic, retain) CDMemory *memory;

@end

NS_ASSUME_NONNULL_END
