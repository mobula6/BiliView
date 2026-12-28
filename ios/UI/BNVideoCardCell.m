#import "BNVideoCardCell.h"
#import "BNTheme.h"
#import "BNImageLoader.h"
#import "BNComponents.h"
#import "BNBackgroundManager.h"

static NSCache<NSString *, NSAttributedString *> *BNCardTitleAttrCache(void) {
    static NSCache<NSString *, NSAttributedString *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSCache new];
        cache.countLimit = 400;
    });
    return cache;
}

static NSCache<NSString *, NSNumber *> *BNCardTextWidthCache(void) {
    static NSCache<NSString *, NSNumber *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSCache new];
        cache.countLimit = 600;
    });
    return cache;
}

static CGFloat BNCardMeasureSingleLineWidth(NSString * _Nullable text, UIFont * _Nullable font, CGFloat maxWidth) {
    if (!text.length || !font) return 0.0;
    NSString *key = [NSString stringWithFormat:@"%.2f|%@|%@", font.pointSize, font.fontName, text];
    NSCache<NSString *, NSNumber *> *cache = BNCardTextWidthCache();
    NSNumber *cached = [cache objectForKey:key];
    if (cached) {
        return MIN(maxWidth, (CGFloat)cached.doubleValue);
    }
    CGFloat w = ceil([text sizeWithAttributes:@{NSFontAttributeName: font}].width);
    [cache setObject:@(w) forKey:key];
    return MIN(maxWidth, w);
}

@interface BNCardRemoveButton : UIButton
@end

@implementation BNCardRemoveButton
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -6, -6), point);
}
@end

@interface BNCardOverlayActionButton : UIButton
@end

@implementation BNCardOverlayActionButton
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat dx = MIN(0.0, (CGRectGetWidth(self.bounds) - BNTouchTargetMin) * 0.5);
    CGFloat dy = MIN(0.0, (CGRectGetHeight(self.bounds) - BNTouchTargetMin) * 0.5);
    return CGRectContainsPoint(CGRectInset(self.bounds, dx, dy), point);
}
@end

@interface BNVideoCardCell () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIView *coverContainer;
@property (nonatomic, strong) UIImageView *coverView;
@property (nonatomic, strong) UIImageView *coverBottomScrimView;
@property (nonatomic, strong) UIImageView *coverPlayIcon;
@property (nonatomic, strong) UILabel *coverPlayLabel;
@property (nonatomic, strong) UIImageView *coverDanmakuIcon;
@property (nonatomic, strong) UILabel *coverDanmakuLabel;
@property (nonatomic, strong) UIView *hotBadgeView;
@property (nonatomic, strong) UIImageView *hotBadgeIcon;
@property (nonatomic, strong) UILabel *hotBadgeLabel;
@property (nonatomic, strong) BNBadgeLabel *durationLabel;
@property (nonatomic, strong) BNBadgeLabel *statusLabel;
@property (nonatomic, strong) UILabel *watchedLabel;
@property (nonatomic, strong) UIView *progressTrack;
@property (nonatomic, strong) UIView *progressFill;
@property (nonatomic, strong) BNCardRemoveButton *removeButton;
@property (nonatomic, strong) UIView *selectionBadge;
@property (nonatomic, strong) UIImageView *selectionCheckIcon;
@property (nonatomic, copy, nullable) void (^removeHandler)(BNVideo *video);
@property (nonatomic, strong, nullable) UILongPressGestureRecognizer *notInterestedLongPress;
@property (nonatomic, strong, nullable) UIView *notInterestedOverlay;
@property (nonatomic, strong, nullable) UIVisualEffectView *notInterestedBlurView;
@property (nonatomic, strong, nullable) UIView *notInterestedScrimView;
@property (nonatomic, strong, nullable) BNCardOverlayActionButton *notInterestedButton;
@property (nonatomic, strong, nullable) UITapGestureRecognizer *notInterestedBgTap;
@property (nonatomic, assign, getter=isNotInterestedOverlayVisible) BOOL notInterestedOverlayVisible;
@property (nonatomic, assign) NSInteger notInterestedAnimGen;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIView *metaRow;
@property (nonatomic, strong) UIImageView *authorAvatarView;
@property (nonatomic, strong) UILabel *authorAvatarInitialLabel;
@property (nonatomic, strong) UIView *rcmdBadgeView;
@property (nonatomic, strong) UIImageView *rcmdBadgeIcon;
@property (nonatomic, strong) UILabel *rcmdBadgeLabel;
@property (nonatomic, strong) UILabel *authorLabel;
@property (nonatomic, strong) UILabel *playLabel;
@property (nonatomic, strong) UIView *skeletonTitleOne;
@property (nonatomic, strong) UIView *skeletonTitleTwo;
@property (nonatomic, strong) UIView *skeletonMeta;
@property (nonatomic, strong) BNVideo *video;
@property (nonatomic, copy, nullable) NSString *loadedCoverURL;
@property (nonatomic, strong, nullable) id coverLoadToken;
@property (nonatomic, assign) NSInteger imageGeneration;
@property (nonatomic, copy, nullable) NSString *loadedAvatarURL;
@property (nonatomic, strong, nullable) id avatarLoadToken;
@property (nonatomic, assign) NSInteger avatarGeneration;
@property (nonatomic, assign) BOOL skeleton;
@property (nonatomic, assign) BOOL editingMode;
@property (nonatomic, assign) BOOL itemSelected;
@property (nonatomic, assign) BOOL hasAppliedTheme;
@property (nonatomic, assign) BOOL appliedThemeDark;
@property (nonatomic, assign) BOOL appliedOpaqueBg;
@property (nonatomic, strong, nullable) UIColor *appliedSurfaceBg;
@property (nonatomic, assign) NSInteger appliedDurationOverlay;
@property (nonatomic, assign) BOOL appliedDurationDark;
@property (nonatomic, assign) NSInteger appliedHiddenSubcolorDark;
@property (nonatomic, assign) double progressValue;
@property (nonatomic, copy, nullable) NSString *statusTextValue;
@property (nonatomic, assign) BOOL showsCoverStatsOverlay;
@property (nonatomic, assign) BOOL showsCoverPlayStat;
@property (nonatomic, assign) BOOL showsCoverDanmakuStat;
@property (nonatomic, assign) BOOL showsHotCoverBadge;
@property (nonatomic, assign) BOOL showsRcmdBadgeInMeta;
@property (nonatomic, assign) BOOL showsRcmdHotIconInMeta;
@property (nonatomic, copy, nullable) NSString *configuredTitleText;
@property (nonatomic, assign) CGFloat cachedDurationWidth;
@property (nonatomic, assign) CGFloat cachedStatusWidth;
@property (nonatomic, assign) CGFloat cachedCoverPlayWidth;
@property (nonatomic, assign) CGFloat cachedCoverDanmakuWidth;
@property (nonatomic, assign) CGFloat cachedHotBadgeLabelWidth;
@property (nonatomic, assign) CGFloat cachedMetaPlayWidth;
@property (nonatomic, assign) CGFloat cachedRcmdLabelWidth;
@end

