#import <UIKit/UIKit.h>
#import "BNPersonalModels.h"

static NSString *BNPersonalString(id value) {
    return [value isKindOfClass:NSString.class] ? value : @"";
}

static long long BNPersonalNumber(id value) {
    if ([value isKindOfClass:NSNumber.class]) return [value longLongValue];
    if ([value isKindOfClass:NSString.class]) return [value longLongValue];
    return 0;
}

static NSArray<BNDynamicImage *> *BNParseDynamicImageItems(NSArray * _Nullable rawItems) {
    NSMutableArray<BNDynamicImage *> *result = [NSMutableArray array];
    for (id entry in [rawItems isKindOfClass:NSArray.class] ? rawItems : @[]) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        NSString *url = BNPersonalString(entry[@"url"]);
        if (!url.length) continue;
        BNDynamicImage *img = [[BNDynamicImage alloc] initWithURL:url
                                                            width:(NSInteger)BNPersonalNumber(entry[@"width"])
                                                           height:(NSInteger)BNPersonalNumber(entry[@"height"])];
        if (img) [result addObject:img];
    }
    return result.copy;
}

@implementation BNDynamicImage

- (instancetype)initWithURL:(NSString *)url width:(NSInteger)width height:(NSInteger)height {
    self = [super init];
    if (!self || !url.length) return nil;
    _url = url.copy;
    _width = MAX(0, width);
    _height = MAX(0, height);
    return self;
}

- (BOOL)isPortrait {
    return self.width > 0 && self.height > self.width;
}

- (BOOL)isLongStrip {
    return self.width > 0 && self.height > self.width * 2;
}

@end

CGSize BNDynamicSingleImageDisplaySize(BNDynamicImage * _Nullable meta,
                                       CGFloat maxAvailableWidth,
                                       CGFloat maxLandscapeWidth,
                                       CGFloat maxPortraitWidth,
                                       CGFloat maxPortraitHeight) {
    if (maxAvailableWidth <= 0) return CGSizeZero;
    NSInteger iw = meta.width;
    NSInteger ih = meta.height;
    if (iw <= 0 || ih <= 0) {
        CGFloat w = MIN(maxAvailableWidth, maxLandscapeWidth);
        CGFloat h = MIN(floor(w * 9.0 / 16.0), 280.0);
        return CGSizeMake(w, h);
    }
    if (ih > iw * 2) {
        CGFloat w = MIN(maxAvailableWidth, MIN(maxPortraitWidth, 260.0));
        return CGSizeMake(w, maxPortraitHeight);
    }
    if (ih > iw) {
        CGFloat w = MIN(maxAvailableWidth, maxPortraitWidth);
        CGFloat h = floor(w * (CGFloat)ih / (CGFloat)iw);
        if (h > maxPortraitHeight) {
            h = maxPortraitHeight;
            w = MAX(MIN(maxAvailableWidth, 160.0), floor(h * (CGFloat)iw / (CGFloat)ih));
        }
        return CGSizeMake(w, h);
    }
    CGFloat w = MIN(maxAvailableWidth, maxLandscapeWidth);
    CGFloat h = floor(w * (CGFloat)ih / (CGFloat)iw);
    CGFloat maxLandH = MIN(maxPortraitHeight, 340.0);
    if (h > maxLandH) {
        h = maxLandH;
        w = floor(h * (CGFloat)iw / (CGFloat)ih);
    }
    h = MAX(h, 110.0);
    return CGSizeMake(w, h);
}

@implementation BNArticleBlock

- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self || ![dictionary isKindOfClass:NSDictionary.class]) return nil;
    NSString *kind = BNPersonalString(dictionary[@"kind"]);
    if ([kind isEqualToString:@"heading"]) _kind = BNArticleBlockKindHeading;
    else if ([kind isEqualToString:@"quote"]) _kind = BNArticleBlockKindQuote;
    else if ([kind isEqualToString:@"list"]) _kind = BNArticleBlockKindList;
    else if ([kind isEqualToString:@"image"]) _kind = BNArticleBlockKindImage;
    else if ([kind isEqualToString:@"divider"]) _kind = BNArticleBlockKindDivider;
    else if ([kind isEqualToString:@"video"]) _kind = BNArticleBlockKindVideo;
    else _kind = BNArticleBlockKindText;

    _text = BNPersonalString(dictionary[@"text"]);
    _bold = [dictionary[@"bold"] boolValue];
    NSString *align = BNPersonalString(dictionary[@"align"]);
    if ([align isEqualToString:@"center"]) _alignment = NSTextAlignmentCenter;
    else if ([align isEqualToString:@"right"]) _alignment = NSTextAlignmentRight;
    else _alignment = NSTextAlignmentLeft;

    _images = BNParseDynamicImageItems([dictionary[@"images"] isKindOfClass:NSArray.class] ? dictionary[@"images"] : nil);
    if ([dictionary[@"video"] isKindOfClass:NSDictionary.class]) {
        _video = [[BNVideo alloc] initWithDictionary:dictionary[@"video"]];
        if (!_video.bvid.length) _video = nil;
    }
    if (_kind == BNArticleBlockKindImage && _images.count == 0) return nil;
    if (_kind == BNArticleBlockKindVideo && !_video) return nil;
    if ((_kind == BNArticleBlockKindText || _kind == BNArticleBlockKindHeading ||
         _kind == BNArticleBlockKindQuote || _kind == BNArticleBlockKindList) &&
        !_text.length) {
        return nil;
    }
    return self;
}

