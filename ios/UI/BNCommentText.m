#import "BNCommentText.h"
#import "BNImageLoader.h"
#import "BNTheme.h"

static const CGFloat BNEmojiSide = 20.0;
static const CGFloat BNEmojiLargeSide = 24.0;
static const NSTimeInterval BNEmojiRetryCooldown = 30.0;
NSNotificationName const BNCommentEmojiDidLoadNotification = @"BNCommentEmojiDidLoadNotification";
NSString * const BNCommentLinkURLAttribute = @"BNCommentLinkURL";
const NSInteger BNCommentCollapsedMaxLines = 6;

static NSString * const BNCommentPendingCollectorThreadKey = @"BNCommentPendingCollector";
static NSString * const BNCommentLinkDetectorThreadKey = @"BNCommentLinkDetector";
static NSString * const BNCommentTextKitThreadKey = @"BNCommentTextKitEngine";
static CGFloat BNScreenScaleValue = 2.0;

@interface BNCommentTextKitEngine : NSObject
@property (nonatomic, strong) NSTextStorage *textStorage;
@property (nonatomic, strong) NSLayoutManager *layoutManager;
@property (nonatomic, strong) NSTextContainer *textContainer;
@property (nonatomic, strong) NSAttributedString *emptyString;
@end

@implementation BNCommentTextKitEngine
- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _textStorage = [[NSTextStorage alloc] init];
    _layoutManager = [[NSLayoutManager alloc] init];
    _textContainer = [[NSTextContainer alloc] initWithSize:CGSizeMake(100.0, CGFLOAT_MAX)];
    _textContainer.lineFragmentPadding = 0.0;
    [_layoutManager addTextContainer:_textContainer];
    [_textStorage addLayoutManager:_layoutManager];
    _emptyString = [[NSAttributedString alloc] initWithString:@""];
    return self;
}
@end

@interface BNCommentTextCacheEntry : NSObject
@property (nonatomic, strong) NSAttributedString *attributedString;
@property (nonatomic, copy) NSSet<NSString *> *pendingEmojiURLs;
@end

@implementation BNCommentTextCacheEntry
@end

@interface BNCommentHeightCacheEntry : NSObject
@property (nonatomic, assign) CGFloat height;
@property (nonatomic, assign) BOOL truncated;
@end

@implementation BNCommentHeightCacheEntry
@end

@interface BNCommentTextSpan : NSObject
@property (nonatomic, assign) NSRange range;
@property (nonatomic, strong, nullable) BNCommentEmoji *emoji;
@property (nonatomic, copy, nullable) NSString *displayText;
@property (nonatomic, strong, nullable) NSURL *linkURL;
@property (nonatomic, strong, nullable) UIColor *highlightColor;
@property (nonatomic, assign) BOOL underlineLink;
@property (nonatomic, assign) BOOL isSearchWord;
@end

@implementation BNCommentTextSpan
@end

@implementation BNCommentText

+ (NSCache<NSString *, BNCommentTextCacheEntry *> *)attributedCache {
    static NSCache<NSString *, BNCommentTextCacheEntry *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 450;
    });
    return cache;
}

+ (NSCache<NSString *, BNCommentHeightCacheEntry *> *)heightCache {
    static NSCache<NSString *, BNCommentHeightCacheEntry *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 900;
    });
    return cache;
}

+ (void)prepareSharedMetricsOnMainThread {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self prepareSharedMetricsOnMainThread];
        });
        return;
    }
    BNScreenScaleValue = MAX(1.0, [UIScreen mainScreen].scale);
    (void)[self upBadgeImage];
    (void)[self transparentEmojiPlaceholderOfSide:BNEmojiSide];
    (void)[self transparentEmojiPlaceholderOfSide:BNEmojiLargeSide];
    (void)[self sharedBilibiliTokenRegex];
    (void)[self sharedLinkDetector];
}

+ (CGFloat)mainScreenScale {
    if (NSThread.isMainThread) {
        BNScreenScaleValue = MAX(1.0, [UIScreen mainScreen].scale);
    }
    return BNScreenScaleValue;
}

+ (nullable NSMutableSet<NSString *> *)currentPendingCollector {
    return NSThread.currentThread.threadDictionary[BNCommentPendingCollectorThreadKey];
}

+ (void)invalidateCaches {
    [[self attributedCache] removeAllObjects];
    [[self heightCache] removeAllObjects];
}

+ (NSMutableDictionary<NSString *, NSDate *> *)failedEmojiDates {
    static NSMutableDictionary<NSString *, NSDate *> *dict;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dict = [NSMutableDictionary dictionary]; });
    return dict;
}

+ (NSMutableSet<NSString *> *)inFlightEmojiURLs {
    static NSMutableSet<NSString *> *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ set = [NSMutableSet set]; });
    return set;
}

+ (BOOL)isEmojiURLFailedRecently:(NSString *)url {
    if (!url.length) return YES;
    NSMutableDictionary<NSString *, NSDate *> *failed = [self failedEmojiDates];
    @synchronized (failed) {
        NSDate *when = failed[url];
        if (!when) return NO;
        if ([[NSDate date] timeIntervalSinceDate:when] > BNEmojiRetryCooldown) {
            [failed removeObjectForKey:url];
            return NO;
        }
        return YES;
    }
}

+ (NSDataDetector *)sharedLinkDetector {
    NSMutableDictionary *dict = NSThread.currentThread.threadDictionary;
    NSDataDetector *detector = dict[BNCommentLinkDetectorThreadKey];
    if (!detector) {
        detector = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:nil];
        if (detector) dict[BNCommentLinkDetectorThreadKey] = detector;
    }
    return detector;
}

+ (NSRegularExpression *)sharedBilibiliTokenRegex {
    static NSRegularExpression *regex;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        regex = [NSRegularExpression regularExpressionWithPattern:@"(BV1[0-9A-Za-z]{9}|(?:av|AV|cv|CV|au|AU)[0-9]{2,12})"
                                                         options:0
                                                           error:nil];
    });
    return regex;
}

+ (NSSet<NSString *> *)collectPendingURLsDuringBlock:(void (^)(void))block {
    if (!block) return [NSSet set];
    NSMutableDictionary *threadDict = NSThread.currentThread.threadDictionary;
    NSMutableSet<NSString *> *previous = threadDict[BNCommentPendingCollectorThreadKey];
    NSMutableSet<NSString *> *collector = [NSMutableSet set];
    threadDict[BNCommentPendingCollectorThreadKey] = collector;
    @try {
        block();
    } @finally {
        if (previous) {
            threadDict[BNCommentPendingCollectorThreadKey] = previous;
        } else {
            [threadDict removeObjectForKey:BNCommentPendingCollectorThreadKey];
        }
    }
    return collector.copy;
}

