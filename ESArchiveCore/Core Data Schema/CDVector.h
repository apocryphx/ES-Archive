//
//  CDVector.h
//  
//
//  Created by Kolja Wawrowsky on 2/28/26.
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>

@class CDMemory, CDEmbedder;

NS_ASSUME_NONNULL_BEGIN

@interface CDVector : NSManagedObject

#pragma mark - Core Data Properties

+ (NSFetchRequest<CDVector *> *)fetchRequest NS_SWIFT_NAME(fetchRequest());

@property (nonatomic) int64_t accessCount;
@property (nullable, nonatomic, retain) NSData *data;
@property (nullable, nonatomic, copy) NSDate *dateCreated;
@property (nullable, nonatomic, copy) NSString *embedderIdentifier;
@property (nullable, nonatomic, copy) NSString *language;
@property (nullable, nonatomic, copy) NSDate *lastAccessed;
@property (nullable, nonatomic, retain) CDEmbedder *embedder;
@property (nullable, nonatomic, retain) CDMemory *memory;

@end

NS_ASSUME_NONNULL_END