@end

@implementation BNDynamicItem

- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self || ![dictionary isKindOfClass:NSDictionary.class]) return nil;
    _itemId = BNPersonalString(dictionary[@"id"]);
    NSString *kind = BNPersonalString(dictionary[@"kind"]);
    if ([kind isEqualToString:@"video"]) _kind = BNDynamicKindVideo;
    else if ([kind isEqualToString:@"article"]) _kind = BNDynamicKindArticle;
    else if ([kind isEqualToString:@"image"]) _kind = BNDynamicKindImage;
    else if ([kind isEqualToString:@"forward"]) _kind = BNDynamicKindForward;
    else _kind = BNDynamicKindText;
    _title = BNPersonalString(dictionary[@"title"]);
    _articleId = BNPersonalNumber(dictionary[@"article_id"]);
    _commentOid = BNPersonalNumber(dictionary[@"comment_oid"]);
    _commentType = (NSInteger)BNPersonalNumber(dictionary[@"comment_type"]);
    _author = BNPersonalString(dictionary[@"author"]);
    _authorMid = BNPersonalNumber(dictionary[@"author_mid"]);
    _avatar = BNPersonalString(dictionary[@"avatar"]);
    _timeText = BNPersonalString(dictionary[@"time"]);
    _text = BNPersonalString(dictionary[@"text"]);
    NSMutableArray<BNCommentEmoji *> *emojis = [NSMutableArray array];
    for (id entry in [dictionary[@"emojis"] isKindOfClass:NSArray.class] ? dictionary[@"emojis"] : @[]) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        BNCommentEmoji *emoji = [[BNCommentEmoji alloc] initWithDictionary:entry];
        if (emoji.text.length && emoji.url.length) [emojis addObject:emoji];
    }
    _emojis = emojis.copy;
    NSArray<BNDynamicImage *> *parsedItems = BNParseDynamicImageItems(
        [dictionary[@"image_items"] isKindOfClass:NSArray.class] ? dictionary[@"image_items"] : nil);
    NSMutableArray<BNDynamicImage *> *imageItems = [parsedItems mutableCopy];
    NSMutableArray<NSString *> *images = [NSMutableArray arrayWithCapacity:imageItems.count];
    for (BNDynamicImage *img in imageItems) {
        [images addObject:img.url];
    }
    if (images.count == 0) {
        for (id image in [dictionary[@"images"] isKindOfClass:NSArray.class] ? dictionary[@"images"] : @[]) {
            if ([image isKindOfClass:NSString.class] && [image length]) {
                NSString *url = (NSString *)image;
                [images addObject:url];
                BNDynamicImage *img = [[BNDynamicImage alloc] initWithURL:url width:0 height:0];
                if (img) [imageItems addObject:img];
            }
        }
    }
    _images = images.copy;
    _imageItems = imageItems.copy;
    _imageTotal = MAX((NSInteger)_images.count, (NSInteger)BNPersonalNumber(dictionary[@"image_total"]));

    NSMutableArray<BNArticleBlock *> *blocks = [NSMutableArray array];
    for (id entry in [dictionary[@"blocks"] isKindOfClass:NSArray.class] ? dictionary[@"blocks"] : @[]) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        BNArticleBlock *block = [[BNArticleBlock alloc] initWithDictionary:entry];
        if (block) [blocks addObject:block];
    }
    _blocks = blocks.copy;

    if ([dictionary[@"video"] isKindOfClass:NSDictionary.class]) {
        _video = [[BNVideo alloc] initWithDictionary:dictionary[@"video"]];
        if (!_video.bvid.length) _video = nil;
    }
    if ([dictionary[@"origin"] isKindOfClass:NSDictionary.class]) {
        _origin = [[BNDynamicItem alloc] initWithDictionary:dictionary[@"origin"]];
    }
    _likeCount = BNPersonalNumber(dictionary[@"like"]);
    _commentCount = BNPersonalNumber(dictionary[@"comment"]);
    _forwardCount = BNPersonalNumber(dictionary[@"forward"]);
    return self;
}

