//
//  CDLink.h
//  
//
//  Created by Kolja Wawrowsky on 2/28/26.
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>
#import <ESArchiveCore/ESUUIDStampedObject.h>

@class CDMemory;

NS_ASSUME_NONNULL_BEGIN

@interface CDLink : ESUUIDStampedObject <NSSecureCoding>

#pragma mark - Core Data Properties

+ (NSFetchRequest<CDLink *> *)fetchRequest NS_SWIFT_NAME(fetchRequest());

@property (nullable, nonatomic, copy) NSDate *dateCreated;
@property (nullable, nonatomic, copy) NSString *edge;
@property (nullable, nonatomic, copy) NSString *linkTitle;
@property (nullable, nonatomic, copy) NSString *linkType;
@property (nullable, nonatomic, copy) NSString *tone;
@property (nullable, nonatomic, copy) NSUUID *uuid;
@property (nullable, nonatomic, retain) CDMemory *sourceMemory;
@property (nullable, nonatomic, retain) CDMemory *targetMemory;

@end

NS_ASSUME_NONNULL_END
