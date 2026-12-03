#import "BNCommentCell.h"
#import "BNTheme.h"
#import "BNImageLoader.h"
#import "BNCommentText.h"
#import "BNCommentTextView.h"
#import "BNComponents.h"
#import "BNAccountSession.h"

const CGFloat BNCommentEdgeInset = 18.0;
const CGFloat BNAvatarSide = 40.0;
const CGFloat BNAvatarGap = 12.0;
const CGFloat BNContentX = 52.0;
const CGFloat BNCommentTop = 18.0;
const CGFloat BNCommentBottom = 16.0;

static NSCache<NSString *, NSNumber *> *BNCommentTextWidthCache(void) {
    static NSCache<NSString *, NSNumber *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 600;
    });
    return cache;
}

static CGFloat BNCommentMeasureWidth(NSString * _Nullable text, UIFont * _Nullable font) {
    if (!text.length || !font) return 0.0;
    NSString *key = [NSString stringWithFormat:@"%.2f|%@|%@", font.pointSize, font.fontName, text];
    NSCache<NSString *, NSNumber *> *cache = BNCommentTextWidthCache();
    NSNumber *cached = [cache objectForKey:key];
    if (cached) return (CGFloat)cached.doubleValue;
    CGFloat w = ceil([text sizeWithAttributes:@{NSFontAttributeName: font}].width);
    [cache setObject:@(w) forKey:key];
    return w;
}

@interface BNHitButton : UIButton
@property (nonatomic, assign) UIEdgeInsets hitOutsets;
@end
@implementation BNHitButton
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _hitOutsets = UIEdgeInsetsMake(6, 6, 6, 6);
    }
    return self;
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    (void)event;
    if (self.hidden || !self.userInteractionEnabled || self.alpha <= 0.01) return NO;
    CGRect expanded = CGRectMake(CGRectGetMinX(self.bounds) - self.hitOutsets.left,
                                 CGRectGetMinY(self.bounds) - self.hitOutsets.top,
                                 CGRectGetWidth(self.bounds) + self.hitOutsets.left + self.hitOutsets.right,
                                 CGRectGetHeight(self.bounds) + self.hitOutsets.top + self.hitOutsets.bottom);
    return CGRectContainsPoint(expanded, point);
}
@end

@implementation BNCommentAuthorHitButton
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    (void)event;
    if (self.hidden || !self.userInteractionEnabled || self.alpha <= 0.01) return NO;
    return CGRectContainsPoint(self.avatarHitRect, point)
        || CGRectContainsPoint(self.nameHitRect, point);
}
@end

@interface BNCommentBadge ()
@property (nonatomic, strong) UIImageView *levelImageView;
@end

@implementation BNCommentBadge

+ (instancetype)pillBadgeWithText:(nullable NSString *)text {
    BNCommentBadge *badge = [[self alloc] initWithFrame:CGRectZero];
    badge.text = text;
    return badge;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _horizontalPadding = 4.0;
    self.textAlignment = NSTextAlignmentCenter;
    self.font = [[BNTheme sharedTheme] font:BNTextRoleBadge];
    self.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusMicro];
    self.clipsToBounds = NO;
    _levelImageView = [UIImageView new];
    _levelImageView.contentMode = UIViewContentModeScaleAspectFit;
    _levelImageView.hidden = YES;
    [self addSubview:_levelImageView];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!self.levelImageView.hidden && self.levelImageView.image) {
        CGSize sz = self.levelImageView.image.size;
        CGFloat y = round((CGRectGetHeight(self.bounds) - sz.height) * 0.5 * 2.0) * 0.5;
        self.levelImageView.frame = CGRectMake(0.0, y, sz.width, sz.height);
    }
}

- (void)configureLevelForComment:(nullable BNComment *)comment {
    if (!comment || comment.level < 0 || comment.level > 6) {
        self.hidden = YES;
        self.text = @"";
        self.levelImageView.hidden = YES;
        self.levelImageView.image = nil;
        return;
    }
    self.hidden = NO;
    self.text = @"";
    self.backgroundColor = UIColor.clearColor;
    self.clipsToBounds = NO;
    self.levelImageView.hidden = NO;
    [self applyLevelThemeForComment:comment];
}

- (void)applyLevelThemeForComment:(nullable BNComment *)comment {
    if (self.hidden || !comment || comment.level < 0 || comment.level > 6) return;
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL senior = comment.isSenior && comment.level >= 6;
    self.levelImageView.image = [theme commentLevelBadgeImageForLevel:comment.level isSenior:senior];
    self.levelImageView.tintColor = nil;
    self.backgroundColor = UIColor.clearColor;
    [self setNeedsLayout];
}

- (void)configureUpBadge {
    self.text = @"";
    self.backgroundColor = UIColor.clearColor;
    self.clipsToBounds = NO;
    self.levelImageView.hidden = NO;
    self.levelImageView.image = [[BNTheme sharedTheme] commentUpBadgeImage];
    self.levelImageView.tintColor = nil;
    [self setNeedsLayout];
}

- (void)configureTopBadge {
    BNTheme *theme = [BNTheme sharedTheme];
    self.text = @"";
    self.backgroundColor = UIColor.clearColor;
    self.clipsToBounds = NO;
    self.levelImageView.hidden = NO;
    self.levelImageView.image = [theme commentTopBadgeImage];
    self.levelImageView.tintColor = [theme color:BNColorRoleAccent];
    [self setNeedsLayout];
}

- (CGFloat)preferredWidth {
    if (self.hidden) return 0;
    if (!self.levelImageView.hidden && self.levelImageView.image) {
        return ceil(self.levelImageView.image.size.width);
    }
    if (!self.text.length) return 0;
    CGFloat textWidth = BNCommentMeasureWidth(self.text, self.font);
    return MAX(24.0, textWidth + self.horizontalPadding * 2.0);
}

@end

#pragma mark - Image Grid

@interface BNCommentImageGridView ()
@property (nonatomic, copy) NSArray<BNCommentPicture *> *pictures;
@property (nonatomic, strong) NSArray<UIImageView *> *imageViews;
@property (nonatomic, strong) NSMutableArray *imageLoadTokens;
@property (nonatomic, assign) CGFloat layoutWidth;
@property (nonatomic, assign) NSInteger imageGeneration;
@end

@implementation BNCommentImageGridView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.clipsToBounds = NO;
    _imageLoadTokens = [NSMutableArray array];
    NSMutableArray<UIImageView *> *views = [NSMutableArray arrayWithCapacity:9];
    CGFloat radius = [[BNTheme sharedTheme] radius:BNRadiusControl];
    for (NSInteger index = 0; index < 9; index++) {
        UIImageView *iv = [UIImageView new];
        iv.contentMode = UIViewContentModeScaleAspectFill;
        iv.clipsToBounds = YES;
        iv.layer.cornerRadius = radius;
        iv.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
        iv.userInteractionEnabled = YES;
        iv.hidden = YES;
        iv.tag = index;
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(imageTapped:)];
        [iv addGestureRecognizer:tap];
        [self addSubview:iv];
        [views addObject:iv];
    }
    _imageViews = views.copy;
    [self applyTheme];
    return self;
}

+ (CGSize)singleImageSizeForPicture:(BNCommentPicture *)picture maxWidth:(CGFloat)maxWidth {
    (void)picture;
    CGFloat w = MIN(MAX(maxWidth, 80.0), 110.0);
    CGFloat h = round(w * 82.0 / 110.0);
    return CGSizeMake(w, h);
}

+ (CGFloat)heightForPictures:(NSArray<BNCommentPicture *> *)pictures width:(CGFloat)width {
    NSInteger count = MIN((NSInteger)pictures.count, 9);
    if (count <= 0 || width <= 0) return 0;
    if (count == 1) {
        return [self singleImageSizeForPicture:pictures.firstObject maxWidth:width].height;
    }
    CGFloat gap = 6.0;
    NSInteger cols = (count == 2 || count == 4) ? 2 : 3;
    CGFloat tileW = MIN(floor((width - gap * (cols - 1)) / cols), 110.0);
    CGFloat tileH = round(tileW * 82.0 / 110.0);
    NSInteger rows = (count + cols - 1) / cols;
    return rows * tileH + (rows - 1) * gap;
}

- (void)dealloc {
    [self cancelPendingImageLoads];
}

- (void)cancelPendingImageLoads {
    if (self.imageLoadTokens.count == 0) return;
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (id token in self.imageLoadTokens) {
        [loader cancelImageLoad:token];
    }
    [self.imageLoadTokens removeAllObjects];
}

- (void)reset {
    [self cancelPendingImageLoads];
    self.imageGeneration += 1;
    self.pictures = @[];
    self.openImageHandler = nil;
    for (UIImageView *iv in self.imageViews) {
        iv.hidden = YES;
        iv.image = nil;
    }
}

