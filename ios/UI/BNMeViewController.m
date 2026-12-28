#import "BNMeViewController.h"
#import "BNTheme.h"
#import "BNBackgroundManager.h"
#import "BNComponents.h"
#import "BNImageLoader.h"
#import "BNAccountSession.h"
#import "BNAccountButton.h"
#import "BNFavoritesViewController.h"
#import "BNHistoryViewController.h"
#import "BNWatchLaterViewController.h"
#import "BNSettingsViewController.h"
#import "BNAccountManagerViewController.h"
#import "BNDynamicViewController.h"
#import "BNUserSpaceViewController.h"
#import "BNTrace.h"
#import "BNAutomation.h"
#import "BNNavigationController.h"

@interface BNMeTile : UIControl
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
- (instancetype)initWithIcon:(NSString *)icon title:(NSString *)title subtitle:(NSString *)subtitle;
- (void)applyTheme;
@end

@implementation BNMeTile

- (instancetype)initWithIcon:(NSString *)icon title:(NSString *)title subtitle:(NSString *)subtitle {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusPanel];
    self.layer.masksToBounds = YES;
    self.accessibilityLabel = title;
    self.accessibilityTraits = UIAccessibilityTraitButton;

    _iconView = [UIImageView new];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    _iconView.image = [[BNTheme sharedTheme] iconNamed:icon size:BNIconSizeLarge filled:NO];
    [self addSubview:_iconView];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.text = title;
    _titleLabel.numberOfLines = 1;
    [self addSubview:_titleLabel];

    _subtitleLabel = [UILabel new];
    _subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _subtitleLabel.text = subtitle;
    _subtitleLabel.numberOfLines = 1;
    [self addSubview:_subtitleLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_iconView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:BNLayoutPanelInset],
        [_iconView.topAnchor constraintEqualToAnchor:self.topAnchor constant:BNLayoutPanelInset],
        [_iconView.widthAnchor constraintEqualToConstant:BNIconSizeLarge],
        [_iconView.heightAnchor constraintEqualToConstant:BNIconSizeLarge],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:BNLayoutPanelInset],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-BNLayoutPanelInset],
        [_titleLabel.topAnchor constraintEqualToAnchor:_iconView.bottomAnchor constant:BNSpace12],
        [_titleLabel.heightAnchor constraintEqualToConstant:20],
        [_subtitleLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_subtitleLabel.trailingAnchor constraintEqualToAnchor:_titleLabel.trailingAnchor],
        [_subtitleLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:BNSpace2],
        [_subtitleLabel.heightAnchor constraintEqualToConstant:BNSpace16],
        [_subtitleLabel.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor constant:-BNLayoutPanelInset],
    ]];
    [self addTarget:self action:@selector(touchDown) forControlEvents:UIControlEventTouchDown];
    [self addTarget:self action:@selector(touchUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self applyTheme];
    return self;
}

- (void)touchDown {
    if ([BNTheme sharedTheme].reduceMotion) return;
    [UIView animateWithDuration:BNMotionPress delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.alpha = 0.72;
    } completion:nil];
}

- (void)touchUp {
    [UIView animateWithDuration:BNMotionRelease delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.alpha = 1;
    } completion:nil];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BNStyleSurfaceCard(self, BNRadiusPanel);
    self.iconView.tintColor = [theme color:BNColorRoleAccent];
    self.titleLabel.font = [theme font:BNTextRoleCardTitle];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.subtitleLabel.font = [theme font:BNTextRoleMicro];
    self.subtitleLabel.textColor = [theme color:BNColorRoleTextTertiary];
}

@end

@interface BNMeRow : UIControl
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UIImageView *chevronView;
@property (nonatomic, strong) UIView *separator;
@property (nonatomic, copy, nullable) void (^handler)(void);
- (instancetype)initWithTitle:(NSString *)title detail:(NSString *)detail;
- (void)applyTheme;
@end

@implementation BNMeRow

- (instancetype)initWithTitle:(NSString *)title detail:(NSString *)detail {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.backgroundColor = UIColor.clearColor;

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.text = title;
    _titleLabel.numberOfLines = 1;
    [self addSubview:_titleLabel];

    _detailLabel = [UILabel new];
    _detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _detailLabel.text = detail;
    _detailLabel.textAlignment = NSTextAlignmentRight;
    _detailLabel.numberOfLines = 1;
    [_detailLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self addSubview:_detailLabel];

    _chevronView = [UIImageView new];
    _chevronView.translatesAutoresizingMaskIntoConstraints = NO;
    _chevronView.contentMode = UIViewContentModeScaleAspectFit;
    [self addSubview:_chevronView];

    _separator = [UIView new];
    _separator.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_separator];

    [NSLayoutConstraint activateConstraints:@[
        [_titleLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:BNLayoutPanelInset],
        [_titleLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_detailLabel.leadingAnchor constant:-BNSpace8],
        [_detailLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_detailLabel.trailingAnchor constraintEqualToAnchor:_chevronView.leadingAnchor constant:-BNSpace8],
        [_chevronView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-BNLayoutPanelInset],
        [_chevronView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_chevronView.widthAnchor constraintEqualToConstant:BNIconSizeSmall],
        [_chevronView.heightAnchor constraintEqualToConstant:BNIconSizeSmall],
        [_separator.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:BNLayoutPanelInset],
        [_separator.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_separator.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_separator.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],
    ]];
    [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    [self applyTheme];
    return self;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.62 : 1.0;
}

