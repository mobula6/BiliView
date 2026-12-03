#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BNVideoPage : NSObject
@property (nonatomic, assign) long long cid;
@property (nonatomic, assign) NSInteger page;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) NSInteger duration;
@end

@interface BNVideoTag : NSObject
@property (nonatomic, assign) long long tagId;
@property (nonatomic, copy) NSString *name;
@end

@class BNVideo;

@interface BNVideoCollection : NSObject
@property (nonatomic, assign) long long collectionId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) NSInteger episodeCount;
@property (nonatomic, copy) NSArray<BNVideo *> *episodes;
@end

/// Render model produced by the Rust core. The app never hands raw API
/// dictionaries to a cell.
@interface BNVideo : NSObject
@property (nonatomic, copy) NSString *bvid;
@property (nonatomic, assign) long long aid;
@property (nonatomic, assign) long long cid;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *author;
@property (nonatomic, assign) long long authorMid;
@property (nonatomic, copy) NSString *authorAvatar;
@property (nonatomic, copy) NSString *cover;
@property (nonatomic, assign) NSInteger duration;
/// Resume position for a history item; 0 means start from the beginning.
@property (nonatomic, assign) NSInteger resumeSeconds;
@property (nonatomic, assign) long long playCount;
@property (nonatomic, assign) long long danmakuCount;
@property (nonatomic, assign) BOOL hasDanmakuCount;
@property (nonatomic, assign) long long replyCount;
@property (nonatomic, assign) long long likeCount;
@property (nonatomic, assign) long long coinCount;
@property (nonatomic, assign) long long favoriteCount;
@property (nonatomic, assign) long long shareCount;
@property (nonatomic, assign) long long publishedAt;
@property (nonatomic, assign) NSInteger rank;
@property (nonatomic, assign) BOOL isFollowedAuthor;
@property (nonatomic, copy) NSString *rcmdReason;
@property (nonatomic, assign) NSInteger rcmdReasonType;
@property (nonatomic, assign) BOOL isPopular;
@property (nonatomic, copy) NSString *publishTimeText;
@property (nonatomic, copy) NSString *badgeText;
@property (nonatomic, copy) NSString *summary;
@property (nonatomic, assign) NSInteger copyright;
@property (nonatomic, assign) BOOL authorVip;
@property (nonatomic, assign) long long authorVideoCount;
@property (nonatomic, copy) NSArray<BNVideoPage *> *pages;
@property (nonatomic, strong, nullable) BNVideoCollection *collection;

- (BOOL)isLikeRcmdReason;

- (instancetype)initWithDictionary:(NSDictionary *)dictionary NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (NSArray<BNVideo *> *)videosFromItems:(NSArray *)items;
@end

@interface BNApiPage : NSObject
@property (nonatomic, copy) NSArray<BNVideo *> *videos;
@property (nonatomic, assign) BOOL hasMore;
@property (nonatomic, assign) long long total;
@end

@interface BNUserSearchItem : NSObject
@property (nonatomic, assign) long long mid;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *avatar;
@property (nonatomic, copy) NSString *sign;
@property (nonatomic, assign) long long fans;
@property (nonatomic, assign) long long videos;
@property (nonatomic, assign) NSInteger level;
@property (nonatomic, copy) NSString *verify;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
+ (NSArray<BNUserSearchItem *> *)usersFromItems:(NSArray *)items;
@end

@interface BNUserSearchPage : NSObject
@property (nonatomic, copy) NSArray<BNUserSearchItem *> *users;
@property (nonatomic, assign) BOOL hasMore;
@end

@interface BNUserProfile : NSObject
@property (nonatomic, assign) long long mid;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *avatar;
@property (nonatomic, copy) NSString *sign;
@property (nonatomic, assign) NSInteger level;
@property (nonatomic, copy) NSString *verify;
@property (nonatomic, assign) NSInteger vipStatus;
@property (nonatomic, copy) NSString *mcnName;
@property (nonatomic, assign) long long followers;
@property (nonatomic, assign) long long followingCount;
@property (nonatomic, assign) BOOL followed;
@property (nonatomic, assign) long long videos;
@property (nonatomic, assign) long long likes;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
@end

NS_ASSUME_NONNULL_END