@implementation BNVideoCardCell

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;

    _appliedDurationOverlay = -1;
    _appliedHiddenSubcolorDark = -1;

    _coverContainer = [UIView new];
    _coverContainer.backgroundColor = UIColor.clearColor;
    _coverContainer.userInteractionEnabled = NO;
    [self.contentView addSubview:_coverContainer];

    _coverView = [UIImageView new];
    _coverView.contentMode = UIViewContentModeScaleAspectFill;
    _coverView.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusCover];
    _coverView.layer.masksToBounds = YES;
    [_coverContainer addSubview:_coverView];

    _coverBottomScrimView = [[UIImageView alloc] initWithImage:[[BNTheme sharedTheme] coverScrimImage]];
    _coverBottomScrimView.contentMode = UIViewContentModeScaleToFill;
    _coverBottomScrimView.userInteractionEnabled = NO;
    _coverBottomScrimView.hidden = YES;
    [_coverContainer addSubview:_coverBottomScrimView];

    _coverPlayIcon = [UIImageView new];
    _coverPlayIcon.contentMode = UIViewContentModeScaleAspectFit;
    _coverPlayIcon.hidden = YES;
    [_coverContainer addSubview:_coverPlayIcon];

    _coverPlayLabel = [UILabel new];
    _coverPlayLabel.numberOfLines = 1;
    _coverPlayLabel.hidden = YES;
    [_coverContainer addSubview:_coverPlayLabel];

    _coverDanmakuIcon = [UIImageView new];
    _coverDanmakuIcon.contentMode = UIViewContentModeScaleAspectFit;
    _coverDanmakuIcon.hidden = YES;
    [_coverContainer addSubview:_coverDanmakuIcon];

    _coverDanmakuLabel = [UILabel new];
    _coverDanmakuLabel.numberOfLines = 1;
    _coverDanmakuLabel.hidden = YES;
    [_coverContainer addSubview:_coverDanmakuLabel];

    _hotBadgeView = [UIView new];
    _hotBadgeView.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusMicro];
    _hotBadgeView.clipsToBounds = NO;
    _hotBadgeView.hidden = YES;
    [_coverContainer addSubview:_hotBadgeView];

    _hotBadgeIcon = [UIImageView new];
    _hotBadgeIcon.contentMode = UIViewContentModeScaleAspectFit;
    [_hotBadgeView addSubview:_hotBadgeIcon];

    _hotBadgeLabel = [UILabel new];
    _hotBadgeLabel.text = @"热门";
    _hotBadgeLabel.numberOfLines = 1;
    [_hotBadgeView addSubview:_hotBadgeLabel];

    _durationLabel = [BNBadgeLabel new];
    _durationLabel.translatesAutoresizingMaskIntoConstraints = YES;
    [_coverContainer addSubview:_durationLabel];

    _statusLabel = [BNBadgeLabel new];
    _statusLabel.translatesAutoresizingMaskIntoConstraints = YES;
    _statusLabel.hidden = YES;
    [_coverContainer addSubview:_statusLabel];

    _watchedLabel = [UILabel new];
    _watchedLabel.textAlignment = NSTextAlignmentLeft;
    _watchedLabel.hidden = YES;
    [_coverContainer addSubview:_watchedLabel];

    _progressTrack = [UIView new];
    _progressTrack.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusMicro] * 0.5;
    _progressTrack.layer.masksToBounds = NO;
    _progressTrack.hidden = YES;
    [_coverContainer addSubview:_progressTrack];

    _progressFill = [UIView new];
    _progressFill.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusMicro] * 0.5;
    [_progressTrack addSubview:_progressFill];

    _removeButton = [BNCardRemoveButton buttonWithType:UIButtonTypeSystem];
    _removeButton.hidden = YES;
    _removeButton.accessibilityLabel = @"从列表移除";
    _removeButton.tintColor = UIColor.whiteColor;
    [_removeButton setImage:[[BNTheme sharedTheme] iconNamed:@"close" size:BNIconSizeSmall filled:NO] forState:UIControlStateNormal];
    [_removeButton addTarget:self action:@selector(removeTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_removeButton];

    _selectionBadge = [UIView new];
    _selectionBadge.userInteractionEnabled = NO;
    _selectionBadge.hidden = YES;
    _selectionBadge.clipsToBounds = NO;
    [self.contentView addSubview:_selectionBadge];

    _selectionCheckIcon = [UIImageView new];
    _selectionCheckIcon.contentMode = UIViewContentModeScaleAspectFit;
    _selectionCheckIcon.hidden = YES;
    [_selectionBadge addSubview:_selectionCheckIcon];

    _titleLabel = [UILabel new];
    _titleLabel.numberOfLines = 2;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.contentView addSubview:_titleLabel];

    _metaRow = [UIView new];
    _metaRow.userInteractionEnabled = NO;
    [self.contentView addSubview:_metaRow];

    // Sibling behind _authorAvatarView so _authorAvatarView stays a leaf view with zero offscreen passes.
    _authorAvatarInitialLabel = [UILabel new];
    _authorAvatarInitialLabel.textAlignment = NSTextAlignmentCenter;
    _authorAvatarInitialLabel.clipsToBounds = NO;
    _authorAvatarInitialLabel.hidden = YES;
    [_metaRow addSubview:_authorAvatarInitialLabel];

    _authorAvatarView = [UIImageView new];
    _authorAvatarView.contentMode = UIViewContentModeScaleAspectFill;
    _authorAvatarView.clipsToBounds = YES;
    _authorAvatarView.hidden = YES;
    [_metaRow addSubview:_authorAvatarView];

    _rcmdBadgeView = [UIView new];
    _rcmdBadgeView.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusMicro];
    _rcmdBadgeView.clipsToBounds = NO;
    _rcmdBadgeView.hidden = YES;
    [_metaRow addSubview:_rcmdBadgeView];

    _rcmdBadgeIcon = [UIImageView new];
    _rcmdBadgeIcon.contentMode = UIViewContentModeScaleAspectFit;
    _rcmdBadgeIcon.hidden = YES;
    [_rcmdBadgeView addSubview:_rcmdBadgeIcon];

    _rcmdBadgeLabel = [UILabel new];
    _rcmdBadgeLabel.numberOfLines = 1;
    _rcmdBadgeLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_rcmdBadgeView addSubview:_rcmdBadgeLabel];

    _authorLabel = [UILabel new];
    _authorLabel.numberOfLines = 1;
    _authorLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_metaRow addSubview:_authorLabel];

    _playLabel = [UILabel new];
    _playLabel.numberOfLines = 1;
    _playLabel.textAlignment = NSTextAlignmentRight;
    [_metaRow addSubview:_playLabel];

    _skeletonTitleOne = [UIView new];
    _skeletonTitleTwo = [UIView new];
    _skeletonMeta = [UIView new];
    for (UIView *view in @[_skeletonTitleOne, _skeletonTitleTwo, _skeletonMeta]) {
        view.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusMicro];
        view.hidden = YES;
        [self.contentView addSubview:view];
    }

    _notInterestedLongPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleNotInterestedLongPress:)];
    _notInterestedLongPress.minimumPressDuration = 0.35;
    _notInterestedLongPress.allowableMovement = 12.0;
    _notInterestedLongPress.cancelsTouchesInView = YES;
    _notInterestedLongPress.delegate = self;
    [self.contentView addGestureRecognizer:_notInterestedLongPress];

    [self applyTheme];
    return self;
}

- (void)configureWithVideo:(BNVideo *)video {
    [self configureWithVideo:video status:nil progress:0];
}