- (void)tapped {
    if (self.handler) self.handler();
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.titleLabel.font = [theme font:BNTextRoleBody];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.detailLabel.font = [theme font:BNTextRoleMeta];
    self.detailLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.chevronView.image = [theme iconNamed:@"chevron-right" size:BNIconSizeSmall filled:NO];
    self.chevronView.tintColor = [theme color:BNColorRoleTextTertiary];
    self.separator.backgroundColor = [theme color:BNColorRoleSeparator];
}

@end

@interface BNMeHitButton : UIButton
@end

@implementation BNMeHitButton

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat dx = MIN(0.0, (CGRectGetWidth(self.bounds) - BNTouchTargetMin) * 0.5);
    CGFloat dy = MIN(0.0, (CGRectGetHeight(self.bounds) - BNTouchTargetMin) * 0.5);
    return CGRectContainsPoint(CGRectInset(self.bounds, dx, dy), point);
}

@end

@interface BNMeViewController () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIView *contentView;
@property (nonatomic, strong) UIView *profileCard;
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *avatarInitialLabel;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *accountDetailLabel;
@property (nonatomic, strong) UIView *textGroup;
@property (nonatomic, strong) UIButton *logoutButton;
@property (nonatomic, strong) UIButton *homepageButton;
@property (nonatomic, strong) NSLayoutConstraint *textGroupToHomepageConstraint;
@property (nonatomic, strong) NSLayoutConstraint *textGroupToLogoutConstraint;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *profileWideConstraints;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *profileCompactConstraints;
@property (nonatomic, strong) NSLayoutConstraint *contentTopConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentFillConstraint;
@property (nonatomic, strong) NSArray<UIStackView *> *tileRows;
@property (nonatomic, strong) NSLayoutConstraint *tilesStackHeightConstraint;
@property (nonatomic, assign) BOOL hasAppliedProfileMode;
@property (nonatomic, assign) BOOL usingCompactProfile;
@property (nonatomic, assign) BOOL hasAppliedTileMode;
@property (nonatomic, assign) BOOL usingSingleColTiles;
@property (nonatomic, strong) UILabel *contentTitle;
@property (nonatomic, strong) UIStackView *tilesStack;
@property (nonatomic, strong) UILabel *accountTitle;
@property (nonatomic, strong) UIView *accountGroup;
@property (nonatomic, strong) BNMeRow *homepageRow;
@property (nonatomic, strong) BNMeRow *accountRow;
@property (nonatomic, strong) BNMeRow *settingsRow;
@property (nonatomic, strong) UILabel *footerLabel;
@property (nonatomic, assign) NSInteger avatarGeneration;
@property (nonatomic, assign) BOOL hasAppliedTheme;
@property (nonatomic, assign) BOOL appliedThemeDark;
@property (nonatomic, assign) BOOL appliedHasBg;
@property (nonatomic, assign) BOOL themeDirty;
@end