+ (UIImage *)upBadgeImage {
    UIImage *bundled = [[BNTheme sharedTheme] commentUpBadgeImage];
    if (bundled && bundled.size.width > 0.0) {
        return bundled;
    }
    @synchronized (self) {
        static UIImage *lightBadge;
        static UIImage *darkBadge;
        BNTheme *theme = [BNTheme sharedTheme];
        if (theme.isDark && darkBadge) return darkBadge;
        if (!theme.isDark && lightBadge) return lightBadge;

        CGSize size = CGSizeMake(24.0, 13.0);
        UIGraphicsBeginImageContextWithOptions(size, NO, [self mainScreenScale]);
        UIBezierPath *pill = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size.width, size.height)
                                                        cornerRadius:[theme radius:BNRadiusMicro]];
        [[theme color:BNColorRoleAccent] setFill];
        [pill fill];

        NSDictionary *attrs = @{
            NSFontAttributeName: [theme font:BNTextRoleBadge],
            NSForegroundColorAttributeName: [theme color:BNColorRoleOnAccent],
        };
        CGSize textSize = [@"UP" sizeWithAttributes:attrs];
        CGRect textRect = CGRectMake((size.width - textSize.width) / 2.0,
                                     (size.height - textSize.height) / 2.0,
                                     textSize.width,
                                     textSize.height);
        [@"UP" drawInRect:textRect withAttributes:attrs];
        UIImage *rendered = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();

        if (theme.isDark) darkBadge = rendered;
        else lightBadge = rendered;
        return rendered;
    }
}

#pragma mark - Link Helpers

+ (nullable NSURL *)userSpaceURLForMid:(long long)mid name:(nullable NSString *)name {
    if (mid <= 0) return nil;
    if (name.length > 0) {
        NSMutableCharacterSet *allowed = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
        [allowed removeCharactersInString:@"&=?#+% "];
        NSString *encoded = [name stringByAddingPercentEncodingWithAllowedCharacters:allowed];
        if (encoded.length > 0) {
            return [NSURL URLWithString:[NSString stringWithFormat:@"https://space.bilibili.com/%lld?name=%@", mid, encoded]];
        }
    }
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://space.bilibili.com/%lld", mid]];
}

+ (nullable NSURL *)searchURLForKeyword:(nullable NSString *)keyword {
    NSString *trimmed = [keyword stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) return nil;
    NSMutableCharacterSet *allowed = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
    [allowed removeCharactersInString:@"&=?#+% "];
    NSString *encoded = [trimmed stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    if (!encoded.length) return nil;
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://search.bilibili.com/all?keyword=%@", encoded]];
}

+ (BOOL)isSearchJumpURL:(nullable BNCommentJumpURL *)jump resolvedURL:(nullable NSURL *)url {
    if (jump.isSearch) return YES;
    NSString *host = url.host.lowercaseString ?: @"";
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    if ([host isEqualToString:@"search.bilibili.com"]) return YES;
    if ([scheme isEqualToString:@"bilibili"] && [host isEqualToString:@"search"]) return YES;
    if (jump.icon.length && [jump.icon.lowercaseString containsString:@"search"]) return YES;
    return NO;
}

+ (nullable UIImage *)searchSuperscriptImageForSide:(CGFloat)side color:(UIColor *)color {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 24;
    });
    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *drawColor = color ?: [theme color:BNColorRoleReplyLink];
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [drawColor getRed:&r green:&g blue:&b alpha:&a];
    NSString *key = [NSString stringWithFormat:@"%d:%.1f:%.3f:%.3f:%.3f:%.3f",
                     theme.isDark ? 1 : 0, side, r, g, b, a];
    UIImage *cached = [cache objectForKey:key];
    if (cached) return cached;

    @synchronized (cache) {
        cached = [cache objectForKey:key];
        if (cached) return cached;

        CGFloat clampedSide = MAX(8.0, side);
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(clampedSide, clampedSide), NO, [self mainScreenScale]);
        CGContextRef ctx = UIGraphicsGetCurrentContext();
        if (!ctx) {
            UIGraphicsEndImageContext();
            return nil;
        }
        CGFloat scale = clampedSide / 24.0;
        CGContextScaleCTM(ctx, scale, scale);
        CGContextSetLineCap(ctx, kCGLineCapRound);
        CGContextSetLineJoin(ctx, kCGLineJoinRound);
        [drawColor setStroke];

        UIBezierPath *lens = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(3.4, 3.4, 12.6, 12.6)];
        lens.lineWidth = 2.6;
        [lens stroke];

        UIBezierPath *handle = [UIBezierPath bezierPath];
        [handle moveToPoint:CGPointMake(14.2, 14.2)];
        [handle addLineToPoint:CGPointMake(20.4, 20.4)];
        handle.lineWidth = 2.8;
        handle.lineCapStyle = kCGLineCapRound;
        [handle stroke];

        UIImage *rendered = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (rendered) {
            [cache setObject:rendered forKey:key];
        }
        return rendered;
    }
}