- (void)configureWithPictures:(NSArray<BNCommentPicture *> *)pictures width:(CGFloat)width {
    self.imageGeneration += 1;
    NSInteger generation = self.imageGeneration;
    NSArray<BNCommentPicture *> *incoming = pictures ?: @[];
    BOOL samePictures = (incoming.count == self.pictures.count);
    if (samePictures) {
        for (NSInteger i = 0; i < (NSInteger)incoming.count; i++) {
            if (![incoming[i].url isEqualToString:self.pictures[i].url]) {
                samePictures = NO;
                break;
            }
        }
    }
    self.pictures = incoming;
    self.layoutWidth = width;
    NSInteger count = MIN((NSInteger)self.pictures.count, 9);
    self.hidden = count == 0;
    if (samePictures && count > 0) {
        [self setNeedsLayout];
        return;
    }

    [self cancelPendingImageLoads];
    CGFloat requestWidth = count == 1 ? 420.0 : 240.0;
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    UIColor *skeletonColor = [[BNTheme sharedTheme] color:BNColorRoleSkeleton];
    for (NSInteger index = 0; index < (NSInteger)self.imageViews.count; index++) {
        UIImageView *iv = self.imageViews[index];
        if (index >= count) {
            iv.hidden = YES;
            iv.image = nil;
            continue;
        }
        iv.hidden = NO;
        BNCommentPicture *pic = self.pictures[index];
        if (!pic.url.length) {
            iv.image = nil;
            iv.backgroundColor = skeletonColor;
            continue;
        }
        UIImage *cached = [loader cachedAspectImageAtURL:pic.url targetWidth:requestWidth];
        if (cached) {
            iv.image = cached;
            iv.backgroundColor = UIColor.clearColor;
            continue;
        }
        iv.image = nil;
        iv.backgroundColor = skeletonColor;
        __weak typeof(self) weakSelf = self;
        id token = [loader loadAspectImageAtURL:pic.url targetWidth:requestWidth completion:^(UIImage *image) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || generation != self.imageGeneration || !image) return;
            iv.image = image;
            iv.backgroundColor = UIColor.clearColor;
        }];
        if (token) {
            [self.imageLoadTokens addObject:token];
        }
    }
    [self setNeedsLayout];
}

- (CGRect)imageRectAtIndex:(NSInteger)index inView:(nullable UIView *)targetView {
    if (index < 0 || index >= (NSInteger)self.imageViews.count) return CGRectZero;
    UIImageView *iv = self.imageViews[index];
    if (iv.hidden || CGRectIsEmpty(iv.bounds)) return CGRectZero;
    return [iv convertRect:iv.bounds toView:targetView];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    NSInteger count = MIN((NSInteger)self.pictures.count, 9);
    if (count <= 0) return;
    CGFloat width = CGRectGetWidth(self.bounds);
    if (width <= 0) width = self.layoutWidth;
    if (count == 1) {
        CGSize sz = [BNCommentImageGridView singleImageSizeForPicture:self.pictures.firstObject maxWidth:width];
        self.imageViews[0].frame = CGRectMake(0, 0, sz.width, sz.height);
        return;
    }
    CGFloat gap = 6.0;
    NSInteger cols = (count == 2 || count == 4) ? 2 : 3;
    CGFloat tileW = MIN(floor((width - gap * (cols - 1)) / cols), 110.0);
    CGFloat tileH = round(tileW * 82.0 / 110.0);
    for (NSInteger index = 0; index < count; index++) {
        NSInteger col = index % cols;
        NSInteger row = index / cols;
        self.imageViews[index].frame = CGRectMake(col * (tileW + gap), row * (tileH + gap), tileW, tileH);
    }
}

- (void)imageTapped:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateEnded) return;
    NSInteger index = tap.view.tag;
    if (self.openImageHandler && index >= 0 && index < (NSInteger)self.pictures.count) {
        self.openImageHandler(index);
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *bg = [theme color:BNColorRoleSkeleton];
    CGColorRef border = [[theme color:BNColorRoleCardBorder] CGColor];
    for (UIImageView *iv in self.imageViews) {
        if (!iv.image) iv.backgroundColor = bg;
        iv.layer.borderColor = border;
    }
}

@end

#pragma mark - Action Bar

static const CGFloat BNActionIconSide = 20.0;
static const CGFloat BNActionGap = 20.0;
static const CGFloat BNActionLikeLabelGap = 4.0;
static const CGFloat BNActionSingleLineHeight = 28.0;
static const CGFloat BNActionTwoLineHeight = 28.0;
static const CGFloat BNActionUpLikedGap = 6.0;
static const CGFloat BNActionUpLikedHeight = 20.0;

@interface BNCommentActionBarView ()
@property (nonatomic, strong) UIImageView *likeIcon;
@property (nonatomic, strong) UILabel *likeLabel;
@property (nonatomic, strong) BNHitButton *likeButton;
@property (nonatomic, strong) BNHitButton *hateButton;
@property (nonatomic, strong) BNHitButton *shareButton;
@property (nonatomic, strong) BNHitButton *replyButton;
@property (nonatomic, strong, readwrite) BNCommentBadge *upLikedBadge;
@property (nonatomic, assign, readwrite) BOOL twoLineLayout;
@property (nonatomic, strong, nullable) BNComment *comment;
@property (nonatomic, assign) NSInteger cachedIconDark;
@property (nonatomic, assign) NSInteger cachedLikedState;
@property (nonatomic, assign) NSInteger cachedHatedState;
@property (nonatomic, assign) CGFloat cachedLikeTextWidth;
@property (nonatomic, assign) CGFloat cachedUpLikedBadgeWidth;
@end

