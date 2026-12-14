//
//  PastePalStore.m
//  PastePal
//
//  Copyright © 2026 PastePal contributors.
//
//  This code is open-source software subject to the MIT License; see LICENSE and NOTICE.
//
//

#import "PastePalStore.h"
#import "PastePalClipping.h"

@interface PastePalStore ()
-(void) trimNonFavoritesToLimitPreservingClipping:(PastePalClipping *)insertedClipping;
@end

@implementation PastePalStore

-(id) init
{
    return [self initRemembering:20
                displaying:10	
                withDisplayLength:40 ];
}

-(id) initRemembering:(int)nowRemembering
        displaying:(int)nowDisplaying
        withDisplayLength:(int)displayLength
{
	// Ensure that we don't remember zero or fewer clippings.  Very unlikely, but this provides a safeguard just in case.
	if ( nowRemembering <= 0 )
		nowRemembering = 40;

    [super init];
    jcList = [[NSMutableArray alloc] init];
	insertionJournal = [[NSMutableArray alloc] init];
	deletionJournal = [[NSMutableArray alloc] init];
    [self setRememberNum:nowRemembering];
    [self setDisplayNum:nowDisplaying];
    [self setDisplayLen:displayLength];
    return self;
}

-(int) indexOfClipping:(NSString *)clipping ofType:(NSString *)type fromAppLocalizedName:(NSString *)appLocalizedName fromAppBundleURL:(NSString *)bundleURL atTimestamp:(int) timestamp{
	if ([clipping length] == 0) {
		return -1;
	}
	// Clipping object
	PastePalClipping * newClipping;
	// Create clipping
	newClipping = [[PastePalClipping alloc] initWithContents:clipping
												  withType:type
										 withDisplayLength:[self displayLen]
									  withAppLocalizedName:appLocalizedName
										  withAppBundleURL:bundleURL
											 withTimestamp:timestamp];

	int result = [self indexOfClipping: newClipping];

	[newClipping release];

	return result;
}

-(int) indexOfClipping:(PastePalClipping*) clipping{
	return [self indexOfClipping:clipping afterIndex:-1];
}

-(int) indexOfClipping:(PastePalClipping*) clipping afterIndex:(int) after{
	NSUInteger index = [jcList indexOfObject:clipping
									 inRange:NSMakeRange(after + 1, [jcList count] - (after + 1) )];
	if ( NSNotFound == index ) {
		return -1;
	}
	return (int)index;
}

// Add a clipping
-(bool) addClipping:(NSString *)clipping ofType:(NSString *)type fromAppLocalizedName:(NSString *)appLocalizedName fromAppBundleURL:(NSString *)bundleURL atTimestamp:(int) timestamp{
    if ([clipping length] == 0) {
        return NO;
    }
    // Clipping object
    PastePalClipping * newClipping;
	// Create clipping
    newClipping = [[PastePalClipping alloc] initWithContents:clipping
												   withType:type
										  withDisplayLength:[self displayLen]
									   withAppLocalizedName:appLocalizedName
										   withAppBundleURL:bundleURL
											  withTimestamp:timestamp];
	
	[self addClipping:newClipping];
	
	[newClipping release];
	return YES;
}

-(bool) removeDuplicates{
	return [[[NSUserDefaults standardUserDefaults] valueForKey:@"removeDuplicates"] boolValue];
}

-(void) addClipping:(PastePalClipping*) clipping{
	[self insertClipping:clipping atIndex:0];
}