@implementation BNMeViewController

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (!self) return nil;
    self.title = @"我的";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];

    _scrollView = [UIScrollView new];
    _scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _scrollView.alwaysBounceVertical = YES;
    _scrollView.showsVerticalScrollIndicator = YES;
    BNInstallHorizontalSwipeGuard(_scrollView);
    [self.view addSubview:_scrollView];

    _contentView = [UIView new];
    _contentView.translatesAutoresizingMaskIntoConstraints = NO;
    [_scrollView addSubview:_contentView];

    [self buildProfileCard];
    [self buildContentSection];
    [self buildAccountSection];
    [self buildFooter];

    _contentTopConstraint = [_contentView.topAnchor constraintEqualToAnchor:_scrollView.topAnchor constant:BNLayoutEdgeWide];
    _contentLeadingConstraint = [_contentView.leadingAnchor constraintGreaterThanOrEqualToAnchor:_scrollView.leadingAnchor constant:BNLayoutEdgeWide];
    _contentTrailingConstraint = [_contentView.trailingAnchor constraintLessThanOrEqualToAnchor:_scrollView.trailingAnchor constant:-BNLayoutEdgeWide];
    _contentFillConstraint = [_contentView.widthAnchor constraintEqualToAnchor:_scrollView.widthAnchor constant:-BNLayoutEdgeWide * 2.0];
    _contentFillConstraint.priority = 750;
    [NSLayoutConstraint activateConstraints:@[
        [_scrollView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        _contentTopConstraint,
        [_contentView.bottomAnchor constraintEqualToAnchor:_scrollView.bottomAnchor],
        [_contentView.centerXAnchor constraintEqualToAnchor:_scrollView.centerXAnchor],
        _contentLeadingConstraint,
        _contentTrailingConstraint,
        [_contentView.widthAnchor constraintLessThanOrEqualToConstant:1000],
        _contentFillConstraint,
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNBackgroundDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountChanged:) name:BNAccountDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountChanged:) name:BNAccountSlotsDidChangeNotification object:nil];
    [self updateResponsiveLayoutForWidth:CGRectGetWidth(self.view.bounds)];
    [self applyTheme];
    [self refreshAccount];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.themeDirty) {
        self.themeDirty = NO;
        [self applyTheme];
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    NSString *target = BNAutomationAction(@"BN_ME_OPEN");
    if (!target.length && [BNAutomationAction(@"BN_OPEN_SETTINGS") isEqualToString:@"1"]) {
        target = @"settings";
    }
    if (!target.length) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.presentedViewController) return;
        if ([target isEqualToString:@"favorites"]) [self openFavorites];
        else if ([target isEqualToString:@"history"]) [self openHistory];
        else if ([target isEqualToString:@"later"]) [self openWatchLater];
        else if ([target isEqualToString:@"settings"]) [self openSettings];
        else if ([target isEqualToString:@"account"]) [self openAccountPanel];
        else if ([target isEqualToString:@"logout_confirm"]) [self confirmLogout];
    });
}

