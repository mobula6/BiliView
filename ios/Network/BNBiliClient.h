#import <Foundation/Foundation.h>
#import "BNModels.h"
#import "BNCommentModels.h"
#import "BNPersonalModels.h"
#import "bili_core.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, BNFeedSource) {
    BNFeedSourceRecommend = BiliFeedSourceRecommend,
    BNFeedSourcePopular = BiliFeedSourcePopular,
    BNFeedSourceSearch = BiliFeedSourceSearch,
};

typedef void (^BNPrepareBlock)(NSError * _Nullable error);
typedef void (^BNVideoPageBlock)(BNApiPage * _Nullable page, NSError * _Nullable error);
typedef void (^BNUserSearchPageBlock)(BNUserSearchPage * _Nullable page, NSError * _Nullable error);
typedef void (^BNUserProfileBlock)(BNUserProfile * _Nullable profile, NSError * _Nullable error);
typedef void (^BNVideoTagsBlock)(NSArray<BNVideoTag *> * _Nullable tags, NSError * _Nullable error);
typedef void (^BNStringsBlock)(NSArray<NSString *> * _Nullable items, NSError * _Nullable error);
typedef void (^BNVideoBlock)(BNVideo * _Nullable video, NSError * _Nullable error);
typedef void (^BNStringBlock)(NSString * _Nullable body, NSError * _Nullable error);
typedef void (^BNDataBlock)(NSData * _Nullable data, NSError * _Nullable error);
typedef void (^BNCommentPageBlock)(BNCommentPage * _Nullable page, NSError * _Nullable error);
typedef void (^BNReplyPageBlock)(BNReplyPage * _Nullable page, NSError * _Nullable error);
typedef void (^BNSocialBlock)(NSDictionary * _Nullable snapshot, NSError * _Nullable error);
typedef void (^BNFavFoldersBlock)(NSArray<NSDictionary *> * _Nullable folders, NSError * _Nullable error);
typedef void (^BNFavIdsBlock)(NSArray<NSNumber *> * _Nullable ids, NSError * _Nullable error);
typedef void (^BNCommentReplyBlock)(long long rpid, NSError * _Nullable error);
typedef void (^BNCommentWriteBlock)(long long rpid, NSError * _Nullable error);
typedef void (^BNActionBlock)(BOOL success, NSError * _Nullable error);
typedef void (^BNDynamicPageBlock)(BNDynamicPage * _Nullable page, NSError * _Nullable error);
typedef void (^BNDynamicItemBlock)(BNDynamicItem * _Nullable item, NSError * _Nullable error);
typedef void (^BNHistoryPageBlock)(BNHistoryPage * _Nullable page, NSError * _Nullable error);
typedef void (^BNLaterPageBlock)(BNLaterPage * _Nullable page, NSError * _Nullable error);
typedef void (^BNLaterActionBlock)(BNLaterAction * _Nullable action, NSError * _Nullable error);
typedef void (^BNFavContentBlock)(BNFavContentPage * _Nullable page, NSError * _Nullable error);

/// HTTP transport plus Rust request/response bridge. UIKit owns no API
/// signatures or response parsing.
@class BNEmotePackage;

extern NSNotificationName const BNPopularIndexDidUpdateNotification;
extern NSString * const BNErrorRiskControlKey;
extern NSString * const BNErrorAuthExpiredKey;
extern NSString * const BNErrorServerCodeKey;

@interface BNBiliClient : NSObject

@property (nonatomic, readonly) NSURLSession *cdnSession;

+ (instancetype)sharedClient;

- (void)ensurePopularIndexLoaded;
- (void)annotatePopularVideos:(NSArray<BNVideo *> * _Nullable)videos;

- (void)warmupSession;
- (void)prepareWithCompletion:(BNPrepareBlock)completion;
- (void)fetchRecommendAtFreshIndex:(NSInteger)freshIndex completion:(BNVideoPageBlock)completion;
- (void)fetchPopularPage:(NSInteger)page completion:(BNVideoPageBlock)completion;
- (void)fetchSearchPage:(NSInteger)page keyword:(NSString *)keyword completion:(BNVideoPageBlock)completion;
- (void)fetchSearchPage:(NSInteger)page keyword:(NSString *)keyword order:(nullable NSString *)order completion:(BNVideoPageBlock)completion;
- (void)fetchUserSearchPage:(NSInteger)page keyword:(NSString *)keyword completion:(BNUserSearchPageBlock)completion;
- (void)fetchSuggestions:(NSString *)term completion:(BNStringsBlock)completion;
- (void)fetchHotSearchesWithCompletion:(BNStringsBlock)completion;
- (void)fetchVideoDetail:(NSString *)bvid completion:(BNVideoBlock)completion;
- (void)fetchRelatedVideosForBvid:(NSString *)bvid completion:(BNVideoPageBlock)completion;
- (void)fetchTagsForBvid:(NSString *)bvid completion:(BNVideoTagsBlock)completion;
- (void)fetchUserSpaceProfileForMid:(long long)mid completion:(BNUserProfileBlock)completion;
- (void)fetchUserSpaceAccInfoForMid:(long long)mid completion:(BNUserProfileBlock)completion;
- (void)fetchUserSpaceVideosForMid:(long long)mid
                              page:(NSInteger)page
                             order:(nullable NSString *)order
                           keyword:(nullable NSString *)keyword
                        completion:(BNVideoPageBlock)completion;
