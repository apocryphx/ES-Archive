//
//  CDVector.m
//  
//
//  Created by Kolja Wawrowsky on 2/28/26.
//
//  Copyright © 2026 Kolja Wawrowsky. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root.
//

#import "CDVector.h"

@implementation CDVector

+ (NSFetchRequest<CDVector *> *)fetchRequest {
    return [NSFetchRequest fetchRequestWithEntityName:@"CDVector"];
}

@dynamic accessCount;
@dynamic data;
@dynamic dateCreated;
@dynamic embedderIdentifier;
@dynamic language;
@dynamic lastAccessed;
@dynamic embedder;
@dynamic memory;

@end
