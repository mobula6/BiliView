#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import "BNModels.h"
#import "BNCommentModels.h"

NS_ASSUME_NONNULL_BEGIN

@interface BNDynamicImage : NSObject
@property (nonatomic, copy) NSString *url;
@property (nonatomic, assign) NSInteger width;
@property (nonatomic, assign) NSInteger height;
- (instancetype)initWithURL:(NSString *)url width:(NSInteger)width height:(NSInteger)height;
- (BOOL)isPortrait;
- (BOOL)isLongStrip;
@end

FOUNDATION_EXPORT CGSize BNDynamicSingleImageDisplaySize(BNDynamicImage * _Nullable meta,
                                                         CGFloat maxAvailableWidth,
                                                         CGFloat maxLandscapeWidth,
                                                         CGFloat maxPortraitWidth,
                                                         CGFloat maxPortraitHeight);

typedef NS_ENUM(NSInteger, BNDynamicKind) {
    BNDynamicKindText = 0,
    BNDynamicKindImage,
    BNDynamicKindVideo,
    BNDynamicKindForward,
    BNDynamicKindArticle,
};

typedef NS_ENUM(NSInteger, BNArticleBlockKind) {
    BNArticleBlockKindText = 0,
    BNArticleBlockKindHeading,
    BNArticleBlockKindQuote,
    BNArticleBlockKindList,
    BNArticleBlockKindImage,
    BNArticleBlockKindDivider,
    BNArticleBlockKindVideo,
};

@interface BNArticleBlock : NSObject
@property (nonatomic, assign) BNArticleBlockKind kind;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, assign) BOOL bold;
@property (nonatomic, assign) NSTextAlignment alignment;
@property (nonatomic, copy) NSArray<BNDynamicImage *> *images;
@property (nonatomic, strong, nullable) BNVideo *video;
- (nullable instancetype)initWithDictionary:(NSDictionary *)dictionary;
@end

/// One normalized dynamic. The UI renders text/image/video/forward/article bodies;
/// it never parses the raw dynamic payload.
@interface BNDynamicItem : NSObject
@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, assign) BNDynamicKind kind;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) long long articleId;
@property (nonatomic, assign) long long commentOid;
@property (nonatomic, assign) NSInteger commentType;
@property (nonatomic, copy) NSString *author;
@property (nonatomic, assign) long long authorMid;
@property (nonatomic, copy) NSString *avatar;
@property (nonatomic, copy) NSString *timeText;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSArray<BNCommentEmoji *> *emojis;
@property (nonatomic, copy) NSArray<NSString *> *images;
@property (nonatomic, copy) NSArray<BNDynamicImage *> *imageItems;
@property (nonatomic, assign) NSInteger imageTotal;
@property (nonatomic, copy) NSArray<BNArticleBlock *> *blocks;
@property (nonatomic, strong, nullable) BNVideo *video;
@property (nonatomic, strong, nullable) BNDynamicItem *origin;
@property (nonatomic, assign) long long likeCount;
@property (nonatomic, assign) long long commentCount;
@property (nonatomic, assign) long long forwardCount;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
+ (nullable instancetype)itemFromDetailSnapshot:(NSDictionary *)snapshot;
+ (NSArray<BNDynamicItem *> *)itemsFromArray:(NSArray *)array;
@end

@interface BNDynamicPage : NSObject
@property (nonatomic, copy) NSArray<BNDynamicItem *> *items;
@property (nonatomic, copy) NSString *offset;
@property (nonatomic, assign) BOOL hasMore;
+ (instancetype)pageFromSnapshot:(NSDictionary *)snapshot;
@end

@interface BNHistoryItem : NSObject
@property (nonatomic, strong) BNVideo *video;
@property (nonatomic, assign) NSInteger progress;
@property (nonatomic, assign) long long viewedAt;
@property (nonatomic, copy) NSString *part;
@property (nonatomic, copy) NSString *kid;
@property (nonatomic, copy) NSString *business;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
@end

@interface BNHistoryPage : NSObject
@property (nonatomic, copy) NSArray<BNHistoryItem *> *items;
@property (nonatomic, assign) BOOL hasMore;
+ (instancetype)pageFromSnapshot:(NSDictionary *)snapshot;
@end

@interface BNLaterItem : NSObject
@property (nonatomic, strong) BNVideo *video;
@property (nonatomic, assign) NSInteger progress;
@property (nonatomic, assign) long long addedAt;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
@end

@interface BNLaterPage : NSObject
@property (nonatomic, copy) NSArray<BNLaterItem *> *items;
@property (nonatomic, assign) BOOL hasMore;
+ (instancetype)pageFromSnapshot:(NSDictionary *)snapshot;
@end

@interface BNLaterAction : NSObject
@property (nonatomic, assign) long long aid;
@property (nonatomic, assign) BOOL added;
@property (nonatomic, assign) BOOL pending;
+ (instancetype)actionFromSnapshot:(NSDictionary *)snapshot;
@end

@interface BNFavMedia : NSObject
@property (nonatomic, strong) BNVideo *video;
@property (nonatomic, assign) long long favTime;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
@end

@interface BNFavContentPage : NSObject
@property (nonatomic, assign) long long folderId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) long long total;
@property (nonatomic, copy) NSArray<BNFavMedia *> *items;
@property (nonatomic, assign) BOOL hasMore;
@property (nonatomic, assign) BOOL cached;
+ (instancetype)pageFromSnapshot:(NSDictionary *)snapshot;
@end

NS_ASSUME_NONNULL_END