- (void)configureWithVideo:(BNVideo *)video status:(NSString *)status progress:(double)progress {
    BOOL wasSkeleton = self.skeleton;
    NSString *prevBvid = self.video.bvid;
    self.video = video;
    self.skeleton = NO;
    if (!prevBvid.length || ![prevBvid isEqualToString:video.bvid]) {
        [self setNotInterestedOverlayVisible:NO animated:NO];
    }
    [self setSkeletonBarsHidden:YES];
    self.statusTextValue = status ?: @"";
    self.progressValue = MAX(0, MIN(progress, 1.0));

    self.titleLabel.hidden = NO;
    self.metaRow.hidden = NO;
    self.durationLabel.hidden = video.duration <= 0;
    self.statusLabel.hidden = status.length == 0;
    self.statusLabel.text = status;
    if (!self.statusLabel.hidden) {
        [self.statusLabel applyTheme];
    }
    self.watchedLabel.hidden = progress <= 0;
    self.watchedLabel.text = progress > 0 && video.duration > 0
        ? [NSString stringWithFormat:@"看到 %@", BNFormatDuration((long long)(video.duration * MIN(progress, 1.0)))]
        : nil;
    self.progressTrack.hidden = progress <= 0;

    BNTheme *theme = [BNTheme sharedTheme];
    NSString *title = video.title ?: @"";
    if (![self.configuredTitleText isEqualToString:title]) {
        self.configuredTitleText = title;
        self.titleLabel.attributedText = [self titleAttributedString:title];
    }

    NSString *durText = video.duration > 0 ? BNFormatDuration(video.duration) : @"";
    self.durationLabel.text = durText;

    BOOL showStats = (progress <= 0.0) && (video.playCount > 0 || video.hasDanmakuCount);
    self.showsCoverStatsOverlay = showStats;
    self.showsCoverPlayStat = showStats && (video.playCount > 0);
    self.showsCoverDanmakuStat = showStats && video.hasDanmakuCount;
    NSString *coverPlayText = self.showsCoverPlayStat ? BNFormatCount(video.playCount) : @"";
    NSString *coverDmText = self.showsCoverDanmakuStat ? BNFormatCount(video.danmakuCount) : @"";
    self.coverPlayLabel.text = coverPlayText;
    self.coverDanmakuLabel.text = coverDmText;

    BOOL dynamicMode = (self.cardStyle == BNVideoCardStyleDynamic || self.showsAuthorAvatar);
    BOOL isRec = (self.cardStyle == BNVideoCardStyleRecommend);
    BOOL hasLikeBadge = isRec && video.isLikeRcmdReason;
    BOOL showHotOnCover = (status.length == 0) && video.isPopular &&
        (dynamicMode || (isRec && (video.isFollowedAuthor || hasLikeBadge)));
    self.showsHotCoverBadge = showHotOnCover;
    self.hotBadgeView.hidden = !showHotOnCover;

    if (dynamicMode) {
        self.showsRcmdBadgeInMeta = NO;
        self.showsRcmdHotIconInMeta = NO;
        self.authorLabel.hidden = NO;
        self.authorLabel.text = video.author.length ? video.author : @"未知作者";
        NSString *pubTime = BNFormatPublishTime(video.publishedAt, video.publishTimeText);
        self.playLabel.text = pubTime;
        self.playLabel.hidden = (pubTime.length == 0);
    } else if (isRec) {
        self.playLabel.text = @"";
        self.playLabel.hidden = YES;
        if (hasLikeBadge) {
            self.showsRcmdBadgeInMeta = YES;
            self.showsRcmdHotIconInMeta = NO;
            self.rcmdBadgeLabel.text = video.rcmdReason;
            self.authorLabel.hidden = YES;
            self.authorLabel.text = @"";
        } else if (video.isFollowedAuthor) {
            self.showsRcmdBadgeInMeta = YES;
            self.showsRcmdHotIconInMeta = NO;
            self.rcmdBadgeLabel.text = @"已关注";
            self.authorLabel.hidden = NO;
            self.authorLabel.text = video.author.length ? video.author : @"未知作者";
        } else if (video.isPopular) {
            self.showsRcmdBadgeInMeta = YES;
            self.showsRcmdHotIconInMeta = YES;
            self.rcmdBadgeLabel.text = @"热门";
            self.authorLabel.hidden = NO;
            self.authorLabel.text = video.author.length ? video.author : @"未知作者";
        } else if (video.rcmdReason.length > 0) {
            self.showsRcmdBadgeInMeta = YES;
            self.showsRcmdHotIconInMeta = NO;
            self.rcmdBadgeLabel.text = video.rcmdReason;
            self.authorLabel.hidden = NO;
            self.authorLabel.text = video.author.length ? video.author : @"未知作者";
        } else {
            self.showsRcmdBadgeInMeta = NO;
            self.showsRcmdHotIconInMeta = NO;
            self.rcmdBadgeLabel.text = @"";
            self.authorLabel.hidden = NO;
            self.authorLabel.text = video.author.length ? video.author : @"未知作者";
        }
    } else {
        self.playLabel.text = @"";
        self.playLabel.hidden = YES;
        self.authorLabel.hidden = NO;
        self.authorLabel.text = video.author.length ? video.author : @"未知作者";
        if (video.rcmdReason.length > 0 && ![video.rcmdReason isEqualToString:@"热门"]) {
            self.showsRcmdBadgeInMeta = YES;
            self.showsRcmdHotIconInMeta = NO;
            self.rcmdBadgeLabel.text = video.rcmdReason;
        } else {
            self.showsRcmdBadgeInMeta = NO;
            self.showsRcmdHotIconInMeta = NO;
            self.rcmdBadgeLabel.text = @"";
        }
    }

    [self updateDurationAppearanceForTheme:theme];
    [self syncConditionalColorsIfNeeded:theme];
    [self refreshMeasuredWidths];
    [self updateAuthorAvatarVisibilityAndLoad];
    [self setNeedsLayout];

    NSString *nextCover = video.cover ?: @"";
    if (!wasSkeleton && nextCover.length > 0 && [self.loadedCoverURL isEqualToString:nextCover] &&
        (self.coverView.image != nil || self.coverLoadToken != nil)) {
        if (self.coverView.image) self.coverView.backgroundColor = UIColor.clearColor;
        return;
    }
    self.imageGeneration += 1;
    NSInteger generation = self.imageGeneration;
    if (self.coverLoadToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.coverLoadToken];
        self.coverLoadToken = nil;
    }
    self.loadedCoverURL = nextCover;
    UIImage *cached = nextCover.length
        ? [[BNImageLoader sharedLoader] cachedImageAtURL:nextCover targetWidth:240]
        : nil;
    if (cached) {
        self.coverView.image = cached;
        self.coverView.backgroundColor = UIColor.clearColor;
        return;
    }
    self.coverView.image = nil;
    self.coverView.backgroundColor = [theme color:BNColorRoleSkeleton];
    if (!nextCover.length) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    self.coverLoadToken = [[BNImageLoader sharedLoader] loadImageAtURL:nextCover targetWidth:240 completion:^(UIImage *image) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.imageGeneration != generation) return;
        self.coverLoadToken = nil;
        if (image) {
            self.coverView.image = image;
            self.coverView.backgroundColor = UIColor.clearColor;
        } else {
            self.coverView.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleSkeleton];
        }
    }];
}

- (void)refreshMeasuredWidths {
    self.cachedDurationWidth = self.durationLabel.hidden
        ? 0.0
        : BNCardMeasureSingleLineWidth(self.durationLabel.text, self.durationLabel.font, 160.0);
    self.cachedStatusWidth = self.statusLabel.hidden
        ? 0.0
        : BNCardMeasureSingleLineWidth(self.statusLabel.text, self.statusLabel.font, 180.0);
    self.cachedCoverPlayWidth = self.showsCoverPlayStat
        ? BNCardMeasureSingleLineWidth(self.coverPlayLabel.text, self.coverPlayLabel.font, 100.0)
        : 0.0;
    self.cachedCoverDanmakuWidth = self.showsCoverDanmakuStat
        ? BNCardMeasureSingleLineWidth(self.coverDanmakuLabel.text, self.coverDanmakuLabel.font, 100.0)
        : 0.0;
    self.cachedMetaPlayWidth = (!self.playLabel.hidden && self.playLabel.text.length > 0)
        ? BNCardMeasureSingleLineWidth(self.playLabel.text, self.playLabel.font, 120.0)
        : 0.0;
    self.cachedRcmdLabelWidth = (self.showsRcmdBadgeInMeta && self.rcmdBadgeLabel.text.length > 0)
        ? BNCardMeasureSingleLineWidth(self.rcmdBadgeLabel.text, self.rcmdBadgeLabel.font, 140.0)
        : 0.0;
    if (self.cachedHotBadgeLabelWidth <= 0.0) {
        self.cachedHotBadgeLabelWidth = BNCardMeasureSingleLineWidth(self.hotBadgeLabel.text, self.hotBadgeLabel.font, 80.0);
    }
}

- (NSString *)accessibilityLabel {
    if (self.skeleton || !self.video) return nil;
    BNVideo *video = self.video;
    NSString *dmVoice = video.hasDanmakuCount
        ? [NSString stringWithFormat:@"，%@条弹幕", BNFormatCount(video.danmakuCount)]
        : @"";
    NSString *badgeVoice = self.showsRcmdBadgeInMeta && self.rcmdBadgeLabel.text.length
        ? self.rcmdBadgeLabel.text
        : (video.author ?: @"");
    return [NSString stringWithFormat:@"%@，%@，%@%@",
            video.title ?: @"", badgeVoice,
            video.playCount > 0 ? [NSString stringWithFormat:@"%@次播放", BNFormatCount(video.playCount)] : @"",
            dmVoice];
}

- (void)setCardStyle:(BNVideoCardStyle)cardStyle {
    if (_cardStyle == cardStyle) return;
    _cardStyle = cardStyle;
    if (cardStyle == BNVideoCardStyleDynamic) {
        self.showsAuthorAvatar = YES;
    }
    [self setNeedsLayout];
}

- (void)setShowsAuthorAvatar:(BOOL)showsAuthorAvatar {
    if (_showsAuthorAvatar == showsAuthorAvatar) return;
    _showsAuthorAvatar = showsAuthorAvatar;
    [self updateAuthorAvatarVisibilityAndLoad];
    [self setNeedsLayout];
}

- (void)cancelPendingAuthorAvatarLoad {
    self.avatarGeneration += 1;
    if (self.avatarLoadToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.avatarLoadToken];
        self.avatarLoadToken = nil;
    }
}