@implementation BNCommentActionBarView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _cachedIconDark = -1;
    _cachedLikedState = -1;
    _cachedHatedState = -1;
    BNTheme *theme = [BNTheme sharedTheme];
    UIEdgeInsets actionOutsets = UIEdgeInsetsMake(8.0, 6.0, 8.0, 6.0);
    UIEdgeInsets farRightOutsets = UIEdgeInsetsMake(8.0, 6.0, 8.0, 10.0);

    _likeIcon = [[UIImageView alloc] initWithImage:[theme iconNamed:@"thumb-up" size:20 filled:NO]];
    _likeIcon.contentMode = UIViewContentModeScaleAspectFit;
    [self addSubview:_likeIcon];

    _likeLabel = [UILabel new];
    _likeLabel.font = [theme font:BNTextRoleCommentTime];
    _likeLabel.textAlignment = NSTextAlignmentLeft;
    [self addSubview:_likeLabel];

    _likeButton = [BNHitButton buttonWithType:UIButtonTypeCustom];
    _likeButton.hitOutsets = actionOutsets;
    _likeButton.accessibilityLabel = @"点赞评论";
    [_likeButton addTarget:self action:@selector(likeTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_likeButton];

    _hateButton = [BNHitButton buttonWithType:UIButtonTypeCustom];
    _hateButton.hitOutsets = actionOutsets;
    _hateButton.accessibilityLabel = @"踩评论";
    [_hateButton addTarget:self action:@selector(hateTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_hateButton];

    _replyButton = [BNHitButton buttonWithType:UIButtonTypeCustom];
    _replyButton.hitOutsets = actionOutsets;
    _replyButton.accessibilityLabel = @"回复评论";
    [_replyButton addTarget:self action:@selector(replyTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_replyButton];

    _shareButton = [BNHitButton buttonWithType:UIButtonTypeCustom];
    _shareButton.hitOutsets = farRightOutsets;
    _shareButton.accessibilityLabel = @"更多操作";
    [_shareButton addTarget:self action:@selector(shareTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_shareButton];

    _upLikedBadge = [BNCommentBadge pillBadgeWithText:@"UP主觉得很赞"];
    _upLikedBadge.horizontalPadding = 6.0;
    _upLikedBadge.clipsToBounds = NO;
    _upLikedBadge.hidden = YES;
    [self addSubview:_upLikedBadge];

    [self applyTheme];
    return self;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    (void)event;
    return CGRectContainsPoint(CGRectInset(self.bounds, -10.0, -10.0), point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self) {
        return nil;
    }
    return hit;
}

+ (CGFloat)measureMetaWidth:(nullable NSString *)metaText {
    if (!metaText.length) return 0.0;
    UIFont *font = [[BNTheme sharedTheme] font:BNTextRoleCommentTime];
    return BNCommentMeasureWidth(metaText, font);
}

+ (CGFloat)likeTextWidthForComment:(nullable BNComment *)comment {
    if (!comment || comment.like <= 0) return 0.0;
    NSString *likeText = BNFormatCount(comment.like);
    if (!likeText.length) return 0.0;
    UIFont *font = [[BNTheme sharedTheme] font:BNTextRoleCommentTime];
    return MIN(MAX(BNCommentMeasureWidth(likeText, font), 10.0), 56.0);
}

+ (CGFloat)actionsWidthForComment:(nullable BNComment *)comment {
    CGFloat likeTextW = [self likeTextWidthForComment:comment];
    CGFloat likeGroupW = (likeTextW > 0.0)
        ? (BNActionIconSide + BNActionLikeLabelGap + likeTextW)
        : BNActionIconSide;
    return likeGroupW + BNActionGap * 3.0 + BNActionIconSide * 3.0;
}

+ (BOOL)usesTwoLineLayoutForComment:(nullable BNComment *)comment
                          metaWidth:(CGFloat)metaWidth
                              width:(CGFloat)width {
    (void)comment;
    (void)metaWidth;
    (void)width;
    return NO;
}

+ (BOOL)usesTwoLineLayoutForComment:(nullable BNComment *)comment
                           metaText:(nullable NSString *)metaText
                              width:(CGFloat)width {
    CGFloat metaW = [self measureMetaWidth:metaText];
    return [self usesTwoLineLayoutForComment:comment metaWidth:metaW width:width];
}

+ (CGFloat)heightForComment:(nullable BNComment *)comment {
    return [self heightForComment:comment metaWidth:0.0 width:0.0];
}

+ (CGFloat)heightForComment:(nullable BNComment *)comment width:(CGFloat)width {
    NSString *metaText = comment ? [BNCommentText headerMetaForComment:comment] : nil;
    CGFloat metaW = [self measureMetaWidth:metaText];
    return [self heightForComment:comment metaWidth:metaW width:width];
}

+ (CGFloat)heightForComment:(nullable BNComment *)comment
                  metaWidth:(CGFloat)metaWidth
                      width:(CGFloat)width {
    BOOL twoLine = [self usesTwoLineLayoutForComment:comment metaWidth:metaWidth width:width];
    CGFloat base = twoLine ? BNActionTwoLineHeight : BNActionSingleLineHeight;
    return base + (comment.upLiked ? (BNActionUpLikedGap + BNActionUpLikedHeight) : 0.0);
}

- (CGFloat)measureUpLikedBadgeWidth {
    if (!self.upLikedBadge.text.length) return 0.0;
    CGFloat textWidth = BNCommentMeasureWidth(self.upLikedBadge.text, self.upLikedBadge.font);
    return MAX(24.0, textWidth + self.upLikedBadge.horizontalPadding * 2.0);
}

- (void)configureWithComment:(nullable BNComment *)comment {
    [self configureWithComment:comment width:0.0 metaWidth:0.0];
}

- (void)configureWithComment:(nullable BNComment *)comment
                       width:(CGFloat)width
                   metaWidth:(CGFloat)metaWidth {
    self.comment = comment;
    self.twoLineLayout = [BNCommentActionBarView usesTwoLineLayoutForComment:comment
                                                                   metaWidth:metaWidth
                                                                       width:width];
    self.upLikedBadge.hidden = !comment.upLiked;
    if (!self.upLikedBadge.hidden && self.cachedUpLikedBadgeWidth <= 0.0) {
        self.cachedUpLikedBadgeWidth = [self measureUpLikedBadgeWidth];
    }
    NSString *likeText = comment.like > 0 ? BNFormatCount(comment.like) : @"";
    self.likeLabel.text = likeText;
    self.likeLabel.hidden = (comment.like <= 0);
    self.cachedLikeTextWidth = [BNCommentActionBarView likeTextWidthForComment:comment];
    [self syncThemeIfNeeded];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat rowY = 0.0;
    CGFloat iconY = rowY + (BNActionSingleLineHeight - BNActionIconSide) * 0.5;
    BOOL hasLikeText = !self.likeLabel.hidden && self.likeLabel.text.length > 0;
    CGFloat likeTextWidth = hasLikeText ? self.cachedLikeTextWidth : 0.0;
    CGFloat likeGroupWidth = hasLikeText
        ? (BNActionIconSide + BNActionLikeLabelGap + likeTextWidth)
        : BNActionIconSide;
    CGFloat startX = 0.0;

    self.likeIcon.frame = CGRectMake(startX, iconY, BNActionIconSide, BNActionIconSide);
    if (hasLikeText) {
        self.likeLabel.frame = CGRectMake(startX + BNActionIconSide + BNActionLikeLabelGap, rowY + 5.0, likeTextWidth, 18.0);
        self.likeButton.frame = CGRectMake(startX - 3.0, rowY, likeGroupWidth + 6.0, BNActionSingleLineHeight);
    } else {
        self.likeLabel.frame = CGRectZero;
        self.likeButton.frame = CGRectMake(startX - 3.0, rowY, BNActionIconSide + 6.0, BNActionSingleLineHeight);
    }

    CGFloat hateX = startX + likeGroupWidth + BNActionGap;
    self.hateButton.frame = CGRectMake(hateX - 3.0, rowY, BNActionIconSide + 6.0, BNActionSingleLineHeight);
    CGFloat replyX = hateX + BNActionIconSide + BNActionGap;
    self.replyButton.frame = CGRectMake(replyX - 3.0, rowY, BNActionIconSide + 6.0, BNActionSingleLineHeight);
    CGFloat shareX = replyX + BNActionIconSide + BNActionGap;
    self.shareButton.frame = CGRectMake(shareX - 3.0, rowY, BNActionIconSide + 6.0, BNActionSingleLineHeight);

    if (!self.upLikedBadge.hidden) {
        if (self.cachedUpLikedBadgeWidth <= 0.0) {
            self.cachedUpLikedBadgeWidth = [self measureUpLikedBadgeWidth];
        }
        CGFloat baseH = self.twoLineLayout ? BNActionTwoLineHeight : BNActionSingleLineHeight;
        CGFloat badgeW = MIN(self.cachedUpLikedBadgeWidth, MAX(0.0, CGRectGetWidth(self.bounds)));
        self.upLikedBadge.frame = CGRectMake(0.0, baseH + BNActionUpLikedGap, badgeW, BNActionUpLikedHeight);
    } else {
        self.upLikedBadge.frame = CGRectZero;
    }
}

- (void)syncThemeIfNeeded {
    BNTheme *theme = [BNTheme sharedTheme];
    NSInteger dark = theme.isDark ? 1 : 0;
    NSInteger liked = self.comment.liked ? 1 : 0;
    NSInteger hated = self.comment.hated ? 1 : 0;
    if (self.cachedIconDark == dark && self.cachedLikedState == liked && self.cachedHatedState == hated) {
        return;
    }
    [self applyTheme];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL isDark = theme.isDark;
    BOOL liked = self.comment.liked;
    BOOL hated = self.comment.hated;
    BOOL themeChanged = (self.cachedIconDark != (isDark ? 1 : 0));
    UIColor *idleColor = [theme color:BNColorRoleCommentAux];
    self.likeLabel.font = [theme font:BNTextRoleCommentTime];
    if (themeChanged || self.cachedLikedState != (liked ? 1 : 0)) {
        self.likeIcon.image = [theme iconNamed:@"thumb-up" size:20 filled:liked];
        self.likeIcon.tintColor = liked ? [theme color:BNColorRoleAccent] : idleColor;
        self.likeLabel.textColor = liked ? [theme color:BNColorRoleAccentText] : idleColor;
    }
    if (themeChanged || self.cachedHatedState != (hated ? 1 : 0)) {
        [self.hateButton setImage:[theme iconNamed:@"thumb-down" size:20 filled:hated] forState:UIControlStateNormal];
        self.hateButton.tintColor = hated ? [theme color:BNColorRoleAccent] : idleColor;
    }
    if (themeChanged || ![self.replyButton imageForState:UIControlStateNormal]) {
        [self.replyButton setImage:[theme iconNamed:@"comment" size:20 filled:NO] forState:UIControlStateNormal];
        self.replyButton.tintColor = idleColor;
        [self.shareButton setImage:[theme iconNamed:@"dots" size:20 filled:NO] forState:UIControlStateNormal];
        self.shareButton.tintColor = idleColor;
    }
    self.upLikedBadge.textColor = [theme color:BNColorRoleTextSecondary];
    self.upLikedBadge.backgroundColor = [theme color:BNColorRoleReplyBox];
    self.cachedUpLikedBadgeWidth = [self measureUpLikedBadgeWidth];
    self.cachedIconDark = isDark ? 1 : 0;
    self.cachedLikedState = liked ? 1 : 0;
    self.cachedHatedState = hated ? 1 : 0;
}

- (void)likeTapped {
    if (self.likeHandler) self.likeHandler();
}

- (void)hateTapped {
    if (self.hateHandler) self.hateHandler();
}

- (void)shareTapped {
    if (self.shareHandler) self.shareHandler(self.shareButton);
}

- (void)replyTapped {
    if (self.replyHandler) self.replyHandler();
}

@end

#pragma mark - Comment Cell

@interface BNCommentCell () {
    CGFloat _cachedPreviewRowHeights[3];
}
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *initialLabel;
@property (nonatomic, strong) UIImageView *vipBadgeView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) BNCommentBadge *levelBadge;
@property (nonatomic, strong) BNCommentBadge *upBadge;
@property (nonatomic, strong) BNCommentBadge *topBadge;
@property (nonatomic, strong) BNCommentTextView *bodyView;
@property (nonatomic, strong) BNCommentImageGridView *imageGrid;
@property (nonatomic, strong) UILabel *metaLabel;
@property (nonatomic, strong, readwrite) BNCommentActionBarView *actionBar;
@property (nonatomic, strong) UIView *previewBox;
@property (nonatomic, strong) NSArray<BNCommentTextView *> *previewViews;
@property (nonatomic, strong) UIButton *moreButton;
@property (nonatomic, strong) UIImageView *moreChevronView;
@property (nonatomic, strong) UIView *divider;
@property (nonatomic, strong) BNComment *comment;
@property (nonatomic, assign) BOOL showsPreview;
@property (nonatomic, assign) BOOL bodyExpanded;
@property (nonatomic, assign) NSInteger avatarGeneration;
@property (nonatomic, copy, nullable) NSString *loadedAvatarURL;
@property (nonatomic, strong, nullable) id avatarLoadToken;
@property (nonatomic, assign) NSInteger chevronThemeDark;
@property (nonatomic, assign) CGFloat cachedLayoutWidth;
@property (nonatomic, assign) BOOL cachedLayoutDark;
@property (nonatomic, assign) CGFloat cachedNameWidth;
@property (nonatomic, assign) CGFloat cachedLevelWidth;
@property (nonatomic, assign) CGFloat cachedUpWidth;
@property (nonatomic, assign) CGFloat cachedTopWidth;
@property (nonatomic, assign) CGFloat cachedBodyHeight;
@property (nonatomic, assign) BOOL cachedShowsToggle;
@property (nonatomic, assign) CGFloat cachedImagesHeight;
@property (nonatomic, assign) CGFloat cachedMetaWidth;
@property (nonatomic, assign) CGFloat cachedActionHeight;
@property (nonatomic, assign) CGFloat cachedPreviewHeight;
@property (nonatomic, assign) CGFloat cachedMoreTitleWidth;
@property (nonatomic, copy, nullable) NSString *cachedMoreTitle;
@end

@implementation BNCommentCell {
    BNCommentAuthorHitButton *_authorHeaderButton;
    BNHitButton *_expandButton;
}

- (UIButton *)authorHeaderButton {
    return _authorHeaderButton;
}

- (UIButton *)expandButton {
    return _expandButton;
}

+ (NSCache<NSString *, NSNumber *> *)rowHeightCache {
    static NSCache<NSString *, NSNumber *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 800;
    });
    return cache;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    _chevronThemeDark = -1;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    _initialLabel = [UILabel new];
    _initialLabel.textAlignment = NSTextAlignmentCenter;
    _initialLabel.font = [[BNTheme sharedTheme] font:BNTextRoleCommentName];
    _initialLabel.clipsToBounds = NO;
    _initialLabel.userInteractionEnabled = NO;
    [self.contentView addSubview:_initialLabel];

    _avatarView = [UIImageView new];
    _avatarView.contentMode = UIViewContentModeScaleAspectFill;
    _avatarView.clipsToBounds = YES;
    _avatarView.userInteractionEnabled = NO;
    [self.contentView addSubview:_avatarView];

    _vipBadgeView = [UIImageView new];
    _vipBadgeView.contentMode = UIViewContentModeScaleAspectFit;
    _vipBadgeView.userInteractionEnabled = NO;
    _vipBadgeView.hidden = YES;
    [self.contentView addSubview:_vipBadgeView];

    _nameLabel = [UILabel new];
    _nameLabel.font = [[BNTheme sharedTheme] font:BNTextRoleCommentName];
    _nameLabel.numberOfLines = 1;
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _nameLabel.userInteractionEnabled = NO;
    [self.contentView addSubview:_nameLabel];

    _levelBadge = [BNCommentBadge pillBadgeWithText:nil];
    _levelBadge.hidden = YES;
    _levelBadge.userInteractionEnabled = NO;
    [self.contentView addSubview:_levelBadge];

    _upBadge = [BNCommentBadge pillBadgeWithText:nil];
    [_upBadge configureUpBadge];
    _upBadge.userInteractionEnabled = NO;
    [self.contentView addSubview:_upBadge];

    _topBadge = [BNCommentBadge pillBadgeWithText:nil];
    [_topBadge configureTopBadge];
    _topBadge.userInteractionEnabled = NO;
    [self.contentView addSubview:_topBadge];

    _metaLabel = [UILabel new];
    _metaLabel.font = [[BNTheme sharedTheme] font:BNTextRoleCommentTime];
    _metaLabel.numberOfLines = 1;
    _metaLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _metaLabel.userInteractionEnabled = NO;
    [self.contentView addSubview:_metaLabel];

    _authorHeaderButton = [BNCommentAuthorHitButton buttonWithType:UIButtonTypeCustom];
    _authorHeaderButton.accessibilityLabel = @"查看评论者主页";
    [_authorHeaderButton addTarget:self action:@selector(authorTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_authorHeaderButton];

    _bodyView = [[BNCommentTextView alloc] initWithFrame:CGRectZero];
    _bodyView.maximumLines = 0;
    _bodyView.linksEnabled = YES;
    __weak typeof(self) weakSelf = self;
    _bodyView.openURLHandler = ^(NSURL *url) {
        if (weakSelf.openURLHandler) weakSelf.openURLHandler(url);
    };
    [self.contentView addSubview:_bodyView];

    _expandButton = [BNHitButton buttonWithType:UIButtonTypeSystem];
    _expandButton.hitOutsets = UIEdgeInsetsMake(4, 8, 4, 8);
    _expandButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    _expandButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleCommentMeta];
    [_expandButton setTitle:@"展开" forState:UIControlStateNormal];
    _expandButton.hidden = YES;
    [_expandButton addTarget:self action:@selector(expandTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_expandButton];

    _imageGrid = [[BNCommentImageGridView alloc] initWithFrame:CGRectZero];
    _imageGrid.hidden = YES;
    [self.contentView addSubview:_imageGrid];

    _actionBar = [[BNCommentActionBarView alloc] initWithFrame:CGRectZero];
    _actionBar.likeHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self && self.comment && self.likeHandler) self.likeHandler(self.comment);
    };
    _actionBar.hateHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self && self.comment && self.hateHandler) self.hateHandler(self.comment);
    };
    _actionBar.shareHandler = ^(UIView *sourceView) {
        __strong typeof(weakSelf) self = weakSelf;
        if (self && self.comment && self.shareHandler) self.shareHandler(self.comment, sourceView);
    };
    _actionBar.replyHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self && self.comment && self.replyHandler) self.replyHandler(self.comment);
    };
    [self.contentView addSubview:_actionBar];

    _previewBox = [UIView new];
    _previewBox.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusCover];
    _previewBox.clipsToBounds = NO;
    _previewBox.userInteractionEnabled = YES;
    UITapGestureRecognizer *previewTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(previewBoxTapped:)];
    previewTap.cancelsTouchesInView = YES;
    [_previewBox addGestureRecognizer:previewTap];
    [self.contentView addSubview:_previewBox];

    NSMutableArray *views = [NSMutableArray array];
    for (NSInteger index = 0; index < 3; index++) {
        BNCommentTextView *view = [[BNCommentTextView alloc] initWithFrame:CGRectZero];
        view.maximumLines = 2;
        [_previewBox addSubview:view];
        [views addObject:view];
    }
    _previewViews = views.copy;

    _moreButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _moreButton.userInteractionEnabled = NO;
    _moreButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    _moreButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleCommentMeta];
    [_previewBox addSubview:_moreButton];

    _moreChevronView = [UIImageView new];
    _moreChevronView.contentMode = UIViewContentModeScaleAspectFit;
    _moreChevronView.userInteractionEnabled = NO;
    _moreChevronView.hidden = YES;
    [_previewBox addSubview:_moreChevronView];

    _divider = [UIView new];
    [self.contentView addSubview:_divider];
    [self applyTheme];
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.avatarGeneration += 1;
    if (self.avatarLoadToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.avatarLoadToken];
        self.avatarLoadToken = nil;
    }
    self.loadedAvatarURL = nil;
    self.avatarView.image = nil;
    self.comment = nil;
    self.bodyExpanded = NO;
    self.cachedLayoutWidth = 0.0;
    self.expandButton.hidden = YES;
    self.vipBadgeView.hidden = YES;
    self.moreChevronView.hidden = YES;
    self.levelBadge.hidden = YES;
    self.levelBadge.text = @"";
    self.openRepliesHandler = nil;
    self.openReplyTargetHandler = nil;
    self.likeHandler = nil;
    self.hateHandler = nil;
    self.shareHandler = nil;
    self.replyHandler = nil;
    self.toggleExpandHandler = nil;
    self.openImageHandler = nil;
    self.openURLHandler = nil;
    self.openUserSpaceHandler = nil;
    self.highlightWashActive = NO;
    [self.bodyView setBodyBuilder:nil];
    for (BNCommentTextView *view in self.previewViews) {
        [view setBodyBuilder:nil];
    }
    [self.actionBar configureWithComment:nil];
    [self.imageGrid reset];
}