-(void) insertClipping:(PastePalClipping*) clipping atIndex:(int) index{
	[self delegateBeginUpdates];

	int moveFromIndex = -1;
	BOOL movedFavorite = NO;
	if ([jcList containsObject:clipping] && [self removeDuplicates]) {
		moveFromIndex = (int)[jcList indexOfObject:clipping];
		// 复制已收藏的文本时，去重移动必须保留原条目的收藏标记
		movedFavorite = [[jcList objectAtIndex:moveFromIndex] isFavorite];
        [jcList removeObjectAtIndex:moveFromIndex];
    }

    // Push it onto our recent clippings stack
	if ( index < [jcList count] ) {
		[jcList insertObject:clipping atIndex:index];
	}
	else {
		// If the index is beyond the current count then just append it and disregard requested index.
		// This doesn't alter the remember number and the jcList is self-growing so it is fine to append.
		index = [jcList count];
		[jcList addObject:clipping];
	}
	if (movedFavorite) {
		[clipping setFavorite:YES];
	}
	if ( moveFromIndex >= 0 )
		[self delegateMoveClippingAtIndex:moveFromIndex toIndex:index];
	else
		[self delegateInsertClippingAtIndex:index];

	// rememberNum 只约束未收藏条目；收藏永不因条数窗口被删除
	[self trimNonFavoritesToLimitPreservingClipping:clipping];

	[self delegateEndUpdates];
}

// 从最旧（数组尾部）开始删除未收藏条目，直到未收藏数量回到 rememberNum。
// insertedClipping 是本次刚插入的对象：即使它是未收藏条目也不删除，保证新复制内容留在栈顶。
-(void) trimNonFavoritesToLimitPreservingClipping:(PastePalClipping *)insertedClipping
{
	int excess = [self nonFavoriteCount] - jcRememberNum;
	if (excess <= 0) {
		return;
	}
	for (int i = (int)[jcList count] - 1; i >= 0 && excess > 0; i--) {
		PastePalClipping *candidate = [jcList objectAtIndex:i];
		if (candidate == insertedClipping || [candidate isFavorite]) {
			continue;
		}
		[self delegateWillDeleteClippingAtIndex:i];
		[jcList removeObjectAtIndex:i];
		[self delegateDeleteClippingAtIndex:i];
		excess--;
	}
}

-(void) addClipping:(NSString *)clipping ofType:(NSString *)type withPBCount:(int *)pbCount
{
    [self addClipping:clipping ofType:type fromAppLocalizedName:@"PBCount" fromAppBundleURL:nil atTimestamp:0];
}

// Clear remembered and listed
-(void) clearList {
    [self delegateBeginUpdates];

    for ( int i = (int)[jcList count] ; i > 0 ; i-- )
	{
		[self delegateWillDeleteClippingAtIndex:(i-1)];
        [self delegateDeleteClippingAtIndex:(i-1)];
	}

    NSMutableArray *emptyJCList;
    emptyJCList = [[NSMutableArray alloc] init];
    [jcList release];
    jcList = emptyJCList;

    [self delegateEndUpdates];
}

// 全部清除只删除未收藏条目；收藏是历史属性，不能被“全部清除”误删
-(void) clearNonFavorites {
    [self delegateBeginUpdates];

    // 从尾部往前删，前面的下标不会因数组缩短而移动
    for (int i = (int)[jcList count] - 1; i >= 0; i--) {
        if ([[jcList objectAtIndex:i] isFavorite]) {
            continue;
        }
        [self delegateWillDeleteClippingAtIndex:i];
        [jcList removeObjectAtIndex:i];
        [self delegateDeleteClippingAtIndex:i];
    }

    [self delegateEndUpdates];
}

-(void) setFavorite:(BOOL)favorite atIndex:(int)index
{
    if (index < 0 || index >= (int)[jcList count]) {
        return;
    }
    PastePalClipping *clipping = [jcList objectAtIndex:index];
    if ([clipping isFavorite] == favorite) {
        return;
    }
    [clipping setFavorite:favorite];
    // 触发 modifiedSinceLastSaveStore，并让浮窗/菜单在下一轮刷新
    [self delegateReloadClippingAtIndex:index];
}

