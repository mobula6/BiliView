#import "BNVideoDetailViewController.h"
#import "BNTheme.h"
#import "BNComponents.h"
#import "BNImageLoader.h"
#import "BNBiliClient.h"
#import "BNPlayerView.h"
#import "BNAccountSession.h"
#import "BNLoginViewController.h"
#import "BNAccountButton.h"
#import "BNTrace.h"
#import "BNCommentsViewController.h"
#import "BNCommentDetailViewController.h"
#import "BNPanelNavigationController.h"
#import "BNVideoActionBar.h"
#import "BNSocial.h"
#import "BNInteractionSheet.h"
#import "BNFavoritesViewController.h"
#import "BNUserSpaceViewController.h"
#import "BNRootViewController.h"
#import "bili_core.h"
#import "BNAutomation.h"
#import "BNNavigationController.h"
#import "BNNetworkMonitor.h"
#if BN_AUTOMATION
#import "BNSearchViewController.h"
#endif

@interface BNFollowButton : UIButton
@end
@implementation BNFollowButton
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat dx = MIN(0.0, (CGRectGetWidth(self.bounds) - BNTouchTargetMin) * 0.5);
    CGFloat dy = MIN(0.0, (CGRectGetHeight(self.bounds) - BNTouchTargetMin) * 0.5);
    return CGRectContainsPoint(CGRectInset(self.bounds, dx, dy), point);
}
@end

@interface BNDescriptionToggle : UIButton
@end
@implementation BNDescriptionToggle
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -4, -6), point);
}
@end

@interface BNCollectionEpisodeCell : UICollectionViewCell
@property (nonatomic, strong) UILabel *indexLabel;
@property (nonatomic, strong) UIView *equalizerView;
@property (nonatomic, strong) NSArray<UIView *> *equalizerBars;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, assign) BOOL activeEpisode;
- (void)configureWithEpisode:(BNVideo *)episode index:(NSInteger)index active:(BOOL)active;
- (void)applyTheme;
@end

@implementation BNCollectionEpisodeCell

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.contentView.layer.masksToBounds = YES;

    _equalizerView = [UIView new];
    _equalizerView.translatesAutoresizingMaskIntoConstraints = NO;
    _equalizerView.hidden = YES;
    [self.contentView addSubview:_equalizerView];

    NSMutableArray<UIView *> *bars = [NSMutableArray array];
    CGFloat barHeights[3] = {7.0, 11.0, 5.0};
    for (NSInteger i = 0; i < 3; i++) {
        UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(i * 4.0, 11.0 - barHeights[i], 2.5, barHeights[i])];
        [_equalizerView addSubview:bar];
        [bars addObject:bar];
    }
    _equalizerBars = [bars copy];

    _indexLabel = [UILabel new];
    _indexLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:_indexLabel];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.numberOfLines = 1;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.contentView addSubview:_titleLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_equalizerView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:12],
        [_equalizerView.centerYAnchor constraintEqualToAnchor:_indexLabel.centerYAnchor],
        [_equalizerView.widthAnchor constraintEqualToConstant:11],
        [_equalizerView.heightAnchor constraintEqualToConstant:11],

        [_indexLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:8],
        [_indexLabel.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:12],
        [_indexLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-12],
        [_titleLabel.topAnchor constraintEqualToAnchor:_indexLabel.bottomAnchor constant:3],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:12],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-12],
    ]];
    [self applyTheme];
    return self;
}

- (void)configureWithEpisode:(BNVideo *)episode index:(NSInteger)index active:(BOOL)active {
    _activeEpisode = active;
    self.equalizerView.hidden = !active;
    self.indexLabel.text = active
        ? [NSString stringWithFormat:@"    P%ld · 播放中", (long)(index + 1)]
        : [NSString stringWithFormat:@"P%ld", (long)(index + 1)];
    self.titleLabel.text = episode.title.length ? episode.title : @"未命名分集";
    [self applyTheme];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.72 : 1.0;
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.contentView.layer.cornerRadius = [theme radius:BNRadiusControl];
    self.contentView.layer.borderWidth = 0.0;
    self.contentView.layer.borderColor = NULL;
    UIColor *accent = [theme color:BNColorRoleAccent];
    for (UIView *bar in self.equalizerBars) {
        bar.backgroundColor = accent;
    }
    if (self.activeEpisode) {
        self.contentView.backgroundColor = [theme color:BNColorRoleAccentSoft];
        self.indexLabel.textColor = [theme color:BNColorRoleAccentText];
        self.titleLabel.textColor = [theme color:BNColorRoleAccentText];
    } else {
        self.contentView.backgroundColor = [theme color:BNColorRoleControlFill];
        self.indexLabel.textColor = [theme color:BNColorRoleTextTertiary];
        self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    }
    self.indexLabel.font = [theme monospacedFont:BNTextRoleMicro];
    self.titleLabel.font = [theme font:BNTextRoleDetailMeta];
}

@end

@interface BNRelatedVideoRow : UIControl
@property (nonatomic, strong) BNVideo *video;
@property (nonatomic, strong) UIImageView *coverView;
@property (nonatomic, strong) BNBadgeLabel *durationLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIView *rcmdBadgeContainer;
@property (nonatomic, strong) UILabel *rcmdBadgeLabel;
@property (nonatomic, strong) UIImageView *upIconView;
@property (nonatomic, strong) UILabel *authorLabel;
@property (nonatomic, strong) UIImageView *playIconView;
@property (nonatomic, strong) UILabel *playCountLabel;
@property (nonatomic, strong) UIImageView *danmakuIconView;
@property (nonatomic, strong) UILabel *danmakuCountLabel;
@property (nonatomic, strong) UIButton *menuButton;
@property (nonatomic, strong) UIView *separatorView;
@property (nonatomic, assign) BOOL showSeparator;
@property (nonatomic, copy, nullable) void (^menuHandler)(BNVideo *video);
@property (nonatomic, strong, nullable) id coverToken;
- (instancetype)initWithVideo:(BNVideo *)video;
- (void)cancelCoverLoad;
- (void)applyTheme;
@end

@implementation BNRelatedVideoRow

- (instancetype)initWithVideo:(BNVideo *)video {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    _video = video;
    _showSeparator = YES;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.layer.masksToBounds = YES;

    _coverView = [UIImageView new];
    _coverView.translatesAutoresizingMaskIntoConstraints = NO;
    _coverView.contentMode = UIViewContentModeScaleAspectFill;
    _coverView.clipsToBounds = YES;
    [self addSubview:_coverView];

    _durationLabel = [BNBadgeLabel new];
    NSString *dur = BNFormatDuration(video.duration);
    _durationLabel.text = dur;
    _durationLabel.hidden = (dur.length == 0);
    [_coverView addSubview:_durationLabel];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.numberOfLines = 2;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:_titleLabel];

    _rcmdBadgeContainer = [UIView new];
    _rcmdBadgeContainer.translatesAutoresizingMaskIntoConstraints = NO;
    _rcmdBadgeContainer.userInteractionEnabled = NO;
    [_rcmdBadgeContainer setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_rcmdBadgeContainer setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self addSubview:_rcmdBadgeContainer];

    _rcmdBadgeLabel = [UILabel new];
    _rcmdBadgeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _rcmdBadgeLabel.numberOfLines = 1;
    _rcmdBadgeLabel.text = video.rcmdReason ?: @"";
    [_rcmdBadgeContainer addSubview:_rcmdBadgeLabel];

    _upIconView = [UIImageView new];
    _upIconView.translatesAutoresizingMaskIntoConstraints = NO;
    _upIconView.contentMode = UIViewContentModeScaleAspectFit;
    _upIconView.userInteractionEnabled = NO;
    [self addSubview:_upIconView];

    _authorLabel = [UILabel new];
    _authorLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _authorLabel.numberOfLines = 1;
    _authorLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _authorLabel.userInteractionEnabled = NO;
    _authorLabel.text = video.author.length ? video.author : @"UP主";
    [_authorLabel setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_authorLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self addSubview:_authorLabel];

    BOOL hasRcmd = (video.rcmdReason.length > 0);
    _rcmdBadgeContainer.hidden = !hasRcmd;
    _upIconView.hidden = hasRcmd;

    _playIconView = [UIImageView new];
    _playIconView.translatesAutoresizingMaskIntoConstraints = NO;
    _playIconView.contentMode = UIViewContentModeScaleAspectFit;
    [self addSubview:_playIconView];

    _playCountLabel = [UILabel new];
    _playCountLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _playCountLabel.text = BNFormatCount(MAX(0, video.playCount));
    [self addSubview:_playCountLabel];

    _danmakuIconView = [UIImageView new];
    _danmakuIconView.translatesAutoresizingMaskIntoConstraints = NO;
    _danmakuIconView.contentMode = UIViewContentModeScaleAspectFit;
    [self addSubview:_danmakuIconView];

    _danmakuCountLabel = [UILabel new];
    _danmakuCountLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _danmakuCountLabel.text = BNFormatCount(MAX(0, video.danmakuCount));
    [self addSubview:_danmakuCountLabel];

    _menuButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _menuButton.translatesAutoresizingMaskIntoConstraints = NO;
    _menuButton.accessibilityLabel = @"更多操作";
    [_menuButton addTarget:self action:@selector(menuTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_menuButton];

    _separatorView = [UIView new];
    _separatorView.translatesAutoresizingMaskIntoConstraints = NO;
    _separatorView.userInteractionEnabled = NO;
    [self addSubview:_separatorView];

    [NSLayoutConstraint activateConstraints:@[
        [_coverView.topAnchor constraintEqualToAnchor:self.topAnchor constant:12],
        [_coverView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-12],
        [_coverView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_coverView.widthAnchor constraintEqualToConstant:160],
        [_coverView.heightAnchor constraintEqualToConstant:90],

        [_durationLabel.trailingAnchor constraintEqualToAnchor:_coverView.trailingAnchor constant:-4],
        [_durationLabel.bottomAnchor constraintEqualToAnchor:_coverView.bottomAnchor constant:-4],
        [_durationLabel.widthAnchor constraintGreaterThanOrEqualToConstant:36],
        [_durationLabel.heightAnchor constraintEqualToConstant:16],

        [_titleLabel.topAnchor constraintEqualToAnchor:_coverView.topAnchor],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:_coverView.trailingAnchor constant:12],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],

        [_rcmdBadgeContainer.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:6],
        [_rcmdBadgeContainer.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_rcmdBadgeContainer.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-8],
        [_rcmdBadgeLabel.topAnchor constraintEqualToAnchor:_rcmdBadgeContainer.topAnchor constant:2],
        [_rcmdBadgeLabel.bottomAnchor constraintEqualToAnchor:_rcmdBadgeContainer.bottomAnchor constant:-2],
        [_rcmdBadgeLabel.leadingAnchor constraintEqualToAnchor:_rcmdBadgeContainer.leadingAnchor constant:6],
        [_rcmdBadgeLabel.trailingAnchor constraintEqualToAnchor:_rcmdBadgeContainer.trailingAnchor constant:-6],

        [_upIconView.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:7],
        [_upIconView.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_upIconView.widthAnchor constraintEqualToConstant:14],
        [_upIconView.heightAnchor constraintEqualToConstant:14],
        hasRcmd
            ? [_authorLabel.leadingAnchor constraintEqualToAnchor:_rcmdBadgeContainer.trailingAnchor constant:6]
            : [_authorLabel.leadingAnchor constraintEqualToAnchor:_upIconView.trailingAnchor constant:4],
        [_authorLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-8],
        hasRcmd
            ? [_authorLabel.centerYAnchor constraintEqualToAnchor:_rcmdBadgeContainer.centerYAnchor]
            : [_authorLabel.centerYAnchor constraintEqualToAnchor:_upIconView.centerYAnchor],

        [_playIconView.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_playIconView.bottomAnchor constraintEqualToAnchor:_coverView.bottomAnchor constant:-1],
        [_playIconView.widthAnchor constraintEqualToConstant:14],
        [_playIconView.heightAnchor constraintEqualToConstant:14],

        [_playCountLabel.leadingAnchor constraintEqualToAnchor:_playIconView.trailingAnchor constant:4],
        [_playCountLabel.centerYAnchor constraintEqualToAnchor:_playIconView.centerYAnchor],

        [_danmakuIconView.leadingAnchor constraintEqualToAnchor:_playCountLabel.trailingAnchor constant:12],
        [_danmakuIconView.centerYAnchor constraintEqualToAnchor:_playIconView.centerYAnchor],
        [_danmakuIconView.widthAnchor constraintEqualToConstant:14],
        [_danmakuIconView.heightAnchor constraintEqualToConstant:14],

        [_danmakuCountLabel.leadingAnchor constraintEqualToAnchor:_danmakuIconView.trailingAnchor constant:4],
        [_danmakuCountLabel.centerYAnchor constraintEqualToAnchor:_playIconView.centerYAnchor],
        [_danmakuCountLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_menuButton.leadingAnchor constant:-4],

        [_menuButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:8],
        [_menuButton.centerYAnchor constraintEqualToAnchor:_playIconView.centerYAnchor],
        [_menuButton.widthAnchor constraintEqualToConstant:44],
        [_menuButton.heightAnchor constraintEqualToConstant:44],

        [_separatorView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_separatorView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_separatorView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_separatorView.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],
    ]];

    if (video.cover.length) {
        __weak typeof(self) weakSelf = self;
        _coverToken = [[BNImageLoader sharedLoader] loadImageAtURL:video.cover targetWidth:320 completion:^(UIImage *image) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self.coverToken = nil;
            if (image) self.coverView.image = image;
        }];
    }
    [self applyTheme];
    return self;
}

- (void)menuTapped:(id)sender {
    (void)sender;
    if (self.menuHandler) self.menuHandler(self.video);
}

- (void)setShowSeparator:(BOOL)showSeparator {
    _showSeparator = showSeparator;
    self.separatorView.hidden = !showSeparator;
}

- (void)dealloc {
    [self cancelCoverLoad];
}

- (void)cancelCoverLoad {
    if (_coverToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:_coverToken];
        _coverToken = nil;
    }
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    if ([BNTheme sharedTheme].reduceMotion) {
        self.alpha = highlighted ? 0.65 : 1.0;
        return;
    }
    [UIView animateWithDuration:BNMotionPress
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.alpha = highlighted ? 0.65 : 1.0;
    } completion:nil];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat zeroRadius = 0.0;
    self.backgroundColor = UIColor.clearColor;
    self.layer.cornerRadius = zeroRadius;
    self.layer.borderWidth = 0.0;
    self.layer.borderColor = NULL;
    self.coverView.backgroundColor = [theme color:BNColorRoleControlFill];
    self.coverView.layer.cornerRadius = [theme radius:BNRadiusControl];
    [self.durationLabel applyTheme];
    NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
    p.lineSpacing = [theme lineSpacing:BNTextRoleRelatedTitle];
    p.lineBreakMode = NSLineBreakByTruncatingTail;
    self.titleLabel.attributedText = [[NSAttributedString alloc] initWithString:(self.video.title.length ? self.video.title : @"未命名视频") attributes:@{
        NSFontAttributeName: [theme font:BNTextRoleRelatedTitle],
        NSForegroundColorAttributeName: [theme color:BNColorRoleTextPrimary],
        NSParagraphStyleAttributeName: p,
    }];
    self.rcmdBadgeContainer.backgroundColor = [theme color:BNColorRoleRcmdBadgeBg];
    self.rcmdBadgeContainer.layer.cornerRadius = [theme radius:BNRadiusChip];
    self.rcmdBadgeLabel.font = [theme font:BNTextRoleBadge];
    self.rcmdBadgeLabel.textColor = [theme color:BNColorRoleRcmdBadgeText];
    self.upIconView.image = [theme iconNamed:@"bili-up" size:14 filled:NO];
    self.upIconView.tintColor = [theme color:BNColorRoleTextTertiary];
    self.authorLabel.font = [theme font:BNTextRoleCommentTime];
    self.authorLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.playIconView.image = [theme iconNamed:@"bili-play" size:14 filled:NO];
    self.playIconView.tintColor = [theme color:BNColorRoleTextTertiary];
    self.playCountLabel.font = [theme monospacedFont:BNTextRoleCommentTime];
    self.playCountLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.danmakuIconView.image = [theme iconNamed:@"bili-danmaku" size:14 filled:NO];
    self.danmakuIconView.tintColor = [theme color:BNColorRoleTextTertiary];
    self.danmakuCountLabel.font = [theme monospacedFont:BNTextRoleCommentTime];
    self.danmakuCountLabel.textColor = [theme color:BNColorRoleTextTertiary];
    [self.menuButton setImage:[theme iconNamed:@"dots-vertical" size:18 filled:NO] forState:UIControlStateNormal];
    self.menuButton.tintColor = [theme color:BNColorRoleTextTertiary];
    self.separatorView.backgroundColor = [theme color:BNColorRoleSeparator];
}

@end

/// 36x36 frosted dark floating pill inside a 44x44 touch target over the video top-left corner.
@interface BNFloatingBackButton : UIButton
@property (nonatomic, strong) UIView *pillView;
@property (nonatomic, strong) UIImageView *iconView;
- (void)applyTheme;
@end

@implementation BNFloatingBackButton

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.adjustsImageWhenHighlighted = NO;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = @"返回";

    _pillView = [UIView new];
    _pillView.translatesAutoresizingMaskIntoConstraints = NO;
    _pillView.userInteractionEnabled = NO;
    _pillView.clipsToBounds = YES;
    [self addSubview:_pillView];

    _iconView = [UIImageView new];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    _iconView.userInteractionEnabled = NO;
    [_pillView addSubview:_iconView];

    [NSLayoutConstraint activateConstraints:@[
        [_pillView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_pillView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_pillView.widthAnchor constraintEqualToConstant:36],
        [_pillView.heightAnchor constraintEqualToConstant:36],
        [_iconView.centerXAnchor constraintEqualToAnchor:_pillView.centerXAnchor],
        [_iconView.centerYAnchor constraintEqualToAnchor:_pillView.centerYAnchor],
        [_iconView.widthAnchor constraintEqualToConstant:20],
        [_iconView.heightAnchor constraintEqualToConstant:20],
    ]];
    [self addTarget:self action:@selector(touchDown) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [self addTarget:self action:@selector(touchUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    [self applyTheme];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.pillView.layer.cornerRadius = CGRectGetHeight(self.pillView.bounds) / 2.0;
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.pillView.backgroundColor = [theme color:BNColorRoleMediaScrim];
    self.pillView.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    self.pillView.layer.borderColor = [[theme color:BNColorRoleOnMedia] colorWithAlphaComponent:0.24].CGColor;
    self.iconView.image = [theme iconNamed:@"chevron-left" size:22 filled:NO];
    self.iconView.tintColor = [theme color:BNColorRoleOnMedia];
}

- (void)touchDown {
    if ([BNTheme sharedTheme].reduceMotion) {
        self.pillView.alpha = 0.75;
        return;
    }
    [UIView animateWithDuration:BNMotionPress delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut animations:^{
        self.pillView.transform = CGAffineTransformMakeScale(0.92, 0.92);
        self.pillView.alpha = 0.75;
    } completion:nil];
}

- (void)touchUp {
    [UIView animateWithDuration:BNMotionRelease delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut animations:^{
        self.pillView.transform = CGAffineTransformIdentity;
        self.pillView.alpha = 1.0;
    } completion:nil];
}

@end

@interface BNVideoDetailViewController () <UIGestureRecognizerDelegate, UICollectionViewDataSource, UICollectionViewDelegate>
@property (nonatomic, strong) BNVideo *video;
@property (nonatomic, strong) BNPlayerView *playerView;
@property (nonatomic, strong) UIView *playerPlaceholder;
@property (nonatomic, strong) UIView *contentView;
@property (nonatomic, strong) UIScrollView *infoScrollView;
@property (nonatomic, strong) UIView *infoContentView;
@property (nonatomic, strong) UIView *infoBodyView;
@property (nonatomic, strong) UIView *fullscreenBackdrop;
@property (nonatomic, strong) BNFloatingBackButton *backButton;
@property (nonatomic, assign) BOOL playerControlsVisible;

@property (nonatomic, strong) UIView *compactTabBar;
@property (nonatomic, strong) UIButton *infoTabButton;
@property (nonatomic, strong) UIButton *commentsTabButton;
@property (nonatomic, strong) UIView *compactTabIndicator;
@property (nonatomic, strong) UIView *compactTabSeparator;
@property (nonatomic, strong) NSLayoutConstraint *tabIndicatorInfoCenterConstraint;
@property (nonatomic, strong) NSLayoutConstraint *tabIndicatorCommentsCenterConstraint;
@property (nonatomic, assign) NSInteger selectedCompactTab;
@property (nonatomic, assign) long long commentsTotal;

@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *wideLandscapeConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *wideCommentsConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *compactVerticalConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *compactCommentsConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *fullscreenDrawerConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *fullscreenScrimSelfConstraints;
@property (nonatomic, copy, nullable) NSArray<NSLayoutConstraint *> *inlineHostDrawerConstraints;
@property (nonatomic, copy, nullable) NSArray<NSLayoutConstraint *> *inlineHostDrawerScrimConstraints;
@property (nonatomic, copy, nullable) NSArray<NSLayoutConstraint *> *inlineHostComposerScrimConstraints;
@property (nonatomic, strong, nullable) NSLayoutConstraint *inlineHostDrawerTopConstraint;
@property (nonatomic, strong, nullable) NSLayoutConstraint *inlineHostDrawerWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *fullscreenDrawerTopConstraint;
@property (nonatomic, strong) NSLayoutConstraint *fullscreenDrawerWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *drawerHeaderHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *infoBodyLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *infoBodyTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *avatarWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *avatarHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *authorLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *authorToLaterConstraint;
@property (nonatomic, strong) NSLayoutConstraint *laterWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *laterToFollowConstraint;
@property (nonatomic, strong) NSLayoutConstraint *followWidthConstraint;
@property (nonatomic, assign) BOOL compactVerticalLayout;
@property (nonatomic, assign) BOOL narrowAuthorLayout;
@property (nonatomic, assign) BOOL hasInitializedAdaptiveLayout;
@property (nonatomic, assign) CGFloat lastAdaptiveWidth;
@property (nonatomic, assign) CGFloat lastAdaptiveHeight;

@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *metaLabel;
@property (nonatomic, copy, nullable) NSString *onlineWatchersText;
@property (nonatomic, strong, nullable) dispatch_source_t onlineWatchersTimer;
@property (nonatomic, strong) UIView *dividerView;
@property (nonatomic, strong) UIView *authorRow;
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *avatarInitialLabel;
@property (nonatomic, strong) UILabel *authorLabel;
@property (nonatomic, strong) UILabel *fansLabel;
@property (nonatomic, strong) BNFollowButton *followButton;
@property (nonatomic, strong) BNFollowButton *laterButton;
@property (nonatomic, strong) UIButton *authorTapButton;
@property (nonatomic, assign) BOOL laterAdded;
@property (nonatomic, assign) BOOL laterPending;
@property (nonatomic, assign) BOOL laterStateReset;
@property (nonatomic, strong) BNVideoActionBar *actionBar;
@property (nonatomic, strong) UIView *descriptionAccentBar;
@property (nonatomic, strong) UILabel *descriptionHeader;
@property (nonatomic, strong) UITextView *descriptionTextView;
@property (nonatomic, strong) BNDescriptionToggle *descriptionToggle;
@property (nonatomic, strong) NSLayoutConstraint *descriptionHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *descriptionToggleTopConstraint;
@property (nonatomic, strong) NSLayoutConstraint *descriptionToggleHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *extraTopConstraint;
@property (nonatomic, assign) BOOL descriptionExpanded;
@property (nonatomic, assign) BOOL descriptionTruncated;
@property (nonatomic, assign) BOOL descriptionNeedsMeasurement;
@property (nonatomic, assign) CGFloat descriptionMeasuredWidth;
@property (nonatomic, copy) NSString *descriptionFullText;

@property (nonatomic, strong) UIStackView *extraStackView;
@property (nonatomic, strong) UIScrollView *tagsScrollView;
@property (nonatomic, strong) UIStackView *tagsStackView;
@property (nonatomic, strong) UIView *collectionSection;
@property (nonatomic, strong) UIView *collectionAccentBar;
@property (nonatomic, strong) UILabel *collectionHeaderLabel;
@property (nonatomic, strong) UILabel *collectionCountLabel;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, copy) NSArray<BNVideo *> *collectionEpisodes;
@property (nonatomic, assign) NSInteger activeCollectionIndex;
@property (nonatomic, strong) UIView *relatedSection;
@property (nonatomic, strong) UIView *relatedDivider;
@property (nonatomic, strong) UIView *relatedAccentBar;
@property (nonatomic, strong) UILabel *relatedHeaderLabel;
@property (nonatomic, strong) UIStackView *relatedStackView;
@property (nonatomic, copy) NSArray<BNVideoTag *> *videoTags;
@property (nonatomic, copy) NSArray<BNVideo *> *relatedVideos;

@property (nonatomic, strong) UIView *commentsCard;
@property (nonatomic, strong) BNPanelNavigationController *panelNav;
@property (nonatomic, strong) BNCommentsViewController *commentsController;
@property (nonatomic, strong) UIView *commentsDivider;
@property (nonatomic, strong) UIControl *fullscreenDrawerScrim;
@property (nonatomic, strong) UIView *fullscreenDrawerHeader;
@property (nonatomic, strong) UILabel *drawerTitleLabel;
@property (nonatomic, strong) UIButton *drawerCloseButton;
@property (nonatomic, strong) UIView *drawerSeparator;
@property (nonatomic, assign) BOOL fullscreenCommentsOpen;
@property (nonatomic, assign) BOOL draggingFullscreenCommentsDrawer;
@property (nonatomic, assign) BOOL autoFullscreenCommentsRan;
@property (nonatomic, assign) BOOL qaInlineSearchRan;

@property (nonatomic, assign) NSInteger videoGeneration;
@property (nonatomic, assign) long long parallelPlaybackCid;
@property (nonatomic, assign) BOOL parallelPlaybackFailed;
@property (nonatomic, assign) BOOL didStartLoading;
@property (nonatomic, assign) BOOL loadingDetail;
@property (nonatomic, assign) BOOL loadingPlayback;
@property (nonatomic, assign) BOOL detailLoaded;
@property (nonatomic, assign) BOOL isFullscreen;
@property (nonatomic, assign) BOOL transitioningFullscreen;
@property (nonatomic, assign) BOOL interactiveFullscreen;
@property (nonatomic, assign) BOOL interactiveTargetFullscreen;
@property (nonatomic, assign) CGRect interactiveStartFrame;
@property (nonatomic, assign) CGRect interactiveEndFrame;
@property (nonatomic, assign) CGRect interactivePlaceholderFrame;
@property (nonatomic, assign) CGAffineTransform interactiveFullscreenTransform;
@property (nonatomic, assign) BOOL deferHeavyWorkDuringPush;
@property (nonatomic, assign) BOOL externalPushDeferralActive;
@property (nonatomic, assign) BOOL initialAccessoriesPrepared;
@property (nonatomic, strong, nullable) BNVideo *pendingDeferredDetailVideo;
@property (nonatomic, strong, nullable) NSError *pendingDeferredDetailError;
@property (nonatomic, assign) BOOL hasPendingDeferredDetailError;
@property (nonatomic, assign) NSInteger pendingDeferredDetailGeneration;
@property (nonatomic, copy, nullable) NSString *pendingDeferredPlayURLBody;
@property (nonatomic, strong, nullable) NSError *pendingDeferredPlayURLError;
@property (nonatomic, assign) BOOL hasPendingDeferredPlayURL;
@property (nonatomic, assign) NSInteger pendingDeferredPlayURLGeneration;
@property (nonatomic, assign) BOOL playerTornDown;
@property (nonatomic, assign) NSInteger avatarGeneration;
@property (nonatomic, assign) BOOL reportedExpired;
@property (nonatomic, assign) BOOL commentsConfigured;
@property (nonatomic, assign) BOOL openingReplies;
@property (nonatomic, strong) BNVideoSocial *social;
@property (nonatomic, strong, nullable) BNInteractionSheet *activeSheet;
@property (nonatomic, assign) BOOL socialLoading;
@property (nonatomic, assign) BOOL openingLogin;
@property (nonatomic, assign) BOOL socialAutotestRan;
@property (nonatomic, strong) UIPinchGestureRecognizer *pinchGesture;
@property (nonatomic, strong, nullable) UIPinchGestureRecognizer *inlineFullscreenPinchGesture;
@property (nonatomic, strong) UIPanGestureRecognizer *compactSwipeGesture;
@property (nonatomic, strong) UIPanGestureRecognizer *fullscreenCommentsDismissPan;
@property (nonatomic, strong) UIPanGestureRecognizer *inlineSearchExternalDismissPan;
@property (nonatomic, assign) BOOL compactSwiping;
@property (nonatomic, assign) NSInteger compactSwipeTargetTab;
@property (nonatomic, assign) NSInteger compactTabAnimationGeneration;
@property (nonatomic, strong) UIControl *composerDimScrim;
@property (nonatomic, assign) BOOL composerModalActive;
@property (nonatomic, strong) NSLayoutConstraint *wideContentTopConstraint;
@property (nonatomic, strong) NSLayoutConstraint *wideCommentsTopConstraint;
@property (nonatomic, strong) NSLayoutConstraint *wideCommentsBottomConstraint;
@property (nonatomic, strong) NSLayoutConstraint *compactContentTopConstraint;
@property (nonatomic, assign) UIEdgeInsets lastSafeInsets;
@property (nonatomic, assign) BOOL detailPinchActive;
@property (nonatomic, assign) BOOL detailPinchTargetFullscreen;
@property (nonatomic, assign) CGFloat detailPinchProgress;
@property (nonatomic, assign) BOOL autoPinchRan;
@property (nonatomic, assign) BOOL autoTriplePreviewRan;
@property (nonatomic, assign) BOOL autoOpenSheetRan;
@property (nonatomic, weak, nullable) BNUserSpaceViewController *expandedInlineSpace;
@property (nonatomic, strong, nullable) UIView *inlineSpaceDimView;
@property (nonatomic, strong, nullable) UIView *inlineSpaceHostView;
@property (nonatomic, strong, nullable) UIView *inlineSpaceClipView;
@property (nonatomic, strong, nullable) BNLeftEdgePanGestureRecognizer *inlineSpaceCollapsePan;
@property (nonatomic, copy, nullable) NSArray<NSLayoutConstraint *> *inlineSpaceHostPinnedConstraints;
@property (nonatomic, assign) BOOL animatingInlineSpaceTransition;
@property (nonatomic, assign) BOOL draggingInlineSpaceCollapse;
@property (nonatomic, assign) NSInteger inlineSpaceTransitionGeneration;
@property (nonatomic, assign) BOOL didAutoPauseForInlineSpaceExpand;
@property (nonatomic, assign) CGRect inlineSpaceCollapseTargetFrame;
@property (nonatomic, assign) CGFloat inlineSpaceCollapseTargetRadius;
#if BN_AUTOMATION
@property (nonatomic, assign) BOOL qaInlineSpaceRan;
#endif
@end

static NSString * const BNDislikedBvidsDefaultsKey = @"BNDislikedBvidsV1";
static const NSUInteger BNDislikedBvidsMaxCount = 200;

@interface BNVideoDetailViewController ()
@property (nonatomic, strong) UIView *commentsCardShadowView;
@property (nonatomic, strong) NSLayoutConstraint *wideCommentsWidthConstraint;
@property (nonatomic, strong) UIStackView *authorInfoStackView;
@property (nonatomic, strong) UIView *titleRowView;
@property (nonatomic, strong) UIButton *titleChevronButton;
@property (nonatomic, strong) UIView *metaIconsRow;
@property (nonatomic, strong) UIImageView *metaPlayIconView;
@property (nonatomic, strong) UILabel *metaPlayCountLabel;
@property (nonatomic, strong) UIImageView *metaDanmakuIconView;
@property (nonatomic, strong) UILabel *metaDanmakuCountLabel;
@property (nonatomic, strong) UILabel *metaDateLabel;
@property (nonatomic, strong) UIView *metaWatchingGroup;
@property (nonatomic, strong) UIImageView *metaWatchingIconView;
@property (nonatomic, strong) UILabel *metaWatchingLabel;
@property (nonatomic, strong) UIView *introExpandContainer;
@property (nonatomic, strong) UIButton *bvidCopyChipButton;
@property (nonatomic, strong) UILabel *copyrightNoticeLabel;
@property (nonatomic, strong) UIView *tagsFlowContainer;
@property (nonatomic, strong) NSLayoutConstraint *tagsFlowHeightConstraint;
@property (nonatomic, assign) CGFloat tagsFlowMeasuredWidth;
@property (nonatomic, assign) BOOL infoExpanded;
@property (nonatomic, strong, nullable) NSLayoutConstraint *introHeightZeroConstraint;
@property (nonatomic, strong, nullable) NSLayoutConstraint *introTopConstraint;
@property (nonatomic, strong, nullable) NSLayoutConstraint *introDescriptionHeightConstraint;
@property (nonatomic, strong, nullable) UIControl *collectionHeaderBar;
@property (nonatomic, strong, nullable) UILabel *collectionHeaderBarLabel;
@property (nonatomic, strong, nullable) UILabel *collectionHeaderCountLabel;
@property (nonatomic, strong, nullable) UIImageView *collectionIconView;
@property (nonatomic, strong, nullable) UIImageView *collectionChevronView;
@property (nonatomic, strong, nullable) CAGradientLayer *collectionFadeMask;
@property (nonatomic, strong, nullable) NSLayoutConstraint *collectionStripHeightConstraint;
@property (nonatomic, strong, nullable) NSLayoutConstraint *collectionStripTopConstraint;
@property (nonatomic, assign) BOOL collectionExpanded;
@end

@implementation BNVideoDetailViewController

- (instancetype)initWithVideo:(BNVideo *)video {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    _video = video;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];
    if (self.inlineMode) {
        self.view.clipsToBounds = YES;
    }

    _contentView = [UIView new];
    _contentView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_contentView];

    _playerPlaceholder = [UIView new];
    _playerPlaceholder.translatesAutoresizingMaskIntoConstraints = NO;
    _playerPlaceholder.backgroundColor = UIColor.clearColor;
    [_contentView addSubview:_playerPlaceholder];

    _compactTabBar = [UIView new];
    _compactTabBar.translatesAutoresizingMaskIntoConstraints = NO;
    _compactTabBar.hidden = YES;
    [_contentView addSubview:_compactTabBar];

    _infoTabButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _infoTabButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_infoTabButton setTitle:@"简介" forState:UIControlStateNormal];
    _infoTabButton.tag = 0;
    [_infoTabButton addTarget:self action:@selector(compactTabTapped:) forControlEvents:UIControlEventTouchUpInside];
    [_compactTabBar addSubview:_infoTabButton];

    _commentsTabButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _commentsTabButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_commentsTabButton setTitle:@"评论" forState:UIControlStateNormal];
    _commentsTabButton.tag = 1;
    [_commentsTabButton addTarget:self action:@selector(compactTabTapped:) forControlEvents:UIControlEventTouchUpInside];
    [_compactTabBar addSubview:_commentsTabButton];

    _compactTabSeparator = [UIView new];
    _compactTabSeparator.translatesAutoresizingMaskIntoConstraints = NO;
    [_compactTabBar addSubview:_compactTabSeparator];

    _compactTabIndicator = [UIView new];
    _compactTabIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    [_compactTabBar addSubview:_compactTabIndicator];

    _infoScrollView = [UIScrollView new];
    _infoScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _infoScrollView.alwaysBounceVertical = YES;
    _infoScrollView.showsVerticalScrollIndicator = NO;
    BNInstallHorizontalSwipeGuard(_infoScrollView);
    [_contentView addSubview:_infoScrollView];

    _infoContentView = [UIView new];
    _infoContentView.translatesAutoresizingMaskIntoConstraints = NO;
    [_infoScrollView addSubview:_infoContentView];

    _infoBodyView = [UIView new];
    _infoBodyView.translatesAutoresizingMaskIntoConstraints = NO;
    [_infoContentView addSubview:_infoBodyView];

    _authorRow = [UIView new];
    _authorRow.translatesAutoresizingMaskIntoConstraints = NO;
    [_infoBodyView addSubview:_authorRow];

    _avatarView = [UIImageView new];
    _avatarView.translatesAutoresizingMaskIntoConstraints = NO;
    _avatarView.contentMode = UIViewContentModeScaleAspectFill;
    _avatarView.clipsToBounds = YES;
    [_authorRow addSubview:_avatarView];

    _avatarInitialLabel = [UILabel new];
    _avatarInitialLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _avatarInitialLabel.textAlignment = NSTextAlignmentCenter;
    [_authorRow addSubview:_avatarInitialLabel];

    _authorInfoStackView = [UIStackView new];
    _authorInfoStackView.translatesAutoresizingMaskIntoConstraints = NO;
    _authorInfoStackView.axis = UILayoutConstraintAxisVertical;
    _authorInfoStackView.alignment = UIStackViewAlignmentFill;
    _authorInfoStackView.spacing = 2;
    [_authorInfoStackView setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_authorInfoStackView setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_authorRow addSubview:_authorInfoStackView];

    _authorLabel = [UILabel new];
    _authorLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _authorLabel.numberOfLines = 1;
    _authorLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_authorInfoStackView addArrangedSubview:_authorLabel];

    _fansLabel = [UILabel new];
    _fansLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _fansLabel.hidden = YES;
    [_authorInfoStackView addArrangedSubview:_fansLabel];

    _authorTapButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _authorTapButton.translatesAutoresizingMaskIntoConstraints = NO;
    _authorTapButton.backgroundColor = UIColor.clearColor;
    _authorTapButton.accessibilityLabel = @"打开 UP 主个人空间";
    [_authorTapButton addTarget:self action:@selector(openAuthorSpace) forControlEvents:UIControlEventTouchUpInside];
    [_authorRow addSubview:_authorTapButton];

    _followButton = [BNFollowButton buttonWithType:UIButtonTypeSystem];
    _followButton.translatesAutoresizingMaskIntoConstraints = NO;
    _followButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    _followButton.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 14);
    [_followButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_followButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_followButton addTarget:self action:@selector(followTapped) forControlEvents:UIControlEventTouchUpInside];
    [_authorRow addSubview:_followButton];

    _laterButton = [BNFollowButton buttonWithType:UIButtonTypeSystem];
    _laterButton.translatesAutoresizingMaskIntoConstraints = NO;
    _laterButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    _laterButton.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    _laterButton.imageEdgeInsets = UIEdgeInsetsMake(0, -3, 0, 3);
    _laterButton.titleEdgeInsets = UIEdgeInsetsMake(0, 3, 0, -3);
    [_laterButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_laterButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_laterButton addTarget:self action:@selector(laterTapped) forControlEvents:UIControlEventTouchUpInside];
    [_authorRow addSubview:_laterButton];

    _titleRowView = [UIView new];
    _titleRowView.translatesAutoresizingMaskIntoConstraints = NO;
    UITapGestureRecognizer *titleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleInfoExpanded)];
    [_titleRowView addGestureRecognizer:titleTap];
    [_infoBodyView addSubview:_titleRowView];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.numberOfLines = 2;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_titleRowView addSubview:_titleLabel];

    _titleChevronButton = [BNDescriptionToggle buttonWithType:UIButtonTypeCustom];
    _titleChevronButton.translatesAutoresizingMaskIntoConstraints = NO;
    _titleChevronButton.accessibilityLabel = @"展开视频简介与标签";
    [_titleChevronButton addTarget:self action:@selector(toggleInfoExpanded) forControlEvents:UIControlEventTouchUpInside];
    [_titleRowView addSubview:_titleChevronButton];

    _metaIconsRow = [UIView new];
    _metaIconsRow.translatesAutoresizingMaskIntoConstraints = NO;
    [_infoBodyView addSubview:_metaIconsRow];

    _metaPlayIconView = [UIImageView new];
    _metaPlayIconView.translatesAutoresizingMaskIntoConstraints = NO;
    _metaPlayIconView.contentMode = UIViewContentModeScaleAspectFit;
    [_metaIconsRow addSubview:_metaPlayIconView];

    _metaPlayCountLabel = [UILabel new];
    _metaPlayCountLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_metaIconsRow addSubview:_metaPlayCountLabel];

    _metaDanmakuIconView = [UIImageView new];
    _metaDanmakuIconView.translatesAutoresizingMaskIntoConstraints = NO;
    _metaDanmakuIconView.contentMode = UIViewContentModeScaleAspectFit;
    [_metaIconsRow addSubview:_metaDanmakuIconView];

    _metaDanmakuCountLabel = [UILabel new];
    _metaDanmakuCountLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_metaIconsRow addSubview:_metaDanmakuCountLabel];

    _metaDateLabel = [UILabel new];
    _metaDateLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_metaIconsRow addSubview:_metaDateLabel];

    _metaWatchingGroup = [UIView new];
    _metaWatchingGroup.translatesAutoresizingMaskIntoConstraints = NO;
    _metaWatchingGroup.hidden = YES;
    [_metaIconsRow addSubview:_metaWatchingGroup];

    _metaWatchingIconView = [UIImageView new];
    _metaWatchingIconView.translatesAutoresizingMaskIntoConstraints = NO;
    _metaWatchingIconView.contentMode = UIViewContentModeScaleAspectFit;
    [_metaWatchingGroup addSubview:_metaWatchingIconView];

    _metaWatchingLabel = [UILabel new];
    _metaWatchingLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_metaWatchingGroup addSubview:_metaWatchingLabel];

    _metaLabel = [UILabel new];
    _metaLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _metaLabel.hidden = YES;

    _dividerView = [UIView new];
    _dividerView.translatesAutoresizingMaskIntoConstraints = NO;
    _dividerView.hidden = YES;

    _introExpandContainer = [UIView new];
    _introExpandContainer.translatesAutoresizingMaskIntoConstraints = NO;
    _introExpandContainer.clipsToBounds = YES;
    _introExpandContainer.hidden = YES;
    [_infoBodyView addSubview:_introExpandContainer];

    _descriptionAccentBar = [UIView new];
    _descriptionAccentBar.translatesAutoresizingMaskIntoConstraints = NO;
    _descriptionAccentBar.hidden = YES;

    _descriptionHeader = [UILabel new];
    _descriptionHeader.translatesAutoresizingMaskIntoConstraints = NO;
    _descriptionHeader.hidden = YES;

    _descriptionTextView = [UITextView new];
    _descriptionTextView.translatesAutoresizingMaskIntoConstraints = NO;
    _descriptionTextView.editable = NO;
    _descriptionTextView.selectable = YES;
    _descriptionTextView.scrollEnabled = NO;
    _descriptionTextView.backgroundColor = UIColor.clearColor;
    _descriptionTextView.textContainerInset = UIEdgeInsetsZero;
    _descriptionTextView.textContainer.lineFragmentPadding = 0;
    _descriptionTextView.textContainer.maximumNumberOfLines = 0;
    _descriptionTextView.textContainer.lineBreakMode = NSLineBreakByWordWrapping;
    _descriptionTextView.contentInset = UIEdgeInsetsZero;
    _descriptionTextView.dataDetectorTypes = UIDataDetectorTypeLink;
    [_introExpandContainer addSubview:_descriptionTextView];

    _bvidCopyChipButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _bvidCopyChipButton.translatesAutoresizingMaskIntoConstraints = NO;
    _bvidCopyChipButton.contentEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 8);
    _bvidCopyChipButton.accessibilityLabel = @"复制 BV 号";
    [_bvidCopyChipButton addTarget:self action:@selector(copyBvidTapped) forControlEvents:UIControlEventTouchUpInside];
    [_introExpandContainer addSubview:_bvidCopyChipButton];

    _copyrightNoticeLabel = [UILabel new];
    _copyrightNoticeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _copyrightNoticeLabel.numberOfLines = 1;
    _copyrightNoticeLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_introExpandContainer addSubview:_copyrightNoticeLabel];

    _tagsFlowContainer = [UIView new];
    _tagsFlowContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [_introExpandContainer addSubview:_tagsFlowContainer];

    _descriptionToggle = [BNDescriptionToggle buttonWithType:UIButtonTypeSystem];
    _descriptionToggle.translatesAutoresizingMaskIntoConstraints = NO;
    _descriptionToggle.hidden = YES;

    _actionBar = [[BNVideoActionBar alloc] initWithFrame:CGRectZero];
    _actionBar.translatesAutoresizingMaskIntoConstraints = NO;
    [_infoBodyView addSubview:_actionBar];
    __weak typeof(self) weakActionSelf = self;
    _actionBar.actionHandler = ^(BNSocialAction action) {
        [weakActionSelf handleSocialAction:action];
    };
    _actionBar.tripleActionHandler = ^{
        [weakActionSelf tripleTapped];
    };

    [self buildExtraSections];

    _fullscreenBackdrop = [UIView new];
    _fullscreenBackdrop.backgroundColor = UIColor.blackColor;
    _fullscreenBackdrop.alpha = 0;
    _fullscreenBackdrop.hidden = YES;
    [self.view addSubview:_fullscreenBackdrop];

    _playerView = [[BNPlayerView alloc] initWithFrame:CGRectZero];
    _playerView.autoresizingMask = UIViewAutoresizingNone;
    _playerView.clipsToBounds = YES;
    [self.view addSubview:_playerView];

    _commentsDivider = [UIView new];
    _commentsDivider.translatesAutoresizingMaskIntoConstraints = NO;
    _commentsDivider.hidden = YES;
    [self.view addSubview:_commentsDivider];

    _commentsCardShadowView = [UIView new];
    _commentsCardShadowView.translatesAutoresizingMaskIntoConstraints = NO;
    _commentsCardShadowView.userInteractionEnabled = NO;
    _commentsCardShadowView.hidden = YES;
    [self.view addSubview:_commentsCardShadowView];

    _commentsCard = [UIView new];
    _commentsCard.translatesAutoresizingMaskIntoConstraints = NO;
    _commentsCard.clipsToBounds = YES;
    [self.view addSubview:_commentsCard];

    _fullscreenDrawerScrim = [UIControl new];
    _fullscreenDrawerScrim.translatesAutoresizingMaskIntoConstraints = NO;
    _fullscreenDrawerScrim.alpha = 0.0;
    _fullscreenDrawerScrim.hidden = YES;
    [_fullscreenDrawerScrim addTarget:self action:@selector(fullscreenDrawerScrimTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view insertSubview:_fullscreenDrawerScrim belowSubview:_commentsCard];

    _composerDimScrim = [UIControl new];
    _composerDimScrim.translatesAutoresizingMaskIntoConstraints = NO;
    _composerDimScrim.alpha = 0.0;
    _composerDimScrim.hidden = YES;
    [_composerDimScrim addTarget:self action:@selector(composerDimScrimTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view insertSubview:_composerDimScrim belowSubview:_commentsCard];

    _fullscreenDrawerHeader = [UIView new];
    _fullscreenDrawerHeader.translatesAutoresizingMaskIntoConstraints = NO;
    _fullscreenDrawerHeader.clipsToBounds = YES;
    _fullscreenDrawerHeader.hidden = YES;
    [_commentsCard addSubview:_fullscreenDrawerHeader];

    _drawerTitleLabel = [UILabel new];
    _drawerTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _drawerTitleLabel.text = @"评论";
    [_fullscreenDrawerHeader addSubview:_drawerTitleLabel];

    _drawerCloseButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _drawerCloseButton.translatesAutoresizingMaskIntoConstraints = NO;
    _drawerCloseButton.accessibilityLabel = @"关闭评论";
    [_drawerCloseButton addTarget:self action:@selector(fullscreenDrawerScrimTapped) forControlEvents:UIControlEventTouchUpInside];
    [_fullscreenDrawerHeader addSubview:_drawerCloseButton];

    _drawerSeparator = [UIView new];
    _drawerSeparator.translatesAutoresizingMaskIntoConstraints = NO;
    [_fullscreenDrawerHeader addSubview:_drawerSeparator];

    _commentsController = [[BNCommentsViewController alloc] initWithNibName:nil bundle:nil];
    _panelNav = [[BNPanelNavigationController alloc] initWithRootViewController:_commentsController];
    [self addChildViewController:_panelNav];
    _panelNav.view.translatesAutoresizingMaskIntoConstraints = NO;
    [_commentsCard addSubview:_panelNav.view];
    [_panelNav didMoveToParentViewController:self];

    __weak typeof(self) weakPanelSelf = self;
    _panelNav.modalStateChangedHandler = ^(BOOL active) {
        __strong typeof(weakPanelSelf) self = weakPanelSelf;
        if (!self) return;
        [self setComposerModalActive:active];
    };
    _panelNav.stackDidChangeHandler = ^{
        __strong typeof(weakPanelSelf) self = weakPanelSelf;
        if (!self) return;
        [self handlePanelStackDidChange];
    };

    _backButton = [[BNFloatingBackButton alloc] initWithFrame:CGRectZero];
    [_backButton addTarget:self action:@selector(backTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_backButton];

    [self layoutContent];
    [self updateAdaptiveLayoutForSize:self.view.bounds.size];
    [self populateFromVideo:self.video];
    [self applyTheme];
    [self updateFloatingBackButtonOrder];

    __weak typeof(self) weakSelf = self;
    _playerView.backHandler = ^{
        [weakSelf backTapped];
    };
    _playerView.controlsVisibilityChangedHandler = ^(BOOL visible, BOOL animated) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.playerControlsVisible = visible;
        [self syncFloatingBackButtonVisibilityAnimated:animated];
    };
    _playerView.fullscreenHandler = ^(BOOL wantsFullscreen) {
        [weakSelf setPlayerFullscreen:wantsFullscreen];
    };
    _playerView.fullscreenCommentHandler = ^{
        [weakSelf toggleFullscreenCommentsDrawer];
    };
    _playerView.interactiveFullscreenHandler = ^(BNFullscreenGesturePhase phase, BOOL targetFullscreen, CGFloat progress, BOOL complete) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (phase == BNFullscreenGesturePhaseBegan) {
            [self beginInteractiveFullscreen:targetFullscreen];
        } else if (phase == BNFullscreenGesturePhaseChanged) {
            [self updateInteractiveFullscreen:progress];
        } else {
            [self finishInteractiveFullscreen:complete target:targetFullscreen];
        }
    };
    _playerView.retryHandler = ^{
        [weakSelf retryPlayback];
    };
    _playerView.loginHandler = ^{
        [weakSelf presentLoginForPlayback];
    };
    _playerView.qualitySelectionHandler = ^(NSInteger quality) {
        [weakSelf switchToQuality:quality];
    };
    _playerView.partSelectionHandler = ^(long long cid) {
        [weakSelf switchToPartCid:cid];
    };
    _playerView.partChangeHandler = ^(long long cid, NSTimeInterval duration) {
        [weakSelf playerDidSwitchToPartCid:cid duration:duration];
    };
    __weak typeof(self) weakCommentsSelf = self;
    _commentsController.openRepliesHandler = ^(BNComment *comment) {
        [weakCommentsSelf.commentsController showRepliesForComment:comment];
    };
    _commentsController.loginHandler = ^{
        [weakCommentsSelf presentLoginForComments];
    };
    _commentsController.openUserSpaceHandler = ^(long long mid, NSString *uname, NSString * _Nullable avatar) {
        [weakCommentsSelf openUserSpaceMid:mid name:uname avatar:avatar];
    };
    if (self.inlineMode) {
        _commentsController.externalOpenSearchHandler = ^(NSString *keyword) {
            __strong typeof(weakCommentsSelf) self = weakCommentsSelf;
            if (self && self.inlineOpenSearchHandler) {
                self.inlineOpenSearchHandler(keyword);
            }
        };
        _commentsController.openVideoHandler = ^(BNVideo *video) {
            __strong typeof(weakCommentsSelf) self = weakCommentsSelf;
            if (self && video.bvid.length) {
                [self switchToVideo:video];
            }
        };
    } else {
        _commentsController.openVideoHandler = ^(BNVideo *video) {
            __strong typeof(weakCommentsSelf) self = weakCommentsSelf;
            if (self && video.bvid.length) {
                [self pushInlineVideoDetail:video];
            }
        };
        _commentsController.inlineSpaceFullscreenHandler = ^(BNUserSpaceViewController *space, BOOL wantsFullscreen) {
            __strong typeof(weakCommentsSelf) self = weakCommentsSelf;
            if (!self) return;
            [self setInlineUserSpace:space expandedFullscreen:wantsFullscreen animated:YES];
        };
        _commentsController.inlineSpaceVideoInFullscreenHandler = ^(BNVideo *video) {
            __strong typeof(weakCommentsSelf) self = weakCommentsSelf;
            if (!self || !video.bvid.length) return;
            BNUserSpaceViewController *space = self.expandedInlineSpace;
            BOOL sameVideo = ([video.bvid isEqualToString:self.video.bvid] && (video.cid <= 0 || video.cid == self.video.cid));
            if (sameVideo) {
                if (space) {
                    [self setInlineUserSpace:space expandedFullscreen:NO animated:YES];
                }
                return;
            }
            self.didAutoPauseForInlineSpaceExpand = NO;
            if (space) {
                [self setInlineUserSpace:space expandedFullscreen:NO animated:NO];
            }
            [self.panelNav popToRootViewControllerAnimated:NO];
            [self.commentsController closeAllInlineViewControllersAnimated:NO];
            [self switchToVideo:video];
        };
        _commentsController.willPresentInlineVideoHandler = ^{
            __strong typeof(weakCommentsSelf) self = weakCommentsSelf;
            if (!self) return;
            [self.playerView pausePlayback];
            [self.playerView deactivateRemoteControls];
        };
        _commentsController.didDismissAllInlineVideosHandler = ^{
            __strong typeof(weakCommentsSelf) self = weakCommentsSelf;
            if (self && !self.playerTornDown && !self.expandedInlineSpace && ![self panelStackContainsInlineVideo]) {
                [self.playerView activateRemoteControls];
            }
        };
    }
    _commentsController.totalChangedHandler = ^(long long total) {
        __strong typeof(weakCommentsSelf) self = weakCommentsSelf;
        if (!self) return;
        self.commentsTotal = MAX(0, total);
        [self updateCompactTabTitles];
    };
    _commentsController.composerModalStateChangedHandler = ^(BOOL active) {
        __strong typeof(weakCommentsSelf) self = weakCommentsSelf;
        if (!self) return;
        [self.panelNav setContentModalActive:active];
        [self setComposerModalActive:active];
    };
    _playerView.loggedIn = [BNAccountSession sharedSession].loggedIn;
    _pinchGesture = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(detailViewPinched:)];
    _pinchGesture.cancelsTouchesInView = NO;
    _pinchGesture.delegate = self;
    [self.view addGestureRecognizer:_pinchGesture];

    _compactSwipeGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleCompactTabSwipe:)];
    _compactSwipeGesture.maximumNumberOfTouches = 1;
    _compactSwipeGesture.cancelsTouchesInView = YES;
    _compactSwipeGesture.delaysTouchesBegan = NO;
    _compactSwipeGesture.delegate = self;
    [self.view addGestureRecognizer:_compactSwipeGesture];

    _fullscreenCommentsDismissPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleFullscreenCommentsDismissPan:)];
    _fullscreenCommentsDismissPan.maximumNumberOfTouches = 1;
    _fullscreenCommentsDismissPan.cancelsTouchesInView = YES;
    _fullscreenCommentsDismissPan.delaysTouchesBegan = NO;
    _fullscreenCommentsDismissPan.delegate = self;
    [_commentsCard addGestureRecognizer:_fullscreenCommentsDismissPan];

    if (!self.inlineMode) {
        _inlineSearchExternalDismissPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleInlineSearchExternalDismissPan:)];
        _inlineSearchExternalDismissPan.maximumNumberOfTouches = 1;
        _inlineSearchExternalDismissPan.cancelsTouchesInView = YES;
        _inlineSearchExternalDismissPan.delaysTouchesBegan = NO;
        _inlineSearchExternalDismissPan.delegate = self;
        [self.view addGestureRecognizer:_inlineSearchExternalDismissPan];
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(themeChanged:)
                                                 name:BNThemeDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(accountChanged:)
                                                 name:BNAccountDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(networkReachabilityChanged:)
                                                 name:BNNetworkReachabilityDidChangeNotification
                                               object:nil];

    // Begin network loading immediately instead of stalling ~350ms until viewDidAppear,
    // while deferring heavy view rebuilds until the push slide animation completes.
    if (!self.didStartLoading) {
        self.didStartLoading = YES;
        if (!self.initialAccessoriesPrepared &&
            ((self.navigationController && !self.inlineMode) || (self.inlineMode && self.bn_panelNavigationController))) {
            self.deferHeavyWorkDuringPush = YES;
        }
        [self loadEverything];
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.externalPushDeferralActive) {
        [self finishPushTransitionAndFlushDeferredWork];
    }
    if (!self.didStartLoading) {
        self.didStartLoading = YES;
        [self loadEverything];
    }
    if (self.inlineMode) return;
    if (![self hasActiveTextResponderInView:self.view]) {
        [self becomeFirstResponder];
    }
    if ([BNAutomationAction(@"BN_AUTO_BACK") isEqualToString:@"1"]) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(7.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf.navigationController popViewControllerAnimated:YES];
        });
    }
    if ([BNAutomationAction(@"BN_DESCRIPTION_EXPAND") isEqualToString:@"1"]) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self) [self descriptionToggleTapped];
        });
    }
    [self scheduleDetailAutomationIfNeeded];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.inlineMode) return;
    if (self.commentsConfigured) BNTrace(@"comments return offset=%.0f", [self.commentsController scrollOffset]);
    self.openingReplies = NO;
    if (![self panelStackContainsInlineVideo] && !self.commentsController.showingInlineVideo && !self.expandedInlineSpace) {
        [self.playerView activateRemoteControls];
    }
    [self startOnlineWatchersTimer];
    if (!self.initialAccessoriesPrepared && self.isMovingToParentViewController) {
        if (self.transitionCoordinator) {
            self.deferHeavyWorkDuringPush = YES;
            __weak typeof(self) weakSelf = self;
            [self.transitionCoordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
                (void)context;
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                [self finishPushTransitionAndFlushDeferredWork];
            }];
        } else {
            [self finishPushTransitionAndFlushDeferredWork];
        }
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self stopOnlineWatchersTimer];
    [self.playerView pausePlayback];
    [self.playerView deactivateRemoteControls];
    [self.panelNav dismissAllInputs];
    [self.commentsController dismissActiveComposer];
    if (!self.inlineMode) {
        [self pauseNonTopInlineVideosInPanelNav];
        [self.commentsController pauseAllInlineVideos];
        if (self.isMovingFromParentViewController && self.expandedInlineSpace) {
            self.didAutoPauseForInlineSpaceExpand = NO;
            [self setInlineUserSpace:self.expandedInlineSpace expandedFullscreen:NO animated:NO];
        }
        if (self.isMovingFromParentViewController) {
            [self.panelNav popToRootViewControllerAnimated:NO];
        }
    }
    [self setComposerModalActive:NO];
    if (self.fullscreenCommentsOpen) {
        [self setFullscreenCommentsOpen:NO animated:NO];
    }
    if (self.interactiveFullscreen) {
        [self finishInteractiveFullscreen:NO target:self.interactiveTargetFullscreen];
    }
    if (self.isFullscreen) {
        self.isFullscreen = NO;
        [self.playerView setFullscreen:NO];
        self.playerView.transform = CGAffineTransformIdentity;
        if (self.inlineMode) {
            [self restoreFullscreenViewsToSelfViewIfNeeded];
        }
        if (CGRectGetWidth(self.playerPlaceholder.bounds) > 0) {
            self.playerView.frame = [self.view convertRect:self.playerPlaceholder.bounds fromView:self.playerPlaceholder];
        }
        self.contentView.alpha = 1.0;
        self.commentsCard.alpha = 1.0;
        self.commentsDivider.alpha = 1.0;
        self.fullscreenBackdrop.hidden = YES;
        self.fullscreenBackdrop.alpha = 0.0;
        [self updateAdaptiveLayoutForSize:self.view.bounds.size];
        [self updateFloatingBackButtonOrder];
        if ([self.navigationController isKindOfClass:BNNavigationController.class]) {
            [(BNNavigationController *)self.navigationController setInteractivePopEnabled:YES];
        } else {
            self.navigationController.interactivePopGestureRecognizer.enabled = YES;
        }
        [self setNeedsStatusBarAppearanceUpdate];
        [self.navigationController setNeedsStatusBarAppearanceUpdate];
        if (self.inlineMode && self.inlineFullscreenChangedHandler) {
            self.inlineFullscreenChangedHandler(NO);
        }
    }
}

- (void)didMoveToParentViewController:(UIViewController *)parent {
    [super didMoveToParentViewController:parent];
    if (!parent) {
        [self teardownPlayer];
    }
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.inlineMode) {
        if (!self.parentViewController) {
            BNTrace(@"detail inline_orphaned");
            [self teardownPlayer];
        }
        return;
    }
    if (self.isMovingFromParentViewController ||
        !self.navigationController ||
        ![self.navigationController.viewControllers containsObject:self]) {
        BNTrace(@"detail popped");
        [self teardownPlayer];
    }
}

- (void)dealloc {
    [self detachInlineFullscreenPinchGesture];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self teardownPlayer];
}

- (void)teardownPlayer {
    if (self.playerTornDown) return;
    self.playerTornDown = YES;
    [self detachInlineFullscreenPinchGesture];
    [self stopOnlineWatchersTimer];
    self.didAutoPauseForInlineSpaceExpand = NO;
    if (self.expandedInlineSpace) {
        [self setInlineUserSpace:self.expandedInlineSpace expandedFullscreen:NO animated:NO];
    }
    if (self.inlineSpaceCollapsePan.view) {
        [self.inlineSpaceCollapsePan.view removeGestureRecognizer:self.inlineSpaceCollapsePan];
    }
    [self.inlineSpaceClipView removeFromSuperview];
    self.inlineSpaceClipView = nil;
    [self.inlineSpaceHostView removeFromSuperview];
    self.inlineSpaceHostView = nil;
    [self.inlineSpaceDimView removeFromSuperview];
    self.inlineSpaceDimView = nil;
    if (self.fullscreenCommentsOpen) {
        [self setFullscreenCommentsOpen:NO animated:NO];
    }
    [self.panelNav popToRootViewControllerAnimated:NO];
    [self.commentsController closeAllInlineViewControllersAnimated:NO];
    if (self.inlineMode) {
        [self restoreFullscreenViewsToSelfViewIfNeeded];
        if (self.fullscreenBackdrop.superview && self.fullscreenBackdrop.superview != self.view) {
            [self.fullscreenBackdrop removeFromSuperview];
        }
        if (self.playerView.superview && self.playerView.superview != self.view) {
            [self.playerView removeFromSuperview];
        }
        if (self.fullscreenDrawerScrim.superview && self.fullscreenDrawerScrim.superview != self.view) {
            [self.fullscreenDrawerScrim removeFromSuperview];
        }
        if (self.composerDimScrim.superview && self.composerDimScrim.superview != self.view) {
            [self.composerDimScrim removeFromSuperview];
        }
        if (self.commentsCard.superview && self.commentsCard.superview != self.view) {
            [self.commentsCard removeFromSuperview];
        }
    }
    [self.playerView teardown];
}

- (void)pausePlaybackForInlineStack {
    [self stopOnlineWatchersTimer];
    [self.playerView pausePlayback];
    [self.playerView deactivateRemoteControls];
}

- (void)teardownForInlineDismiss {
    [self teardownPlayer];
}

- (void)dismissActiveInlineInputs {
    [self.panelNav dismissAllInputs];
    [self.commentsController dismissActiveComposer];
    [self.view endEditing:YES];
    [self setComposerModalActive:NO];
}

- (void)handleInlineEscapeKey {
    [self keyEscapePressed];
}

#pragma mark - BNPanelContentController

- (nullable NSString *)panelUniqueKey {
    return [NSString stringWithFormat:@"video:%@:%lld", self.video.bvid ?: @"", self.video.cid];
}

- (void)panelWillAppearAnimated:(BOOL)animated {
    (void)animated;
    if (self.inlineMode && self.isViewLoaded && !self.initialAccessoriesPrepared) {
        self.deferHeavyWorkDuringPush = YES;
    }
}

- (void)panelDidAppear {
    if (self.inlineMode) {
        [self finishPushTransitionAndFlushDeferredWork];
    }
}

- (void)panelTeardownOnPop {
    if (self.inlineMode) {
        [self teardownForInlineDismiss];
    }
}

- (BOOL)panelShouldBeginInteractivePopAtPoint:(CGPoint)pointInView {
    if (!self.inlineMode) return YES;
    CGPoint pointInWindow = [self.view convertPoint:pointInView toView:nil];
    return ![self hasInlineStackSwipeBlockerAtPointInWindow:pointInWindow];
}

- (void)panelDismissActiveInputs {
    if (self.inlineMode) {
        [self dismissActiveInlineInputs];
    }
}

- (BOOL)isTransitioningOrInteractiveFullscreen {
    return self.transitioningFullscreen || self.interactiveFullscreen;
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return [BNTheme sharedTheme].isDark ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

#pragma mark - Layout

- (CGFloat)restPlayerCornerRadius {
    CGFloat zeroRadius = 0.0;
    return self.compactVerticalLayout ? zeroRadius : [[BNTheme sharedTheme] radius:BNRadiusSurface];
}

- (void)layoutContent {
    CGFloat px = 1.0 / [UIScreen mainScreen].scale;
    _extraTopConstraint = [_extraStackView.topAnchor constraintEqualToAnchor:_actionBar.bottomAnchor constant:12.0];

    _contentWidthConstraint = [_contentView.widthAnchor constraintEqualToConstant:636];
    _infoBodyLeadingConstraint = [_infoBodyView.leadingAnchor constraintEqualToAnchor:_infoContentView.leadingAnchor constant:0];
    _infoBodyTrailingConstraint = [_infoBodyView.trailingAnchor constraintEqualToAnchor:_infoContentView.trailingAnchor constant:0];

    _avatarWidthConstraint = [_avatarView.widthAnchor constraintEqualToConstant:40];
    _avatarHeightConstraint = [_avatarView.heightAnchor constraintEqualToConstant:40];
    _authorLeadingConstraint = [_authorInfoStackView.leadingAnchor constraintEqualToAnchor:_avatarView.trailingAnchor constant:10];
    _authorToLaterConstraint = [_authorInfoStackView.trailingAnchor constraintLessThanOrEqualToAnchor:_laterButton.leadingAnchor constant:-10];
    _laterWidthConstraint = [_laterButton.widthAnchor constraintEqualToConstant:0];
    _laterToFollowConstraint = [_laterButton.trailingAnchor constraintEqualToAnchor:_followButton.leadingAnchor constant:-8];
    _followWidthConstraint = [_followButton.widthAnchor constraintGreaterThanOrEqualToConstant:76];

    _tabIndicatorInfoCenterConstraint = [_compactTabIndicator.centerXAnchor constraintEqualToAnchor:_infoTabButton.centerXAnchor];
    _tabIndicatorCommentsCenterConstraint = [_compactTabIndicator.centerXAnchor constraintEqualToAnchor:_commentsTabButton.centerXAnchor];

    UIEdgeInsets safe = BNRuntimeSafeAreaInsets(self.view);
    CGFloat wideTop = MAX(16.0, safe.top);
    CGFloat wideBottom = MAX(16.0, safe.bottom);
    _wideContentTopConstraint = [_contentView.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:wideTop];
    _wideCommentsTopConstraint = [_commentsCard.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:wideTop];
    _wideCommentsBottomConstraint = [_commentsCard.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-wideBottom];
    _wideCommentsWidthConstraint = [_commentsCard.widthAnchor constraintEqualToConstant:416.0];
    _wideLandscapeConstraints = @[
        _wideContentTopConstraint,
        [_contentView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:24.0],
        [_contentView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_infoScrollView.topAnchor constraintEqualToAnchor:_playerPlaceholder.bottomAnchor],
        [_infoScrollView.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor],
        [_infoScrollView.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor],
        [_infoScrollView.bottomAnchor constraintEqualToAnchor:_contentView.bottomAnchor],

        [_commentsDivider.leadingAnchor constraintEqualToAnchor:_contentView.trailingAnchor constant:BNSpace8],
        [_commentsDivider.topAnchor constraintEqualToAnchor:_contentView.topAnchor],
        [_commentsDivider.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-wideBottom],
        [_commentsDivider.widthAnchor constraintEqualToConstant:px],
    ];
    _wideCommentsConstraints = @[
        _wideCommentsTopConstraint,
        [_commentsCard.leadingAnchor constraintEqualToAnchor:_contentView.trailingAnchor constant:20.0],
        [_commentsCard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0],
        _wideCommentsBottomConstraint,
        _wideCommentsWidthConstraint,
        [_commentsCardShadowView.topAnchor constraintEqualToAnchor:_commentsCard.topAnchor],
        [_commentsCardShadowView.leadingAnchor constraintEqualToAnchor:_commentsCard.leadingAnchor],
        [_commentsCardShadowView.trailingAnchor constraintEqualToAnchor:_commentsCard.trailingAnchor],
        [_commentsCardShadowView.bottomAnchor constraintEqualToAnchor:_commentsCard.bottomAnchor],
    ];

    _compactContentTopConstraint = [_contentView.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:safe.top];
    _compactVerticalConstraints = @[
        _compactContentTopConstraint,
        [_contentView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_contentView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_contentView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_compactTabBar.topAnchor constraintEqualToAnchor:_playerPlaceholder.bottomAnchor],
        [_compactTabBar.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor],
        [_compactTabBar.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor],
        [_compactTabBar.heightAnchor constraintEqualToConstant:44],

        [_infoScrollView.topAnchor constraintEqualToAnchor:_compactTabBar.bottomAnchor],
        [_infoScrollView.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor],
        [_infoScrollView.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor],
        [_infoScrollView.bottomAnchor constraintEqualToAnchor:_contentView.bottomAnchor],
    ];
    _compactCommentsConstraints = @[
        [_commentsCard.topAnchor constraintEqualToAnchor:_compactTabBar.bottomAnchor],
        [_commentsCard.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_commentsCard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_commentsCard.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ];

    _fullscreenDrawerTopConstraint = [_commentsCard.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:safe.top];
    _fullscreenDrawerWidthConstraint = [_commentsCard.widthAnchor constraintEqualToConstant:[self fullscreenDrawerWidthForViewWidth:CGRectGetWidth(self.view.bounds)]];
    _fullscreenDrawerConstraints = @[
        _fullscreenDrawerTopConstraint,
        [_commentsCard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_commentsCard.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        _fullscreenDrawerWidthConstraint,
    ];
    _drawerHeaderHeightConstraint = [_fullscreenDrawerHeader.heightAnchor constraintEqualToConstant:0];

    _fullscreenScrimSelfConstraints = @[
        [_fullscreenDrawerScrim.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_fullscreenDrawerScrim.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_fullscreenDrawerScrim.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_fullscreenDrawerScrim.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_composerDimScrim.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_composerDimScrim.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_composerDimScrim.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_composerDimScrim.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ];
    [NSLayoutConstraint activateConstraints:_fullscreenScrimSelfConstraints];

    [NSLayoutConstraint activateConstraints:@[
        [_backButton.topAnchor constraintEqualToAnchor:_playerPlaceholder.topAnchor constant:8],
        [_backButton.leadingAnchor constraintEqualToAnchor:_playerPlaceholder.leadingAnchor constant:8],
        [_backButton.widthAnchor constraintEqualToConstant:44],
        [_backButton.heightAnchor constraintEqualToConstant:44],

        [_fullscreenDrawerHeader.topAnchor constraintEqualToAnchor:_commentsCard.topAnchor],
        [_fullscreenDrawerHeader.leadingAnchor constraintEqualToAnchor:_commentsCard.leadingAnchor],
        [_fullscreenDrawerHeader.trailingAnchor constraintEqualToAnchor:_commentsCard.trailingAnchor],
        _drawerHeaderHeightConstraint,

        [_drawerTitleLabel.leadingAnchor constraintEqualToAnchor:_fullscreenDrawerHeader.leadingAnchor constant:16],
        [_drawerTitleLabel.centerYAnchor constraintEqualToAnchor:_fullscreenDrawerHeader.centerYAnchor],
        [_drawerCloseButton.trailingAnchor constraintEqualToAnchor:_fullscreenDrawerHeader.trailingAnchor constant:-6],
        [_drawerCloseButton.centerYAnchor constraintEqualToAnchor:_fullscreenDrawerHeader.centerYAnchor],
        [_drawerCloseButton.widthAnchor constraintEqualToConstant:44],
        [_drawerCloseButton.heightAnchor constraintEqualToConstant:44],
        [_drawerSeparator.leadingAnchor constraintEqualToAnchor:_fullscreenDrawerHeader.leadingAnchor],
        [_drawerSeparator.trailingAnchor constraintEqualToAnchor:_fullscreenDrawerHeader.trailingAnchor],
        [_drawerSeparator.bottomAnchor constraintEqualToAnchor:_fullscreenDrawerHeader.bottomAnchor],
        [_drawerSeparator.heightAnchor constraintEqualToConstant:px],

        [_panelNav.view.topAnchor constraintEqualToAnchor:_fullscreenDrawerHeader.bottomAnchor],
        [_panelNav.view.leadingAnchor constraintEqualToAnchor:_commentsCard.leadingAnchor],
        [_panelNav.view.trailingAnchor constraintEqualToAnchor:_commentsCard.trailingAnchor],
        [_panelNav.view.bottomAnchor constraintEqualToAnchor:_commentsCard.bottomAnchor],

        [_playerPlaceholder.topAnchor constraintEqualToAnchor:_contentView.topAnchor],
        [_playerPlaceholder.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor],
        [_playerPlaceholder.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor],
        [_playerPlaceholder.heightAnchor constraintEqualToAnchor:_playerPlaceholder.widthAnchor multiplier:9.0 / 16.0],

        [_infoTabButton.topAnchor constraintEqualToAnchor:_compactTabBar.topAnchor],
        [_infoTabButton.leadingAnchor constraintEqualToAnchor:_compactTabBar.leadingAnchor],
        [_infoTabButton.bottomAnchor constraintEqualToAnchor:_compactTabBar.bottomAnchor],
        [_commentsTabButton.topAnchor constraintEqualToAnchor:_compactTabBar.topAnchor],
        [_commentsTabButton.leadingAnchor constraintEqualToAnchor:_infoTabButton.trailingAnchor],
        [_commentsTabButton.trailingAnchor constraintEqualToAnchor:_compactTabBar.trailingAnchor],
        [_commentsTabButton.bottomAnchor constraintEqualToAnchor:_compactTabBar.bottomAnchor],
        [_commentsTabButton.widthAnchor constraintEqualToAnchor:_infoTabButton.widthAnchor],

        [_compactTabSeparator.leadingAnchor constraintEqualToAnchor:_compactTabBar.leadingAnchor],
        [_compactTabSeparator.trailingAnchor constraintEqualToAnchor:_compactTabBar.trailingAnchor],
        [_compactTabSeparator.bottomAnchor constraintEqualToAnchor:_compactTabBar.bottomAnchor],
        [_compactTabSeparator.heightAnchor constraintEqualToConstant:px],

        [_compactTabIndicator.bottomAnchor constraintEqualToAnchor:_compactTabBar.bottomAnchor constant:-px],
        [_compactTabIndicator.widthAnchor constraintEqualToConstant:34],
        [_compactTabIndicator.heightAnchor constraintEqualToConstant:2.5],
        _tabIndicatorInfoCenterConstraint,

        [_infoContentView.topAnchor constraintEqualToAnchor:_infoScrollView.topAnchor],
        [_infoContentView.leadingAnchor constraintEqualToAnchor:_infoScrollView.leadingAnchor],
        [_infoContentView.trailingAnchor constraintEqualToAnchor:_infoScrollView.trailingAnchor],
        [_infoContentView.bottomAnchor constraintEqualToAnchor:_infoScrollView.bottomAnchor],
        [_infoContentView.widthAnchor constraintEqualToAnchor:_infoScrollView.widthAnchor],

        [_infoBodyView.topAnchor constraintEqualToAnchor:_infoContentView.topAnchor],
        _infoBodyLeadingConstraint,
        _infoBodyTrailingConstraint,
        [_infoBodyView.bottomAnchor constraintEqualToAnchor:_infoContentView.bottomAnchor],
    ]];

    _introTopConstraint = [_introExpandContainer.topAnchor constraintEqualToAnchor:_metaIconsRow.bottomAnchor constant:0];
    _introHeightZeroConstraint = [_introExpandContainer.heightAnchor constraintEqualToConstant:0];
    _introDescriptionHeightConstraint = [_descriptionTextView.heightAnchor constraintEqualToConstant:0];
    _introDescriptionHeightConstraint.priority = UILayoutPriorityDefaultHigh;
    _tagsFlowHeightConstraint = [_tagsFlowContainer.heightAnchor constraintEqualToConstant:0];
    _tagsFlowHeightConstraint.priority = UILayoutPriorityDefaultHigh;

    NSLayoutConstraint *introDescBottom = [_bvidCopyChipButton.topAnchor constraintEqualToAnchor:_descriptionTextView.bottomAnchor constant:10];
    introDescBottom.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *introBvidHeight = [_bvidCopyChipButton.heightAnchor constraintEqualToConstant:22];
    introBvidHeight.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *introTagsTop = [_tagsFlowContainer.topAnchor constraintEqualToAnchor:_bvidCopyChipButton.bottomAnchor constant:10];
    introTagsTop.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *introTagsBottom = [_tagsFlowContainer.bottomAnchor constraintEqualToAnchor:_introExpandContainer.bottomAnchor constant:-2];
    introTagsBottom.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        [_authorRow.topAnchor constraintEqualToAnchor:_infoBodyView.topAnchor constant:16],
        [_authorRow.leadingAnchor constraintEqualToAnchor:_infoBodyView.leadingAnchor],
        [_authorRow.trailingAnchor constraintEqualToAnchor:_infoBodyView.trailingAnchor],
        [_authorRow.heightAnchor constraintEqualToConstant:40],

        [_avatarView.leadingAnchor constraintEqualToAnchor:_authorRow.leadingAnchor],
        [_avatarView.centerYAnchor constraintEqualToAnchor:_authorRow.centerYAnchor],
        _avatarWidthConstraint,
        _avatarHeightConstraint,
        [_avatarInitialLabel.centerXAnchor constraintEqualToAnchor:_avatarView.centerXAnchor],
        [_avatarInitialLabel.centerYAnchor constraintEqualToAnchor:_avatarView.centerYAnchor],
        _authorLeadingConstraint,
        [_authorInfoStackView.centerYAnchor constraintEqualToAnchor:_authorRow.centerYAnchor],
        _authorToLaterConstraint,
        [_followButton.trailingAnchor constraintEqualToAnchor:_authorRow.trailingAnchor],
        [_followButton.centerYAnchor constraintEqualToAnchor:_authorRow.centerYAnchor],
        [_followButton.heightAnchor constraintEqualToConstant:32],
        _laterToFollowConstraint,
        [_laterButton.centerYAnchor constraintEqualToAnchor:_authorRow.centerYAnchor],
        [_laterButton.heightAnchor constraintEqualToConstant:32],
        _followWidthConstraint,
        [_authorTapButton.leadingAnchor constraintEqualToAnchor:_authorRow.leadingAnchor],
        [_authorTapButton.topAnchor constraintEqualToAnchor:_authorRow.topAnchor],
        [_authorTapButton.bottomAnchor constraintEqualToAnchor:_authorRow.bottomAnchor],
        [_authorTapButton.trailingAnchor constraintEqualToAnchor:_laterButton.leadingAnchor constant:-6],

        [_titleRowView.topAnchor constraintEqualToAnchor:_authorRow.bottomAnchor constant:14],
        [_titleRowView.leadingAnchor constraintEqualToAnchor:_infoBodyView.leadingAnchor],
        [_titleRowView.trailingAnchor constraintEqualToAnchor:_infoBodyView.trailingAnchor],

        [_titleLabel.topAnchor constraintEqualToAnchor:_titleRowView.topAnchor],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:_titleRowView.leadingAnchor],
        [_titleLabel.bottomAnchor constraintEqualToAnchor:_titleRowView.bottomAnchor],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:_titleChevronButton.leadingAnchor constant:-4],

        [_titleChevronButton.topAnchor constraintEqualToAnchor:_titleRowView.topAnchor constant:-2],
        [_titleChevronButton.trailingAnchor constraintEqualToAnchor:_titleRowView.trailingAnchor constant:6],
        [_titleChevronButton.widthAnchor constraintEqualToConstant:32],
        [_titleChevronButton.heightAnchor constraintEqualToConstant:32],

        [_metaIconsRow.topAnchor constraintEqualToAnchor:_titleRowView.bottomAnchor constant:6],
        [_metaIconsRow.leadingAnchor constraintEqualToAnchor:_infoBodyView.leadingAnchor],
        [_metaIconsRow.trailingAnchor constraintLessThanOrEqualToAnchor:_infoBodyView.trailingAnchor],
        [_metaIconsRow.heightAnchor constraintEqualToConstant:20],

        [_metaPlayIconView.leadingAnchor constraintEqualToAnchor:_metaIconsRow.leadingAnchor],
        [_metaPlayIconView.centerYAnchor constraintEqualToAnchor:_metaIconsRow.centerYAnchor],
        [_metaPlayIconView.widthAnchor constraintEqualToConstant:16],
        [_metaPlayIconView.heightAnchor constraintEqualToConstant:16],
        [_metaPlayCountLabel.leadingAnchor constraintEqualToAnchor:_metaPlayIconView.trailingAnchor constant:4],
        [_metaPlayCountLabel.centerYAnchor constraintEqualToAnchor:_metaIconsRow.centerYAnchor],

        [_metaDanmakuIconView.leadingAnchor constraintEqualToAnchor:_metaPlayCountLabel.trailingAnchor constant:16],
        [_metaDanmakuIconView.centerYAnchor constraintEqualToAnchor:_metaIconsRow.centerYAnchor],
        [_metaDanmakuIconView.widthAnchor constraintEqualToConstant:16],
        [_metaDanmakuIconView.heightAnchor constraintEqualToConstant:16],
        [_metaDanmakuCountLabel.leadingAnchor constraintEqualToAnchor:_metaDanmakuIconView.trailingAnchor constant:4],
        [_metaDanmakuCountLabel.centerYAnchor constraintEqualToAnchor:_metaIconsRow.centerYAnchor],

        [_metaDateLabel.leadingAnchor constraintEqualToAnchor:_metaDanmakuCountLabel.trailingAnchor constant:16],
        [_metaDateLabel.centerYAnchor constraintEqualToAnchor:_metaIconsRow.centerYAnchor],

        [_metaWatchingGroup.leadingAnchor constraintEqualToAnchor:_metaDateLabel.trailingAnchor constant:16],
        [_metaWatchingGroup.centerYAnchor constraintEqualToAnchor:_metaIconsRow.centerYAnchor],
        [_metaWatchingGroup.trailingAnchor constraintLessThanOrEqualToAnchor:_metaIconsRow.trailingAnchor],
        [_metaWatchingGroup.heightAnchor constraintEqualToConstant:20],
        [_metaWatchingIconView.leadingAnchor constraintEqualToAnchor:_metaWatchingGroup.leadingAnchor],
        [_metaWatchingIconView.centerYAnchor constraintEqualToAnchor:_metaWatchingGroup.centerYAnchor],
        [_metaWatchingIconView.widthAnchor constraintEqualToConstant:16],
        [_metaWatchingIconView.heightAnchor constraintEqualToConstant:16],
        [_metaWatchingLabel.leadingAnchor constraintEqualToAnchor:_metaWatchingIconView.trailingAnchor constant:4],
        [_metaWatchingLabel.centerYAnchor constraintEqualToAnchor:_metaWatchingGroup.centerYAnchor],
        [_metaWatchingLabel.trailingAnchor constraintEqualToAnchor:_metaWatchingGroup.trailingAnchor],

        _introTopConstraint,
        [_introExpandContainer.leadingAnchor constraintEqualToAnchor:_infoBodyView.leadingAnchor],
        [_introExpandContainer.trailingAnchor constraintEqualToAnchor:_infoBodyView.trailingAnchor],
        _introHeightZeroConstraint,

        [_descriptionTextView.topAnchor constraintEqualToAnchor:_introExpandContainer.topAnchor],
        [_descriptionTextView.leadingAnchor constraintEqualToAnchor:_introExpandContainer.leadingAnchor],
        [_descriptionTextView.trailingAnchor constraintEqualToAnchor:_introExpandContainer.trailingAnchor],
        _introDescriptionHeightConstraint,

        introDescBottom,
        [_bvidCopyChipButton.leadingAnchor constraintEqualToAnchor:_introExpandContainer.leadingAnchor],
        introBvidHeight,
        [_copyrightNoticeLabel.leadingAnchor constraintEqualToAnchor:_bvidCopyChipButton.trailingAnchor constant:10],
        [_copyrightNoticeLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_introExpandContainer.trailingAnchor],
        [_copyrightNoticeLabel.centerYAnchor constraintEqualToAnchor:_bvidCopyChipButton.centerYAnchor],

        introTagsTop,
        [_tagsFlowContainer.leadingAnchor constraintEqualToAnchor:_introExpandContainer.leadingAnchor],
        [_tagsFlowContainer.trailingAnchor constraintEqualToAnchor:_introExpandContainer.trailingAnchor],
        _tagsFlowHeightConstraint,
        introTagsBottom,

        [_actionBar.topAnchor constraintEqualToAnchor:_introExpandContainer.bottomAnchor constant:14],
        [_actionBar.leadingAnchor constraintEqualToAnchor:_infoBodyView.leadingAnchor],
        [_actionBar.trailingAnchor constraintEqualToAnchor:_infoBodyView.trailingAnchor],
        [_actionBar.heightAnchor constraintEqualToConstant:60],

        _extraTopConstraint,
        [_extraStackView.leadingAnchor constraintEqualToAnchor:_infoBodyView.leadingAnchor],
        [_extraStackView.trailingAnchor constraintEqualToAnchor:_infoBodyView.trailingAnchor],
        [_extraStackView.bottomAnchor constraintEqualToAnchor:_infoBodyView.bottomAnchor constant:-32],
    ]];
}

- (void)updateAdaptiveLayoutForSize:(CGSize)size {
    if (size.width <= 0 || size.height <= 0) return;
    UIEdgeInsets safe = BNRuntimeSafeAreaInsets(self.view);
    BOOL safeChanged = fabs(safe.top - self.lastSafeInsets.top) >= 0.5 ||
                       fabs(safe.bottom - self.lastSafeInsets.bottom) >= 0.5;
    if (self.hasInitializedAdaptiveLayout
        && !safeChanged
        && fabs(size.width - self.lastAdaptiveWidth) < 0.5
        && fabs(size.height - self.lastAdaptiveHeight) < 0.5) {
        return;
    }
    BOOL compact = self.inlineMode || (size.height > size.width) || (size.width < 820.0);
    BOOL narrowAuthor = (compact && size.width <= 420.0);
    BOOL modeChanged = !self.hasInitializedAdaptiveLayout || (compact != self.compactVerticalLayout);
    BOOL widthChanged = !self.hasInitializedAdaptiveLayout || fabs(size.width - self.lastAdaptiveWidth) >= 0.5;
    self.hasInitializedAdaptiveLayout = YES;
    self.lastAdaptiveWidth = size.width;
    self.lastAdaptiveHeight = size.height;
    self.lastSafeInsets = safe;
    self.compactVerticalLayout = compact;
    self.narrowAuthorLayout = narrowAuthor;

    self.wideContentTopConstraint.constant = MAX(16.0, safe.top);
    self.wideCommentsTopConstraint.constant = MAX(16.0, safe.top);
    self.wideCommentsBottomConstraint.constant = -MAX(16.0, safe.bottom);
    self.compactContentTopConstraint.constant = self.inlineMode ? 0.0 : safe.top;

    if (compact) {
        [NSLayoutConstraint deactivateConstraints:self.wideLandscapeConstraints];
        [NSLayoutConstraint activateConstraints:self.compactVerticalConstraints];
        if (!self.fullscreenCommentsOpen) {
            [NSLayoutConstraint deactivateConstraints:self.wideCommentsConstraints];
            [NSLayoutConstraint deactivateConstraints:self.fullscreenDrawerConstraints];
            [NSLayoutConstraint activateConstraints:self.compactCommentsConstraints];
        }
    } else {
        CGFloat commentsWidth = MIN(416.0, floor(size.width * 0.42));
        self.wideCommentsWidthConstraint.constant = commentsWidth;
        [NSLayoutConstraint deactivateConstraints:self.compactVerticalConstraints];
        [NSLayoutConstraint activateConstraints:self.wideLandscapeConstraints];
        if (!self.fullscreenCommentsOpen) {
            [NSLayoutConstraint deactivateConstraints:self.compactCommentsConstraints];
            [NSLayoutConstraint deactivateConstraints:self.fullscreenDrawerConstraints];
            [NSLayoutConstraint activateConstraints:self.wideCommentsConstraints];
        }
    }
    if (self.fullscreenCommentsOpen) {
        UIView *fsHost = [self fullscreenHostView];
        CGFloat hostWidth = (self.inlineMode && fsHost) ? CGRectGetWidth(fsHost.bounds) : size.width;
        CGFloat drawerW = [self fullscreenDrawerWidthForViewWidth:hostWidth];
        UIEdgeInsets drawerSafe = self.inlineMode ? BNRuntimeSafeAreaInsets(fsHost ?: self.view) : safe;
        if (self.inlineMode && self.inlineHostDrawerTopConstraint && self.inlineHostDrawerWidthConstraint) {
            self.inlineHostDrawerTopConstraint.constant = drawerSafe.top;
            self.inlineHostDrawerWidthConstraint.constant = drawerW;
        } else {
            self.fullscreenDrawerTopConstraint.constant = drawerSafe.top;
            self.fullscreenDrawerWidthConstraint.constant = drawerW;
        }
        self.playerView.fullscreenControlsRightInset = drawerW;
    }

    CGFloat infoPad = compact ? BNLayoutEdgeCompact : 0.0;
    self.infoBodyLeadingConstraint.constant = infoPad;
    self.infoBodyTrailingConstraint.constant = -infoPad;

    CGFloat avatarSide = 40.0;
    self.avatarWidthConstraint.constant = avatarSide;
    self.avatarHeightConstraint.constant = avatarSide;
    self.authorLeadingConstraint.constant = 10.0;
    self.authorToLaterConstraint.constant = -10.0;
    if (narrowAuthor) {
        self.laterButton.hidden = YES;
        self.laterWidthConstraint.constant = 0.0;
        self.laterWidthConstraint.active = YES;
        self.laterToFollowConstraint.constant = 0.0;
        self.followWidthConstraint.constant = 68.0;
    } else {
        self.laterButton.hidden = NO;
        self.laterWidthConstraint.active = NO;
        self.laterToFollowConstraint.constant = -8.0;
        self.followWidthConstraint.constant = 76.0;
    }
    BNTheme *theme = [BNTheme sharedTheme];
    UIFont *authorBtnFont = [theme font:BNTextRoleButton];
    self.followButton.titleLabel.font = authorBtnFont;
    self.laterButton.titleLabel.font = authorBtnFont;

    self.playerView.edgeToEdge = compact;
    self.commentsDivider.hidden = YES;
    self.compactTabBar.hidden = !compact;
    [self applyCommentsCardAppearance];
    if (self.fullscreenCommentsOpen) {
        self.commentsCard.hidden = NO;
        self.commentsCard.alpha = 1.0;
        self.commentsCard.userInteractionEnabled = YES;
        self.panelNav.view.userInteractionEnabled = YES;
        self.commentsController.view.userInteractionEnabled = YES;
    } else if (compact) {
        [self applyCompactTabSelectionAnimated:NO];
    } else {
        self.infoScrollView.hidden = NO;
        self.commentsCard.hidden = NO;
        self.commentsCard.userInteractionEnabled = !self.isFullscreen;
        self.panelNav.view.userInteractionEnabled = !self.isFullscreen;
        self.commentsController.view.userInteractionEnabled = !self.isFullscreen;
    }

    if (modeChanged || widthChanged) {
        self.descriptionNeedsMeasurement = YES;
        self.tagsFlowMeasuredWidth = 0;
        [self.view layoutIfNeeded];
        [self layoutTagsFlowIfNeeded];
        [self updateFloatingBackButtonOrder];
    }
}

- (void)applyCommentsCardAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    if (self.compactVerticalLayout && !self.fullscreenCommentsOpen) {
        CGFloat zeroRadius = 0.0;
        self.commentsCard.backgroundColor = [theme color:BNColorRoleBackground];
        self.commentsCard.layer.cornerRadius = zeroRadius;
        self.commentsCard.layer.borderWidth = 0.0;
        self.commentsCard.layer.borderColor = NULL;
        self.commentsCardShadowView.hidden = YES;
        self.panelNav.panelBackgroundColor = [theme color:BNColorRoleBackground];
    } else {
        BNStyleSurfaceCard(self.commentsCard, BNRadiusPanel);
        self.commentsCard.clipsToBounds = YES;
        self.panelNav.panelBackgroundColor = [theme color:BNColorRoleSurface];
        BOOL showShadow = !self.compactVerticalLayout && !theme.isDark && !self.fullscreenCommentsOpen && !self.isFullscreen;
        self.commentsCardShadowView.hidden = !showShadow;
        if (showShadow) {
            self.commentsCardShadowView.backgroundColor = [theme color:BNColorRoleSurface];
            self.commentsCardShadowView.layer.cornerRadius = [theme radius:BNRadiusPanel];
            self.commentsCardShadowView.layer.shadowColor = UIColor.blackColor.CGColor;
            self.commentsCardShadowView.layer.shadowOpacity = 0.06;
            self.commentsCardShadowView.layer.shadowRadius = 14.0;
            self.commentsCardShadowView.layer.shadowOffset = CGSizeMake(0.0, 4.0);
        }
    }
}

- (void)updateCompactTabTitles {
    NSString *commentsTitle = @"评论";
    if (self.commentsTotal > 0) {
        commentsTitle = [NSString stringWithFormat:@"评论 %@", BNFormatCount(self.commentsTotal)];
    }
    [self.infoTabButton setTitle:@"简介" forState:UIControlStateNormal];
    [self.commentsTabButton setTitle:commentsTitle forState:UIControlStateNormal];
    [self applyCompactTabTheme];
}

- (void)applyCompactTabTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.compactTabBar.backgroundColor = [theme color:BNColorRoleBackground];
    self.compactTabSeparator.backgroundColor = [theme color:BNColorRoleSeparator];
    self.compactTabIndicator.backgroundColor = [theme color:BNColorRoleAccent];
    BOOL infoSelected = (self.selectedCompactTab == 0);
    self.infoTabButton.titleLabel.font = [theme font:BNTextRoleButton];
    self.commentsTabButton.titleLabel.font = [theme font:BNTextRoleButton];
    [self.infoTabButton setTitleColor:[theme color:(infoSelected ? BNColorRoleTextPrimary : BNColorRoleTextSecondary)]
                             forState:UIControlStateNormal];
    [self.commentsTabButton setTitleColor:[theme color:(infoSelected ? BNColorRoleTextSecondary : BNColorRoleTextPrimary)]
                                 forState:UIControlStateNormal];
}

- (void)applyCompactTabSelectionAnimated:(BOOL)animated {
    if (self.compactSwiping) return;
    NSInteger prevIndex = (self.commentsCard.hidden ? 0 : 1);
    BOOL showComments = (self.selectedCompactTab == 1);
    if (!showComments) {
        [self.commentsController dismissActiveComposer];
        [self.view endEditing:YES];
    }
    self.compactTabAnimationGeneration += 1;
    NSInteger animGen = self.compactTabAnimationGeneration;

    if (showComments) {
        self.tabIndicatorInfoCenterConstraint.active = NO;
        self.tabIndicatorCommentsCenterConstraint.active = YES;
    } else {
        self.tabIndicatorCommentsCenterConstraint.active = NO;
        self.tabIndicatorInfoCenterConstraint.active = YES;
    }
    [self applyCompactTabTheme];

    if (!self.compactVerticalLayout) {
        self.infoScrollView.transform = CGAffineTransformIdentity;
        self.commentsCard.transform = CGAffineTransformIdentity;
        self.infoScrollView.userInteractionEnabled = YES;
        self.commentsCard.userInteractionEnabled = !self.isFullscreen;
        self.panelNav.view.userInteractionEnabled = !self.isFullscreen;
        self.commentsController.view.userInteractionEnabled = !self.isFullscreen;
        [self.compactTabBar layoutIfNeeded];
        return;
    }

    BOOL canAnimate = animated && ![BNTheme sharedTheme].reduceMotion &&
                      self.view.window != nil && (prevIndex != self.selectedCompactTab);
    if (!canAnimate) {
        self.infoScrollView.transform = CGAffineTransformIdentity;
        self.commentsCard.transform = CGAffineTransformIdentity;
        self.infoScrollView.hidden = showComments;
        self.infoScrollView.userInteractionEnabled = !showComments && !self.isFullscreen;
        self.commentsCard.hidden = !showComments;
        self.commentsCard.userInteractionEnabled = showComments && !self.isFullscreen;
        self.panelNav.view.userInteractionEnabled = showComments && !self.isFullscreen;
        self.commentsController.view.userInteractionEnabled = showComments && !self.isFullscreen;
        [self.compactTabBar layoutIfNeeded];
        return;
    }

    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    self.infoScrollView.hidden = NO;
    self.commentsCard.hidden = NO;
    self.infoScrollView.userInteractionEnabled = !showComments && !self.isFullscreen;
    self.commentsCard.userInteractionEnabled = showComments && !self.isFullscreen;
    self.panelNav.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;
    self.commentsController.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;

    if (showComments) {
        self.commentsCard.transform = CGAffineTransformMakeTranslation(width, 0.0);
        self.infoScrollView.transform = CGAffineTransformIdentity;
    } else {
        self.infoScrollView.transform = CGAffineTransformMakeTranslation(-width, 0.0);
        self.commentsCard.transform = CGAffineTransformIdentity;
    }

    [UIView animateWithDuration:BNMotionFade
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        [self.compactTabBar layoutIfNeeded];
        if (showComments) {
            self.commentsCard.transform = CGAffineTransformIdentity;
            self.infoScrollView.transform = CGAffineTransformMakeTranslation(-width, 0.0);
        } else {
            self.infoScrollView.transform = CGAffineTransformIdentity;
            self.commentsCard.transform = CGAffineTransformMakeTranslation(width, 0.0);
        }
    } completion:^(BOOL finished) {
        (void)finished;
        if (self.compactTabAnimationGeneration != animGen || !self.compactVerticalLayout || self.compactSwiping) return;
        self.infoScrollView.transform = CGAffineTransformIdentity;
        self.commentsCard.transform = CGAffineTransformIdentity;
        BOOL finalComments = (self.selectedCompactTab == 1);
        self.infoScrollView.hidden = finalComments;
        self.infoScrollView.userInteractionEnabled = !finalComments && !self.isFullscreen;
        self.commentsCard.hidden = !finalComments;
        self.commentsCard.userInteractionEnabled = finalComments && !self.isFullscreen;
        self.panelNav.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;
        self.commentsController.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;
    }];
}

- (void)selectCompactTab:(NSInteger)index animated:(BOOL)animated {
    NSInteger clamped = (index == 1) ? 1 : 0;
    if (self.selectedCompactTab == clamped) return;
    self.selectedCompactTab = clamped;
    [self applyCompactTabSelectionAnimated:animated];
}

- (void)compactTabTapped:(UIButton *)sender {
    [self selectCompactTab:(sender.tag == 1 ? 1 : 0) animated:YES];
}

- (void)handleCompactTabSwipe:(UIPanGestureRecognizer *)gesture {
    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    NSInteger fromTab = self.selectedCompactTab;
    NSInteger toTab = (fromTab == 0) ? 1 : 0;
    CGFloat tx = [gesture translationInView:self.view].x;
    CGFloat clampedDx = (fromTab == 0) ? MIN(0.0, MAX(-width, tx)) : MAX(0.0, MIN(width, tx));
    CGFloat progress = MAX(0.0, MIN(1.0, fabs(clampedDx) / width));

    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.compactSwiping = YES;
        self.compactTabAnimationGeneration += 1;
        self.compactSwipeTargetTab = toTab;
        self.infoScrollView.hidden = NO;
        self.commentsCard.hidden = NO;
        self.infoScrollView.userInteractionEnabled = NO;
        self.commentsCard.userInteractionEnabled = NO;
        self.panelNav.view.userInteractionEnabled = NO;
        self.commentsController.view.userInteractionEnabled = NO;
    }

    if (gesture.state == UIGestureRecognizerStateBegan ||
        gesture.state == UIGestureRecognizerStateChanged) {
        if (fromTab == 0) {
            self.infoScrollView.transform = CGAffineTransformMakeTranslation(clampedDx, 0.0);
            self.commentsCard.transform = CGAffineTransformMakeTranslation(width + clampedDx, 0.0);
        } else {
            self.commentsCard.transform = CGAffineTransformMakeTranslation(clampedDx, 0.0);
            self.infoScrollView.transform = CGAffineTransformMakeTranslation(-width + clampedDx, 0.0);
        }
        CGFloat tabStep = CGRectGetMidX(self.commentsTabButton.frame) - CGRectGetMidX(self.infoTabButton.frame);
        CGFloat indicatorShift = (fromTab == 0) ? (tabStep * progress) : (-tabStep * progress);
        self.compactTabIndicator.transform = CGAffineTransformMakeTranslation(indicatorShift, 0.0);
        return;
    }

    CGFloat vx = [gesture velocityInView:self.view].x;
    BOOL directionVelocity = (fromTab == 0) ? (vx <= -300.0) : (vx >= 300.0);
    BOOL notReversed = (fromTab == 0) ? (vx <= 140.0) : (vx >= -140.0);
    BOOL complete = (gesture.state == UIGestureRecognizerStateEnded) &&
                  (progress >= 0.22 || (directionVelocity && fabs(clampedDx) > 12.0)) &&
                  notReversed;
    NSInteger finalTab = complete ? toTab : fromTab;
    NSInteger animGen = self.compactTabAnimationGeneration;
    NSTimeInterval duration = [BNTheme sharedTheme].reduceMotion ? 0.01 : BNMotionFade;

    self.selectedCompactTab = finalTab;
    if (finalTab == 1) {
        self.tabIndicatorInfoCenterConstraint.active = NO;
        self.tabIndicatorCommentsCenterConstraint.active = YES;
    } else {
        self.tabIndicatorCommentsCenterConstraint.active = NO;
        self.tabIndicatorInfoCenterConstraint.active = YES;
    }
    [self applyCompactTabTheme];
    self.compactTabIndicator.transform = CGAffineTransformIdentity;

    [UIView animateWithDuration:duration
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        [self.compactTabBar layoutIfNeeded];
        if (finalTab == 1) {
            self.infoScrollView.transform = CGAffineTransformMakeTranslation(-width, 0.0);
            self.commentsCard.transform = CGAffineTransformIdentity;
        } else {
            self.infoScrollView.transform = CGAffineTransformIdentity;
            self.commentsCard.transform = CGAffineTransformMakeTranslation(width, 0.0);
        }
    } completion:^(BOOL finished) {
        (void)finished;
        self.compactSwiping = NO;
        if (self.compactTabAnimationGeneration != animGen) return;
        self.infoScrollView.transform = CGAffineTransformIdentity;
        self.commentsCard.transform = CGAffineTransformIdentity;
        [self applyCompactTabSelectionAnimated:NO];
    }];
}

- (void)composerDimScrimTapped {
    [self.panelNav dismissAllInputs];
    [self.commentsController dismissActiveComposer];
    [self setComposerModalActive:NO];
}

- (void)setComposerModalActive:(BOOL)active {
    if (_composerModalActive == active) return;
    _composerModalActive = active;
    NSTimeInterval duration = [BNTheme sharedTheme].reduceMotion ? 0.01 : BNMotionRelease;
    if (active) {
        UIView *composerHost = self.commentsCard.superview ?: self.view;
        self.composerDimScrim.hidden = NO;
        [composerHost insertSubview:self.composerDimScrim belowSubview:self.commentsCard];
        [self updateFloatingBackButtonOrder];
        if (!self.isFullscreen && self.compactVerticalLayout && self.selectedCompactTab == 0 && !self.compactSwiping) {
            self.selectedCompactTab = 1;
            [self applyCompactTabSelectionAnimated:YES];
        }
        [UIView animateWithDuration:duration
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            self.composerDimScrim.alpha = 1.0;
        } completion:nil];
    } else {
        [self updateFloatingBackButtonOrder];
        [UIView animateWithDuration:duration
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            self.composerDimScrim.alpha = 0.0;
        } completion:^(BOOL finished) {
            (void)finished;
            if (!self.composerModalActive) {
                self.composerDimScrim.hidden = YES;
                if (![self hasActiveTextResponderInView:self.view]) {
                    [self becomeFirstResponder];
                }
            }
        }];
    }
}

- (void)syncFloatingBackButtonVisibilityAnimated:(BOOL)animated {
    if (!self.backButton) return;
    if (self.isFullscreen || self.expandedInlineSpace != nil || self.transitioningFullscreen || self.interactiveFullscreen) {
        [self updateFloatingBackButtonOrder];
        return;
    }
    BOOL showFloating = !self.playerControlsVisible || self.playerView.hasPlaybackError;
    if (showFloating) {
        self.backButton.hidden = NO;
        self.backButton.userInteractionEnabled = !self.composerModalActive;
        if (self.composerModalActive && self.composerDimScrim.superview == self.view) {
            [self.view insertSubview:self.backButton belowSubview:self.composerDimScrim];
        } else if (self.activeSheet && self.activeSheet.superview == self.view) {
            [self.view insertSubview:self.backButton belowSubview:self.activeSheet];
        } else {
            [self.view bringSubviewToFront:self.backButton];
        }
        if (animated && ![BNTheme sharedTheme].reduceMotion) {
            [UIView animateWithDuration:BNMotionFade
                                  delay:0
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                             animations:^{
                self.backButton.alpha = 1.0;
            } completion:nil];
        } else {
            self.backButton.alpha = 1.0;
        }
    } else {
        self.backButton.userInteractionEnabled = NO;
        if (animated && ![BNTheme sharedTheme].reduceMotion) {
            [UIView animateWithDuration:BNMotionRelease
                                  delay:0
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                             animations:^{
                self.backButton.alpha = 0.0;
            } completion:^(BOOL finished) {
                (void)finished;
                if (self.playerControlsVisible && !self.playerView.hasPlaybackError) {
                    self.backButton.hidden = YES;
                }
            }];
        } else {
            self.backButton.alpha = 0.0;
            self.backButton.hidden = YES;
        }
    }
}

- (void)updateFloatingBackButtonOrder {
    if (!self.backButton) return;
    if (self.isFullscreen || self.expandedInlineSpace != nil || (self.playerControlsVisible && !self.playerView.hasPlaybackError)) {
        self.backButton.hidden = YES;
        self.backButton.alpha = 0;
        self.backButton.userInteractionEnabled = NO;
        return;
    }
    self.backButton.hidden = NO;
    self.backButton.alpha = 1;
    self.backButton.userInteractionEnabled = !self.composerModalActive;
    if (self.composerModalActive && self.composerDimScrim.superview == self.view) {
        [self.view insertSubview:self.backButton belowSubview:self.composerDimScrim];
    } else if (self.activeSheet && self.activeSheet.superview == self.view) {
        [self.view insertSubview:self.backButton belowSubview:self.activeSheet];
    } else {
        [self.view bringSubviewToFront:self.backButton];
    }
}

- (BOOL)bn_shouldAllowInteractivePopAtPoint:(CGPoint)pointInWindow {
    if (self.expandedInlineSpace != nil || self.animatingInlineSpaceTransition || self.draggingInlineSpaceCollapse) return NO;
    if (self.isFullscreen || self.transitioningFullscreen || self.interactiveFullscreen) return NO;
    if (self.activeSheet && self.activeSheet.superview) return NO;
    if (self.composerModalActive || self.compactSwiping) return NO;
    if (self.panelNav.viewControllers.count > 1 ||
        self.commentsController.showingThread ||
        self.commentsController.showingInlineImage ||
        self.commentsController.showingInlineSearch ||
        [self panelStackHasActiveImageViewer]) {
        return NO;
    }
    CGPoint localPoint = [self.view convertPoint:pointInWindow fromView:nil];
    if (self.compactVerticalLayout) {
        // On the compact Comments tab, rightward swipes flip back to Info rather than popping to Home.
        if (self.selectedCompactTab == 1 && localPoint.y >= CGRectGetMinY(self.compactTabBar.frame)) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)bn_allowsFullWidthInteractivePopAtPoint:(CGPoint)pointInWindow {
    if (![self bn_shouldAllowInteractivePopAtPoint:pointInWindow]) return NO;
    CGPoint localPoint = [self.view convertPoint:pointInWindow fromView:nil];
    // Preserve horizontal seek scrubbing across the entire player surface.
    if (self.playerView && CGRectContainsPoint(self.playerView.frame, localPoint)) {
        return NO;
    }
    UIView *hitView = [self.view hitTest:localPoint withEvent:nil];
    UIView *cursor = hitView;
    while (cursor && cursor != self.view) {
        if ([cursor isKindOfClass:[UISlider class]]) return NO;
        if (([cursor isKindOfClass:[UITextField class]] || [cursor isKindOfClass:[UITextView class]]) &&
            cursor.isFirstResponder) {
            return NO;
        }
        if ([cursor isKindOfClass:[UIScrollView class]] && cursor != self.infoScrollView) {
            UIScrollView *sv = (UIScrollView *)cursor;
            if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 2.0) {
                return NO;
            }
        }
        cursor = cursor.superview;
    }
    return YES;
}

- (BOOL)hasInlineStackSwipeBlockerAtPointInWindow:(CGPoint)pointInWindow {
    if (self.isFullscreen || self.transitioningFullscreen || self.interactiveFullscreen) return YES;
    if (self.activeSheet && self.activeSheet.superview) return YES;
    if (self.composerModalActive || self.compactSwiping) return YES;
    if (self.panelNav.viewControllers.count > 1 ||
        self.commentsController.showingThread ||
        self.commentsController.showingInlineImage ||
        [self panelStackHasActiveImageViewer]) return YES;
    CGPoint localPoint = [self.view convertPoint:pointInWindow fromView:nil];
    if (self.playerView && CGRectContainsPoint(self.playerView.frame, localPoint)) {
        return YES;
    }
    if (self.compactVerticalLayout &&
        self.selectedCompactTab == 1 &&
        localPoint.y >= CGRectGetMinY(self.compactTabBar.frame)) {
        return YES;
    }
    UIView *hitView = [self.view hitTest:localPoint withEvent:nil];
    UIView *cursor = hitView;
    while (cursor && cursor != self.view) {
        if ([cursor isKindOfClass:[UISlider class]]) return YES;
        if (([cursor isKindOfClass:[UITextField class]] || [cursor isKindOfClass:[UITextView class]]) &&
            cursor.isFirstResponder) {
            return YES;
        }
        if ([cursor isKindOfClass:[UIScrollView class]] && cursor != self.infoScrollView) {
            UIScrollView *sv = (UIScrollView *)cursor;
            if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 2.0) {
                return YES;
            }
        }
        cursor = cursor.superview;
    }
    return NO;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!self.interactiveFullscreen && !self.transitioningFullscreen) {
        [self updateAdaptiveLayoutForSize:self.view.bounds.size];
    }
    UIView *fsHost = [self fullscreenHostView];
    self.fullscreenBackdrop.frame = (self.fullscreenBackdrop.superview ?: self.view).bounds;
    self.compactTabIndicator.layer.cornerRadius = CGRectGetHeight(self.compactTabIndicator.bounds) / 2.0;
    self.avatarView.layer.cornerRadius = CGRectGetHeight(self.avatarView.bounds) / 2.0;
    self.followButton.layer.cornerRadius = CGRectGetHeight(self.followButton.bounds) / 2.0;
    self.laterButton.layer.cornerRadius = CGRectGetHeight(self.laterButton.bounds) / 2.0;
    self.descriptionToggle.layer.cornerRadius = CGRectGetHeight(self.descriptionToggle.bounds) / 2.0;
    if (self.bvidCopyChipButton) {
        self.bvidCopyChipButton.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusChip];
    }
    if (!self.commentsCardShadowView.hidden) {
        self.commentsCardShadowView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.commentsCardShadowView.bounds
                                                                                 cornerRadius:[[BNTheme sharedTheme] radius:BNRadiusPanel]].CGPath;
    }
    if (self.collectionFadeMask && self.collectionView) {
        CGRect cvBounds = self.collectionView.bounds;
        if (CGRectGetWidth(cvBounds) > 0 && CGRectGetHeight(cvBounds) > 0) {
            self.collectionFadeMask.frame = cvBounds;
            self.collectionView.layer.mask = (self.collectionView.contentSize.width > CGRectGetWidth(cvBounds) + 4.0) ? self.collectionFadeMask : nil;
        }
    }
    [self measureAndApplyDescriptionIfNeeded];
    [self layoutTagsFlowIfNeeded];
    if (!self.playerView || self.transitioningFullscreen || self.interactiveFullscreen
        || !CGAffineTransformIsIdentity(self.playerView.transform)) {
        return;
    }
    if (self.isFullscreen) {
        self.playerView.frame = fsHost.bounds;
        if (self.inlineMode && self.fullscreenCommentsOpen && self.inlineHostDrawerWidthConstraint) {
            CGFloat drawerW = [self fullscreenDrawerWidthForViewWidth:CGRectGetWidth(fsHost.bounds)];
            self.inlineHostDrawerWidthConstraint.constant = drawerW;
            self.playerView.fullscreenControlsRightInset = drawerW;
        }
    } else {
        self.playerView.frame = [self.view convertRect:self.playerPlaceholder.bounds fromView:self.playerPlaceholder];
    }
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        if (!self.interactiveFullscreen && !self.transitioningFullscreen) {
            [self updateAdaptiveLayoutForSize:size];
            if (self.isFullscreen) {
                UIView *fsHost = [self fullscreenHostView];
                self.playerView.frame = (self.inlineMode && fsHost) ? fsHost.bounds : CGRectMake(0, 0, size.width, size.height);
            } else if (CGAffineTransformIsIdentity(self.playerView.transform)) {
                self.playerView.frame = [self.view convertRect:self.playerPlaceholder.bounds fromView:self.playerPlaceholder];
            }
            [self.playerView layoutIfNeeded];
        }
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        [self updateFloatingBackButtonOrder];
    }];
}

#pragma mark - Data

- (void)populateFromVideo:(BNVideo *)video {
    self.video = video;
    self.commentsTotal = MAX(0, video.replyCount);
    [self updateCompactTabTitles];
    self.titleLabel.attributedText = [self titleAttributedString:video.title ?: @""];
    self.commentsTotal = MAX(self.commentsTotal, video.replyCount);
    [self updateCompactTabTitles];
    [self updateMetadata];
    self.avatarInitialLabel.text = [self initialForName:video.author];
    self.avatarView.image = nil;
    self.avatarInitialLabel.hidden = NO;
    [self loadAvatar:video.authorAvatar];
    [self.playerView setPosterURL:video.cover];
    [self.playerView setMediaTitle:video.title ?: @"" artist:video.author];
    self.social = [BNVideoSocial socialFromSnapshot:@{}
                                          likeCount:video.likeCount
                                          coinCount:video.coinCount
                                      favoriteCount:video.favoriteCount
                                         shareCount:video.shareCount];
    self.social.disliked = [self isBvidLocallyDisliked:video.bvid];
    self.infoExpanded = NO;
    [self applySocialSnapshot:nil];
    if (video.summary.length) [self updateDescription:video.summary];
}

- (void)applyLoadedVideo:(BNVideo *)video generation:(NSInteger)generation {
    CFTimeInterval applyStart = CACurrentMediaTime();
    long long requestedCid = self.video.cid;
    NSInteger requestedResume = self.video.resumeSeconds;
    if (video.resumeSeconds <= 0) video.resumeSeconds = requestedResume;
    // A history item may point at P2/P3. The view response defaults to P1;
    // keep the cid that was actually being watched so the resume seek lands in
    // the right episode.
    if (requestedCid > 0) {
        for (BNVideoPage *page in video.pages) {
            if (page.cid == requestedCid) {
                video.cid = requestedCid;
                break;
            }
        }
    }
    self.video = video;
    self.detailLoaded = YES;
    self.playerView.startPositionSeconds = self.video.resumeSeconds;
    [self configurePlayerParts];

    // Ensure playback playurl is dispatched before secondary requests if not already started in parallel.
    if (self.parallelPlaybackCid <= 0 ||
        self.video.cid != self.parallelPlaybackCid ||
        self.parallelPlaybackFailed) {
        self.parallelPlaybackFailed = NO;
        [self loadPlaybackForGeneration:generation];
    }

    self.titleLabel.attributedText = [self titleAttributedString:video.title ?: @""];
    self.commentsTotal = MAX(self.commentsTotal, video.replyCount);
    [self updateCompactTabTitles];
    [self updateMetadata];
    self.avatarInitialLabel.text = [self initialForName:video.author];
    [self loadAvatar:video.authorAvatar];
    [self.playerView setPosterURL:video.cover];
    [self.playerView setMediaTitle:video.title ?: @"" artist:video.author];
    [self updateDescription:video.summary];
    [self updateInfoExpansionAnimated:NO];
    [self rebuildCollectionSection];
    [self configureCommentsIfNeeded];
    [self loadSocialState];
    [self loadAuthorProfileIfNeededForGeneration:generation];
    [self loadSecondaryMetadataForGeneration:generation];
    if (!self.laterStateReset) {
        self.laterStateReset = YES;
        self.laterAdded = NO;
        char *later = bili_content_reset_later_action(self.video.aid);
        if (later) bili_string_free(later);
        [self updateLaterButton];
    }
    NSString *laterAutotest = self.inlineMode ? nil : BNAutomationAction(@"BN_LATER_AUTOTEST");
    if (laterAutotest.length) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || generation != self.videoGeneration) return;
            if ([laterAutotest isEqualToString:@"add"]) {
                [self laterTapped];
            } else if ([laterAutotest isEqualToString:@"remove"]) {
                self.laterPending = YES;
                [self updateLaterButton];
                [[BNBiliClient sharedClient] setWatchLaterForAid:self.video.aid added:NO completion:^(BNLaterAction *action, NSError *error) {
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self || generation != self.videoGeneration) return;
                    self.laterPending = NO;
                    if (action) self.laterAdded = action.added;
                    [self updateLaterButton];
                    BNTrace(@"later autotest_remove added=%d error=%@", self.laterAdded, error.localizedDescription ?: @"");
                }];
            }
        });
    }
    BNTrace(@"detail perf apply_ms=%.1f collection_eps=%lu pages=%lu bvid=%@",
            (CACurrentMediaTime() - applyStart) * 1000.0,
            (unsigned long)video.collection.episodes.count,
            (unsigned long)video.pages.count,
            video.bvid ?: @"");
    BNTrace(@"detail_loaded bvid=%@ parts=%lu", video.bvid ?: @"", (unsigned long)video.pages.count);
}

- (void)updateMetadata {
    BNTheme *theme = [BNTheme sharedTheme];
    self.metaPlayCountLabel.text = BNFormatCount(MAX(0, self.video.playCount));
    self.metaDanmakuCountLabel.text = BNFormatCount(MAX(0, self.video.danmakuCount));
    NSString *date = self.video.publishedAt > 0 ? BNFormatVideoDateTime(self.video.publishedAt) : @"";
    self.metaDateLabel.text = date;
    self.metaDateLabel.hidden = (date.length == 0);
    self.metaWatchingLabel.text = self.onlineWatchersText ?: @"";
    self.metaWatchingGroup.hidden = (self.onlineWatchersText.length == 0);
    self.authorLabel.text = self.video.author.length ? self.video.author : @"UP主";
    self.authorLabel.textColor = self.video.authorVip
        ? [theme color:BNColorRoleAccentText]
        : [theme color:BNColorRoleTextPrimary];
    if (self.video.bvid.length) {
        [self.bvidCopyChipButton setTitle:self.video.bvid forState:UIControlStateNormal];
        self.bvidCopyChipButton.hidden = NO;
    } else {
        self.bvidCopyChipButton.hidden = YES;
    }
    if (self.video.copyright == 1) {
        self.copyrightNoticeLabel.text = @"未经作者授权禁止转载";
    } else if (self.video.copyright == 2) {
        self.copyrightNoticeLabel.text = @"转载视频";
    } else {
        self.copyrightNoticeLabel.text = @"";
    }
    self.metaLabel.text = [NSString stringWithFormat:@"%@播放 · %@弹幕",
                           self.metaPlayCountLabel.text ?: @"0",
                           self.metaDanmakuCountLabel.text ?: @"0"];
}

- (NSAttributedString *)titleAttributedString:(NSString *)title {
    BNTheme *theme = [BNTheme sharedTheme];
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.lineSpacing = [theme lineSpacing:BNTextRoleDetailTitle];
    paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
    return [[NSAttributedString alloc] initWithString:title ?: @"" attributes:@{
        NSFontAttributeName: [theme font:BNTextRoleDetailTitle],
        NSForegroundColorAttributeName: [theme color:BNColorRoleTextPrimary],
        NSParagraphStyleAttributeName: paragraph,
    }];
}

- (NSAttributedString *)descriptionAttributedStringForText:(NSString *)text placeholder:(BOOL)placeholder {
    BNTheme *theme = [BNTheme sharedTheme];
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.lineSpacing = [theme lineSpacing:BNTextRoleBody];
    return [[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: [theme font:BNTextRoleBody],
        NSForegroundColorAttributeName: placeholder ? [theme color:BNColorRoleTextTertiary] : [theme color:BNColorRoleTextSecondary],
        NSParagraphStyleAttributeName: paragraph,
    }];
}

- (void)measureDescriptionForWidth:(CGFloat)width
                   collapsedHeight:(CGFloat *)collapsedHeight
                        fullHeight:(CGFloat *)fullHeight
                         truncated:(BOOL *)truncated {
    NSAttributedString *text = self.descriptionTextView.attributedText;
    if (!text.length || width < 8) {
        if (collapsedHeight) *collapsedHeight = 0;
        if (fullHeight) *fullHeight = 0;
        if (truncated) *truncated = NO;
        return;
    }
    NSTextStorage *storage = [[NSTextStorage alloc] initWithAttributedString:text];
    NSLayoutManager *manager = [NSLayoutManager new];
    [storage addLayoutManager:manager];
    NSTextContainer *container = [[NSTextContainer alloc] initWithSize:CGSizeMake(width, CGFLOAT_MAX)];
    container.lineFragmentPadding = 0;
    container.maximumNumberOfLines = 0;
    container.lineBreakMode = NSLineBreakByWordWrapping;
    [manager addTextContainer:container];
    [manager ensureLayoutForTextContainer:container];
    NSRange allGlyphs = [manager glyphRangeForTextContainer:container];
    __block NSInteger lines = 0;
    __block CGFloat fourthMaxY = 0;
    [manager enumerateLineFragmentsForGlyphRange:allGlyphs
                                      usingBlock:^(CGRect rect, CGRect usedRect, NSTextContainer *tc, NSRange glyphRange, BOOL *stop) {
        lines += 1;
        if (lines <= 4) fourthMaxY = CGRectGetMaxY(usedRect);
    }];
    CGFloat total = ceil(CGRectGetHeight([manager usedRectForTextContainer:container]));
    BOOL isTruncated = lines > 4;
    if (fullHeight) *fullHeight = total;
    if (collapsedHeight) *collapsedHeight = isTruncated ? ceil(fourthMaxY) : total;
    if (truncated) *truncated = isTruncated;
}

- (void)updateDescription:(NSString *)text {
    NSString *clean = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    self.descriptionFullText = clean.length ? clean : @"暂无简介";
    self.descriptionMeasuredWidth = 0;
    self.descriptionNeedsMeasurement = YES;
    BOOL placeholder = clean.length == 0;
    self.descriptionTextView.attributedText = [self descriptionAttributedStringForText:self.descriptionFullText placeholder:placeholder];
    self.descriptionTextView.linkTextAttributes = @{
        NSForegroundColorAttributeName: [[BNTheme sharedTheme] color:BNColorRoleAccentText],
    };
    self.descriptionTextView.textContainer.maximumNumberOfLines = 0;
    self.descriptionTextView.textContainer.lineBreakMode = NSLineBreakByWordWrapping;
    self.descriptionTextView.scrollEnabled = NO;
    [self measureAndApplyDescriptionIfNeeded];
    [self.view setNeedsLayout];
}

- (void)updateDescriptionToggleTitle {
    self.descriptionExpanded = self.infoExpanded;
}

- (void)measureAndApplyDescriptionIfNeeded {
    if (!self.descriptionFullText.length) {
        if (self.introDescriptionHeightConstraint) self.introDescriptionHeightConstraint.constant = 0;
        return;
    }
    CGFloat width = CGRectGetWidth(self.descriptionTextView.bounds);
    if (width < 8) width = CGRectGetWidth(self.infoBodyView.bounds);
    if (width < 8) return;
    if (!self.descriptionNeedsMeasurement && fabs(width - self.descriptionMeasuredWidth) < 0.5) return;
    self.descriptionNeedsMeasurement = NO;
    self.descriptionMeasuredWidth = width;
    CGFloat full = 0;
    [self measureDescriptionForWidth:width collapsedHeight:NULL fullHeight:&full truncated:NULL];
    self.introDescriptionHeightConstraint.constant = MAX(18.0, ceil(full));
}

- (void)copyBvidTapped {
    if (!self.video.bvid.length) return;
    [UIPasteboard generalPasteboard].string = self.video.bvid;
    BNShowToast(@"已复制 BV 号", NO);
}

- (void)toggleInfoExpanded {
    self.infoExpanded = !self.infoExpanded;
    [self updateInfoExpansionAnimated:YES];
    BNTrace(@"detail info_expanded=%d", self.infoExpanded);
}

- (void)updateInfoExpansionAnimated:(BOOL)animated {
    BOOL expanded = self.infoExpanded;
    self.descriptionExpanded = expanded;
    self.titleLabel.numberOfLines = expanded ? 0 : 2;
    if (expanded) {
        self.introExpandContainer.hidden = NO;
        self.descriptionNeedsMeasurement = YES;
        self.tagsFlowMeasuredWidth = 0;
        [self measureAndApplyDescriptionIfNeeded];
        [self layoutTagsFlowIfNeeded];
    }
    self.introHeightZeroConstraint.active = !expanded;
    self.introTopConstraint.constant = expanded ? 10.0 : 0.0;
    CGAffineTransform chevronTransform = expanded ? CGAffineTransformMakeRotation(M_PI) : CGAffineTransformIdentity;
    if (!animated || [BNTheme sharedTheme].reduceMotion || self.view.window == nil) {
        self.titleChevronButton.transform = chevronTransform;
        if (!expanded) self.introExpandContainer.hidden = YES;
        return;
    }
    [self.infoScrollView layoutIfNeeded];
    [UIView animateWithDuration:BNMotionFade
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self.titleChevronButton.transform = chevronTransform;
        [self.infoScrollView layoutIfNeeded];
    } completion:^(BOOL finished) {
        (void)finished;
        if (!self.infoExpanded) {
            self.introExpandContainer.hidden = YES;
        }
    }];
}

- (void)descriptionToggleTapped {
    [self toggleInfoExpanded];
}

- (NSString *)initialForName:(NSString *)name {
    if (!name.length) return @"UP";
    return [name substringToIndex:1];
}

- (void)loadAvatar:(NSString *)url {
    if (!url.length) return;
    self.avatarGeneration += 1;
    NSInteger generation = self.avatarGeneration;
    __weak typeof(self) weakSelf = self;
    [[BNImageLoader sharedLoader] loadAvatarAtURL:url targetWidth:84 completion:^(UIImage *image) {
        if (!image || generation != weakSelf.avatarGeneration) return;
        weakSelf.avatarView.image = image;
        weakSelf.avatarInitialLabel.hidden = YES;
    }];
}

#pragma mark - Social

- (void)applySocialSnapshot:(NSDictionary *)snapshot {
    BNVideoSocial *social = self.social ?: [BNVideoSocial socialFromSnapshot:@{} likeCount:0];
    if (snapshot) [social applySnapshot:snapshot];
    social.disliked = [self isBvidLocallyDisliked:self.video.bvid];
    if (social.liked && social.disliked) {
        [self setBvid:self.video.bvid locallyDisliked:NO];
        social.disliked = NO;
    }
    self.social = social;
    [self.actionBar applySocial:social];
    [self updateAuthorStatsLabel];
    [self updateFollowButton];
    [self.view setNeedsLayout];
}

- (void)updateAuthorStatsLabel {
    long long fans = MAX(self.social.followers, 0);
    long long vids = MAX(self.video.authorVideoCount, 0);
    if (fans > 0 && vids > 0) {
        self.fansLabel.text = [NSString stringWithFormat:@"%@粉丝   %lld视频", BNFormatCount(fans), vids];
        self.fansLabel.hidden = NO;
    } else if (fans > 0) {
        self.fansLabel.text = [NSString stringWithFormat:@"%@粉丝", BNFormatCount(fans)];
        self.fansLabel.hidden = NO;
    } else if (vids > 0) {
        self.fansLabel.text = [NSString stringWithFormat:@"%lld视频", vids];
        self.fansLabel.hidden = NO;
    } else {
        self.fansLabel.text = @"";
        self.fansLabel.hidden = YES;
    }
}

- (void)loadAuthorProfileIfNeededForGeneration:(NSInteger)generation {
    long long mid = self.video.authorMid;
    if (mid <= 0) return;
    if (self.video.authorVideoCount > 0 && self.social.followers > 0) return;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchUserSpaceProfileForMid:mid completion:^(BNUserProfile *profile, NSError *error) {
        (void)error;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.videoGeneration || !profile) return;
        if (profile.followers > 0 && self.social.followers <= 0) {
            self.social.followers = profile.followers;
        }
        if (profile.videos > 0) {
            self.video.authorVideoCount = profile.videos;
        }
        if (profile.vipStatus > 0) {
            self.video.authorVip = YES;
        }
        [self updateMetadata];
        [self updateAuthorStatsLabel];
    }];
}

- (void)loadSocialState {
    if (self.socialLoading || self.video.aid <= 0) return;
    self.socialLoading = YES;
    long long aid = self.video.aid;
    NSInteger generation = self.videoGeneration;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] loadSocialStateForBvid:self.video.bvid
                                                    aid:aid
                                                    mid:self.video.authorMid
                                              likeCount:self.video.likeCount
                                              coinCount:self.video.coinCount
                                          favoriteCount:self.video.favoriteCount
                                             shareCount:self.video.shareCount
                                             completion:^(NSDictionary *snapshot, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.videoGeneration) return;
        self.socialLoading = NO;
        if (snapshot) [self applySocialSnapshot:snapshot];
        if (error) BNTrace(@"social state_error message=%@", error.localizedDescription);
        BNTrace(@"social state csrf=%d liked=%d fav=%d follow=%d coin=%lld followers=%lld",
              bili_session_has_csrf(), self.social.liked, self.social.favorited, self.social.followed,
              self.social.coinGiven, self.social.followers);
        [self runSocialAutotestIfNeeded];
    }];
}

- (void)updateFollowButton {
    BOOL followed = self.social.followed;
    BOOL pending = self.social.followPending;
    BNTheme *theme = [BNTheme sharedTheme];
    [self.followButton setTitle:followed ? @"已关注" : @" 关注" forState:UIControlStateNormal];
    if (followed) {
        [self.followButton setImage:nil forState:UIControlStateNormal];
        self.followButton.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 14);
    } else {
        UIImage *plusImg = [theme iconNamed:@"plus" size:14 filled:NO];
        [self.followButton setImage:plusImg forState:UIControlStateNormal];
        self.followButton.tintColor = [theme color:BNColorRoleOnAccent];
        self.followButton.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 14);
    }
    self.followButton.enabled = !pending;
    self.followButton.alpha = pending ? 0.55 : 1.0;
    self.followButton.backgroundColor = followed
        ? [theme color:BNColorRoleControlFill] : [theme color:BNColorRoleAccent];
    [self.followButton setTitleColor:followed
        ? [theme color:BNColorRoleTextSecondary] : [theme color:BNColorRoleOnAccent]
                             forState:UIControlStateNormal];
    self.followButton.accessibilityLabel = followed ? @"取消关注作者" : @"关注作者";
}

- (void)handleSocialAction:(BNSocialAction)action {
    switch (action) {
        case BNSocialActionLike: [self likeTapped]; break;
        case BNSocialActionDislike: [self dislikeTapped]; break;
        case BNSocialActionCoin: [self coinTapped]; break;
        case BNSocialActionFavorite: [self favoriteTapped]; break;
        case BNSocialActionShare: [self shareTapped]; break;
    }
}

- (BOOL)ensureLoggedInForInteraction {
    if ([BNAccountSession sharedSession].loggedIn) return YES;
    [self presentLoginForInteraction];
    return NO;
}

- (BOOL)isBvidLocallyDisliked:(nullable NSString *)bvid {
    if (!bvid.length) return NO;
    NSArray *list = [[NSUserDefaults standardUserDefaults] arrayForKey:BNDislikedBvidsDefaultsKey];
    if (![list isKindOfClass:NSArray.class]) return NO;
    return [list containsObject:bvid];
}

- (void)setBvid:(nullable NSString *)bvid locallyDisliked:(BOOL)disliked {
    if (!bvid.length) return;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSArray *existing = [defaults arrayForKey:BNDislikedBvidsDefaultsKey];
    NSMutableArray *list = [existing isKindOfClass:NSArray.class] ? [existing mutableCopy] : [NSMutableArray array];
    [list removeObject:bvid];
    if (disliked) {
        [list addObject:bvid];
        while (list.count > BNDislikedBvidsMaxCount) {
            [list removeObjectAtIndex:0];
        }
    }
    [defaults setObject:list.copy forKey:BNDislikedBvidsDefaultsKey];
}

- (void)dislikeTapped {
    BOOL nextDisliked = !self.social.disliked;
    [self setBvid:self.video.bvid locallyDisliked:nextDisliked];
    self.social.disliked = nextDisliked;
    [self.actionBar applySocial:self.social];
    if (nextDisliked && self.social.liked && [BNAccountSession sharedSession].loggedIn && !self.social.likePending) {
        __weak typeof(self) weakSelf = self;
        [[BNBiliClient sharedClient] toggleLikeForBvid:self.video.bvid desired:NO completion:^(NSDictionary *snapshot, NSError *error) {
            (void)error;
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            if (snapshot) [self applySocialSnapshot:snapshot];
        }];
    }
    BNShowToast(nextDisliked ? @"已标记不喜欢" : @"已取消不喜欢", NO);
}

- (void)likeTapped {
    BOOL desired = !self.social.liked;
    if (desired && self.social.disliked) {
        [self setBvid:self.video.bvid locallyDisliked:NO];
        self.social.disliked = NO;
        [self.actionBar applySocial:self.social];
    }
    [self setLikeDesired:desired];
}

- (void)tripleTapped {
    if (![self ensureLoggedInForInteraction]) return;
    if (self.social.likePending || self.social.coinPending || self.social.favoritePending) return;
    if (self.social.liked && self.social.coinGiven > 0 && self.social.favorited) {
        BNShowToast(@"已完成点赞、投币和收藏", NO);
        return;
    }
    NSInteger generation = self.videoGeneration;
    BNTrace(@"social triple_begin bvid=%@", self.video.bvid);
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] sendTripleForBvid:self.video.bvid completion:^(NSDictionary *snapshot, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.videoGeneration) return;
        if (snapshot) [self applySocialSnapshot:snapshot];
        BNTrace(@"social triple_result error=%@", error.localizedDescription ?: @"");
        if (error) {
            BNShowToast(error.localizedDescription ?: @"三连未能全部完成", YES);
            if ([self isLoginError:error]) [self presentLoginForInteraction];
            return;
        }
        [self setBvid:self.video.bvid locallyDisliked:NO];
        self.social.disliked = NO;
        [self.actionBar applySocial:self.social];
        BNShowToast(@"一键三连成功", NO);
    }];
}

- (void)setLikeDesired:(BOOL)desired {
    if (![self ensureLoggedInForInteraction] || self.social.likePending) return;
    if (self.social.liked == desired) return;
    BNTrace(@"social like_begin desired=%d", desired);
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] toggleLikeForBvid:self.video.bvid desired:desired completion:^(NSDictionary *snapshot, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (snapshot) [self applySocialSnapshot:snapshot];
        BNTrace(@"social like_result desired=%d error=%@", desired, error.localizedDescription ?: @"");
        if (error) {
            BNShowToast(error.localizedDescription, YES);
            if ([self isLoginError:error]) [self presentLoginForInteraction];
        }
    }];
}

- (void)followTapped {
    [self setFollowDesired:!self.social.followed];
}

- (void)setFollowDesired:(BOOL)desired {
    if (![self ensureLoggedInForInteraction] || self.social.followPending) return;
    if (self.social.followed == desired) return;
    BNTrace(@"social follow_begin desired=%d mid=%lld", desired, self.video.authorMid);
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] toggleFollowForBvid:self.video.bvid mid:self.video.authorMid desired:desired completion:^(NSDictionary *snapshot, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (snapshot) [self applySocialSnapshot:snapshot];
        BNTrace(@"social follow_result desired=%d error=%@", desired, error.localizedDescription ?: @"");
        if (error) {
            BNShowToast(error.localizedDescription, YES);
            if ([self isLoginError:error]) [self presentLoginForInteraction];
        }
    }];
}

- (BOOL)isLoginError:(NSError *)error {
    NSString *message = error.localizedDescription ?: @"";
    return [message containsString:@"登录"] || error.code == -101;
}

- (BNInteractionSheet *)presentCoinSheetWithRemaining:(long long)remaining previewOnly:(BOOL)previewOnly {
    NSArray<BNSheetRow *> *rows = @[
        [BNSheetRow rowWithTitle:@"1 个硬币"
                        subtitle:@"22娘"
                      identifier:1
                        selected:NO
                         enabled:YES],
        [BNSheetRow rowWithTitle:@"2 个硬币"
                        subtitle:(remaining >= 2 ? @"22娘" : @"已投 1 枚")
                      identifier:2
                        selected:NO
                         enabled:(remaining >= 2)],
    ];
    BNInteractionSheet *sheet = [[BNInteractionSheet alloc] initWithTitle:@"投币"
                                                                message:nil
                                                                   rows:rows
                                                                   mode:BNSheetModeCoin
                                                           confirmTitle:@"确认投币"];
    sheet.coinBalance = [BNAccountSession sharedSession].hasCoinBalance ? [BNAccountSession sharedSession].coinBalance : -1.0;
    sheet.coinLikeSelected = YES;
    self.activeSheet = sheet;
    __weak typeof(self) weakSelf = self;
    __weak BNInteractionSheet *weakSheet = sheet;
    sheet.dismissHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self && self.activeSheet == weakSheet) {
            self.activeSheet = nil;
            [self updateFloatingBackButtonOrder];
        }
    };
    sheet.coinConfirmHandler = ^(NSInteger coinCount, BOOL alsoLike) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [weakSheet dismiss];
        if (self.activeSheet == weakSheet) self.activeSheet = nil;
        [self updateFloatingBackButtonOrder];
        if (previewOnly) return;
        [self submitCoin:(long long)coinCount];
        if (alsoLike && !self.social.liked && !self.social.likePending) {
            [self setLikeDesired:YES];
        }
    };
    sheet.confirmHandler = ^(NSArray<NSNumber *> *selected) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [weakSheet dismiss];
        if (self.activeSheet == weakSheet) self.activeSheet = nil;
        [self updateFloatingBackButtonOrder];
        if (previewOnly || selected.count == 0) return;
        NSInteger index = selected.firstObject.integerValue;
        long long count = (index >= 0 && index < (NSInteger)rows.count) ? rows[index].identifier : 1;
        [self submitCoin:count];
    };
    [sheet showInView:(self.fullscreenCommentsOpen && self.inlineMode ? ([self fullscreenHostView] ?: self.view) : self.view) drawerAnchorView:self.commentsCard];
    [self updateFloatingBackButtonOrder];
    return sheet;
}

- (void)coinTapped {
    if (![self ensureLoggedInForInteraction] || self.social.coinPending) return;
    long long remaining = self.social.coinLimit - self.social.coinGiven;
    if (remaining <= 0) {
        BNShowToast(@"该视频已投满硬币", YES);
        return;
    }
    [self presentCoinSheetWithRemaining:remaining previewOnly:NO];
}

- (void)submitCoin:(long long)count {
    BNTrace(@"social coin_submit count=%lld", count);
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] sendCoinForBvid:self.video.bvid multiply:count completion:^(NSDictionary *snapshot, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (snapshot) [self applySocialSnapshot:snapshot];
        BNTrace(@"social coin_result count=%lld error=%@", count, error.localizedDescription ?: @"");
        if (error) BNShowToast(error.localizedDescription, YES);
    }];
}

- (void)favoriteTapped {
    if (![self ensureLoggedInForInteraction] || self.social.favoritePending) return;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchFavFoldersForMid:[BNAccountSession sharedSession].mid aid:self.video.aid completion:^(NSArray<NSDictionary *> *items, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSArray<BNFavFolder *> *folders = [BNFavFolder foldersFromArray:items];
        if (error || folders.count == 0) {
            BNShowToast(error.localizedDescription ?: @"没有可用的收藏夹", YES);
            return;
        }
        NSMutableArray<NSNumber *> *selected = [NSMutableArray array];
        for (BNFavFolder *folder in folders) {
            if (folder.known && folder.selected) [selected addObject:@(folder.folderId)];
        }
        [self showFavoriteSheetWithFolders:folders initialIds:selected];
    }];
}

- (void)showFavoriteSheetWithFolders:(NSArray<BNFavFolder *> *)folders initialIds:(NSArray<NSNumber *> *)initialIds {
    NSMutableArray<BNSheetRow *> *rows = [NSMutableArray array];
    for (BNFavFolder *folder in folders) {
        BOOL selected = [initialIds containsObject:@(folder.folderId)];
        NSString *subtitle = [NSString stringWithFormat:@"%@ 个内容", BNFormatCount(folder.mediaCount)];
        [rows addObject:[BNSheetRow rowWithTitle:folder.title subtitle:subtitle identifier:folder.folderId selected:selected enabled:YES]];
    }
    BOOL anyKnown = NO;
    for (BNFavFolder *folder in folders) {
        if (folder.known) { anyKnown = YES; break; }
    }
    NSString *message = (self.social.favorited && !anyKnown) ? @"取消请前往收藏夹页面" : @"";
    BNInteractionSheet *sheet = [[BNInteractionSheet alloc] initWithTitle:@"收藏" message:message rows:rows mode:BNSheetModeMultiple confirmTitle:@"确定"];
    self.activeSheet = sheet;
    __weak typeof(self) weakSelf = self;
    __weak BNInteractionSheet *weakSheet = sheet;
    sheet.dismissHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self && self.activeSheet == weakSheet) {
            self.activeSheet = nil;
            [self updateFloatingBackButtonOrder];
        }
    };
    sheet.confirmHandler = ^(NSArray<NSNumber *> *selected) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSMutableArray<NSNumber *> *add = [NSMutableArray array];
        NSMutableArray<NSNumber *> *del = [NSMutableArray array];
        NSMutableSet<NSNumber *> *selectedIds = [NSMutableSet set];
        for (NSNumber *index in selected) {
            long long folderId = rows[index.integerValue].identifier;
            [selectedIds addObject:@(folderId)];
            if (![initialIds containsObject:@(folderId)]) [add addObject:@(folderId)];
        }
        for (NSNumber *folderId in initialIds) {
            if (![selectedIds containsObject:folderId]) [del addObject:folderId];
        }
        // Never guess the current folder. Without a server-reported state a
        // deselect-all must not fan out into deleting from every folder.
        if (self.social.favorited && del.count == 0 && add.count == 0) {
            [weakSheet dismiss];
            if (self.activeSheet == weakSheet) self.activeSheet = nil;
            [self updateFloatingBackButtonOrder];
            BNShowToast(anyKnown ? @"收藏夹状态没有变化" : @"无法确定所属收藏夹，请到收藏夹页面取消", YES);
            return;
        }
        if (add.count == 0 && del.count == 0) {
            [weakSheet dismiss];
            if (self.activeSheet == weakSheet) self.activeSheet = nil;
            [self updateFloatingBackButtonOrder];
            return;
        }
        NSString *addText = [[add valueForKey:@"stringValue"] componentsJoinedByString:@","];
        NSString *delText = [[del valueForKey:@"stringValue"] componentsJoinedByString:@","];
        [weakSheet dismiss];
        if (self.activeSheet == weakSheet) self.activeSheet = nil;
        [self updateFloatingBackButtonOrder];
        [self submitFavoriteAdd:addText remove:delText hasSelection:selectedIds.count > 0];
    };
    [sheet showInView:(self.fullscreenCommentsOpen && self.inlineMode ? ([self fullscreenHostView] ?: self.view) : self.view) drawerAnchorView:self.commentsCard];
    [self updateFloatingBackButtonOrder];
}

- (void)submitFavoriteAdd:(NSString *)add remove:(NSString *)del hasSelection:(BOOL)hasSelection {
    BNTrace(@"social favorite_submit add=%lu del=%lu", (unsigned long)add.length, (unsigned long)del.length);
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] sendFavoriteForBvid:self.video.bvid aid:self.video.aid add:add remove:del completion:^(NSDictionary *snapshot, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (snapshot) [self applySocialSnapshot:snapshot];
        BNTrace(@"social favorite_result add=%lu del=%lu error=%@", (unsigned long)add.length, (unsigned long)del.length, error.localizedDescription ?: @"");
        if (error) {
            BNShowToast(error.localizedDescription, YES);
        } else {
            [[NSNotificationCenter defaultCenter] postNotificationName:BNFavoriteDidChangeNotification object:self];
        }
    }];
}

- (void)laterTapped {
    if (![self ensureLoggedInForInteraction] || self.laterPending) return;
    BOOL desired = !self.laterAdded;
    self.laterPending = YES;
    [self updateLaterButton];
    BNTrace(@"later begin aid=%lld desired=%d", self.video.aid, desired);
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] setWatchLaterForAid:self.video.aid added:desired completion:^(BNLaterAction *action, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.laterPending = NO;
        if (action) self.laterAdded = action.added;
        [self updateLaterButton];
        BNTrace(@"later result desired=%d added=%d error=%@", desired, self.laterAdded, error.localizedDescription ?: @"");
        if (error) {
            BNShowToast(error.localizedDescription, YES);
        } else {
            BNShowToast(self.laterAdded ? @"已加入稍后再看" : @"已移出稍后再看", NO);
        }
    }];
}

- (void)updateLaterButton {
    if (!self.laterButton) return;
    self.laterButton.enabled = !self.laterPending;
    self.laterButton.alpha = self.laterPending ? 0.55 : 1.0;
    [self.laterButton setTitle:self.laterAdded ? @"已加入" : @"稍后再看" forState:UIControlStateNormal];
    self.laterButton.accessibilityLabel = self.laterAdded ? @"从稍后再看移除" : @"添加到稍后再看";
    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *tint = self.laterAdded ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextSecondary];
    UIImage *laterIcon = [theme iconNamed:(self.laterAdded ? @"check" : @"clock") size:BNIconSizeSmall filled:NO];
    [self.laterButton setImage:[laterIcon imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
    self.laterButton.tintColor = tint;
    self.laterButton.titleLabel.font = [theme font:BNTextRoleButton];
    self.laterButton.backgroundColor = self.laterAdded
        ? [theme color:BNColorRoleAccentSoft] : [theme color:BNColorRoleControlFill];
    [self.laterButton setTitleColor:tint forState:UIControlStateNormal];
}

- (void)shareTapped {
    NSString *laterTitle = self.laterAdded ? @"移出稍后再看" : @"加入稍后再看";
    NSArray *rows = @[
        [BNSheetRow rowWithTitle:@"复制视频链接" subtitle:@"" identifier:1 selected:NO enabled:YES],
        [BNSheetRow rowWithTitle:@"系统分享" subtitle:@"" identifier:2 selected:NO enabled:YES],
        [BNSheetRow rowWithTitle:laterTitle subtitle:@"" identifier:3 selected:NO enabled:YES],
    ];
    BNInteractionSheet *sheet = [[BNInteractionSheet alloc] initWithTitle:@"分享" message:@"" rows:rows mode:BNSheetModeImmediate confirmTitle:@""];
    self.activeSheet = sheet;
    __weak typeof(self) weakSelf = self;
    __weak BNInteractionSheet *weakSheet = sheet;
    sheet.dismissHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self && self.activeSheet == weakSheet) self.activeSheet = nil;
    };
    sheet.rowHandler = ^(NSInteger index) {
        [weakSheet dismiss];
        weakSelf.activeSheet = nil;
        if (index == 0) [weakSelf copyShareLink];
        else if (index == 1) [weakSelf presentSystemShare];
        else [weakSelf laterTapped];
    };
    [sheet showInView:self.view];
}

- (NSString *)shareURLString {
    NSInteger page = 1;
    for (BNVideoPage *candidate in self.video.pages) {
        if (candidate.cid == self.video.cid) page = candidate.page;
    }
    NSString *url = [NSString stringWithFormat:@"https://www.bilibili.com/video/%@", self.video.bvid];
    if (page > 1) url = [url stringByAppendingFormat:@"?p=%ld", (long)page];
    return url;
}

- (void)copyShareLink {
    NSString *link = [self shareURLString];
    UIPasteboard.generalPasteboard.string = link;
    BNTrace(@"social share_copy url=%@", link);
    BNShowToast(@"链接已复制", NO);
}

- (void)presentSystemShare {
    NSURL *url = [NSURL URLWithString:[self shareURLString]];
    if (!url) return;
    UIActivityViewController *controller = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    controller.popoverPresentationController.sourceView = self.view;
    controller.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:controller animated:YES completion:nil];
    BNTrace(@"social share_system");
}

- (void)presentCoinSheetPreviewForTesting {
    if (!BNAutomationEnabled()) return;
    if (self.activeSheet && self.activeSheet.superview) return;
    // Pure UI inspection hook: never submits a real coin request.
    BNInteractionSheet *sheet = [self presentCoinSheetWithRemaining:2 previewOnly:YES];
    NSString *demoStage = BNAutomationValue(@"BN_COIN_DEMO_STAGE");
    if ([demoStage isEqualToString:@"1"]) {
        [sheet selectCoinOptionAtIndex:0 armed:YES];
    } else if ([demoStage isEqualToString:@"2"]) {
        [sheet selectCoinOptionAtIndex:1 armed:YES];
#if BN_AUTOMATION
    } else if ([demoStage isEqualToString:@"drag_mid"]) {
        [sheet applyCoinDragPreviewProgress:0.55];
    } else if ([demoStage isEqualToString:@"drag_peak"]) {
        [sheet applyCoinDragPreviewProgress:1.0];
#endif
    }
    BNTrace(@"social open_sheet_preview=coin stage=%@", demoStage.length ? demoStage : @"default");
}

- (void)presentFavoriteSheetPreviewForTesting {
    if (!BNAutomationEnabled()) return;
    if (self.activeSheet && self.activeSheet.superview) return;
    // Pure UI inspection hook: reads folder list or displays fallback preview rows,
    // never calls submitFavoriteAdd:remove:hasSelection:.
    __weak typeof(self) weakSelf = self;
    void (^presentPreview)(NSArray<BNFavFolder *> *, NSArray<NSNumber *> *) = ^(NSArray<BNFavFolder *> *folders, NSArray<NSNumber *> *initialIds) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.playerTornDown) return;
        if (self.activeSheet && self.activeSheet.superview) return;
        NSMutableArray<BNSheetRow *> *rows = [NSMutableArray array];
        for (BNFavFolder *folder in folders) {
            BOOL selected = [initialIds containsObject:@(folder.folderId)];
            NSString *subtitle = [NSString stringWithFormat:@"%@ 个内容", BNFormatCount(folder.mediaCount)];
            [rows addObject:[BNSheetRow rowWithTitle:folder.title subtitle:subtitle identifier:folder.folderId selected:selected enabled:YES]];
        }
        BNInteractionSheet *sheet = [[BNInteractionSheet alloc] initWithTitle:@"收藏"
                                                                    message:@""
                                                                       rows:rows
                                                                       mode:BNSheetModeMultiple
                                                               confirmTitle:@"确定"];
        self.activeSheet = sheet;
        __weak BNInteractionSheet *weakSheet = sheet;
        sheet.dismissHandler = ^{
            __strong typeof(weakSelf) inner = weakSelf;
            if (inner && inner.activeSheet == weakSheet) {
                inner.activeSheet = nil;
                [inner updateFloatingBackButtonOrder];
            }
        };
        sheet.confirmHandler = ^(NSArray<NSNumber *> *selected) {
            (void)selected;
            __strong typeof(weakSelf) inner = weakSelf;
            [weakSheet dismiss];
            if (inner && inner.activeSheet == weakSheet) {
                inner.activeSheet = nil;
                [inner updateFloatingBackButtonOrder];
            }
        };
        [sheet showInView:(self.fullscreenCommentsOpen && self.inlineMode ? ([self fullscreenHostView] ?: self.view) : self.view) drawerAnchorView:self.commentsCard];
        [self updateFloatingBackButtonOrder];
        BNTrace(@"social open_sheet_preview=favorite rows=%lu", (unsigned long)rows.count);
    };

    NSArray<BNFavFolder *> *(^fallbackFolders)(void) = ^{
        BNFavFolder *f1 = [BNFavFolder new];
        f1.folderId = 1; f1.title = @"默认收藏夹"; f1.mediaCount = 128; f1.known = YES; f1.selected = YES;
        BNFavFolder *f2 = [BNFavFolder new];
        f2.folderId = 2; f2.title = @"稍后再学"; f2.mediaCount = 34; f2.known = YES; f2.selected = NO;
        BNFavFolder *f3 = [BNFavFolder new];
        f3.folderId = 3; f3.title = @"精选视频"; f3.mediaCount = 19; f3.known = YES; f3.selected = NO;
        return @[f1, f2, f3];
    };

    if ([BNAccountSession sharedSession].loggedIn && self.video.aid > 0) {
        [[BNBiliClient sharedClient] fetchFavFoldersForMid:[BNAccountSession sharedSession].mid
                                                       aid:self.video.aid
                                                completion:^(NSArray<NSDictionary *> *items, NSError *error) {
            NSArray<BNFavFolder *> *folders = [BNFavFolder foldersFromArray:items];
            if (!error && folders.count > 0) {
                NSMutableArray<NSNumber *> *selected = [NSMutableArray array];
                for (BNFavFolder *folder in folders) {
                    if (folder.known && folder.selected) [selected addObject:@(folder.folderId)];
                }
                presentPreview(folders, selected);
                return;
            }
            presentPreview(fallbackFolders(), @[@1]);
        }];
    } else {
        presentPreview(fallbackFolders(), @[@1]);
    }
}

- (void)scheduleDetailAutomationIfNeeded {
    if (self.inlineMode) return;
    NSString *triplePreview = BNAutomationAction(@"BN_AUTO_TRIPLE_PREVIEW");
    NSString *openSheet = BNAutomationAction(@"BN_OPEN_SHEET");
    NSString *autoPinch = BNAutomationAction(@"BN_AUTO_PINCH");
    NSString *autoCoinDismiss = BNAutomationAction(@"BN_AUTO_COIN_DISMISS");
    NSString *autoSheetDismiss = BNAutomationAction(@"BN_AUTO_SHEET_DISMISS");
    NSString *autoOpenAuthor = BNAutomationAction(@"BN_AUTO_OPEN_AUTHOR");
    NSString *autoBackEarly = BNAutomationAction(@"BN_AUTO_BACK_EARLY");
    BOOL autoFullscreenComments = NO;
#if BN_AUTOMATION
    autoFullscreenComments = [BNAutomationAction(@"BN_FULLSCREEN_COMMENTS") isEqualToString:@"1"];
    if ([BNAutomationAction(@"BN_QA_INLINE_SPACE_TEST") isEqualToString:@"1"] && !self.qaInlineSpaceRan) {
        self.qaInlineSpaceRan = YES;
        [self attemptQAInlineSpaceTestWithAttempt:0];
    }
    NSString *qaInlineSearchKW = BNAutomationValue(@"BN_QA_INLINE_SEARCH_KEYWORD");
    if (qaInlineSearchKW.length && !self.qaInlineSearchRan) {
        self.qaInlineSearchRan = YES;
        NSString *mode = BNAutomationValue(@"BN_QA_INLINE_SEARCH_MODE") ?: @"suite";
        [self attemptQAInlineSearchWithKeyword:qaInlineSearchKW mode:mode attempt:0];
    }
#endif
    if (!triplePreview.length && !openSheet.length && !autoPinch.length && !autoOpenAuthor.length && !autoBackEarly.length && !autoFullscreenComments) return;
    __weak typeof(self) weakSelf = self;
    if ([autoBackEarly isEqualToString:@"1"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            BNTrace(@"detail auto_back_early bvid=%@", self.video.bvid ?: @"");
            [self backTapped];
        });
    }
    if ([triplePreview isEqualToString:@"1"] && !self.autoTriplePreviewRan) {
        self.autoTriplePreviewRan = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self) [self.actionBar playTriplePreviewAnimationForTesting];
        });
    }
    if (([openSheet isEqualToString:@"coin"] || [openSheet isEqualToString:@"favorite"]) && !self.autoOpenSheetRan) {
        self.autoOpenSheetRan = YES;
        BOOL dismissAfter = ([autoCoinDismiss isEqualToString:@"1"] || [autoSheetDismiss isEqualToString:@"1"]);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            if ([openSheet isEqualToString:@"favorite"]) {
                [self presentFavoriteSheetPreviewForTesting];
            } else {
                [self presentCoinSheetPreviewForTesting];
            }
            if (dismissAfter) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) s2 = weakSelf;
                    if (!s2 || !s2.activeSheet) return;
                    [s2.activeSheet dismiss];
                });
            }
        });
    }
    if ([autoOpenAuthor isEqualToString:@"1"] && self.isViewLoaded && !self.playerTornDown) {
        [self attemptAutoOpenAuthorWithAttempt:0];
    }
    if (autoPinch.length && !self.autoPinchRan) {
        self.autoPinchRan = YES;
        [self attemptAutoPinchZone:autoPinch attempt:0];
    }
#if BN_AUTOMATION
    if (autoFullscreenComments && !self.autoFullscreenCommentsRan) {
        self.autoFullscreenCommentsRan = YES;
        [self attemptAutoFullscreenCommentsWithAttempt:0];
    }
#endif
}

#if BN_AUTOMATION
- (void)attemptAutoFullscreenCommentsWithAttempt:(NSInteger)attempt {
    if (attempt > 25 || self.playerTornDown) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.playerTornDown) return;
        if (!self.playerView.canHandlePinchFullscreen || !self.commentsConfigured || self.transitioningFullscreen || self.presentedViewController != nil) {
            [self attemptAutoFullscreenCommentsWithAttempt:attempt + 1];
            return;
        }
        [self setPlayerFullscreen:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((BNMotionPage + 0.35) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) inner = weakSelf;
            if (!inner || inner.playerTornDown || !inner.isFullscreen || inner.transitioningFullscreen) return;
            [inner setFullscreenCommentsOpen:YES animated:YES];
        });
    });
}

- (void)attemptQAInlineSearchWithKeyword:(NSString *)keyword mode:(NSString *)mode attempt:(NSInteger)attempt {
    if (attempt > 35 || self.playerTornDown) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.40 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.playerTornDown) return;
        BOOL expectFullscreenDrawer = [mode isEqualToString:@"fullscreen"];
        BOOL portraitHold = [mode isEqualToString:@"portrait_hold"];
        BOOL fullscreenHold = [mode isEqualToString:@"fullscreen_hold"];
        BOOL spaceHold = [mode isEqualToString:@"space_hold"];
        BOOL ready = self.commentsConfigured && self.playerView.isPlaying;
        if (expectFullscreenDrawer) {
            ready = ready && self.isFullscreen && self.fullscreenCommentsOpen && !self.transitioningFullscreen;
        }
        if (!ready && attempt < 30) {
            [self attemptQAInlineSearchWithKeyword:keyword mode:mode attempt:attempt + 1];
            return;
        }
        if (!self.commentsConfigured) return;
        NSString *origBvid = self.video.bvid ?: @"";
        NSUInteger origNavCount = self.navigationController.viewControllers.count;
        BOOL playingBefore = self.playerView.isPlaying;
        NSString *encoded = [keyword stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet] ?: keyword;
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://search.bilibili.com/all?keyword=%@", encoded]];
        BNTrace(@"qa_inline_search step=open_start kw=%@ mode=%@ playing=%d nav_count=%lu",
                keyword, mode, playingBefore ? 1 : 0, (unsigned long)origNavCount);
        [self.commentsController openCommentURL:url];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s2 = weakSelf;
            if (!s2 || s2.playerTornDown) return;
            BNSearchViewController *inlineVC = [s2.commentsController qaInlineSearchController];
            BOOL showing = s2.commentsController.showingInlineSearch;
            BOOL playingAfter = s2.playerView.isPlaying;
            BOOL navSame = (s2.navigationController.viewControllers.count == origNavCount);
            BOOL popBlocked = ![s2 bn_shouldAllowInteractivePopAtPoint:CGPointMake(CGRectGetMidX(s2.view.bounds), CGRectGetMaxY(s2.playerView.frame) + 60.0)];
            BOOL clipped = inlineVC &&
                ((CGRectEqualToRect(inlineVC.view.frame, s2.panelNav.view.bounds) && s2.panelNav.view.clipsToBounds) ||
                 (CGRectEqualToRect(inlineVC.view.frame, s2.commentsController.view.bounds) && s2.commentsController.view.clipsToBounds));
            NSInteger results = inlineVC ? [inlineVC qaVideoResultCount] : 0;

            if (expectFullscreenDrawer) {
                BOOL drawerPanBlocked = ![s2 canAcceptFullscreenCommentsDismissPan];
                BNTrace(@"qa_inline_search step=fullscreen_drawer_ready theme_dark=%d playing_before=%d playing_after=%d showing=%d drawer_pan_blocked=%d clipped=%d width=%.0f results=%ld",
                        [BNTheme sharedTheme].isDark ? 1 : 0,
                        playingBefore ? 1 : 0, playingAfter ? 1 : 0,
                        showing ? 1 : 0, drawerPanBlocked ? 1 : 0, clipped ? 1 : 0,
                        CGRectGetWidth(inlineVC.view.bounds), (long)results);
                return;
            }

            if (portraitHold || fullscreenHold) {
                NSString *pickedBvid = [inlineVC qaSelectFirstVideoExcludingBvid:origBvid];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) sp = weakSelf;
                    if (!sp || sp.playerTornDown) return;
                    UIViewController *topVC = [sp.commentsController qaTopInlineViewController];
                    BNVideoDetailViewController *inlineDetail = [topVC isKindOfClass:BNVideoDetailViewController.class]
                        ? (BNVideoDetailViewController *)topVC : nil;
                    BOOL portraitOk = inlineDetail && inlineDetail.inlineMode && [inlineDetail qaIsCompactVerticalLayout] && CGRectGetWidth(inlineDetail.view.bounds) <= 420.0;
                    BOOL mainPreserved = [sp.video.bvid isEqualToString:origBvid];
                    BOOL mainPaused = !sp.playerView.isPlaying;
                    BNTrace(@"qa_inline_search step=hold_portrait stack=%lu picked=%@ inline_bvid=%@ portrait=%d inline_w=%.0f main_preserved=%d main_paused=%d",
                            (unsigned long)[sp.commentsController qaInlineStackCount],
                            pickedBvid ?: @"",
                            inlineDetail ? [inlineDetail qaCurrentBvid] : @"",
                            portraitOk ? 1 : 0,
                            inlineDetail ? CGRectGetWidth(inlineDetail.view.bounds) : 0.0,
                            mainPreserved ? 1 : 0, mainPaused ? 1 : 0);
                    if (fullscreenHold && inlineDetail) {
                        [inlineDetail qaSetFullscreen:YES];
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            __strong typeof(weakSelf) sf = weakSelf;
                            if (!sf || sf.playerTornDown) return;
                            CGRect fsFrame = [inlineDetail qaPlayerFrameInWindow];
                            BNTrace(@"qa_inline_search step=hold_fullscreen inline_fs=%d fs_frame=%@",
                                    inlineDetail.isFullscreen ? 1 : 0, NSStringFromCGRect(fsFrame));
                        });
                    }
                });
                return;
            }

            if (spaceHold) {
                [s2.commentsController qaPushInlineUserSpaceMid:MAX(1, s2.video.authorMid) name:s2.video.author];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) ss = weakSelf;
                    if (!ss || ss.playerTornDown) return;
                    UIViewController *topVC = [ss.commentsController qaTopInlineViewController];
                    BOOL isSpace = [topVC isKindOfClass:NSClassFromString(@"BNUserSpaceViewController")];
                    CGFloat spaceW = topVC ? CGRectGetWidth(topVC.view.bounds) : 0.0;
                    BNTrace(@"qa_inline_search step=hold_space stack=%lu is_space=%d space_w=%.0f main_preserved=%d nav_same=%d",
                            (unsigned long)[ss.commentsController qaInlineStackCount],
                            isSpace ? 1 : 0, spaceW,
                            [ss.video.bvid isEqualToString:origBvid] ? 1 : 0,
                            (ss.navigationController.viewControllers.count == origNavCount) ? 1 : 0);
                });
                return;
            }

            BNTrace(@"qa_inline_search step=opened_ready playing_before=%d playing_after=%d showing=%d nav_same=%d pop_blocked=%d clipped=%d width=%.0f results=%ld",
                    playingBefore ? 1 : 0, playingAfter ? 1 : 0,
                    showing ? 1 : 0, navSame ? 1 : 0, popBlocked ? 1 : 0, clipped ? 1 : 0,
                    CGRectGetWidth(inlineVC.view.bounds), (long)results);

            if (![mode isEqualToString:@"suite"]) return;

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) s3 = weakSelf;
                if (!s3 || s3.playerTornDown) return;
                [s3.commentsController beginInlineSearchInteractiveDismiss];
                [s3.commentsController updateInlineSearchInteractiveDismissTranslationX:160.0];
                [s3.commentsController finishInlineSearchInteractiveDismissTranslationX:200.0 velocityX:680.0 cancelled:NO];

                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) s4 = weakSelf;
                    if (!s4 || s4.playerTornDown) return;
                    BOOL closedOk = !s4.commentsController.showingInlineSearch;
                    BOOL playingSwipe = s4.playerView.isPlaying;
                    BOOL popRestored = [s4 bn_shouldAllowInteractivePopAtPoint:CGPointMake(CGRectGetMidX(s4.view.bounds), CGRectGetMaxY(s4.playerView.frame) + 60.0)];
                    BNTrace(@"qa_inline_search step=swipe_closed closed=%d playing=%d pop_allowed=%d",
                            closedOk ? 1 : 0, playingSwipe ? 1 : 0, popRestored ? 1 : 0);

                    BNComment *first = [s4.commentsController qaFirstComment];
                    if (first && first.rpid > 0) {
                        [s4.commentsController showRepliesForComment:first];
                    }
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) s5 = weakSelf;
                        if (!s5 || s5.playerTornDown) return;
                        if (s5.commentsController.showingThread) {
                            [s5.commentsController qaOpenURLThroughThread:url];
                        } else {
                            [s5.commentsController openCommentURL:url];
                        }
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            __strong typeof(weakSelf) s6 = weakSelf;
                            if (!s6 || s6.playerTornDown) return;
                            BOOL hadThread = s6.commentsController.showingThread;
                            BOOL bothActive = hadThread && s6.commentsController.showingInlineSearch;
                            [s6.commentsController closeInlineSearchAnimated:NO];
                            BOOL threadRestored = hadThread ? (s6.commentsController.showingThread && !s6.commentsController.showingInlineSearch) : !s6.commentsController.showingInlineSearch;
                            if (s6.commentsController.showingThread) {
                                [s6.commentsController closeReplyThreadAnimated:NO];
                            }
                            BNTrace(@"qa_inline_search step=thread_layer_ok had_thread=%d both=%d thread_restored=%d final_clean=%d",
                                    hadThread ? 1 : 0, bothActive ? 1 : 0, threadRestored ? 1 : 0,
                                    (!s6.commentsController.showingThread && !s6.commentsController.showingInlineSearch) ? 1 : 0);

                            [s6.commentsController openCommentURL:url];
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                __strong typeof(weakSelf) s7 = weakSelf;
                                if (!s7 || s7.playerTornDown) return;
                                BNSearchViewController *reopenedVC = [s7.commentsController qaInlineSearchController];
                                NSString *pickedBvid = [reopenedVC qaSelectFirstVideoExcludingBvid:origBvid];
                                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                    __strong typeof(weakSelf) s8 = weakSelf;
                                    if (!s8 || s8.playerTornDown) return;
                                    UIViewController *topVC = [s8.commentsController qaTopInlineViewController];
                                    BNVideoDetailViewController *inlineDetail = [topVC isKindOfClass:BNVideoDetailViewController.class]
                                        ? (BNVideoDetailViewController *)topVC : nil;
                                    NSUInteger stackDepth = [s8.commentsController qaInlineStackCount];
                                    BOOL portraitOk = inlineDetail && inlineDetail.inlineMode && [inlineDetail qaIsCompactVerticalLayout] && CGRectGetWidth(inlineDetail.view.bounds) <= 420.0;
                                    BOOL mainPreserved = [s8.video.bvid isEqualToString:origBvid];
                                    BOOL mainPaused = !s8.playerView.isPlaying;
                                    BOOL navUnchanged = (s8.navigationController.viewControllers.count == origNavCount);
                                    BOOL pickedMatch = pickedBvid.length > 0 && inlineDetail && [[inlineDetail qaCurrentBvid] isEqualToString:pickedBvid] && ![pickedBvid isEqualToString:origBvid];
                                    BNTrace(@"qa_inline_search step=inline_video_portrait stack=%lu portrait=%d inline_w=%.0f picked_ok=%d main_preserved=%d main_paused=%d nav_same=%d inline_bvid=%@",
                                            (unsigned long)stackDepth, portraitOk ? 1 : 0,
                                            inlineDetail ? CGRectGetWidth(inlineDetail.view.bounds) : 0.0,
                                            pickedMatch ? 1 : 0, mainPreserved ? 1 : 0,
                                            mainPaused ? 1 : 0, navUnchanged ? 1 : 0,
                                            inlineDetail ? [inlineDetail qaCurrentBvid] : @"");
                                    if (!inlineDetail) return;

                                    [inlineDetail qaSetFullscreen:YES];
                                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                        __strong typeof(weakSelf) s9 = weakSelf;
                                        if (!s9 || s9.playerTornDown) return;
                                        CGRect fsFrame = [inlineDetail qaPlayerFrameInWindow];
                                        BOOL fsOk = inlineDetail.isFullscreen && CGRectGetWidth(fsFrame) >= 1000.0 && CGRectGetHeight(fsFrame) >= 760.0;
                                        BOOL pinchAttached = ([inlineDetail qaInlineFullscreenPinchHost] == s9.navigationController.view);
                                        BNTrace(@"qa_inline_search step=inline_video_fullscreen fs_ok=%d inline_pinch_attached=%d fs_frame=%@",
                                                fsOk ? 1 : 0, pinchAttached ? 1 : 0, NSStringFromCGRect(fsFrame));

                                        [inlineDetail qaRunInteractivePinchShrink];
                                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                            __strong typeof(weakSelf) s10 = weakSelf;
                                            if (!s10 || s10.playerTornDown) return;
                                            CGRect unfsFrame = [inlineDetail qaPlayerFrameInWindow];
                                            BOOL unfsOk = !inlineDetail.isFullscreen && CGRectGetWidth(unfsFrame) <= 420.0;
                                            BOOL pinchDetached = ([inlineDetail qaInlineFullscreenPinchHost] == nil);
                                            BNTrace(@"qa_inline_search step=inline_video_unfullscreen unfs_ok=%d inline_pinch_detached=%d restored_frame=%@",
                                                    unfsOk ? 1 : 0, pinchDetached ? 1 : 0, NSStringFromCGRect(unfsFrame));

                                            [s10.commentsController beginInlineSearchInteractiveDismiss];
                                            [s10.commentsController updateInlineSearchInteractiveDismissTranslationX:160.0];
                                            [s10.commentsController finishInlineSearchInteractiveDismissTranslationX:200.0 velocityX:680.0 cancelled:NO];
                                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                                __strong typeof(weakSelf) s11 = weakSelf;
                                                if (!s11 || s11.playerTornDown) return;
                                                BOOL backToSearch = ([s11.commentsController qaInlineStackCount] == 1)
                                                    && [[s11.commentsController qaTopInlineViewController] isKindOfClass:BNSearchViewController.class]
                                                    && ![s11.commentsController showingInlineVideo];
                                                BNTrace(@"qa_inline_search step=pop_to_search back_to_search=%d stack=%lu main_preserved=%d",
                                                        backToSearch ? 1 : 0,
                                                        (unsigned long)[s11.commentsController qaInlineStackCount],
                                                        [s11.video.bvid isEqualToString:origBvid] ? 1 : 0);

                                                [s11.commentsController qaPushInlineUserSpaceMid:MAX(1, s11.video.authorMid) name:s11.video.author];
                                                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                                    __strong typeof(weakSelf) s12 = weakSelf;
                                                    if (!s12 || s12.playerTornDown) return;
                                                    UIViewController *topSpace = [s12.commentsController qaTopInlineViewController];
                                                    BOOL spaceOk = ([s12.commentsController qaInlineStackCount] == 2)
                                                        && [topSpace isKindOfClass:NSClassFromString(@"BNUserSpaceViewController")]
                                                        && CGRectGetWidth(topSpace.view.bounds) <= 420.0;
                                                    BNTrace(@"qa_inline_search step=inline_space_ok space_ok=%d space_w=%.0f main_preserved=%d",
                                                            spaceOk ? 1 : 0,
                                                            topSpace ? CGRectGetWidth(topSpace.view.bounds) : 0.0,
                                                            [s12.video.bvid isEqualToString:origBvid] ? 1 : 0);

                                                    [s12.commentsController popTopInlineViewControllerAnimated:YES];
                                                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                                        __strong typeof(weakSelf) s13 = weakSelf;
                                                        if (!s13 || s13.playerTornDown) return;
                                                        [s13.commentsController popTopInlineViewControllerAnimated:YES];
                                                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                                            __strong typeof(weakSelf) s14 = weakSelf;
                                                            if (!s14 || s14.playerTornDown) return;
                                                            BNComment *keptFirst = [s14.commentsController qaFirstComment];
                                                            BOOL returnedClean = ([s14.commentsController qaInlineStackCount] == 0)
                                                                && !s14.commentsController.showingInlineSearch
                                                                && !s14.commentsController.showingInlineVideo
                                                                && [s14.video.bvid isEqualToString:origBvid]
                                                                && (s14.navigationController.viewControllers.count == origNavCount)
                                                                && (keptFirst != nil && keptFirst.oid == s14.video.aid);
                                                            BNTrace(@"qa_inline_search step=returned_to_main clean=%d orig=%@ kept_oid=%lld video_aid=%lld",
                                                                    returnedClean ? 1 : 0,
                                                                    s14.video.bvid ?: @"",
                                                                    keptFirst ? keptFirst.oid : 0,
                                                                    s14.video.aid);
                                                        });
                                                    });
                                                });
                                            });
                                        });
                                    });
                                });
                            });
                        });
                    });
                });
            });
        });
    });
}

- (void)attemptQAInlineSpaceTestWithAttempt:(NSInteger)attempt {
    if (attempt > 35 || self.playerTornDown) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.40 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.playerTornDown) return;
        BOOL ready = self.detailLoaded &&
                     self.commentsConfigured &&
                     self.video.authorMid > 0 &&
                     [self.playerView isActivelyPlaying] &&
                     !self.transitioningFullscreen &&
                     !self.compactSwiping;
        if (!ready) {
            [self attemptQAInlineSpaceTestWithAttempt:attempt + 1];
            return;
        }
        NSUInteger origNavCount = self.navigationController.viewControllers.count;
        [self openAuthorSpace];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s2 = weakSelf;
            if (!s2 || s2.playerTornDown) return;
            UIViewController *topVC = s2.panelNav.topViewController;
            BNUserSpaceViewController *space = [topVC isKindOfClass:BNUserSpaceViewController.class]
                ? (BNUserSpaceViewController *)topVC : nil;
            BOOL splitPlaying = [s2.playerView isActivelyPlaying];
            BOOL navSame = (s2.navigationController.viewControllers.count == origNavCount);
            if (!space) {
                BNTrace(@"inline_space_qa split_playing=%d nav_same=%d space_present=0",
                        splitPlaying ? 1 : 0, navSame ? 1 : 0);
                return;
            }
            CGFloat minY = [space qaVideoMinOffsetY];
            CGFloat contentH = [space qaVideoContentHeight];
            CGFloat boundsH = CGRectGetHeight(space.view.bounds);
            if (contentH > boundsH + 40.0) {
                [space qaSetVideoContentOffset:CGPointMake(0.0, minY + 120.0)];
            }
            CGFloat collapsedH = [space qaCurrentHeaderHeight];
            CGPoint savedOffset = [space qaVideoContentOffset];

            [space qaSwitchToDynamicsTab];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) sd = weakSelf;
                if (!sd || sd.playerTornDown) return;
                NSInteger dynCount = [space qaDynamicCount];
                BOOL pushedDyn = [space qaOpenFirstDynamicDetail];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) sp = weakSelf;
                    if (!sp || sp.playerTornDown) return;
                    NSUInteger panelDepth = (sp.panelNav.viewControllers.count > 0) ? (sp.panelNav.viewControllers.count - 1) : 0;
                    BOOL userHiddenOnPush = pushedDyn ? space.view.hidden : NO;
                    if (pushedDyn) {
                        [sp.panelNav popViewControllerAnimated:YES];
                    }
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) sr = weakSelf;
                        if (!sr || sr.playerTornDown) return;
                        CGPoint afterDynPopOffset = [space qaVideoContentOffset];
                        BOOL popScrollOk = (fabs(afterDynPopOffset.y - savedOffset.y) <= 2.0);

                        [sr setInlineUserSpace:space expandedFullscreen:YES animated:YES];
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            __strong typeof(weakSelf) s3 = weakSelf;
                            if (!s3 || s3.playerTornDown) return;
                            BOOL dual = (space.inlineExpandedFullscreen && space.dualColumnMode && s3.expandedInlineSpace == space);
                            BOOL expandPaused = ![s3.playerView isActivelyPlaying];
                            [s3 setInlineUserSpace:space expandedFullscreen:NO animated:YES];
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                __strong typeof(weakSelf) s4 = weakSelf;
                                if (!s4 || s4.playerTornDown) return;
                                BOOL collapseDual = (!space.inlineExpandedFullscreen && !space.dualColumnMode && s4.expandedInlineSpace == nil);
                                BOOL resumed = [s4.playerView isActivelyPlaying];
                                CGPoint restoredOffset = [space qaVideoContentOffset];
                                BOOL offsetOk = (fabs(restoredOffset.y - savedOffset.y) <= 2.0);

                                [s4.playerView pausePlayback];
                                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                    __strong typeof(weakSelf) s5 = weakSelf;
                                    if (!s5 || s5.playerTornDown) return;
                                    [s5 setInlineUserSpace:space expandedFullscreen:YES animated:YES];
                                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                        __strong typeof(weakSelf) s6 = weakSelf;
                                        if (!s6 || s6.playerTornDown) return;
                                        [s6 setInlineUserSpace:space expandedFullscreen:NO animated:YES];
                                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                            __strong typeof(weakSelf) s7 = weakSelf;
                                            if (!s7 || s7.playerTornDown) return;
                                            BOOL pausedKept = ![s7.playerView isActivelyPlaying];
                                            BNTrace(@"inline_space_qa split_playing=%d nav_same=%d collapsed_h=%.0f dyn_count=%ld pushed_dyn=%d panel_depth=%lu user_hidden=%d pop_scroll_ok=%d dual=%d paused=%d collapse_dual=%d resumed=%d offset_ok=%d paused_kept=%d saved_y=%.0f restored_y=%.0f",
                                                    splitPlaying ? 1 : 0,
                                                    navSame ? 1 : 0,
                                                    collapsedH,
                                                    (long)dynCount,
                                                    pushedDyn ? 1 : 0,
                                                    (unsigned long)panelDepth,
                                                    userHiddenOnPush ? 1 : 0,
                                                    popScrollOk ? 1 : 0,
                                                    dual ? 1 : 0,
                                                    expandPaused ? 1 : 0,
                                                    collapseDual ? 1 : 0,
                                                    resumed ? 1 : 0,
                                                    offsetOk ? 1 : 0,
                                                    pausedKept ? 1 : 0,
                                                    savedOffset.y,
                                                    restoredOffset.y);
                                        });
                                    });
                                });
                            });
                        });
                    });
                });
            });
        });
    });
}
#endif

- (void)attemptAutoOpenAuthorWithAttempt:(NSInteger)attempt {
    if (attempt > 25 || self.playerTornDown) return;
    __weak typeof(self) weakSelf = self;
    NSTimeInterval delay = (attempt == 0) ? 3.5 : 0.4;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.playerTornDown) return;
        if (self.video.authorMid <= 0 || !self.playerView.isPlaying) {
            if (attempt < 25) {
                [self attemptAutoOpenAuthorWithAttempt:attempt + 1];
                return;
            }
        }
        BNTrace(@"detail auto_open_author before playing=%d mid=%lld",
                self.playerView.isPlaying ? 1 : 0, self.video.authorMid);
        [self openAuthorSpace];
#if BN_AUTOMATION
        NSString *autoAuthorTab = BNAutomationValue(@"BN_AUTO_AUTHOR_TAB");
        BOOL autoExpand = BNAutomationFlag(@"BN_AUTO_AUTHOR_EXPAND");
        if (autoAuthorTab.length || autoExpand) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) s2 = weakSelf;
                if (!s2 || s2.playerTornDown) return;
                UIViewController *topVC = s2.panelNav.topViewController;
                BNUserSpaceViewController *space = [topVC isKindOfClass:BNUserSpaceViewController.class]
                    ? (BNUserSpaceViewController *)topVC : nil;
                if (!space) return;
                if ([autoAuthorTab isEqualToString:@"dynamic"]) {
                    [space qaSwitchToDynamicsTab];
                    BNTrace(@"detail auto_author_tab dynamic");
                }
                if (autoExpand) {
                    [s2 setInlineUserSpace:space expandedFullscreen:YES animated:YES];
                }
            });
        }
#endif
    });
}

- (void)attemptAutoPinchZone:(NSString *)zone attempt:(NSInteger)attempt {
    if (attempt > 20 || self.playerTornDown) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.playerTornDown) return;
        BOOL hasSheet = (self.activeSheet != nil && self.activeSheet.superview != nil);
        if (!self.playerView.canHandlePinchFullscreen || hasSheet || self.presentedViewController != nil) {
            [self attemptAutoPinchZone:zone attempt:attempt + 1];
            return;
        }
        CGPoint probe = CGPointMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds));
        if ([zone isEqualToString:@"comments"]) {
            probe = [self.view convertPoint:CGPointMake(CGRectGetMidX(self.commentsCard.bounds), CGRectGetMidY(self.commentsCard.bounds))
                                   fromView:self.commentsCard];
        } else if ([zone isEqualToString:@"info"] || [zone isEqualToString:@"nonplayer"]) {
            probe = [self.view convertPoint:CGPointMake(CGRectGetMidX(self.infoScrollView.bounds), CGRectGetMidY(self.infoScrollView.bounds))
                                   fromView:self.infoScrollView];
        }
        BOOL insidePlayer = CGRectContainsPoint(self.playerView.frame, probe);
        BOOL allowed = [self canStartPinchFullscreen];
        BNTrace(@"detail auto_pinch begin zone=%@ point=%.0f,%.0f inside_player=%d allowed=%d",
                zone, probe.x, probe.y, insidePlayer ? 1 : 0, allowed ? 1 : 0);
        if (!allowed) return;
        [self.playerView prepareForPinchFullscreenTransition];
        [self beginInteractiveFullscreen:YES];
        [self updateInteractiveFullscreen:0.55];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.playerTornDown) return;
            [self finishInteractiveFullscreen:YES target:YES];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || self.playerTornDown) return;
                [self.playerView prepareForPinchFullscreenTransition];
                [self beginInteractiveFullscreen:NO];
                [self updateInteractiveFullscreen:0.55];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (self && !self.playerTornDown) [self finishInteractiveFullscreen:YES target:NO];
                });
            });
        });
    });
}

- (void)runSocialAutotestIfNeeded {
    if (self.inlineMode || self.socialAutotestRan) return;
    NSString *mode = BNAutomationAction(@"BN_SOCIAL_AUTOTEST");
    if (!mode.length) return;
    self.socialAutotestRan = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if ([mode isEqualToString:@"like-on"]) [self setLikeDesired:YES];
        else if ([mode isEqualToString:@"like-off"]) [self setLikeDesired:NO];
        else if ([mode isEqualToString:@"follow-on"]) [self setFollowDesired:YES];
        else if ([mode isEqualToString:@"follow-off"]) [self setFollowDesired:NO];
        else if ([mode isEqualToString:@"coin-panel"]) [self coinTapped];
        else if ([mode isEqualToString:@"coin-submit"]) [self submitCoin:1];
        else if ([mode isEqualToString:@"favorite-panel"]) [self favoriteTapped];
        else if ([mode isEqualToString:@"share-panel"]) [self shareTapped];
        else if ([mode isEqualToString:@"share-copy"]) [self copyShareLink];
        else if ([mode isEqualToString:@"share-system"]) [self presentSystemShare];
        else if ([mode isEqualToString:@"favorite-add"]) [self autotestFavoriteAdd:YES];
        else if ([mode isEqualToString:@"favorite-remove"]) [self autotestFavoriteAdd:NO];
    });
}

- (void)autotestFavoriteAdd:(BOOL)add {
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchFavFoldersForMid:[BNAccountSession sharedSession].mid aid:self.video.aid completion:^(NSArray<NSDictionary *> *items, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        BNTrace(@"social autotest_folders n=%lu error=%@", (unsigned long)items.count, error.localizedDescription ?: @"");
        if (!self || error || items.count == 0) return;
        NSArray<BNFavFolder *> *folders = [BNFavFolder foldersFromArray:items];
        BNFavFolder *target = folders.firstObject;
        if (!target) return;
        NSString *identifier = [NSString stringWithFormat:@"%lld", target.folderId];
        BNTrace(@"social autotest_favorite add=%d folder=%lld", add, target.folderId);
        if (add) [self submitFavoriteAdd:identifier remove:@"" hasSelection:YES];
        else [self submitFavoriteAdd:@"" remove:identifier hasSelection:NO];
    }];
}

- (void)presentLoginForInteraction {
    if (self.openingLogin) return;
    self.openingLogin = YES;
    __weak typeof(self) weakSelf = self;
    BNPresentAccountPanel(self, ^(BOOL loggedIn) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.openingLogin = NO;
        if (loggedIn) {
            [self loadSocialState];
            [self.commentsController accountDidChange];
        }
    });
}

#pragma mark - Comments

- (void)configureCommentsIfNeeded {
    if (self.commentsConfigured || self.video.aid <= 0) return;
    if ([BNAutomationValue(@"BN_COMMENTS_OFF") isEqualToString:@"1"]) return;
    self.commentsConfigured = YES;
    [self.commentsController configureWithOid:self.video.aid
                                     upperMid:self.video.authorMid
                                    totalHint:self.video.replyCount];
    [self.commentsController loadIfNeeded];
    BNTrace(@"detail comments_configured oid=%lld total_hint=%lld", self.video.aid, self.video.replyCount);
}

- (void)openRepliesForComment:(BNComment *)comment {
    if (!comment || comment.rpid <= 0) return;
    [self.commentsController showRepliesForComment:comment];
}

- (void)presentLoginForComments {
    __weak typeof(self) weakSelf = self;
    BNPresentAccountPanel(self, ^(BOOL loggedIn) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !loggedIn) return;
        [self.commentsController accountDidChange];
    });
}

- (void)configurePlayerParts {
    NSMutableArray<NSDictionary *> *parts = [NSMutableArray array];
    for (BNVideoPage *page in self.video.pages) {
        if (page.cid <= 0) continue;
        [parts addObject:@{
            @"cid": @(page.cid),
            @"page": @(MAX(1, page.page)),
            @"title": page.title ?: @"",
            @"duration": @(MAX(0, page.duration)),
        }];
    }
    BOOL containsCurrent = NO;
    for (NSDictionary *part in parts) {
        if ([part[@"cid"] longLongValue] == self.video.cid) containsCurrent = YES;
    }
    if (!containsCurrent && self.video.cid > 0) {
        [parts insertObject:@{
            @"cid": @(self.video.cid),
            @"page": @(1),
            @"title": self.video.title ?: @"",
            @"duration": @(MAX(0, self.video.duration)),
        } atIndex:0];
    }
    [self.playerView configureWithBvid:self.video.bvid
                                   aid:self.video.aid
                                   cid:self.video.cid
                                 parts:parts];
}

- (void)switchToPartCid:(long long)cid {
    BNVideoPage *target = nil;
    for (BNVideoPage *page in self.video.pages) {
        if (page.cid == cid) { target = page; break; }
    }
    if (!target || cid == self.video.cid) return;
    if (self.loadingPlayback) {
        [self.playerView cancelPartSwitchWithMessage:@"正在加载播放资源，请稍后再切换"];
        return;
    }
    BOOL loggedIn = [BNAccountSession sharedSession].loggedIn;
    BOOL useDASH = loggedIn || [BNAutomationValue(@"BN_FORCE_DASH") isEqualToString:@"1"];
    NSInteger quality = self.playerView.currentQuality;
    if (quality <= 0) quality = [self preferredQualityForAccount:loggedIn];
    self.loadingPlayback = YES;
    BNTrace(@"detail part_request cid=%lld page=%ld quality=%ld", cid, (long)target.page, (long)quality);
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchPlayURLForBvid:self.video.bvid
                                                 cid:cid
                                             quality:quality
                                             useDASH:useDASH
                                          completion:^(NSString *body, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.loadingPlayback = NO;
        if (error || !body.length) {
            [self.playerView cancelPartSwitchWithMessage:error.localizedDescription ?: @"分P播放地址获取失败"];
            return;
        }
        [self.playerView loadPartSwitchPlayURLJSON:body];
    }];
}

- (void)playerDidSwitchToPartCid:(long long)cid duration:(NSTimeInterval)duration {
    BNVideoPage *page = nil;
    for (BNVideoPage *candidate in self.video.pages) {
        if (candidate.cid == cid) { page = candidate; break; }
    }
    if (!page) return;
    self.video.cid = cid;
    self.video.resumeSeconds = 0;
    if (page.duration > 0) self.video.duration = page.duration;
    [self updateMetadata];
    [self fetchOnlineWatchersForGeneration:self.videoGeneration];
    BNTrace(@"detail part_changed cid=%lld page=%ld duration_ms=%.0f", cid, (long)page.page, duration * 1000.0);
}

#pragma mark - Loading

- (void)loadEverything {
    if (self.loadingDetail) return;
    self.loadingDetail = YES;
    self.parallelPlaybackCid = 0;
    self.parallelPlaybackFailed = NO;
    NSInteger generation = self.videoGeneration;
    BNStartupMark(@"detail_request");
    BOOL loggedIn = [BNAccountSession sharedSession].loggedIn;
    NSInteger preferred = [self preferredQualityForAccount:loggedIn];
    [self.playerView beginLoadingWithQuality:preferred];

    if (self.video.cid > 0 && self.video.bvid.length && BNAutomationValue(@"BN_DELAY_PLAYBACK").length == 0) {
        [self.playerView configureWithBvid:self.video.bvid
                                       aid:self.video.aid
                                       cid:self.video.cid
                                     parts:@[]];
        self.playerView.startPositionSeconds = self.video.resumeSeconds;
        self.parallelPlaybackCid = self.video.cid;
        [self loadPlaybackForGeneration:generation];
    }

    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchVideoDetail:self.video.bvid completion:^(BNVideo *video, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.videoGeneration) return;
        self.loadingDetail = NO;
        if (self.deferHeavyWorkDuringPush) {
            self.pendingDeferredDetailGeneration = generation;
            if (error || !video) {
                self.pendingDeferredDetailVideo = nil;
                self.pendingDeferredDetailError = error;
                self.hasPendingDeferredDetailError = YES;
            } else {
                self.pendingDeferredDetailVideo = video;
                self.pendingDeferredDetailError = nil;
                self.hasPendingDeferredDetailError = NO;
            }
            return;
        }
        if (error || !video) {
            [self handleVideoDetailError:error];
            return;
        }
        BNStartupMark(@"detail_ready");
        [self applyLoadedVideo:video generation:generation];
    }];
}

- (void)handleVideoDetailError:(nullable NSError *)error {
    if (self.parallelPlaybackCid <= 0 || self.parallelPlaybackFailed) {
        NSInteger code = error.code == NSURLErrorTimedOut ? BiliPlayerErrorTimeout : BiliPlayerErrorNetwork;
        [self.playerView failWithMessage:error.localizedDescription ?: @"视频信息加载失败，请重试" errorCode:code];
    } else {
        BNShowToast(error.localizedDescription ?: @"视频详情刷新失败", YES);
    }
}

- (void)handlePlayURLBody:(nullable NSString *)body error:(nullable NSError *)error {
    if (error || !body.length) {
        self.parallelPlaybackFailed = YES;
        NSInteger code = error.code == NSURLErrorTimedOut ? BiliPlayerErrorTimeout : BiliPlayerErrorNetwork;
        [self.playerView failWithMessage:error.localizedDescription ?: @"视频地址获取失败，请重试" errorCode:code];
        return;
    }
    BNTrace(@"detail playurl_body bytes=%lu", (unsigned long)body.length);
    [self.playerView loadPlayURLJSON:body];
}

- (void)beginDeferredInlinePushTransition {
    self.externalPushDeferralActive = YES;
    self.deferHeavyWorkDuringPush = YES;
}

- (void)finishDeferredInlinePushTransition {
    if (!self.externalPushDeferralActive) return;
    self.externalPushDeferralActive = NO;
    [self finishPushTransitionAndFlushDeferredWork];
}

- (void)finishPushTransitionAndFlushDeferredWork {
    self.deferHeavyWorkDuringPush = NO;
    if (!self.initialAccessoriesPrepared) {
        self.initialAccessoriesPrepared = YES;
        [self.playerView prepareInteractiveAccessories];
    }
    if (self.pendingDeferredDetailVideo && self.pendingDeferredDetailGeneration == self.videoGeneration) {
        BNVideo *video = self.pendingDeferredDetailVideo;
        NSInteger generation = self.pendingDeferredDetailGeneration;
        self.pendingDeferredDetailVideo = nil;
        self.pendingDeferredDetailError = nil;
        self.hasPendingDeferredDetailError = NO;
        BNStartupMark(@"detail_ready");
        [self applyLoadedVideo:video generation:generation];
    } else if (self.hasPendingDeferredDetailError && self.pendingDeferredDetailGeneration == self.videoGeneration) {
        NSError *error = self.pendingDeferredDetailError;
        self.pendingDeferredDetailError = nil;
        self.hasPendingDeferredDetailError = NO;
        [self handleVideoDetailError:error];
    }
    if (self.hasPendingDeferredPlayURL && self.pendingDeferredPlayURLGeneration == self.videoGeneration) {
        NSString *body = self.pendingDeferredPlayURLBody;
        NSError *error = self.pendingDeferredPlayURLError;
        self.pendingDeferredPlayURLBody = nil;
        self.pendingDeferredPlayURLError = nil;
        self.hasPendingDeferredPlayURL = NO;
        if (self.parallelPlaybackCid <= 0 || self.video.cid == self.parallelPlaybackCid) {
            [self handlePlayURLBody:body error:error];
        }
    }
    if (BNAutomationValue(@"BN_TRACE").length > 0) {
        [self.view layoutIfNeeded];
        CGPoint playerWin = [self.view convertPoint:CGPointMake(CGRectGetMidX(self.playerView.frame), CGRectGetMidY(self.playerView.frame)) toView:nil];
        CGPoint infoWin = [self.view convertPoint:CGPointMake(CGRectGetMidX(self.infoScrollView.frame), CGRectGetMinY(self.infoScrollView.frame) + 28.0) toView:nil];
        CGPoint commentsWin = [self.view convertPoint:CGPointMake(CGRectGetMidX(self.commentsCard.frame), CGRectGetMidY(self.commentsCard.frame)) toView:nil];
        BNTrace(@"detail full_width_pop player=%d info=%d comments=%d",
                [self bn_allowsFullWidthInteractivePopAtPoint:playerWin] ? 1 : 0,
                [self bn_allowsFullWidthInteractivePopAtPoint:infoWin] ? 1 : 0,
                [self bn_allowsFullWidthInteractivePopAtPoint:commentsWin] ? 1 : 0);
    }
}

- (void)loadPlayback {
    [self loadPlaybackForGeneration:self.videoGeneration];
}

- (void)loadPlaybackForGeneration:(NSInteger)generation {
    if (self.loadingPlayback) return;
    if (self.video.cid <= 0) {
        [self.playerView failWithMessage:@"视频分P信息不完整，请重试" errorCode:BiliPlayerErrorUnavailable];
        return;
    }
    self.loadingPlayback = YES;
    BNStartupMark(@"playurl_request");
    BOOL loggedIn = [BNAccountSession sharedSession].loggedIn;
    NSInteger quality = [self preferredQualityForAccount:loggedIn];
    BOOL forceDASH = [BNAutomationValue(@"BN_FORCE_DASH") isEqualToString:@"1"];
    BOOL forceProgressive = [BNAutomationValue(@"BN_FORCE_PROGRESSIVE") isEqualToString:@"1"];
    BOOL useDASH = (loggedIn || forceDASH) && !forceProgressive;
    self.playerView.loggedIn = loggedIn;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchPlayURLForBvid:self.video.bvid
                                                 cid:self.video.cid
                                             quality:quality
                                             useDASH:useDASH
                                          completion:^(NSString *body, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.videoGeneration) return;
        self.loadingPlayback = NO;
        if (!error && body.length) BNStartupMark(@"playurl_ready");
        if (error || !body.length) self.parallelPlaybackFailed = YES;
        if (self.deferHeavyWorkDuringPush) {
            self.pendingDeferredPlayURLGeneration = generation;
            self.pendingDeferredPlayURLBody = body;
            self.pendingDeferredPlayURLError = error;
            self.hasPendingDeferredPlayURL = YES;
            return;
        }
        [self handlePlayURLBody:body error:error];
    }];
}

- (void)retryPlayback {
    self.pendingDeferredPlayURLBody = nil;
    self.pendingDeferredPlayURLError = nil;
    self.hasPendingDeferredPlayURL = NO;
    BOOL loggedIn = [BNAccountSession sharedSession].loggedIn;
    [self.playerView beginLoadingWithQuality:[self preferredQualityForAccount:loggedIn]];
    if (self.detailLoaded && self.video.cid > 0) {
        [self loadPlaybackForGeneration:self.videoGeneration];
    } else {
        [self loadEverything];
    }
}

#pragma mark - Login / quality

- (NSInteger)preferredQualityForAccount:(BOOL)loggedIn {
    NSString *override = BNAutomationValue(@"BN_QUALITY");
    if (override.length) {
        NSInteger value = override.integerValue;
        if (value >= 16 && value <= 127) return value;
    }
    NSInteger saved = [[NSUserDefaults standardUserDefaults] integerForKey:@"BNPreferredQuality"];
    if (saved == 112) saved = 116;
    BOOL forceDASH = [BNAutomationValue(@"BN_FORCE_DASH") isEqualToString:@"1"];
    if (saved >= 64) {
        return (loggedIn || forceDASH) ? saved : 64;
    }
    return loggedIn ? 116 : 64;
}

- (void)accountChanged:(NSNotification *)note {
    BNAccountSession *account = [BNAccountSession sharedSession];
    self.playerView.loggedIn = account.loggedIn;
    [self.commentsController accountDidChange];
    if (account.loggedIn) [self loadSocialState];
    if (account.expired && !self.reportedExpired) {
        self.reportedExpired = YES;
        BNShowToast(@"登录已失效，请重新扫码", YES);
    }
    if (!account.expired) self.reportedExpired = NO;
}

- (void)presentLoginForPlayback {
    __weak typeof(self) weakSelf = self;
    BNPresentAccountPanel(self, ^(BOOL loggedIn) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !loggedIn) return;
        self.playerView.loggedIn = YES;
        [self retryPlayback];
    });
}

- (void)switchToQuality:(NSInteger)quality {
    BNAccountSession *account = [BNAccountSession sharedSession];
    if (quality > 64 && !account.loggedIn) {
        __weak typeof(self) weakSelf = self;
        BNPresentAccountPanel(self, ^(BOOL loggedIn) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || !loggedIn) return;
            [self switchToQuality:quality];
        });
        return;
    }
    BNTrace(@"detail switch_request qn=%ld", (long)quality);
    if (![self.playerView beginQualitySwitch:quality]) {
        BNTrace(@"detail switch_rejected qn=%ld", (long)quality);
        BNShowToast(@"当前状态不能切换画质", YES);
        return;
    }
    BNTrace(@"detail switch_started qn=%ld", (long)quality);
    // Keep the current item playing while the target playurl and index are
    // prepared. No second AVPlayer is created.
    BOOL useDASH = account.loggedIn || [BNAutomationValue(@"BN_FORCE_DASH") isEqualToString:@"1"];
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchPlayURLForBvid:self.video.bvid
                                                 cid:self.video.cid
                                             quality:quality
                                             useDASH:useDASH
                                          completion:^(NSString *body, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        BNTrace(@"detail switch_playurl done=%d bytes=%lu error=%@", body.length > 0, (unsigned long)body.length, error.localizedDescription ?: @"");
        if (!self) return;
        if (error || !body.length) {
            [self.playerView cancelQualitySwitch];
            BNShowToast(error.localizedDescription ?: @"画质切换失败，请稍后重试", YES);
            return;
        }
        [self.playerView loadQualitySwitchPlayURLJSON:body];
    }];
}

#pragma mark - Fullscreen

- (BOOL)canStartPinchFullscreen {
    if (self.transitioningFullscreen || self.interactiveFullscreen || self.compactSwiping || self.fullscreenCommentsOpen || self.draggingFullscreenCommentsDrawer) return NO;
    if (self.expandedInlineSpace || self.animatingInlineSpaceTransition) return NO;
    if (self.composerModalActive) return NO;
    if (!self.inlineMode && ([self panelStackHasFullscreenInlineVideo] || self.commentsController.showingInlineFullscreen)) return NO;
    BOOL hasSheet = (self.activeSheet != nil && self.activeSheet.superview != nil);
    if (hasSheet || self.presentedViewController != nil) return NO;
    return self.playerView.canHandlePinchFullscreen;
}

- (BOOL)hasDrawerSwipeBlockerFromView:(nullable UIView *)hitView {
    UIView *cursor = hitView;
    while (cursor && cursor != self.commentsCard) {
        if ([cursor isKindOfClass:[UISlider class]]) return YES;
        if (([cursor isKindOfClass:[UITextField class]] || [cursor isKindOfClass:[UITextView class]]) &&
            cursor.isFirstResponder) {
            return YES;
        }
        if ([cursor isKindOfClass:[UIScrollView class]]) {
            UIScrollView *sv = (UIScrollView *)cursor;
            if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 2.0) {
                return YES;
            }
        }
        cursor = cursor.superview;
    }
    return NO;
}

- (BOOL)canAcceptFullscreenCommentsDismissPan {
    if (!self.isFullscreen || !self.fullscreenCommentsOpen ||
        self.transitioningFullscreen || self.interactiveFullscreen ||
        self.composerModalActive) {
        return NO;
    }
    if (self.panelNav.viewControllers.count > 1 ||
        self.commentsController.showingThread ||
        self.commentsController.showingInlineImage ||
        self.commentsController.showingInlineSearch ||
        [self panelStackHasActiveImageViewer]) {
        return NO;
    }
    return YES;
}

- (BOOL)canAcceptInlineSearchExternalDismissPanAtPoint:(CGPoint)localPoint {
    if (self.inlineMode) return NO;
    if (self.expandedInlineSpace || self.animatingInlineSpaceTransition) return NO;
    if (self.isFullscreen || self.transitioningFullscreen || self.interactiveFullscreen) return NO;
    if (self.composerModalActive || (self.activeSheet && self.activeSheet.superview)) return NO;
    if (![self.commentsController canAcceptExternalInlineDismissPan]) return NO;
    if (self.playerView && CGRectContainsPoint(self.playerView.frame, localPoint)) return NO;
    if (self.commentsCard && CGRectContainsPoint(self.commentsCard.frame, localPoint)) return NO;
    UIView *hitView = [self.view hitTest:localPoint withEvent:nil];
    UIView *cursor = hitView;
    while (cursor && cursor != self.view) {
        if ([cursor isKindOfClass:[UISlider class]]) return NO;
        if (([cursor isKindOfClass:[UITextField class]] || [cursor isKindOfClass:[UITextView class]]) &&
            cursor.isFirstResponder) {
            return NO;
        }
        if ([cursor isKindOfClass:[UIScrollView class]] && cursor != self.infoScrollView) {
            UIScrollView *sv = (UIScrollView *)cursor;
            if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 2.0) {
                return NO;
            }
        }
        cursor = cursor.superview;
    }
    return YES;
}

- (void)handleInlineSearchExternalDismissPan:(UIPanGestureRecognizer *)pan {
    if (!self.commentsController.showingInlineSearch) return;
    CGFloat tx = [pan translationInView:self.view].x;
    CGFloat vx = [pan velocityInView:self.view].x;
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self cancelScrollViewPanningInView:self.infoScrollView];
        [self.commentsController beginInlineSearchInteractiveDismiss];
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        [self.commentsController updateInlineSearchInteractiveDismissTranslationX:tx];
    } else if (pan.state == UIGestureRecognizerStateEnded ||
               pan.state == UIGestureRecognizerStateCancelled ||
               pan.state == UIGestureRecognizerStateFailed) {
        [self.commentsController finishInlineSearchInteractiveDismissTranslationX:tx
                                                                       velocityX:vx
                                                                       cancelled:(pan.state != UIGestureRecognizerStateEnded)];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer == self.inlineSpaceCollapsePan) {
        if (!self.expandedInlineSpace || self.animatingInlineSpaceTransition) return NO;
        if (self.expandedInlineSpace.presentedViewController != nil) return NO;
        if ([self.expandedInlineSpace hasHorizontalSwipeBlockerAtPointInWindow:[touch locationInView:nil]]) {
            return NO;
        }
        return [self.inlineSpaceCollapsePan evaluateTouchStart:touch allowFullWidth:YES];
    }
    if (gestureRecognizer == self.fullscreenCommentsDismissPan) {
        if (![self canAcceptFullscreenCommentsDismissPan]) return NO;
        if ([self hasDrawerSwipeBlockerFromView:touch.view]) return NO;
        return YES;
    }
    if (gestureRecognizer == self.inlineSearchExternalDismissPan) {
        return [self canAcceptInlineSearchExternalDismissPanAtPoint:[touch locationInView:self.view]];
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer == self.inlineSpaceCollapsePan) {
        if (!self.expandedInlineSpace || self.animatingInlineSpaceTransition) return NO;
        if (gestureRecognizer.numberOfTouches > 1) return NO;
        CGPoint vel = [self.inlineSpaceCollapsePan velocityInView:self.view];
        return vel.x > 16.0 && vel.x > fabs(vel.y) * 1.25;
    }
    if (gestureRecognizer == self.pinchGesture || gestureRecognizer == self.inlineFullscreenPinchGesture) {
        if (gestureRecognizer.numberOfTouches < 2) return NO;
        if (gestureRecognizer == self.inlineFullscreenPinchGesture && (!self.inlineMode || !self.isFullscreen)) {
            return NO;
        }
        if (gestureRecognizer == self.pinchGesture && self.inlineMode && self.isFullscreen) {
            return NO;
        }
        if (!self.inlineMode && ([self panelStackContainsInlineVideo] || self.commentsController.showingInlineVideo)) {
            if ([self panelStackHasFullscreenInlineVideo] || self.commentsController.showingInlineFullscreen) return NO;
            CGPoint pt = [gestureRecognizer locationInView:self.commentsCard];
            if (CGRectContainsPoint(self.commentsCard.bounds, pt)) return NO;
        }
        return [self canStartPinchFullscreen];
    }
    if (gestureRecognizer == self.fullscreenCommentsDismissPan) {
        if (gestureRecognizer.numberOfTouches > 1) return NO;
        if (![self canAcceptFullscreenCommentsDismissPan]) return NO;
        CGPoint vel = [self.fullscreenCommentsDismissPan velocityInView:self.view];
        if (!(vel.x > 16.0 && vel.x > fabs(vel.y) * 1.25)) return NO;
        CGPoint loc = [self.fullscreenCommentsDismissPan locationInView:self.commentsCard];
        UIView *hit = [self.commentsCard hitTest:loc withEvent:nil];
        if ([self hasDrawerSwipeBlockerFromView:hit]) return NO;
        return YES;
    }
    if (gestureRecognizer == self.inlineSearchExternalDismissPan) {
        if (gestureRecognizer.numberOfTouches > 1) return NO;
        CGPoint loc = [self.inlineSearchExternalDismissPan locationInView:self.view];
        if (![self canAcceptInlineSearchExternalDismissPanAtPoint:loc]) return NO;
        CGPoint vel = [self.inlineSearchExternalDismissPan velocityInView:self.view];
        return vel.x > 14.0 && vel.x > fabs(vel.y) * 1.2;
    }
    if (gestureRecognizer == self.compactSwipeGesture) {
        if (self.expandedInlineSpace || self.animatingInlineSpaceTransition) return NO;
        if (!self.compactVerticalLayout || self.isFullscreen || self.transitioningFullscreen || self.interactiveFullscreen) {
            return NO;
        }
        if (self.composerModalActive || (self.activeSheet && self.activeSheet.superview)) return NO;
        if (self.selectedCompactTab == 1 &&
            (self.panelNav.viewControllers.count > 1 ||
             self.commentsController.showingThread ||
             self.commentsController.showingInlineSearch ||
             self.commentsController.showingInlineImage ||
             [self panelStackHasActiveImageViewer])) {
            return NO;
        }
        CGPoint loc = [self.compactSwipeGesture locationInView:self.view];
        if (loc.y < CGRectGetMinY(self.compactTabBar.frame)) return NO;
        CGPoint vel = [self.compactSwipeGesture velocityInView:self.view];
        CGFloat absX = fabs(vel.x);
        CGFloat absY = fabs(vel.y);
        if (absX < 14.0 || absX <= absY * 1.2) return NO;
        if (self.selectedCompactTab == 0 && vel.x >= 0.0) return NO;
        if (self.selectedCompactTab == 1 && vel.x <= 0.0) return NO;
        UIView *hit = [self.view hitTest:loc withEvent:nil];
        UIView *cursor = hit;
        while (cursor && cursor != self.view) {
            if ([cursor isKindOfClass:[UISlider class]]) return NO;
            if ([cursor isKindOfClass:[UIScrollView class]] && cursor != self.infoScrollView) {
                UIScrollView *sv = (UIScrollView *)cursor;
                if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 2.0) return NO;
            }
            cursor = cursor.superview;
        }
        return YES;
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (gestureRecognizer == self.inlineSpaceCollapsePan &&
        otherGestureRecognizer != self.inlineSpaceCollapsePan &&
        self.expandedInlineSpace &&
        otherGestureRecognizer.view &&
        [otherGestureRecognizer.view isDescendantOfView:self.expandedInlineSpace.view]) {
        if ([otherGestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
            return YES;
        }
    }
    if (gestureRecognizer == self.inlineSearchExternalDismissPan &&
        otherGestureRecognizer == self.infoScrollView.panGestureRecognizer &&
        !self.isFullscreen &&
        self.commentsController.showingInlineSearch &&
        !self.commentsController.showingInlineImage) {
        return YES;
    }
    if (gestureRecognizer == self.fullscreenCommentsDismissPan &&
        otherGestureRecognizer != self.fullscreenCommentsDismissPan &&
        [otherGestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]] &&
        otherGestureRecognizer.view &&
        [otherGestureRecognizer.view isDescendantOfView:self.commentsCard]) {
        if (![self canAcceptFullscreenCommentsDismissPan]) return NO;
        if ([otherGestureRecognizer.view isKindOfClass:[UIScrollView class]]) {
            UIScrollView *sv = (UIScrollView *)otherGestureRecognizer.view;
            if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 2.0) {
                return NO;
            }
        }
        return YES;
    }
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (gestureRecognizer == self.pinchGesture || gestureRecognizer == self.inlineFullscreenPinchGesture) {
        return gestureRecognizer.numberOfTouches >= 2 && [otherGestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]];
    }
    return NO;
}

- (void)cancelScrollViewPanningInView:(UIView *)root {
    for (UIView *sub in root.subviews) {
        if ([sub isKindOfClass:[UIScrollView class]]) {
            UIScrollView *sv = (UIScrollView *)sub;
            UIPanGestureRecognizer *pan = sv.panGestureRecognizer;
            if (sv.isDragging || pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
                pan.enabled = NO;
                pan.enabled = YES;
            }
        }
        [self cancelScrollViewPanningInView:sub];
    }
}

- (void)detailViewPinched:(UIPinchGestureRecognizer *)gesture {
    BOOL hasSheet = (self.activeSheet != nil && self.activeSheet.superview != nil);
    if (hasSheet || self.presentedViewController != nil) {
        if (self.detailPinchActive) {
            [self finishInteractiveFullscreen:NO target:self.detailPinchTargetFullscreen];
            self.detailPinchActive = NO;
            self.detailPinchProgress = 0;
        }
        return;
    }
    if (gesture.state == UIGestureRecognizerStateBegan) {
        if (self.transitioningFullscreen || self.interactiveFullscreen || !self.playerView.canHandlePinchFullscreen) {
            return;
        }
        self.detailPinchActive = NO;
        self.detailPinchTargetFullscreen = !self.isFullscreen;
        self.detailPinchProgress = 0;
        return;
    }
    if (gesture.state == UIGestureRecognizerStateChanged) {
        CGFloat raw = self.detailPinchTargetFullscreen ? (gesture.scale - 1.0) : (1.0 - gesture.scale);
        CGFloat progress = MAX(0, MIN(1, raw / 0.42));
        if (!self.detailPinchActive && progress <= 0.01) return;
        if (!self.detailPinchActive) {
            if (self.transitioningFullscreen || self.interactiveFullscreen || !self.playerView.canHandlePinchFullscreen) {
                return;
            }
            self.detailPinchActive = YES;
            [self cancelScrollViewPanningInView:self.view];
            [self.playerView prepareForPinchFullscreenTransition];
            [self beginInteractiveFullscreen:self.detailPinchTargetFullscreen];
        }
        self.detailPinchProgress = progress;
        [self updateInteractiveFullscreen:progress];
        return;
    }
    if (gesture.state == UIGestureRecognizerStateEnded
        || gesture.state == UIGestureRecognizerStateCancelled
        || gesture.state == UIGestureRecognizerStateFailed) {
        BOOL complete = NO;
        if (gesture.state == UIGestureRecognizerStateEnded && self.detailPinchActive) {
            CGFloat velocity = gesture.velocity;
            BOOL rightDirection = self.detailPinchTargetFullscreen ? velocity > 0.8 : velocity < -0.8;
            complete = self.detailPinchProgress >= 0.35 || (rightDirection && self.detailPinchProgress > 0.08);
        }
        if (self.detailPinchActive) {
            [self finishInteractiveFullscreen:complete target:self.detailPinchTargetFullscreen];
        }
        self.detailPinchActive = NO;
        self.detailPinchProgress = 0;
        BNTrace(@"detail fullscreen_pinch end target=%d complete=%d scale=%.2f",
                self.detailPinchTargetFullscreen, complete, gesture.scale);
    }
}

- (CGAffineTransform)fullscreenTransformFromPlaceholder:(CGRect)placeholderFrame toBounds:(CGRect)bounds {
    if (CGRectGetWidth(placeholderFrame) <= 0 || CGRectGetHeight(placeholderFrame) <= 0) {
        return CGAffineTransformIdentity;
    }
    CGFloat scale = MIN(CGRectGetWidth(bounds) / CGRectGetWidth(placeholderFrame),
                        CGRectGetHeight(bounds) / CGRectGetHeight(placeholderFrame));
    CGFloat dx = CGRectGetMidX(bounds) - CGRectGetMidX(placeholderFrame);
    CGFloat dy = CGRectGetMidY(bounds) - CGRectGetMidY(placeholderFrame);
    return CGAffineTransformConcat(CGAffineTransformMakeScale(scale, scale),
                                   CGAffineTransformMakeTranslation(dx, dy));
}

- (void)animatePlayerCornerRadiusFrom:(CGFloat)fromRadius to:(CGFloat)toRadius duration:(NSTimeInterval)duration {
    [self.playerView.layer removeAnimationForKey:@"cornerRadius"];
    CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"cornerRadius"];
    anim.fromValue = @(fromRadius);
    anim.toValue = @(toRadius);
    anim.duration = duration;
    anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [self.playerView.layer addAnimation:anim forKey:@"cornerRadius"];
    self.playerView.layer.cornerRadius = toRadius;
}

- (UIView *)fullscreenHostView {
    if (!self.inlineMode) return self.view;
    UIView *host = self.navigationController.view;
    if (!host) host = self.view.window;
    return host ?: self.view;
}

- (void)attachFullscreenViewsToHostIfNeeded:(UIView *)fsHost {
    if (!self.inlineMode || !fsHost || fsHost == self.view) return;
    if (self.fullscreenBackdrop.superview != fsHost) {
        self.fullscreenBackdrop.frame = fsHost.bounds;
        [fsHost addSubview:self.fullscreenBackdrop];
    } else {
        [fsHost bringSubviewToFront:self.fullscreenBackdrop];
    }
    if (self.playerView.superview != fsHost) {
        self.playerView.frame = [fsHost convertRect:self.playerPlaceholder.bounds fromView:self.playerPlaceholder];
        [fsHost addSubview:self.playerView];
    } else {
        [fsHost bringSubviewToFront:self.playerView];
    }
}

- (void)attachInlineFullscreenPinchGestureToHost:(UIView *)fsHost {
    if (!self.inlineMode || !fsHost || fsHost == self.view) return;
    if (!self.inlineFullscreenPinchGesture) {
        _inlineFullscreenPinchGesture = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(detailViewPinched:)];
        _inlineFullscreenPinchGesture.cancelsTouchesInView = NO;
        _inlineFullscreenPinchGesture.delegate = self;
    }
    UIView *currentView = self.inlineFullscreenPinchGesture.view;
    if (currentView && currentView != fsHost) {
        [currentView removeGestureRecognizer:self.inlineFullscreenPinchGesture];
    }
    if (self.inlineFullscreenPinchGesture.view != fsHost) {
        [fsHost addGestureRecognizer:self.inlineFullscreenPinchGesture];
    }
}

- (void)detachInlineFullscreenPinchGesture {
    if (self.inlineFullscreenPinchGesture.view) {
        [self.inlineFullscreenPinchGesture.view removeGestureRecognizer:self.inlineFullscreenPinchGesture];
    }
}

- (void)restoreFullscreenViewsToSelfViewIfNeeded {
    [self detachInlineFullscreenPinchGesture];
    if (!self.inlineMode || !self.isViewLoaded) return;
    if (self.fullscreenBackdrop.superview != self.view) {
        self.fullscreenBackdrop.frame = self.view.bounds;
        self.fullscreenBackdrop.hidden = YES;
        self.fullscreenBackdrop.alpha = 0.0;
        [self.view insertSubview:self.fullscreenBackdrop aboveSubview:self.contentView];
    }
    if (self.playerView.superview != self.view) {
        self.playerView.transform = CGAffineTransformIdentity;
        if (CGRectGetWidth(self.playerPlaceholder.bounds) > 0) {
            self.playerView.frame = [self.view convertRect:self.playerPlaceholder.bounds fromView:self.playerPlaceholder];
        }
        [self.view insertSubview:self.playerView aboveSubview:self.fullscreenBackdrop];
    }
}

- (void)beginInteractiveFullscreen:(BOOL)fullscreen {
    if (self.transitioningFullscreen) return;
    if (!fullscreen && self.fullscreenCommentsOpen) {
        [self setFullscreenCommentsOpen:NO animated:NO];
    }
    self.interactiveFullscreen = YES;
    self.interactiveTargetFullscreen = fullscreen;
    self.transitioningFullscreen = YES;
    [self.view layoutIfNeeded];
    UIView *fsHost = [self fullscreenHostView];
    if (self.inlineMode) {
        [self attachFullscreenViewsToHostIfNeeded:fsHost];
        if (fullscreen && self.inlineFullscreenChangedHandler) {
            self.inlineFullscreenChangedHandler(YES);
        }
    }
    CGRect hostBounds = fsHost.bounds;
    CGRect placeholderFrame = [fsHost convertRect:self.playerPlaceholder.bounds fromView:self.playerPlaceholder];
    CGAffineTransform fullTransform = [self fullscreenTransformFromPlaceholder:placeholderFrame toBounds:hostBounds];
    self.interactivePlaceholderFrame = placeholderFrame;
    self.interactiveFullscreenTransform = fullTransform;
    self.interactiveStartFrame = fullscreen ? placeholderFrame : hostBounds;
    self.interactiveEndFrame = fullscreen ? hostBounds : placeholderFrame;
    self.isFullscreen = fullscreen;
    [self.playerView setChromeHiddenForFullscreenTransition:YES animated:NO];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self.playerView.layer removeAnimationForKey:@"cornerRadius"];
    self.playerView.transform = CGAffineTransformIdentity;
    self.playerView.frame = placeholderFrame;
    CGFloat zeroRadius = 0.0;
    CGFloat coverRadius = [self restPlayerCornerRadius];
    if (fullscreen) {
        self.playerView.layer.cornerRadius = coverRadius;
    } else {
        self.playerView.transform = fullTransform;
        self.playerView.layer.cornerRadius = zeroRadius;
    }
    [self.playerView layoutIfNeeded];
    [CATransaction commit];
    [fsHost bringSubviewToFront:self.fullscreenBackdrop];
    [fsHost bringSubviewToFront:self.playerView];
    self.fullscreenBackdrop.frame = hostBounds;
    BOOL showFloatingEmbedded = !self.playerControlsVisible || self.playerView.hasPlaybackError;
    self.backButton.hidden = !showFloatingEmbedded;
    self.backButton.userInteractionEnabled = NO;
    [self.view bringSubviewToFront:self.backButton];
    self.fullscreenBackdrop.hidden = NO;
    self.fullscreenBackdrop.alpha = fullscreen ? 0 : 1;
    self.contentView.alpha = fullscreen ? 1 : 0;
    self.commentsCard.alpha = fullscreen ? 1 : 0;
    self.commentsDivider.alpha = fullscreen ? 1 : 0;
    self.backButton.alpha = (fullscreen && showFloatingEmbedded) ? 1 : 0;
    self.commentsCard.userInteractionEnabled = !fullscreen && (!self.compactVerticalLayout || self.selectedCompactTab == 1);
    self.panelNav.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;
    self.commentsController.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;
    if ([self.navigationController isKindOfClass:BNNavigationController.class]) {
        [(BNNavigationController *)self.navigationController setInteractivePopEnabled:!fullscreen];
    } else {
        self.navigationController.interactivePopGestureRecognizer.enabled = !fullscreen;
    }
    [self setNeedsStatusBarAppearanceUpdate];
    [self.navigationController setNeedsStatusBarAppearanceUpdate];
    BNTrace(@"detail fullscreen_pinch begin target=%d start=%@ end=%@", fullscreen,
            NSStringFromCGRect(self.interactiveStartFrame), NSStringFromCGRect(self.interactiveEndFrame));
}

- (void)updateInteractiveFullscreen:(CGFloat)progress {
    if (!self.interactiveFullscreen) return;
    CGFloat p = MAX(0, MIN(1, progress));
    CGFloat fullFactor = self.interactiveTargetFullscreen ? p : (1.0 - p);
    CGFloat targetScale = self.interactiveFullscreenTransform.a;
    CGFloat targetDx = self.interactiveFullscreenTransform.tx;
    CGFloat targetDy = self.interactiveFullscreenTransform.ty;
    CGFloat scale = 1.0 + (targetScale - 1.0) * fullFactor;
    CGFloat dx = targetDx * fullFactor;
    CGFloat dy = targetDy * fullFactor;
    self.playerView.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(scale, scale),
                                                        CGAffineTransformMakeTranslation(dx, dy));
    CGFloat contentAlpha = 1.0 - fullFactor;
    self.contentView.alpha = contentAlpha;
    self.commentsCard.alpha = contentAlpha;
    self.commentsDivider.alpha = contentAlpha;
    BOOL showFloatingEmbedded = !self.playerControlsVisible || self.playerView.hasPlaybackError;
    self.backButton.alpha = showFloatingEmbedded ? contentAlpha : 0.0;
    self.fullscreenBackdrop.alpha = fullFactor;
    CGFloat coverRadius = [self restPlayerCornerRadius];
    CGFloat currentRadius = coverRadius * (1.0 - fullFactor);
    self.playerView.layer.cornerRadius = currentRadius;
}

- (void)finishInteractiveFullscreen:(BOOL)complete target:(BOOL)targetFullscreen {
    if (!self.interactiveFullscreen) return;
    BOOL finalFullscreen = complete ? targetFullscreen : !targetFullscreen;
    CGAffineTransform targetTransform = finalFullscreen ? self.interactiveFullscreenTransform : CGAffineTransformIdentity;
    self.interactiveFullscreen = NO;
    self.interactiveTargetFullscreen = NO;
    self.isFullscreen = finalFullscreen;
    CGFloat coverRadius = [self restPlayerCornerRadius];
    CGFloat zeroRadius = 0.0;
    CGFloat targetRadius = finalFullscreen ? zeroRadius : coverRadius;
    CGFloat currentRadius = self.playerView.layer.cornerRadius;
    BOOL showFloatingEmbedded = !self.playerControlsVisible || self.playerView.hasPlaybackError;
    void (^animations)(void) = ^{
        self.playerView.transform = targetTransform;
        self.contentView.alpha = finalFullscreen ? 0 : 1;
        self.commentsCard.alpha = finalFullscreen ? 0 : 1;
        self.commentsDivider.alpha = finalFullscreen ? 0 : 1;
        self.backButton.alpha = (!finalFullscreen && showFloatingEmbedded) ? 1 : 0;
        self.fullscreenBackdrop.alpha = finalFullscreen ? 1 : 0;
    };
    __weak typeof(self) weakSelf = self;
    void (^completion)(BOOL) = ^(BOOL finished) {
        (void)finished;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        UIView *hostNow = [self fullscreenHostView];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.playerView.transform = CGAffineTransformIdentity;
        if (self.inlineMode && !finalFullscreen) {
            [self restoreFullscreenViewsToSelfViewIfNeeded];
        } else {
            self.playerView.frame = finalFullscreen
                ? hostNow.bounds
                : [self.view convertRect:self.playerPlaceholder.bounds fromView:self.playerPlaceholder];
            if (!finalFullscreen) self.fullscreenBackdrop.hidden = YES;
        }
        [self.playerView setFullscreen:finalFullscreen];
        [self.playerView layoutIfNeeded];
        [CATransaction commit];
        if (self.inlineMode && finalFullscreen) {
            [self attachInlineFullscreenPinchGestureToHost:hostNow];
        }
        [self.playerView setChromeHiddenForFullscreenTransition:NO animated:YES];
        self.transitioningFullscreen = NO;
        self.commentsCard.userInteractionEnabled = !finalFullscreen && (!self.compactVerticalLayout || self.selectedCompactTab == 1);
        self.panelNav.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;
        self.commentsController.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;
        if ([self.navigationController isKindOfClass:BNNavigationController.class]) {
            [(BNNavigationController *)self.navigationController setInteractivePopEnabled:!finalFullscreen];
        } else {
            self.navigationController.interactivePopGestureRecognizer.enabled = !finalFullscreen;
        }
        if (self.inlineMode && !finalFullscreen && self.inlineFullscreenChangedHandler) {
            self.inlineFullscreenChangedHandler(NO);
        }
        [self updateFloatingBackButtonOrder];
        [self setNeedsStatusBarAppearanceUpdate];
        [self.navigationController setNeedsStatusBarAppearanceUpdate];
        BNTrace(@"detail fullscreen_pinch end fullscreen=%d dur=%.2f", finalFullscreen, BNMotionPage);
    };
    if ([BNTheme sharedTheme].reduceMotion) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        animations();
        self.playerView.layer.cornerRadius = targetRadius;
        [CATransaction commit];
        completion(YES);
    } else {
        [self animatePlayerCornerRadiusFrom:currentRadius to:targetRadius duration:BNMotionPage];
        [UIView animateWithDuration:BNMotionPage
                              delay:0
             usingSpringWithDamping:BNMotionSpringDamping
              initialSpringVelocity:0.15
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:animations
                         completion:completion];
    }
}

- (void)setPlayerFullscreen:(BOOL)fullscreen {
    if (self.interactiveFullscreen || self.transitioningFullscreen) return;
    if (self.isFullscreen == fullscreen) return;
    if (!fullscreen && self.fullscreenCommentsOpen) {
        [self setFullscreenCommentsOpen:NO animated:NO];
    }
    [self.view layoutIfNeeded];
    self.isFullscreen = fullscreen;
    self.transitioningFullscreen = YES;
    BNTrace(@"detail fullscreen=%d dur=%.2f inline=%d", fullscreen, BNMotionPage, self.inlineMode ? 1 : 0);
    if ([self.navigationController isKindOfClass:BNNavigationController.class]) {
        [(BNNavigationController *)self.navigationController setInteractivePopEnabled:!fullscreen];
    } else {
        self.navigationController.interactivePopGestureRecognizer.enabled = !fullscreen;
    }
    UIView *fsHost = [self fullscreenHostView];
    if (self.inlineMode) {
        [self attachFullscreenViewsToHostIfNeeded:fsHost];
        if (fullscreen && self.inlineFullscreenChangedHandler) {
            self.inlineFullscreenChangedHandler(YES);
        }
    }
    [fsHost bringSubviewToFront:self.fullscreenBackdrop];
    [fsHost bringSubviewToFront:self.playerView];
    self.fullscreenBackdrop.frame = fsHost.bounds;
    BOOL showFloatingEmbedded = !self.playerControlsVisible || self.playerView.hasPlaybackError;
    self.backButton.hidden = !showFloatingEmbedded;
    self.backButton.userInteractionEnabled = NO;
    if (showFloatingEmbedded) {
        [self.view bringSubviewToFront:self.backButton];
    }

    CGRect placeholderFrame = [fsHost convertRect:self.playerPlaceholder.bounds fromView:self.playerPlaceholder];
    CGAffineTransform fullscreenTransform = [self fullscreenTransformFromPlaceholder:placeholderFrame toBounds:fsHost.bounds];
    CGFloat coverRadius = [self restPlayerCornerRadius];
    CGFloat zeroRadius = 0.0;
    self.playerView.clipsToBounds = YES;

    if ([BNTheme sharedTheme].reduceMotion) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self.playerView setChromeHiddenForFullscreenTransition:YES animated:NO];
        self.playerView.transform = CGAffineTransformIdentity;
        if (self.inlineMode && !fullscreen) {
            [self restoreFullscreenViewsToSelfViewIfNeeded];
        } else {
            self.playerView.frame = fullscreen ? fsHost.bounds : placeholderFrame;
            self.fullscreenBackdrop.hidden = !fullscreen;
            self.fullscreenBackdrop.alpha = fullscreen ? 1 : 0;
        }
        [self.playerView setFullscreen:fullscreen];
        [self.playerView layoutIfNeeded];
        self.contentView.alpha = fullscreen ? 0 : 1;
        self.commentsCard.alpha = fullscreen ? 0 : 1;
        self.commentsDivider.alpha = fullscreen ? 0 : 1;
        self.backButton.alpha = (!fullscreen && showFloatingEmbedded) ? 1 : 0;
        [CATransaction commit];
        if (self.inlineMode && fullscreen) {
            [self attachInlineFullscreenPinchGestureToHost:fsHost];
        }
        [self.playerView setChromeHiddenForFullscreenTransition:NO animated:NO];
        self.transitioningFullscreen = NO;
        self.commentsCard.userInteractionEnabled = !fullscreen && (!self.compactVerticalLayout || self.selectedCompactTab == 1);
        self.panelNav.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;
        self.commentsController.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;
        if (self.inlineMode && !fullscreen && self.inlineFullscreenChangedHandler) {
            self.inlineFullscreenChangedHandler(NO);
        }
        [self updateFloatingBackButtonOrder];
        [self setNeedsStatusBarAppearanceUpdate];
        [self.navigationController setNeedsStatusBarAppearanceUpdate];
    } else {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self.playerView.layer removeAnimationForKey:@"cornerRadius"];
        [self.playerView setChromeHiddenForFullscreenTransition:YES animated:NO];
        self.playerView.transform = CGAffineTransformIdentity;
        self.playerView.frame = placeholderFrame;
        if (fullscreen) {
            self.playerView.layer.cornerRadius = coverRadius;
            self.fullscreenBackdrop.hidden = NO;
            self.fullscreenBackdrop.alpha = 0;
            self.backButton.alpha = showFloatingEmbedded ? 1 : 0;
        } else {
            self.playerView.transform = fullscreenTransform;
            self.playerView.layer.cornerRadius = zeroRadius;
            self.fullscreenBackdrop.hidden = NO;
            self.fullscreenBackdrop.alpha = 1;
            self.backButton.alpha = 0;
        }
        [self.playerView layoutIfNeeded];
        [CATransaction commit];

        NSTimeInterval duration = BNMotionPage;
        CGFloat fromRadius = fullscreen ? coverRadius : zeroRadius;
        CGFloat toRadius = fullscreen ? zeroRadius : coverRadius;
        [self animatePlayerCornerRadiusFrom:fromRadius to:toRadius duration:duration];

        __weak typeof(self) weakSelf = self;
        [UIView animateWithDuration:duration
                              delay:0
             usingSpringWithDamping:BNMotionSpringDamping
              initialSpringVelocity:0.15
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            self.playerView.transform = fullscreen ? fullscreenTransform : CGAffineTransformIdentity;
            self.contentView.alpha = fullscreen ? 0 : 1;
            self.commentsCard.alpha = fullscreen ? 0 : 1;
            self.commentsDivider.alpha = fullscreen ? 0 : 1;
            self.backButton.alpha = (!fullscreen && showFloatingEmbedded) ? 1 : 0;
            self.fullscreenBackdrop.alpha = fullscreen ? 1 : 0;
        }
                         completion:^(BOOL finished) {
            (void)finished;
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            UIView *hostNow = [self fullscreenHostView];
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            self.playerView.transform = CGAffineTransformIdentity;
            if (self.inlineMode && !fullscreen) {
                [self restoreFullscreenViewsToSelfViewIfNeeded];
            } else {
                self.playerView.frame = fullscreen
                    ? hostNow.bounds
                    : [self.view convertRect:self.playerPlaceholder.bounds fromView:self.playerPlaceholder];
                if (!fullscreen) self.fullscreenBackdrop.hidden = YES;
            }
            [self.playerView setFullscreen:fullscreen];
            [self.playerView layoutIfNeeded];
            [CATransaction commit];
            if (self.inlineMode && fullscreen) {
                [self attachInlineFullscreenPinchGestureToHost:hostNow];
            }
            [self.playerView setChromeHiddenForFullscreenTransition:NO animated:YES];
            self.transitioningFullscreen = NO;
            self.commentsCard.userInteractionEnabled = !fullscreen && (!self.compactVerticalLayout || self.selectedCompactTab == 1);
            self.panelNav.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;
            self.commentsController.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;
            if (self.inlineMode && !fullscreen && self.inlineFullscreenChangedHandler) {
                self.inlineFullscreenChangedHandler(NO);
            }
            [self updateFloatingBackButtonOrder];
            [self setNeedsStatusBarAppearanceUpdate];
            [self.navigationController setNeedsStatusBarAppearanceUpdate];
        }];
    }
    if (fullscreen && !self.inlineMode && [BNAutomationAction(@"BN_AUTO_FULLSCREEN_EXIT") isEqualToString:@"1"]) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf setPlayerFullscreen:NO];
        });
    }
}

- (void)backTapped {
    if (self.fullscreenCommentsOpen) {
        [self setFullscreenCommentsOpen:NO animated:YES];
        return;
    }
    if (self.isFullscreen) {
        [self setPlayerFullscreen:NO];
        return;
    }
    if (self.inlineMode) {
        BNTrace(@"detail inline_back");
        BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
        if (panelNav && panelNav.viewControllers.count > 1 && panelNav.topViewController == self) {
            [panelNav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
            return;
        }
        if (self.inlineBackHandler) self.inlineBackHandler();
        return;
    }
    BNTrace(@"detail back");
    [self.navigationController popViewControllerAnimated:YES];
}

#pragma mark - Fullscreen comments drawer

- (CGFloat)fullscreenDrawerWidthForViewWidth:(CGFloat)viewWidth {
    if (viewWidth <= 0) return 380.0;
    return MAX(280.0, MIN(420.0, floor(viewWidth * 0.44)));
}

- (void)fullscreenDrawerScrimTapped {
    [self setFullscreenCommentsOpen:NO animated:YES];
}

- (void)toggleFullscreenCommentsDrawer {
    if (!self.isFullscreen || self.transitioningFullscreen || self.interactiveFullscreen) return;
    [self setFullscreenCommentsOpen:!self.fullscreenCommentsOpen animated:YES];
}

- (void)handleFullscreenCommentsDismissPan:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.draggingFullscreenCommentsDrawer = YES;
        [self.commentsCard.layer removeAllAnimations];
        [self.fullscreenDrawerScrim.layer removeAllAnimations];
        [self.commentsController dismissActiveComposer];
        [self.view endEditing:YES];
        [self cancelScrollViewPanningInView:self.commentsCard];
    }
    if (pan.state == UIGestureRecognizerStateBegan ||
        pan.state == UIGestureRecognizerStateChanged) {
        CGFloat tx = MAX(0.0, [pan translationInView:self.view].x);
        CGFloat drawerW = MAX(1.0, [self fullscreenDrawerWidthForViewWidth:CGRectGetWidth(self.view.bounds)]);
        CGFloat progress = MIN(1.0, tx / drawerW);
        self.commentsCard.transform = CGAffineTransformMakeTranslation(tx, 0.0);
        self.fullscreenDrawerScrim.alpha = 1.0 - progress;
        return;
    }
    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled ||
        pan.state == UIGestureRecognizerStateFailed) {
        self.draggingFullscreenCommentsDrawer = NO;
        CGFloat tx = MAX(0.0, [pan translationInView:self.view].x);
        CGFloat vx = [pan velocityInView:self.view].x;
        CGFloat drawerW = MAX(1.0, [self fullscreenDrawerWidthForViewWidth:CGRectGetWidth(self.view.bounds)]);
        BOOL shouldClose = (pan.state == UIGestureRecognizerStateEnded) &&
                           ((tx >= drawerW * 0.28) || (vx >= 360.0 && tx >= 18.0)) &&
                           (vx >= -120.0);
        if (shouldClose) {
            BNTrace(@"detail fullscreen_comments swipe_close tx=%.0f vx=%.0f", tx, vx);
            [self setFullscreenCommentsOpen:NO animated:YES];
        } else {
            NSTimeInterval duration = [BNTheme sharedTheme].reduceMotion ? 0.01 : BNMotionPanel;
            [UIView animateWithDuration:duration
                                  delay:0
                 usingSpringWithDamping:0.88
                  initialSpringVelocity:0.15
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                             animations:^{
                self.commentsCard.transform = CGAffineTransformIdentity;
                self.fullscreenDrawerScrim.alpha = 1.0;
            } completion:nil];
        }
    }
}

- (void)setFullscreenCommentsOpen:(BOOL)open animated:(BOOL)animated {
    if (_fullscreenCommentsOpen == open) return;
    if (open && (!self.isFullscreen || self.transitioningFullscreen || self.interactiveFullscreen || self.playerTornDown)) {
        return;
    }
    _fullscreenCommentsOpen = open;
    self.draggingFullscreenCommentsDrawer = NO;
    UIView *fsHost = [self fullscreenHostView];
    CGFloat viewW = CGRectGetWidth(fsHost.bounds);
    CGFloat drawerW = [self fullscreenDrawerWidthForViewWidth:viewW];
    UIEdgeInsets safe = BNRuntimeSafeAreaInsets(fsHost);
    NSTimeInterval duration = [BNTheme sharedTheme].reduceMotion ? 0.01 : BNMotionPanel;

    if (open) {
        [self.panelNav dismissAllInputs];
        [self.commentsController dismissActiveComposer];
        [self.view endEditing:YES];
        [NSLayoutConstraint deactivateConstraints:self.wideCommentsConstraints];
        [NSLayoutConstraint deactivateConstraints:self.compactCommentsConstraints];
        self.drawerHeaderHeightConstraint.constant = 48.0;
        self.fullscreenDrawerHeader.hidden = NO;
        [self applyCommentsCardAppearance];
        self.playerView.fullscreenControlsRightInset = drawerW;

        self.commentsCard.hidden = NO;
        self.commentsCard.alpha = 1.0;
        self.commentsCard.userInteractionEnabled = YES;
        self.panelNav.view.userInteractionEnabled = YES;
        self.commentsController.view.userInteractionEnabled = YES;

        if (self.inlineMode && fsHost != self.view) {
            [NSLayoutConstraint deactivateConstraints:self.fullscreenScrimSelfConstraints];
            [NSLayoutConstraint deactivateConstraints:self.fullscreenDrawerConstraints];
            if (self.inlineHostDrawerConstraints) [NSLayoutConstraint deactivateConstraints:self.inlineHostDrawerConstraints];
            if (self.inlineHostDrawerScrimConstraints) [NSLayoutConstraint deactivateConstraints:self.inlineHostDrawerScrimConstraints];
            if (self.inlineHostComposerScrimConstraints) [NSLayoutConstraint deactivateConstraints:self.inlineHostComposerScrimConstraints];

            [fsHost insertSubview:self.fullscreenDrawerScrim aboveSubview:self.playerView];
            [fsHost insertSubview:self.composerDimScrim aboveSubview:self.fullscreenDrawerScrim];
            [fsHost insertSubview:self.commentsCard aboveSubview:self.composerDimScrim];

            self.inlineHostDrawerTopConstraint = [self.commentsCard.topAnchor constraintEqualToAnchor:fsHost.topAnchor constant:safe.top];
            self.inlineHostDrawerWidthConstraint = [self.commentsCard.widthAnchor constraintEqualToConstant:drawerW];
            self.inlineHostDrawerConstraints = @[
                self.inlineHostDrawerTopConstraint,
                [self.commentsCard.trailingAnchor constraintEqualToAnchor:fsHost.trailingAnchor],
                [self.commentsCard.bottomAnchor constraintEqualToAnchor:fsHost.bottomAnchor],
                self.inlineHostDrawerWidthConstraint,
            ];
            self.inlineHostDrawerScrimConstraints = @[
                [self.fullscreenDrawerScrim.topAnchor constraintEqualToAnchor:fsHost.topAnchor],
                [self.fullscreenDrawerScrim.leadingAnchor constraintEqualToAnchor:fsHost.leadingAnchor],
                [self.fullscreenDrawerScrim.trailingAnchor constraintEqualToAnchor:fsHost.trailingAnchor],
                [self.fullscreenDrawerScrim.bottomAnchor constraintEqualToAnchor:fsHost.bottomAnchor],
            ];
            self.inlineHostComposerScrimConstraints = @[
                [self.composerDimScrim.topAnchor constraintEqualToAnchor:fsHost.topAnchor],
                [self.composerDimScrim.leadingAnchor constraintEqualToAnchor:fsHost.leadingAnchor],
                [self.composerDimScrim.trailingAnchor constraintEqualToAnchor:fsHost.trailingAnchor],
                [self.composerDimScrim.bottomAnchor constraintEqualToAnchor:fsHost.bottomAnchor],
            ];
            [NSLayoutConstraint activateConstraints:self.inlineHostDrawerScrimConstraints];
            [NSLayoutConstraint activateConstraints:self.inlineHostComposerScrimConstraints];
            [NSLayoutConstraint activateConstraints:self.inlineHostDrawerConstraints];
        } else {
            self.fullscreenDrawerTopConstraint.constant = safe.top;
            self.fullscreenDrawerWidthConstraint.constant = drawerW;
            [NSLayoutConstraint activateConstraints:self.fullscreenDrawerConstraints];
            [self.view insertSubview:self.fullscreenDrawerScrim aboveSubview:self.playerView];
            [self.view insertSubview:self.composerDimScrim aboveSubview:self.fullscreenDrawerScrim];
            [self.view insertSubview:self.commentsCard aboveSubview:self.composerDimScrim];
        }

        self.commentsCard.transform = CGAffineTransformIdentity;
        [fsHost layoutIfNeeded];
        if (animated && ![BNTheme sharedTheme].reduceMotion && fsHost.window != nil) {
            self.fullscreenDrawerScrim.hidden = NO;
            self.fullscreenDrawerScrim.alpha = 0.0;
            self.commentsCard.transform = CGAffineTransformMakeTranslation(drawerW, 0.0);
            [UIView animateWithDuration:duration
                                  delay:0
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                             animations:^{
                self.fullscreenDrawerScrim.alpha = 1.0;
                self.commentsCard.transform = CGAffineTransformIdentity;
            } completion:nil];
        } else {
            self.fullscreenDrawerScrim.hidden = NO;
            self.fullscreenDrawerScrim.alpha = 1.0;
            self.commentsCard.transform = CGAffineTransformIdentity;
        }
        BOOL swipeReady = (self.fullscreenCommentsDismissPan != nil &&
                           self.fullscreenCommentsDismissPan.view == self.commentsCard &&
                           self.fullscreenCommentsDismissPan.enabled);
        BNTrace(@"detail fullscreen_comments open=1 width=%.0f swipe_pan_ready=%d", drawerW, swipeReady ? 1 : 0);
        return;
    }

    [self.panelNav dismissAllInputs];
    [self.commentsController dismissActiveComposer];
    [self.view endEditing:YES];
    [self setComposerModalActive:NO];
    self.playerView.fullscreenControlsRightInset = 0.0;

    __weak typeof(self) weakSelf = self;
    void (^restoreEmbedded)(void) = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.fullscreenCommentsOpen) return;
        [NSLayoutConstraint deactivateConstraints:self.fullscreenDrawerConstraints];
        if (self.inlineHostDrawerConstraints) {
            [NSLayoutConstraint deactivateConstraints:self.inlineHostDrawerConstraints];
            self.inlineHostDrawerConstraints = nil;
        }
        if (self.inlineHostDrawerScrimConstraints) {
            [NSLayoutConstraint deactivateConstraints:self.inlineHostDrawerScrimConstraints];
            self.inlineHostDrawerScrimConstraints = nil;
        }
        if (self.inlineHostComposerScrimConstraints) {
            [NSLayoutConstraint deactivateConstraints:self.inlineHostComposerScrimConstraints];
            self.inlineHostComposerScrimConstraints = nil;
        }
        self.inlineHostDrawerTopConstraint = nil;
        self.inlineHostDrawerWidthConstraint = nil;

        self.drawerHeaderHeightConstraint.constant = 0.0;
        self.fullscreenDrawerHeader.hidden = YES;
        self.commentsCard.transform = CGAffineTransformIdentity;
        [self applyCommentsCardAppearance];
        self.fullscreenDrawerScrim.hidden = YES;
        self.fullscreenDrawerScrim.alpha = 0.0;
        if (self.fullscreenDrawerScrim.superview != self.view) {
            [self.view insertSubview:self.fullscreenDrawerScrim belowSubview:self.backButton];
        }
        if (self.commentsCard.superview != self.view) {
            [self.view insertSubview:self.commentsCard belowSubview:self.backButton];
        }
        if (self.composerDimScrim.superview != self.view) {
            [self.view insertSubview:self.composerDimScrim belowSubview:self.commentsCard];
        } else {
            [self.view insertSubview:self.composerDimScrim belowSubview:self.commentsCard];
        }
        [NSLayoutConstraint activateConstraints:self.fullscreenScrimSelfConstraints];
        [NSLayoutConstraint activateConstraints:(self.compactVerticalLayout ? self.compactCommentsConstraints : self.wideCommentsConstraints)];

        if (self.isFullscreen) {
            self.commentsCard.alpha = 0.0;
            self.commentsCard.userInteractionEnabled = NO;
            self.panelNav.view.userInteractionEnabled = NO;
            self.commentsController.view.userInteractionEnabled = NO;
            if (self.compactVerticalLayout) {
                self.commentsCard.hidden = (self.selectedCompactTab != 1);
            }
            if (self.fullscreenBackdrop.superview == self.view) {
                [self.view insertSubview:self.commentsCard belowSubview:self.fullscreenBackdrop];
            }
        } else {
            self.commentsCard.alpha = 1.0;
            self.commentsCard.hidden = self.compactVerticalLayout ? (self.selectedCompactTab != 1) : NO;
            self.commentsCard.userInteractionEnabled = self.compactVerticalLayout ? (self.selectedCompactTab == 1) : YES;
            self.panelNav.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;
            self.commentsController.view.userInteractionEnabled = self.commentsCard.userInteractionEnabled;
            [self.view insertSubview:self.commentsCard belowSubview:self.backButton];
            if (self.compactVerticalLayout) {
                [self applyCompactTabSelectionAnimated:NO];
            }
        }
        [self.view layoutIfNeeded];
        [self updateFloatingBackButtonOrder];
        if (!self.inlineMode && ![self hasActiveTextResponderInView:self.view]) {
            [self becomeFirstResponder];
        }
    };

    if (animated && ![BNTheme sharedTheme].reduceMotion && self.commentsCard.window != nil) {
        UIViewAnimationOptions curveOption = (self.commentsCard.transform.tx > 1.0)
            ? UIViewAnimationOptionCurveEaseOut
            : UIViewAnimationOptionCurveEaseIn;
        [UIView animateWithDuration:duration
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | curveOption
                         animations:^{
            self.fullscreenDrawerScrim.alpha = 0.0;
            self.commentsCard.transform = CGAffineTransformMakeTranslation(drawerW, 0.0);
        } completion:^(BOOL finished) {
            (void)finished;
            restoreEmbedded();
        }];
    } else {
        restoreEmbedded();
    }
    BNTrace(@"detail fullscreen_comments open=0");
}

#pragma mark - Hardware keyboard shortcuts & reachability

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (BOOL)hasActiveTextResponderInView:(UIView *)view {
    if (!view) return NO;
    if (view.isFirstResponder && ([view isKindOfClass:UITextField.class] || [view isKindOfClass:UITextView.class])) {
        return YES;
    }
    for (UIView *subview in view.subviews) {
        if ([self hasActiveTextResponderInView:subview]) return YES;
    }
    return NO;
}

- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    if (action == @selector(keySpacePressed)
        || action == @selector(keySeekBackwardPressed)
        || action == @selector(keySeekForwardPressed)
        || action == @selector(keyFullscreenPressed)) {
        return !self.playerTornDown && ![self hasActiveTextResponderInView:self.view];
    }
    if (action == @selector(keyEscapePressed)) {
        return !self.playerTornDown;
    }
    return [super canPerformAction:action withSender:sender];
}

- (NSArray<UIKeyCommand *> *)keyCommands {
    return @[
        [UIKeyCommand keyCommandWithInput:@" " modifierFlags:0 action:@selector(keySpacePressed) discoverabilityTitle:@"播放/暂停"],
        [UIKeyCommand keyCommandWithInput:UIKeyInputLeftArrow modifierFlags:0 action:@selector(keySeekBackwardPressed) discoverabilityTitle:@"后退 5 秒"],
        [UIKeyCommand keyCommandWithInput:UIKeyInputRightArrow modifierFlags:0 action:@selector(keySeekForwardPressed) discoverabilityTitle:@"前进 5 秒"],
        [UIKeyCommand keyCommandWithInput:@"f" modifierFlags:0 action:@selector(keyFullscreenPressed) discoverabilityTitle:@"切换全屏"],
        [UIKeyCommand keyCommandWithInput:UIKeyInputEscape modifierFlags:0 action:@selector(keyEscapePressed) discoverabilityTitle:@"关闭/返回"],
    ];
}

- (void)keySpacePressed {
    [self.playerView togglePlayPauseFromKeyboard];
}

- (void)keySeekBackwardPressed {
    [self.playerView seekByDeltaSeconds:-5.0];
}

- (void)keySeekForwardPressed {
    [self.playerView seekByDeltaSeconds:5.0];
}

- (void)keyFullscreenPressed {
    if (self.transitioningFullscreen || self.interactiveFullscreen) return;
    [self setPlayerFullscreen:!self.isFullscreen];
}

- (void)keyEscapePressed {
    if ([self hasActiveTextResponderInView:self.view] || self.composerModalActive) {
        [self.panelNav dismissAllInputs];
        [self.commentsController dismissActiveComposer];
        [self.view endEditing:YES];
        [self setComposerModalActive:NO];
        [self becomeFirstResponder];
        return;
    }
    if (self.expandedInlineSpace) {
        [self setInlineUserSpace:self.expandedInlineSpace expandedFullscreen:NO animated:YES];
        return;
    }
    if (self.panelNav.viewControllers.count > 1) {
        UIViewController *topVC = self.panelNav.topViewController;
        if ([topVC isKindOfClass:[BNVideoDetailViewController class]]) {
            BNVideoDetailViewController *detail = (BNVideoDetailViewController *)topVC;
            if (detail.fullscreenCommentsOpen || detail.isFullscreen) {
                [detail handleInlineEscapeKey];
                return;
            }
        }
        [self.panelNav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
        return;
    }
    if ([self.commentsController handleEscapeKeyInInlineStack]) {
        return;
    }
    if (self.fullscreenCommentsOpen) {
        [self setFullscreenCommentsOpen:NO animated:YES];
        return;
    }
    if (self.isFullscreen) {
        [self setPlayerFullscreen:NO];
        return;
    }
    [self backTapped];
}

- (void)networkReachabilityChanged:(NSNotification *)note {
    (void)note;
    if (self.playerTornDown || ![BNNetworkMonitor sharedMonitor].reachable) return;
    if (self.loadingDetail || self.loadingPlayback) return;
    if (self.playerView.hasPlaybackError || (!self.detailLoaded && self.parallelPlaybackFailed)) {
        BNTrace(@"detail reachability_retry bvid=%@", self.video.bvid ?: @"");
        [self retryPlayback];
    }
}

#pragma mark - Theme

- (void)themeChanged:(NSNotification *)note {
    [self applyTheme];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.view.backgroundColor = [theme color:BNColorRoleBackground];
    self.titleLabel.attributedText = [self titleAttributedString:self.video.title ?: self.titleLabel.text ?: @""];
    [self.titleChevronButton setImage:[theme iconNamed:@"chevron-down" size:20 filled:NO] forState:UIControlStateNormal];
    self.titleChevronButton.tintColor = [theme color:BNColorRoleTextTertiary];

    self.metaPlayIconView.image = [theme iconNamed:@"bili-play" size:16 filled:NO];
    self.metaPlayIconView.tintColor = [theme color:BNColorRoleTextSecondary];
    self.metaPlayCountLabel.font = [theme monospacedFont:BNTextRoleDetailMeta];
    self.metaPlayCountLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.metaDanmakuIconView.image = [theme iconNamed:@"bili-danmaku" size:16 filled:NO];
    self.metaDanmakuIconView.tintColor = [theme color:BNColorRoleTextSecondary];
    self.metaDanmakuCountLabel.font = [theme monospacedFont:BNTextRoleDetailMeta];
    self.metaDanmakuCountLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.metaDateLabel.font = [theme font:BNTextRoleDetailMeta];
    self.metaDateLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.metaWatchingIconView.image = [theme iconNamed:@"people" size:16 filled:NO];
    self.metaWatchingIconView.tintColor = [theme color:BNColorRoleTextSecondary];
    self.metaWatchingLabel.font = [theme monospacedFont:BNTextRoleDetailMeta];
    self.metaWatchingLabel.textColor = [theme color:BNColorRoleTextSecondary];

    self.authorLabel.font = [theme font:BNTextRoleDetailAuthor];
    self.authorLabel.textColor = self.video.authorVip
        ? [theme color:BNColorRoleAccentText]
        : [theme color:BNColorRoleTextPrimary];
    self.infoScrollView.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    self.descriptionTextView.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    self.descriptionTextView.linkTextAttributes = @{NSForegroundColorAttributeName: [theme color:BNColorRoleAccentText]};
    self.bvidCopyChipButton.titleLabel.font = [theme monospacedFont:BNTextRoleMicro];
    [self.bvidCopyChipButton setTitleColor:[theme color:BNColorRoleTextSecondary] forState:UIControlStateNormal];
    self.bvidCopyChipButton.backgroundColor = [theme color:BNColorRoleControlFill];
    self.bvidCopyChipButton.layer.cornerRadius = [theme radius:BNRadiusChip];
    self.copyrightNoticeLabel.font = [theme font:BNTextRoleCommentTime];
    self.copyrightNoticeLabel.textColor = [theme color:BNColorRoleTextTertiary];

    self.commentsDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    self.composerDimScrim.backgroundColor = [[theme color:BNColorRoleOverlay] colorWithAlphaComponent:0.55];
    self.fullscreenDrawerScrim.backgroundColor = [[theme color:BNColorRoleMediaScrim] colorWithAlphaComponent:0.32];
    self.fullscreenDrawerHeader.backgroundColor = [theme color:BNColorRoleSurface];
    self.drawerTitleLabel.font = [theme font:BNTextRoleSectionTitle];
    self.drawerTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    [self.drawerCloseButton setImage:[theme iconNamed:@"close" size:BNIconSizeMedium filled:NO] forState:UIControlStateNormal];
    self.drawerCloseButton.tintColor = [theme color:BNColorRoleTextSecondary];
    self.drawerSeparator.backgroundColor = [theme color:BNColorRoleSeparator];
    [self applyCommentsCardAppearance];
    [self applyCompactTabTheme];
    self.fansLabel.font = [theme font:BNTextRoleCommentTime];
    self.fansLabel.textColor = [theme color:BNColorRoleTextTertiary];
    [self.actionBar applyTheme];
    [self updateFollowButton];
    [self updateLaterButton];
    [self.panelNav applyTheme];
    if (self.expandedInlineSpace) {
        [self.expandedInlineSpace applyTheme];
    }
    self.avatarView.backgroundColor = [theme color:BNColorRoleControlFill];
    BNStyleAvatarRing(self.avatarView);
    self.avatarInitialLabel.font = [theme font:BNTextRoleBody];
    self.avatarInitialLabel.textColor = [theme color:BNColorRoleTextSecondary];
    [self.backButton applyTheme];

    self.collectionHeaderBar.backgroundColor = [theme color:BNColorRoleControlFill];
    self.collectionHeaderBar.layer.cornerRadius = [theme radius:BNRadiusControl];
    self.collectionIconView.image = [theme iconNamed:@"eplist" size:16 filled:NO];
    self.collectionIconView.tintColor = [theme color:BNColorRoleTextSecondary];
    self.collectionChevronView.image = [theme iconNamed:@"chevron-down" size:16 filled:NO];
    self.collectionChevronView.tintColor = [theme color:BNColorRoleTextTertiary];
    self.collectionHeaderLabel.font = [theme font:BNTextRoleButton];
    self.collectionHeaderLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.collectionCountLabel.font = [theme monospacedFont:BNTextRoleMicro];
    self.collectionCountLabel.textColor = [theme color:BNColorRoleTextSecondary];
    for (UICollectionViewCell *cell in self.collectionView.visibleCells) {
        if ([cell isKindOfClass:BNCollectionEpisodeCell.class]) {
            [(BNCollectionEpisodeCell *)cell applyTheme];
        }
    }

    for (UIView *sub in self.relatedStackView.arrangedSubviews) {
        if ([sub isKindOfClass:BNRelatedVideoRow.class]) [(BNRelatedVideoRow *)sub applyTheme];
    }

    for (UIView *sub in self.tagsFlowContainer.subviews) {
        if ([sub isKindOfClass:UIButton.class]) {
            UIButton *btn = (UIButton *)sub;
            btn.titleLabel.font = [theme font:BNTextRoleMicro];
            [btn setTitleColor:[theme color:BNColorRoleTextSecondary] forState:UIControlStateNormal];
            btn.backgroundColor = [theme color:BNColorRoleControlFill];
            btn.layer.cornerRadius = [theme radius:BNRadiusControl];
        }
    }

    if (self.descriptionFullText.length) {
        BOOL placeholder = [self.descriptionFullText isEqualToString:@"暂无简介"];
        self.descriptionTextView.attributedText = [self descriptionAttributedStringForText:self.descriptionFullText placeholder:placeholder];
        self.descriptionMeasuredWidth = 0;
        self.descriptionNeedsMeasurement = YES;
        [self measureAndApplyDescriptionIfNeeded];
    }
    if (self.inlineSpaceDimView) {
        self.inlineSpaceDimView.backgroundColor = [theme color:BNColorRoleOverlay];
    }
    if (self.inlineSpaceClipView) {
        self.inlineSpaceClipView.backgroundColor = [theme color:BNColorRoleBackground];
    }
    [self setNeedsStatusBarAppearanceUpdate];
}

#pragma mark - Tags, collection, related & in-place switch

- (void)buildExtraSections {
    _extraStackView = [UIStackView new];
    _extraStackView = [UIStackView new];
    _extraStackView.translatesAutoresizingMaskIntoConstraints = NO;
    _extraStackView.axis = UILayoutConstraintAxisVertical;
    _extraStackView.spacing = 6;
    [_infoBodyView addSubview:_extraStackView];

    _collectionSection = [UIView new];
    _collectionSection.translatesAutoresizingMaskIntoConstraints = NO;
    _collectionSection.hidden = YES;

    _collectionHeaderBar = [UIControl new];
    _collectionHeaderBar.translatesAutoresizingMaskIntoConstraints = NO;
    _collectionHeaderBar.layer.masksToBounds = YES;
    [_collectionHeaderBar addTarget:self action:@selector(collectionHeaderTapped) forControlEvents:UIControlEventTouchUpInside];
    [_collectionSection addSubview:_collectionHeaderBar];

    _collectionIconView = [UIImageView new];
    _collectionIconView.translatesAutoresizingMaskIntoConstraints = NO;
    _collectionIconView.contentMode = UIViewContentModeScaleAspectFit;
    _collectionIconView.userInteractionEnabled = NO;
    [_collectionHeaderBar addSubview:_collectionIconView];

    _collectionHeaderLabel = [UILabel new];
    _collectionHeaderLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _collectionHeaderLabel.numberOfLines = 1;
    _collectionHeaderLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _collectionHeaderLabel.userInteractionEnabled = NO;
    [_collectionHeaderBar addSubview:_collectionHeaderLabel];

    _collectionCountLabel = [UILabel new];
    _collectionCountLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _collectionCountLabel.userInteractionEnabled = NO;
    [_collectionCountLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_collectionHeaderBar addSubview:_collectionCountLabel];

    _collectionChevronView = [UIImageView new];
    _collectionChevronView.translatesAutoresizingMaskIntoConstraints = NO;
    _collectionChevronView.contentMode = UIViewContentModeScaleAspectFit;
    _collectionChevronView.userInteractionEnabled = NO;
    [_collectionHeaderBar addSubview:_collectionChevronView];

    UICollectionViewFlowLayout *collectionLayout = [UICollectionViewFlowLayout new];
    collectionLayout.scrollDirection = UICollectionViewScrollDirectionHorizontal;
    collectionLayout.itemSize = CGSizeMake(160.0, 56.0);
    collectionLayout.minimumLineSpacing = 8.0;
    collectionLayout.minimumInteritemSpacing = 8.0;
    _collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:collectionLayout];
    _collectionView.translatesAutoresizingMaskIntoConstraints = NO;
    _collectionView.backgroundColor = UIColor.clearColor;
    _collectionView.showsHorizontalScrollIndicator = NO;
    _collectionView.dataSource = self;
    _collectionView.delegate = self;
    [_collectionView registerClass:BNCollectionEpisodeCell.class forCellWithReuseIdentifier:@"BNCollectionEpisodeCell"];
    [_collectionSection addSubview:_collectionView];

    _collectionFadeMask = [CAGradientLayer layer];
    _collectionFadeMask.colors = @[
        (id)[UIColor whiteColor].CGColor,
        (id)[UIColor whiteColor].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
    ];
    _collectionFadeMask.locations = @[@0.0, @0.90, @1.0];
    _collectionFadeMask.startPoint = CGPointMake(0.0, 0.5);
    _collectionFadeMask.endPoint = CGPointMake(1.0, 0.5);

    _collectionExpanded = YES;
    _activeCollectionIndex = NSNotFound;
    _collectionStripTopConstraint = [_collectionView.topAnchor constraintEqualToAnchor:_collectionHeaderBar.bottomAnchor constant:10];
    _collectionStripHeightConstraint = [_collectionView.heightAnchor constraintEqualToConstant:56];
    [NSLayoutConstraint activateConstraints:@[
        [_collectionHeaderBar.topAnchor constraintEqualToAnchor:_collectionSection.topAnchor],
        [_collectionHeaderBar.leadingAnchor constraintEqualToAnchor:_collectionSection.leadingAnchor],
        [_collectionHeaderBar.trailingAnchor constraintEqualToAnchor:_collectionSection.trailingAnchor],
        [_collectionHeaderBar.heightAnchor constraintEqualToConstant:44],

        [_collectionIconView.leadingAnchor constraintEqualToAnchor:_collectionHeaderBar.leadingAnchor constant:12],
        [_collectionIconView.centerYAnchor constraintEqualToAnchor:_collectionHeaderBar.centerYAnchor],
        [_collectionIconView.widthAnchor constraintEqualToConstant:16],
        [_collectionIconView.heightAnchor constraintEqualToConstant:16],

        [_collectionHeaderLabel.centerYAnchor constraintEqualToAnchor:_collectionHeaderBar.centerYAnchor],
        [_collectionHeaderLabel.leadingAnchor constraintEqualToAnchor:_collectionIconView.trailingAnchor constant:8],
        [_collectionHeaderLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_collectionCountLabel.leadingAnchor constant:-8],

        [_collectionChevronView.trailingAnchor constraintEqualToAnchor:_collectionHeaderBar.trailingAnchor constant:-12],
        [_collectionChevronView.centerYAnchor constraintEqualToAnchor:_collectionHeaderBar.centerYAnchor],
        [_collectionChevronView.widthAnchor constraintEqualToConstant:16],
        [_collectionChevronView.heightAnchor constraintEqualToConstant:16],

        [_collectionCountLabel.centerYAnchor constraintEqualToAnchor:_collectionHeaderBar.centerYAnchor],
        [_collectionCountLabel.trailingAnchor constraintEqualToAnchor:_collectionChevronView.leadingAnchor constant:-6],

        _collectionStripTopConstraint,
        [_collectionView.leadingAnchor constraintEqualToAnchor:_collectionSection.leadingAnchor],
        [_collectionView.trailingAnchor constraintEqualToAnchor:_collectionSection.trailingAnchor],
        [_collectionView.bottomAnchor constraintEqualToAnchor:_collectionSection.bottomAnchor],
        _collectionStripHeightConstraint,
    ]];
    [_extraStackView addArrangedSubview:_collectionSection];

    _relatedSection = [UIView new];
    _relatedSection.translatesAutoresizingMaskIntoConstraints = NO;
    _relatedSection.hidden = YES;
    _relatedStackView = [UIStackView new];
    _relatedStackView.translatesAutoresizingMaskIntoConstraints = NO;
    _relatedStackView.axis = UILayoutConstraintAxisVertical;
    _relatedStackView.spacing = 0;
    [_relatedSection addSubview:_relatedStackView];
    [NSLayoutConstraint activateConstraints:@[
        [_relatedStackView.topAnchor constraintEqualToAnchor:_relatedSection.topAnchor],
        [_relatedStackView.leadingAnchor constraintEqualToAnchor:_relatedSection.leadingAnchor],
        [_relatedStackView.trailingAnchor constraintEqualToAnchor:_relatedSection.trailingAnchor],
        [_relatedStackView.bottomAnchor constraintEqualToAnchor:_relatedSection.bottomAnchor],
    ]];
    [_extraStackView addArrangedSubview:_relatedSection];
}

- (void)collectionHeaderTapped {
    self.collectionExpanded = !self.collectionExpanded;
    [self syncCollectionExpansionAnimated:YES];
}

- (void)syncCollectionExpansionAnimated:(BOOL)animated {
    BOOL expanded = self.collectionExpanded && self.collectionEpisodes.count > 0;
    self.collectionView.hidden = !expanded;
    self.collectionStripTopConstraint.constant = expanded ? 10.0 : 0.0;
    self.collectionStripHeightConstraint.constant = expanded ? 56.0 : 0.0;
    CGAffineTransform rot = expanded ? CGAffineTransformMakeRotation(M_PI) : CGAffineTransformIdentity;
    if (animated && ![BNTheme sharedTheme].reduceMotion) {
        [UIView animateWithDuration:BNMotionFade
                              delay:0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            self.collectionChevronView.transform = rot;
            [self.infoScrollView layoutIfNeeded];
        } completion:nil];
    } else {
        self.collectionChevronView.transform = rot;
    }
}

- (void)resetExtraSections {
    self.videoTags = @[];
    self.collectionEpisodes = @[];
    self.activeCollectionIndex = NSNotFound;
    self.relatedVideos = @[];
    self.tagsFlowMeasuredWidth = 0;
    self.tagsFlowHeightConstraint.constant = 0;
    self.tagsFlowContainer.hidden = YES;
    self.collectionSection.hidden = YES;
    self.relatedSection.hidden = YES;
    for (UIView *sub in self.tagsFlowContainer.subviews.copy) {
        [sub removeFromSuperview];
    }
    [self.collectionView reloadData];
    for (UIView *sub in self.relatedStackView.arrangedSubviews.copy) {
        if ([sub isKindOfClass:BNRelatedVideoRow.class]) [(BNRelatedVideoRow *)sub cancelCoverLoad];
        [self.relatedStackView removeArrangedSubview:sub];
        [sub removeFromSuperview];
    }
}

- (void)loadSecondaryMetadataForGeneration:(NSInteger)generation {
    NSString *bvid = self.video.bvid;
    if (!bvid.length) return;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchTagsForBvid:bvid completion:^(NSArray<BNVideoTag *> *tags, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.videoGeneration) return;
        self.videoTags = tags ?: @[];
        [self rebuildTagsSection];
    }];
    [[BNBiliClient sharedClient] fetchRelatedVideosForBvid:bvid completion:^(BNApiPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.videoGeneration) return;
        self.relatedVideos = page.videos ?: @[];
        [self rebuildRelatedSection];
    }];
    [self fetchOnlineWatchersForGeneration:generation];
}

- (void)fetchOnlineWatchersForGeneration:(NSInteger)generation {
    long long aid = self.video.aid;
    long long cid = self.video.cid;
    NSString *bvid = self.video.bvid;
    if (cid <= 0 || (!bvid.length && aid <= 0)) return;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchOnlineTotalForAid:aid cid:cid bvid:bvid completion:^(NSString *text, NSError *error) {
        (void)error;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.playerTornDown || generation != self.videoGeneration) return;
        NSString *clean = text.length ? text : nil;
        BOOL changed = (clean != self.onlineWatchersText && ![clean isEqualToString:self.onlineWatchersText]);
        self.onlineWatchersText = clean;
        if (changed) [self updateMetadata];
    }];
}

- (void)startOnlineWatchersTimer {
    if (self.onlineWatchersTimer || self.playerTornDown) return;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30.0 * NSEC_PER_SEC)),
                              (uint64_t)(30.0 * NSEC_PER_SEC),
                              (uint64_t)(2.0 * NSEC_PER_SEC));
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.playerTornDown) return;
        [self fetchOnlineWatchersForGeneration:self.videoGeneration];
    });
    self.onlineWatchersTimer = timer;
    dispatch_resume(timer);
}

- (void)stopOnlineWatchersTimer {
    if (!self.onlineWatchersTimer) return;
    dispatch_source_cancel(self.onlineWatchersTimer);
    self.onlineWatchersTimer = nil;
}

- (void)rebuildTagsSection {
    for (UIView *sub in self.tagsFlowContainer.subviews.copy) {
        [sub removeFromSuperview];
    }
    if (self.videoTags.count == 0) {
        self.tagsFlowContainer.hidden = YES;
        self.tagsFlowHeightConstraint.constant = 0;
        return;
    }
    BNTheme *theme = [BNTheme sharedTheme];
    NSInteger count = MIN((NSInteger)self.videoTags.count, 12);
    for (NSInteger index = 0; index < count; index++) {
        BNVideoTag *tag = self.videoTags[index];
        if (!tag.name.length) continue;
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.tag = index;
        btn.contentEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 10);
        [btn setTitle:[NSString stringWithFormat:@"# %@", tag.name] forState:UIControlStateNormal];
        btn.titleLabel.font = [theme font:BNTextRoleMicro];
        [btn setTitleColor:[theme color:BNColorRoleTextSecondary] forState:UIControlStateNormal];
        btn.backgroundColor = [theme color:BNColorRoleControlFill];
        btn.layer.cornerRadius = [theme radius:BNRadiusControl];
        btn.layer.masksToBounds = YES;
        [btn addTarget:self action:@selector(tagButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.tagsFlowContainer addSubview:btn];
    }
    self.tagsFlowContainer.hidden = (self.tagsFlowContainer.subviews.count == 0);
    self.tagsFlowMeasuredWidth = 0;
    [self layoutTagsFlowIfNeeded];
}

- (void)layoutTagsFlowIfNeeded {
    if (self.tagsFlowContainer.hidden || self.tagsFlowContainer.subviews.count == 0) {
        if (fabs(self.tagsFlowHeightConstraint.constant) > 0.5) {
            self.tagsFlowHeightConstraint.constant = 0;
        }
        return;
    }
    CGFloat maxWidth = CGRectGetWidth(self.tagsFlowContainer.bounds);
    if (maxWidth < 40.0) maxWidth = CGRectGetWidth(self.infoBodyView.bounds);
    if (maxWidth < 40.0) return;
    if (fabs(self.tagsFlowMeasuredWidth - maxWidth) < 0.5) return;
    self.tagsFlowMeasuredWidth = maxWidth;

    CGFloat x = 0.0;
    CGFloat y = 0.0;
    CGFloat gapX = 8.0;
    CGFloat gapY = 8.0;
    CGFloat chipH = 26.0;
    for (UIView *sub in self.tagsFlowContainer.subviews) {
        CGSize fit = [sub sizeThatFits:CGSizeMake(maxWidth, chipH)];
        CGFloat chipW = MIN(maxWidth, MAX(44.0, ceil(fit.width)));
        if (x > 0.0 && (x + chipW) > maxWidth) {
            x = 0.0;
            y += chipH + gapY;
        }
        sub.frame = CGRectMake(x, y, chipW, chipH);
        x += chipW + gapX;
    }
    CGFloat totalHeight = y + chipH;
    if (fabs(self.tagsFlowHeightConstraint.constant - totalHeight) > 0.5) {
        self.tagsFlowHeightConstraint.constant = totalHeight;
    }
}

- (void)rebuildCollectionSection {
    BNVideoCollection *collection = self.video.collection;
    NSArray<BNVideo *> *episodes = collection.episodes ?: @[];
    self.collectionEpisodes = episodes;
    if (episodes.count == 0) {
        self.activeCollectionIndex = NSNotFound;
        self.collectionSection.hidden = YES;
        [self.collectionView reloadData];
        return;
    }
    self.collectionHeaderLabel.text = collection.title.length ? [NSString stringWithFormat:@"合集 · %@", collection.title] : @"合集";
    NSInteger activeIdx = NSNotFound;
    for (NSInteger index = 0; index < (NSInteger)episodes.count; index++) {
        if ([episodes[index].bvid isEqualToString:self.video.bvid]) {
            activeIdx = index;
            break;
        }
    }
    self.activeCollectionIndex = activeIdx;
    self.collectionCountLabel.text = activeIdx != NSNotFound
        ? [NSString stringWithFormat:@"%ld/%lu", (long)(activeIdx + 1), (unsigned long)episodes.count]
        : [NSString stringWithFormat:@"共 %lu 集", (unsigned long)episodes.count];
    self.collectionSection.hidden = NO;
    [self syncCollectionExpansionAnimated:NO];
    [self.collectionView reloadData];
    if (activeIdx != NSNotFound) {
        NSIndexPath *path = [NSIndexPath indexPathForItem:activeIdx inSection:0];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (activeIdx < (NSInteger)self.collectionEpisodes.count) {
                [self.collectionView scrollToItemAtIndexPath:path
                                            atScrollPosition:UICollectionViewScrollPositionCenteredHorizontally
                                                    animated:NO];
            }
        });
    }
}

#pragma mark - Collection Strip

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    (void)collectionView;
    (void)section;
    return (NSInteger)self.collectionEpisodes.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    BNCollectionEpisodeCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"BNCollectionEpisodeCell" forIndexPath:indexPath];
    BNVideo *ep = self.collectionEpisodes[indexPath.item];
    BOOL active = (indexPath.item == self.activeCollectionIndex);
    [cell configureWithEpisode:ep index:indexPath.item active:active];
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    (void)collectionView;
    if (indexPath.item < 0 || indexPath.item >= (NSInteger)self.collectionEpisodes.count) return;
    BNVideo *ep = self.collectionEpisodes[indexPath.item];
    if (!ep.bvid.length || [ep.bvid isEqualToString:self.video.bvid]) return;
    [self switchToVideo:ep];
}

- (void)rebuildRelatedSection {
    for (UIView *sub in self.relatedStackView.arrangedSubviews.copy) {
        if ([sub isKindOfClass:BNRelatedVideoRow.class]) [(BNRelatedVideoRow *)sub cancelCoverLoad];
        [self.relatedStackView removeArrangedSubview:sub];
        [sub removeFromSuperview];
    }
    if (self.relatedVideos.count == 0) {
        self.relatedSection.hidden = YES;
        return;
    }
    NSInteger count = MIN((NSInteger)self.relatedVideos.count, 16);
    for (NSInteger index = 0; index < count; index++) {
        BNVideo *candidate = self.relatedVideos[index];
        if (!candidate.bvid.length || [candidate.bvid isEqualToString:self.video.bvid]) continue;
        BNRelatedVideoRow *row = [[BNRelatedVideoRow alloc] initWithVideo:candidate];
        [row addTarget:self action:@selector(relatedRowTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.relatedStackView addArrangedSubview:row];
    }
    self.relatedSection.hidden = (self.relatedStackView.arrangedSubviews.count == 0);
    [self rebuildRelatedMenuHandlerAndSeparators];
}

- (void)rebuildRelatedMenuHandlerAndSeparators {
    NSInteger total = (NSInteger)self.relatedStackView.arrangedSubviews.count;
    for (NSInteger i = 0; i < total; i++) {
        UIView *sub = self.relatedStackView.arrangedSubviews[i];
        if (![sub isKindOfClass:BNRelatedVideoRow.class]) continue;
        BNRelatedVideoRow *row = (BNRelatedVideoRow *)sub;
        row.showSeparator = (i < total - 1);
        __weak typeof(self) weakSelf = self;
        row.menuHandler = ^(BNVideo *targetVideo) {
            [weakSelf presentRelatedMenuForVideo:targetVideo];
        };
    }
}

- (void)presentRelatedMenuForVideo:(BNVideo *)video {
    if (!video) return;
    NSMutableArray<BNSheetRow *> *rows = [NSMutableArray array];
    if (video.aid > 0) {
        [rows addObject:[BNSheetRow rowWithTitle:@"加入稍后再看" subtitle:@"" identifier:1 selected:NO enabled:YES]];
    }
    if (video.authorMid > 0) {
        [rows addObject:[BNSheetRow rowWithTitle:@"查看 UP 主空间" subtitle:(video.author ?: @"") identifier:2 selected:NO enabled:YES]];
    }
    if (video.bvid.length) {
        [rows addObject:[BNSheetRow rowWithTitle:@"复制视频链接" subtitle:video.bvid identifier:3 selected:NO enabled:YES]];
    }
    if (rows.count == 0) return;
    BNInteractionSheet *sheet = [[BNInteractionSheet alloc] initWithTitle:(video.title.length ? video.title : @"视频操作")
                                                                message:@""
                                                                   rows:rows
                                                                   mode:BNSheetModeImmediate
                                                           confirmTitle:@""];
    self.activeSheet = sheet;
    __weak typeof(self) weakSelf = self;
    __weak BNInteractionSheet *weakSheet = sheet;
    sheet.dismissHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self && self.activeSheet == weakSheet) {
            self.activeSheet = nil;
            [self updateFloatingBackButtonOrder];
        }
    };
    sheet.rowHandler = ^(NSInteger index) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || index < 0 || index >= (NSInteger)rows.count) return;
        NSInteger ident = rows[index].identifier;
        [weakSheet dismiss];
        self.activeSheet = nil;
        [self updateFloatingBackButtonOrder];
        if (ident == 1) {
            if (![self ensureLoggedInForInteraction]) return;
            [[BNBiliClient sharedClient] setWatchLaterForAid:video.aid added:YES completion:^(BNLaterAction *action, NSError *error) {
                if (error) BNShowToast(error.localizedDescription ?: @"操作失败", YES);
                else BNShowToast(action.added ? @"已加入稍后再看" : @"已移出稍后再看", NO);
            }];
        } else if (ident == 2) {
            [self openUserSpaceMid:video.authorMid name:video.author avatar:video.authorAvatar];
        } else if (ident == 3 && video.bvid.length) {
            [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"https://www.bilibili.com/video/%@", video.bvid];
            BNShowToast(@"已复制链接", NO);
        }
    };
    [sheet showInView:self.view];
    [self updateFloatingBackButtonOrder];
}

- (void)tagButtonTapped:(UIButton *)sender {
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.videoTags.count) return;
    NSString *tagName = self.videoTags[index].name;
    if (!tagName.length) return;
    if (self.inlineMode && self.inlineOpenSearchHandler) {
        self.inlineOpenSearchHandler(tagName);
        return;
    }
    if (self.tagSelectionHandler) {
        self.tagSelectionHandler(tagName);
        return;
    }
    for (UIViewController *vc in self.navigationController.viewControllers) {
        if ([vc isKindOfClass:BNRootViewController.class]) {
            [(BNRootViewController *)vc openSearchWithKeyword:tagName];
            [self.navigationController popToViewController:vc animated:YES];
            return;
        }
    }
}

- (void)relatedRowTapped:(BNRelatedVideoRow *)row {
    if (!row.video.bvid.length) return;
    [self switchToVideo:row.video];
}

#pragma mark - Panel Navigation Helpers

- (BOOL)panelStackContainsInlineVideo {
    for (UIViewController *vc in self.panelNav.viewControllers) {
        if ([vc isKindOfClass:[BNVideoDetailViewController class]]) return YES;
    }
    return NO;
}

- (BOOL)panelStackHasFullscreenInlineVideo {
    for (UIViewController *vc in self.panelNav.viewControllers) {
        if ([vc isKindOfClass:[BNVideoDetailViewController class]]) {
            BNVideoDetailViewController *detail = (BNVideoDetailViewController *)vc;
            if (detail.isFullscreen || detail.isTransitioningOrInteractiveFullscreen) return YES;
        }
    }
    return NO;
}

- (BOOL)panelStackHasActiveImageViewer {
    Class imageViewerClass = NSClassFromString(@"BNImageViewerViewController");
    if (!imageViewerClass) return NO;
    for (UIViewController *vc in self.panelNav.viewControllers) {
        for (UIViewController *child in vc.childViewControllers) {
            if ([child isKindOfClass:imageViewerClass]) return YES;
        }
    }
    return NO;
}

- (void)pauseNonTopInlineVideosInPanelNav {
    UIViewController *top = self.panelNav.topViewController;
    for (UIViewController *vc in self.panelNav.viewControllers) {
        if (vc != top && [vc isKindOfClass:[BNVideoDetailViewController class]]) {
            [(BNVideoDetailViewController *)vc pausePlaybackForInlineStack];
        }
    }
}

- (void)handlePanelStackDidChange {
    [self pauseNonTopInlineVideosInPanelNav];
    if (self.inlineMode) return;
    if ([self panelStackContainsInlineVideo]) {
        [self.playerView pausePlayback];
        [self.playerView deactivateRemoteControls];
    } else if (!self.playerTornDown && !self.expandedInlineSpace && !self.commentsController.showingInlineVideo) {
        [self.playerView activateRemoteControls];
    }
    [self updateFloatingBackButtonOrder];
}

- (BNUserSpaceViewController *)makeInlineUserSpaceWithMid:(long long)mid
                                                     name:(nullable NSString *)name
                                                   avatar:(nullable NSString *)avatar {
    BNUserSpaceViewController *space = [[BNUserSpaceViewController alloc] initWithMid:mid name:name avatar:avatar];
    space.inlineMode = YES;
    __weak typeof(self) weakSelf = self;
    space.inlineBackgroundColorProvider = ^UIColor *{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return [[BNTheme sharedTheme] color:BNColorRoleSurface];
        return self.panelNav.panelBackgroundColor ?: [[BNTheme sharedTheme] color:BNColorRoleSurface];
    };
    space.inlineBackHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self.panelNav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
    };
    space.videoSelectionHandler = ^(BNVideo *video) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self pushInlineVideoDetail:video];
    };
    space.inlineOpenUserSpaceHandler = ^(long long targetMid, NSString *targetName, NSString * _Nullable targetAvatar) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self openUserSpaceMid:targetMid name:targetName avatar:targetAvatar];
    };
    space.inlineToggleFullscreenHandler = ^(BNUserSpaceViewController *targetSpace, BOOL wantsFullscreen) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self setInlineUserSpace:targetSpace expandedFullscreen:wantsFullscreen animated:YES];
    };
    space.fullscreenVideoSelectionHandler = ^(BNVideo *video) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !video.bvid.length) return;
        BNUserSpaceViewController *currentExpanded = self.expandedInlineSpace;
        BOOL sameVideo = ([video.bvid isEqualToString:self.video.bvid] && (video.cid <= 0 || video.cid == self.video.cid));
        if (sameVideo) {
            if (currentExpanded) {
                [self setInlineUserSpace:currentExpanded expandedFullscreen:NO animated:YES];
            }
            return;
        }
        self.didAutoPauseForInlineSpaceExpand = NO;
        if (currentExpanded) {
            [self setInlineUserSpace:currentExpanded expandedFullscreen:NO animated:NO];
        }
        [self.panelNav popToRootViewControllerAnimated:NO];
        [self.commentsController closeAllInlineViewControllersAnimated:NO];
        [self switchToVideo:video];
    };
    return space;
}

- (void)pushInlineVideoDetail:(BNVideo *)video {
    if (!video || !video.bvid.length || self.inlineMode) return;
    if (self.expandedInlineSpace) {
        self.didAutoPauseForInlineSpaceExpand = NO;
        [self setInlineUserSpace:self.expandedInlineSpace expandedFullscreen:NO animated:NO];
    }
    [self pauseNonTopInlineVideosInPanelNav];
    [self.playerView pausePlayback];
    [self.playerView deactivateRemoteControls];
    [self.panelNav dismissAllInputs];
    [self.view endEditing:YES];

    BNVideoDetailViewController *detail = [[BNVideoDetailViewController alloc] initWithVideo:video];
    detail.inlineMode = YES;
    __weak typeof(self) weakSelf = self;
    detail.inlineBackHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self.panelNav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
    };
    detail.inlineOpenUserSpaceHandler = ^(long long mid, NSString *name, NSString * _Nullable avatar) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self openUserSpaceMid:mid name:name avatar:avatar];
    };
    detail.inlineOpenSearchHandler = ^(NSString *keyword) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self.commentsController showInlineSearchWithKeyword:keyword];
    };
    [self.panelNav pushViewController:detail animated:![BNTheme sharedTheme].reduceMotion];
    BNTrace(@"detail push_inline_video bvid=%@ stack=%lu",
            video.bvid ?: @"", (unsigned long)self.panelNav.viewControllers.count);
}

- (void)openAuthorSpace {
    [self openUserSpaceMid:self.video.authorMid name:self.video.author avatar:self.video.authorAvatar];
}

- (void)openUserSpaceMid:(long long)mid name:(nullable NSString *)name avatar:(nullable NSString *)avatar {
    if (mid <= 0) return;
    if (self.inlineMode && self.inlineOpenUserSpaceHandler) {
        [self.playerView pausePlayback];
        [self.playerView deactivateRemoteControls];
        [self.view endEditing:YES];
        self.inlineOpenUserSpaceHandler(mid, name ?: @"", avatar);
        return;
    }
    if (self.panelNav) {
        if (self.expandedInlineSpace) {
            if (self.expandedInlineSpace.mid == mid) return;
            [self setInlineUserSpace:self.expandedInlineSpace expandedFullscreen:NO animated:NO];
        }
        [self pauseNonTopInlineVideosInPanelNav];
        [self.commentsController pauseAllInlineVideos];
        [self.panelNav dismissAllInputs];
        [self.view endEditing:YES];
        if (self.isFullscreen) {
            if (!self.fullscreenCommentsOpen) {
                [self setFullscreenCommentsOpen:YES animated:YES];
            }
        } else if (self.compactVerticalLayout && self.selectedCompactTab != 1) {
            [self selectCompactTab:1 animated:YES];
            [self.view layoutIfNeeded];
        }
        BNTrace(@"detail open_inline_user_space mid=%lld playing=%d compact=%d fs=%d",
                mid,
                self.playerView.isActivelyPlaying ? 1 : 0,
                self.compactVerticalLayout ? 1 : 0,
                self.isFullscreen ? 1 : 0);
        BNUserSpaceViewController *space = [self makeInlineUserSpaceWithMid:mid name:name avatar:avatar];
        [self.panelNav pushViewController:space animated:![BNTheme sharedTheme].reduceMotion];
        return;
    }
    if (!self.navigationController) return;
    BNTrace(@"detail open_user_space mid=%lld playing=%d", mid, self.playerView.isPlaying ? 1 : 0);
    [self.playerView pausePlayback];
    [self.commentsController pauseAllInlineVideos];
    [self.view endEditing:YES];
    BNUserSpaceViewController *space = [[BNUserSpaceViewController alloc] initWithMid:mid
                                                                                name:name
                                                                              avatar:avatar];
    __weak typeof(self) weakSelf = self;
    space.videoSelectionHandler = ^(BNVideo *video) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self switchToVideo:video];
        [self.navigationController popToViewController:self animated:YES];
    };
    [self.navigationController pushViewController:space animated:YES];
}

#pragma mark - Inline UserSpace Fullscreen Transition

- (CGRect)currentInlineSpaceCollapseTargetFrame {
    UIView *targetView = self.panelNav ? self.panelNav.view : self.commentsController.view;
    if (targetView.window || targetView.superview == self.commentsCard) {
        CGRect rect = [targetView convertRect:targetView.bounds toView:self.view];
        if (CGRectGetWidth(rect) > 1.0 && CGRectGetHeight(rect) > 1.0) {
            return rect;
        }
    }
    if (!CGRectIsEmpty(self.inlineSpaceCollapseTargetFrame)) {
        return self.inlineSpaceCollapseTargetFrame;
    }
    return self.view.bounds;
}

- (CGFloat)currentInlineSpaceCollapseTargetRadius {
    CGFloat radius = MAX(self.commentsCard.layer.cornerRadius, self.panelNav.view.layer.cornerRadius);
    if (radius > 0.0) return radius;
    return (!self.compactVerticalLayout && !self.isFullscreen) ? [[BNTheme sharedTheme] radius:BNRadiusPanel] : 0.0;
}

- (void)installInlineSpaceHostConstraints {
    if (!self.inlineSpaceHostView || self.inlineSpaceHostView.superview != self.view) return;
    if (self.inlineSpaceHostPinnedConstraints.count) {
        [NSLayoutConstraint deactivateConstraints:self.inlineSpaceHostPinnedConstraints];
        self.inlineSpaceHostPinnedConstraints = nil;
    }
    self.inlineSpaceHostView.translatesAutoresizingMaskIntoConstraints = NO;
    NSArray<NSLayoutConstraint *> *constraints = @[
        [self.inlineSpaceHostView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.inlineSpaceHostView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.inlineSpaceHostView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.inlineSpaceHostView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ];
    [NSLayoutConstraint activateConstraints:constraints];
    self.inlineSpaceHostPinnedConstraints = constraints;
}

- (void)removeInlineSpaceHostConstraintsPreservingFrame {
    if (!self.inlineSpaceHostView) return;
    CGRect frame = self.inlineSpaceHostView.frame;
    if (self.inlineSpaceHostPinnedConstraints.count) {
        [NSLayoutConstraint deactivateConstraints:self.inlineSpaceHostPinnedConstraints];
        self.inlineSpaceHostPinnedConstraints = nil;
    }
    self.inlineSpaceHostView.translatesAutoresizingMaskIntoConstraints = YES;
    if (!CGRectIsEmpty(frame)) {
        self.inlineSpaceHostView.frame = frame;
    }
}

- (void)resolvedInlineRestingShadowOpacity:(float *)outOpacity radius:(CGFloat *)outRadius offset:(CGSize *)outOffset {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL restingVisible = !self.compactVerticalLayout && !theme.isDark && !self.fullscreenCommentsOpen && !self.isFullscreen;
    if (outOpacity) *outOpacity = restingVisible ? 0.06f : 0.0f;
    if (outRadius) *outRadius = 14.0f;
    if (outOffset) *outOffset = CGSizeMake(0.0, 4.0);
}

- (CAAnimation *)inlineSpringAnimationMatchingLayer:(CALayer *)referenceLayer
                                           keyPath:(NSString *)keyPath
                                         fromValue:(id)fromValue
                                           toValue:(id)toValue
                                  fallbackDuration:(NSTimeInterval)duration {
    CAAnimation *ref = [referenceLayer animationForKey:@"bounds.size"]
        ?: ([referenceLayer animationForKey:@"bounds"]
        ?: [referenceLayer animationForKey:@"position"]);
    CASpringAnimation *anim = [CASpringAnimation animationWithKeyPath:keyPath];
    anim.fromValue = fromValue;
    anim.toValue = toValue;
    if ([ref isKindOfClass:[CASpringAnimation class]]) {
        CASpringAnimation *springRef = (CASpringAnimation *)ref;
        anim.mass = springRef.mass;
        anim.stiffness = springRef.stiffness;
        anim.damping = springRef.damping;
        anim.initialVelocity = springRef.initialVelocity;
        anim.duration = springRef.duration;
        anim.timingFunction = springRef.timingFunction;
    } else {
        anim.mass = 1.0;
        anim.stiffness = 280.0;
        anim.damping = 31.5;
        anim.initialVelocity = 0.0;
        anim.duration = MAX(duration, anim.settlingDuration);
    }
    anim.fillMode = kCAFillModeBackwards;
    return anim;
}

- (void)setInlineUserSpace:(BNUserSpaceViewController *)space expandedFullscreen:(BOOL)expand animated:(BOOL)animated {
    if (!space || self.inlineMode) return;
    if (expand) {
        if (self.playerTornDown || self.expandedInlineSpace == space || self.animatingInlineSpaceTransition) return;
        if (self.expandedInlineSpace && self.expandedInlineSpace != space) {
            self.didAutoPauseForInlineSpaceExpand = NO;
            [self setInlineUserSpace:self.expandedInlineSpace expandedFullscreen:NO animated:NO];
        }
        BOOL wasPlaying = [self.playerView isActivelyPlaying];
        self.didAutoPauseForInlineSpaceExpand = wasPlaying;
        if (wasPlaying) {
            [self.playerView pausePlayback];
        }
        [self.playerView deactivateRemoteControls];
        [self pauseNonTopInlineVideosInPanelNav];
        [self.commentsController pauseAllInlineVideos];
        [self.view endEditing:YES];
        [self.view layoutIfNeeded];

        CGRect startFrame = [self currentInlineSpaceCollapseTargetFrame];
        CGFloat startRadius = [self currentInlineSpaceCollapseTargetRadius];
        CGFloat zeroRadius = 0.0;
        self.inlineSpaceCollapseTargetFrame = startFrame;
        self.inlineSpaceCollapseTargetRadius = startRadius;

        BNTheme *theme = [BNTheme sharedTheme];
        BOOL reduce = theme.reduceMotion || !animated;
        UIView *fromSnap = !reduce ? [space.view snapshotViewAfterScreenUpdates:NO] : nil;

        if (!self.inlineSpaceDimView) {
            UIView *dim = [[UIView alloc] initWithFrame:self.view.bounds];
            dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            dim.backgroundColor = [theme color:BNColorRoleOverlay];
            dim.alpha = 0.0;
            self.inlineSpaceDimView = dim;
        }
        self.inlineSpaceDimView.frame = self.view.bounds;
        if (self.inlineSpaceDimView.superview != self.view) {
            [self.view addSubview:self.inlineSpaceDimView];
        } else {
            [self.view bringSubviewToFront:self.inlineSpaceDimView];
        }

        if (!self.inlineSpaceHostView) {
            UIView *host = [[UIView alloc] initWithFrame:startFrame];
            host.clipsToBounds = NO;
            self.inlineSpaceHostView = host;
        }
        [self removeInlineSpaceHostConstraintsPreservingFrame];
        self.inlineSpaceHostView.frame = startFrame;
        float restingShadowOpacity = 0.0f;
        CGFloat restingShadowRadius = 14.0f;
        CGSize restingShadowOffset = CGSizeMake(0.0, 4.0);
        [self resolvedInlineRestingShadowOpacity:&restingShadowOpacity radius:&restingShadowRadius offset:&restingShadowOffset];
        float startShadowOpacity = MAX(restingShadowOpacity, 0.08f);
        self.inlineSpaceHostView.layer.shadowColor = [UIColor blackColor].CGColor;
        self.inlineSpaceHostView.layer.shadowOpacity = startShadowOpacity;
        self.inlineSpaceHostView.layer.shadowRadius = restingShadowRadius;
        self.inlineSpaceHostView.layer.shadowOffset = restingShadowOffset;
        self.inlineSpaceHostView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.inlineSpaceHostView.bounds cornerRadius:startRadius].CGPath;
        if (self.inlineSpaceHostView.superview != self.view) {
            [self.view addSubview:self.inlineSpaceHostView];
        } else {
            [self.view bringSubviewToFront:self.inlineSpaceHostView];
        }

        if (!self.inlineSpaceClipView) {
            UIView *clip = [[UIView alloc] initWithFrame:self.inlineSpaceHostView.bounds];
            clip.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            self.inlineSpaceClipView = clip;
        }
        self.inlineSpaceClipView.backgroundColor = [theme color:BNColorRoleBackground];
        self.inlineSpaceClipView.frame = self.inlineSpaceHostView.bounds;
        self.inlineSpaceClipView.clipsToBounds = YES;
        self.inlineSpaceClipView.layer.cornerRadius = startRadius;
        if (self.inlineSpaceClipView.superview != self.inlineSpaceHostView) {
            [self.inlineSpaceHostView addSubview:self.inlineSpaceClipView];
        }

        if (!self.inlineSpaceCollapsePan) {
            BNLeftEdgePanGestureRecognizer *pan = [[BNLeftEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(handleInlineSpaceCollapsePan:)];
            pan.edgeActivationWidth = 48.0;
            pan.maximumNumberOfTouches = 1;
            pan.cancelsTouchesInView = YES;
            pan.delaysTouchesBegan = NO;
            pan.delegate = self;
            self.inlineSpaceCollapsePan = pan;
        }
        if (self.inlineSpaceCollapsePan.view != self.inlineSpaceHostView) {
            [self.inlineSpaceHostView addGestureRecognizer:self.inlineSpaceCollapsePan];
        }

        if ([self.panelNav.viewControllers containsObject:space]) {
            [self.panelNav detachViewControllerForExternalPresentation:space];
        } else {
            [self.commentsController detachInlineViewControllerForFullscreen:space];
        }
        if (space.parentViewController && space.parentViewController != self) {
            [space willMoveToParentViewController:nil];
            [space.view removeFromSuperview];
            [space removeFromParentViewController];
        }
        BOOL addedChild = NO;
        if (space.parentViewController != self) {
            [self addChildViewController:space];
            addedChild = YES;
        }
        space.view.translatesAutoresizingMaskIntoConstraints = YES;
        space.view.layer.cornerRadius = zeroRadius;
        space.view.clipsToBounds = NO;
        [self.inlineSpaceClipView addSubview:space.view];
        if (addedChild) {
            [space didMoveToParentViewController:self];
        }

        self.expandedInlineSpace = space;
        self.animatingInlineSpaceTransition = YES;
        self.draggingInlineSpaceCollapse = NO;
        self.inlineSpaceTransitionGeneration += 1;
        NSInteger transitionGen = self.inlineSpaceTransitionGeneration;
        [self updateFloatingBackButtonOrder];

        BNTrace(@"detail inline_space expand mid=%lld was_playing=%d animated=%d",
                space.mid, wasPlaying ? 1 : 0, animated ? 1 : 0);

        __weak typeof(self) weakSelf = self;
        void (^finishExpand)(BOOL) = ^(BOOL finished) {
            (void)finished;
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || transitionGen != self.inlineSpaceTransitionGeneration) return;
            self.animatingInlineSpaceTransition = NO;
            [fromSnap removeFromSuperview];
            space.view.alpha = 1.0;
            space.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [space flushDeferredDynamicsLoadIfNeeded];
            if (self.expandedInlineSpace == space) {
                self.inlineSpaceHostView.layer.shadowOpacity = 0.0f;
                self.inlineSpaceHostView.layer.shadowPath = nil;
                [self installInlineSpaceHostConstraints];
                self.inlineSpaceClipView.layer.cornerRadius = zeroRadius;
                self.inlineSpaceClipView.clipsToBounds = NO;
                self.inlineSpaceClipView.frame = self.inlineSpaceHostView.bounds;
                space.view.frame = self.inlineSpaceClipView.bounds;
                [self.view layoutIfNeeded];
            }
        };

        if (reduce) {
            space.deferDynamicsLoadDuringExpand = NO;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            self.inlineSpaceDimView.alpha = 1.0;
            self.inlineSpaceHostView.frame = self.view.bounds;
            self.inlineSpaceClipView.frame = self.inlineSpaceHostView.bounds;
            self.inlineSpaceClipView.layer.cornerRadius = zeroRadius;
            space.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            space.view.frame = self.inlineSpaceClipView.bounds;
            space.view.alpha = 1.0;
            [space setInlineExpandedFullscreen:YES];
            [space.view layoutIfNeeded];
            [CATransaction commit];
            finishExpand(YES);
        } else {
            CFTimeInterval setupT0 = CACurrentMediaTime();
            space.deferDynamicsLoadDuringExpand = YES;
            [UIView performWithoutAnimation:^{
                CGRect fullBounds = self.view.bounds;
                space.view.autoresizingMask = UIViewAutoresizingNone;
                space.view.frame = CGRectMake(-startFrame.origin.x,
                                              -startFrame.origin.y,
                                              CGRectGetWidth(fullBounds),
                                              CGRectGetHeight(fullBounds));
                [space setInlineExpandedFullscreen:YES];
                [space.view layoutIfNeeded];
                space.view.alpha = 0.0;
                if (fromSnap) {
                    fromSnap.frame = CGRectMake(0.0, 0.0, CGRectGetWidth(startFrame), CGRectGetHeight(startFrame));
                    fromSnap.alpha = 1.0;
                    [self.inlineSpaceClipView addSubview:fromSnap];
                }
            }];
            double setupMs = (CACurrentMediaTime() - setupT0) * 1000.0;
            BNTrace(@"inline_space_anim op=expand setup_ms=%.2f shadow_end=%.2f", setupMs, 0.0f);

            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || transitionGen != self.inlineSpaceTransitionGeneration || self.expandedInlineSpace != space) return;

                CGRect fullBounds = self.view.bounds;
                [UIView animateWithDuration:BNMotionFullscreen
                                      delay:0.0
                     usingSpringWithDamping:0.94
                      initialSpringVelocity:0.0
                                    options:UIViewAnimationOptionBeginFromCurrentState
                                 animations:^{
                    self.inlineSpaceDimView.alpha = 1.0;
                    self.inlineSpaceHostView.frame = fullBounds;
                    self.inlineSpaceClipView.frame = self.inlineSpaceHostView.bounds;
                    space.view.frame = fullBounds;
                } completion:finishExpand];

                UIBezierPath *startBezier = [UIBezierPath bezierPathWithRoundedRect:(CGRect){CGPointZero, startFrame.size} cornerRadius:startRadius];
                UIBezierPath *endBezier = [UIBezierPath bezierPathWithRoundedRect:fullBounds cornerRadius:zeroRadius];
                CGPathRef startPath = startBezier.CGPath;
                CGPathRef endPath = endBezier.CGPath;

                CAAnimation *cornerAnim = [self inlineSpringAnimationMatchingLayer:self.inlineSpaceHostView.layer
                                                                           keyPath:@"cornerRadius"
                                                                         fromValue:@(startRadius)
                                                                           toValue:@(zeroRadius)
                                                                  fallbackDuration:BNMotionFullscreen];
                [self.inlineSpaceClipView.layer addAnimation:cornerAnim forKey:@"cornerRadius"];
                self.inlineSpaceClipView.layer.cornerRadius = zeroRadius;

                CAAnimation *shadowPathAnim = [self inlineSpringAnimationMatchingLayer:self.inlineSpaceHostView.layer
                                                                               keyPath:@"shadowPath"
                                                                             fromValue:(__bridge id)startPath
                                                                               toValue:(__bridge id)endPath
                                                                      fallbackDuration:BNMotionFullscreen];
                [self.inlineSpaceHostView.layer addAnimation:shadowPathAnim forKey:@"shadowPath"];
                self.inlineSpaceHostView.layer.shadowPath = endPath;

                CAAnimation *shadowOpacityAnim = [self inlineSpringAnimationMatchingLayer:self.inlineSpaceHostView.layer
                                                                                  keyPath:@"shadowOpacity"
                                                                                fromValue:@(startShadowOpacity)
                                                                                  toValue:@(0.0f)
                                                                         fallbackDuration:BNMotionFullscreen];
                [self.inlineSpaceHostView.layer addAnimation:shadowOpacityAnim forKey:@"shadowOpacity"];
                self.inlineSpaceHostView.layer.shadowOpacity = 0.0f;

                if (fromSnap) {
                    [UIView animateWithDuration:0.14
                                          delay:0.0
                                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                                     animations:^{
                        fromSnap.alpha = 0.0;
                    } completion:nil];
                }
                [UIView animateWithDuration:0.20
                                      delay:0.0
                                    options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                                 animations:^{
                    space.view.alpha = 1.0;
                } completion:nil];
            });
        }
        return;
    }

    if (self.expandedInlineSpace != space) return;
    if (self.animatingInlineSpaceTransition && animated) return;

    [self.view endEditing:YES];
    [space closeAllInlineDetails];
    self.inlineSpaceTransitionGeneration += 1;
    NSInteger transitionGen = self.inlineSpaceTransitionGeneration;
    [self.inlineSpaceHostView.layer removeAllAnimations];
    [self.inlineSpaceClipView.layer removeAllAnimations];
    [space.view.layer removeAllAnimations];
    [self removeInlineSpaceHostConstraintsPreservingFrame];
    [self.view layoutIfNeeded];

    CGRect startHostFrame = self.inlineSpaceHostView.frame;
    CGRect targetFrame = [self currentInlineSpaceCollapseTargetFrame];
    CGFloat targetRadius = [self currentInlineSpaceCollapseTargetRadius];
    CGFloat zeroRadius = 0.0;
    CGFloat fromRadius = self.inlineSpaceClipView ? self.inlineSpaceClipView.layer.cornerRadius : zeroRadius;
    float currentShadowOpacity = self.inlineSpaceHostView.layer.shadowOpacity;

    float targetShadowOpacity = 0.0f;
    CGFloat targetShadowRadius = 14.0f;
    CGSize targetShadowOffset = CGSizeMake(0.0, 4.0);
    [self resolvedInlineRestingShadowOpacity:&targetShadowOpacity radius:&targetShadowRadius offset:&targetShadowOffset];
    float fromShadowOpacity = (currentShadowOpacity > 0.005f)
        ? currentShadowOpacity
        : ((targetShadowOpacity > 0.0f) ? 0.10f : 0.08f);
    CGFloat fromShadowRadius = (currentShadowOpacity > 0.005f) ? self.inlineSpaceHostView.layer.shadowRadius : 16.0f;
    CGSize fromShadowOffset = (currentShadowOpacity > 0.005f) ? self.inlineSpaceHostView.layer.shadowOffset : CGSizeMake(0.0, 5.0);

    BNTheme *theme = [BNTheme sharedTheme];
    BOOL reduce = theme.reduceMotion || !animated;
    UIView *fromSnap = !reduce ? [space.view snapshotViewAfterScreenUpdates:NO] : nil;

    self.animatingInlineSpaceTransition = YES;
    self.draggingInlineSpaceCollapse = NO;
    if (!self.inlineSpaceClipView) {
        UIView *clip = [[UIView alloc] initWithFrame:self.inlineSpaceHostView.bounds];
        clip.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        clip.backgroundColor = [theme color:BNColorRoleBackground];
        [self.inlineSpaceHostView addSubview:clip];
        if (space.view.superview != clip) {
            [clip addSubview:space.view];
        }
        self.inlineSpaceClipView = clip;
    }
    self.inlineSpaceClipView.backgroundColor = [theme color:BNColorRoleBackground];
    self.inlineSpaceClipView.clipsToBounds = YES;
    self.inlineSpaceClipView.layer.cornerRadius = fromRadius;
    self.inlineSpaceHostView.layer.shadowColor = [UIColor blackColor].CGColor;
    self.inlineSpaceHostView.layer.shadowOpacity = fromShadowOpacity;
    self.inlineSpaceHostView.layer.shadowRadius = fromShadowRadius;
    self.inlineSpaceHostView.layer.shadowOffset = fromShadowOffset;
    space.deferDynamicsLoadDuringExpand = NO;

    __weak typeof(self) weakSelf = self;
    void (^finishCollapse)(BOOL) = ^(BOOL finished) {
        (void)finished;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || transitionGen != self.inlineSpaceTransitionGeneration) return;
        self.animatingInlineSpaceTransition = NO;
        self.draggingInlineSpaceCollapse = NO;
        [fromSnap removeFromSuperview];
        space.view.alpha = 1.0;
        if (self.expandedInlineSpace == space) {
            self.expandedInlineSpace = nil;
        }
        [space setInlineExpandedFullscreen:NO];
        space.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        space.view.layer.cornerRadius = zeroRadius;
        space.view.clipsToBounds = YES;
        if (space.parentViewController == self) {
            [space willMoveToParentViewController:nil];
            [space.view removeFromSuperview];
            [space removeFromParentViewController];
        } else {
            [space.view removeFromSuperview];
        }
        if ([self.panelNav.viewControllers containsObject:space]) {
            [self.panelNav reattachExternalViewController:space];
        } else {
            [self.commentsController reattachInlineViewController:space];
        }
        [space applyTheme];
        [self applyCommentsCardAppearance];
        if (self.inlineSpaceCollapsePan.view) {
            [self.inlineSpaceCollapsePan.view removeGestureRecognizer:self.inlineSpaceCollapsePan];
        }
        self.inlineSpaceCollapsePan = nil;
        [self.inlineSpaceClipView removeFromSuperview];
        self.inlineSpaceClipView = nil;
        [self.inlineSpaceHostView removeFromSuperview];
        self.inlineSpaceHostView = nil;
        [self.inlineSpaceDimView removeFromSuperview];
        self.inlineSpaceDimView = nil;
        self.inlineSpaceHostPinnedConstraints = nil;
        self.inlineSpaceCollapseTargetFrame = CGRectZero;
        [self updateFloatingBackButtonOrder];

        BOOL shouldResume = self.didAutoPauseForInlineSpaceExpand;
        self.didAutoPauseForInlineSpaceExpand = NO;
        if (!self.playerTornDown) {
            if (shouldResume && !self.playerView.hasPlaybackError) {
                [self.playerView resumePlayback];
            }
            [self.playerView activateRemoteControls];
        }
        BNTrace(@"detail inline_space collapse mid=%lld resumed=%d", space.mid, shouldResume ? 1 : 0);
    };

    if (reduce) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.inlineSpaceDimView.alpha = 0.0;
        self.inlineSpaceHostView.frame = targetFrame;
        self.inlineSpaceClipView.frame = self.inlineSpaceHostView.bounds;
        self.inlineSpaceClipView.layer.cornerRadius = targetRadius;
        space.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        space.view.frame = self.inlineSpaceClipView.bounds;
        space.view.alpha = 1.0;
        [space setInlineExpandedFullscreen:NO];
        [space.view layoutIfNeeded];
        [CATransaction commit];
        finishCollapse(YES);
    } else {
        CFTimeInterval setupT0 = CACurrentMediaTime();
        [UIView performWithoutAnimation:^{
            space.view.autoresizingMask = UIViewAutoresizingNone;
            space.view.frame = CGRectMake(0.0,
                                          0.0,
                                          CGRectGetWidth(targetFrame),
                                          CGRectGetHeight(targetFrame));
            [space setInlineExpandedFullscreen:NO];
            [space.view layoutIfNeeded];
            space.view.alpha = 0.0;
            if (fromSnap) {
                fromSnap.frame = CGRectMake(0.0,
                                            0.0,
                                            CGRectGetWidth(startHostFrame),
                                            CGRectGetHeight(startHostFrame));
                fromSnap.alpha = 1.0;
                [self.inlineSpaceClipView addSubview:fromSnap];
            }
        }];
        double setupMs = (CACurrentMediaTime() - setupT0) * 1000.0;
        BNTrace(@"inline_space_anim op=collapse setup_ms=%.2f shadow_end=%.2f", setupMs, targetShadowOpacity);

        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || transitionGen != self.inlineSpaceTransitionGeneration || self.expandedInlineSpace != space) return;

            [UIView animateWithDuration:BNMotionFullscreen
                                  delay:0.0
                 usingSpringWithDamping:0.94
                  initialSpringVelocity:0.0
                                options:UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                self.inlineSpaceDimView.alpha = 0.0;
                self.inlineSpaceHostView.frame = targetFrame;
                self.inlineSpaceClipView.frame = self.inlineSpaceHostView.bounds;
                if (fromSnap) {
                    fromSnap.frame = CGRectMake(-targetFrame.origin.x,
                                                -targetFrame.origin.y,
                                                CGRectGetWidth(startHostFrame),
                                                CGRectGetHeight(startHostFrame));
                }
            } completion:finishCollapse];

            UIBezierPath *startBezier = [UIBezierPath bezierPathWithRoundedRect:(CGRect){CGPointZero, startHostFrame.size} cornerRadius:fromRadius];
            UIBezierPath *endBezier = [UIBezierPath bezierPathWithRoundedRect:(CGRect){CGPointZero, targetFrame.size} cornerRadius:targetRadius];
            CGPathRef startPath = startBezier.CGPath;
            CGPathRef endPath = endBezier.CGPath;

            CAAnimation *cornerAnim = [self inlineSpringAnimationMatchingLayer:self.inlineSpaceHostView.layer
                                                                       keyPath:@"cornerRadius"
                                                                     fromValue:@(fromRadius)
                                                                       toValue:@(targetRadius)
                                                              fallbackDuration:BNMotionFullscreen];
            [self.inlineSpaceClipView.layer addAnimation:cornerAnim forKey:@"cornerRadius"];
            self.inlineSpaceClipView.layer.cornerRadius = targetRadius;

            CAAnimation *shadowPathAnim = [self inlineSpringAnimationMatchingLayer:self.inlineSpaceHostView.layer
                                                                           keyPath:@"shadowPath"
                                                                         fromValue:(__bridge id)startPath
                                                                           toValue:(__bridge id)endPath
                                                                  fallbackDuration:BNMotionFullscreen];
            [self.inlineSpaceHostView.layer addAnimation:shadowPathAnim forKey:@"shadowPath"];
            self.inlineSpaceHostView.layer.shadowPath = endPath;

            CAAnimation *shadowOpacityAnim = [self inlineSpringAnimationMatchingLayer:self.inlineSpaceHostView.layer
                                                                              keyPath:@"shadowOpacity"
                                                                            fromValue:@(fromShadowOpacity)
                                                                              toValue:@(targetShadowOpacity)
                                                                     fallbackDuration:BNMotionFullscreen];
            [self.inlineSpaceHostView.layer addAnimation:shadowOpacityAnim forKey:@"shadowOpacity"];
            self.inlineSpaceHostView.layer.shadowOpacity = targetShadowOpacity;

            CAAnimation *shadowRadiusAnim = [self inlineSpringAnimationMatchingLayer:self.inlineSpaceHostView.layer
                                                                             keyPath:@"shadowRadius"
                                                                           fromValue:@(fromShadowRadius)
                                                                             toValue:@(targetShadowRadius)
                                                                    fallbackDuration:BNMotionFullscreen];
            [self.inlineSpaceHostView.layer addAnimation:shadowRadiusAnim forKey:@"shadowRadius"];
            self.inlineSpaceHostView.layer.shadowRadius = targetShadowRadius;

            CAAnimation *shadowOffsetAnim = [self inlineSpringAnimationMatchingLayer:self.inlineSpaceHostView.layer
                                                                             keyPath:@"shadowOffset"
                                                                           fromValue:[NSValue valueWithCGSize:fromShadowOffset]
                                                                             toValue:[NSValue valueWithCGSize:targetShadowOffset]
                                                                    fallbackDuration:BNMotionFullscreen];
            [self.inlineSpaceHostView.layer addAnimation:shadowOffsetAnim forKey:@"shadowOffset"];
            self.inlineSpaceHostView.layer.shadowOffset = targetShadowOffset;

            if (fromSnap) {
                [UIView animateWithDuration:0.16
                                      delay:0.0
                                    options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                                 animations:^{
                    fromSnap.alpha = 0.0;
                } completion:nil];
            }
            [UIView animateWithDuration:0.20
                                  delay:0.0
                                options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                space.view.alpha = 1.0;
            } completion:nil];
        });
    }
}

- (void)handleInlineSpaceCollapsePan:(BNLeftEdgePanGestureRecognizer *)pan {
    BNUserSpaceViewController *space = self.expandedInlineSpace;
    if (!space || self.animatingInlineSpaceTransition) return;

    if (pan.state == UIGestureRecognizerStateBegan) {
        self.draggingInlineSpaceCollapse = YES;
        [self.view endEditing:YES];
        [self removeInlineSpaceHostConstraintsPreservingFrame];
        self.inlineSpaceCollapseTargetFrame = [self currentInlineSpaceCollapseTargetFrame];
        self.inlineSpaceCollapseTargetRadius = [self currentInlineSpaceCollapseTargetRadius];
        if (self.inlineSpaceClipView) {
            self.inlineSpaceClipView.clipsToBounds = YES;
        }
        self.inlineSpaceHostView.layer.shadowColor = [UIColor blackColor].CGColor;
        self.inlineSpaceHostView.layer.shadowOpacity = 0.0f;
        self.inlineSpaceHostView.layer.shadowRadius = 16.0f;
        self.inlineSpaceHostView.layer.shadowOffset = CGSizeMake(0.0, 5.0);
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        if (!self.draggingInlineSpaceCollapse) return;
        CGRect fullBounds = self.view.bounds;
        CGRect target = self.inlineSpaceCollapseTargetFrame;
        CGFloat fullW = MAX(1.0, CGRectGetWidth(fullBounds));
        CGFloat fullH = MAX(1.0, CGRectGetHeight(fullBounds));
        CGFloat tx = MAX(0.0, [pan translationInView:self.view].x);
        CGFloat denom = MAX(160.0, fullW * 0.55);
        CGFloat progress = MIN(1.0, tx / denom);
        CGFloat shrink = progress * 0.42;

        CGFloat curX = (CGRectGetMinX(target) > 40.0)
            ? CGRectGetMinX(target) * shrink
            : tx * 0.55;
        CGFloat curY = CGRectGetMinY(target) * shrink;
        CGFloat curW = fullW - (fullW - CGRectGetWidth(target)) * shrink;
        CGFloat curH = fullH - (fullH - CGRectGetHeight(target)) * shrink;
        CGFloat curRadius = self.inlineSpaceCollapseTargetRadius * progress;

        self.inlineSpaceHostView.frame = CGRectMake(curX, curY, curW, curH);
        if (self.inlineSpaceClipView) {
            self.inlineSpaceClipView.frame = self.inlineSpaceHostView.bounds;
            self.inlineSpaceClipView.layer.cornerRadius = curRadius;
            space.view.frame = self.inlineSpaceClipView.bounds;
        } else {
            space.view.frame = self.inlineSpaceHostView.bounds;
        }
        self.inlineSpaceHostView.layer.shadowOpacity = (float)(0.12 * sin(progress * M_PI * 0.5));
        self.inlineSpaceHostView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.inlineSpaceHostView.bounds cornerRadius:curRadius].CGPath;
        self.inlineSpaceDimView.alpha = 1.0 - progress * 0.65;
    } else if (pan.state == UIGestureRecognizerStateEnded ||
               pan.state == UIGestureRecognizerStateCancelled ||
               pan.state == UIGestureRecognizerStateFailed) {
        if (!self.draggingInlineSpaceCollapse) return;
        CGFloat tx = MAX(0.0, [pan translationInView:self.view].x);
        CGFloat vx = [pan velocityInView:self.view].x;
        BOOL shouldCollapse = (pan.state == UIGestureRecognizerStateEnded) &&
                              ((tx >= 96.0) || (vx >= 480.0 && tx >= 20.0)) &&
                              (vx >= -120.0);
        self.draggingInlineSpaceCollapse = NO;
        if (shouldCollapse) {
            [self setInlineUserSpace:space expandedFullscreen:NO animated:YES];
        } else {
            CGFloat zeroRadius = 0.0;
            CGRect startHostBounds = self.inlineSpaceHostView.bounds;
            CGFloat fromRadius = self.inlineSpaceClipView ? self.inlineSpaceClipView.layer.cornerRadius : 0.0;
            float fromOpacity = self.inlineSpaceHostView.layer.shadowOpacity;
            NSTimeInterval duration = [BNTheme sharedTheme].reduceMotion ? 0.01 : BNMotionPanel;
            self.animatingInlineSpaceTransition = YES;
            [UIView animateWithDuration:duration
                                  delay:0
                 usingSpringWithDamping:BNMotionSpringDamping
                  initialSpringVelocity:0.15
                                options:UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                self.inlineSpaceDimView.alpha = 1.0;
                self.inlineSpaceHostView.frame = self.view.bounds;
                if (self.inlineSpaceClipView) {
                    self.inlineSpaceClipView.frame = self.inlineSpaceHostView.bounds;
                    space.view.frame = self.inlineSpaceClipView.bounds;
                } else {
                    space.view.frame = self.inlineSpaceHostView.bounds;
                }
            } completion:^(BOOL finished) {
                (void)finished;
                self.animatingInlineSpaceTransition = NO;
                if (self.expandedInlineSpace == space) {
                    self.inlineSpaceHostView.layer.shadowOpacity = 0.0f;
                    self.inlineSpaceHostView.layer.shadowPath = nil;
                    [self installInlineSpaceHostConstraints];
                    if (self.inlineSpaceClipView) {
                        self.inlineSpaceClipView.clipsToBounds = NO;
                        self.inlineSpaceClipView.layer.cornerRadius = zeroRadius;
                    }
                    space.view.clipsToBounds = NO;
                }
            }];
            UIBezierPath *startBezier = [UIBezierPath bezierPathWithRoundedRect:startHostBounds cornerRadius:fromRadius];
            UIBezierPath *endBezier = [UIBezierPath bezierPathWithRoundedRect:self.view.bounds cornerRadius:zeroRadius];
            if (self.inlineSpaceClipView) {
                CAAnimation *cornerAnim = [self inlineSpringAnimationMatchingLayer:self.inlineSpaceHostView.layer
                                                                           keyPath:@"cornerRadius"
                                                                         fromValue:@(fromRadius)
                                                                           toValue:@(zeroRadius)
                                                                  fallbackDuration:duration];
                [self.inlineSpaceClipView.layer addAnimation:cornerAnim forKey:@"cornerRadius"];
                self.inlineSpaceClipView.layer.cornerRadius = zeroRadius;
            }
            CAAnimation *shadowPathAnim = [self inlineSpringAnimationMatchingLayer:self.inlineSpaceHostView.layer
                                                                           keyPath:@"shadowPath"
                                                                         fromValue:(__bridge id)startBezier.CGPath
                                                                           toValue:(__bridge id)endBezier.CGPath
                                                                  fallbackDuration:duration];
            [self.inlineSpaceHostView.layer addAnimation:shadowPathAnim forKey:@"shadowPath"];
            self.inlineSpaceHostView.layer.shadowPath = endBezier.CGPath;
            CAAnimation *shadowOpacityAnim = [self inlineSpringAnimationMatchingLayer:self.inlineSpaceHostView.layer
                                                                              keyPath:@"shadowOpacity"
                                                                            fromValue:@(fromOpacity)
                                                                              toValue:@(0.0f)
                                                                     fallbackDuration:duration];
            [self.inlineSpaceHostView.layer addAnimation:shadowOpacityAnim forKey:@"shadowOpacity"];
            self.inlineSpaceHostView.layer.shadowOpacity = 0.0f;
        }
    }
}

- (void)switchToVideo:(BNVideo *)video {
    if (!video.bvid.length) return;
    if ([video.bvid isEqualToString:self.video.bvid] && (video.cid <= 0 || video.cid == self.video.cid)) {
        return;
    }
    self.videoGeneration += 1;
    if (self.activeSheet) {
        [self.activeSheet dismiss];
        self.activeSheet = nil;
    }
    self.didAutoPauseForInlineSpaceExpand = NO;
    if (self.expandedInlineSpace) {
        [self setInlineUserSpace:self.expandedInlineSpace expandedFullscreen:NO animated:NO];
    }
    if (self.fullscreenCommentsOpen) {
        [self setFullscreenCommentsOpen:NO animated:NO];
    }
    [self.panelNav popToRootViewControllerAnimated:NO];
    [self.commentsController closeAllInlineViewControllersAnimated:NO];
    [self.commentsController closeReplyThreadAnimated:NO];
    [self.commentsController dismissActiveComposer];
    [self setComposerModalActive:NO];
    self.loadingDetail = NO;
    self.loadingPlayback = NO;
    self.detailLoaded = NO;
    self.commentsConfigured = NO;
    self.socialLoading = NO;
    self.laterStateReset = NO;
    self.laterAdded = NO;
    self.laterPending = NO;
    self.didStartLoading = YES;
    self.parallelPlaybackCid = 0;
    self.parallelPlaybackFailed = NO;
    self.pendingDeferredDetailVideo = nil;
    self.pendingDeferredDetailError = nil;
    self.hasPendingDeferredDetailError = NO;
    self.pendingDeferredPlayURLBody = nil;
    self.pendingDeferredPlayURLError = nil;
    self.hasPendingDeferredPlayURL = NO;

    self.infoExpanded = NO;
    self.descriptionExpanded = NO;
    self.descriptionTruncated = NO;
    self.descriptionMeasuredWidth = 0;
    self.descriptionFullText = @"";
    self.extraTopConstraint.constant = 12.0;
    [self updateInfoExpansionAnimated:NO];
    self.selectedCompactTab = 0;
    [self applyCompactTabSelectionAnimated:NO];
    [self resetExtraSections];
    [self.infoScrollView setContentOffset:CGPointZero animated:NO];

    BNStartupReset();
    BNStartupMark(@"tap");
    [self populateFromVideo:video];
    [self loadEverything];
}

#if BN_AUTOMATION
- (NSString *)qaCurrentBvid {
    return self.video.bvid ?: @"";
}

- (BOOL)qaIsCompactVerticalLayout {
    return self.compactVerticalLayout;
}

- (BOOL)qaIsPlaying {
    return self.playerView.isPlaying;
}

- (CGRect)qaPlayerFrameInWindow {
    if (!self.playerView.superview) return CGRectZero;
    return [self.playerView convertRect:self.playerView.bounds toView:nil];
}

- (void)qaSetFullscreen:(BOOL)fullscreen {
    [self setPlayerFullscreen:fullscreen];
}

- (nullable UIView *)qaInlineFullscreenPinchHost {
    return self.inlineFullscreenPinchGesture.view;
}

- (void)qaRunInteractivePinchShrink {
    if (!self.isFullscreen || self.transitioningFullscreen || self.interactiveFullscreen) return;
    [self.playerView prepareForPinchFullscreenTransition];
    [self beginInteractiveFullscreen:NO];
    [self updateInteractiveFullscreen:0.55];
    [self finishInteractiveFullscreen:YES target:NO];
}
#endif

@end