- (void)configureWithComment:(BNComment *)comment width:(CGFloat)width showsPreview:(BOOL)showsPreview {
    [self configureWithComment:comment width:width showsPreview:showsPreview expanded:NO];
}

- (void)recomputeCachedMetricsForWidth:(CGFloat)width {
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat contentWidth = MAX(width - BNCommentEdgeInset * 2.0 - BNContentX, 80.0);
    self.cachedLayoutWidth = width;
    self.cachedLayoutDark = theme.isDark;

    self.cachedLevelWidth = [self.levelBadge preferredWidth];
    self.cachedUpWidth = self.upBadge.hidden ? 0.0 : [self.upBadge preferredWidth];
    self.cachedTopWidth = self.topBadge.hidden ? 0.0 : [self.topBadge preferredWidth];
    self.cachedNameWidth = self.nameLabel.text.length
        ? MAX(20.0, BNCommentMeasureWidth(self.nameLabel.text, self.nameLabel.font))
        : 20.0;

    BOOL showsToggle = NO;
    CGFloat bodyMinH = [theme lineHeight:BNTextRoleCommentBody];
    self.cachedBodyHeight = [BNCommentText cachedHeightForCommentBody:self.comment
                                                                 font:[theme font:BNTextRoleCommentBody]
                                                                color:[theme color:BNColorRoleTextPrimary]
                                                                width:contentWidth
                                                             expanded:self.bodyExpanded
                                                        minimumHeight:bodyMinH
                                                          showsToggle:&showsToggle];
    self.cachedShowsToggle = showsToggle;
    self.bodyView.maximumLines = (showsToggle && !self.bodyExpanded) ? BNCommentCollapsedMaxLines : 0;

    self.cachedImagesHeight = [BNCommentImageGridView heightForPictures:self.comment.pictures width:contentWidth];
    NSString *metaText = [BNCommentText headerMetaForComment:self.comment];
    self.cachedMetaWidth = [BNCommentActionBarView measureMetaWidth:metaText];
    self.cachedActionHeight = [BNCommentActionBarView heightForComment:self.comment
                                                             metaWidth:self.cachedMetaWidth
                                                                 width:contentWidth];

    if (!self.previewBox.hidden) {
        CGFloat innerWidth = contentWidth - 24.0;
        CGFloat minPreviewRowH = [theme lineHeight:BNTextRoleCommentPreview];
        NSArray *replies = [self.comment representativeReplies];
        NSInteger count = (NSInteger)MIN(replies.count, 3);
        BOOL showMore = [BNCommentCell shouldShowMoreForComment:self.comment visiblePreviewCount:count];
        if (count == 0 && showMore) {
            self.cachedPreviewHeight = 42.0;
        } else {
            CGFloat rowsHeight = 0.0;
            for (NSInteger index = 0; index < count; index++) {
                CGFloat rowHeight = MAX([BNCommentText cachedPreviewRowHeightForReply:replies[index] width:innerWidth], minPreviewRowH);
                _cachedPreviewRowHeights[index] = rowHeight;
                rowsHeight += rowHeight;
                if (index + 1 < count) rowsHeight += 4.0;
            }
            self.cachedPreviewHeight = showMore
                ? ceil(10.0 + rowsHeight + 4.0 + 22.0 + 10.0)
                : ceil(10.0 + rowsHeight + 10.0);
        }
    } else {
        self.cachedPreviewHeight = 0.0;
    }
}