- (void)fetchPlayURLForBvid:(NSString *)bvid cid:(long long)cid completion:(BNStringBlock)completion;
- (void)fetchPlayURLForBvid:(NSString *)bvid
                         cid:(long long)cid
                     quality:(NSInteger)quality
                     useDASH:(BOOL)useDASH
                  completion:(BNStringBlock)completion;
- (void)fetchPlayerSubtitlesForBvid:(NSString *)bvid
                                aid:(long long)aid
                                cid:(long long)cid
                         completion:(void (^)(NSDictionary * _Nullable result, NSError * _Nullable error))completion;
- (void)fetchSubtitleBCCAtURL:(NSString *)urlString
                   completion:(void (^)(NSArray<NSDictionary *> * _Nullable cues, NSError * _Nullable error))completion;
- (void)fetchVideoshotForBvid:(NSString *)bvid
                          aid:(long long)aid
                          cid:(long long)cid
                   completion:(void (^)(NSDictionary * _Nullable result, NSError * _Nullable error))completion;
- (void)fetchOnlineTotalForAid:(long long)aid
                           cid:(long long)cid
                          bvid:(NSString *)bvid
                    completion:(void (^)(NSString * _Nullable text, NSError * _Nullable error))completion;
- (void)fetchRangeFromURL:(NSString *)urlString
                    start:(long long)start
                      end:(long long)end
               completion:(BNDataBlock)completion;
/// Range fetch over server-provided primary/backup URLs. Uses a short hedge
/// and records host health in Rust; it never downloads the whole resource.
- (void)fetchRangeFromURLs:(NSArray<NSString *> *)urlStrings
                     start:(long long)start
                       end:(long long)end
                completion:(BNDataBlock)completion;
/// One protobuf danmaku segment for the current cid. Empty data is a normal
/// end marker for segment indexes that do not exist.
- (void)fetchDanmakuSegmentForCid:(long long)cid
                              aid:(long long)aid
                           segment:(NSInteger)segment
                        completion:(BNDataBlock)completion;

- (void)fetchLoginQRCodeWithCompletion:(BNStringBlock)completion;
- (void)pollLoginQRCodeWithCompletion:(BNStringBlock)completion;
- (void)refreshAccountWithCompletion:(BNPrepareBlock)completion;
- (void)refreshAccountForSlot:(NSInteger)slot completion:(nullable BNPrepareBlock)completion;
- (void)refreshAllLoggedInAccountsWithCompletion:(nullable BNPrepareBlock)completion;

/// Comment pagination state lives in Rust. These methods only transport and
/// marshal the normalized snapshot.
- (void)resetCommentsForOid:(long long)oid
                       mode:(NSInteger)mode
                   upperMid:(long long)upperMid;
- (void)resetCommentsForOid:(long long)oid
                  replyType:(NSInteger)replyType
                       mode:(NSInteger)mode
                   upperMid:(long long)upperMid;
- (void)loadNextCommentPageWithCompletion:(BNCommentPageBlock)completion;
- (void)loadNextCommentPageForOid:(long long)oid
                        replyType:(NSInteger)replyType
                             mode:(NSInteger)mode
                       completion:(BNCommentPageBlock)completion;
- (void)resetRepliesForOid:(long long)oid
                      root:(long long)rootRpid
                  upperMid:(long long)upperMid
                      mode:(NSInteger)mode;
- (void)resetRepliesForOid:(long long)oid
                 replyType:(NSInteger)replyType
                      root:(long long)rootRpid
                  upperMid:(long long)upperMid
                      mode:(NSInteger)mode;
