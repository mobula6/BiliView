#import "BNSocial.h"

@implementation BNVideoSocial
+ (instancetype)socialFromSnapshot:(NSDictionary *)snapshot likeCount:(long long)likeCount {
    return [self socialFromSnapshot:snapshot likeCount:likeCount coinCount:0 favoriteCount:0 shareCount:0];
}

+ (instancetype)socialFromSnapshot:(NSDictionary *)snapshot
                         likeCount:(long long)likeCount
                         coinCount:(long long)coinCount
                     favoriteCount:(long long)favoriteCount
                        shareCount:(long long)shareCount {
    BNVideoSocial *social = [BNVideoSocial new];
    social.likeCount = likeCount;
    social.coinCount = coinCount;
    social.favoriteCount = favoriteCount;
    social.shareCount = shareCount;
    [social applySnapshot:snapshot];
    return social;
}
- (void)applySnapshot:(NSDictionary *)snapshot {
    if (![snapshot isKindOfClass:NSDictionary.class]) return;
    NSDictionary *like = snapshot[@"like"];
    if ([like isKindOfClass:NSDictionary.class]) {
        self.liked = [like[@"liked"] boolValue];
        self.likePending = [like[@"pending"] boolValue];
        if (like[@"count"]) self.likeCount = [like[@"count"] longLongValue];
    }
    NSDictionary *follow = snapshot[@"follow"];
    if ([follow isKindOfClass:NSDictionary.class]) {
        self.followed = [follow[@"followed"] boolValue];
        self.followPending = [follow[@"pending"] boolValue];
    }
    NSDictionary *favorite = snapshot[@"favorite"];
    if ([favorite isKindOfClass:NSDictionary.class]) {
        self.favorited = [favorite[@"favorited"] boolValue];
        self.favoritePending = [favorite[@"pending"] boolValue];
        if (favorite[@"count"]) self.favoriteCount = [favorite[@"count"] longLongValue];
    }
    NSDictionary *coin = snapshot[@"coin"];
    if ([coin isKindOfClass:NSDictionary.class]) {
        self.coinGiven = [coin[@"given"] longLongValue];
        self.coinLimit = MAX(2, [coin[@"limit"] longLongValue]);
        self.coinPending = [coin[@"pending"] boolValue];
        if (coin[@"count"]) self.coinCount = [coin[@"count"] longLongValue];
    }
    if (snapshot[@"share_count"]) self.shareCount = [snapshot[@"share_count"] longLongValue];
    if (snapshot[@"followers"]) self.followers = [snapshot[@"followers"] longLongValue];
}
@end

@implementation BNFavFolder
+ (NSArray<BNFavFolder *> *)foldersFromArray:(NSArray *)array {
    NSMutableArray *result = [NSMutableArray array];
    for (NSDictionary *item in array) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        BNFavFolder *folder = [BNFavFolder new];
        folder.folderId = [item[@"id"] longLongValue];
        folder.title = [item[@"title"] isKindOfClass:NSString.class] ? item[@"title"] : @"收藏夹";
        folder.mediaCount = [item[@"media_count"] longLongValue];
        folder.selected = [item[@"selected"] boolValue];
        folder.known = [item[@"known"] boolValue];
        [result addObject:folder];
    }
    return result;
}
@end
