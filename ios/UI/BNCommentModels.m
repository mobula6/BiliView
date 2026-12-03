#import "BNCommentModels.h"

@implementation BNCommentEmoji
- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self) return nil;
    _text = [dictionary[@"text"] isKindOfClass:NSString.class] ? dictionary[@"text"] : @"";
    _url = [dictionary[@"url"] isKindOfClass:NSString.class] ? dictionary[@"url"] : @"";
    _size = [dictionary[@"size"] integerValue];
    return self;
}
@end

@implementation BNCommentPicture
- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self) return nil;
    _url = [dictionary[@"url"] isKindOfClass:NSString.class] ? dictionary[@"url"] : @"";
    _width = [dictionary[@"width"] integerValue];
    _height = [dictionary[@"height"] integerValue];
    return self;
}
@end

@implementation BNCommentAtTarget
- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self) return nil;
    _name = [dictionary[@"name"] isKindOfClass:NSString.class] ? dictionary[@"name"] : @"";
    _mid = [dictionary[@"mid"] longLongValue];
    return self;
}
@end

@implementation BNCommentJumpURL
- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self) return nil;
    _key = [dictionary[@"key"] isKindOfClass:NSString.class] ? dictionary[@"key"] : @"";
    _title = [dictionary[@"title"] isKindOfClass:NSString.class] ? dictionary[@"title"] : @"";
    _url = [dictionary[@"url"] isKindOfClass:NSString.class] ? dictionary[@"url"] : @"";
    _icon = [dictionary[@"icon"] isKindOfClass:NSString.class] ? dictionary[@"icon"] : @"";
    _type = [dictionary[@"type"] integerValue];
    _isSearch = [dictionary[@"is_search"] boolValue];
    return self;
}
@end

@implementation BNComment
- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self) return nil;
    _rpid = [dictionary[@"rpid"] longLongValue];
    _oid = [dictionary[@"oid"] longLongValue];
    _root = [dictionary[@"root"] longLongValue];
    _parent = [dictionary[@"parent"] longLongValue];
    _mid = [dictionary[@"mid"] longLongValue];
    _uname = [dictionary[@"uname"] isKindOfClass:NSString.class] ? dictionary[@"uname"] : @"";
    _avatar = [dictionary[@"avatar"] isKindOfClass:NSString.class] ? dictionary[@"avatar"] : @"";
    _message = [dictionary[@"message"] isKindOfClass:NSString.class] ? dictionary[@"message"] : @"";
    NSString *replyBody = [dictionary[@"reply_body"] isKindOfClass:NSString.class] ? dictionary[@"reply_body"] : nil;
    _replyBody = replyBody ?: _message;
    _replyToName = [dictionary[@"reply_to_name"] isKindOfClass:NSString.class] ? dictionary[@"reply_to_name"] : @"";
    _replyToMid = [dictionary[@"reply_to_mid"] longLongValue];
    _timeText = [dictionary[@"time_text"] isKindOfClass:NSString.class] ? dictionary[@"time_text"] : @"";
    _location = [dictionary[@"location"] isKindOfClass:NSString.class] ? dictionary[@"location"] : @"";
    _ctime = [dictionary[@"ctime"] longLongValue];
    _like = [dictionary[@"like"] longLongValue];
    _replyCount = [dictionary[@"reply_count"] longLongValue];
    _level = [dictionary[@"level"] isKindOfClass:NSNumber.class] ? [dictionary[@"level"] integerValue] : -1;
    _isSenior = [dictionary[@"is_senior"] boolValue];
    _vipType = [dictionary[@"vip_type"] integerValue];
    _vipStatus = [dictionary[@"vip_status"] integerValue];
    _isVip = [dictionary[@"is_vip"] boolValue];
    _vipPinkName = [dictionary[@"vip_pink_name"] boolValue];
    _subReplyEntryText = [dictionary[@"sub_reply_entry_text"] isKindOfClass:NSString.class] ? dictionary[@"sub_reply_entry_text"] : @"";
    _isUp = [dictionary[@"is_up"] boolValue];
    _isTop = [dictionary[@"is_top"] boolValue];
    _liked = [dictionary[@"liked"] boolValue];
    _hated = [dictionary[@"hated"] boolValue];
    _upLiked = [dictionary[@"up_liked"] boolValue];
    _upReplied = [dictionary[@"up_replied"] boolValue];
    NSMutableArray *emojis = [NSMutableArray array];
    if ([dictionary[@"emojis"] isKindOfClass:NSArray.class]) {
        for (NSDictionary *item in dictionary[@"emojis"]) {
            if ([item isKindOfClass:NSDictionary.class]) [emojis addObject:[[BNCommentEmoji alloc] initWithDictionary:item]];
        }
    }
    _emojis = emojis.copy;
    NSMutableArray *pictures = [NSMutableArray array];
    if ([dictionary[@"pictures"] isKindOfClass:NSArray.class]) {
        for (NSDictionary *item in dictionary[@"pictures"]) {
            if ([item isKindOfClass:NSDictionary.class]) {
                BNCommentPicture *pic = [[BNCommentPicture alloc] initWithDictionary:item];
                if (pic.url.length) [pictures addObject:pic];
            }
        }
    }
    _pictures = pictures.copy;
    NSMutableArray *targets = [NSMutableArray array];
    if ([dictionary[@"at_targets"] isKindOfClass:NSArray.class]) {
        for (NSDictionary *item in dictionary[@"at_targets"]) {
            if ([item isKindOfClass:NSDictionary.class]) {
                BNCommentAtTarget *target = [[BNCommentAtTarget alloc] initWithDictionary:item];
                if (target.name.length) [targets addObject:target];
            }
        }
    }
    _atTargets = targets.copy;
    NSMutableArray *jumpUrls = [NSMutableArray array];
    if ([dictionary[@"jump_urls"] isKindOfClass:NSArray.class]) {
        for (NSDictionary *item in dictionary[@"jump_urls"]) {
            if ([item isKindOfClass:NSDictionary.class]) {
                BNCommentJumpURL *jump = [[BNCommentJumpURL alloc] initWithDictionary:item];
                if (jump.key.length && (jump.url.length || jump.title.length || jump.isSearch)) {
                    [jumpUrls addObject:jump];
                }
            }
        }
    }
    _jumpUrls = jumpUrls.copy;
    _previewReplies = [BNComment commentsFromArray:[dictionary[@"replies"] isKindOfClass:NSArray.class] ? dictionary[@"replies"] : @[]];
    return self;
}

