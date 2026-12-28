#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BNCommentEmoji : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *url;
@property (nonatomic, assign) NSInteger size;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
@end

@interface BNCommentPicture : NSObject
@property (nonatomic, copy) NSString *url;
@property (nonatomic, assign) NSInteger width;
@property (nonatomic, assign) NSInteger height;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
@end

@interface BNCommentAtTarget : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) long long mid;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
@end

@interface BNCommentJumpURL : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *url;
@property (nonatomic, copy) NSString *icon;
@property (nonatomic, assign) NSInteger type;
@property (nonatomic, assign) BOOL isSearch;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
@end

/// Render model normalized by Rust. The UI never reads a raw reply payload.
@interface BNComment : NSObject
@property (nonatomic, assign) long long rpid;
@property (nonatomic, assign) long long oid;
@property (nonatomic, assign) long long root;
@property (nonatomic, assign) long long parent;
@property (nonatomic, assign) long long mid;
@property (nonatomic, copy) NSString *uname;
@property (nonatomic, copy) NSString *avatar;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSString *replyBody;
@property (nonatomic, copy) NSString *replyToName;
@property (nonatomic, assign) long long replyToMid;
@property (nonatomic, copy) NSString *timeText;
@property (nonatomic, copy) NSString *location;
@property (nonatomic, assign) long long ctime;
@property (nonatomic, assign) long long like;
@property (nonatomic, assign) long long replyCount;
@property (nonatomic, assign) NSInteger level;
@property (nonatomic, assign) BOOL isSenior;
@property (nonatomic, assign) NSInteger vipType;
@property (nonatomic, assign) NSInteger vipStatus;
@property (nonatomic, assign) BOOL isVip;
@property (nonatomic, assign) BOOL vipPinkName;
@property (nonatomic, copy) NSString *subReplyEntryText;
@property (nonatomic, assign) BOOL isUp;
@property (nonatomic, assign) BOOL isTop;
@property (nonatomic, assign) BOOL liked;
@property (nonatomic, assign) BOOL hated;
@property (nonatomic, assign) BOOL upLiked;
@property (nonatomic, assign) BOOL upReplied;
@property (nonatomic, copy) NSArray<BNCommentEmoji *> *emojis;
@property (nonatomic, copy) NSArray<BNCommentPicture *> *pictures;
@property (nonatomic, copy) NSArray<BNCommentAtTarget *> *atTargets;
@property (nonatomic, copy) NSArray<BNCommentJumpURL *> *jumpUrls;
@property (nonatomic, copy) NSArray<BNComment *> *previewReplies;

- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
+ (NSArray<BNComment *> *)commentsFromArray:(NSArray *)array;
/// Server-selected preview, at most three. Never pretends a random reply is hot.
- (NSArray<BNComment *> *)representativeReplies;
@end

@interface BNCommentPage : NSObject
@property (nonatomic, copy) NSArray<BNComment *> *comments;
@property (nonatomic, assign) long long total;
@property (nonatomic, assign) BOOL isEnd;
@property (nonatomic, assign) BOOL limited;
@property (nonatomic, assign) NSInteger mode;
+ (instancetype)pageFromSnapshot:(NSDictionary *)snapshot;
@end

@interface BNReplyPage : NSObject
@property (nonatomic, strong, nullable) BNComment *root;
@property (nonatomic, copy) NSArray<BNComment *> *replies;
@property (nonatomic, assign) long long total;
@property (nonatomic, assign) BOOL isEnd;
+ (instancetype)pageFromSnapshot:(NSDictionary *)snapshot;
@end

@interface BNEmoteItem : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *url;
@property (nonatomic, assign) NSInteger size;
@property (nonatomic, assign) BOOL isText;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
@end

@interface BNEmotePackage : NSObject
@property (nonatomic, assign) long long packageId;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *url;
@property (nonatomic, assign) NSInteger type;
@property (nonatomic, copy) NSArray<BNEmoteItem *> *emotes;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
+ (NSArray<BNEmotePackage *> *)packagesFromArray:(NSArray *)array;
@end

NS_ASSUME_NONNULL_END