- (void)updateAuthorAvatarVisibilityAndLoad {
    BOOL show = (self.cardStyle == BNVideoCardStyleDynamic || self.showsAuthorAvatar) &&
                !self.skeleton && self.video != nil;
    self.authorAvatarView.hidden = !show;
    if (!show) {
        [self cancelPendingAuthorAvatarLoad];
        self.loadedAvatarURL = nil;
        self.authorAvatarView.image = nil;
        self.authorAvatarInitialLabel.hidden = YES;
        return;
    }
    BNStyleAvatarRing(self.authorAvatarView);

    NSString *initial = self.video.author.length ? [self.video.author substringToIndex:1] : @"UP";
    self.authorAvatarInitialLabel.text = initial;

    NSString *nextAvatar = self.video.authorAvatar ?: @"";
    if (nextAvatar.length > 0 && [self.loadedAvatarURL isEqualToString:nextAvatar] &&
        (self.authorAvatarView.image != nil || self.avatarLoadToken != nil)) {
        self.authorAvatarInitialLabel.hidden = (self.authorAvatarView.image != nil);
        return;
    }

    [self cancelPendingAuthorAvatarLoad];
    NSInteger generation = self.avatarGeneration;
    self.loadedAvatarURL = nextAvatar;
    UIImage *cachedAvatar = nextAvatar.length
        ? [[BNImageLoader sharedLoader] cachedAvatarAtURL:nextAvatar targetWidth:36]
        : nil;
    if (cachedAvatar) {
        self.authorAvatarView.image = cachedAvatar;
        self.authorAvatarInitialLabel.hidden = YES;
        return;
    }
    self.authorAvatarView.image = nil;
    self.authorAvatarInitialLabel.hidden = NO;
    if (!nextAvatar.length) return;

    __weak typeof(self) weakSelf = self;
    self.avatarLoadToken = [[BNImageLoader sharedLoader] loadAvatarAtURL:nextAvatar targetWidth:36 completion:^(UIImage *image) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.avatarGeneration != generation) return;
        self.avatarLoadToken = nil;
        if (image) {
            self.authorAvatarView.image = image;
            self.authorAvatarInitialLabel.hidden = YES;
        }
    }];
}

- (void)updateDurationAppearanceForTheme:(BNTheme *)theme {
    NSInteger wantOverlay = (self.showsCoverStatsOverlay && !self.skeleton) ? 1 : 0;
    if (wantOverlay == 1 && self.appliedDurationOverlay == 1) {
        return;
    }
    if (self.appliedDurationOverlay == wantOverlay && self.appliedDurationDark == theme.isDark) {
        return;
    }
    self.appliedDurationOverlay = wantOverlay;
    self.appliedDurationDark = theme.isDark;
    [self.durationLabel applyTheme];
    UIColor *statFg = [theme color:BNColorRoleCoverStatForeground];
    if (![self.durationLabel.textColor isEqual:statFg]) {
        self.durationLabel.textColor = statFg;
    }
    CGFloat clearRadius = (CGFloat)0;
    if (wantOverlay) {
        self.durationLabel.backgroundColor = UIColor.clearColor;
        self.durationLabel.layer.masksToBounds = NO;
        self.durationLabel.layer.cornerRadius = clearRadius;
    } else {
        self.durationLabel.backgroundColor = [theme color:BNColorRoleCoverStatScrim];
        self.durationLabel.layer.masksToBounds = YES;
        self.durationLabel.layer.cornerRadius = [theme radius:BNRadiusBadge];
    }
}

- (NSAttributedString *)titleAttributedString:(NSString *)title {
    static NSMutableParagraphStyle *paragraph;
    static NSDictionary<NSString *, id> *cachedAttrs;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        BNTheme *theme = [BNTheme sharedTheme];
        paragraph = [NSMutableParagraphStyle new];
        paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
        paragraph.lineSpacing = [theme lineSpacing:BNTextRoleCardTitle];
        cachedAttrs = @{
            NSFontAttributeName: [theme font:BNTextRoleCardTitle],
            NSParagraphStyleAttributeName: paragraph,
        };
    });
    NSString *safeTitle = title ?: @"";
    NSCache<NSString *, NSAttributedString *> *cache = BNCardTitleAttrCache();
    NSAttributedString *cached = [cache objectForKey:safeTitle];
    if (cached) return cached;

    NSAttributedString *built = [[NSAttributedString alloc] initWithString:safeTitle attributes:cachedAttrs];
    if (safeTitle.length > 0) {
        [cache setObject:built forKey:safeTitle];
    }
    return built;
}

- (void)setRemoveHandler:(void (^)(BNVideo *))handler {
    _removeHandler = [handler copy];
    self.removeButton.hidden = (handler == nil || self.editingMode || self.skeleton);
}

- (void)setEditingMode:(BOOL)editing selected:(BOOL)selected {
    _editingMode = editing;
    _itemSelected = selected;
    if (editing) {
        [self setNotInterestedOverlayVisible:NO animated:NO];
    }
    self.selectionBadge.hidden = !editing || self.skeleton;
    self.removeButton.hidden = editing || self.removeHandler == nil || self.skeleton;
    [self updateSelectionAppearance];
}

- (void)updateSelectionAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    if (!self.editingMode || self.skeleton) {
        self.coverView.layer.borderWidth = 0;
        self.selectionCheckIcon.hidden = YES;
        return;
    }
    if (self.itemSelected) {
        self.selectionBadge.backgroundColor = [theme color:BNColorRoleAccent];
        self.selectionBadge.layer.borderWidth = 1.5;
        self.selectionBadge.layer.borderColor = [[theme color:BNColorRoleOnAccent] CGColor];
        self.selectionCheckIcon.hidden = NO;
        self.coverView.layer.borderWidth = 2.0;
        self.coverView.layer.borderColor = [[theme color:BNColorRoleAccent] CGColor];
    } else {
        self.selectionBadge.backgroundColor = [theme color:BNColorRoleMediaScrim];
        self.selectionBadge.layer.borderWidth = 1.5;
        self.selectionBadge.layer.borderColor = [[[theme color:BNColorRoleOnMedia] colorWithAlphaComponent:0.85] CGColor];
        self.selectionCheckIcon.hidden = YES;
        self.coverView.layer.borderWidth = 0;
    }
}

- (void)removeTapped {
    if (self.video && self.removeHandler) self.removeHandler(self.video);
}

#pragma mark - Long-Press Not Interested Overlay

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer == self.notInterestedLongPress) {
        if (!self.notInterestedHandler || self.skeleton || self.editingMode || !self.video || self.notInterestedOverlayVisible) {
            return NO;
        }
        CGPoint pt = [touch locationInView:self.contentView];
        return CGRectContainsPoint(self.coverContainer.frame, pt);
    }
    if (gestureRecognizer == self.notInterestedBgTap) {
        if (!self.notInterestedButton) return YES;
        CGPoint pt = [touch locationInView:self.notInterestedButton];
        return !CGRectContainsPoint(CGRectInset(self.notInterestedButton.bounds, -10.0, -10.0), pt);
    }
    return YES;
}

- (void)handleNotInterestedLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    if (!self.notInterestedHandler || self.skeleton || self.editingMode || !self.video) return;
    [super setHighlighted:NO];
    self.contentView.transform = CGAffineTransformIdentity;
    self.contentView.alpha = 1.0;
    if (self.notInterestedOverlayWillShowHandler) {
        self.notInterestedOverlayWillShowHandler(self);
    }
    [self setNotInterestedOverlayVisible:YES animated:YES];
}