- (void)configureWithComment:(BNComment *)comment
                       width:(CGFloat)width
                showsPreview:(BOOL)showsPreview
                    expanded:(BOOL)expanded {
    self.comment = comment;
    self.showsPreview = showsPreview;
    self.bodyExpanded = expanded;
    self.avatarGeneration += 1;
    if (self.avatarLoadToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.avatarLoadToken];
        self.avatarLoadToken = nil;
    }
    NSInteger generation = self.avatarGeneration;
    self.nameLabel.text = comment.uname.length ? comment.uname : @"用户";
    self.initialLabel.text = comment.uname.length ? [comment.uname substringToIndex:1] : @"?";
    BNTheme *theme = [BNTheme sharedTheme];
    self.vipBadgeView.image = comment.isVip ? [theme vipAvatarBadgeImage] : nil;
    self.vipBadgeView.hidden = !comment.isVip;
    self.nameLabel.textColor = comment.vipPinkName ? [theme color:BNColorRoleVipPink] : [theme color:BNColorRoleTextPrimary];
    [self.levelBadge configureLevelForComment:comment];
    self.upBadge.hidden = !comment.isUp;
    self.topBadge.hidden = !comment.isTop;

    NSString *avatarURL = comment.avatar ?: @"";
    BOOL sameAvatar = (self.avatarView.image != nil && self.loadedAvatarURL.length > 0 && [self.loadedAvatarURL isEqualToString:avatarURL]);
    if (sameAvatar) {
        self.initialLabel.hidden = YES;
        self.avatarView.backgroundColor = UIColor.clearColor;
    } else {
        UIImage *cachedAvatar = avatarURL.length
            ? [[BNImageLoader sharedLoader] cachedAvatarAtURL:avatarURL targetWidth:BNAvatarSide * 2]
            : nil;
        if (cachedAvatar) {
            self.avatarView.image = cachedAvatar;
            self.avatarView.backgroundColor = UIColor.clearColor;
            self.loadedAvatarURL = avatarURL;
            self.initialLabel.hidden = YES;
        } else {
            self.avatarView.image = nil;
            self.avatarView.backgroundColor = [theme color:BNColorRoleControlFill];
            self.initialLabel.hidden = NO;
            self.loadedAvatarURL = nil;
            if (avatarURL.length) {
                __weak typeof(self) weakSelf = self;
                self.avatarLoadToken = [[BNImageLoader sharedLoader] loadAvatarAtURL:avatarURL targetWidth:BNAvatarSide * 2 completion:^(UIImage *image) {
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self || generation != self.avatarGeneration) return;
                    self.avatarLoadToken = nil;
                    if (!image) return;
                    self.avatarView.image = image;
                    self.avatarView.backgroundColor = UIColor.clearColor;
                    self.loadedAvatarURL = avatarURL;
                    self.initialLabel.hidden = YES;
                }];
            }
        }
    }

    CGFloat contentWidth = MAX(width - BNCommentEdgeInset * 2.0 - BNContentX, 80.0);
    [self.imageGrid configureWithPictures:comment.pictures width:contentWidth];
    __weak typeof(self) weakSelf = self;
    self.imageGrid.openImageHandler = ^(NSInteger index) {
        __strong typeof(weakSelf) self = weakSelf;
        if (self && self.comment && self.openImageHandler) {
            self.openImageHandler(self.comment, index);
        }
    };
    [self updatePreview];
    [self recomputeCachedMetricsForWidth:width];

    // Pre-size text views before rebuildText so TextKit lays out once at final width and height.
    if (self.cachedBodyHeight > 0 &&
        (fabs(CGRectGetWidth(self.bodyView.bounds) - contentWidth) > 0.5 ||
         fabs(CGRectGetHeight(self.bodyView.bounds) - self.cachedBodyHeight) > 0.5)) {
        self.bodyView.frame = CGRectMake(BNCommentEdgeInset + BNContentX, 0.0, contentWidth, self.cachedBodyHeight);
    }
    if (!self.previewBox.hidden) {
        CGFloat innerWidth = contentWidth - 24.0;
        NSInteger count = (NSInteger)MIN([comment representativeReplies].count, 3);
        for (NSInteger index = 0; index < count; index++) {
            BNCommentTextView *pv = self.previewViews[index];
            CGFloat rowHeight = _cachedPreviewRowHeights[index];
            if (fabs(CGRectGetWidth(pv.bounds) - innerWidth) > 0.5 ||
                fabs(CGRectGetHeight(pv.bounds) - rowHeight) > 0.5) {
                pv.frame = CGRectMake(12.0, 0.0, innerWidth, rowHeight);
            }
        }
    }
    [self rebuildText];
    [self setNeedsLayout];
}

- (CGRect)imageRectAtIndex:(NSInteger)index inView:(nullable UIView *)targetView {
    return [self.imageGrid imageRectAtIndex:index inView:targetView];
}

- (void)rebuildText {
    BNTheme *theme = [BNTheme sharedTheme];
    BNComment *comment = self.comment;
    if (!comment) return;
    __weak typeof(self) weakSelf = self;
    [self.bodyView setBodyBuilder:^NSAttributedString *{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self.comment) return nil;
        return [BNCommentText bodyForComment:self.comment
                                        font:[theme font:BNTextRoleCommentBody]
                                       color:[theme color:BNColorRoleTextPrimary]];
    }];
    NSArray *replies = [comment representativeReplies];
    for (NSInteger index = 0; index < (NSInteger)self.previewViews.count; index++) {
        BNCommentTextView *view = self.previewViews[index];
        if (index >= (NSInteger)replies.count) {
            [view setBodyBuilder:nil];
            continue;
        }
        BNComment *reply = replies[index];
        [view setBodyBuilder:^NSAttributedString *{
            return [BNCommentText replyPreviewForComment:reply];
        }];
    }
    NSString *metaText = [BNCommentText headerMetaForComment:comment];
    self.metaLabel.text = metaText;
    self.cachedMetaWidth = [BNCommentActionBarView measureMetaWidth:metaText];
    CGFloat contentWidth = (self.cachedLayoutWidth > 0.0)
        ? MAX(self.cachedLayoutWidth - BNCommentEdgeInset * 2.0 - BNContentX, 80.0)
        : 0.0;
    [self.actionBar configureWithComment:comment width:contentWidth metaWidth:self.cachedMetaWidth];
}