-(void) mergeList {
    // 只合并未收藏的文本条目；图片没有可拼接的文本内容，收藏内容也不应重复并入新条目
    NSMutableArray *texts = [[NSMutableArray alloc] init];
    for (PastePalClipping *clipping in [[jcList reverseObjectEnumerator] allObjects]) {
        if (![clipping isImage] && ![clipping isFavorite]) {
            [texts addObject:[clipping contents]];
        }
    }
    if ([texts count] == 0) {
        [texts release];
        return;
    }
    NSString *merge = [texts componentsJoinedByString:@"\n"];
    [texts release];
    [self addClipping:merge ofType:NSStringFromClass([merge class]) fromAppLocalizedName:@"Merge" fromAppBundleURL:nil atTimestamp:0];
}

-(void) clearItem:(int)index
{
    [self delegateBeginUpdates];

	[self delegateWillDeleteClippingAtIndex:index];
    [jcList removeObjectAtIndex:index];
    [self delegateDeleteClippingAtIndex:index];

    [self delegateEndUpdates];
}

-(void) clippingMoveToTop:(int)index
{
	[self clippingMoveFrom:index To:0];
}

-(void) clippingMoveFrom:(int)index To:(int)toIndex
{
	[self delegateBeginUpdates];

	PastePalClipping *clipping = [jcList objectAtIndex:index];
	[jcList insertObject:clipping atIndex:toIndex];
	[jcList removeObjectAtIndex:index+1];
	[self delegateMoveClippingAtIndex:index toIndex:toIndex];

	[self delegateEndUpdates];
}

// Set various values
-(void) setRememberNum:(int)nowRemembering
{
    if ( nowRemembering  > 0 ) {
        jcRememberNum = nowRemembering;

		// 调整上限时同样只修剪未收藏条目，收藏不占条数配额
		int excess = [self nonFavoriteCount] - jcRememberNum;
		if ( excess > 0 ) {
			[self delegateBeginUpdates];

			for (int i = (int)[jcList count] - 1; i >= 0 && excess > 0; i--) {
				if ([[jcList objectAtIndex:i] isFavorite]) {
					continue;
				}
				[self delegateWillDeleteClippingAtIndex:i];
				[jcList removeObjectAtIndex:i];
				[self delegateDeleteClippingAtIndex:i];
				excess--;
			}
			[self delegateEndUpdates];
		}
    }
}

-(void) setDisplayNum:(int)nowDisplaying
{
    if ( nowDisplaying > 0 ) {
        jcDisplayNum = nowDisplaying;
    }
}

-(void) setDisplayLen:(int)newDisplayLength
{
  
    if ( newDisplayLength > 0 ) {
        jcDisplayLen = newDisplayLength;
        for (PastePalClipping *aClipping in jcList) {
            [aClipping setDisplayLength:newDisplayLength];
        }
    }
}

-(void) clearModifiedSinceLastSaveStore
{
	modifiedSinceLastSaveStore = NO;
	insertionJournalCountLastSave = [insertionJournal count];
	deletionJournalCountLastSave = [deletionJournal count];
}

-(void) pruneJournals
{
	[self clearInsertionJournalCount:insertionJournalCountLastSave];
	[self clearDeletionJournalCount:deletionJournalCountLastSave];
}

-(void) clearInsertionJournalCount:(NSUInteger)count
{
	while ( count-- > 0 )
	{
		[insertionJournal removeLastObject];
		if ( insertionJournalCountLastSave > 0 )
			insertionJournalCountLastSave--;
	}
}

-(void) clearDeletionJournalCount:(NSUInteger)count
{
	while ( count-- > 0 )
	{
		[deletionJournal removeLastObject];
		if ( deletionJournalCountLastSave > 0 )
			deletionJournalCountLastSave--;
	}
}

-(int) rememberNum
{
    return jcRememberNum;
}

-(int) displayLen
{
    return jcDisplayLen;
}

-(int) jcListCount
{
    return [jcList count];
}

-(int) nonFavoriteCount
{
    int count = 0;
    for (PastePalClipping *clipping in jcList) {
        if (![clipping isFavorite]) {
            count++;
        }
    }
    return count;
}

-(bool) modifiedSinceLastSaveStore
{
	return modifiedSinceLastSaveStore;
}