- (void)ensureNotInterestedOverlayCreated {
    if (self.notInterestedOverlay) return;
    BNTheme *theme = [BNTheme sharedTheme];

    UIView *overlay = [UIView new];
    overlay.layer.cornerRadius = [theme radius:BNRadiusCover];
    overlay.clipsToBounds = YES;
    overlay.hidden = YES;
    overlay.alpha = 0.0;
    [self.contentView addSubview:overlay];
    self.notInterestedOverlay = overlay;

    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
    blur.userInteractionEnabled = NO;
    [overlay addSubview:blur];
    self.notInterestedBlurView = blur;

    UIView *scrim = [UIView new];
    scrim.userInteractionEnabled = NO;
    [overlay addSubview:scrim];
    self.notInterestedScrimView = scrim;

    BNCardOverlayActionButton *button = [BNCardOverlayActionButton buttonWithType:UIButtonTypeCustom];
    [button setTitle:@"不感兴趣" forState:UIControlStateNormal];
    button.imageEdgeInsets = UIEdgeInsetsMake(0.0, -3.0, 0.0, 3.0);
    button.titleEdgeInsets = UIEdgeInsetsMake(0.0, 3.0, 0.0, -3.0);
    button.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    button.accessibilityLabel = @"不感兴趣";
    [button addTarget:self action:@selector(notInterestedButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [button addTarget:self action:@selector(notInterestedButtonTouchDown) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [button addTarget:self action:@selector(notInterestedButtonTouchUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchDragExit | UIControlEventTouchCancel];
    [overlay addSubview:button];
    self.notInterestedButton = button;

    UITapGestureRecognizer *bgTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(notInterestedBackgroundTapped)];
    bgTap.cancelsTouchesInView = YES;
    bgTap.delegate = self;
    [overlay addGestureRecognizer:bgTap];
    self.notInterestedBgTap = bgTap;

    [self updateNotInterestedOverlayTheme];
}

- (void)updateNotInterestedOverlayTheme {
    if (!self.notInterestedOverlay) return;
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL reduceTransparency = UIAccessibilityIsReduceTransparencyEnabled();
    self.notInterestedOverlay.layer.cornerRadius = [theme radius:BNRadiusCover];
    self.notInterestedBlurView.hidden = reduceTransparency;
    self.notInterestedScrimView.backgroundColor = [theme color:BNColorRoleMediaScrim];
    self.notInterestedScrimView.alpha = reduceTransparency ? 0.88 : 0.24;

    UIColor *onMedia = [theme color:BNColorRoleOnMedia];
    self.notInterestedButton.titleLabel.font = [theme font:BNTextRoleButton];
    [self.notInterestedButton setTitleColor:onMedia forState:UIControlStateNormal];
    [self.notInterestedButton setImage:[theme iconNamed:@"close" size:BNIconSizeSmall filled:NO] forState:UIControlStateNormal];
    self.notInterestedButton.tintColor = onMedia;
    self.notInterestedButton.backgroundColor = [onMedia colorWithAlphaComponent:0.20];
    self.notInterestedButton.layer.borderColor = [[onMedia colorWithAlphaComponent:0.36] CGColor];
}

- (void)layoutNotInterestedOverlay {
    if (!self.notInterestedOverlay) return;
    CGRect coverRect = self.coverContainer.frame;
    if (CGRectIsEmpty(coverRect)) {
        CGFloat w = CGRectGetWidth(self.contentView.bounds);
        coverRect = CGRectMake(0.0, 0.0, w, floor(w * 9.0 / 16.0));
    }
    self.notInterestedOverlay.frame = coverRect;
    self.notInterestedBlurView.frame = self.notInterestedOverlay.bounds;
    self.notInterestedScrimView.frame = self.notInterestedOverlay.bounds;

    CGFloat maxBtnW = MAX(88.0, CGRectGetWidth(coverRect) - BNSpace24);
    CGSize fit = [self.notInterestedButton sizeThatFits:CGSizeMake(maxBtnW, 34.0)];
    CGFloat btnW = MIN(maxBtnW, MAX(104.0, ceil(fit.width) + 28.0));
    CGFloat btnH = 34.0;
    self.notInterestedButton.bounds = CGRectMake(0.0, 0.0, btnW, btnH);
    self.notInterestedButton.center = CGPointMake(CGRectGetWidth(coverRect) * 0.5, CGRectGetHeight(coverRect) * 0.5);
    self.notInterestedButton.layer.cornerRadius = CGRectGetHeight(self.notInterestedButton.bounds) * 0.5;
}

- (void)setNotInterestedOverlayVisible:(BOOL)visible animated:(BOOL)animated {
    self.notInterestedAnimGen += 1;
    NSInteger gen = self.notInterestedAnimGen;
    _notInterestedOverlayVisible = visible;
    if (visible) {
        [self ensureNotInterestedOverlayCreated];
        [self updateNotInterestedOverlayTheme];
        [self layoutNotInterestedOverlay];
        [self.contentView bringSubviewToFront:self.notInterestedOverlay];
        self.notInterestedOverlay.hidden = NO;
        self.notInterestedButton.alpha = 1.0;
        BOOL animate = animated && ![BNTheme sharedTheme].reduceMotion && self.window != nil;
        if (animate) {
            self.notInterestedOverlay.alpha = 0.0;
            self.notInterestedButton.transform = CGAffineTransformMakeScale(0.90, 0.90);
            [UIView animateWithDuration:BNMotionFade
                                  delay:0.0
                                options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                self.notInterestedOverlay.alpha = 1.0;
                self.notInterestedButton.transform = CGAffineTransformIdentity;
            } completion:nil];
        } else {
            self.notInterestedOverlay.alpha = 1.0;
            self.notInterestedButton.transform = CGAffineTransformIdentity;
        }
        return;
    }

    if (!self.notInterestedOverlay || self.notInterestedOverlay.hidden) {
        if (self.notInterestedOverlay) {
            self.notInterestedOverlay.alpha = 0.0;
            self.notInterestedOverlay.hidden = YES;
        }
        return;
    }

    BOOL animate = animated && ![BNTheme sharedTheme].reduceMotion && self.window != nil;
    if (animate) {
        [UIView animateWithDuration:BNMotionPress
                              delay:0.0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            self.notInterestedOverlay.alpha = 0.0;
            self.notInterestedButton.transform = CGAffineTransformMakeScale(0.94, 0.94);
        } completion:^(BOOL finished) {
            (void)finished;
            if (self.notInterestedAnimGen != gen || self.isNotInterestedOverlayVisible) return;
            self.notInterestedOverlay.hidden = YES;
            self.notInterestedButton.transform = CGAffineTransformIdentity;
        }];
    } else {
        self.notInterestedOverlay.alpha = 0.0;
        self.notInterestedOverlay.hidden = YES;
        self.notInterestedButton.transform = CGAffineTransformIdentity;
    }
}

- (void)notInterestedBackgroundTapped {
    [self setNotInterestedOverlayVisible:NO animated:YES];
}

- (void)notInterestedButtonTouchDown {
    self.notInterestedButton.alpha = 0.72;
}

- (void)notInterestedButtonTouchUp {
    self.notInterestedButton.alpha = 1.0;
}

- (void)notInterestedButtonTapped {
    BNVideo *targetVideo = self.video;
    void (^handler)(BNVideo *) = self.notInterestedHandler;
    [self setNotInterestedOverlayVisible:NO animated:NO];
    if (targetVideo && handler) {
        handler(targetVideo);
    }
}

- (void)setSkeleton:(BOOL)skeleton {
    _skeleton = skeleton;
    if (skeleton) {
        [self setNotInterestedOverlayVisible:NO animated:NO];
    }
    self.titleLabel.hidden = skeleton;
    self.metaRow.hidden = skeleton;
    self.authorLabel.hidden = skeleton;
    self.playLabel.hidden = skeleton;
    self.durationLabel.hidden = skeleton;
    self.coverBottomScrimView.hidden = skeleton;
    self.coverPlayIcon.hidden = YES;
    self.coverPlayLabel.hidden = YES;
    self.coverDanmakuIcon.hidden = YES;
    self.coverDanmakuLabel.hidden = YES;
    self.hotBadgeView.hidden = YES;
    self.rcmdBadgeView.hidden = YES;
    self.statusLabel.hidden = YES;
    self.watchedLabel.hidden = YES;
    self.progressTrack.hidden = YES;
    self.removeButton.hidden = YES;
    self.selectionBadge.hidden = YES;
    self.coverView.layer.borderWidth = 0;
    if (skeleton) {
        self.showsCoverStatsOverlay = NO;
        self.showsCoverPlayStat = NO;
        self.showsCoverDanmakuStat = NO;
        self.showsHotCoverBadge = NO;
        self.showsRcmdBadgeInMeta = NO;
        self.showsRcmdHotIconInMeta = NO;
        if (self.coverLoadToken) {
            [[BNImageLoader sharedLoader] cancelImageLoad:self.coverLoadToken];
            self.coverLoadToken = nil;
        }
        self.loadedCoverURL = nil;
        self.coverView.image = nil;
        UIColor *skeletonColor = [[BNTheme sharedTheme] color:BNColorRoleSkeleton];
        self.coverView.backgroundColor = skeletonColor;
        for (UIView *view in @[self.skeletonTitleOne, self.skeletonTitleTwo, self.skeletonMeta]) {
            view.backgroundColor = skeletonColor;
        }
    }
    [self updateAuthorAvatarVisibilityAndLoad];
    [self setSkeletonBarsHidden:!skeleton];
    self.isAccessibilityElement = !skeleton;
    [self setNeedsLayout];
}

- (void)setSkeletonBarsHidden:(BOOL)hidden {
    self.skeletonTitleOne.hidden = hidden;
    self.skeletonTitleTwo.hidden = hidden;
    self.skeletonMeta.hidden = hidden;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.imageGeneration += 1;
    if (self.coverLoadToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.coverLoadToken];
        self.coverLoadToken = nil;
    }
    [self cancelPendingAuthorAvatarLoad];
    _cardStyle = BNVideoCardStyleDefault;
    _showsAuthorAvatar = NO;
    self.loadedAvatarURL = nil;
    self.authorAvatarView.image = nil;
    self.authorAvatarView.hidden = YES;
    self.authorAvatarInitialLabel.hidden = YES;
    self.loadedCoverURL = nil;
    self.coverView.image = nil;
    self.video = nil;
    self.statusTextValue = nil;
    self.progressValue = 0;
    self.showsCoverStatsOverlay = NO;
    self.showsCoverPlayStat = NO;
    self.showsCoverDanmakuStat = NO;
    self.showsHotCoverBadge = NO;
    self.showsRcmdBadgeInMeta = NO;
    self.showsRcmdHotIconInMeta = NO;
    self.cachedDurationWidth = 0.0;
    self.cachedStatusWidth = 0.0;
    self.cachedCoverPlayWidth = 0.0;
    self.cachedCoverDanmakuWidth = 0.0;
    self.cachedMetaPlayWidth = 0.0;
    self.cachedRcmdLabelWidth = 0.0;
    self.coverBottomScrimView.hidden = YES;
    self.coverPlayIcon.hidden = YES;
    self.coverPlayLabel.hidden = YES;
    self.coverDanmakuIcon.hidden = YES;
    self.coverDanmakuLabel.hidden = YES;
    self.hotBadgeView.hidden = YES;
    self.rcmdBadgeView.hidden = YES;
    self.removeHandler = nil;
    self.notInterestedHandler = nil;
    self.notInterestedOverlayWillShowHandler = nil;
    [self setNotInterestedOverlayVisible:NO animated:NO];
    self.removeButton.hidden = YES;
    self.editingMode = NO;
    self.itemSelected = NO;
    self.selectionBadge.hidden = YES;
    self.coverView.layer.borderWidth = 0;
    self.statusLabel.hidden = YES;
    self.watchedLabel.hidden = YES;
    self.progressTrack.hidden = YES;
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    CGFloat h = CGRectGetHeight(self.contentView.bounds);
    if (w <= 0.0 || h <= 0.0) return;

    CGFloat coverW = w;
    CGFloat coverH = floor(coverW * 9.0 / 16.0);
    self.coverContainer.frame = CGRectMake(0.0, 0.0, coverW, coverH);
    self.coverView.frame = CGRectMake(0.0, 0.0, coverW, coverH);
    self.coverBottomScrimView.frame = CGRectMake(0.0, MAX(0.0, coverH - 30.0), coverW, MIN(30.0, coverH));

    if (!self.durationLabel.hidden) {
        CGFloat durW = MIN(MAX(0.0, coverW - 12.0), MAX(36.0, self.cachedDurationWidth));
        self.durationLabel.frame = CGRectMake(coverW - 6.0 - durW, coverH - 6.0 - 19.0, durW, 19.0);
    } else {
        self.durationLabel.frame = CGRectZero;
    }

    if (!self.statusLabel.hidden) {
        CGFloat statusW = MIN(MAX(0.0, coverW - 12.0), MAX(40.0, self.cachedStatusWidth));
        self.statusLabel.frame = CGRectMake(6.0, 6.0, statusW, 19.0);
    } else {
        self.statusLabel.frame = CGRectZero;
    }

    if (!self.watchedLabel.hidden) {
        CGFloat watchedMaxX = !self.durationLabel.hidden
            ? (CGRectGetMinX(self.durationLabel.frame) - 8.0)
            : (coverW - 8.0);
        self.watchedLabel.frame = CGRectMake(8.0, coverH - 6.0 - 14.0, MAX(0.0, watchedMaxX - 8.0), 14.0);
    } else {
        self.watchedLabel.frame = CGRectZero;
    }

    if (!self.progressTrack.hidden) {
        CGFloat trackW = MAX(0.0, coverW - 8.0);
        self.progressTrack.frame = CGRectMake(4.0, coverH - 2.0 - 3.0, trackW, 3.0);
        self.progressFill.frame = CGRectMake(0.0, 0.0, floor(trackW * self.progressValue), 3.0);
    }

    if (!self.removeButton.hidden) {
        self.removeButton.frame = CGRectMake(coverW - 6.0 - 34.0, 6.0, 34.0, 34.0);
        self.removeButton.layer.cornerRadius = CGRectGetHeight(self.removeButton.bounds) / 2.0;
    }

    if (!self.selectionBadge.hidden) {
        self.selectionBadge.frame = CGRectMake(coverW - 8.0 - 26.0, 8.0, 26.0, 26.0);
        self.selectionBadge.layer.cornerRadius = CGRectGetHeight(self.selectionBadge.bounds) / 2.0;
        self.selectionCheckIcon.frame = CGRectMake(5.0, 5.0, 16.0, 16.0);
    }

    BOOL showScrim = !self.skeleton && coverW > 0.0 &&
        (self.showsCoverStatsOverlay || !self.durationLabel.hidden || self.progressValue > 0.0);
    self.coverBottomScrimView.hidden = !showScrim;

    if (self.showsHotCoverBadge && !self.skeleton && coverW > 0.0) {
        self.hotBadgeView.hidden = NO;
        CGFloat lblW = self.cachedHotBadgeLabelWidth;
        CGFloat padX = 5.0;
        CGFloat iconS = 11.0;
        CGFloat gap = 2.0;
        CGFloat badgeW = padX + iconS + gap + lblW + padX;
        self.hotBadgeView.frame = CGRectMake(6.0, 6.0, badgeW, 18.0);
        self.hotBadgeIcon.frame = CGRectMake(padX, 3.5, iconS, iconS);
        self.hotBadgeLabel.frame = CGRectMake(padX + iconS + gap, 0.0, lblW, 18.0);
    } else {
        self.hotBadgeView.hidden = YES;
    }

    BOOL canStats = self.showsCoverStatsOverlay && !self.skeleton && coverW > 0.0;
    BOOL compactCover = (coverW < 190.0);
    CGFloat durGap = compactCover ? 5.0 : 6.0;
    CGFloat rightEdge = (!self.durationLabel.hidden && CGRectGetWidth(self.durationLabel.frame) > 0.0)
        ? (CGRectGetMinX(self.durationLabel.frame) - durGap)
        : (coverW - 7.0);
    CGFloat x = compactCover ? 6.0 : 7.0;
    CGFloat iconStep = compactCover ? 16.0 : 17.0;
    CGFloat statGap = compactCover ? 6.0 : 9.0;
    CGFloat centerY = MAX(10.0, coverH - 14.0);
    if (canStats && self.showsCoverPlayStat && x + iconStep + 16.0 <= rightEdge) {
        CGFloat playW = self.cachedCoverPlayWidth;
        CGFloat availPlayW = MIN(playW, rightEdge - (x + iconStep));
        self.coverPlayIcon.hidden = NO;
        self.coverPlayLabel.hidden = NO;
        self.coverPlayIcon.frame = CGRectMake(x, centerY - 7.0, 14.0, 14.0);
        self.coverPlayLabel.frame = CGRectMake(x + iconStep, centerY - 7.5, availPlayW, 15.0);
        x += iconStep + availPlayW + statGap;
    } else {
        self.coverPlayIcon.hidden = YES;
        self.coverPlayLabel.hidden = YES;
    }
    if (canStats && self.showsCoverDanmakuStat) {
        CGFloat dmW = self.cachedCoverDanmakuWidth;
        CGFloat remDmW = rightEdge - (x + iconStep);
        if (dmW > 0.0 && remDmW >= dmW - 0.5) {
            self.coverDanmakuIcon.hidden = NO;
            self.coverDanmakuLabel.hidden = NO;
            self.coverDanmakuIcon.frame = CGRectMake(x, centerY - 7.0, 14.0, 14.0);
            self.coverDanmakuLabel.frame = CGRectMake(x + iconStep, centerY - 7.5, dmW, 15.0);
        } else {
            self.coverDanmakuIcon.hidden = YES;
            self.coverDanmakuLabel.hidden = YES;
        }
    } else {
        self.coverDanmakuIcon.hidden = YES;
        self.coverDanmakuLabel.hidden = YES;
    }

    if (self.skeleton) {
        self.skeletonTitleOne.frame = CGRectMake(0.0, coverH + BNSpace8 + 2.0, w * 0.82, 14.0);
        self.skeletonTitleTwo.frame = CGRectMake(0.0, coverH + BNSpace8 + 22.0, w * 0.58, 14.0);
        self.skeletonMeta.frame = CGRectMake(0.0, coverH + BNSpace8 + 40.0 + BNSpace4 + 3.0, w * 0.36, 10.0);
        self.titleLabel.frame = CGRectZero;
        self.metaRow.frame = CGRectZero;
        self.metaRow.hidden = YES;
        return;
    }

    self.titleLabel.frame = CGRectMake(0.0, coverH + BNSpace8, w, 40.0);
    self.metaRow.frame = CGRectMake(0.0, coverH + BNSpace8 + 40.0 + BNSpace4, w, 18.0);
    [self layoutMetaRow];
    if (self.notInterestedOverlay && !self.notInterestedOverlay.hidden) {
        [self layoutNotInterestedOverlay];
        [self.contentView bringSubviewToFront:self.notInterestedOverlay];
    }
}