+ (NSArray<BNComment *> *)commentsFromArray:(NSArray *)array {
    if (![array isKindOfClass:NSArray.class]) return @[];
    NSMutableArray *result = [NSMutableArray array];
    for (NSDictionary *item in array) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        BNComment *comment = [[BNComment alloc] initWithDictionary:item];
        if (comment.rpid > 0) [result addObject:comment];
    }
    return result;
}

- (NSArray<BNComment *> *)representativeReplies {
    NSArray *source = self.previewReplies;
    // Always preserve server-selected preview replies (up to 3) above "共 X 条回复".
    // The preview array itself is never re-sorted locally.
    NSInteger limit = 3;
    if ((NSInteger)source.count <= limit) return source;
    return [source subarrayWithRange:NSMakeRange(0, (NSUInteger)limit)];
}
@end

@implementation BNCommentPage
+ (instancetype)pageFromSnapshot:(NSDictionary *)snapshot {
    BNCommentPage *page = [BNCommentPage new];
    page.comments = [BNComment commentsFromArray:[snapshot[@"comments"] isKindOfClass:NSArray.class] ? snapshot[@"comments"] : @[]];
    page.total = [snapshot[@"total"] longLongValue];
    page.isEnd = [snapshot[@"is_end"] boolValue];
    page.limited = [snapshot[@"limited"] boolValue];
    page.mode = [snapshot[@"mode"] integerValue];
    return page;
}
@end

@implementation BNReplyPage
+ (instancetype)pageFromSnapshot:(NSDictionary *)snapshot {
    BNReplyPage *page = [BNReplyPage new];
    if ([snapshot[@"root"] isKindOfClass:NSDictionary.class]) {
        page.root = [[BNComment alloc] initWithDictionary:snapshot[@"root"]];
    }
    page.replies = [BNComment commentsFromArray:[snapshot[@"replies"] isKindOfClass:NSArray.class] ? snapshot[@"replies"] : @[]];
    page.total = [snapshot[@"total"] longLongValue];
    page.isEnd = [snapshot[@"is_end"] boolValue];
    return page;
}
@end

@implementation BNEmoteItem
- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self) return nil;
    _text = [dictionary[@"text"] isKindOfClass:NSString.class] ? dictionary[@"text"] : @"";
    _url = [dictionary[@"url"] isKindOfClass:NSString.class] ? dictionary[@"url"] : @"";
    _size = [dictionary[@"size"] isKindOfClass:NSNumber.class] ? [dictionary[@"size"] integerValue] : 1;
    _isText = [dictionary[@"is_text"] boolValue];
    return self;
}
@end

@implementation BNEmotePackage
- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self) return nil;
    _packageId = [dictionary[@"id"] longLongValue];
    _text = [dictionary[@"text"] isKindOfClass:NSString.class] ? dictionary[@"text"] : @"";
    _url = [dictionary[@"url"] isKindOfClass:NSString.class] ? dictionary[@"url"] : @"";
    _type = [dictionary[@"type"] integerValue];
    NSMutableArray<BNEmoteItem *> *items = [NSMutableArray array];
    if ([dictionary[@"emotes"] isKindOfClass:NSArray.class]) {
        for (NSDictionary *entry in dictionary[@"emotes"]) {
            if (![entry isKindOfClass:NSDictionary.class]) continue;
            BNEmoteItem *item = [[BNEmoteItem alloc] initWithDictionary:entry];
            if (item.text.length) [items addObject:item];
        }
    }
    _emotes = items.copy;
    return self;
}

+ (NSArray<BNEmotePackage *> *)packagesFromArray:(NSArray *)array {
    if (![array isKindOfClass:NSArray.class]) return @[];
    NSMutableArray<BNEmotePackage *> *result = [NSMutableArray array];
    for (NSDictionary *entry in array) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        BNEmotePackage *pkg = [[BNEmotePackage alloc] initWithDictionary:entry];
        if (pkg.emotes.count > 0) [result addObject:pkg];
    }
    return result.copy;
}
@end