- (void)buildProfileCard {
    _profileCard = [UIView new];
    _profileCard.translatesAutoresizingMaskIntoConstraints = NO;
    _profileCard.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusPanel];
    _profileCard.clipsToBounds = YES;
    _profileCard.accessibilityTraits = UIAccessibilityTraitButton;
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openAccountPanel)];
    tap.delegate = self;
    [_profileCard addGestureRecognizer:tap];
    [_contentView addSubview:_profileCard];

    _avatarView = [UIImageView new];
    _avatarView.translatesAutoresizingMaskIntoConstraints = NO;
    _avatarView.contentMode = UIViewContentModeScaleAspectFill;
    _avatarView.clipsToBounds = YES;
    [_profileCard addSubview:_avatarView];

    _avatarInitialLabel = [UILabel new];
    _avatarInitialLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _avatarInitialLabel.textAlignment = NSTextAlignmentCenter;
    [_profileCard addSubview:_avatarInitialLabel];

    _textGroup = [UIView new];
    _textGroup.translatesAutoresizingMaskIntoConstraints = NO;
    _textGroup.userInteractionEnabled = NO;
    [_profileCard addSubview:_textGroup];

    _nameLabel = [UILabel new];
    _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _nameLabel.numberOfLines = 1;
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _nameLabel.adjustsFontSizeToFitWidth = YES;
    _nameLabel.minimumScaleFactor = 0.85;
    [_textGroup addSubview:_nameLabel];

    _accountDetailLabel = [UILabel new];
    _accountDetailLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _accountDetailLabel.numberOfLines = 2;
    [_textGroup addSubview:_accountDetailLabel];

    _logoutButton = [BNMeHitButton buttonWithType:UIButtonTypeSystem];
    _logoutButton.translatesAutoresizingMaskIntoConstraints = NO;
    _logoutButton.layer.masksToBounds = YES;
    _logoutButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    _logoutButton.contentEdgeInsets = UIEdgeInsetsMake(0, BNSpace16, 0, BNSpace16);
    [_logoutButton setTitle:@"退出登录" forState:UIControlStateNormal];
    [_logoutButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_logoutButton addTarget:self action:@selector(confirmLogout) forControlEvents:UIControlEventTouchUpInside];
    [_profileCard addSubview:_logoutButton];

    _homepageButton = [BNMeHitButton buttonWithType:UIButtonTypeSystem];
    _homepageButton.translatesAutoresizingMaskIntoConstraints = NO;
    _homepageButton.layer.masksToBounds = YES;
    _homepageButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    _homepageButton.contentEdgeInsets = UIEdgeInsetsMake(0, BNSpace16, 0, BNSpace16);
    [_homepageButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_homepageButton addTarget:self action:@selector(openPersonalSpace) forControlEvents:UIControlEventTouchUpInside];
    [_profileCard addSubview:_homepageButton];

    _textGroupToHomepageConstraint = [_textGroup.trailingAnchor constraintLessThanOrEqualToAnchor:_homepageButton.leadingAnchor constant:-BNSpace12];
    _textGroupToLogoutConstraint = [_textGroup.trailingAnchor constraintLessThanOrEqualToAnchor:_logoutButton.leadingAnchor constant:-BNSpace12];

    [NSLayoutConstraint activateConstraints:@[
        [_profileCard.topAnchor constraintEqualToAnchor:_contentView.topAnchor],
        [_profileCard.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor],
        [_profileCard.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor],

        [_avatarInitialLabel.centerXAnchor constraintEqualToAnchor:_avatarView.centerXAnchor],
        [_avatarInitialLabel.centerYAnchor constraintEqualToAnchor:_avatarView.centerYAnchor],

        [_nameLabel.leadingAnchor constraintEqualToAnchor:_textGroup.leadingAnchor],
        [_nameLabel.trailingAnchor constraintEqualToAnchor:_textGroup.trailingAnchor],
        [_nameLabel.topAnchor constraintEqualToAnchor:_textGroup.topAnchor],
        [_nameLabel.heightAnchor constraintEqualToConstant:30],
        [_accountDetailLabel.leadingAnchor constraintEqualToAnchor:_textGroup.leadingAnchor],
        [_accountDetailLabel.trailingAnchor constraintEqualToAnchor:_textGroup.trailingAnchor],
        [_accountDetailLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:BNSpace4],
        [_accountDetailLabel.bottomAnchor constraintEqualToAnchor:_textGroup.bottomAnchor],

        [_logoutButton.trailingAnchor constraintEqualToAnchor:_homepageButton.leadingAnchor constant:-BNSpace12],
        [_logoutButton.heightAnchor constraintEqualToConstant:36],

        [_homepageButton.heightAnchor constraintEqualToConstant:36],
        [_homepageButton.widthAnchor constraintGreaterThanOrEqualToConstant:92],
    ]];

    _profileWideConstraints = @[
        [_profileCard.heightAnchor constraintEqualToConstant:124],
        [_avatarView.leadingAnchor constraintEqualToAnchor:_profileCard.leadingAnchor constant:BNLayoutEdgeWide],
        [_avatarView.centerYAnchor constraintEqualToAnchor:_profileCard.centerYAnchor],
        [_avatarView.widthAnchor constraintEqualToConstant:76],
        [_avatarView.heightAnchor constraintEqualToConstant:76],
        [_textGroup.leadingAnchor constraintEqualToAnchor:_avatarView.trailingAnchor constant:BNSpace16],
        [_textGroup.centerYAnchor constraintEqualToAnchor:_profileCard.centerYAnchor],
        [_logoutButton.centerYAnchor constraintEqualToAnchor:_profileCard.centerYAnchor],
        [_homepageButton.trailingAnchor constraintEqualToAnchor:_profileCard.trailingAnchor constant:-BNLayoutEdgeWide],
        [_homepageButton.centerYAnchor constraintEqualToAnchor:_profileCard.centerYAnchor],
    ];
    _profileCompactConstraints = @[
        [_profileCard.heightAnchor constraintEqualToConstant:148],
        [_avatarView.leadingAnchor constraintEqualToAnchor:_profileCard.leadingAnchor constant:BNLayoutPanelInset],
        [_avatarView.topAnchor constraintEqualToAnchor:_profileCard.topAnchor constant:BNSpace16],
        [_avatarView.widthAnchor constraintEqualToConstant:64],
        [_avatarView.heightAnchor constraintEqualToConstant:64],
        [_textGroup.leadingAnchor constraintEqualToAnchor:_avatarView.trailingAnchor constant:BNSpace12],
        [_textGroup.trailingAnchor constraintLessThanOrEqualToAnchor:_profileCard.trailingAnchor constant:-BNLayoutPanelInset],
        [_textGroup.centerYAnchor constraintEqualToAnchor:_avatarView.centerYAnchor],
        [_logoutButton.bottomAnchor constraintEqualToAnchor:_profileCard.bottomAnchor constant:-BNSpace16],
        [_homepageButton.trailingAnchor constraintEqualToAnchor:_profileCard.trailingAnchor constant:-BNLayoutPanelInset],
        [_homepageButton.bottomAnchor constraintEqualToAnchor:_profileCard.bottomAnchor constant:-BNSpace16],
    ];
    [NSLayoutConstraint activateConstraints:_profileWideConstraints];
    _textGroupToHomepageConstraint.active = YES;
}