- (void)layoutMetaRow {
    if (self.skeleton || !self.video) {
        self.metaRow.hidden = YES;
        return;
    }
    self.metaRow.hidden = NO;
    CGFloat metaW = CGRectGetWidth(self.metaRow.bounds);
    if (metaW <= 0.0) return;

    BOOL dynamicMode = (self.cardStyle == BNVideoCardStyleDynamic || self.showsAuthorAvatar);
    CGFloat maxLeftX = metaW;
    if (dynamicMode && !self.playLabel.hidden && self.playLabel.text.length > 0) {
        CGFloat rightW = MIN(self.cachedMetaPlayWidth, floor(metaW * 0.44));
        self.playLabel.frame = CGRectMake(MAX(0.0, metaW - rightW), 1.0, rightW, 16.0);
        maxLeftX = MAX(0.0, metaW - rightW - 6.0);
    } else {
        self.playLabel.frame = CGRectZero;
    }

    if (dynamicMode) {
        self.rcmdBadgeView.hidden = YES;
        self.authorAvatarView.hidden = NO;
        CGRect avatarRect = CGRectMake(0.0, 0.0, 18.0, 18.0);
        self.authorAvatarInitialLabel.frame = avatarRect;
        self.authorAvatarInitialLabel.layer.cornerRadius = CGRectGetHeight(self.authorAvatarInitialLabel.bounds) / 2.0;
        self.authorAvatarView.frame = avatarRect;
        self.authorAvatarView.layer.cornerRadius = CGRectGetHeight(self.authorAvatarView.bounds) / 2.0;
        self.authorLabel.hidden = NO;
        self.authorLabel.frame = CGRectMake(24.0, 1.0, MAX(0.0, maxLeftX - 24.0), 16.0);
        return;
    }

    self.authorAvatarView.hidden = YES;
    self.authorAvatarInitialLabel.hidden = YES;
    if (self.showsRcmdBadgeInMeta && self.rcmdBadgeLabel.text.length > 0) {
        self.rcmdBadgeView.hidden = NO;
        CGFloat lblW = self.cachedRcmdLabelWidth;
        CGFloat padX = 5.0;
        CGFloat iconW = self.showsRcmdHotIconInMeta ? 12.0 : 0.0;
        CGFloat iconGap = self.showsRcmdHotIconInMeta ? 2.0 : 0.0;
        CGFloat badgeW = MIN(maxLeftX, padX + iconW + iconGap + lblW + padX);
        self.rcmdBadgeView.frame = CGRectMake(0.0, 1.0, badgeW, 16.0);
        if (self.showsRcmdHotIconInMeta) {
            self.rcmdBadgeIcon.hidden = NO;
            self.rcmdBadgeIcon.frame = CGRectMake(padX, 2.0, 12.0, 12.0);
        } else {
            self.rcmdBadgeIcon.hidden = YES;
        }
        CGFloat textX = padX + iconW + iconGap;
        self.rcmdBadgeLabel.frame = CGRectMake(textX, 0.0, MAX(0.0, badgeW - textX - padX), 16.0);
        if (!self.authorLabel.hidden) {
            CGFloat ax = badgeW + 5.0;
            self.authorLabel.frame = CGRectMake(ax, 1.0, MAX(0.0, maxLeftX - ax), 16.0);
        } else {
            self.authorLabel.frame = CGRectZero;
        }
        return;
    }

    self.rcmdBadgeView.hidden = YES;
    self.authorLabel.frame = self.authorLabel.hidden ? CGRectZero : CGRectMake(0.0, 1.0, maxLeftX, 16.0);
}