-(NSArray *) insertionJournal
{
	return insertionJournal;
}

-(NSArray *) deletionJournal
{
	return deletionJournal;
}

-(PastePalClipping *) clippingAtPosition:(int)index
{
    if ( index >= [jcList count] ) {
        return nil;
    } else {
        return [[jcList objectAtIndex:index] clipping];
    }
}

-(NSString *) clippingContentsAtPosition:(int)index
{
	if ( index >= [jcList count] ) {
		return nil;
	} else {
		return [NSString stringWithString:[[jcList objectAtIndex:index] contents]];
	}
}

-(NSString *) clippingDisplayStringAtPosition:(int)index
{
    return [[jcList objectAtIndex:index] displayString];
}

-(NSString *) clippingTypeAtPosition:(int)index
{
    NSString *returnString;
    returnString = [NSString stringWithString:[[jcList objectAtIndex:index] type]];
//    return [[jcList objectAtIndex:index] type];
    return returnString;
}

-(NSArray *) previousContents:(int)howMany
{
    NSRange theRange;
    NSArray *subArray;
    NSMutableArray *returnArray = [[[NSMutableArray alloc] init] autorelease];
    NSEnumerator *enumerator;
    PastePalClipping *aClipping;
    theRange.location = 0;
    theRange.length = howMany;
    if ( howMany > [jcList count] ) {
        subArray = jcList;
    } else {
        subArray = [jcList subarrayWithRange:theRange];
    }
    enumerator = [subArray reverseObjectEnumerator];
    while ( aClipping = [enumerator nextObject] ) {
        [returnArray insertObject:[aClipping contents] atIndex:0];
    }
    return returnArray;
}

-(NSArray *) previousDisplayStrings:(int)howMany
{
    return [self previousDisplayStrings:howMany containing:nil];
}

-(NSArray *) previousDisplayStrings:(int)howMany containing:(NSString*)search
{
    NSRange theRange;
    NSArray *subArray;
    NSMutableArray *returnArray = [[[NSMutableArray alloc] init] autorelease];
    NSEnumerator *enumerator;
    PastePalClipping *aClipping;

    // If we have a search, do that.  Pretty much a mix of the other two paths below, but separated out to avoid extra processing.
    if (nil != search && search.length > 0) {
        subArray = [jcList copy];
        enumerator = [subArray objectEnumerator];
        int index = 0;
        while ( aClipping = [enumerator nextObject] ) { // Forward enumerator so we find the most recent N matches
            if ([[self clippingContentsAtPosition:index] rangeOfString:search options:NSCaseInsensitiveSearch].location != NSNotFound) {
                [returnArray insertObject:[aClipping displayString] atIndex:0];
                howMany--;
                if (0 == howMany)
                    break;
            }
            index++;
        }
        return [[returnArray reverseObjectEnumerator] allObjects]; // Reverse the results since the caller expects the most recent to be last.
    }

    theRange.location = 0;
    theRange.length = howMany;
    if ( howMany > [jcList count] ) {
        subArray = jcList;
    } else {
        subArray = [jcList subarrayWithRange:theRange];
    }
    enumerator = [subArray reverseObjectEnumerator];
    while ( aClipping = [enumerator nextObject] ) {
        [returnArray insertObject:[aClipping displayString] atIndex:0];
    }
    return returnArray;
}

-(NSArray *) previousClippings:(int)howMany containing:(NSString*)search
{
    NSMutableArray *returnArray = [[[NSMutableArray alloc] init] autorelease];
    if (howMany <= 0) {
        return returnArray;
    }
    // 搜索时前向遍历（最新在前），收集最近的匹配项，顺序与 previousDisplayStrings 一致
    if (nil != search && search.length > 0) {
        for (PastePalClipping *clipping in jcList) {
            if ([[clipping contents] rangeOfString:search options:NSCaseInsensitiveSearch].location != NSNotFound) {
                [returnArray addObject:clipping];
                howMany--;
                if (0 == howMany) {
                    break;
                }
            }
        }
        return returnArray;
    }
    int limit = MIN(howMany, (int)[jcList count]);
    for (int i = 0; i < limit; i++) {
        [returnArray addObject:[jcList objectAtIndex:i]];
    }
    return returnArray;
}