- (void)buildContentSection {
    _contentTitle = [UILabel new];
    _contentTitle.translatesAutoresizingMaskIntoConstraints = NO;
    _contentTitle.text = @"我的内容";
    [_contentView addSubview:_contentTitle];

    BNMeTile *favorites = [[BNMeTile alloc] initWithIcon:@"star" title:@"收藏夹" subtitle:@"按文件夹浏览与取消收藏"];
    BNMeTile *history = [[BNMeTile alloc] initWithIcon:@"history" title:@"观看历史" subtitle:@"从上次看到的位置继续"];
    BNMeTile *later = [[BNMeTile alloc] initWithIcon:@"clock" title:@"稍后再看" subtitle:@"稍后继续的视频清单"];
    BNMeTile *dynamic = [[BNMeTile alloc] initWithIcon:@"layout-grid" title:@"关注动态" subtitle:@"关注的 UP 主的新内容"];
    [favorites addTarget:self action:@selector(openFavorites) forControlEvents:UIControlEventTouchUpInside];
    [history addTarget:self action:@selector(openHistory) forControlEvents:UIControlEventTouchUpInside];
    [later addTarget:self action:@selector(openWatchLater) forControlEvents:UIControlEventTouchUpInside];
    [dynamic addTarget:self action:@selector(openDynamic) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *rowOne = [[UIStackView alloc] initWithArrangedSubviews:@[favorites, history]];
    UIStackView *rowTwo = [[UIStackView alloc] initWithArrangedSubviews:@[later, dynamic]];
    _tileRows = @[rowOne, rowTwo];
    for (UIStackView *row in _tileRows) {
        row.translatesAutoresizingMaskIntoConstraints = NO;
        row.axis = UILayoutConstraintAxisHorizontal;
        row.distribution = UIStackViewDistributionFillEqually;
        row.spacing = BNLayoutGridGap;
    }
    _tilesStack = [[UIStackView alloc] initWithArrangedSubviews:_tileRows];
    _tilesStack.translatesAutoresizingMaskIntoConstraints = NO;
    _tilesStack.axis = UILayoutConstraintAxisVertical;
    _tilesStack.distribution = UIStackViewDistributionFillEqually;
    _tilesStack.spacing = BNLayoutGridGap;
    [_contentView addSubview:_tilesStack];

    _tilesStackHeightConstraint = [_tilesStack.heightAnchor constraintEqualToConstant:228];
    [NSLayoutConstraint activateConstraints:@[
        [_contentTitle.topAnchor constraintEqualToAnchor:_profileCard.bottomAnchor constant:BNSpace24],
        [_contentTitle.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor constant:BNSpace2],
        [_contentTitle.heightAnchor constraintEqualToConstant:BNSpace24],
        [_tilesStack.topAnchor constraintEqualToAnchor:_contentTitle.bottomAnchor constant:BNSpace12],
        [_tilesStack.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor],
        [_tilesStack.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor],
        _tilesStackHeightConstraint,
    ]];
}

- (void)buildAccountSection {
    _accountTitle = [UILabel new];
    _accountTitle.translatesAutoresizingMaskIntoConstraints = NO;
    _accountTitle.text = @"账号与设置";
    [_contentView addSubview:_accountTitle];

    _accountGroup = [UIView new];
    _accountGroup.translatesAutoresizingMaskIntoConstraints = NO;
    _accountGroup.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusPanel];
    _accountGroup.clipsToBounds = YES;
    [_contentView addSubview:_accountGroup];

    _homepageRow = [[BNMeRow alloc] initWithTitle:@"个人主页" detail:@"站内打开"];
    _accountRow = [[BNMeRow alloc] initWithTitle:@"哔哩哔哩账号" detail:@""];
    _settingsRow = [[BNMeRow alloc] initWithTitle:@"设置" detail:@""];
    _homepageRow.separator.hidden = NO;
    _settingsRow.separator.hidden = YES;
    __weak typeof(self) weakSelf = self;
    _homepageRow.handler = ^{ [weakSelf openPersonalSpace]; };
    _accountRow.handler = ^{ [weakSelf openAccountPanel]; };
    _settingsRow.handler = ^{ [weakSelf openSettings]; };
    for (BNMeRow *row in @[_homepageRow, _accountRow, _settingsRow]) {
        [_accountGroup addSubview:row];
    }
    [NSLayoutConstraint activateConstraints:@[
        [_accountTitle.topAnchor constraintEqualToAnchor:_tilesStack.bottomAnchor constant:BNSpace24],
        [_accountTitle.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor constant:BNSpace2],
        [_accountTitle.heightAnchor constraintEqualToConstant:BNSpace24],
        [_accountGroup.topAnchor constraintEqualToAnchor:_accountTitle.bottomAnchor constant:BNSpace12],
        [_accountGroup.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor],
        [_accountGroup.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor],
        [_accountGroup.heightAnchor constraintEqualToConstant:156],

        [_homepageRow.topAnchor constraintEqualToAnchor:_accountGroup.topAnchor],
        [_homepageRow.leadingAnchor constraintEqualToAnchor:_accountGroup.leadingAnchor],
        [_homepageRow.trailingAnchor constraintEqualToAnchor:_accountGroup.trailingAnchor],
        [_homepageRow.heightAnchor constraintEqualToConstant:52],
        [_accountRow.topAnchor constraintEqualToAnchor:_homepageRow.bottomAnchor],
        [_accountRow.leadingAnchor constraintEqualToAnchor:_accountGroup.leadingAnchor],
        [_accountRow.trailingAnchor constraintEqualToAnchor:_accountGroup.trailingAnchor],
        [_accountRow.heightAnchor constraintEqualToConstant:52],
        [_settingsRow.topAnchor constraintEqualToAnchor:_accountRow.bottomAnchor],
        [_settingsRow.leadingAnchor constraintEqualToAnchor:_accountGroup.leadingAnchor],
        [_settingsRow.trailingAnchor constraintEqualToAnchor:_accountGroup.trailingAnchor],
        [_settingsRow.heightAnchor constraintEqualToConstant:52],
    ]];
}