- (void)setHighlighted:(BOOL)highlighted {
    if (self.notInterestedOverlayVisible) {
        if (self.highlighted) [super setHighlighted:NO];
        return;
    }
    if (self.highlighted == highlighted) return;
    [super setHighlighted:highlighted];
    if ([BNTheme sharedTheme].reduceMotion) return;
    [UIView animateWithDuration:BNMotionPress delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.contentView.transform = highlighted ? CGAffineTransformMakeScale(0.982, 0.982) : CGAffineTransformIdentity;
        self.contentView.alpha = highlighted ? 0.88 : 1.0;
    } completion:nil];
}

- (void)syncConditionalColorsIfNeeded:(BNTheme *)theme {
    if (!self.hasAppliedTheme) return;
    NSInteger wantDark = theme.isDark ? 1 : 0;
    if (self.appliedHiddenSubcolorDark == wantDark) return;
    if (!self.playLabel.hidden) {
        self.playLabel.textColor = [theme color:BNColorRoleTextTertiary];
    }
    if (!self.rcmdBadgeView.hidden) {
        self.rcmdBadgeView.backgroundColor = [theme color:BNColorRoleRcmdBadgeBg];
        self.rcmdBadgeIcon.tintColor = [theme color:BNColorRoleRcmdBadgeText];
        self.rcmdBadgeLabel.textColor = [theme color:BNColorRoleRcmdBadgeText];
    }
    if (!self.hotBadgeView.hidden) {
        self.hotBadgeView.backgroundColor = [theme color:BNColorRolePopularBadgeFill];
    }
    if (!self.authorAvatarInitialLabel.hidden) {
        self.authorAvatarInitialLabel.backgroundColor = [theme color:BNColorRoleControlFill];
        self.authorAvatarInitialLabel.textColor = [theme color:BNColorRoleTextSecondary];
    }
    if (!self.progressTrack.hidden) {
        self.progressTrack.backgroundColor = [theme color:BNColorRoleMediaScrim];
        self.progressFill.backgroundColor = [theme color:BNColorRoleAccent];
    }
    if (!self.removeButton.hidden) {
        self.removeButton.backgroundColor = [theme color:BNColorRoleMediaScrim];
    }
    if (!self.playLabel.hidden && !self.rcmdBadgeView.hidden && !self.hotBadgeView.hidden &&
        !self.authorAvatarInitialLabel.hidden && !self.progressTrack.hidden && !self.removeButton.hidden) {
        self.appliedHiddenSubcolorDark = wantDark;
    }
}