+ (instancetype)itemFromDetailSnapshot:(NSDictionary *)snapshot {
    if (![snapshot isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *raw = [snapshot[@"item"] isKindOfClass:NSDictionary.class] ? snapshot[@"item"] : snapshot;
    return [[BNDynamicItem alloc] initWithDictionary:raw];
}

+ (NSArray<BNDynamicItem *> *)itemsFromArray:(NSArray *)array {
    NSMutableArray *result = [NSMutableArray array];
    for (id object in array) {
        if (![object isKindOfClass:NSDictionary.class]) continue;
        BNDynamicItem *item = [[BNDynamicItem alloc] initWithDictionary:object];
        if (item) [result addObject:item];
    }
    return result;
}

@end

@implementation BNDynamicPage
+ (instancetype)pageFromSnapshot:(NSDictionary *)snapshot {
    BNDynamicPage *page = [BNDynamicPage new];
    page.items = [BNDynamicItem itemsFromArray:[snapshot[@"items"] isKindOfClass:NSArray.class] ? snapshot[@"items"] : @[]];
    page.offset = [snapshot[@"offset"] isKindOfClass:NSString.class] ? snapshot[@"offset"] : @"";
    page.hasMore = [snapshot[@"has_more"] boolValue];
    return page;
}
@end

@implementation BNHistoryItem
- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self || ![dictionary isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *video = [dictionary[@"video"] isKindOfClass:NSDictionary.class] ? dictionary[@"video"] : nil;
    if (!video) return nil;
    _video = [[BNVideo alloc] initWithDictionary:video];
    if (!_video.bvid.length) return nil;
    _progress = MAX(0, (NSInteger)BNPersonalNumber(dictionary[@"progress"]));
    _viewedAt = BNPersonalNumber(dictionary[@"viewed_at"]);
    _part = BNPersonalString(dictionary[@"part"]);
    _kid = BNPersonalString(dictionary[@"kid"]);
    _business = BNPersonalString(dictionary[@"business"]);
    _video.resumeSeconds = _progress;
    return self;
}
@end

@implementation BNHistoryPage
+ (instancetype)pageFromSnapshot:(NSDictionary *)snapshot {
    BNHistoryPage *page = [BNHistoryPage new];
    NSMutableArray *items = [NSMutableArray array];
    for (id object in [snapshot[@"items"] isKindOfClass:NSArray.class] ? snapshot[@"items"] : @[]) {
        if (![object isKindOfClass:NSDictionary.class]) continue;
        BNHistoryItem *item = [[BNHistoryItem alloc] initWithDictionary:object];
        if (item) [items addObject:item];
    }
    page.items = items.copy;
    page.hasMore = [snapshot[@"has_more"] boolValue];
    return page;
}
@end

@implementation BNLaterItem
- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self || ![dictionary isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *video = [dictionary[@"video"] isKindOfClass:NSDictionary.class] ? dictionary[@"video"] : nil;
    if (!video) return nil;
    _video = [[BNVideo alloc] initWithDictionary:video];
    if (!_video.bvid.length) return nil;
    _progress = MAX(0, (NSInteger)BNPersonalNumber(dictionary[@"progress"]));
    _addedAt = BNPersonalNumber(dictionary[@"added_at"]);
    return self;
}
@end

@implementation BNLaterPage
+ (instancetype)pageFromSnapshot:(NSDictionary *)snapshot {
    BNLaterPage *page = [BNLaterPage new];
    NSMutableArray *items = [NSMutableArray array];
    for (id object in [snapshot[@"items"] isKindOfClass:NSArray.class] ? snapshot[@"items"] : @[]) {
        if (![object isKindOfClass:NSDictionary.class]) continue;
        BNLaterItem *item = [[BNLaterItem alloc] initWithDictionary:object];
        if (item) [items addObject:item];
    }
    page.items = items.copy;
    page.hasMore = [snapshot[@"has_more"] boolValue];
    return page;
}
@end

@implementation BNLaterAction
+ (instancetype)actionFromSnapshot:(NSDictionary *)snapshot {
    BNLaterAction *action = [BNLaterAction new];
    action.aid = BNPersonalNumber(snapshot[@"aid"]);
    action.added = [snapshot[@"added"] boolValue];
    action.pending = [snapshot[@"pending"] boolValue];
    return action;
}
@end

@implementation BNFavMedia
- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self || ![dictionary isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *video = [dictionary[@"video"] isKindOfClass:NSDictionary.class] ? dictionary[@"video"] : nil;
    if (!video) return nil;
    _video = [[BNVideo alloc] initWithDictionary:video];
    if (!_video.bvid.length) return nil;
    _favTime = BNPersonalNumber(dictionary[@"fav_time"]);
    return self;
}
@end

@implementation BNFavContentPage
+ (instancetype)pageFromSnapshot:(NSDictionary *)snapshot {
    BNFavContentPage *page = [BNFavContentPage new];
    page.folderId = BNPersonalNumber(snapshot[@"media_id"]);
    page.title = BNPersonalString(snapshot[@"title"]);
    page.total = BNPersonalNumber(snapshot[@"total"]);
    page.hasMore = [snapshot[@"has_more"] boolValue];
    page.cached = [snapshot[@"cached"] boolValue];
    NSMutableArray *items = [NSMutableArray array];
    for (id object in [snapshot[@"items"] isKindOfClass:NSArray.class] ? snapshot[@"items"] : @[]) {
        if (![object isKindOfClass:NSDictionary.class]) continue;
        BNFavMedia *media = [[BNFavMedia alloc] initWithDictionary:object];
        if (media) [items addObject:media];
    }
    page.items = items.copy;
    return page;
}
@end