- (void)buildFooter {
    _footerLabel = [UILabel new];
    _footerLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _footerLabel.textAlignment = NSTextAlignmentCenter;
    _footerLabel.numberOfLines = 0;
    _footerLabel.text = @"BiliView 是第三方客户端，与哔哩哔哩官方无关。";
    [_contentView addSubview:_footerLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_footerLabel.topAnchor constraintEqualToAnchor:_accountGroup.bottomAnchor constant:BNSpace24],
        [_footerLabel.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor constant:BNLayoutEdgeCompact],
        [_footerLabel.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor constant:-BNLayoutEdgeCompact],
        [_footerLabel.bottomAnchor constraintEqualToAnchor:_contentView.bottomAnchor constant:-BNSpace32],
    ]];
}

- (void)themeChanged:(NSNotification *)note {
    (void)note;
    if (!self.isViewLoaded || self.view.window == nil) {
        self.themeDirty = YES;
        return;
    }
    [self applyTheme];
}

- (void)accountChanged:(NSNotification *)note {
    [self refreshAccount];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL isDark = theme.isDark;
    BOOL hasBg = [BNBackgroundManager sharedManager].hasActiveBackground;
    if (self.hasAppliedTheme &&
        self.appliedThemeDark == isDark &&
        self.appliedHasBg == hasBg &&
        !self.themeDirty) {
        return;
    }
    self.hasAppliedTheme = YES;
    self.appliedThemeDark = isDark;
    self.appliedHasBg = hasBg;
    self.themeDirty = NO;
    BOOL standalone = (self.navigationController != nil && self.parentViewController == self.navigationController);
    self.view.backgroundColor = standalone ? [theme color:BNColorRoleBackground] : UIColor.clearColor;
    self.scrollView.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    BNStyleSurfaceCard(self.profileCard, BNRadiusPanel);
    self.avatarView.backgroundColor = [theme color:BNColorRoleControlFill];
    BNStyleAvatarRing(self.avatarView);
    self.nameLabel.font = [theme font:BNTextRolePageTitle];
    self.nameLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.avatarInitialLabel.font = [theme font:BNTextRolePageTitle];
    self.avatarInitialLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.accountDetailLabel.font = [theme font:BNTextRoleMeta];
    self.accountDetailLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.homepageButton.backgroundColor = [theme color:BNColorRoleControlFill];
    [self.homepageButton setTitleColor:[theme color:BNColorRoleTextPrimary] forState:UIControlStateNormal];
    self.logoutButton.backgroundColor = [theme color:BNColorRoleControlFill];
    [self.logoutButton setTitleColor:[theme color:BNColorRoleDanger] forState:UIControlStateNormal];
    self.logoutButton.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    self.logoutButton.layer.borderColor = [[theme color:BNColorRoleDanger] colorWithAlphaComponent:0.45].CGColor;
    self.contentTitle.font = [theme font:BNTextRoleSectionTitle];
    self.contentTitle.textColor = [theme color:BNColorRoleTextPrimary];
    self.accountTitle.font = [theme font:BNTextRoleSectionTitle];
    self.accountTitle.textColor = [theme color:BNColorRoleTextPrimary];
    BNStyleSurfaceCard(self.accountGroup, BNRadiusPanel);
    self.footerLabel.font = [theme font:BNTextRoleMicro];
    self.footerLabel.textColor = [theme color:BNColorRoleTextTertiary];
    for (UIView *view in self.tilesStack.arrangedSubviews) {
        for (UIView *tile in view.subviews) {
            if ([tile respondsToSelector:@selector(applyTheme)]) [(id)tile applyTheme];
        }
    }
    for (BNMeRow *row in @[self.homepageRow, self.accountRow, self.settingsRow]) [row applyTheme];
    [self refreshAccount];
}