- (void)setSurfaceBackgroundColor:(nullable UIColor *)surfaceBackgroundColor {
    BOOL same = (_surfaceBackgroundColor == surfaceBackgroundColor) ||
                (surfaceBackgroundColor && [_surfaceBackgroundColor isEqual:surfaceBackgroundColor]);
    if (same) return;
    _surfaceBackgroundColor = surfaceBackgroundColor;
    [self applyTheme];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL wantOpaque = (self.surfaceBackgroundColor != nil) || ![BNBackgroundManager sharedManager].hasActiveBackground;
    UIColor *targetBg = wantOpaque
        ? (self.surfaceBackgroundColor ?: [theme color:BNColorRoleBackground])
        : UIColor.clearColor;
    BOOL bgChanged = (self.appliedSurfaceBg != targetBg && ![self.appliedSurfaceBg isEqual:targetBg]);
    BOOL firstSetup = !self.hasAppliedTheme;
    BOOL themeChanged = firstSetup || self.appliedThemeDark != theme.isDark || self.appliedOpaqueBg != wantOpaque || bgChanged;
    if (!themeChanged) return;
    self.hasAppliedTheme = YES;
    self.appliedThemeDark = theme.isDark;
    self.appliedOpaqueBg = wantOpaque;
    self.appliedSurfaceBg = targetBg;

    self.opaque = wantOpaque;
    self.backgroundColor = targetBg;
    self.contentView.opaque = wantOpaque;
    self.contentView.backgroundColor = targetBg;
    self.titleLabel.opaque = wantOpaque;
    self.titleLabel.backgroundColor = targetBg;
    self.metaRow.opaque = wantOpaque;
    self.metaRow.backgroundColor = targetBg;
    self.authorLabel.opaque = wantOpaque;
    self.authorLabel.backgroundColor = targetBg;
    self.playLabel.opaque = wantOpaque;
    self.playLabel.backgroundColor = targetBg;

    NSInteger wantDark = theme.isDark ? 1 : 0;
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.authorLabel.textColor = [theme color:BNColorRoleTextSecondary];
    if (firstSetup || !self.playLabel.hidden) {
        self.playLabel.textColor = [theme color:BNColorRoleTextTertiary];
    }
    if (firstSetup || !self.rcmdBadgeView.hidden) {
        self.rcmdBadgeView.backgroundColor = [theme color:BNColorRoleRcmdBadgeBg];
        self.rcmdBadgeIcon.tintColor = [theme color:BNColorRoleRcmdBadgeText];
        self.rcmdBadgeLabel.textColor = [theme color:BNColorRoleRcmdBadgeText];
    }
    if (firstSetup || !self.hotBadgeView.hidden) {
        self.hotBadgeView.backgroundColor = [theme color:BNColorRolePopularBadgeFill];
    }
    if (firstSetup || !self.authorAvatarView.hidden) {
        self.authorAvatarView.backgroundColor = UIColor.clearColor;
        BNStyleAvatarRing(self.authorAvatarView);
    }
    if (firstSetup || !self.authorAvatarInitialLabel.hidden) {
        self.authorAvatarInitialLabel.backgroundColor = [theme color:BNColorRoleControlFill];
        self.authorAvatarInitialLabel.textColor = [theme color:BNColorRoleTextSecondary];
    }
    if (firstSetup || !self.progressTrack.hidden) {
        self.progressTrack.backgroundColor = [theme color:BNColorRoleMediaScrim];
        self.progressFill.backgroundColor = [theme color:BNColorRoleAccent];
    }
    if (firstSetup || !self.removeButton.hidden) {
        self.removeButton.backgroundColor = [theme color:BNColorRoleMediaScrim];
    }
    if (firstSetup) {
        self.appliedHiddenSubcolorDark = wantDark;
    } else if (self.playLabel.hidden || self.rcmdBadgeView.hidden || self.hotBadgeView.hidden ||
               self.authorAvatarInitialLabel.hidden || self.progressTrack.hidden || self.removeButton.hidden) {
        self.appliedHiddenSubcolorDark = -1;
    } else {
        self.appliedHiddenSubcolorDark = wantDark;
    }
    if (firstSetup || self.skeleton) {
        UIColor *skeletonColor = [theme color:BNColorRoleSkeleton];
        for (UIView *view in @[self.skeletonTitleOne, self.skeletonTitleTwo, self.skeletonMeta]) {
            view.backgroundColor = skeletonColor;
        }
    }
    if (firstSetup || !self.statusLabel.hidden) {
        [self.statusLabel applyTheme];
    }
    [self updateDurationAppearanceForTheme:theme];
    if (self.notInterestedOverlay) {
        [self updateNotInterestedOverlayTheme];
    }
    if (!self.coverView.image) self.coverView.backgroundColor = [theme color:BNColorRoleSkeleton];
    if (firstSetup || self.editingMode) {
        [self updateSelectionAppearance];
    }
    if (firstSetup) {
        UIColor *statFg = [theme color:BNColorRoleCoverStatForeground];
        UIColor *onMedia = [theme color:BNColorRoleOnMedia];
        self.coverPlayIcon.image = [theme iconNamed:@"bili-play" size:14 filled:NO];
        self.coverPlayIcon.tintColor = statFg;
        self.coverPlayLabel.font = [theme monospacedFont:BNTextRoleMicro];
        self.coverPlayLabel.textColor = statFg;
        self.coverDanmakuIcon.image = [theme iconNamed:@"bili-danmaku" size:14 filled:NO];
        self.coverDanmakuIcon.tintColor = statFg;
        self.coverDanmakuLabel.font = [theme monospacedFont:BNTextRoleMicro];
        self.coverDanmakuLabel.textColor = statFg;
        self.hotBadgeIcon.image = [theme iconNamed:@"bili-hot" size:BNIconSizeMicro filled:NO];
        self.hotBadgeIcon.tintColor = onMedia;
        self.hotBadgeLabel.font = [theme font:BNTextRoleBadge];
        self.hotBadgeLabel.textColor = onMedia;
        self.authorAvatarInitialLabel.font = [theme font:BNTextRoleMicro];
        self.rcmdBadgeIcon.image = [theme iconNamed:@"bili-hot" size:BNIconSizeMicro filled:NO];
        self.rcmdBadgeLabel.font = [theme font:BNTextRoleBadge];
        self.authorLabel.font = [theme font:BNTextRoleMeta];
        self.playLabel.font = [theme monospacedFont:BNTextRoleMeta];
        self.watchedLabel.font = [theme font:BNTextRoleBadge];
        self.watchedLabel.textColor = onMedia;
        self.selectionCheckIcon.image = [theme iconNamed:@"check" size:BNIconSizeSmall filled:NO];
        self.selectionCheckIcon.tintColor = [theme color:BNColorRoleOnAccent];
        self.cachedHotBadgeLabelWidth = BNCardMeasureSingleLineWidth(self.hotBadgeLabel.text, self.hotBadgeLabel.font, 80.0);
        [self refreshMeasuredWidths];
        [self setNeedsLayout];
    }
}

@end

#pragma mark - Multi-select video row cell

@interface BNSelectableVideoRowCell ()
@property (nonatomic, strong) UIView *selectionRing;
@property (nonatomic, strong) UIView *selectionBadge;
@property (nonatomic, strong) UIImageView *selectionCheckIcon;
@property (nonatomic, assign) BOOL editingMode;
@property (nonatomic, assign) BOOL itemSelected;
@end

@implementation BNSelectableVideoRowCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;

    _selectionRing = [UIView new];
    _selectionRing.translatesAutoresizingMaskIntoConstraints = NO;
    _selectionRing.userInteractionEnabled = NO;
    _selectionRing.hidden = YES;
    [self.contentView addSubview:_selectionRing];

    _selectionBadge = [UIView new];
    _selectionBadge.translatesAutoresizingMaskIntoConstraints = NO;
    _selectionBadge.userInteractionEnabled = NO;
    _selectionBadge.hidden = YES;
    _selectionBadge.clipsToBounds = NO;
    [self.contentView addSubview:_selectionBadge];

    _selectionCheckIcon = [UIImageView new];
    _selectionCheckIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _selectionCheckIcon.contentMode = UIViewContentModeScaleAspectFit;
    _selectionCheckIcon.hidden = YES;
    [_selectionBadge addSubview:_selectionCheckIcon];

    [NSLayoutConstraint activateConstraints:@[
        [_selectionRing.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor],
        [_selectionRing.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor],
        [_selectionRing.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:BNSpace4],
        [_selectionRing.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-BNSpace4],

        [_selectionBadge.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:BNSpace24],
        [_selectionBadge.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:BNSpace20],
        [_selectionBadge.widthAnchor constraintEqualToConstant:BNSpace24],
        [_selectionBadge.heightAnchor constraintEqualToConstant:BNSpace24],

        [_selectionCheckIcon.centerXAnchor constraintEqualToAnchor:_selectionBadge.centerXAnchor],
        [_selectionCheckIcon.centerYAnchor constraintEqualToAnchor:_selectionBadge.centerYAnchor],
        [_selectionCheckIcon.widthAnchor constraintEqualToConstant:BNIconSizeSmall],
        [_selectionCheckIcon.heightAnchor constraintEqualToConstant:BNIconSizeSmall],
    ]];
    [self applySelectionTheme];
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.editingMode = NO;
    self.itemSelected = NO;
    self.selectionRing.hidden = YES;
    self.selectionRing.layer.borderWidth = 0;
    self.selectionBadge.hidden = YES;
    self.selectionCheckIcon.hidden = YES;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.selectionBadge.layer.cornerRadius = CGRectGetHeight(self.selectionBadge.bounds) / 2.0;
    [self.contentView bringSubviewToFront:self.selectionRing];
    [self.contentView bringSubviewToFront:self.selectionBadge];
}

- (void)setEditingMode:(BOOL)editing selected:(BOOL)selected {
    _editingMode = editing;
    _itemSelected = selected;
    self.selectionBadge.hidden = !editing;
    [self updateSelectionAppearance];
    if (editing) {
        [self.contentView bringSubviewToFront:self.selectionRing];
        [self.contentView bringSubviewToFront:self.selectionBadge];
    }
}

- (void)updateSelectionAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    self.selectionRing.layer.cornerRadius = [theme radius:BNRadiusPanel];
    if (!self.editingMode) {
        self.selectionRing.hidden = YES;
        self.selectionRing.layer.borderWidth = 0;
        self.selectionCheckIcon.hidden = YES;
        return;
    }
    if (self.itemSelected) {
        self.selectionRing.hidden = NO;
        self.selectionRing.layer.borderWidth = 2.0;
        self.selectionRing.layer.borderColor = [[theme color:BNColorRoleAccent] CGColor];
        self.selectionBadge.backgroundColor = [theme color:BNColorRoleAccent];
        self.selectionBadge.layer.borderWidth = 1.5;
        self.selectionBadge.layer.borderColor = [[theme color:BNColorRoleOnAccent] CGColor];
        self.selectionCheckIcon.hidden = NO;
    } else {
        self.selectionRing.hidden = YES;
        self.selectionRing.layer.borderWidth = 0;
        self.selectionBadge.backgroundColor = [theme color:BNColorRoleMediaScrim];
        self.selectionBadge.layer.borderWidth = 1.5;
        self.selectionBadge.layer.borderColor = [[[theme color:BNColorRoleOnMedia] colorWithAlphaComponent:0.85] CGColor];
        self.selectionCheckIcon.hidden = YES;
    }
}

- (void)applyTheme {
    [super applyTheme];
    [self applySelectionTheme];
}

- (void)applySelectionTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.selectionCheckIcon.image = [theme iconNamed:@"check" size:BNIconSizeSmall filled:NO];
    self.selectionCheckIcon.tintColor = [theme color:BNColorRoleOnAccent];
    [self updateSelectionAppearance];
}

@end