+ (long long)resolvedReplyTargetMidForComment:(BNComment *)comment {
    if (!comment) return 0;
    if (comment.replyToMid > 0) return comment.replyToMid;
    if (!comment.replyToName.length || comment.atTargets.count == 0) return 0;
    NSString *trimmedTarget = [comment.replyToName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    for (BNCommentAtTarget *at in comment.atTargets) {
        if (at.mid <= 0 || !at.name.length) continue;
        NSString *trimmedAt = [at.name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([at.name isEqualToString:comment.replyToName] ||
            (trimmedTarget.length && [trimmedAt isEqualToString:trimmedTarget]) ||
            (trimmedTarget.length && [trimmedAt caseInsensitiveCompare:trimmedTarget] == NSOrderedSame)) {
            return at.mid;
        }
    }
    return 0;
}

+ (BOOL)isASCIIWordChar:(unichar)ch {
    return (ch >= '0' && ch <= '9')
        || (ch >= 'A' && ch <= 'Z')
        || (ch >= 'a' && ch <= 'z')
        || ch == '_';
}

+ (BOOL)range:(NSRange)candidate overlapsAny:(NSArray<BNCommentTextSpan *> *)spans {
    for (BNCommentTextSpan *span in spans) {
        if (NSIntersectionRange(candidate, span.range).length > 0) {
            return YES;
        }
    }
    return NO;
}

+ (nullable NSURL *)resolvedURLFromString:(nullable NSString *)raw fallbackKey:(nullable NSString *)key {
    NSString *candidate = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (candidate.length == 0 && key.length > 0) {
        candidate = [key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    if (candidate.length == 0) return nil;
    if ([candidate hasPrefix:@"//"]) {
        candidate = [@"https:" stringByAppendingString:candidate];
    } else if ([candidate hasPrefix:@"http://"]) {
        candidate = [@"https://" stringByAppendingString:[candidate substringFromIndex:7]];
    } else if (![candidate containsString:@"://"]) {
        NSString *urlFromToken = [self canonicalBilibiliURLStringForToken:candidate];
        if (urlFromToken.length) {
            candidate = urlFromToken;
        } else if ([candidate rangeOfString:@"."].location != NSNotFound) {
            candidate = [@"https://" stringByAppendingString:candidate];
        } else {
            return nil;
        }
    }
    NSURL *url = [NSURL URLWithString:candidate];
    if (url) return url;
    NSCharacterSet *allowed = [NSCharacterSet URLFragmentAllowedCharacterSet];
    NSString *encoded = [candidate stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    return encoded.length ? [NSURL URLWithString:encoded] : nil;
}

+ (nullable NSString *)canonicalBilibiliURLStringForToken:(NSString *)token {
    if (!token.length) return nil;
    if ([token hasPrefix:@"BV1"] && token.length == 12) {
        return [NSString stringWithFormat:@"https://www.bilibili.com/video/%@", token];
    }
    NSString *lower = token.lowercaseString;
    if ([lower hasPrefix:@"av"] && lower.length > 2) {
        return [NSString stringWithFormat:@"https://www.bilibili.com/video/%@", lower];
    }
    if ([lower hasPrefix:@"cv"] && lower.length > 2) {
        return [NSString stringWithFormat:@"https://www.bilibili.com/read/%@", lower];
    }
    if ([lower hasPrefix:@"au"] && lower.length > 2) {
        return [NSString stringWithFormat:@"https://www.bilibili.com/audio/%@", lower];
    }
    return nil;
}

+ (nullable NSString *)extractTokenFromURL:(NSURL *)url {
    NSString *abs = url.absoluteString ?: @"";
    if (!abs.length) return nil;
    NSRegularExpression *regex = [self sharedBilibiliTokenRegex];
    NSTextCheckingResult *match = [regex firstMatchInString:abs options:0 range:NSMakeRange(0, abs.length)];
    if (match && match.range.location != NSNotFound) {
        return [abs substringWithRange:match.range];
    }
    return nil;
}

+ (nullable NSString *)bilibiliDisplayTitleForURL:(NSURL *)url {
    NSString *host = url.host.lowercaseString ?: @"";
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    BOOL isBili = [scheme isEqualToString:@"bilibili"]
        || [host isEqualToString:@"b23.tv"]
        || [host hasSuffix:@".b23.tv"]
        || [host isEqualToString:@"acg.tv"]
        || [host isEqualToString:@"bili2233.cn"]
        || [host isEqualToString:@"bilibili.com"]
        || [host hasSuffix:@".bilibili.com"];
    if (!isBili) return nil;

    NSString *path = url.path ?: @"";
    NSString *token = [self extractTokenFromURL:url];
    if ([host isEqualToString:@"t.bilibili.com"] || [path containsString:@"/opus/"]) {
        return @"动态详情";
    }
    if ([host isEqualToString:@"live.bilibili.com"]) {
        return @"B站直播";
    }
    if ([host isEqualToString:@"space.bilibili.com"]) {
        return @"UP主空间";
    }
    if ([host isEqualToString:@"search.bilibili.com"]) {
        return @"B站搜索";
    }
    if ([host isEqualToString:@"b23.tv"] || [host hasSuffix:@".b23.tv"] || [host isEqualToString:@"acg.tv"]) {
        return token.length ? [self bilibiliDisplayTitleForToken:token] : @"B站链接";
    }
    if ([path containsString:@"/read/cv"] || [token.lowercaseString hasPrefix:@"cv"]) {
        return token.length ? [NSString stringWithFormat:@"专栏 %@", token.lowercaseString] : @"专栏文章";
    }
    if ([path containsString:@"/audio/au"] || [token.lowercaseString hasPrefix:@"au"]) {
        return token.length ? [NSString stringWithFormat:@"音频 %@", token.lowercaseString] : @"音频详情";
    }
    if ([path containsString:@"/video/"] || [token hasPrefix:@"BV"] || [token.lowercaseString hasPrefix:@"av"]) {
        return token.length ? [NSString stringWithFormat:@"视频 %@", token] : @"视频链接";
    }
    return @"B站链接";
}

+ (NSString *)bilibiliDisplayTitleForToken:(NSString *)token {
    if ([token hasPrefix:@"BV"]) return [NSString stringWithFormat:@"视频 %@", token];
    NSString *lower = token.lowercaseString;
    if ([lower hasPrefix:@"av"]) return [NSString stringWithFormat:@"视频 %@", lower];
    if ([lower hasPrefix:@"cv"]) return [NSString stringWithFormat:@"专栏 %@", lower];
    if ([lower hasPrefix:@"au"]) return [NSString stringWithFormat:@"音频 %@", lower];
    return token;
}

+ (NSString *)urlStringWithoutQuery:(NSString *)raw {
    if (!raw.length) return @"";
    NSRange q = [raw rangeOfString:@"?"];
    NSString *base = q.location != NSNotFound ? [raw substringToIndex:q.location] : raw;
    while ([base hasSuffix:@"/"]) base = [base substringToIndex:base.length - 1];
    return base.lowercaseString;
}

+ (nullable BNCommentJumpURL *)matchingJumpURLForText:(NSString *)matchedText
                                                  url:(nullable NSURL *)url
                                             jumpUrls:(NSArray<BNCommentJumpURL *> *)jumpUrls {
    if (jumpUrls.count == 0) return nil;
    NSString *abs = url.absoluteString ?: @"";
    NSString *matchedLower = matchedText.lowercaseString ?: @"";
    NSString *absBase = [self urlStringWithoutQuery:abs];
    NSString *matchedBase = [self urlStringWithoutQuery:matchedText];
    NSString *tokenLower = ([self extractTokenFromURL:url] ?: matchedText).lowercaseString;

    for (BNCommentJumpURL *jump in jumpUrls) {
        if ([jump.key isEqualToString:matchedText] || (abs.length && [jump.url isEqualToString:abs])) {
            return jump;
        }
    }
    for (BNCommentJumpURL *jump in jumpUrls) {
        NSString *keyBase = [self urlStringWithoutQuery:jump.key];
        NSString *urlBase = [self urlStringWithoutQuery:jump.url];
        if ((absBase.length && ([keyBase isEqualToString:absBase] || [urlBase isEqualToString:absBase]))
            || (matchedBase.length && [keyBase isEqualToString:matchedBase])) {
            return jump;
        }
        if (matchedLower.length && [jump.key.lowercaseString isEqualToString:matchedLower]) {
            return jump;
        }
    }
    if (tokenLower.length >= 4) {
        for (BNCommentJumpURL *jump in jumpUrls) {
            NSString *keyLower = jump.key.lowercaseString;
            NSString *urlLower = jump.url.lowercaseString;
            if ([keyLower isEqualToString:tokenLower]
                || [keyLower containsString:tokenLower]
                || [urlLower containsString:tokenLower]) {
                return jump;
            }
        }
    }
    return nil;
}

+ (BOOL)textMayContainLinkOrBiliToken:(NSString *)text {
    if ([text rangeOfString:@"://" options:NSLiteralSearch].location != NSNotFound) return YES;
    if ([text rangeOfString:@"www." options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([text rangeOfString:@"b23.tv" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([text rangeOfString:@"bilibili.com" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([text rangeOfString:@"acg.tv" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([text rangeOfString:@"BV1" options:NSLiteralSearch].location != NSNotFound) return YES;
    if ([text rangeOfString:@"av" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([text rangeOfString:@"cv" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([text rangeOfString:@"au" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    return NO;
}

#pragma mark - Attributed Body Construction

+ (NSAttributedString *)attributedStringWithMessage:(NSString *)message
                                             emojis:(NSArray<BNCommentEmoji *> *)emojis
                                               font:(UIFont *)font
                                              color:(UIColor *)color
                                        lineSpacing:(CGFloat)lineSpacing {
    return [self attributedStringWithMessage:message
                                      emojis:emojis
                                        font:font
                                       color:color
                                 lineSpacing:lineSpacing
                               lineBreakMode:NSLineBreakByWordWrapping
                              allowLargeSize:YES];
}

+ (NSAttributedString *)attributedStringWithMessage:(NSString *)message
                                             emojis:(NSArray<BNCommentEmoji *> *)emojis
                                               font:(UIFont *)font
                                              color:(UIColor *)color
                                        lineSpacing:(CGFloat)lineSpacing
                                      lineBreakMode:(NSLineBreakMode)lineBreakMode
                                     allowLargeSize:(BOOL)allowLargeSize {
    BNTheme *theme = [BNTheme sharedTheme];
    return [self attributedStringWithMessage:message
                                      emojis:emojis
                                   atTargets:nil
                                    jumpUrls:nil
                                        font:font
                                       color:color
                                 accentColor:[theme color:BNColorRoleAccentText]
                                   linkColor:[theme color:BNColorRoleReplyLink]
                                 lineSpacing:lineSpacing
                               lineBreakMode:lineBreakMode
                              allowLargeSize:allowLargeSize];
}

+ (NSAttributedString *)attributedStringWithMessage:(NSString *)message
                                             emojis:(nullable NSArray<BNCommentEmoji *> *)emojis
                                          atTargets:(nullable NSArray<BNCommentAtTarget *> *)atTargets
                                           jumpUrls:(nullable NSArray<BNCommentJumpURL *> *)jumpUrls
                                               font:(UIFont *)font
                                              color:(UIColor *)color
                                        accentColor:(UIColor *)accentColor
                                          linkColor:(UIColor *)linkColor
                                        lineSpacing:(CGFloat)lineSpacing
                                      lineBreakMode:(NSLineBreakMode)lineBreakMode
                                     allowLargeSize:(BOOL)allowLargeSize {
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.lineSpacing = lineSpacing;
    paragraph.lineBreakMode = lineBreakMode;
    NSDictionary *attributes = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: color,
        NSParagraphStyleAttributeName: paragraph,
    };

    NSString *text = message ?: @"";
    if (text.length == 0) {
        return [[NSAttributedString alloc] initWithString:@"" attributes:attributes];
    }

    NSMutableArray<BNCommentTextSpan *> *spans = [NSMutableArray array];

    // 1. Reserve [emote] ranges first so link / keyword matchers never split an emote token.
    if (emojis.count > 0 && [text rangeOfString:@"[" options:NSLiteralSearch].location != NSNotFound) {
        NSMutableDictionary<NSString *, BNCommentEmoji *> *map = [NSMutableDictionary dictionaryWithCapacity:emojis.count];
        for (BNCommentEmoji *emoji in emojis) {
            if (emoji.text.length && emoji.url.length) map[emoji.text] = emoji;
        }
        NSUInteger cursor = 0;
        while (cursor < text.length) {
            NSRange rest = NSMakeRange(cursor, text.length - cursor);
            NSRange open = [text rangeOfString:@"[" options:0 range:rest];
            if (open.location == NSNotFound) break;
            NSRange closeSearch = NSMakeRange(open.location + 1, text.length - open.location - 1);
            NSRange close = [text rangeOfString:@"]" options:0 range:closeSearch];
            if (close.location == NSNotFound) break;
            NSString *token = [text substringWithRange:NSMakeRange(open.location, close.location - open.location + 1)];
            BNCommentEmoji *emoji = map[token];
            if (emoji) {
                BNCommentTextSpan *span = [BNCommentTextSpan new];
                span.range = NSMakeRange(open.location, close.location - open.location + 1);
                span.emoji = emoji;
                [spans addObject:span];
                cursor = close.location + 1;
            } else {
                NSRange innerOpen = [text rangeOfString:@"[" options:0 range:NSMakeRange(open.location + 1, close.location - open.location - 1)];
                cursor = (innerOpen.location != NSNotFound) ? innerOpen.location : (close.location + 1);
            }
        }
    }

    // 2. Reserve @target spans.
    if (atTargets.count > 0 && [text rangeOfString:@"@" options:NSLiteralSearch].location != NSNotFound) {
        NSArray<BNCommentAtTarget *> *sortedTargets = atTargets.count > 1
            ? [atTargets sortedArrayUsingComparator:^NSComparisonResult(BNCommentAtTarget *a, BNCommentAtTarget *b) {
                if (a.name.length > b.name.length) return NSOrderedAscending;
                if (a.name.length < b.name.length) return NSOrderedDescending;
                return NSOrderedSame;
            }]
            : atTargets;
        UIColor *neutralAtColor = [[BNTheme sharedTheme] color:BNColorRoleTextSecondary];
        for (BNCommentAtTarget *target in sortedTargets) {
            if (!target.name.length) continue;
            NSString *needle = [@"@" stringByAppendingString:target.name];
            NSUInteger pos = 0;
            while (pos < text.length) {
                NSRange found = [text rangeOfString:needle options:0 range:NSMakeRange(pos, text.length - pos)];
                if (found.location == NSNotFound) break;
                if (![self range:found overlapsAny:spans]) {
                    BNCommentTextSpan *span = [BNCommentTextSpan new];
                    span.range = found;
                    if (target.mid > 0) {
                        span.linkURL = [self userSpaceURLForMid:target.mid name:target.name];
                        span.highlightColor = linkColor;
                    } else {
                        span.highlightColor = neutralAtColor;
                    }
                    [spans addObject:span];
                }
                pos = NSMaxRange(found);
            }
        }
    }

    BOOL mayHaveLinks = (jumpUrls.count > 0) || [self textMayContainLinkOrBiliToken:text];
    if (mayHaveLinks) {
        // 3. Detect full HTTP/HTTPS URLs and upgrade Bilibili/jump_url links to clean titles.
        if ([text rangeOfString:@"://" options:NSLiteralSearch].location != NSNotFound ||
            [text rangeOfString:@"www." options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [text rangeOfString:@"b23.tv" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [text rangeOfString:@"bilibili.com" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [text rangeOfString:@"acg.tv" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            NSDataDetector *detector = [self sharedLinkDetector];
            [detector enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length) usingBlock:^(NSTextCheckingResult *result, NSMatchingFlags flags, BOOL *stop) {
                (void)flags;
                (void)stop;
                if (!result.URL || result.range.length == 0) return;
                NSString *scheme = result.URL.scheme.lowercaseString;
                if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return;
                if ([self range:result.range overlapsAny:spans]) return;

                NSString *matchedText = [text substringWithRange:result.range];
                BNCommentJumpURL *jump = [self matchingJumpURLForText:matchedText url:result.URL jumpUrls:jumpUrls];
                NSString *biliTitle = [self bilibiliDisplayTitleForURL:result.URL];

                BNCommentTextSpan *span = [BNCommentTextSpan new];
                span.range = result.range;
                span.highlightColor = linkColor;
                if (jump && jump.title.length > 0) {
                    span.displayText = jump.title;
                    span.linkURL = [self resolvedURLFromString:jump.url fallbackKey:jump.key] ?: result.URL;
                    span.underlineLink = NO;
                } else if (biliTitle.length > 0) {
                    span.displayText = biliTitle;
                    span.linkURL = result.URL;
                    span.underlineLink = NO;
                } else {
                    span.displayText = matchedText;
                    span.linkURL = result.URL;
                    span.underlineLink = YES;
                }
                span.isSearchWord = [self isSearchJumpURL:jump resolvedURL:span.linkURL];
                [spans addObject:span];
            }];
        }

        // 4. Match jump_url keys not already consumed by full-URL detection (BV keys, short keys, search keywords).
        if (jumpUrls.count > 0) {
            NSArray<BNCommentJumpURL *> *sortedJumps = [jumpUrls sortedArrayUsingComparator:^NSComparisonResult(BNCommentJumpURL *a, BNCommentJumpURL *b) {
                if (a.key.length > b.key.length) return NSOrderedAscending;
                if (a.key.length < b.key.length) return NSOrderedDescending;
                return NSOrderedSame;
            }];
            for (BNCommentJumpURL *jump in sortedJumps) {
                if (!jump.key.length) continue;
                NSURL *resolved = [self resolvedURLFromString:jump.url fallbackKey:jump.key];
                if (!resolved && jump.isSearch) {
                    resolved = [self searchURLForKeyword:(jump.title.length > 0 ? jump.title : jump.key)];
                }
                if (!resolved) continue;
                unichar firstCh = [jump.key characterAtIndex:0];
                unichar lastCh = [jump.key characterAtIndex:jump.key.length - 1];
                BOOL needsStartWordBoundary = [self isASCIIWordChar:firstCh];
                BOOL needsEndWordBoundary = [self isASCIIWordChar:lastCh];

                NSUInteger pos = 0;
                while (pos < text.length) {
                    NSRange found = [text rangeOfString:jump.key options:0 range:NSMakeRange(pos, text.length - pos)];
                    if (found.location == NSNotFound) break;
                    pos = NSMaxRange(found);
                    if (needsStartWordBoundary && found.location > 0 && [self isASCIIWordChar:[text characterAtIndex:found.location - 1]]) {
                        continue;
                    }
                    if (needsEndWordBoundary && NSMaxRange(found) < text.length && [self isASCIIWordChar:[text characterAtIndex:NSMaxRange(found)]]) {
                        continue;
                    }
                    if ([self range:found overlapsAny:spans]) continue;

                    BNCommentTextSpan *span = [BNCommentTextSpan new];
                    span.range = found;
                    span.highlightColor = linkColor;
                    BOOL isSearchWord = [self isSearchJumpURL:jump resolvedURL:resolved];
                    NSString *fallbackTitle = isSearchWord ? jump.key : ([self bilibiliDisplayTitleForURL:resolved] ?: jump.key);
                    span.displayText = jump.title.length > 0 ? jump.title : fallbackTitle;
                    span.linkURL = resolved;
                    span.underlineLink = NO;
                    span.isSearchWord = isSearchWord;
                    [spans addObject:span];
                }
            }
        }

        // 5. Detect bare Bilibili IDs (BV1..., av..., cv..., au...) outside all prior spans.
        if ([text rangeOfString:@"BV1" options:NSLiteralSearch].location != NSNotFound ||
            [text rangeOfString:@"av" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [text rangeOfString:@"cv" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [text rangeOfString:@"au" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            NSRegularExpression *regex = [self sharedBilibiliTokenRegex];
            [regex enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length) usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
                (void)flags;
                (void)stop;
                NSRange r = match.range;
                if (r.location == NSNotFound || r.length == 0) return;
                if (r.location > 0 && [self isASCIIWordChar:[text characterAtIndex:r.location - 1]]) return;
                if (NSMaxRange(r) < text.length && [self isASCIIWordChar:[text characterAtIndex:NSMaxRange(r)]]) return;
                if ([self range:r overlapsAny:spans]) return;

                NSString *token = [text substringWithRange:r];
                NSString *canonical = [self canonicalBilibiliURLStringForToken:token];
                if (!canonical.length) return;
                BNCommentJumpURL *jump = [self matchingJumpURLForText:token url:[NSURL URLWithString:canonical] jumpUrls:jumpUrls];
                NSURL *linkURL = (jump ? [self resolvedURLFromString:jump.url fallbackKey:jump.key] : nil) ?: [NSURL URLWithString:canonical];
                if (!linkURL) return;

                BNCommentTextSpan *span = [BNCommentTextSpan new];
                span.range = r;
                span.highlightColor = linkColor;
                span.displayText = (jump && jump.title.length > 0) ? jump.title : token;
                span.linkURL = linkURL;
                span.underlineLink = NO;
                [spans addObject:span];
            }];
        }
    }

    if (spans.count == 0) {
        return [[NSAttributedString alloc] initWithString:text attributes:attributes];
    }

    [spans sortUsingComparator:^NSComparisonResult(BNCommentTextSpan *a, BNCommentTextSpan *b) {
        if (a.range.location < b.range.location) return NSOrderedAscending;
        if (a.range.location > b.range.location) return NSOrderedDescending;
        return NSOrderedSame;
    }];

    NSMutableAttributedString *out = [NSMutableAttributedString new];
    NSUInteger cursor = 0;
    for (BNCommentTextSpan *span in spans) {
        if (span.range.location < cursor) continue;
        if (span.range.location > cursor) {
            NSString *chunk = [text substringWithRange:NSMakeRange(cursor, span.range.location - cursor)];
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:chunk attributes:attributes]];
        }
        if (span.emoji) {
            BNCommentEmoji *emoji = span.emoji;
            CGFloat side = (allowLargeSize && emoji.size >= 2) ? BNEmojiLargeSide : BNEmojiSide;
            CGFloat yOffset = round((font.capHeight - side) * 0.5);
            UIImage *cached = [[BNImageLoader sharedLoader] cachedEmojiAtURL:emoji.url];
            if (cached) {
                NSTextAttachment *attachment = [NSTextAttachment new];
                attachment.bounds = CGRectMake(0, yOffset, side, side);
                attachment.image = cached;
                NSMutableAttributedString *piece = [[NSMutableAttributedString alloc] initWithAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
                [piece addAttributes:@{
                    NSFontAttributeName: font,
                    NSParagraphStyleAttributeName: paragraph,
                } range:NSMakeRange(0, piece.length)];
                [out appendAttributedString:piece];
            } else if ([self isEmojiURLFailedRecently:emoji.url]) {
                NSString *token = [text substringWithRange:span.range];
                [out appendAttributedString:[[NSAttributedString alloc] initWithString:token attributes:attributes]];
            } else {
                NSTextAttachment *attachment = [NSTextAttachment new];
                attachment.bounds = CGRectMake(0, yOffset, side, side);
                attachment.image = [self transparentEmojiPlaceholderOfSide:side];
                NSMutableSet<NSString *> *activeCollector = [self currentPendingCollector];
                if (activeCollector) [activeCollector addObject:emoji.url];
                NSString *urlCopy = [emoji.url copy];
                NSMutableSet<NSString *> *inFlight = [self inFlightEmojiURLs];
                BOOL shouldFetch = NO;
                @synchronized (inFlight) {
                    if (![inFlight containsObject:urlCopy]) {
                        [inFlight addObject:urlCopy];
                        shouldFetch = YES;
                    }
                }
                if (shouldFetch) {
                    [[BNImageLoader sharedLoader] loadEmojiAtURL:urlCopy completion:^(UIImage *image) {
                        @synchronized (inFlight) {
                            [inFlight removeObject:urlCopy];
                        }
                        NSMutableDictionary<NSString *, NSDate *> *failedDates = [self failedEmojiDates];
                        @synchronized (failedDates) {
                            if (image) {
                                [failedDates removeObjectForKey:urlCopy];
                            } else {
                                failedDates[urlCopy] = [NSDate date];
                            }
                        }
                        if (NSThread.isMainThread) {
                            [BNCommentText postEmojiLoadedForURL:urlCopy failed:(image == nil)];
                        } else {
                            dispatch_async(dispatch_get_main_queue(), ^{
                                [BNCommentText postEmojiLoadedForURL:urlCopy failed:(image == nil)];
                            });
                        }
                    }];
                }
                NSMutableAttributedString *piece = [[NSMutableAttributedString alloc] initWithAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
                [piece addAttributes:@{
                    NSFontAttributeName: font,
                    NSParagraphStyleAttributeName: paragraph,
                } range:NSMakeRange(0, piece.length)];
                [out appendAttributedString:piece];
            }
        } else {
            NSString *pieceText = span.displayText.length ? span.displayText : [text substringWithRange:span.range];
            NSMutableDictionary *pieceAttrs = [attributes mutableCopy];
            if (span.highlightColor) pieceAttrs[NSForegroundColorAttributeName] = span.highlightColor;
            if (span.linkURL) pieceAttrs[BNCommentLinkURLAttribute] = span.linkURL;
            if (span.underlineLink) pieceAttrs[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:pieceText attributes:pieceAttrs]];
            if (span.isSearchWord && span.linkURL) {
                CGFloat iconSide = MAX(8.5, round(font.pointSize * 0.62));
                UIColor *iconColor = span.highlightColor ?: linkColor;
                UIImage *searchImg = [self searchSuperscriptImageForSide:iconSide color:iconColor];
                if (searchImg) {
                    NSTextAttachment *attachment = [NSTextAttachment new];
                    attachment.image = searchImg;
                    attachment.bounds = CGRectMake(1.0, font.capHeight - iconSide * 0.52, iconSide, iconSide);
                    NSMutableAttributedString *iconPiece = [[NSMutableAttributedString alloc] initWithAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
                    NSDictionary *iconAttrs = @{
                        NSParagraphStyleAttributeName: paragraph,
                        BNCommentLinkURLAttribute: span.linkURL,
                    };
                    [iconPiece addAttributes:iconAttrs range:NSMakeRange(0, iconPiece.length)];
                    [out appendAttributedString:iconPiece];
                }
            }
        }
        cursor = NSMaxRange(span.range);
    }
    if (cursor < text.length) {
        NSString *tail = [text substringFromIndex:cursor];
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:tail attributes:attributes]];
    }
    return out;
}

#pragma mark - Cached Comment & Preview Builders

+ (nullable NSAttributedString *)cachedAttributedStringForKey:(NSString *)key {
    if (!key.length) return nil;
    BNCommentTextCacheEntry *entry = [[self attributedCache] objectForKey:key];
    if (!entry) return nil;
    if (entry.pendingEmojiURLs.count > 0) {
        BNImageLoader *loader = [BNImageLoader sharedLoader];
        for (NSString *url in entry.pendingEmojiURLs) {
            if ([loader cachedEmojiAtURL:url] != nil || [self isEmojiURLFailedRecently:url]) {
                [[self attributedCache] removeObjectForKey:key];
                return nil;
            }
        }
        NSMutableSet<NSString *> *activeCollector = [self currentPendingCollector];
        if (activeCollector) {
            [activeCollector unionSet:entry.pendingEmojiURLs];
        }
    }
    return entry.attributedString;
}

+ (void)storeAttributedString:(NSAttributedString *)string
                  pendingURLs:(NSSet<NSString *> *)pending
                       forKey:(NSString *)key {
    if (!key.length || !string) return;
    BNCommentTextCacheEntry *entry = [BNCommentTextCacheEntry new];
    entry.attributedString = string;
    entry.pendingEmojiURLs = pending ?: [NSSet set];
    [[self attributedCache] setObject:entry forKey:key];
}

+ (NSString *)bodyCacheKeyForComment:(BNComment *)comment font:(UIFont *)font {
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat bodyLineSpacing = [theme lineSpacing:BNTextRoleCommentBody];
    NSUInteger searchCount = 0;
    for (BNCommentJumpURL *jump in comment.jumpUrls) {
        if (jump.isSearch) searchCount += 1;
    }
    return [NSString stringWithFormat:@"b2:%lld:%d:%.1f:%.1f:%lu:%lu:%lld:%lu:%lu:%lu:%lu",
            comment.rpid,
            theme.isDark,
            font.pointSize,
            bodyLineSpacing,
            (unsigned long)comment.message.length,
            (unsigned long)[comment.replyToName hash],
            comment.replyToMid,
            (unsigned long)comment.atTargets.count,
            (unsigned long)comment.jumpUrls.count,
            (unsigned long)searchCount,
            (unsigned long)comment.emojis.count];
}

+ (NSString *)previewCacheKeyForComment:(BNComment *)comment bodyFont:(UIFont *)bodyFont {
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat previewLineSpacing = [theme lineSpacing:BNTextRoleCommentPreview];
    NSUInteger searchCount = 0;
    for (BNCommentJumpURL *jump in comment.jumpUrls) {
        if (jump.isSearch) searchCount += 1;
    }
    return [NSString stringWithFormat:@"p2:%lld:%d:%d:%.1f:%.1f:%lu:%lu:%lld:%lu:%lu:%lu",
            comment.rpid,
            theme.isDark,
            comment.isUp,
            bodyFont.pointSize,
            previewLineSpacing,
            (unsigned long)comment.message.length,
            (unsigned long)[comment.replyToName hash],
            comment.replyToMid,
            (unsigned long)comment.atTargets.count,
            (unsigned long)(comment.jumpUrls.count + comment.pictures.count),
            (unsigned long)searchCount];
}

+ (NSAttributedString *)bodyForComment:(BNComment *)comment font:(UIFont *)font color:(UIColor *)color {
    if (!comment) {
        return [[NSAttributedString alloc] initWithString:@"" attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: color}];
    }
    NSString *cacheKey = [self bodyCacheKeyForComment:comment font:font];
    NSAttributedString *cached = [self cachedAttributedStringForKey:cacheKey];
    if (cached) return cached;

    __block NSMutableAttributedString *out = nil;
    NSSet<NSString *> *pending = [self collectPendingURLsDuringBlock:^{
        BNTheme *theme = [BNTheme sharedTheme];
        UIColor *linkColor = [theme color:BNColorRoleReplyLink];
        CGFloat bodyLineSpacing = [theme lineSpacing:BNTextRoleCommentBody];
        NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
        paragraph.lineSpacing = bodyLineSpacing;
        paragraph.lineBreakMode = NSLineBreakByWordWrapping;

        out = [NSMutableAttributedString new];
        if (comment.replyToName.length) {
            NSDictionary *replyPrefixAttrs = @{
                NSFontAttributeName: font,
                NSForegroundColorAttributeName: [theme color:BNColorRoleTextTertiary],
                NSParagraphStyleAttributeName: paragraph,
            };
            NSMutableDictionary *targetAttrs = [@{
                NSFontAttributeName: font,
                NSForegroundColorAttributeName: [theme color:BNColorRoleTextSecondary],
                NSParagraphStyleAttributeName: paragraph,
            } mutableCopy];
            long long targetMid = [self resolvedReplyTargetMidForComment:comment];
            NSURL *targetURL = [self userSpaceURLForMid:targetMid name:comment.replyToName];
            if (targetURL) {
                targetAttrs[BNCommentLinkURLAttribute] = targetURL;
            }
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"回复 " attributes:replyPrefixAttrs]];
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"@%@", comment.replyToName] attributes:targetAttrs]];
            NSString *colon = comment.replyBody.length ? @"：" : @"";
            if (colon.length) {
                [out appendAttributedString:[[NSAttributedString alloc] initWithString:colon attributes:replyPrefixAttrs]];
            }
        }

        NSString *bodyText = comment.replyToName.length ? (comment.replyBody ?: @"") : (comment.replyBody.length ? comment.replyBody : comment.message);
        if (bodyText.length) {
            NSAttributedString *body = [self attributedStringWithMessage:bodyText
                                                                  emojis:comment.emojis
                                                               atTargets:comment.atTargets
                                                                jumpUrls:comment.jumpUrls
                                                                    font:font
                                                                   color:color
                                                             accentColor:linkColor
                                                               linkColor:linkColor
                                                             lineSpacing:bodyLineSpacing
                                                           lineBreakMode:NSLineBreakByWordWrapping
                                                          allowLargeSize:YES];
            [out appendAttributedString:body];
        }
        if (!out.length) {
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"" attributes:@{
                NSFontAttributeName: font,
                NSForegroundColorAttributeName: color,
                NSParagraphStyleAttributeName: paragraph,
            }]];
        }
    }];
    NSMutableSet<NSString *> *activeCollector = [self currentPendingCollector];
    if (activeCollector && pending.count > 0) {
        [activeCollector unionSet:pending];
    }
    NSAttributedString *immutable = out.copy;
    [self storeAttributedString:immutable pendingURLs:pending forKey:cacheKey];
    return immutable;
}

+ (NSAttributedString *)replyPreviewForComment:(BNComment *)comment {
    BNTheme *theme = [BNTheme sharedTheme];
    return [self replyPreviewForComment:comment
                               nameFont:[theme font:BNTextRoleCommentPreview]
                               bodyFont:[theme font:BNTextRoleCommentPreview]
                              nameColor:[theme color:BNColorRoleReplyLink]
                              bodyColor:[theme color:BNColorRoleTextSecondary]];
}

+ (NSAttributedString *)replyPreviewForComment:(BNComment *)comment
                                      nameFont:(UIFont *)nameFont
                                      bodyFont:(UIFont *)bodyFont
                                     nameColor:(UIColor *)nameColor
                                     bodyColor:(UIColor *)bodyColor {
    if (!comment) return [[NSAttributedString alloc] initWithString:@""];
    NSString *cacheKey = [self previewCacheKeyForComment:comment bodyFont:bodyFont];
    NSAttributedString *cached = [self cachedAttributedStringForKey:cacheKey];
    if (cached) return cached;

    __block NSMutableAttributedString *out = nil;
    NSSet<NSString *> *pending = [self collectPendingURLsDuringBlock:^{
        BNTheme *theme = [BNTheme sharedTheme];
        UIColor *authorColor = nameColor;
        UIColor *linkColor = [theme color:BNColorRoleReplyLink];
        CGFloat previewLineSpacing = [theme lineSpacing:BNTextRoleCommentPreview];
        NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
        paragraph.lineSpacing = previewLineSpacing;
        paragraph.lineBreakMode = NSLineBreakByWordWrapping;

        NSDictionary *authorAttrs = @{
            NSFontAttributeName: nameFont,
            NSForegroundColorAttributeName: authorColor,
            NSParagraphStyleAttributeName: paragraph,
        };
        NSDictionary *bodyAttrs = @{
            NSFontAttributeName: bodyFont,
            NSForegroundColorAttributeName: bodyColor,
            NSParagraphStyleAttributeName: paragraph,
        };
        NSDictionary *pictureTagAttrs = @{
            NSFontAttributeName: bodyFont,
            NSForegroundColorAttributeName: authorColor,
            NSParagraphStyleAttributeName: paragraph,
        };
        NSDictionary *replyPrefixAttrs = @{
            NSFontAttributeName: bodyFont,
            NSForegroundColorAttributeName: [theme color:BNColorRoleTextTertiary],
            NSParagraphStyleAttributeName: paragraph,
        };
        NSMutableDictionary *replyTargetAttrs = [@{
            NSFontAttributeName: bodyFont,
            NSForegroundColorAttributeName: [theme color:BNColorRoleTextSecondary],
            NSParagraphStyleAttributeName: paragraph,
        } mutableCopy];

        NSString *author = comment.uname.length ? comment.uname : @"用户";
        out = [[NSMutableAttributedString alloc] initWithString:author attributes:authorAttrs];
        if (comment.isUp) {
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:@" " attributes:bodyAttrs]];
            NSTextAttachment *badge = [NSTextAttachment new];
            badge.image = [self upBadgeImage];
            badge.bounds = CGRectMake(0, -2.0, 24.0, 13.0);
            NSMutableAttributedString *badgeStr = [[NSMutableAttributedString alloc] initWithAttributedString:[NSAttributedString attributedStringWithAttachment:badge]];
            [badgeStr addAttribute:NSParagraphStyleAttributeName value:paragraph range:NSMakeRange(0, badgeStr.length)];
            [out appendAttributedString:badgeStr];
        }

        if (comment.replyToName.length) {
            long long targetMid = [self resolvedReplyTargetMidForComment:comment];
            NSURL *targetURL = [self userSpaceURLForMid:targetMid name:comment.replyToName];
            if (targetURL) {
                replyTargetAttrs[BNCommentLinkURLAttribute] = targetURL;
            }
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:@" 回复 " attributes:replyPrefixAttrs]];
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"@%@", comment.replyToName] attributes:replyTargetAttrs]];
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"：" attributes:replyPrefixAttrs]];
        } else {
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"：" attributes:bodyAttrs]];
        }

        NSString *bodyText = comment.replyToName.length ? (comment.replyBody ?: @"") : (comment.replyBody.length ? comment.replyBody : comment.message);
        if (bodyText.length) {
            NSAttributedString *body = [self attributedStringWithMessage:bodyText
                                                                  emojis:comment.emojis
                                                               atTargets:comment.atTargets
                                                                jumpUrls:comment.jumpUrls
                                                                    font:bodyFont
                                                                   color:bodyColor
                                                             accentColor:linkColor
                                                               linkColor:linkColor
                                                             lineSpacing:previewLineSpacing
                                                           lineBreakMode:NSLineBreakByWordWrapping
                                                          allowLargeSize:NO];
            [out appendAttributedString:body];
        } else if (comment.pictures.count > 0) {
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"[图片]" attributes:pictureTagAttrs]];
        }
    }];
    NSMutableSet<NSString *> *activeCollector = [self currentPendingCollector];
    if (activeCollector && pending.count > 0) {
        [activeCollector unionSet:pending];
    }
    NSAttributedString *immutable = out.copy;
    [self storeAttributedString:immutable pendingURLs:pending forKey:cacheKey];
    return immutable;
}