- (void)updateResponsiveLayoutForWidth:(CGFloat)width {
    if (width <= 0) return;
    BOOL changed = NO;
    BOOL compactProfile = width < 560.0;
    if (!self.hasAppliedProfileMode || self.usingCompactProfile != compactProfile) {
        self.hasAppliedProfileMode = YES;
        self.usingCompactProfile = compactProfile;
        self.textGroupToLogoutConstraint.active = NO;
        self.textGroupToHomepageConstraint.active = NO;
        if (compactProfile) {
            [NSLayoutConstraint deactivateConstraints:self.profileWideConstraints];
            [NSLayoutConstraint activateConstraints:self.profileCompactConstraints];
        } else {
            [NSLayoutConstraint deactivateConstraints:self.profileCompactConstraints];
            [NSLayoutConstraint activateConstraints:self.profileWideConstraints];
            BOOL loggedIn = [BNAccountSession sharedSession].loggedIn;
            if (loggedIn) self.textGroupToLogoutConstraint.active = YES;
            else self.textGroupToHomepageConstraint.active = YES;
        }
        changed = YES;
    }
    BOOL singleCol = width < 460.0;
    if (!self.hasAppliedTileMode || self.usingSingleColTiles != singleCol) {
        self.hasAppliedTileMode = YES;
        self.usingSingleColTiles = singleCol;
        CGFloat side = singleCol ? BNLayoutEdgeCompact : BNLayoutEdgeWide;
        self.contentTopConstraint.constant = side;
        self.contentLeadingConstraint.constant = side;
        self.contentTrailingConstraint.constant = -side;
        self.contentFillConstraint.constant = -(side * 2.0);
        self.tilesStackHeightConstraint.constant = singleCol ? 472.0 : 228.0;
        for (UIStackView *row in self.tileRows) {
            row.axis = singleCol ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
        }
        changed = YES;
    }
    if (changed) {
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateResponsiveLayoutForWidth:CGRectGetWidth(self.view.bounds)];
    self.avatarView.layer.cornerRadius = CGRectGetHeight(self.avatarView.bounds) / 2.0;
    self.homepageButton.layer.cornerRadius = CGRectGetHeight(self.homepageButton.bounds) / 2.0;
    self.logoutButton.layer.cornerRadius = CGRectGetHeight(self.logoutButton.bounds) / 2.0;
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self updateResponsiveLayoutForWidth:size.width];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self updateResponsiveLayoutForWidth:CGRectGetWidth(self.view.bounds)];
    }];
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)refreshAccount {
    BNAccountSession *account = [BNAccountSession sharedSession];
    self.nameLabel.text = account.loggedIn ? (account.uname.length ? account.uname : @"已登录") : @"未登录";
    if (account.loggedIn && account.hasDualAccounts) {
        self.accountDetailLabel.text = [NSString stringWithFormat:@"UID %lld · 已启用双账号", account.mid];
    } else {
        self.accountDetailLabel.text = account.loggedIn
            ? [NSString stringWithFormat:@"UID %lld", account.mid]
            : @"扫码登录哔哩哔哩账号";
    }
    if (account.hasDualAccounts) {
        BNAccountSlotInfo *mainInfo = [account slotInfoAtIndex:account.mainSlot];
        BNAccountSlotInfo *secInfo = [account slotInfoAtIndex:[account otherSlotForSlot:account.mainSlot]];
        self.accountRow.detailLabel.text = [NSString stringWithFormat:@"主：%@ · 副：%@",
                                            mainInfo.uname.length ? mainInfo.uname : @"主号",
                                            secInfo.uname.length ? secInfo.uname : @"副号"];
    } else {
        self.accountRow.detailLabel.text = account.loggedIn ? (account.uname.length ? account.uname : @"已登录") : @"未登录";
    }
    self.homepageRow.detailLabel.text = account.loggedIn ? @"" : @"未登录";
    [self.homepageButton setTitle:account.loggedIn ? @"个人主页" : @"扫码登录" forState:UIControlStateNormal];
    BOOL showLogout = account.loggedIn;
    self.logoutButton.hidden = !showLogout;
    self.textGroupToLogoutConstraint.active = NO;
    self.textGroupToHomepageConstraint.active = NO;
    if (!self.usingCompactProfile) {
        if (showLogout) {
            self.textGroupToLogoutConstraint.active = YES;
        } else {
            self.textGroupToHomepageConstraint.active = YES;
        }
    }
    [self.profileCard setNeedsLayout];
    self.avatarInitialLabel.text = account.loggedIn && account.uname.length ? [account.uname substringToIndex:1] : @"我";
    self.avatarInitialLabel.hidden = NO;
    self.avatarView.image = nil;
    if (account.loggedIn && account.face.length) {
        self.avatarGeneration += 1;
        NSInteger generation = self.avatarGeneration;
        __weak typeof(self) weakSelf = self;
        [[BNImageLoader sharedLoader] loadAvatarAtURL:account.face targetWidth:152 completion:^(UIImage *image) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || generation != self.avatarGeneration || !image) return;
            self.avatarView.image = image;
            self.avatarInitialLabel.hidden = YES;
        }];
    }
}

