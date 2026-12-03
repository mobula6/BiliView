#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Render model for the Rust-owned social state. Confirmed and pending are
/// separate so a spin/press never masquerades as a successful server action.
@interface BNVideoSocial : NSObject
@property (nonatomic, assign) BOOL liked;
@property (nonatomic, assign) BOOL disliked;
@property (nonatomic, assign) long long likeCount;
@property (nonatomic, assign) BOOL likePending;
@property (nonatomic, assign) BOOL followed;
@property (nonatomic, assign) BOOL followPending;
@property (nonatomic, assign) long long followers;
@property (nonatomic, assign) BOOL favorited;
@property (nonatomic, assign) BOOL favoritePending;
@property (nonatomic, assign) long long favoriteCount;
@property (nonatomic, assign) long long coinGiven;
@property (nonatomic, assign) long long coinLimit;
@property (nonatomic, assign) BOOL coinPending;
@property (nonatomic, assign) long long coinCount;
@property (nonatomic, assign) long long shareCount;
+ (instancetype)socialFromSnapshot:(NSDictionary *)snapshot
                         likeCount:(long long)likeCount;
+ (instancetype)socialFromSnapshot:(NSDictionary *)snapshot
                         likeCount:(long long)likeCount
                         coinCount:(long long)coinCount
                     favoriteCount:(long long)favoriteCount
                        shareCount:(long long)shareCount;
- (void)applySnapshot:(NSDictionary *)snapshot;
@end

@interface BNFavFolder : NSObject
@property (nonatomic, assign) long long folderId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) long long mediaCount;
/// Per-folder state returned by `folder/created/list-all?rid=...`.
/// `known` is NO when the server omitted `fav_state`; the panel must not guess.
@property (nonatomic, assign) BOOL selected;
@property (nonatomic, assign) BOOL known;
+ (NSArray<BNFavFolder *> *)foldersFromArray:(NSArray *)array;
@end

NS_ASSUME_NONNULL_END