-(NSArray *) previousIndexes:(int)howMany containing:(NSString*)search // This method is in newest-first order.
{
    NSArray *subArray;
    NSMutableArray *returnArray = [[[NSMutableArray alloc] init] autorelease];
    NSEnumerator *enumerator;
    PastePalClipping *aClipping;

    // If we have a search, do that.
    if (nil != search && search.length > 0) {
        subArray = [jcList copy];
        enumerator = [subArray objectEnumerator];
        int index = 0;
        while ( aClipping = [enumerator nextObject] ) { // Forward enumerator so we find the most recent N matches
            if ([[self clippingContentsAtPosition:index] rangeOfString:search options:NSCaseInsensitiveSearch].location != NSNotFound) {
                [returnArray addObject:[NSNumber numberWithInt:index]];
                howMany--;
                if (0 == howMany)
                    break;
            }
            index++;
        }
    }
    else
    {
        for ( int i = 0 ; i < howMany ; i++ )
            [returnArray addObject:[NSNumber numberWithInt:i]];
    }
    return returnArray;
}

-(void) delegateBeginUpdates
{
	if ( self.delegate && [self.delegate respondsToSelector:@selector(beginUpdates)] )
		[self.delegate beginUpdates];
}

-(void) delegateEndUpdates
{
	if ( self.delegate && [self.delegate respondsToSelector:@selector(endUpdates)] )
		[self.delegate endUpdates];
}

-(void) delegateInsertClippingAtIndex:(int)index
{
	[insertionJournal insertObject:[jcList objectAtIndex:index] atIndex:0];
	if ( [insertionJournal count] > jcRememberNum )
		[self clearInsertionJournalCount:( [insertionJournal count] - jcRememberNum )];

	modifiedSinceLastSaveStore = YES;
	if ( self.delegate && [self.delegate respondsToSelector:@selector(insertClippingAtIndex:)] )
		[self.delegate insertClippingAtIndex:index];
}

-(void) delegateWillDeleteClippingAtIndex:(int)index
{
	[deletionJournal insertObject:[jcList objectAtIndex:index] atIndex:0];
	if ( [deletionJournal count] > jcRememberNum )
		[self clearDeletionJournalCount:( [deletionJournal count] - jcRememberNum )];

	if ( self.deleteDelegate && [self.deleteDelegate respondsToSelector:@selector(willDeleteClippingFromStore:AtIndex:)] )
		[self.deleteDelegate willDeleteClippingFromStore:self AtIndex:index];
}

-(void) delegateDeleteClippingAtIndex:(int)index
{
	modifiedSinceLastSaveStore = YES;
	if ( self.delegate && [self.delegate respondsToSelector:@selector(deleteClippingAtIndex:)] )
		[self.delegate deleteClippingAtIndex:index];
}

-(void) delegateReloadClippingAtIndex:(int)index
{
	modifiedSinceLastSaveStore = YES;
	if ( self.delegate && [self.delegate respondsToSelector:@selector(reloadClippingAtIndex:)] )
		[self.delegate reloadClippingAtIndex:index];
}

-(void) delegateMoveClippingAtIndex:(int)index toIndex:(int)newIndex
{
	modifiedSinceLastSaveStore = YES;
	if ( self.delegate && [self.delegate respondsToSelector:@selector(moveClippingAtIndex:toIndex:)] )
		[self.delegate moveClippingAtIndex:index toIndex:newIndex];
}

-(void) dealloc
{
    // Free preferences
    jcRememberNum = 0;
    jcDisplayNum = 0;
    jcDisplayLen = 0;

    // Free collections
    [jcList release];
   
    [super dealloc];
}

@end