- (void)scrollToTop {
    [self.scrollView setContentOffset:CGPointMake(0, -self.scrollView.contentInset.top) animated:YES];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *view = touch.view;
    if ([view isDescendantOfView:self.logoutButton] || [view isDescendantOfView:self.homepageButton]) {
        return NO;
    }
    return YES;
}

- (void)confirmLogout {
    BNAccountSession *session = [BNAccountSession sharedSession];
    NSInteger currentMain = session.mainSlot;
    BNAccountSlotInfo *mainInfo = [session slotInfoAtIndex:currentMain];
    BNAccountSlotInfo *otherInfo = [session slotInfoAtIndex:[session otherSlotForSlot:currentMain]];
    BOOL willPromote = (otherInfo.loggedIn && !otherInfo.expired);
    NSString *mainName = mainInfo.uname.length ? mainInfo.uname : @"当前主账号";
    NSString *otherName = otherInfo.uname.length ? otherInfo.uname : @"副账号";
    NSString *message = willPromote
        ? [NSString stringWithFormat:@"确定要退出当前主账号「%@」吗？退出后将自动切换「%@」为主账号。", mainName, otherName]
        : @"确定要退出当前哔哩哔哩账号吗？";

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"退出登录"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"退出登录" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        (void)action;
        NSInteger promoted = -1;
        [[BNAccountSession sharedSession] logoutSlot:currentMain promotedToSlot:&promoted];
        [weakSelf refreshAccount];
        if (promoted >= 0) {
            BNShowToast([NSString stringWithFormat:@"已退出「%@」，已自动切换「%@」为主账号", mainName, otherName], NO);
        } else {
            BNShowToast(@"已退出登录", NO);
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)openAccountPanel {
    if (self.navigationController) {
        BNAccountManagerViewController *manager = [BNAccountManagerViewController new];
        [self pushPersonalPage:manager];
        return;
    }
    __weak typeof(self) weakSelf = self;
    BNPresentAccountPanel(self, ^(BOOL loggedIn) {
        (void)loggedIn;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self refreshAccount];
    });
}

- (void)openPersonalSpace {
    BNAccountSession *account = [BNAccountSession sharedSession];
    if (!account.loggedIn || account.mid <= 0) {
        __weak typeof(self) weakSelf = self;
        BNPresentAccountPanel(self, ^(BOOL loggedIn) {
            (void)loggedIn;
            __strong typeof(weakSelf) self = weakSelf;
            if (self) [self refreshAccount];
        });
        return;
    }
    BNUserSpaceViewController *space = [[BNUserSpaceViewController alloc] initWithMid:account.mid
                                                                                name:account.uname
                                                                              avatar:account.face];
    space.videoSelectionHandler = self.videoSelectionHandler;
    [self pushPersonalPage:space];
}

- (void)openSettings {
    BNSettingsViewController *settings = [BNSettingsViewController new];
    [self pushPersonalPage:settings];
}

- (void)pushPersonalPage:(UIViewController *)page {
    if (!page || !self.navigationController) return;
    UIViewController *top = self.navigationController.topViewController;
    if (top != self && top != self.parentViewController) return;
    [self.navigationController pushViewController:page animated:YES];
}

- (void)openFavorites {
    BNFavoritesViewController *page = [BNFavoritesViewController new];
    page.videoSelectionHandler = self.videoSelectionHandler;
    [self pushPersonalPage:page];
}

- (void)openHistory {
    BNHistoryViewController *page = [BNHistoryViewController new];
    page.videoSelectionHandler = self.videoSelectionHandler;
    [self pushPersonalPage:page];
}

- (void)openWatchLater {
    BNWatchLaterViewController *page = [BNWatchLaterViewController new];
    page.videoSelectionHandler = self.videoSelectionHandler;
    [self pushPersonalPage:page];
}

- (void)openDynamic {
    if (self.sectionHandler) {
        self.sectionHandler(@"dynamic");
        return;
    }
    BNDynamicViewController *page = [BNDynamicViewController new];
    page.videoSelectionHandler = self.videoSelectionHandler;
    [self pushPersonalPage:page];
}

@end