+ (BOOL)shouldShowMoreForComment:(BNComment *)comment visiblePreviewCount:(NSInteger)count {
    if (!comment) return NO;
    return (comment.replyCount > count)
        || (count == 0 && comment.replyCount > 0)
        || (comment.replyCount >= 2 && comment.subReplyEntryText.length > 0);
}

- (void)updatePreview {
    NSArray *replies = [self.comment representativeReplies];
    NSInteger count = (NSInteger)MIN(replies.count, self.previewViews.count);
    BOOL thread = [BNCommentCell shouldShowMoreForComment:self.comment visiblePreviewCount:count];
    BOOL hasAny = count > 0 || thread;
    self.previewBox.hidden = !(self.showsPreview && hasAny);
    for (NSInteger index = 0; index < (NSInteger)self.previewViews.count; index++) {
        self.previewViews[index].hidden = index >= count;
    }
    self.moreButton.hidden = !(self.showsPreview && thread);
    self.moreChevronView.hidden = !(self.showsPreview && thread);
    if (thread) {
        BNTheme *theme = [BNTheme sharedTheme];
        UIFont *moreFont = [theme font:BNTextRoleCommentMeta];
        NSString *title = self.comment.subReplyEntryText.length
            ? self.comment.subReplyEntryText
            : [NSString stringWithFormat:@"共 %@ 条回复", BNFormatCount(self.comment.replyCount)];
        if (![self.cachedMoreTitle isEqualToString:title]) {
            self.cachedMoreTitle = title;
            [self.moreButton setTitle:title forState:UIControlStateNormal];
            self.cachedMoreTitleWidth = title.length > 0
                ? BNCommentMeasureWidth(title, moreFont)
                : 0.0;
        }
        self.moreButton.titleLabel.font = moreFont;
        [self.moreButton setTitleColor:[theme color:BNColorRoleReplyLink] forState:UIControlStateNormal];
        NSInteger darkFlag = theme.isDark ? 1 : 0;
        if (self.chevronThemeDark != darkFlag || !self.moreChevronView.image) {
            self.moreChevronView.image = [theme iconNamed:@"chevron-right" size:BNIconSizeMicro filled:NO];
            self.moreChevronView.tintColor = [theme color:BNColorRoleReplyLink];
            self.chevronThemeDark = darkFlag;
        }
    }
}

+ (CGFloat)heightForComment:(BNComment *)comment width:(CGFloat)width showsPreview:(BOOL)showsPreview {
    return [self heightForComment:comment width:width showsPreview:showsPreview expanded:NO];
}

+ (CGFloat)heightForComment:(BNComment *)comment
                      width:(CGFloat)width
               showsPreview:(BOOL)showsPreview
                   expanded:(BOOL)expanded {
    if (!comment) return 0;
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat contentWidth = MAX(width - BNCommentEdgeInset * 2.0 - BNContentX, 80.0);
    NSString *metaText = [BNCommentText headerMetaForComment:comment];
    CGFloat metaWidth = [BNCommentActionBarView measureMetaWidth:metaText];
    BOOL twoLine = [BNCommentActionBarView usesTwoLineLayoutForComment:comment metaWidth:metaWidth width:contentWidth];
    NSArray *replies = [comment representativeReplies];
    NSInteger count = (NSInteger)MIN(replies.count, 3);
    long widthHalf = lrint(width * 2.0);
    NSString *cacheKey = [NSString stringWithFormat:@"v5:%lld:%ld:%d:%d:%d:%d:%d:%lld:%ld:%lu:%lu:%lu:%lu:%lu",
                          comment.rpid,
                          widthHalf,
                          theme.isDark ? 1 : 0,
                          showsPreview ? 1 : 0,
                          expanded ? 1 : 0,
                          comment.upLiked ? 1 : 0,
                          twoLine ? 1 : 0,
                          comment.replyCount,
                          (long)count,
                          (unsigned long)[comment.subReplyEntryText hash],
                          (unsigned long)comment.message.length,
                          (unsigned long)comment.replyBody.length,
                          (unsigned long)comment.pictures.count,
                          (unsigned long)comment.jumpUrls.count];
    NSNumber *cached = [[self rowHeightCache] objectForKey:cacheKey];
    if (cached) return (CGFloat)cached.doubleValue;

    CGFloat cursorY = BNCommentTop + 20.0 + (metaWidth > 0.0 ? 18.0 : 0.0);
    BOOL showsToggle = NO;
    CGFloat bodyHeight = [BNCommentText cachedHeightForCommentBody:comment
                                                              font:[theme font:BNTextRoleCommentBody]
                                                             color:[theme color:BNColorRoleTextPrimary]
                                                             width:contentWidth
                                                          expanded:expanded
                                                     minimumHeight:[theme lineHeight:BNTextRoleCommentBody]
                                                       showsToggle:&showsToggle];
    if (bodyHeight > 0.0) {
        cursorY += 10.0 + bodyHeight;
    }
    if (showsToggle) {
        cursorY += 6.0 + 24.0;
    }
    CGFloat imagesHeight = [BNCommentImageGridView heightForPictures:comment.pictures width:contentWidth];
    if (imagesHeight > 0.0) {
        cursorY += 10.0 + imagesHeight;
    }
    CGFloat bottomY = MAX(cursorY, BNCommentTop + BNAvatarSide) + 10.0;
    CGFloat actionHeight = [BNCommentActionBarView heightForComment:comment metaWidth:metaWidth width:contentWidth];
    CGFloat height = bottomY + actionHeight;
    BOOL showMore = [self shouldShowMoreForComment:comment visiblePreviewCount:count];
    if (showsPreview && (count > 0 || showMore)) {
        height += 10.0;
        height += [self previewHeightForComment:comment width:contentWidth];
    }
    height += BNCommentBottom;
    CGFloat result = ceil(height);
    [[self rowHeightCache] setObject:@(result) forKey:cacheKey];
    return result;
}