+ (NSString *)headerMetaForComment:(BNComment *)comment {
    if (!comment) return @"";
    NSString *date = comment.ctime > 0 ? BNFormatCommentDate(comment.ctime) : (comment.timeText ?: @"");
    NSString *location = [comment.location stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    if ([location hasPrefix:@"IP属地："]) {
        location = [location substringFromIndex:[@"IP属地：" length]];
    } else if ([location hasPrefix:@"IP属地:"]) {
        location = [location substringFromIndex:[@"IP属地:" length]];
    } else if ([location hasPrefix:@"IP属地"]) {
        location = [location substringFromIndex:[@"IP属地" length]];
    }
    location = [location stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (date.length && location.length) {
        return [NSString stringWithFormat:@"%@ · %@", date, location];
    }
    return date.length ? date : location;
}

#pragma mark - TextKit Height Measurement & Cache

+ (CGFloat)heightForAttributedString:(NSAttributedString *)string width:(CGFloat)width {
    return [self heightForAttributedString:string width:width maxLines:0 isTruncated:NULL];
}

+ (BNCommentTextKitEngine *)threadTextKitEngine {
    NSMutableDictionary *dict = NSThread.currentThread.threadDictionary;
    BNCommentTextKitEngine *engine = dict[BNCommentTextKitThreadKey];
    if (!engine) {
        engine = [[BNCommentTextKitEngine alloc] init];
        dict[BNCommentTextKitThreadKey] = engine;
    }
    return engine;
}

+ (CGFloat)heightForAttributedString:(NSAttributedString *)string
                               width:(CGFloat)width
                            maxLines:(NSInteger)maxLines
                         isTruncated:(nullable BOOL *)isTruncated {
    if (isTruncated) *isTruncated = NO;
    if (!string.length || width <= 0) return 0;

    BNCommentTextKitEngine *engine = [self threadTextKitEngine];
    NSTextStorage *textStorage = engine.textStorage;
    NSLayoutManager *layoutManager = engine.layoutManager;
    NSTextContainer *textContainer = engine.textContainer;
    NSAttributedString *emptyString = engine.emptyString;

    textContainer.size = CGSizeMake(width, CGFLOAT_MAX);
    textContainer.maximumNumberOfLines = 0;
    textContainer.lineBreakMode = NSLineBreakByWordWrapping;
    [textStorage setAttributedString:string];

    NSUInteger numberOfGlyphs = layoutManager.numberOfGlyphs;
    NSUInteger glyphIndex = 0;
    NSInteger lineCount = 0;
    CGRect maxLineRect = CGRectZero;
    CGRect lastLineRect = CGRectZero;
    while (glyphIndex < numberOfGlyphs) {
        NSRange lineGlyphRange = NSMakeRange(0, 0);
        CGRect rect = [layoutManager lineFragmentRectForGlyphAtIndex:glyphIndex effectiveRange:&lineGlyphRange];
        if (lineGlyphRange.length == 0) break;
        lineCount += 1;
        lastLineRect = rect;
        if (maxLines > 0 && lineCount == maxLines) {
            maxLineRect = rect;
        }
        if (maxLines > 0 && lineCount > maxLines) {
            break;
        }
        glyphIndex = NSMaxRange(lineGlyphRange);
    }

    BOOL truncated = (maxLines > 0 && lineCount > maxLines);
    if (isTruncated) *isTruncated = truncated;

    CGFloat measured = 0.0;
    if (truncated) {
        measured = CGRectGetMaxY(maxLineRect);
    } else {
        measured = CGRectGetMaxY(lastLineRect);
        CGRect extra = layoutManager.extraLineFragmentRect;
        if (!CGRectIsEmpty(extra)) {
            measured = MAX(measured, CGRectGetMaxY(extra));
        }
    }
    if (maxLines > 0) {
        textContainer.maximumNumberOfLines = (NSUInteger)maxLines;
        textContainer.lineBreakMode = NSLineBreakByTruncatingTail;
        [layoutManager ensureLayoutForTextContainer:textContainer];
        CGRect used = [layoutManager usedRectForTextContainer:textContainer];
        measured = MAX(measured, CGRectGetMaxY(used));
        textContainer.maximumNumberOfLines = 0;
        textContainer.lineBreakMode = NSLineBreakByWordWrapping;
    }
    [textStorage setAttributedString:emptyString];
    return ceil(measured) + 4.0;
}

+ (CGFloat)heightForCommentBody:(nullable NSAttributedString *)body
                          width:(CGFloat)width
                       expanded:(BOOL)expanded
                  minimumHeight:(CGFloat)minimumHeight
                    showsToggle:(nullable BOOL *)showsToggle {
    if (showsToggle) *showsToggle = NO;
    if (!body.length) return 0;
    BOOL collapsedTruncated = NO;
    CGFloat collapsedHeight = [self heightForAttributedString:body
                                                        width:width
                                                     maxLines:BNCommentCollapsedMaxLines
                                                  isTruncated:&collapsedTruncated];
    if (showsToggle) *showsToggle = collapsedTruncated;
    if (expanded && collapsedTruncated) {
        return MAX([self heightForAttributedString:body width:width maxLines:0 isTruncated:NULL], minimumHeight);
    }
    return MAX(collapsedHeight, minimumHeight);
}

+ (CGFloat)cachedHeightForCommentBody:(BNComment *)comment
                                 font:(UIFont *)font
                                color:(UIColor *)color
                                width:(CGFloat)width
                             expanded:(BOOL)expanded
                        minimumHeight:(CGFloat)minimumHeight
                          showsToggle:(nullable BOOL *)showsToggle {
    if (showsToggle) *showsToggle = NO;
    if (!comment || width <= 0) return 0;
    NSString *bodyKey = [self bodyCacheKeyForComment:comment font:font];
    long widthHalf = lrint(width * 2.0);
    NSString *fullKey = [NSString stringWithFormat:@"bh:%@:%ld:%d:%.1f", bodyKey, widthHalf, expanded, minimumHeight];
    BNCommentHeightCacheEntry *entry = [[self heightCache] objectForKey:fullKey];
    if (entry) {
        if (showsToggle) *showsToggle = entry.truncated;
        return entry.height;
    }

    NSAttributedString *body = [self bodyForComment:comment font:font color:color];
    if (!body.length) return 0;
    BOOL toggle = NO;
    CGFloat h = [self heightForCommentBody:body width:width expanded:expanded minimumHeight:minimumHeight showsToggle:&toggle];
    BNCommentHeightCacheEntry *stored = [BNCommentHeightCacheEntry new];
    stored.height = h;
    stored.truncated = toggle;
    [[self heightCache] setObject:stored forKey:fullKey];
    if (showsToggle) *showsToggle = toggle;
    return h;
}

+ (CGFloat)cachedPreviewRowHeightForReply:(BNComment *)reply
                                    width:(CGFloat)width {
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat minLineHeight = [theme lineHeight:BNTextRoleCommentPreview];
    if (!reply || width <= 0) return minLineHeight;
    UIFont *previewFont = [theme font:BNTextRoleCommentPreview];
    NSString *previewKey = [self previewCacheKeyForComment:reply bodyFont:previewFont];
    long widthHalf = lrint(width * 2.0);
    NSString *fullKey = [NSString stringWithFormat:@"ph:%@:%ld", previewKey, widthHalf];
    BNCommentHeightCacheEntry *entry = [[self heightCache] objectForKey:fullKey];
    if (entry) return entry.height;

    NSAttributedString *text = [self replyPreviewForComment:reply];
    CGFloat h = MAX([self heightForAttributedString:text width:width maxLines:2 isTruncated:NULL], minLineHeight);
    BNCommentHeightCacheEntry *stored = [BNCommentHeightCacheEntry new];
    stored.height = h;
    [[self heightCache] setObject:stored forKey:fullKey];
    return h;
}

+ (UIImage *)transparentEmojiPlaceholderOfSide:(CGFloat)side {
    @synchronized (self) {
        static UIImage *image20;
        static UIImage *image24;
        if (side > BNEmojiSide + 0.5) {
            if (!image24) {
                UIGraphicsBeginImageContextWithOptions(CGSizeMake(BNEmojiLargeSide, BNEmojiLargeSide), NO, 1);
                image24 = UIGraphicsGetImageFromCurrentImageContext();
                UIGraphicsEndImageContext();
            }
            return image24;
        }
        if (!image20) {
            UIGraphicsBeginImageContextWithOptions(CGSizeMake(BNEmojiSide, BNEmojiSide), NO, 1);
            image20 = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
        }
        return image20;
    }
}

+ (void)postEmojiLoadedForURL:(NSString *)url failed:(BOOL)failed {
    NSDictionary *info = url.length ? @{@"url": url, @"failed": @(failed)} : @{};
    [[NSNotificationCenter defaultCenter] postNotificationName:BNCommentEmojiDidLoadNotification object:nil userInfo:info];
}

@end
