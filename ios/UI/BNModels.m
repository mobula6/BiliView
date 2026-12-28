#import "BNModels.h"

@implementation BNVideoPage
@end

@implementation BNVideoTag
@end

@implementation BNVideoCollection
@end

@implementation BNVideo

- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self) return nil;
    _bvid = [self string:dictionary[@"bvid"]];
    _aid = [self number:dictionary[@"aid"]];
    _cid = [self number:dictionary[@"cid"]];
    _title = [self string:dictionary[@"title"]];
    _author = [self string:dictionary[@"author"]];
    _authorMid = [self number:dictionary[@"author_mid"]];
    _authorAvatar = [self string:dictionary[@"author_avatar"]];
    _cover = [self string:dictionary[@"cover"]];
    _duration = (NSInteger)[self number:dictionary[@"duration"]];
    _resumeSeconds = (NSInteger)[self number:dictionary[@"resume_seconds"]];
    _playCount = [self number:dictionary[@"play"]];
    id rawDanmaku = dictionary[@"danmaku"];
    if (rawDanmaku != nil && ![rawDanmaku isKindOfClass:NSNull.class]) {
        long long dmVal = [self number:rawDanmaku];
        _hasDanmakuCount = (dmVal >= 0);
        _danmakuCount = MAX(0, dmVal);
    } else {
        _hasDanmakuCount = NO;
        _danmakuCount = 0;
    }
    _replyCount = [self number:dictionary[@"reply"]];
    _likeCount = [self number:dictionary[@"like"]];
    _coinCount = [self number:dictionary[@"coin"]];
    _favoriteCount = [self number:dictionary[@"favorite"]];
    _shareCount = [self number:dictionary[@"share"]];
    _publishedAt = [self number:dictionary[@"published_at"]];
    _rank = (NSInteger)[self number:dictionary[@"rank"]];
    _isFollowedAuthor = [dictionary[@"is_followed"] boolValue];
    _rcmdReason = [self string:dictionary[@"rcmd_reason"]];
    _rcmdReasonType = (NSInteger)[self number:dictionary[@"rcmd_reason_type"]];
    _isPopular = [dictionary[@"is_popular"] boolValue];
    _publishTimeText = [self string:dictionary[@"publish_time_text"]];
    _badgeText = [self string:dictionary[@"badge_text"]];
    _summary = [self string:dictionary[@"desc"]];
    _copyright = (NSInteger)[self number:dictionary[@"copyright"]];
    NSMutableArray<BNVideoPage *> *pages = [NSMutableArray array];
    for (NSDictionary *part in [dictionary[@"pages"] isKindOfClass:NSArray.class] ? dictionary[@"pages"] : @[]) {
        if (![part isKindOfClass:NSDictionary.class]) continue;
        BNVideoPage *page = [BNVideoPage new];
        page.cid = [self number:part[@"cid"]];
        page.page = (NSInteger)[self number:part[@"page"]];
        page.title = [self string:part[@"title"]];
        page.duration = (NSInteger)[self number:part[@"duration"]];
        [pages addObject:page];
    }
    _pages = pages.copy;
    NSDictionary *collectionDict = [dictionary[@"collection"] isKindOfClass:NSDictionary.class] ? dictionary[@"collection"] : nil;
    if (collectionDict) {
        NSArray<BNVideo *> *episodes = [BNVideo videosFromItems:[collectionDict[@"episodes"] isKindOfClass:NSArray.class] ? collectionDict[@"episodes"] : @[]];
        if (episodes.count > 0) {
            BNVideoCollection *collection = [BNVideoCollection new];
            collection.collectionId = [self number:collectionDict[@"id"]];
            collection.title = [self string:collectionDict[@"title"]];
            collection.episodeCount = MAX((NSInteger)episodes.count, (NSInteger)[self number:collectionDict[@"ep_count"]]);
            collection.episodes = episodes;
            _collection = collection;
        }
    }
    return self;
}

- (NSString *)string:(id)value {
    return [value isKindOfClass:NSString.class] ? value : @"";
}

- (long long)number:(id)value {
    if ([value isKindOfClass:NSNumber.class]) return [value longLongValue];
    if ([value isKindOfClass:NSString.class]) return [value longLongValue];
    return 0;
}

- (BOOL)isLikeRcmdReason {
    if (!self.rcmdReason.length) return NO;
    return (self.rcmdReasonType == 3) || ([self.rcmdReason rangeOfString:@"点赞"].location != NSNotFound);
}

+ (NSArray<BNVideo *> *)videosFromItems:(NSArray *)items {
    NSMutableArray<BNVideo *> *videos = [NSMutableArray array];
    for (id item in items) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        BNVideo *video = [[BNVideo alloc] initWithDictionary:item];
        if (video.bvid.length && video.title.length) [videos addObject:video];
    }
    return videos;
}

@end

@implementation BNApiPage
@end

@implementation BNUserSearchItem

- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self || ![dictionary isKindOfClass:NSDictionary.class]) return nil;
    _mid = [dictionary[@"mid"] longLongValue];
    _name = [dictionary[@"name"] isKindOfClass:NSString.class] ? dictionary[@"name"] : @"";
    _avatar = [dictionary[@"avatar"] isKindOfClass:NSString.class] ? dictionary[@"avatar"] : @"";
    _sign = [dictionary[@"sign"] isKindOfClass:NSString.class] ? dictionary[@"sign"] : @"";
    _fans = [dictionary[@"fans"] longLongValue];
    _videos = [dictionary[@"videos"] longLongValue];
    _level = [dictionary[@"level"] integerValue];
    _verify = [dictionary[@"verify"] isKindOfClass:NSString.class] ? dictionary[@"verify"] : @"";
    return self;
}

+ (NSArray<BNUserSearchItem *> *)usersFromItems:(NSArray *)items {
    NSMutableArray<BNUserSearchItem *> *users = [NSMutableArray array];
    for (id entry in items) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        BNUserSearchItem *item = [[BNUserSearchItem alloc] initWithDictionary:entry];
        if (item.mid > 0 && item.name.length) [users addObject:item];
    }
    return users;
}

@end

@implementation BNUserSearchPage
@end

@implementation BNUserProfile

- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self || ![dictionary isKindOfClass:NSDictionary.class]) return nil;
    _mid = [dictionary[@"mid"] longLongValue];
    _name = [dictionary[@"name"] isKindOfClass:NSString.class] ? dictionary[@"name"] : @"";
    _avatar = [dictionary[@"avatar"] isKindOfClass:NSString.class] ? dictionary[@"avatar"] : @"";
    _sign = [dictionary[@"sign"] isKindOfClass:NSString.class] ? dictionary[@"sign"] : @"";
    _level = [dictionary[@"level"] integerValue];
    _verify = [dictionary[@"verify"] isKindOfClass:NSString.class] ? dictionary[@"verify"] : @"";
    _vipStatus = [dictionary[@"vip_status"] integerValue];
    _mcnName = [dictionary[@"mcn_name"] isKindOfClass:NSString.class] ? dictionary[@"mcn_name"] : @"";
    _followers = [dictionary[@"followers"] longLongValue];
    _followingCount = [dictionary[@"following_count"] longLongValue];
    _followed = [dictionary[@"followed"] boolValue];
    _videos = [dictionary[@"videos"] longLongValue];
    _likes = [dictionary[@"likes"] longLongValue];
    return self;
}

@end