+ (CGFloat)previewHeightForComment:(BNComment *)comment width:(CGFloat)contentWidth {
    CGFloat innerWidth = contentWidth - 24.0;
    CGFloat minPreviewRowH = [[BNTheme sharedTheme] lineHeight:BNTextRoleCommentPreview];
    NSArray *replies = [comment representativeReplies];
    NSInteger count = (NSInteger)MIN(replies.count, 3);
    BOOL showMore = [self shouldShowMoreForComment:comment visiblePreviewCount:count];
    if (count == 0 && showMore) {
        return 42.0;
    }
    CGFloat rowsHeight = 0.0;
    for (NSInteger index = 0; index < count; index++) {
        CGFloat rowHeight = [BNCommentText cachedPreviewRowHeightForReply:replies[index] width:innerWidth];
        rowsHeight += MAX(rowHeight, minPreviewRowH);
        if (index + 1 < count) rowsHeight += 4.0;
    }
    if (showMore) {
        return ceil(10.0 + rowsHeight + 4.0 + 22.0 + 10.0);
    }
    return ceil(10.0 + rowsHeight + 10.0);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.contentView.bounds);
    if (width <= 0.0) return;

    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat contentWidth = MAX(width - BNCommentEdgeInset * 2.0 - BNContentX, 80.0);
    if (self.comment && (fabs(width - self.cachedLayoutWidth) >= 0.5 || self.cachedLayoutDark != theme.isDark)) {
        [self recomputeCachedMetricsForWidth:width];
        [self.actionBar configureWithComment:self.comment width:contentWidth metaWidth:self.cachedMetaWidth];
    }

    CGFloat leftX = BNCommentEdgeInset;
    CGFloat nameX = BNCommentEdgeInset + BNContentX;
    self.avatarView.frame = CGRectMake(leftX, BNCommentTop, BNAvatarSide, BNAvatarSide);
    self.avatarView.layer.cornerRadius = BNAvatarSide / 2.0;
    self.initialLabel.frame = self.avatarView.frame;
    self.vipBadgeView.frame = CGRectMake(CGRectGetMaxX(self.avatarView.frame) - 12.0,
                                         CGRectGetMaxY(self.avatarView.frame) - 12.0,
                                         14.0,
                                         14.0);
    CGFloat nameY = BNCommentTop;
    CGFloat levelW = self.cachedLevelWidth;
    CGFloat upW = self.cachedUpWidth;
    CGFloat topW = self.cachedTopWidth;
    CGFloat badgesWidth = 0.0;
    if (levelW > 0) badgesWidth += (badgesWidth > 0 ? 4.0 : 6.0) + levelW;
    if (upW > 0) badgesWidth += (badgesWidth > 0 ? 4.0 : 6.0) + upW;
    if (topW > 0) badgesWidth += (badgesWidth > 0 ? 4.0 : 6.0) + topW;
    CGFloat maxNameWidth = MAX(20.0, contentWidth - badgesWidth);
    CGFloat nameWidth = MIN(MAX(20.0, self.cachedNameWidth), maxNameWidth);
    self.nameLabel.frame = CGRectMake(nameX, nameY, nameWidth, 20.0);

    _authorHeaderButton.frame = CGRectMake(leftX - 6.0, MAX(0.0, BNCommentTop - 6.0), MAX(0.0, width - leftX * 2.0 + 12.0), BNAvatarSide + 12.0);
    _authorHeaderButton.avatarHitRect = CGRectMake(0.0, 0.0, BNAvatarSide + 10.0, BNAvatarSide + 10.0);
    _authorHeaderButton.nameHitRect = CGRectMake(6.0 + BNContentX - 4.0, 4.0, nameWidth + 8.0, 22.0);

    CGFloat cursorX = CGRectGetMaxX(self.nameLabel.frame) + 6.0;
    if (levelW > 0) {
        self.levelBadge.frame = CGRectMake(cursorX, nameY + 3.0, levelW, 14.0);
        cursorX += levelW + 4.0;
    } else {
        self.levelBadge.frame = CGRectZero;
    }
    if (upW > 0) {
        self.upBadge.frame = CGRectMake(cursorX, nameY + 2.0, upW, 16.0);
        cursorX += upW + 4.0;
    } else {
        self.upBadge.frame = CGRectZero;
    }
    if (topW > 0) {
        self.topBadge.frame = CGRectMake(cursorX, nameY + 2.0, topW, 16.0);
    } else {
        self.topBadge.frame = CGRectZero;
    }

    CGFloat cursorY = nameY + 20.0;
    if (self.cachedMetaWidth > 0.0) {
        CGFloat metaY = cursorY + 2.0;
        self.metaLabel.frame = CGRectMake(nameX, metaY, contentWidth, 16.0);
        cursorY = metaY + 16.0;
    } else {
        self.metaLabel.frame = CGRectZero;
    }

    BOOL showsToggle = self.cachedShowsToggle;
    CGFloat bodyHeight = self.cachedBodyHeight;
    self.bodyView.maximumLines = (showsToggle && !self.bodyExpanded) ? BNCommentCollapsedMaxLines : 0;
    if (bodyHeight > 0.0) {
        cursorY += 10.0;
        self.bodyView.frame = CGRectMake(nameX, cursorY, contentWidth, bodyHeight);
        cursorY += bodyHeight;
    } else {
        self.bodyView.frame = CGRectZero;
    }
    self.expandButton.hidden = !showsToggle;
    if (showsToggle) {
        NSString *wantExpandTitle = self.bodyExpanded ? @"收起" : @"展开";
        if (![[self.expandButton titleForState:UIControlStateNormal] isEqualToString:wantExpandTitle]) {
            [self.expandButton setTitle:wantExpandTitle forState:UIControlStateNormal];
        }
        self.expandButton.frame = CGRectMake(nameX, cursorY + 6.0, contentWidth, 24.0);
        cursorY += 6.0 + 24.0;
    } else {
        self.expandButton.frame = CGRectZero;
    }

    CGFloat imagesHeight = self.cachedImagesHeight;
    if (imagesHeight > 0.0) {
        cursorY += 10.0;
        self.imageGrid.frame = CGRectMake(nameX, cursorY, contentWidth, imagesHeight);
        cursorY += imagesHeight;
    } else {
        self.imageGrid.frame = CGRectZero;
    }

    CGFloat bottomY = MAX(cursorY, BNCommentTop + BNAvatarSide) + 10.0;
    CGFloat actionHeight = self.cachedActionHeight;
    self.actionBar.frame = CGRectMake(nameX, bottomY, contentWidth, actionHeight);

    CGFloat previewY = bottomY + actionHeight + 10.0;
    if (!self.previewBox.hidden) {
        CGFloat previewHeight = self.cachedPreviewHeight;
        self.previewBox.frame = CGRectMake(nameX, previewY, contentWidth, previewHeight);
        CGFloat y = 10.0;
        CGFloat innerWidth = contentWidth - 24.0;
        NSInteger count = (NSInteger)MIN([self.comment representativeReplies].count, 3);
        for (NSInteger index = 0; index < count; index++) {
            BNCommentTextView *view = self.previewViews[index];
            CGFloat rowHeight = _cachedPreviewRowHeights[index];
            view.frame = CGRectMake(12.0, y, innerWidth, rowHeight);
            y += rowHeight + 4.0;
        }
        CGFloat moreY = (count == 0) ? 10.0 : y;
        CGFloat titleW = MIN(self.cachedMoreTitleWidth, MAX(0.0, innerWidth - 16.0));
        self.moreButton.frame = CGRectMake(12.0, moreY, titleW, 22.0);
        self.moreChevronView.frame = CGRectMake(12.0 + titleW + 2.0, moreY + 5.0, 12.0, 12.0);
    } else {
        self.previewBox.frame = CGRectZero;
    }
    CGFloat onePixel = 1.0 / [UIScreen mainScreen].scale;
    self.divider.frame = CGRectMake(BNCommentEdgeInset, CGRectGetHeight(self.contentView.bounds) - onePixel, MAX(0.0, width - BNCommentEdgeInset * 2.0), onePixel);
}

- (void)previewBoxTapped:(UITapGestureRecognizer *)gesture {
    if (!self.previewBox || self.previewBox.hidden) return;
    [self handlePreviewTapAtPointInBox:[gesture locationInView:self.previewBox]];
}

- (void)handlePreviewTapAtPointInBox:(CGPoint)pt {
    if (!self.comment || !self.previewBox || self.previewBox.hidden) return;
    NSArray<BNComment *> *replies = [self.comment representativeReplies];
    NSInteger count = (NSInteger)MIN(replies.count, self.previewViews.count);
    for (NSInteger index = 0; index < count; index++) {
        BNCommentTextView *view = self.previewViews[index];
        if (!view || view.hidden || CGRectIsEmpty(view.frame)) continue;
        if (CGRectContainsPoint(CGRectInset(view.frame, -4.0, -2.0), pt)) {
            BNComment *target = replies[index];
            if (self.openReplyTargetHandler) {
                self.openReplyTargetHandler(self.comment, target);
                return;
            }
            break;
        }
    }
    [self moreTapped];
}

- (void)moreTapped {
    if (self.comment && self.openRepliesHandler) self.openRepliesHandler(self.comment);
}

- (void)expandTapped {
    if (self.comment && self.toggleExpandHandler) self.toggleExpandHandler(self.comment);
}

- (void)authorTapped {
    if (self.comment && self.comment.mid > 0 && self.openUserSpaceHandler) {
        self.openUserSpaceHandler(self.comment);
    }
}

- (void)setSurfaceBackgroundColor:(nullable UIColor *)surfaceBackgroundColor {
    if (_surfaceBackgroundColor == surfaceBackgroundColor ||
        (surfaceBackgroundColor && [_surfaceBackgroundColor isEqual:surfaceBackgroundColor])) {
        return;
    }
    _surfaceBackgroundColor = surfaceBackgroundColor;
    [self syncOpaqueSurfacesForTheme:[BNTheme sharedTheme]];
}

- (void)setHighlightWashActive:(BOOL)highlightWashActive {
    if (_highlightWashActive == highlightWashActive) return;
    _highlightWashActive = highlightWashActive;
    [self syncOpaqueSurfacesForTheme:[BNTheme sharedTheme]];
}

- (void)syncOpaqueSurfacesForTheme:(BNTheme *)theme {
    UIColor *bg = (self.surfaceBackgroundColor && ![self.surfaceBackgroundColor isEqual:UIColor.clearColor])
        ? self.surfaceBackgroundColor
        : [theme color:BNColorRoleBackground];
    self.opaque = YES;
    self.backgroundColor = bg;
    BOOL washed = self.highlightWashActive;
    self.contentView.opaque = !washed;
    self.contentView.backgroundColor = washed ? [theme color:BNColorRoleAccentSoft] : bg;
    self.nameLabel.opaque = !washed;
    self.nameLabel.backgroundColor = washed ? UIColor.clearColor : bg;
    self.metaLabel.opaque = !washed;
    self.metaLabel.backgroundColor = washed ? UIColor.clearColor : bg;
    self.bodyView.opaque = !washed;
    self.bodyView.backgroundColor = washed ? UIColor.clearColor : bg;
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    [self syncOpaqueSurfacesForTheme:theme];
    self.nameLabel.textColor = self.comment.vipPinkName ? [theme color:BNColorRoleVipPink] : [theme color:BNColorRoleTextPrimary];
    self.initialLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.avatarView.backgroundColor = self.avatarView.image ? UIColor.clearColor : [theme color:BNColorRoleControlFill];
    BNStyleAvatarRing(self.avatarView);
    self.vipBadgeView.image = self.comment.isVip ? [theme vipAvatarBadgeImage] : nil;
    self.metaLabel.font = [theme font:BNTextRoleCommentTime];
    self.metaLabel.textColor = [theme color:BNColorRoleCommentAux];
    [self.expandButton setTitleColor:[theme color:BNColorRoleReplyAuthor] forState:UIControlStateNormal];
    [self.actionBar applyTheme];
    self.previewBox.backgroundColor = [theme color:BNColorRoleReplyBox];
    self.previewBox.layer.borderWidth = 0.0;
    self.previewBox.layer.borderColor = NULL;
    [self.moreButton setTitleColor:[theme color:BNColorRoleReplyLink] forState:UIControlStateNormal];
    self.moreChevronView.image = [theme iconNamed:@"chevron-right" size:BNIconSizeMicro filled:NO];
    self.moreChevronView.tintColor = [theme color:BNColorRoleReplyLink];
    self.divider.backgroundColor = [theme color:BNColorRoleSeparator];
    [self.levelBadge applyLevelThemeForComment:self.comment];
    [self.upBadge configureUpBadge];
    [self.topBadge configureTopBadge];
    [self.imageGrid applyTheme];
    if (self.comment) {
        if (self.cachedLayoutWidth > 0.0) {
            [self recomputeCachedMetricsForWidth:self.cachedLayoutWidth];
        }
        [self rebuildText];
    }
}