- (void)loadNextReplyPageWithCompletion:(BNReplyPageBlock)completion;
- (void)loadNextReplyPageForOid:(long long)oid
                      replyType:(NSInteger)replyType
                           root:(long long)rootRpid
                           mode:(NSInteger)mode
                     completion:(BNReplyPageBlock)completion;
/// One-off reply preview used to complete a 1-3 reply thread without touching
/// the paged reply-detail state.
- (void)fetchReplyPreviewsForOid:(long long)oid
                            root:(long long)root
                        upperMid:(long long)upperMid
                      completion:(void (^)(NSArray<BNComment *> * _Nullable replies, NSError * _Nullable error))completion;
- (void)fetchReplyPreviewsForOid:(long long)oid
                       replyType:(NSInteger)replyType
                            root:(long long)root
                        upperMid:(long long)upperMid
                      completion:(void (^)(NSArray<BNComment *> * _Nullable replies, NSError * _Nullable error))completion;

/// Account interactions. Rust builds the form body and owns state; these
/// methods only transport and marshal.
- (void)resetSocialForBvid:(NSString *)bvid aid:(long long)aid mid:(long long)mid likeCount:(long long)likeCount;
- (void)resetSocialForBvid:(NSString *)bvid
                       aid:(long long)aid
                       mid:(long long)mid
                 likeCount:(long long)likeCount
                 coinCount:(long long)coinCount
             favoriteCount:(long long)favoriteCount
                shareCount:(long long)shareCount;
- (void)loadSocialStateForBvid:(NSString *)bvid
                           aid:(long long)aid
                           mid:(long long)mid
                     likeCount:(long long)likeCount
                    completion:(BNSocialBlock)completion;
- (void)loadSocialStateForBvid:(NSString *)bvid
                           aid:(long long)aid
                           mid:(long long)mid
                     likeCount:(long long)likeCount
                     coinCount:(long long)coinCount
                 favoriteCount:(long long)favoriteCount
                    shareCount:(long long)shareCount
                    completion:(BNSocialBlock)completion;
- (void)toggleLikeForBvid:(NSString *)bvid desired:(BOOL)desired completion:(BNSocialBlock)completion;
- (void)sendTripleForBvid:(NSString *)bvid completion:(BNSocialBlock)completion;
- (void)toggleFollowForMid:(long long)mid desired:(BOOL)desired completion:(BNSocialBlock)completion;
- (void)toggleFollowForBvid:(nullable NSString *)bvid mid:(long long)mid desired:(BOOL)desired completion:(BNSocialBlock)completion;
- (void)toggleFollowStandaloneForMid:(long long)mid desired:(BOOL)desired completion:(BNActionBlock)completion;
- (void)sendFavoriteForAid:(long long)aid
                       add:(NSString *)add
                    remove:(NSString *)remove
                completion:(BNSocialBlock)completion;
- (void)sendFavoriteForBvid:(nullable NSString *)bvid
                        aid:(long long)aid
                        add:(NSString *)add
                     remove:(NSString *)remove
                 completion:(BNSocialBlock)completion;
- (void)sendCoinForBvid:(NSString *)bvid multiply:(NSInteger)multiply completion:(BNSocialBlock)completion;
- (void)toggleCommentLikeForOid:(long long)oid
                           rpid:(long long)rpid
                        desired:(BOOL)desired
                          count:(long long)count
                     completion:(BNSocialBlock)completion;
- (void)toggleCommentLikeForOid:(long long)oid
                      replyType:(NSInteger)replyType
                           rpid:(long long)rpid
                        desired:(BOOL)desired
                          count:(long long)count
                     completion:(BNSocialBlock)completion;
- (void)sendCommentReplyOid:(long long)oid
                       root:(long long)root
                     parent:(long long)parent
                    message:(NSString *)message
                 completion:(BNCommentReplyBlock)completion;
- (void)sendCommentReplyOid:(long long)oid
                  replyType:(NSInteger)replyType
                       root:(long long)root
                     parent:(long long)parent
                    message:(NSString *)message
                 completion:(BNCommentReplyBlock)completion;
- (void)sendCommentReplyOid:(long long)oid
                  replyType:(NSInteger)replyType
                       root:(long long)root
                     parent:(long long)parent
                    message:(NSString *)message
                accountSlot:(NSInteger)slot
                 completion:(BNCommentWriteBlock)completion;
- (void)deleteCommentOid:(long long)oid
               replyType:(NSInteger)replyType
                    rpid:(long long)rpid
             accountSlot:(NSInteger)slot
              completion:(BNCommentWriteBlock)completion;