+ (void)presentShareMenuForComment:(BNComment *)comment
                               oid:(long long)oid
                         replyType:(NSInteger)replyType
                fromViewController:(UIViewController *)viewController
                        sourceView:(nullable UIView *)sourceView {
    [self presentShareMenuForComment:comment
                                 oid:oid
                           replyType:replyType
                  fromViewController:viewController
                          sourceView:sourceView
                       deleteHandler:nil];
}

+ (void)presentShareMenuForComment:(BNComment *)comment
                               oid:(long long)oid
                         replyType:(NSInteger)replyType
                fromViewController:(UIViewController *)viewController
                        sourceView:(nullable UIView *)sourceView
                     deleteHandler:(nullable void (^)(BNComment *comment, NSInteger ownerSlot))deleteHandler {
    if (!comment || !viewController) return;
    NSString *body = comment.message.length ? comment.message : (comment.replyBody ?: @"");
    NSString *author = comment.uname.length ? comment.uname : @"用户";
    NSString *link = nil;
    if (oid > 0 && comment.rpid > 0) {
        link = replyType == 1
            ? [NSString stringWithFormat:@"https://www.bilibili.com/video/av%lld#reply%lld", oid, comment.rpid]
            : [NSString stringWithFormat:@"https://www.bilibili.com/h5/comment/sub?oid=%lld&type=%ld&root=%lld", oid, (long)(replyType > 0 ? replyType : 1), comment.rpid];
    } else {
        link = @"https://www.bilibili.com";
    }
    NSString *sharePayload = body.length
        ? [NSString stringWithFormat:@"@%@：%@\n%@", author, body, link]
        : link;

    UIView *anchor = sourceView ?: viewController.view;
    CGRect anchorRect = sourceView
        ? sourceView.bounds
        : CGRectMake(CGRectGetMidX(viewController.view.bounds), CGRectGetMidY(viewController.view.bounds), 1, 1);

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"复制评论内容" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        [UIPasteboard generalPasteboard].string = body.length ? body : author;
        BNShowToast(@"已复制评论内容", NO);
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"复制评论链接" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        [UIPasteboard generalPasteboard].string = link;
        BNShowToast(@"已复制评论链接", NO);
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"系统分享" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[sharePayload] applicationActivities:nil];
        UIPopoverPresentationController *pop = activity.popoverPresentationController;
        if (pop) {
            pop.sourceView = anchor;
            pop.sourceRect = anchorRect;
        }
        [viewController presentViewController:activity animated:YES completion:nil];
    }]];

    if (deleteHandler && comment.mid > 0 && comment.rpid > 0) {
        BNAccountSlotInfo *owner = [[BNAccountSession sharedSession] slotInfoForAuthorMid:comment.mid];
        if (owner) {
            NSString *ownerName = owner.uname.length ? owner.uname : (owner.isMain ? @"主账号" : @"副账号");
            if (owner.loggedIn && !owner.expired) {
                NSInteger ownerSlot = owner.slot;
                NSString *actionTitle = [NSString stringWithFormat:@"删除评论（使用 %@）", ownerName];
                __weak UIViewController *weakVC = viewController;
                [sheet addAction:[UIAlertAction actionWithTitle:actionTitle style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
                    (void)action;
                    UIViewController *vc = weakVC;
                    if (!vc) return;
                    NSString *confirmMsg = [NSString stringWithFormat:@"确定使用「%@」删除这条评论吗？删除后无法恢复。", ownerName];
                    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"删除评论"
                                                                                   message:confirmMsg
                                                                            preferredStyle:UIAlertControllerStyleAlert];
                    [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
                    [confirm addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *confirmAction) {
                        (void)confirmAction;
                        deleteHandler(comment, ownerSlot);
                    }]];
                    [vc presentViewController:confirm animated:YES completion:nil];
                }]];
            } else if (owner.expired) {
                NSString *expiredTitle = [NSString stringWithFormat:@"删除评论（%@ 已过期）", ownerName];
                [sheet addAction:[UIAlertAction actionWithTitle:expiredTitle style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
                    (void)action;
                    BNShowToast([NSString stringWithFormat:@"「%@」登录已失效，请前往设置重新扫码", ownerName], YES);
                }]];
            }
        }
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *sheetPop = sheet.popoverPresentationController;
    if (sheetPop) {
        sheetPop.sourceView = anchor;
        sheetPop.sourceRect = anchorRect;
    }
    [viewController presentViewController:sheet animated:YES completion:nil];
}

+ (dispatch_queue_t)precomputeQueue {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0);
        queue = dispatch_queue_create("com.dsh.bilinative.comment-precompute", attr);
    });
    return queue;
}

+ (void)precomputeLayoutForComments:(NSArray<BNComment *> *)comments
                         startIndex:(NSUInteger)startIndex
                              width:(CGFloat)width
                       showsPreview:(BOOL)showsPreview
                         completion:(nullable void (^)(void))completion {
    if (width <= 0 || startIndex >= comments.count) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), completion);
        }
        return;
    }
    [BNCommentText prepareSharedMetricsOnMainThread];
    NSArray<BNComment *> *slice = [comments subarrayWithRange:NSMakeRange(startIndex, comments.count - startIndex)];
    BNTheme *theme = [BNTheme sharedTheme];
    UIFont *nameFont = [theme font:BNTextRoleCommentName];
    dispatch_async([self precomputeQueue], ^{
        BNImageLoader *loader = [BNImageLoader sharedLoader];
        NSInteger prefetchedPictureComments = 0;
        for (BNComment *comment in slice) {
            @autoreleasepool {
                (void)[self heightForComment:comment width:width showsPreview:showsPreview expanded:NO];
                if (comment.uname.length) {
                    (void)BNCommentMeasureWidth(comment.uname, nameFont);
                }
                if (comment.pictures.count > 0 && prefetchedPictureComments < 6) {
                    prefetchedPictureComments += 1;
                    NSInteger picCount = MIN((NSInteger)comment.pictures.count, 3);
                    CGFloat requestWidth = comment.pictures.count == 1 ? 420.0 : 240.0;
                    for (NSInteger i = 0; i < picCount; i++) {
                        BNCommentPicture *pic = comment.pictures[i];
                        if (pic.url.length) {
                            [loader prefetchAspectImageAtURL:pic.url targetWidth:requestWidth];
                        }
                    }
                }
            }
        }
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), completion);
        }
    });
}
@end

@implementation BNCommentSkeletonCell {
    UIView *_avatar;
    UIView *_line1;
    UIView *_line2;
    UIView *_line3;
    UIView *_metaBar;
    UIView *_actionBar;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    _avatar = [UIView new];
    _line1 = [UIView new];
    _line2 = [UIView new];
    _line3 = [UIView new];
    _metaBar = [UIView new];
    _actionBar = [UIView new];
    for (UIView *view in @[_avatar, _line1, _line2, _line3, _metaBar, _actionBar]) {
        view.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusMicro];
        [self.contentView addSubview:view];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.contentView.bounds);
    CGFloat leftX = BNCommentEdgeInset;
    CGFloat contentX = BNCommentEdgeInset + BNContentX;
    CGFloat contentWidth = MAX(0.0, width - BNCommentEdgeInset * 2.0 - BNContentX);
    _avatar.frame = CGRectMake(leftX, BNCommentTop, BNAvatarSide, BNAvatarSide);
    _avatar.layer.cornerRadius = BNAvatarSide / 2.0;
    _line1.frame = CGRectMake(contentX, BNCommentTop + 1.0, MIN(contentWidth, 120.0), 14.0);
    _metaBar.frame = CGRectMake(contentX, BNCommentTop + 22.0, MIN(contentWidth * 0.34, 96.0), 11.0);
    _line2.frame = CGRectMake(contentX, BNCommentTop + 44.0, contentWidth, 14.0);
    _line3.frame = CGRectMake(contentX, BNCommentTop + 66.0, MAX(0.0, contentWidth - 64.0), 14.0);
    CGFloat bottomY = BNCommentTop + 90.0;
    CGFloat actionW = MIN(contentWidth * 0.45, 130.0);
    _actionBar.frame = CGRectMake(contentX, bottomY, actionW, 12.0);
}
- (void)applyTheme {
    UIColor *color = [[BNTheme sharedTheme] color:BNColorRoleSkeleton];
    for (UIView *view in @[_avatar, _line1, _line2, _line3, _metaBar, _actionBar]) view.backgroundColor = color;
}
@end