- (void)fetchFavFoldersForMid:(long long)mid completion:(BNFavFoldersBlock)completion;
/// Adds `rid/type=2` so the server can return per-folder `fav_state`.
- (void)fetchFavFoldersForMid:(long long)mid aid:(long long)aid completion:(BNFavFoldersBlock)completion;
- (void)fetchFavIdsForAid:(long long)aid completion:(BNFavIdsBlock)completion;

/// Personal content. Rust owns the cursor for each list; UIKit calls
/// reset once, then keeps asking for the next page until `has_more` is false.
- (void)resetDynamicFeed;
- (void)loadNextDynamicPageWithCompletion:(BNDynamicPageBlock)completion;
- (void)fetchUserSpaceDynamicsForMid:(long long)mid
                              offset:(nullable NSString *)offset
                          completion:(BNDynamicPageBlock)completion;
- (void)fetchDynamicDetailForId:(NSString *)dynamicId completion:(BNDynamicItemBlock)completion;
- (void)fetchArticleDetailForCvid:(long long)cvid completion:(BNDynamicItemBlock)completion;
- (void)resetWatchHistory;
- (void)loadNextHistoryPageWithCompletion:(BNHistoryPageBlock)completion;
- (void)deleteHistoryWithKid:(NSString *)kid completion:(BNActionBlock)completion;
- (void)clearHistoryWithCompletion:(BNActionBlock)completion;
- (void)resetWatchLater;
- (void)loadNextWatchLaterPageWithCompletion:(BNLaterPageBlock)completion;
- (void)setWatchLaterForAid:(long long)aid added:(BOOL)added completion:(BNLaterActionBlock)completion;
- (void)removeWatchLaterForAid:(long long)aid completion:(BNLaterActionBlock)completion;
- (void)removeWatchLaterForAids:(NSArray<NSNumber *> *)aids
                     completion:(void (^)(NSArray<NSNumber *> *removedAids, NSError * _Nullable error))completion;
- (void)resetFavContentForFolder:(long long)folderId title:(NSString *)title;
- (nullable NSURLSessionDataTask *)loadNextFavContentPageWithCompletion:(BNFavContentBlock)completion;
- (void)cancelFavContentRequests;
/// Removes one video from one already-known folder; the caller must never
/// fan this out across folders it has not confirmed.
- (void)removeFavoriteForAid:(long long)aid folderId:(long long)folderId completion:(BNActionBlock)completion;
- (void)removeFavoritesForAids:(NSArray<NSNumber *> *)aids
                      folderId:(long long)folderId
                    completion:(BNActionBlock)completion;
/// Reports real playback progress to the existing server history. This is not
/// a second history store; failures are logged and never block playback.
- (void)reportPlaybackForBvid:(NSString *)bvid
                          aid:(long long)aid
                          cid:(long long)cid
                   playedTime:(NSInteger)playedTime
                    duration:(NSInteger)duration
                    completed:(BOOL)completed
                   completion:(BNActionBlock)completion;

/// Fetches hot search and discover keywords for the search landing square.
- (void)fetchSearchSquareWithCompletion:(void (^)(NSArray<NSDictionary *> * _Nullable hotItems,
                                                  NSArray<NSString *> * _Nullable discoverItems,
                                                  NSError * _Nullable error))completion;

/// Fetches the search input placeholder and default keyword.
- (void)fetchSearchDefaultPlaceholderWithCompletion:(void (^)(NSString * _Nullable showName,
                                                              NSString * _Nullable keyword))completion;

/// Toggles comment dislike ("踩") state through Rust social state machine.
- (void)toggleCommentHateForOid:(long long)oid
                      replyType:(NSInteger)replyType
                           rpid:(long long)rpid
                        desired:(BOOL)desired
                          liked:(BOOL)liked
                          count:(long long)count
                     completion:(BNSocialBlock)completion;

/// Fetches comment emote packages (user panel when logged in, fallback to default packages 1,2,4).
- (void)fetchCommentEmotePackagesWithCompletion:(void (^)(NSArray<BNEmotePackage *> * _Nullable packages,
                                                          NSError * _Nullable error))completion;

/// Fetches video detail by numeric aid (used by in-app av<id> link routing).
- (void)fetchVideoDetailForAid:(long long)aid completion:(BNVideoBlock)completion;

/// Fetches Bilibili audio (`au<sid>`) metadata and playable audio stream URL.
- (void)fetchAudioInfoForSid:(long long)sid
                  completion:(void (^)(NSDictionary * _Nullable info, NSError * _Nullable error))completion;
- (void)fetchAudioStreamURLForSid:(long long)sid
                       completion:(BNStringBlock)completion;

@end

NS_ASSUME_NONNULL_END
