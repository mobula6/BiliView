#import "BNUserSpaceViewController.h"
#import "BNTheme.h"
#import "BNBackgroundManager.h"
#import "BNComponents.h"
#import "BNImageLoader.h"
#import "BNBiliClient.h"
#import "BNAccountSession.h"
#import "BNAccountButton.h"
#import "BNVideoCardCell.h"
#import "BNVideoGridLayout.h"
#import "BNVideoDetailViewController.h"
#import "BNDynamicViewController.h"
#import "BNDynamicDetailViewController.h"
#import "BNImageViewerViewController.h"
#import "BNAutomation.h"
#import "BNTrace.h"
#import "BNNavigationController.h"

typedef NS_ENUM(NSInteger, BNSpaceDualColumnAdaptation) {
    BNSpaceDualColumnAdaptationSplit = 0,
    BNSpaceDualColumnAdaptationVideosOnly,
    BNSpaceDualColumnAdaptationDynamicsOnly,
};

#pragma mark - Hit Target Button

@interface BNSpaceHitButton : UIButton
@property (nonatomic, assign) UIEdgeInsets hitOutsets;
@end

@implementation BNSpaceHitButton

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    (void)event;
    CGFloat dx = MIN(0.0, (CGRectGetWidth(self.bounds) - BNTouchTargetMin) * 0.5);
    CGFloat dy = MIN(0.0, (CGRectGetHeight(self.bounds) - BNTouchTargetMin) * 0.5);
    UIEdgeInsets outsets = UIEdgeInsetsMake(MAX(self.hitOutsets.top, -dy),
                                            MAX(self.hitOutsets.left, -dx),
                                            MAX(self.hitOutsets.bottom, -dy),
                                            MAX(self.hitOutsets.right, -dx));
    CGRect expanded = CGRectMake(CGRectGetMinX(self.bounds) - outsets.left,
                                 CGRectGetMinY(self.bounds) - outsets.top,
                                 CGRectGetWidth(self.bounds) + outsets.left + outsets.right,
                                 CGRectGetHeight(self.bounds) + outsets.top + outsets.bottom);
    return CGRectContainsPoint(expanded, point);
}

@end

#pragma mark - Column Section Header

@interface BNSpaceColumnHeaderView : UIView
@property (nonatomic, strong) UIView *accentBar;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, assign) CGFloat leadingInset;
- (instancetype)initWithTitle:(NSString *)title leadingInset:(CGFloat)leadingInset;
- (void)applyTheme;
@end

@implementation BNSpaceColumnHeaderView

- (instancetype)initWithTitle:(NSString *)title leadingInset:(CGFloat)leadingInset {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    _leadingInset = leadingInset;
    self.clipsToBounds = YES;

    _accentBar = [UIView new];
    _accentBar.clipsToBounds = YES;
    [self addSubview:_accentBar];

    _titleLabel = [UILabel new];
    _titleLabel.text = title;
    _titleLabel.numberOfLines = 1;
    [self addSubview:_titleLabel];

    [self applyTheme];
    return self;
}

- (void)setLeadingInset:(CGFloat)leadingInset {
    if (fabs(_leadingInset - leadingInset) > 0.5) {
        _leadingInset = leadingInset;
        [self setNeedsLayout];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    CGFloat cy = h * 0.5;
    self.accentBar.frame = CGRectMake(self.leadingInset, cy - 7.0, 3.0, 14.0);
    self.accentBar.layer.cornerRadius = CGRectGetWidth(self.accentBar.bounds) / 2.0;
    CGFloat titleX = CGRectGetMaxX(self.accentBar.frame) + BNSpace8;
    self.titleLabel.frame = CGRectMake(titleX, 0.0, MAX(40.0, w - titleX - BNSpace12), h);
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.accentBar.backgroundColor = [theme color:BNColorRoleAccent];
    self.titleLabel.font = [theme font:BNTextRoleSectionTitle];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
}

@end

#pragma mark - Right-Column Dynamic Root VC

@interface BNSpaceDynamicRootViewController : UIViewController <BNPanelContentController>
@property (nonatomic, copy, nullable) void (^layoutHandler)(void);
@property (nonatomic, copy, nullable) void (^themeHandler)(void);
@end

@implementation BNSpaceDynamicRootViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    self.view.clipsToBounds = YES;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.layoutHandler) {
        self.layoutHandler();
    }
}

- (nullable NSString *)panelUniqueKey {
    return @"space:dynamic_root";
}

- (void)applyTheme {
    if (self.themeHandler) {
        self.themeHandler();
    }
}

@end

#pragma mark - User Space

@interface BNUserSpaceViewController () <BNInteractivePopHandling, UIGestureRecognizerDelegate, UICollectionViewDataSource, UICollectionViewDelegate, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, UICollectionViewDataSourcePrefetching>
@property (nonatomic, assign, readwrite) long long mid;
@property (nonatomic, copy) NSString *initialName;
@property (nonatomic, copy) NSString *initialAvatar;

@property (nonatomic, strong, nullable) BNBackdropView *backdropView;
@property (nonatomic, strong) UIView *headerBackdropView;
@property (nonatomic, strong) UIView *profileCard;
@property (nonatomic, strong) UIView *profileBottomHairline;
@property (nonatomic, strong) BNSpaceHitButton *backButton;
@property (nonatomic, strong) BNSpaceHitButton *inlineExpandButton;
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *avatarInitialLabel;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UIImageView *levelBadgeView;
@property (nonatomic, strong) UILabel *signLabel;
@property (nonatomic, strong) UILabel *statsLabel;
@property (nonatomic, strong) BNSpaceHitButton *detailToggleButton;
@property (nonatomic, strong) UIView *detailDisclosureContainer;
@property (nonatomic, strong) UILabel *verifyInfoLabel;
@property (nonatomic, strong) UIButton *uidChipButton;
@property (nonatomic, strong) UILabel *mcnInfoLabel;
@property (nonatomic, strong) BNSpaceHitButton *followButton;

@property (nonatomic, strong) UIView *tabBar;
@property (nonatomic, strong) BNSpaceHitButton *videosTabButton;
@property (nonatomic, strong) BNSpaceHitButton *dynamicsTabButton;
@property (nonatomic, strong) UIView *tabIndicator;
@property (nonatomic, strong) UIView *tabHairline;
@property (nonatomic, assign) NSInteger selectedTabIndex; // single-column: 0 = 投稿, 1 = 动态
@property (nonatomic, strong, nullable) UIPanGestureRecognizer *tabSwipePanGesture;
@property (nonatomic, assign) BOOL tabSwiping;
@property (nonatomic, assign) NSInteger tabSwipeOriginIndex;

@property (nonatomic, strong) UIView *videoColumnView;
@property (nonatomic, strong) BNSpaceColumnHeaderView *videoHeader;
@property (nonatomic, strong) UIView *toolbarView;
@property (nonatomic, strong) BNFilterPillBar *sortBar;
@property (nonatomic, strong) UITextField *searchField;
@property (nonatomic, strong) BNVideoGridLayout *layout;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) BNStateView *videoStateView;
@property (nonatomic, weak) BNLoadMoreFooter *visibleFooter;

@property (nonatomic, strong) UIView *columnDivider;

@property (nonatomic, strong) UIView *dynamicColumnView;
@property (nonatomic, strong) BNPanelNavigationController *rightPanelNav;
@property (nonatomic, strong) BNSpaceDynamicRootViewController *dynamicRootVC;
@property (nonatomic, strong) BNSpaceColumnHeaderView *dynamicHeader;
@property (nonatomic, strong) UITableView *dynamicTableView;
@property (nonatomic, strong) UIRefreshControl *dynamicRefreshControl;
@property (nonatomic, strong) BNLoadMoreFooter *dynamicFooter;
@property (nonatomic, strong) BNStateView *dynamicStateView;

@property (nonatomic, strong, nullable) BNUserProfile *profile;
@property (nonatomic, copy) NSArray<BNVideo *> *items;
@property (nonatomic, assign) NSInteger sortIndex;
@property (nonatomic, copy) NSString *keyword;
@property (nonatomic, assign) NSInteger page;
@property (nonatomic, assign) BOOL hasMore;
@property (nonatomic, assign) BOOL videosSettled;
@property (nonatomic, assign) BOOL loadingProfile;
@property (nonatomic, assign) BOOL loadingVideos;
@property (nonatomic, assign) BOOL loadingMore;
@property (nonatomic, assign) BOOL showSkeleton;
@property (nonatomic, assign) BOOL footerRetry;
@property (nonatomic, copy, nullable) NSString *videosErrorMessage;

@property (nonatomic, copy) NSArray<BNDynamicItem *> *dynamicItems;
@property (nonatomic, copy) NSString *dynamicOffset;
@property (nonatomic, assign) BOOL dynamicHasMore;
@property (nonatomic, assign) BOOL dynamicLoadedOnce;
@property (nonatomic, assign) BOOL loadingDynamics;
@property (nonatomic, assign) BOOL loadingMoreDynamics;
@property (nonatomic, assign) BOOL dynamicFooterRetry;
@property (nonatomic, copy, nullable) NSString *dynamicErrorMessage;
@property (nonatomic, assign) NSInteger dynamicAutoBackfillRemaining;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *dynamicHeightCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *dynamicPrefetchTokens;

@property (nonatomic, assign) BOOL didInitialLoad;
@property (nonatomic, assign) BOOL profileDetailsExpanded;
@property (nonatomic, assign) BOOL loadingAccInfo;
@property (nonatomic, assign) BOOL loadedAccInfoOnce;
@property (nonatomic, assign) BOOL followPending;
@property (nonatomic, assign) NSInteger profileGeneration;
@property (nonatomic, assign) NSInteger videosGeneration;
@property (nonatomic, assign) NSInteger dynamicGeneration;
@property (nonatomic, strong, nullable) id avatarLoadToken;
@property (nonatomic, strong, nullable) dispatch_block_t searchDebounceWork;
@property (nonatomic, strong) NSMutableDictionary<NSIndexPath *, id> *prefetchTokens;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *toolbarRegularConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *toolbarCompactConstraints;

@property (nonatomic, assign, readwrite) BOOL dualColumnMode;
@property (nonatomic, assign) BNSpaceDualColumnAdaptation dualColumnAdaptation;
@property (nonatomic, assign) BOOL hasLockedDualColumnAdaptation;
@property (nonatomic, assign) BOOL hasAppliedColumnMode;
@property (nonatomic, assign) BOOL compactProfileLayout;
@property (nonatomic, assign) BOOL compactToolbarLayout;
@property (nonatomic, assign) CGFloat headerCollapseProgress;
@property (nonatomic, assign) CGFloat lastDynamicWidth;
@property (nonatomic, assign) CGFloat lastCollectionWidth;
@property (nonatomic, assign) CGFloat lastLayoutWidth;
@property (nonatomic, assign) CGFloat lastLayoutHeight;
@property (nonatomic, assign) CGFloat appliedVideoTopInset;
@property (nonatomic, assign) CGFloat appliedDynamicTopInset;
@property (nonatomic, assign) BOOL hasInitializedVideoOffset;
@property (nonatomic, assign) BOOL hasInitializedDynamicOffset;
@property (nonatomic, assign) BOOL updatingScrollFrames;
@property (nonatomic, weak, nullable) UIScrollView *activeDualScrollView;
@end

@implementation BNUserSpaceViewController

- (instancetype)initWithMid:(long long)mid
                       name:(nullable NSString *)name
                     avatar:(nullable NSString *)avatar {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    _mid = mid;
    _initialName = [name copy] ?: @"";
    _initialAvatar = [avatar copy] ?: @"";
    _items = @[];
    _dynamicItems = @[];
    _dynamicOffset = @"";
    _dynamicHasMore = YES;
    _dynamicAutoBackfillRemaining = 3;
    _prefetchTokens = [NSMutableDictionary dictionary];
    _dynamicHeightCache = [NSMutableDictionary dictionary];
    _dynamicPrefetchTokens = [NSMutableDictionary dictionary];
    _keyword = @"";
    _page = 1;
    _hasMore = YES;
    self.title = _initialName.length ? _initialName : @"UP 主空间";
    return self;
}

- (instancetype)initWithMid:(long long)mid {
    return [self initWithMid:mid name:nil avatar:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (_searchDebounceWork) dispatch_block_cancel(_searchDebounceWork);
    if (_avatarLoadToken) [[BNImageLoader sharedLoader] cancelImageLoad:_avatarLoadToken];
    for (id token in _prefetchTokens.allValues) {
        [[BNImageLoader sharedLoader] cancelImageLoad:token];
    }
    [_prefetchTokens removeAllObjects];
    for (id token in _dynamicPrefetchTokens.allValues) {
        [[BNImageLoader sharedLoader] cancelImageLoad:token];
    }
    [_dynamicPrefetchTokens removeAllObjects];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return [BNTheme sharedTheme].isDark ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.automaticallyAdjustsScrollViewInsets = NO;
    BNTheme *theme = [BNTheme sharedTheme];
    self.view.backgroundColor = [theme color:BNColorRoleBackground];
    if (self.inlineMode) {
        self.view.clipsToBounds = YES;
    } else {
        _backdropView = BNAttachBackdropToView(self.view);
    }

    [self buildVideoColumn];
    [self buildDynamicColumn];
    [self buildHeaderChrome];
    [self buildTabBar];

    _tabSwipePanGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleTabSwipePan:)];
    _tabSwipePanGesture.maximumNumberOfTouches = 1;
    _tabSwipePanGesture.cancelsTouchesInView = YES;
    _tabSwipePanGesture.delaysTouchesBegan = NO;
    _tabSwipePanGesture.delegate = self;
    [self.view addGestureRecognizer:_tabSwipePanGesture];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(themeChanged:)
                                                 name:BNThemeDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(themeChanged:)
                                                 name:BNBackgroundDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(accountChanged:)
                                                 name:BNAccountDidChangeNotification
                                               object:nil];

    [self applyTheme];
    [self updateProfileUI];
    [self layoutSpaceFramesAndScrollProgress];

    if (self.mid <= 0) {
        self.videosErrorMessage = @"缺少有效的 UP 主 UID。";
        self.dynamicErrorMessage = @"缺少有效的 UP 主 UID。";
        [self updateVideoStateView];
        [self updateDynamicStateView];
    } else {
        self.didInitialLoad = YES;
        [self loadProfile];
        [self loadFirstVideosPage];
        if ((self.dualColumnMode && !self.deferDynamicsLoadDuringExpand) || (!self.inlineMode && [BNAutomationValue(@"BN_SPACE_TAB") isEqualToString:@"dynamic"])) {
            [self loadFirstDynamicsPage];
        }
        if (!self.inlineMode && !self.dualColumnMode && [BNAutomationValue(@"BN_SPACE_TAB") isEqualToString:@"dynamic"]) {
            [self switchTabToIndex:1 animated:NO];
        }
    }
}

- (UIView *)inlineHeaderAnchorView {
    return self.inlineExpandButton;
}

- (void)setInlineMode:(BOOL)inlineMode {
    if (_inlineMode == inlineMode) return;
    _inlineMode = inlineMode;
    if (!self.isViewLoaded) return;
    self.view.clipsToBounds = inlineMode;
    self.inlineExpandButton.hidden = !inlineMode;
    [self updateInlineExpandButtonAppearance];
    [self applyTheme];
    [self layoutSpaceFramesAndScrollProgress];
}

- (void)setInlineExpandedFullscreen:(BOOL)inlineExpandedFullscreen {
    if (_inlineExpandedFullscreen == inlineExpandedFullscreen) return;
    CGFloat savedVideoTravel = self.hasInitializedVideoOffset
        ? MAX(0.0, self.collectionView.contentOffset.y + self.collectionView.contentInset.top)
        : 0.0;
    CGFloat savedDynamicTravel = self.hasInitializedDynamicOffset
        ? MAX(0.0, self.dynamicTableView.contentOffset.y + self.dynamicTableView.contentInset.top)
        : 0.0;
    _inlineExpandedFullscreen = inlineExpandedFullscreen;
    if (!self.isViewLoaded) return;
    if (!inlineExpandedFullscreen) {
        [self.rightPanelNav popToRootViewControllerAnimated:NO];
    }
    [self updateInlineExpandButtonAppearance];
    [self applyTheme];
    [self layoutSpaceFramesAndScrollProgress];
    [self restoreScrollTravel:savedVideoTravel forScrollView:self.collectionView];
    [self restoreScrollTravel:savedDynamicTravel forScrollView:self.dynamicTableView];
    [self layoutSpaceFramesAndScrollProgress];
}

- (void)restoreScrollTravel:(CGFloat)travel forScrollView:(UIScrollView *)scrollView {
    if (!scrollView) return;
    [scrollView layoutIfNeeded];
    CGFloat minY = -scrollView.contentInset.top;
    CGFloat maxY = MAX(minY, scrollView.contentSize.height + scrollView.contentInset.bottom - CGRectGetHeight(scrollView.bounds));
    CGFloat targetY = minY + MAX(0.0, travel);
    CGFloat clampedY = MIN(MAX(minY, targetY), maxY);
    if (fabs(scrollView.contentOffset.y - clampedY) > 0.5) {
        self.updatingScrollFrames = YES;
        [scrollView setContentOffset:CGPointMake(0.0, clampedY) animated:NO];
        self.updatingScrollFrames = NO;
    }
}

- (void)inlineExpandTapped {
    if (!self.inlineMode || !self.inlineToggleFullscreenHandler) return;
    self.inlineToggleFullscreenHandler(self, !self.inlineExpandedFullscreen);
}

- (void)backTapped {
    if (self.inlineMode && self.inlineExpandedFullscreen && self.inlineToggleFullscreenHandler) {
        self.inlineToggleFullscreenHandler(self, NO);
        return;
    }
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && panelNav.viewControllers.count > 1 && panelNav.topViewController == self) {
        [panelNav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
        return;
    }
    if (self.inlineMode && self.inlineBackHandler) {
        self.inlineBackHandler();
        return;
    }
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)detailToggleTapped {
    self.profileDetailsExpanded = !self.profileDetailsExpanded;
    [self updateDetailToggleAppearance];
    if (self.profileDetailsExpanded && !self.loadedAccInfoOnce) {
        [self loadAccInfoIfNeededForGeneration:self.profileGeneration];
    }
    if (self.isViewLoaded && self.view.window != nil && ![BNTheme sharedTheme].reduceMotion) {
        [UIView animateWithDuration:BNMotionFade
                              delay:0.0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            [self layoutSpaceFramesAndScrollProgress];
        } completion:nil];
    } else {
        [self layoutSpaceFramesAndScrollProgress];
    }
}

- (void)uidChipTapped {
    if (self.mid <= 0) return;
    [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"%lld", self.mid];
    BNShowToast(@"已复制 UID", NO);
}

- (void)updateDetailToggleAppearance {
    if (!self.detailToggleButton) return;
    BNTheme *theme = [BNTheme sharedTheme];
    NSString *title = self.profileDetailsExpanded ? @"收起" : @"详情";
    [self.detailToggleButton setTitle:title forState:UIControlStateNormal];
    [self.detailToggleButton setTitleColor:[theme color:BNColorRoleTextSecondary] forState:UIControlStateNormal];
    self.detailToggleButton.titleLabel.font = [theme font:BNTextRoleMicro];
    [self.detailToggleButton setImage:[theme iconNamed:@"chevron-down" size:14 filled:NO] forState:UIControlStateNormal];
    self.detailToggleButton.tintColor = [theme color:BNColorRoleTextTertiary];
    self.detailToggleButton.imageView.transform = self.profileDetailsExpanded
        ? CGAffineTransformMakeRotation(M_PI)
        : CGAffineTransformIdentity;
    self.detailToggleButton.accessibilityLabel = self.profileDetailsExpanded ? @"收起空间详情" : @"展开空间详情";
}

#pragma mark - Build Subviews

- (void)buildHeaderChrome {
    _headerBackdropView = [UIView new];
    _headerBackdropView.userInteractionEnabled = NO;
    [self.view addSubview:_headerBackdropView];

    _profileCard = [UIView new];
    _profileCard.clipsToBounds = YES;
    [self.view addSubview:_profileCard];

    _profileBottomHairline = [UIView new];
    [_profileCard addSubview:_profileBottomHairline];

    _backButton = [BNSpaceHitButton buttonWithType:UIButtonTypeSystem];
    _backButton.accessibilityLabel = @"返回";
    _backButton.layer.masksToBounds = YES;
    [_backButton addTarget:self action:@selector(backTapped) forControlEvents:UIControlEventTouchUpInside];
    [_profileCard addSubview:_backButton];

    _inlineExpandButton = [BNSpaceHitButton buttonWithType:UIButtonTypeSystem];
    _inlineExpandButton.layer.masksToBounds = YES;
    _inlineExpandButton.hidden = !self.inlineMode;
    [_inlineExpandButton addTarget:self action:@selector(inlineExpandTapped) forControlEvents:UIControlEventTouchUpInside];
    [_profileCard addSubview:_inlineExpandButton];

    _avatarView = [UIImageView new];
    _avatarView.contentMode = UIViewContentModeScaleAspectFill;
    _avatarView.clipsToBounds = YES;
    [_profileCard addSubview:_avatarView];

    _avatarInitialLabel = [UILabel new];
    _avatarInitialLabel.textAlignment = NSTextAlignmentCenter;
    [_profileCard addSubview:_avatarInitialLabel];

    _nameLabel = [UILabel new];
    _nameLabel.numberOfLines = 1;
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_profileCard addSubview:_nameLabel];

    _levelBadgeView = [UIImageView new];
    _levelBadgeView.contentMode = UIViewContentModeScaleAspectFit;
    _levelBadgeView.hidden = YES;
    [_profileCard addSubview:_levelBadgeView];

    _statsLabel = [UILabel new];
    _statsLabel.numberOfLines = 1;
    _statsLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_profileCard addSubview:_statsLabel];

    _detailToggleButton = [BNSpaceHitButton buttonWithType:UIButtonTypeCustom];
    _detailToggleButton.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    _detailToggleButton.titleEdgeInsets = UIEdgeInsetsMake(0, -2, 0, 2);
    _detailToggleButton.imageEdgeInsets = UIEdgeInsetsMake(0, 2, 0, -2);
    [_detailToggleButton addTarget:self action:@selector(detailToggleTapped) forControlEvents:UIControlEventTouchUpInside];
    [_profileCard addSubview:_detailToggleButton];

    _detailDisclosureContainer = [UIView new];
    _detailDisclosureContainer.clipsToBounds = YES;
    _detailDisclosureContainer.hidden = YES;
    [_profileCard addSubview:_detailDisclosureContainer];

    _verifyInfoLabel = [UILabel new];
    _verifyInfoLabel.numberOfLines = 2;
    _verifyInfoLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _verifyInfoLabel.hidden = YES;
    [_detailDisclosureContainer addSubview:_verifyInfoLabel];

    _signLabel = [UILabel new];
    _signLabel.numberOfLines = 0;
    _signLabel.lineBreakMode = NSLineBreakByWordWrapping;
    [_detailDisclosureContainer addSubview:_signLabel];

    _uidChipButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _uidChipButton.contentEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 8);
    _uidChipButton.accessibilityLabel = @"复制 UID";
    [_uidChipButton addTarget:self action:@selector(uidChipTapped) forControlEvents:UIControlEventTouchUpInside];
    [_detailDisclosureContainer addSubview:_uidChipButton];

    _mcnInfoLabel = [UILabel new];
    _mcnInfoLabel.numberOfLines = 1;
    _mcnInfoLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _mcnInfoLabel.hidden = YES;
    [_detailDisclosureContainer addSubview:_mcnInfoLabel];

    _followButton = [BNSpaceHitButton buttonWithType:UIButtonTypeSystem];
    _followButton.layer.masksToBounds = YES;
    [_followButton addTarget:self action:@selector(followTapped) forControlEvents:UIControlEventTouchUpInside];
    [_profileCard addSubview:_followButton];
}

- (void)buildTabBar {
    _tabBar = [UIView new];
    _tabBar.clipsToBounds = YES;
    [self.view addSubview:_tabBar];

    _videosTabButton = [BNSpaceHitButton buttonWithType:UIButtonTypeCustom];
    [_videosTabButton setTitle:@"投稿" forState:UIControlStateNormal];
    _videosTabButton.tag = 0;
    [_videosTabButton addTarget:self action:@selector(tabButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
    [_tabBar addSubview:_videosTabButton];

    _dynamicsTabButton = [BNSpaceHitButton buttonWithType:UIButtonTypeCustom];
    [_dynamicsTabButton setTitle:@"动态" forState:UIControlStateNormal];
    _dynamicsTabButton.tag = 1;
    [_dynamicsTabButton addTarget:self action:@selector(tabButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
    [_tabBar addSubview:_dynamicsTabButton];

    _tabIndicator = [UIView new];
    _tabIndicator.clipsToBounds = YES;
    [_tabBar addSubview:_tabIndicator];

    _tabHairline = [UIView new];
    [_tabBar addSubview:_tabHairline];
}

- (void)buildVideoColumn {
    _videoColumnView = [UIView new];
    _videoColumnView.clipsToBounds = YES;
    [self.view addSubview:_videoColumnView];

    _layout = [BNVideoGridLayout new];
    _layout.gap = BNLayoutGridGap;
    _layout.lineGap = BNLayoutGridLineGap;
    _layout.sectionInset = UIEdgeInsetsMake(0.0, BNLayoutEdgeWide, BNSpace32, BNLayoutGridGap);

    _collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:_layout];
    _collectionView.backgroundColor = UIColor.clearColor;
    _collectionView.alwaysBounceVertical = YES;
    _collectionView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _collectionView.dataSource = self;
    _collectionView.delegate = self;
    _collectionView.prefetchDataSource = self;
    [_collectionView registerClass:BNVideoCardCell.class forCellWithReuseIdentifier:@"video"];
    [_collectionView registerClass:BNLoadMoreFooter.class
        forSupplementaryViewOfKind:UICollectionElementKindSectionFooter
               withReuseIdentifier:@"footer"];
    BNInstallHorizontalSwipeGuard(_collectionView);
    [_videoColumnView addSubview:_collectionView];

    _refreshControl = [[UIRefreshControl alloc] init];
    [_refreshControl addTarget:self action:@selector(pulledVideosRefresh) forControlEvents:UIControlEventValueChanged];
    _collectionView.refreshControl = _refreshControl;

    __weak typeof(self) weakSelf = self;
    _videoStateView = [BNStateView new];
    _videoStateView.translatesAutoresizingMaskIntoConstraints = YES;
    _videoStateView.hidden = YES;
    _videoStateView.retryHandler = ^{
        [weakSelf loadProfile];
        [weakSelf loadFirstVideosPage];
    };
    [_videoColumnView addSubview:_videoStateView];

    _videoHeader = [[BNSpaceColumnHeaderView alloc] initWithTitle:@"投稿视频" leadingInset:BNLayoutEdgeWide];
    [_videoColumnView addSubview:_videoHeader];

    _toolbarView = [UIView new];
    [_videoColumnView addSubview:_toolbarView];

    _sortBar = [[BNFilterPillBar alloc] initWithTitles:@[@"最新发布", @"最多播放", @"最多收藏"]];
    _sortBar.translatesAutoresizingMaskIntoConstraints = NO;
    _sortBar.selectionHandler = ^(NSInteger index) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.sortIndex == index) return;
        self.sortIndex = index;
        [self loadFirstVideosPage];
    };
    [_toolbarView addSubview:_sortBar];

    _searchField = [UITextField new];
    _searchField.translatesAutoresizingMaskIntoConstraints = NO;
    _searchField.borderStyle = UITextBorderStyleNone;
    _searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _searchField.returnKeyType = UIReturnKeySearch;
    _searchField.keyboardAppearance = [[BNTheme sharedTheme] keyboardAppearance];
    _searchField.autocorrectionType = UITextAutocorrectionTypeNo;
    _searchField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _searchField.delegate = self;
    UIView *leftPad = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 32, 32)];
    UIImageView *searchIcon = [[UIImageView alloc] initWithFrame:CGRectMake(10, 8, BNIconSizeSmall, BNIconSizeSmall)];
    searchIcon.contentMode = UIViewContentModeScaleAspectFit;
    searchIcon.tag = 901;
    [leftPad addSubview:searchIcon];
    _searchField.leftView = leftPad;
    _searchField.leftViewMode = UITextFieldViewModeAlways;
    [_searchField addTarget:self action:@selector(searchFieldChanged) forControlEvents:UIControlEventEditingChanged];
    [_toolbarView addSubview:_searchField];

    _toolbarRegularConstraints = @[
        [_sortBar.leadingAnchor constraintEqualToAnchor:_toolbarView.leadingAnchor],
        [_sortBar.centerYAnchor constraintEqualToAnchor:_toolbarView.centerYAnchor],
        [_sortBar.heightAnchor constraintEqualToConstant:BNSpace32],

        [_searchField.trailingAnchor constraintEqualToAnchor:_toolbarView.trailingAnchor],
        [_searchField.centerYAnchor constraintEqualToAnchor:_toolbarView.centerYAnchor],
        [_searchField.heightAnchor constraintEqualToConstant:BNSpace32],
        [_searchField.widthAnchor constraintEqualToConstant:200],
        [_searchField.leadingAnchor constraintGreaterThanOrEqualToAnchor:_sortBar.trailingAnchor constant:BNSpace12],
    ];
    _toolbarCompactConstraints = @[
        [_sortBar.topAnchor constraintEqualToAnchor:_toolbarView.topAnchor],
        [_sortBar.leadingAnchor constraintEqualToAnchor:_toolbarView.leadingAnchor],
        [_sortBar.trailingAnchor constraintLessThanOrEqualToAnchor:_toolbarView.trailingAnchor],
        [_sortBar.heightAnchor constraintEqualToConstant:BNSpace32],

        [_searchField.topAnchor constraintEqualToAnchor:_sortBar.bottomAnchor constant:BNSpace8],
        [_searchField.leadingAnchor constraintEqualToAnchor:_toolbarView.leadingAnchor],
        [_searchField.trailingAnchor constraintEqualToAnchor:_toolbarView.trailingAnchor],
        [_searchField.heightAnchor constraintEqualToConstant:BNSpace32],
    ];
    [NSLayoutConstraint activateConstraints:_toolbarRegularConstraints];
}

- (void)buildDynamicColumn {
    _columnDivider = [UIView new];
    [self.view addSubview:_columnDivider];

    _dynamicColumnView = [UIView new];
    _dynamicColumnView.clipsToBounds = YES;
    [self.view addSubview:_dynamicColumnView];

    _dynamicRootVC = [BNSpaceDynamicRootViewController new];
    __weak typeof(self) weakSelf = self;
    _dynamicRootVC.layoutHandler = ^{
        [weakSelf layoutDynamicRootContents];
    };
    _dynamicRootVC.themeHandler = ^{
        [weakSelf syncRightPanelBackgroundColor];
    };

    _rightPanelNav = [[BNPanelNavigationController alloc] initWithRootViewController:_dynamicRootVC];
    _rightPanelNav.stackDidChangeHandler = ^{
        [weakSelf syncRightPanelBackgroundColor];
    };
    [self addChildViewController:_rightPanelNav];
    _rightPanelNav.view.frame = _dynamicColumnView.bounds;
    _rightPanelNav.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_dynamicColumnView addSubview:_rightPanelNav.view];
    [_rightPanelNav didMoveToParentViewController:self];

    _dynamicTableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _dynamicTableView.backgroundColor = UIColor.clearColor;
    _dynamicTableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _dynamicTableView.alwaysBounceVertical = YES;
    _dynamicTableView.alwaysBounceHorizontal = NO;
    _dynamicTableView.showsHorizontalScrollIndicator = NO;
    _dynamicTableView.estimatedRowHeight = 0;
    _dynamicTableView.dataSource = self;
    _dynamicTableView.delegate = self;
    [_dynamicTableView registerClass:BNDynamicCell.class forCellReuseIdentifier:@"dynamic"];
    BNInstallHorizontalSwipeGuard(_dynamicTableView);
    [_dynamicRootVC.view addSubview:_dynamicTableView];

    _dynamicRefreshControl = [[UIRefreshControl alloc] init];
    [_dynamicRefreshControl addTarget:self action:@selector(pulledDynamicsRefresh) forControlEvents:UIControlEventValueChanged];
    _dynamicTableView.refreshControl = _dynamicRefreshControl;

    _dynamicFooter = [[BNLoadMoreFooter alloc] initWithFrame:CGRectMake(0, 0, 320, 48)];
    _dynamicFooter.retryHandler = ^{ [weakSelf loadMoreDynamics]; };
    BNUpdateTableFooter(_dynamicTableView, _dynamicFooter, NO);

    _dynamicStateView = [BNStateView new];
    _dynamicStateView.translatesAutoresizingMaskIntoConstraints = YES;
    _dynamicStateView.hidden = YES;
    _dynamicStateView.retryHandler = ^{
        [weakSelf loadProfile];
        [weakSelf loadFirstDynamicsPage];
    };
    [_dynamicRootVC.view addSubview:_dynamicStateView];

    _dynamicHeader = [[BNSpaceColumnHeaderView alloc] initWithTitle:@"图文与动态" leadingInset:BNLayoutGridGap];
    [_dynamicRootVC.view addSubview:_dynamicHeader];
}

#pragma mark - Responsive & Scroll-Driven Layout

- (BNSpaceDualColumnAdaptation)resolvedDualColumnAdaptation {
    if (!self.dualColumnMode) return BNSpaceDualColumnAdaptationSplit;
    if (self.hasLockedDualColumnAdaptation) {
        return self.dualColumnAdaptation;
    }
    BOOL videosKnownPresent = (self.items.count > 0);
    BOOL videosKnownEmpty = self.videosSettled &&
                            !self.loadingVideos &&
                            !self.videosErrorMessage.length &&
                            self.items.count == 0 &&
                            !self.hasMore &&
                            self.keyword.length == 0 &&
                            self.sortIndex == 0;
    BOOL dynamicsSettled = self.dynamicLoadedOnce &&
                           !self.loadingDynamics &&
                           !self.loadingMoreDynamics &&
                           !self.dynamicErrorMessage.length;
    BOOL dynamicsKnownPresent = (self.dynamicItems.count > 0);
    BOOL dynamicsKnownEmpty = dynamicsSettled &&
                              self.dynamicItems.count == 0 &&
                              !self.dynamicHasMore;

    if (videosKnownPresent && dynamicsKnownEmpty) {
        return BNSpaceDualColumnAdaptationVideosOnly;
    }
    if (videosKnownEmpty && dynamicsKnownPresent) {
        return BNSpaceDualColumnAdaptationDynamicsOnly;
    }
    return BNSpaceDualColumnAdaptationSplit;
}

- (void)evaluateDualColumnAdaptationAnimated:(BOOL)animated {
    if (!self.dualColumnMode) return;
    BNSpaceDualColumnAdaptation prev = self.dualColumnAdaptation;
    BOOL videosDefinitive = (self.items.count > 0) ||
                            (self.videosSettled && !self.loadingVideos && !self.videosErrorMessage.length &&
                             !self.hasMore && self.keyword.length == 0 && self.sortIndex == 0);
    BOOL dynamicsDefinitive = (self.dynamicItems.count > 0) ||
                              (self.dynamicLoadedOnce && !self.loadingDynamics && !self.loadingMoreDynamics &&
                               !self.dynamicErrorMessage.length && !self.dynamicHasMore);
    if (!videosDefinitive || !dynamicsDefinitive) return;

    BNSpaceDualColumnAdaptation next = [self resolvedDualColumnAdaptation];
    self.dualColumnAdaptation = next;
    self.hasLockedDualColumnAdaptation = YES;

    if (prev == next) return;
    BNTrace(@"space dual_adapt mid=%lld adapt=%ld videos=%lu dynamics=%lu",
            self.mid, (long)next, (unsigned long)self.items.count, (unsigned long)self.dynamicItems.count);

    BOOL doAnim = animated && self.isViewLoaded && self.view.window != nil && ![BNTheme sharedTheme].reduceMotion;
    if (doAnim) {
        [UIView animateWithDuration:BNMotionFade
                              delay:0.0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            [self layoutSpaceFramesAndScrollProgress];
        } completion:nil];
    } else {
        [self layoutSpaceFramesAndScrollProgress];
    }
}

- (CGFloat)measureSignHeightForWidth:(CGFloat)width {
    if (!self.signLabel.text.length || width < 20.0) return 0.0;
    UIFont *font = self.signLabel.font ?: [[BNTheme sharedTheme] font:BNTextRoleMeta];
    CGSize fit = [self.signLabel.text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                                   options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                                attributes:@{NSFontAttributeName: font}
                                                   context:nil].size;
    return MIN(160.0, MAX(ceil(font.lineHeight), ceil(fit.height)));
}

- (CGFloat)measureVerifyHeightForWidth:(CGFloat)width {
    if (self.verifyInfoLabel.hidden || !self.verifyInfoLabel.text.length || width < 20.0) return 0.0;
    UIFont *font = self.verifyInfoLabel.font ?: [[BNTheme sharedTheme] font:BNTextRoleMicro];
    CGSize fit = [self.verifyInfoLabel.text boundingRectWithSize:CGSizeMake(width, font.lineHeight * 2.0 + 4.0)
                                                         options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                                      attributes:@{NSFontAttributeName: font}
                                                         context:nil].size;
    return MAX(ceil(font.lineHeight), ceil(fit.height));
}

- (CGFloat)measureDisclosureHeightForWidth:(CGFloat)width {
    if (!self.profileDetailsExpanded) return 0.0;
    CGFloat y = 0.0;
    CGFloat verifyH = [self measureVerifyHeightForWidth:width];
    if (verifyH > 0.0) y += verifyH + 4.0;
    CGFloat signH = [self measureSignHeightForWidth:width];
    if (signH > 0.0) y += signH + 6.0;
    y += 24.0; // UID copy chip + MCN row
    return y;
}

- (CGFloat)followButtonWidthForSplitCompact:(BOOL)splitCompact height:(CGFloat)followH {
    if (self.followButton.hidden) return 0.0;
    CGSize fit = [self.followButton sizeThatFits:CGSizeMake(140.0, followH)];
    CGFloat minW = splitCompact ? 56.0 : 76.0;
    CGFloat pad = splitCompact ? 16.0 : 22.0;
    return MIN(98.0, MAX(minW, ceil(fit.width) + pad));
}

- (void)layoutProfileCardContentsWithProgress:(CGFloat)p
                                 splitCompact:(BOOL)splitCompact
                                        cardW:(CGFloat)cardW
                                expandedHeight:(CGFloat)expandedHeaderH {
    CGFloat padX = splitCompact ? BNSpace12 : BNLayoutPanelInset;
    CGFloat backSide = splitCompact ? 30.0 : (34.0 - 4.0 * p);
    CGFloat expandSide = splitCompact ? 30.0 : (32.0 - 2.0 * p);
    CGFloat followH = splitCompact ? 28.0 : (32.0 - 4.0 * p);

    CGFloat rowCenterY = splitCompact
        ? (28.0 - 4.0 * p)
        : (26.0 - 2.0 * p);

    CGFloat rightCursor = cardW - padX;
    if (self.inlineMode) {
        CGFloat expandX = rightCursor - expandSide;
        self.inlineExpandButton.frame = CGRectMake(expandX, rowCenterY - expandSide * 0.5, expandSide, expandSide);
        self.inlineExpandButton.layer.cornerRadius = expandSide * 0.5;
        rightCursor = expandX - 6.0;
    }

    if (!self.followButton.hidden) {
        CGFloat followW = [self followButtonWidthForSplitCompact:splitCompact height:followH];
        CGFloat followX = rightCursor - followW;
        self.followButton.frame = CGRectMake(followX, rowCenterY - followH * 0.5, followW, followH);
        self.followButton.layer.cornerRadius = followH * 0.5;
        rightCursor = followX - 8.0;
    }

    self.backButton.frame = CGRectMake(padX, rowCenterY - backSide * 0.5, backSide, backSide);
    self.backButton.layer.cornerRadius = backSide * 0.5;

    CGFloat avatarStartSide = splitCompact ? 40.0 : 56.0;
    CGFloat avatarSide = avatarStartSide + (28.0 - avatarStartSide) * p;
    CGFloat avatarGap = splitCompact ? BNSpace8 : (BNSpace12 - 4.0 * p);
    CGFloat avatarX = CGRectGetMaxX(self.backButton.frame) + avatarGap;
    CGFloat avatarCenterY = splitCompact
        ? (28.0 - 4.0 * p)
        : (42.0 + (24.0 - 42.0) * p);
    self.avatarView.frame = CGRectMake(avatarX, avatarCenterY - avatarSide * 0.5, avatarSide, avatarSide);
    self.avatarView.layer.cornerRadius = avatarSide * 0.5;
    self.avatarInitialLabel.frame = self.avatarView.frame;

    CGFloat textX = CGRectGetMaxX(self.avatarView.frame) + (splitCompact ? BNSpace8 : (BNSpace12 - 4.0 * p));
    CGFloat badgeFade = MAX(0.0, 1.0 - p * 1.8);
    CGFloat badgeW = (!self.levelBadgeView.hidden && self.levelBadgeView.image && self.levelBadgeView.image.size.height > 0.0)
        ? MAX(16.0, ceil(self.levelBadgeView.image.size.width * ((CGFloat)BNIconSizeMicro / self.levelBadgeView.image.size.height)))
        : 0.0;
    CGFloat badgeGap = (badgeW > 0.0) ? (splitCompact ? 6.0 : 8.0) : 0.0;
    CGFloat badgeReserve = (badgeW + badgeGap) * MAX(0.0, 1.0 - p);

    CGFloat nameAvailW = MAX(32.0, rightCursor - textX - badgeReserve);
    CGSize nameFit = [self.nameLabel sizeThatFits:CGSizeMake(nameAvailW, 24.0)];
    CGFloat nameW = MIN(nameAvailW, ceil(nameFit.width));
    CGFloat nameH = 22.0;
    CGFloat nameY = splitCompact
        ? (rowCenterY - nameH * 0.5)
        : (15.0 + ((24.0 - nameH * 0.5) - 15.0) * p);
    self.nameLabel.frame = CGRectMake(textX, nameY, nameW, nameH);

    if (badgeW > 0.0) {
        self.levelBadgeView.frame = CGRectMake(CGRectGetMaxX(self.nameLabel.frame) + badgeGap,
                                               nameY + (nameH - BNIconSizeMicro) * 0.5,
                                               badgeW,
                                               BNIconSizeMicro);
        self.levelBadgeView.alpha = badgeFade;
    } else {
        self.levelBadgeView.alpha = 0.0;
    }

    CGFloat detailAlpha = MAX(0.0, 1.0 - p * 1.8);
    self.statsLabel.alpha = detailAlpha;
    self.detailToggleButton.alpha = detailAlpha;
    self.detailToggleButton.userInteractionEnabled = (detailAlpha > 0.25);

    CGFloat detailX = splitCompact ? padX : textX;
    CGFloat detailW = splitCompact ? MAX(80.0, cardW - padX * 2.0) : MAX(80.0, cardW - padX - textX);
    CGFloat statsY = splitCompact ? (54.0 - 8.0 * p) : (54.0 - 8.0 * p);
    CGFloat toggleW = 54.0;
    CGFloat statsW = MAX(40.0, detailW - toggleW - 8.0);
    CGFloat statsH = self.statsLabel.text.length ? 18.0 : 18.0;
    self.statsLabel.frame = CGRectMake(detailX, statsY, statsW, statsH);
    self.detailToggleButton.frame = CGRectMake(detailX + detailW - toggleW, statsY - 3.0, toggleW, 24.0);

    CGFloat discH = [self measureDisclosureHeightForWidth:detailW];
    if (self.profileDetailsExpanded && discH > 0.0) {
        self.detailDisclosureContainer.hidden = NO;
        self.detailDisclosureContainer.alpha = detailAlpha;
        CGFloat discY = CGRectGetMaxY(self.statsLabel.frame) + 6.0;
        self.detailDisclosureContainer.frame = CGRectMake(detailX, discY, detailW, discH);
        CGFloat innerY = 0.0;
        CGFloat verifyH = [self measureVerifyHeightForWidth:detailW];
        if (verifyH > 0.0) {
            self.verifyInfoLabel.frame = CGRectMake(0.0, innerY, detailW, verifyH);
            innerY += verifyH + 4.0;
        } else {
            self.verifyInfoLabel.frame = CGRectZero;
        }
        CGFloat signH = [self measureSignHeightForWidth:detailW];
        if (signH > 0.0) {
            self.signLabel.frame = CGRectMake(0.0, innerY, detailW, signH);
            innerY += signH + 6.0;
        } else {
            self.signLabel.frame = CGRectZero;
        }
        CGFloat uidW = self.uidChipButton.hidden ? 0.0 : MIN(detailW, ceil([self.uidChipButton sizeThatFits:CGSizeMake(detailW, 24.0)].width));
        if (uidW > 0.0) {
            self.uidChipButton.frame = CGRectMake(0.0, innerY, uidW, 24.0);
            self.uidChipButton.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
        } else {
            self.uidChipButton.frame = CGRectZero;
        }
        CGFloat mcnX = (uidW > 0.0) ? (uidW + 8.0) : 0.0;
        CGFloat mcnW = MAX(0.0, detailW - mcnX);
        self.mcnInfoLabel.frame = (!self.mcnInfoLabel.hidden && mcnW > 20.0)
            ? CGRectMake(mcnX, innerY, mcnW, 24.0)
            : CGRectZero;
    } else {
        self.detailDisclosureContainer.hidden = YES;
        self.detailDisclosureContainer.alpha = 0.0;
        self.detailDisclosureContainer.frame = CGRectZero;
    }
}

- (void)layoutTabBarContentsForWidth:(CGFloat)tabW splitCompact:(BOOL)splitCompact {
    CGFloat padX = splitCompact ? BNSpace12 : BNLayoutPanelInset;
    CGFloat tabH = CGRectGetHeight(self.tabBar.bounds);
    CGFloat btnW = 54.0;
    self.videosTabButton.frame = CGRectMake(padX, 0.0, btnW, MAX(0.0, tabH - 3.0));
    self.dynamicsTabButton.frame = CGRectMake(padX + btnW + BNSpace12, 0.0, btnW, MAX(0.0, tabH - 3.0));
    UIButton *activeBtn = (self.selectedTabIndex == 1) ? self.dynamicsTabButton : self.videosTabButton;
    CGFloat indW = 24.0;
    CGFloat indH = 2.5;
    self.tabIndicator.frame = CGRectMake(CGRectGetMidX(activeBtn.frame) - indW * 0.5, MAX(0.0, tabH - indH - 1.0), indW, indH);
    self.tabIndicator.layer.cornerRadius = indH * 0.5;
    CGFloat px = 1.0 / [UIScreen mainScreen].scale;
    self.tabHairline.frame = CGRectMake(0.0, MAX(0.0, tabH - px), tabW, px);
}

- (void)layoutStateView:(BNStateView *)stateView
                inWidth:(CGFloat)containerWidth
                    top:(CGFloat)top
                 height:(CGFloat)containerHeight {
    if (!stateView || stateView.hidden || containerWidth <= 0.0 || containerHeight <= 0.0) return;
    CGFloat stateW = MIN(420.0, MAX(180.0, containerWidth - BNLayoutPanelInset * 2.0));
    CGSize fit = [stateView systemLayoutSizeFittingSize:CGSizeMake(stateW, UILayoutFittingCompressedSize.height)
                          withHorizontalFittingPriority:UILayoutPriorityRequired
                            verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    CGFloat stateH = MAX(140.0, ceil(fit.height));
    CGFloat availH = MAX(stateH, containerHeight - top);
    CGFloat stateY = top + MAX(0.0, (availH - stateH) * 0.42);
    stateView.frame = CGRectMake(floor((containerWidth - stateW) * 0.5), floor(stateY), stateW, stateH);
}

- (void)layoutDynamicRootContents {
    if (!self.dynamicRootVC.isViewLoaded) return;
    CGRect rootBounds = self.dynamicRootVC.view.bounds;
    CGFloat dynColW = CGRectGetWidth(rootBounds);
    CGFloat dynColH = CGRectGetHeight(rootBounds);
    if (dynColW <= 0.0 || dynColH <= 0.0) return;

    self.dynamicTableView.frame = rootBounds;

    CGFloat W = CGRectGetWidth(self.view.bounds);
    BOOL fullWide = (!self.inlineMode || self.inlineExpandedFullscreen) && (W >= 760.0);
    CGFloat edge = fullWide ? BNLayoutEdgeWide : BNLayoutEdgeCompact;
    BOOL splitCompact = (self.inlineMode && !self.inlineExpandedFullscreen) || (W < 520.0);
    UIEdgeInsets safe = (self.inlineMode && !self.inlineExpandedFullscreen) ? UIEdgeInsetsZero : BNRuntimeSafeAreaInsets(self.view);
    CGFloat topSafe = safe.top;
    CGFloat expandedTopMargin = (self.inlineMode && !self.inlineExpandedFullscreen) ? 0.0 : MAX(BNSpace8, topSafe + BNSpace8);
    CGFloat topMarginDelta = expandedTopMargin - topSafe;
    CGFloat expandedHeaderH = [self computeExpandedHeaderHeightForViewWidth:W splitCompact:splitCompact edge:edge];
    CGFloat deltaH = MAX(0.0, expandedHeaderH - 48.0);

    CGFloat dynamicTravel = self.dynamicTableView.contentOffset.y + self.dynamicTableView.contentInset.top;
    if (self.dualColumnMode) {
        CGFloat headerY = topMarginDelta + deltaH - dynamicTravel;
        self.dynamicHeader.frame = CGRectMake(0.0, headerY, dynColW, 30.0);
        self.dynamicHeader.hidden = (CGRectGetMaxY(self.dynamicHeader.frame) <= 1.0);
    } else {
        self.dynamicHeader.hidden = YES;
        self.dynamicHeader.frame = CGRectZero;
    }

    CGFloat visibleTop = self.dualColumnMode
        ? MAX(0.0, CGRectGetMaxY(self.dynamicHeader.frame))
        : MAX(0.0, topMarginDelta + deltaH - dynamicTravel);
    [self layoutStateView:self.dynamicStateView inWidth:dynColW top:visibleTop height:dynColH];
}

- (CGFloat)computeExpandedHeaderHeightForViewWidth:(CGFloat)W splitCompact:(BOOL)splitCompact edge:(CGFloat)edge {
    CGFloat expandedCardEdge = (self.inlineMode && !self.inlineExpandedFullscreen) ? 0.0 : edge;
    CGFloat expandedCardW = MAX(200.0, W - expandedCardEdge * 2.0);
    CGFloat padX = splitCompact ? BNSpace12 : BNLayoutPanelInset;

    if (splitCompact) {
        CGFloat detailW = MAX(80.0, expandedCardW - padX * 2.0);
        CGFloat discH = [self measureDisclosureHeightForWidth:detailW];
        return 8.0 + 40.0 + 6.0 + 18.0 + (discH > 0.0 ? (6.0 + discH) : 0.0) + 12.0;
    }

    CGFloat backSide = 34.0;
    CGFloat avatarSide = 56.0;
    CGFloat textX = padX + backSide + BNSpace12 + avatarSide + BNSpace12;
    CGFloat detailW = MAX(100.0, expandedCardW - padX - textX);
    CGFloat discH = [self measureDisclosureHeightForWidth:detailW];
    CGFloat textColH = 54.0 + 18.0 + (discH > 0.0 ? (6.0 + discH) : 0.0) + 14.0;
    return MAX(86.0, textColH);
}

- (void)layoutSpaceFramesAndScrollProgress {
    if (!self.isViewLoaded || self.updatingScrollFrames || self.tabSwiping) return;
    CGFloat W = CGRectGetWidth(self.view.bounds);
    CGFloat H = CGRectGetHeight(self.view.bounds);
    if (W <= 0.0 || H <= 0.0) return;

    self.updatingScrollFrames = YES;

    BOOL fullWide = (!self.inlineMode || self.inlineExpandedFullscreen) && (W >= 760.0);
    CGFloat edge = fullWide ? BNLayoutEdgeWide : BNLayoutEdgeCompact;
    BOOL allowDual = (!self.inlineMode || self.inlineExpandedFullscreen);
    BOOL nextDual = allowDual && (W >= 760.0 && W >= H);
    BOOL splitCompact = (self.inlineMode && !self.inlineExpandedFullscreen) || (W < 520.0);
    UIEdgeInsets safe = (self.inlineMode && !self.inlineExpandedFullscreen) ? UIEdgeInsetsZero : BNRuntimeSafeAreaInsets(self.view);
    CGFloat topSafe = safe.top;

    BOOL modeChanged = !self.hasAppliedColumnMode || (nextDual != self.dualColumnMode);
    BOOL sizeChanged = fabs(W - self.lastLayoutWidth) >= 0.5 || fabs(H - self.lastLayoutHeight) >= 0.5;
    self.lastLayoutWidth = W;
    self.lastLayoutHeight = H;

    if (modeChanged) {
        self.hasAppliedColumnMode = YES;
        self.dualColumnMode = nextDual;
        if (!nextDual && self.rightPanelNav.viewControllers.count > 1) {
            [self.rightPanelNav popToRootViewControllerAnimated:NO];
        }
        if (nextDual && self.didInitialLoad && !self.deferDynamicsLoadDuringExpand && !self.dynamicLoadedOnce && !self.loadingDynamics && self.mid > 0) {
            [self loadFirstDynamicsPage];
        }
        [self updateVideoStateView];
        [self updateDynamicStateView];
        BNTrace(@"space layout dual=%d videos=%lu posts=%lu",
                nextDual ? 1 : 0, (unsigned long)self.items.count, (unsigned long)self.dynamicItems.count);
    }

    if (splitCompact != self.compactProfileLayout) {
        self.compactProfileLayout = splitCompact;
        BNTheme *theme = [BNTheme sharedTheme];
        [self.backButton setImage:[theme iconNamed:@"chevron-left" size:(splitCompact ? BNIconSizeMedium : BNIconSizeRegular) filled:NO]
                         forState:UIControlStateNormal];
        [self updateFollowButtonTheme];
    }

    BNSpaceDualColumnAdaptation adaptation = nextDual ? [self resolvedDualColumnAdaptation] : BNSpaceDualColumnAdaptationSplit;
    if (nextDual) {
        self.dualColumnAdaptation = adaptation;
    }

    CGFloat dividerW = 1.0 / [UIScreen mainScreen].scale;
    CGFloat videoColX = 0.0;
    CGFloat videoColW = W;
    CGFloat dynamicColX = 0.0;
    CGFloat dynamicColW = W;
    BOOL showVideoCol = YES;
    BOOL showDynamicCol = YES;
    BOOL showDivider = NO;

    if (nextDual) {
        self.tabBar.hidden = YES;
        if (adaptation == BNSpaceDualColumnAdaptationVideosOnly) {
            showVideoCol = YES;
            showDynamicCol = NO;
            showDivider = NO;
            videoColX = 0.0;
            videoColW = W;
            dynamicColW = 0.0;
        } else if (adaptation == BNSpaceDualColumnAdaptationDynamicsOnly) {
            showVideoCol = NO;
            showDynamicCol = YES;
            showDivider = NO;
            videoColW = 0.0;
            dynamicColW = MIN(620.0, MIN(580.0, MAX(320.0, W - edge * 2.0)));
            dynamicColX = floor((W - dynamicColW) * 0.5);
        } else {
            showVideoCol = YES;
            showDynamicCol = YES;
            showDivider = YES;
            videoColX = 0.0;
            videoColW = floor(W * 0.54);
            dynamicColX = videoColW + dividerW;
            dynamicColW = MAX(1.0, W - dynamicColX);
        }
    } else {
        self.tabBar.hidden = NO;
        showVideoCol = (self.selectedTabIndex == 0);
        showDynamicCol = (self.selectedTabIndex == 1);
        showDivider = NO;
    }

    self.videoColumnView.hidden = !showVideoCol;
    self.dynamicColumnView.hidden = !showDynamicCol;
    self.columnDivider.hidden = !showDivider;

    CGFloat tabBarH = nextDual ? 0.0 : 36.0;
    CGFloat expandedTopMargin = (self.inlineMode && !self.inlineExpandedFullscreen) ? 0.0 : MAX(BNSpace8, topSafe + BNSpace8);
    CGFloat collapsedTopMargin = topSafe;
    CGFloat topMarginDelta = MAX(0.0, expandedTopMargin - collapsedTopMargin);
    CGFloat collapsedHeaderH = 48.0;
    CGFloat expandedHeaderH = [self computeExpandedHeaderHeightForViewWidth:W splitCompact:splitCompact edge:edge];
    CGFloat deltaH = MAX(0.0, expandedHeaderH - collapsedHeaderH);
    CGFloat collapseTravel = MAX(48.0, topMarginDelta + deltaH);
    CGFloat collapsedStickyBottom = collapsedTopMargin + collapsedHeaderH + tabBarH;

    BOOL compactToolbar = (videoColW < 500.0);
    if (compactToolbar != self.compactToolbarLayout) {
        self.compactToolbarLayout = compactToolbar;
        [NSLayoutConstraint deactivateConstraints:compactToolbar ? self.toolbarRegularConstraints : self.toolbarCompactConstraints];
        [NSLayoutConstraint activateConstraints:compactToolbar ? self.toolbarCompactConstraints : self.toolbarRegularConstraints];
    }

    CGFloat videoHeaderH = nextDual ? 30.0 : 0.0;
    CGFloat toolbarTopGap = nextDual ? BNSpace4 : BNSpace8;
    CGFloat toolbarH = compactToolbar ? 76.0 : 40.0;
    CGFloat videoAreaAboveGrid = videoHeaderH + toolbarTopGap + toolbarH + BNSpace8;
    CGFloat dynamicHeaderH = nextDual ? 30.0 : 0.0;
    CGFloat dynamicAreaAboveList = nextDual ? (dynamicHeaderH + BNSpace4) : BNSpace8;

    CGFloat videoTopInset = topMarginDelta + deltaH + videoAreaAboveGrid;
    CGFloat videoBottomInset = (self.inlineMode && !self.inlineExpandedFullscreen) ? BNSpace24 : BNSpace32;
    CGFloat dynTopInset = topMarginDelta + deltaH + dynamicAreaAboveList;

    CGFloat videoInsetDelta = videoTopInset - self.appliedVideoTopInset;
    if (fabs(videoInsetDelta) > 0.25) {
        self.appliedVideoTopInset = videoTopInset;
        UIEdgeInsets ci = self.collectionView.contentInset;
        ci.top += videoInsetDelta;
        self.collectionView.contentInset = ci;
        if (self.hasInitializedVideoOffset) {
            CGPoint off = self.collectionView.contentOffset;
            off.y -= videoInsetDelta;
            self.collectionView.contentOffset = off;
        }
    }
    if (!self.hasInitializedVideoOffset) {
        self.hasInitializedVideoOffset = YES;
        self.collectionView.contentOffset = CGPointMake(0.0, -self.collectionView.contentInset.top);
    }

    CGFloat dynInsetDelta = dynTopInset - self.appliedDynamicTopInset;
    if (fabs(dynInsetDelta) > 0.25 || fabs(self.dynamicTableView.contentInset.bottom - BNSpace24) > 0.25) {
        self.appliedDynamicTopInset = dynTopInset;
        UIEdgeInsets di = self.dynamicTableView.contentInset;
        di.top += dynInsetDelta;
        di.bottom = BNSpace24;
        self.dynamicTableView.contentInset = di;
        if (self.hasInitializedDynamicOffset && fabs(dynInsetDelta) > 0.25) {
            CGPoint off = self.dynamicTableView.contentOffset;
            off.y -= dynInsetDelta;
            self.dynamicTableView.contentOffset = off;
        }
    }
    if (!self.hasInitializedDynamicOffset) {
        self.hasInitializedDynamicOffset = YES;
        self.dynamicTableView.contentOffset = CGPointMake(0.0, -self.dynamicTableView.contentInset.top);
    }

    CGFloat videoTravel = self.collectionView.contentOffset.y + self.collectionView.contentInset.top;
    CGFloat dynamicTravel = self.dynamicTableView.contentOffset.y + self.dynamicTableView.contentInset.top;
    CGFloat activeTravel = 0.0;
    if (!nextDual) {
        activeTravel = (self.selectedTabIndex == 0) ? videoTravel : dynamicTravel;
    } else if (adaptation == BNSpaceDualColumnAdaptationVideosOnly) {
        activeTravel = videoTravel;
    } else if (adaptation == BNSpaceDualColumnAdaptationDynamicsOnly) {
        activeTravel = dynamicTravel;
    } else {
        activeTravel = MAX(MAX(0.0, videoTravel), MAX(0.0, dynamicTravel));
    }

    CGFloat clampedTravel = MAX(0.0, activeTravel);
    CGFloat p = (collapseTravel > 0.0) ? MIN(1.0, clampedTravel / collapseTravel) : 0.0;
    self.headerCollapseProgress = p;

    if (nextDual && adaptation == BNSpaceDualColumnAdaptationSplit) {
        CGFloat headerSyncShift = (topMarginDelta + deltaH) * p;
        if (self.activeDualScrollView == self.dynamicTableView) {
            if (!self.collectionView.isDragging && !self.collectionView.isDecelerating &&
                videoTravel <= (topMarginDelta + deltaH + 1.0)) {
                CGFloat targetY = -self.collectionView.contentInset.top + headerSyncShift;
                if (fabs(self.collectionView.contentOffset.y - targetY) > 0.5) {
                    self.collectionView.contentOffset = CGPointMake(0.0, targetY);
                    videoTravel = headerSyncShift;
                }
            }
        } else {
            if (!self.dynamicTableView.isDragging && !self.dynamicTableView.isDecelerating &&
                dynamicTravel <= (topMarginDelta + deltaH + 1.0)) {
                CGFloat targetY = -self.dynamicTableView.contentInset.top + headerSyncShift;
                if (fabs(self.dynamicTableView.contentOffset.y - targetY) > 0.5) {
                    self.dynamicTableView.contentOffset = CGPointMake(0.0, targetY);
                    dynamicTravel = headerSyncShift;
                }
            }
        }
    }

    CGFloat expandedCardEdge = (self.inlineMode && !self.inlineExpandedFullscreen) ? 0.0 : edge;
    CGFloat currentTopMargin = expandedTopMargin + (collapsedTopMargin - expandedTopMargin) * p;
    CGFloat currentCardEdge = expandedCardEdge * (1.0 - p);
    CGFloat currentHeaderH = expandedHeaderH - deltaH * p;
    CGFloat cardW = MAX(200.0, W - currentCardEdge * 2.0);

    self.profileCard.frame = CGRectMake(currentCardEdge, currentTopMargin, cardW, currentHeaderH);
    BOOL useInlineSurface = (self.inlineMode && !self.inlineExpandedFullscreen);
    if (useInlineSurface) {
        CGFloat zeroRadius = 0.0;
        self.profileCard.layer.cornerRadius = zeroRadius;
        self.profileCard.layer.borderWidth = 0.0;
        self.profileCard.layer.borderColor = NULL;
    } else {
        CGFloat cardRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface] * (1.0 - p);
        self.profileCard.layer.cornerRadius = cardRadius;
        self.profileCard.layer.borderWidth = (p < 0.99) ? (1.0 / [UIScreen mainScreen].scale) : 0.0;
    }

    self.profileBottomHairline.frame = CGRectMake(0.0, MAX(0.0, currentHeaderH - dividerW), cardW, dividerW);
    self.profileBottomHairline.alpha = nextDual ? p : 0.0;

    self.headerBackdropView.frame = CGRectMake(0.0, 0.0, W, collapsedStickyBottom);
    BOOL hasBg = !self.inlineMode && [BNBackgroundManager sharedManager].hasActiveBackground;
    self.headerBackdropView.alpha = hasBg ? p : (useInlineSurface ? 0.0 : p);

    [self layoutProfileCardContentsWithProgress:p
                                   splitCompact:splitCompact
                                          cardW:cardW
                                 expandedHeight:expandedHeaderH];

    if (!nextDual) {
        self.tabBar.frame = CGRectMake(currentCardEdge, CGRectGetMaxY(self.profileCard.frame), cardW, tabBarH);
        [self layoutTabBarContentsForWidth:cardW splitCompact:splitCompact];
    }

    CGFloat colH = MAX(0.0, H - collapsedStickyBottom);
    self.videoColumnView.frame = CGRectMake(videoColX, collapsedStickyBottom, videoColW, colH);
    self.collectionView.frame = self.videoColumnView.bounds;

    CGFloat gridLeft = nextDual ? edge : (splitCompact ? BNSpace12 : edge);
    CGFloat gridRight = (nextDual && adaptation == BNSpaceDualColumnAdaptationSplit) ? BNLayoutGridGap : gridLeft;
    UIEdgeInsets desiredSectionInset = UIEdgeInsetsMake(0.0, gridLeft, videoBottomInset, gridRight);
    if (!UIEdgeInsetsEqualToEdgeInsets(self.layout.sectionInset, desiredSectionInset)) {
        self.layout.minColumns = 2;
        self.layout.gap = BNLayoutGridGap;
        self.layout.lineGap = BNLayoutGridLineGap;
        self.layout.sectionInset = desiredSectionInset;
        [self.layout invalidateLayout];
    }
    CGFloat colWidth = CGRectGetWidth(self.collectionView.bounds);
    if (colWidth > 0.5 && fabs(colWidth - self.lastCollectionWidth) > 0.5) {
        self.lastCollectionWidth = colWidth;
        [self.layout invalidateLayout];
    }

    [self.videoHeader setLeadingInset:gridLeft];
    CGFloat videoAreaTop = topMarginDelta + deltaH - videoTravel;
    self.videoHeader.frame = nextDual ? CGRectMake(0.0, videoAreaTop, videoColW, videoHeaderH) : CGRectZero;
    self.videoHeader.hidden = !nextDual || (CGRectGetMaxY(self.videoHeader.frame) <= 1.0);

    CGFloat toolbarLeading = gridLeft;
    CGFloat toolbarTrailing = gridRight;
    CGFloat toolbarW = MAX(120.0, videoColW - toolbarLeading - toolbarTrailing);
    CGFloat toolbarY = videoAreaTop + videoHeaderH + toolbarTopGap;
    self.toolbarView.frame = CGRectMake(toolbarLeading, toolbarY, toolbarW, toolbarH);
    [self.toolbarView layoutIfNeeded];
    BOOL toolbarVisible = showVideoCol && (CGRectGetMaxY(self.toolbarView.frame) > 1.0);
    self.toolbarView.hidden = !toolbarVisible;
    self.toolbarView.userInteractionEnabled = toolbarVisible;

    CGFloat stateTop = MAX(0.0, CGRectGetMaxY(self.toolbarView.frame));
    [self layoutStateView:self.videoStateView inWidth:videoColW top:stateTop height:colH];

    CGFloat stickyBottomNow = nextDual ? CGRectGetMaxY(self.profileCard.frame) : CGRectGetMaxY(self.tabBar.frame);
    CGFloat indicatorTop = MAX(0.0, stickyBottomNow - collapsedStickyBottom);
    self.collectionView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, 0.0, 0.0);
    self.dynamicTableView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, 0.0, 0.0);

    self.dynamicColumnView.frame = CGRectMake(dynamicColX, collapsedStickyBottom, dynamicColW, colH);
    self.columnDivider.frame = CGRectMake(videoColW,
                                          CGRectGetMaxY(self.profileCard.frame) + BNSpace4,
                                          dividerW,
                                          MAX(0.0, H - CGRectGetMaxY(self.profileCard.frame) - BNSpace16));

    CGFloat dynHeaderInset = (nextDual && adaptation == BNSpaceDualColumnAdaptationSplit) ? BNLayoutGridGap : BNLayoutEdgeCompact;
    [self.dynamicHeader setLeadingInset:dynHeaderInset];
    [self layoutDynamicRootContents];

    CGFloat dynWidth = CGRectGetWidth(self.dynamicTableView.bounds);
    if (dynWidth > 0.0 && ABS(dynWidth - self.lastDynamicWidth) > 0.5) {
        self.lastDynamicWidth = dynWidth;
        [self.dynamicHeightCache removeAllObjects];
        if (self.dynamicItems.count > 0 && showDynamicCol) {
            [self.dynamicTableView reloadData];
        }
    }
    BNUpdateTableFooter(self.dynamicTableView, self.dynamicFooter, self.dynamicFooter && !self.dynamicFooter.hidden);

    if (modeChanged || sizeChanged) {
        [self updateTabBarAppearance];
    }

    self.updatingScrollFrames = NO;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutSpaceFramesAndScrollProgress];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    __weak typeof(self) weakSelf = self;
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self layoutSpaceFramesAndScrollProgress];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self layoutSpaceFramesAndScrollProgress];
    }];
}

#pragma mark - BNPanelContentController

- (nullable NSString *)panelUniqueKey {
    return [NSString stringWithFormat:@"user:%lld", self.mid];
}

- (void)panelWillAppearAnimated:(BOOL)animated {
    (void)animated;
    [self layoutSpaceFramesAndScrollProgress];
}

- (void)panelDidAppear {
    [self layoutSpaceFramesAndScrollProgress];
}

- (void)panelDismissActiveInputs {
    [self dismissActiveInput];
}

- (BOOL)panelShouldBeginInteractivePopAtPoint:(CGPoint)pointInView {
    if (!self.dualColumnMode && self.selectedTabIndex == 1 && self.rightPanelNav.viewControllers.count <= 1) {
        return NO;
    }
    CGPoint pointInWindow = [self.view convertPoint:pointInView toView:nil];
    return ![self hasHorizontalSwipeBlockerAtPointInWindow:pointInWindow];
}

#pragma mark - Theme

- (void)themeChanged:(NSNotification *)note {
    (void)note;
    [self applyTheme];
}

- (void)accountChanged:(NSNotification *)note {
    (void)note;
    if (self.mid > 0) {
        [self loadProfile];
    }
}

- (void)syncRightPanelBackgroundColor {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL hasBg = !self.inlineMode && [BNBackgroundManager sharedManager].hasActiveBackground;
    BOOL useInlineSurface = (self.inlineMode && !self.inlineExpandedFullscreen);
    UIColor *bg = (useInlineSurface && self.inlineBackgroundColorProvider)
        ? (self.inlineBackgroundColorProvider() ?: [theme color:BNColorRoleSurface])
        : [theme color:BNColorRoleBackground];
    if (hasBg && self.rightPanelNav.viewControllers.count <= 1) {
        self.rightPanelNav.panelBackgroundColor = UIColor.clearColor;
        self.dynamicRootVC.view.backgroundColor = UIColor.clearColor;
    } else {
        self.rightPanelNav.panelBackgroundColor = bg;
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL useInlineSurface = (self.inlineMode && !self.inlineExpandedFullscreen);
    UIColor *bg = (useInlineSurface && self.inlineBackgroundColorProvider)
        ? (self.inlineBackgroundColorProvider() ?: [theme color:BNColorRoleSurface])
        : [theme color:BNColorRoleBackground];
    self.view.backgroundColor = bg;
    [self.backdropView refreshAppearance];
    self.columnDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    [self.videoHeader applyTheme];
    [self.dynamicHeader applyTheme];

    BOOL hasBg = !self.inlineMode && [BNBackgroundManager sharedManager].hasActiveBackground;
    BOOL solidOpaque = !hasBg;
    UIColor *scrollBg = solidOpaque ? bg : UIColor.clearColor;
    self.collectionView.opaque = solidOpaque;
    self.collectionView.backgroundColor = scrollBg;
    self.dynamicTableView.opaque = solidOpaque;
    self.dynamicTableView.backgroundColor = scrollBg;
    UIScrollViewIndicatorStyle indStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    self.collectionView.indicatorStyle = indStyle;
    self.dynamicTableView.indicatorStyle = indStyle;
    self.refreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    self.dynamicRefreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    [self.dynamicHeightCache removeAllObjects];

    [self syncRightPanelBackgroundColor];
    [self.rightPanelNav applyTheme];

    self.headerBackdropView.backgroundColor = bg;
    if (useInlineSurface) {
        self.profileCard.backgroundColor = bg;
        self.profileCard.layer.borderColor = NULL;
        self.profileCard.layer.borderWidth = 0.0;
    } else {
        self.profileCard.backgroundColor = [theme color:BNColorRoleSurface];
        self.profileCard.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
    }
    self.profileBottomHairline.backgroundColor = [theme color:BNColorRoleSeparator];

    self.tabBar.backgroundColor = bg;
    self.tabIndicator.backgroundColor = [theme color:BNColorRoleAccent];
    self.tabHairline.backgroundColor = [theme color:BNColorRoleSeparator];
    [self updateTabBarAppearance];

    self.backButton.backgroundColor = [theme color:BNColorRoleControlFill];
    self.backButton.tintColor = [theme color:BNColorRoleTextPrimary];
    [self.backButton setImage:[theme iconNamed:@"chevron-left" size:(self.compactProfileLayout ? BNIconSizeMedium : BNIconSizeRegular) filled:NO]
                     forState:UIControlStateNormal];

    [self updateDetailToggleAppearance];
    [self updateInlineExpandButtonAppearance];

    BNStyleAvatarRing(self.avatarView);
    self.avatarView.backgroundColor = [theme color:BNColorRoleControlFill];
    self.avatarInitialLabel.font = [theme font:BNTextRoleSectionTitle];
    self.avatarInitialLabel.textColor = [theme color:BNColorRoleTextSecondary];

    self.nameLabel.font = [theme font:BNTextRoleSectionTitle];
    self.nameLabel.textColor = self.profile.vipStatus > 0
        ? [theme color:BNColorRoleAccentText]
        : [theme color:BNColorRoleTextPrimary];
    if (self.profile && self.profile.level > 0) {
        self.levelBadgeView.image = [theme commentLevelBadgeImageForLevel:self.profile.level isSenior:NO];
    }
    self.signLabel.font = [theme font:BNTextRoleMeta];
    self.signLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.statsLabel.font = [theme monospacedFont:BNTextRoleMeta];
    self.statsLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.verifyInfoLabel.font = [theme font:BNTextRoleMicro];
    self.verifyInfoLabel.textColor = [theme color:BNColorRoleAccentText];
    self.uidChipButton.titleLabel.font = [theme monospacedFont:BNTextRoleMicro];
    [self.uidChipButton setTitleColor:[theme color:BNColorRoleTextSecondary] forState:UIControlStateNormal];
    self.uidChipButton.backgroundColor = [theme color:BNColorRoleControlFill];
    self.uidChipButton.layer.cornerRadius = [theme radius:BNRadiusControl];
    self.mcnInfoLabel.font = [theme font:BNTextRoleMicro];
    self.mcnInfoLabel.textColor = [theme color:BNColorRoleTextTertiary];

    self.searchField.backgroundColor = [theme color:BNColorRoleSurface];
    self.searchField.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    self.searchField.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
    self.searchField.font = [theme font:BNTextRoleMeta];
    self.searchField.textColor = [theme color:BNColorRoleTextPrimary];
    self.searchField.tintColor = [theme color:BNColorRoleAccent];
    self.searchField.keyboardAppearance = [theme keyboardAppearance];
    if (self.searchField.isFirstResponder) [self.searchField reloadInputViews];
    self.searchField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"搜索投稿"
                                                                           attributes:@{
        NSForegroundColorAttributeName: [theme color:BNColorRoleTextTertiary],
        NSFontAttributeName: [theme font:BNTextRoleMeta],
    }];
    UIImageView *icon = [self.searchField.leftView viewWithTag:901];
    icon.image = [theme iconNamed:@"search" size:16 filled:NO];
    icon.tintColor = [theme color:BNColorRoleTextTertiary];
    self.searchField.layer.cornerRadius = [theme radius:BNRadiusControl];

    [self.sortBar applyTheme];
    [self.videoStateView applyTheme];
    [self.dynamicStateView applyTheme];
    [self.visibleFooter applyTheme];
    [self.dynamicFooter applyTheme];
    UIColor *cellSurface = (!self.inlineMode && [BNBackgroundManager sharedManager].hasActiveBackground) ? nil : bg;
    for (UIView *sub in self.collectionView.subviews) {
        if (sub.hidden) continue;
        if ([sub isKindOfClass:[BNVideoCardCell class]]) {
            BNVideoCardCell *card = (BNVideoCardCell *)sub;
            card.surfaceBackgroundColor = cellSurface;
            [card applyTheme];
        }
    }
    for (UITableViewCell *cell in self.dynamicTableView.visibleCells) {
        if ([cell respondsToSelector:@selector(applyTheme)]) [(id)cell applyTheme];
    }
    [self updateFollowButtonTheme];
    [self setNeedsStatusBarAppearanceUpdate];
}

- (void)updateInlineExpandButtonAppearance {
    if (!self.inlineExpandButton) return;
    BNTheme *theme = [BNTheme sharedTheme];
    NSString *iconName = self.inlineExpandedFullscreen ? @"exit-fullscreen" : @"fullscreen";
    [self.inlineExpandButton setImage:[theme iconNamed:iconName size:BNIconSizeMedium filled:NO] forState:UIControlStateNormal];
    self.inlineExpandButton.tintColor = [theme color:BNColorRoleTextPrimary];
    self.inlineExpandButton.backgroundColor = [theme color:BNColorRoleControlFill];
    self.inlineExpandButton.accessibilityLabel = self.inlineExpandedFullscreen ? @"收起至分栏" : @"展开主页全屏";
    self.inlineExpandButton.hidden = !self.inlineMode;
}

#pragma mark - Single-column Tab Switcher

- (void)updateTabBarAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL videosActive = (self.selectedTabIndex == 0);
    self.videosTabButton.titleLabel.font = videosActive ? [theme font:BNTextRoleSectionTitle] : [theme font:BNTextRoleBody];
    self.dynamicsTabButton.titleLabel.font = !videosActive ? [theme font:BNTextRoleSectionTitle] : [theme font:BNTextRoleBody];
    [self.videosTabButton setTitleColor:videosActive ? [theme color:BNColorRoleTextPrimary] : [theme color:BNColorRoleTextTertiary] forState:UIControlStateNormal];
    [self.dynamicsTabButton setTitleColor:!videosActive ? [theme color:BNColorRoleTextPrimary] : [theme color:BNColorRoleTextTertiary] forState:UIControlStateNormal];
}

- (void)tabButtonTapped:(UIButton *)sender {
    [self switchTabToIndex:sender.tag animated:![BNTheme sharedTheme].reduceMotion];
}

- (void)switchTabToIndex:(NSInteger)index animated:(BOOL)animated {
    self.tabSwiping = NO;
    NSInteger clamped = (index == 1) ? 1 : 0;
    BOOL changed = (self.selectedTabIndex != clamped);
    self.selectedTabIndex = clamped;
    BOOL videosTab = (clamped == 0);
    if (!videosTab && self.searchField.isFirstResponder) {
        [self.searchField resignFirstResponder];
    }
    if (!self.dualColumnMode) {
        self.videoColumnView.hidden = !videosTab;
        self.dynamicColumnView.hidden = videosTab;
    }

    [self updateTabBarAppearance];
    if (animated && changed && self.view.window != nil) {
        [UIView animateWithDuration:BNMotionFade
                              delay:0.0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            [self layoutSpaceFramesAndScrollProgress];
        } completion:nil];
    } else {
        [self layoutSpaceFramesAndScrollProgress];
    }

    if (!videosTab && !self.dynamicLoadedOnce && !self.loadingDynamics && self.mid > 0) {
        [self loadFirstDynamicsPage];
    } else {
        [self updateVideoStateView];
        [self updateDynamicStateView];
    }
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer != self.tabSwipePanGesture) return YES;
    if (self.dualColumnMode || self.inlineExpandedFullscreen || self.rightPanelNav.viewControllers.count > 1 || self.presentedViewController != nil) {
        return NO;
    }
    for (UIViewController *child in self.childViewControllers) {
        if ([child isKindOfClass:[BNImageViewerViewController class]]) {
            return NO;
        }
    }
    CGPoint loc = [self.tabSwipePanGesture locationInView:self.view];
    if (loc.y < CGRectGetMaxY(self.profileCard.frame)) {
        return NO;
    }
    CGPoint vel = [self.tabSwipePanGesture velocityInView:self.view];
    CGPoint trans = [self.tabSwipePanGesture translationInView:self.view];
    if (fabs(vel.x) < 12.0 || fabs(vel.x) <= fabs(vel.y) * 1.15) {
        return NO;
    }
    if (fabs(trans.y) >= 2.0 && fabs(trans.x) <= fabs(trans.y) * 1.1) {
        return NO;
    }
    if (self.selectedTabIndex == 0 && (vel.x >= 0.0 || trans.x > 0.0)) {
        return NO;
    }
    if (self.selectedTabIndex == 1 && (vel.x <= 0.0 || trans.x < 0.0)) {
        return NO;
    }
    CGPoint pointInWindow = [self.view convertPoint:loc toView:nil];
    return ![self hasHorizontalSwipeBlockerAtPointInWindow:pointInWindow];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (gestureRecognizer != self.tabSwipePanGesture) return NO;
    if (self.dualColumnMode || self.inlineExpandedFullscreen || self.rightPanelNav.viewControllers.count > 1 || self.presentedViewController != nil) {
        return NO;
    }
    if (otherGestureRecognizer == self.collectionView.panGestureRecognizer ||
        otherGestureRecognizer == self.dynamicTableView.panGestureRecognizer) {
        return YES;
    }
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)otherGestureRecognizer;
    if (gestureRecognizer == self.tabSwipePanGesture) {
        return NO;
    }
    return NO;
}

- (void)handleTabSwipePan:(UIPanGestureRecognizer *)pan {
    if (self.dualColumnMode || self.inlineExpandedFullscreen) return;
    CGFloat W = MAX(1.0, CGRectGetWidth(self.view.bounds));
    CGFloat colY = CGRectGetMinY(self.videoColumnView.frame);
    CGFloat colH = CGRectGetHeight(self.videoColumnView.frame);
    if (colH <= 1.0) {
        colY = CGRectGetMinY(self.dynamicColumnView.frame);
        colH = CGRectGetHeight(self.dynamicColumnView.frame);
    }
    CGFloat minTabX = CGRectGetMidX(self.videosTabButton.frame);
    CGFloat maxTabX = CGRectGetMidX(self.dynamicsTabButton.frame);

    if (pan.state == UIGestureRecognizerStateBegan) {
        self.tabSwiping = YES;
        self.tabSwipeOriginIndex = self.selectedTabIndex;
        if (self.collectionView.isDragging || self.collectionView.isDecelerating) {
            [self.collectionView setContentOffset:self.collectionView.contentOffset animated:NO];
        }
        if (self.dynamicTableView.isDragging || self.dynamicTableView.isDecelerating) {
            [self.dynamicTableView setContentOffset:self.dynamicTableView.contentOffset animated:NO];
        }
        self.videoColumnView.hidden = NO;
        self.dynamicColumnView.hidden = NO;
        if (self.tabSwipeOriginIndex == 0) {
            self.videoColumnView.frame = CGRectMake(0.0, colY, W, colH);
            self.dynamicColumnView.frame = CGRectMake(W, colY, W, colH);
            if (!self.dynamicLoadedOnce && !self.loadingDynamics && self.mid > 0) {
                [self loadFirstDynamicsPage];
            }
        } else {
            self.videoColumnView.frame = CGRectMake(-W, colY, W, colH);
            self.dynamicColumnView.frame = CGRectMake(0.0, colY, W, colH);
        }
        [self.dynamicColumnView layoutIfNeeded];
        [self layoutDynamicRootContents];
        return;
    }

    if (pan.state == UIGestureRecognizerStateChanged) {
        if (!self.tabSwiping) return;
        CGFloat tx = [pan translationInView:self.view].x;
        CGFloat progress = (self.tabSwipeOriginIndex == 0)
            ? MIN(1.0, MAX(0.0, -tx / W))
            : MIN(1.0, MAX(0.0, tx / W));
        CGFloat videoX = (self.tabSwipeOriginIndex == 0)
            ? (-progress * W)
            : (-(1.0 - progress) * W);
        CGFloat dynX = (self.tabSwipeOriginIndex == 0)
            ? ((1.0 - progress) * W)
            : (progress * W);
        CGFloat indMidX = (self.tabSwipeOriginIndex == 0)
            ? (minTabX + (maxTabX - minTabX) * progress)
            : (maxTabX - (maxTabX - minTabX) * progress);

        self.videoColumnView.frame = CGRectMake(videoX, colY, W, colH);
        self.dynamicColumnView.frame = CGRectMake(dynX, colY, W, colH);
        CGPoint indCenter = self.tabIndicator.center;
        indCenter.x = indMidX;
        self.tabIndicator.center = indCenter;
        return;
    }

    if (!self.tabSwiping) return;
    CGFloat tx = [pan translationInView:self.view].x;
    CGFloat vx = [pan velocityInView:self.view].x;
    CGFloat progress = (self.tabSwipeOriginIndex == 0)
        ? MIN(1.0, MAX(0.0, -tx / W))
        : MIN(1.0, MAX(0.0, tx / W));
    BOOL quickFling = (self.tabSwipeOriginIndex == 0)
        ? (vx <= -320.0 && progress >= 0.04)
        : (vx >= 320.0 && progress >= 0.04);
    BOOL notReversed = (self.tabSwipeOriginIndex == 0) ? (vx <= 140.0) : (vx >= -140.0);
    BOOL commit = (pan.state == UIGestureRecognizerStateEnded) && ((progress >= 0.24) || quickFling) && notReversed;
    NSInteger targetIdx = commit ? (1 - self.tabSwipeOriginIndex) : self.tabSwipeOriginIndex;

    self.selectedTabIndex = targetIdx;
    if (targetIdx == 1 && self.searchField.isFirstResponder) {
        [self.searchField resignFirstResponder];
    }
    [self updateTabBarAppearance];

    CGFloat finalVideoX = (targetIdx == 0) ? 0.0 : -W;
    CGFloat finalDynX = (targetIdx == 1) ? 0.0 : W;
    CGFloat finalIndMidX = (targetIdx == 1) ? maxTabX : minTabX;
    NSTimeInterval dur = [BNTheme sharedTheme].reduceMotion ? 0.01 : BNMotionPanel;
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:dur
                          delay:0.0
         usingSpringWithDamping:0.92
          initialSpringVelocity:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.videoColumnView.frame = CGRectMake(finalVideoX, colY, W, colH);
        self.dynamicColumnView.frame = CGRectMake(finalDynX, colY, W, colH);
        CGPoint indCenter = self.tabIndicator.center;
        indCenter.x = finalIndMidX;
        self.tabIndicator.center = indCenter;
    } completion:^(BOOL finished) {
        (void)finished;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.tabSwiping = NO;
        self.videoColumnView.hidden = (self.selectedTabIndex != 0);
        self.dynamicColumnView.hidden = (self.selectedTabIndex != 1);
        [self layoutSpaceFramesAndScrollProgress];
        if (self.selectedTabIndex == 1 && !self.dynamicLoadedOnce && !self.loadingDynamics && self.mid > 0) {
            [self loadFirstDynamicsPage];
        } else {
            [self updateVideoStateView];
            [self updateDynamicStateView];
        }
    }];
}

#pragma mark - Profile UI

- (void)updateFollowButtonTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BNAccountSession *account = [BNAccountSession sharedSession];
    if (account.loggedIn && account.mid == self.mid) {
        self.followButton.hidden = YES;
        return;
    }
    self.followButton.hidden = NO;
    self.followButton.titleLabel.font = self.compactProfileLayout ? [theme font:BNTextRoleCommentName] : [theme font:BNTextRoleButton];
    BOOL followed = self.profile.followed;
    if (followed) {
        [self.followButton setTitle:@"已关注" forState:UIControlStateNormal];
        [self.followButton setTitleColor:[theme color:BNColorRoleTextSecondary] forState:UIControlStateNormal];
        self.followButton.backgroundColor = [theme color:BNColorRoleControlFill];
        self.followButton.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
        self.followButton.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
    } else {
        [self.followButton setTitle:@"+ 关注" forState:UIControlStateNormal];
        [self.followButton setTitleColor:[theme color:BNColorRoleOnAccent] forState:UIControlStateNormal];
        self.followButton.backgroundColor = [theme color:BNColorRoleAccent];
        self.followButton.layer.borderWidth = 0;
        self.followButton.layer.borderColor = nil;
    }
    self.followButton.alpha = self.followPending ? 0.65 : 1.0;
    self.followButton.enabled = !self.followPending;
}

- (void)updateProfileUI {
    BNTheme *theme = [BNTheme sharedTheme];
    NSString *displayName = self.profile.name.length ? self.profile.name : (self.initialName.length ? self.initialName : @"UP 主空间");
    self.title = displayName;
    self.nameLabel.text = displayName;
    self.avatarInitialLabel.text = displayName.length ? [displayName substringToIndex:1] : @"U";

    if (self.profile && self.profile.level > 0) {
        UIImage *levelImage = [theme commentLevelBadgeImageForLevel:self.profile.level isSenior:NO];
        self.levelBadgeView.image = levelImage;
        self.levelBadgeView.hidden = NO;
    } else {
        self.levelBadgeView.image = nil;
        self.levelBadgeView.hidden = YES;
    }

    if (self.profile) {
        self.signLabel.text = self.profile.sign.length ? self.profile.sign : @"这个人很懒，什么都没有写";
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        [parts addObject:[NSString stringWithFormat:@"%@ 粉丝", BNFormatCount(self.profile.followers)]];
        if (self.profile.videos > 0) {
            [parts addObject:[NSString stringWithFormat:@"%lld 稿件", self.profile.videos]];
        }
        if (self.profile.likes > 0) {
            [parts addObject:[NSString stringWithFormat:@"%@ 获赞", BNFormatCount(self.profile.likes)]];
        }
        self.statsLabel.text = [parts componentsJoinedByString:@" · "];
        self.verifyInfoLabel.text = self.profile.verify.length ? [NSString stringWithFormat:@"认证：%@", self.profile.verify] : @"";
        self.verifyInfoLabel.hidden = (self.verifyInfoLabel.text.length == 0);
        self.mcnInfoLabel.text = self.profile.mcnName.length ? [NSString stringWithFormat:@"MCN：%@", self.profile.mcnName] : @"";
        self.mcnInfoLabel.hidden = (self.mcnInfoLabel.text.length == 0);
    } else {
        self.signLabel.text = self.loadingProfile ? @"正在加载 UP 主信息…" : @"";
        self.statsLabel.text = @"";
        self.verifyInfoLabel.text = @"";
        self.verifyInfoLabel.hidden = YES;
        self.mcnInfoLabel.text = @"";
        self.mcnInfoLabel.hidden = YES;
    }
    [self.uidChipButton setTitle:[NSString stringWithFormat:@"UID: %lld", self.mid] forState:UIControlStateNormal];
    self.uidChipButton.hidden = (self.mid <= 0);
    [self updateDetailToggleAppearance];

    NSString *avatarURL = self.profile.avatar.length ? self.profile.avatar : self.initialAvatar;
    if (avatarURL.length) {
        if (self.avatarLoadToken) {
            [[BNImageLoader sharedLoader] cancelImageLoad:self.avatarLoadToken];
            self.avatarLoadToken = nil;
        }
        NSInteger generation = self.profileGeneration;
        __weak typeof(self) weakSelf = self;
        self.avatarLoadToken = [[BNImageLoader sharedLoader] loadAvatarAtURL:avatarURL targetWidth:128 completion:^(UIImage *image) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || generation != self.profileGeneration) return;
            self.avatarLoadToken = nil;
            if (image) {
                self.avatarView.image = image;
                self.avatarInitialLabel.hidden = YES;
            }
        }];
    } else {
        self.avatarView.image = nil;
        self.avatarInitialLabel.hidden = NO;
    }
    [self updateFollowButtonTheme];
    [self layoutSpaceFramesAndScrollProgress];
}

#pragma mark - Loading

- (NSString *)currentOrderString {
    switch (self.sortIndex) {
        case 1: return @"click";
        case 2: return @"stow";
        default: return @"pubdate";
    }
}

- (void)loadProfile {
    if (self.mid <= 0) return;
    self.profileGeneration += 1;
    NSInteger generation = self.profileGeneration;
    self.loadingProfile = YES;
    [self updateProfileUI];

    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchUserSpaceProfileForMid:self.mid completion:^(BNUserProfile *profile, NSError *error) {
        (void)error;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.profileGeneration) return;
        self.loadingProfile = NO;
        if (profile) {
            if (!profile.mcnName.length && self.profile.mcnName.length) {
                profile.mcnName = self.profile.mcnName;
            }
            self.profile = profile;
        }
        [self updateProfileUI];
    }];
    [self loadAccInfoIfNeededForGeneration:generation];
}

- (void)loadAccInfoIfNeededForGeneration:(NSInteger)generation {
    if (self.mid <= 0 || self.loadingAccInfo) return;
    self.loadingAccInfo = YES;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchUserSpaceAccInfoForMid:self.mid completion:^(BNUserProfile *acc, NSError *error) {
        (void)error;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.profileGeneration) return;
        self.loadingAccInfo = NO;
        self.loadedAccInfoOnce = YES;
        if (acc) {
            if (!self.profile) {
                self.profile = acc;
            } else {
                if (acc.mcnName.length) self.profile.mcnName = acc.mcnName;
                if (acc.verify.length) self.profile.verify = acc.verify;
                if (acc.sign.length) self.profile.sign = acc.sign;
                if (acc.vipStatus > 0) self.profile.vipStatus = acc.vipStatus;
            }
            [self updateProfileUI];
        }
    }];
}

- (void)flushDeferredDynamicsLoadIfNeeded {
    self.deferDynamicsLoadDuringExpand = NO;
    if (self.dualColumnMode && !self.dynamicLoadedOnce && !self.loadingDynamics && self.mid > 0) {
        [self loadFirstDynamicsPage];
    }
}

- (void)pulledVideosRefresh {
    if (self.mid <= 0) {
        [self.refreshControl endRefreshing];
        return;
    }
    [self loadProfile];
    [self loadFirstVideosPage];
}

- (void)pulledDynamicsRefresh {
    if (self.mid <= 0) {
        [self.dynamicRefreshControl endRefreshing];
        return;
    }
    [self loadProfile];
    [self loadFirstDynamicsPage];
}

- (void)cancelPrefetchTokens {
    for (id token in self.prefetchTokens.allValues) {
        [[BNImageLoader sharedLoader] cancelImageLoad:token];
    }
    [self.prefetchTokens removeAllObjects];
}

- (void)cancelDynamicPrefetchTokens {
    for (id token in self.dynamicPrefetchTokens.allValues) {
        [[BNImageLoader sharedLoader] cancelImageLoad:token];
    }
    [self.dynamicPrefetchTokens removeAllObjects];
}

- (void)loadFirstVideosPage {
    if (self.mid <= 0) return;
    [self cancelPrefetchTokens];
    self.videosGeneration += 1;
    NSInteger generation = self.videosGeneration;
    self.loadingVideos = YES;
    self.loadingMore = NO;
    self.footerRetry = NO;
    self.videosErrorMessage = nil;
    self.hasMore = YES;
    self.page = 1;
    if (self.keyword.length == 0 && self.sortIndex == 0) {
        self.videosSettled = NO;
    }
    self.videoStateView.hidden = YES;
    self.items = @[];
    self.showSkeleton = YES;
    [self.collectionView reloadData];
    [self updateFooter];

    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchUserSpaceVideosForMid:self.mid
                                                       page:1
                                                      order:[self currentOrderString]
                                                    keyword:self.keyword
                                                 completion:^(BNApiPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.videosGeneration) return;
        self.loadingVideos = NO;
        self.showSkeleton = NO;
        [self.refreshControl endRefreshing];

        if (error || !page) {
            self.items = @[];
            self.hasMore = NO;
            self.videosErrorMessage = error.localizedDescription ?: @"投稿列表没能加载出来，请稍后重试。";
            [self.collectionView reloadData];
            [self updateFooter];
            [self updateVideoStateView];
            return;
        }

        self.videosErrorMessage = nil;
        self.items = page.videos ?: @[];
        self.hasMore = page.hasMore && self.items.count > 0;
        self.page = 2;
        if (self.keyword.length == 0 && self.sortIndex == 0) {
            self.videosSettled = YES;
        }
        if (page.total > 0 && self.profile && self.profile.videos <= 0) {
            self.profile.videos = page.total;
            [self updateProfileUI];
        }
        [self.collectionView reloadData];
        [self updateFooter];
        [self updateVideoStateView];
        [self evaluateDualColumnAdaptationAnimated:YES];
        BNTrace(@"space videos loaded mid=%lld n=%lu dual=%d",
                self.mid, (unsigned long)self.items.count, self.dualColumnMode ? 1 : 0);
    }];
}

- (void)loadMoreVideos {
    if (self.loadingVideos || self.loadingMore || !self.hasMore || self.showSkeleton || self.items.count == 0) return;
    self.loadingMore = YES;
    self.footerRetry = NO;
    NSInteger generation = self.videosGeneration;
    NSInteger targetPage = self.page;
    [self updateFooter];

    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchUserSpaceVideosForMid:self.mid
                                                       page:targetPage
                                                      order:[self currentOrderString]
                                                    keyword:self.keyword
                                                 completion:^(BNApiPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.videosGeneration) return;
        self.loadingMore = NO;
        if (error || !page) {
            self.footerRetry = YES;
            [self updateFooter];
            BNShowToastInView(self.view, error.localizedDescription ?: @"加载更多投稿失败", YES);
            return;
        }

        NSUInteger oldCount = self.items.count;
        NSMutableArray<BNVideo *> *merged = [self.items mutableCopy];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (BNVideo *video in self.items) {
            if (video.bvid.length) [seen addObject:video.bvid];
        }
        NSInteger added = 0;
        for (BNVideo *video in page.videos) {
            if (video.bvid.length && ![seen containsObject:video.bvid]) {
                [seen addObject:video.bvid];
                [merged addObject:video];
                added += 1;
            }
        }
        self.items = merged;
        self.hasMore = page.hasMore && added > 0;
        self.page = targetPage + 1;
        if (added > 0 && oldCount > 0 && !self.showSkeleton &&
            self.collectionView.window != nil &&
            [self.collectionView numberOfItemsInSection:0] == (NSInteger)oldCount) {
            NSMutableArray<NSIndexPath *> *paths = [NSMutableArray arrayWithCapacity:(NSUInteger)added];
            for (NSUInteger i = oldCount; i < merged.count; i++) {
                [paths addObject:[NSIndexPath indexPathForItem:(NSInteger)i inSection:0]];
            }
            [UIView performWithoutAnimation:^{
                @try {
                    [self.collectionView insertItemsAtIndexPaths:paths];
                } @catch (NSException *exception) {
                    (void)exception;
                    [self.collectionView reloadData];
                }
            }];
        } else if (added > 0) {
            [self.collectionView reloadData];
        }
        [self updateFooter];
    }];
}

- (NSArray<BNDynamicItem *> *)filterNonVideoDynamics:(NSArray<BNDynamicItem *> *)rawItems {
    NSMutableArray<BNDynamicItem *> *posts = [NSMutableArray array];
    for (BNDynamicItem *item in rawItems) {
        if (item.kind == BNDynamicKindVideo && item.video) {
            continue;
        }
        [posts addObject:item];
    }
    return posts.copy;
}

- (void)loadFirstDynamicsPage {
    if (self.mid <= 0) return;
    [self closeAllInlineDetails];
    [self cancelDynamicPrefetchTokens];
    self.dynamicGeneration += 1;
    NSInteger generation = self.dynamicGeneration;
    self.loadingDynamics = YES;
    self.loadingMoreDynamics = NO;
    self.dynamicFooterRetry = NO;
    self.dynamicErrorMessage = nil;
    self.dynamicHasMore = YES;
    self.dynamicAutoBackfillRemaining = 3;
    self.dynamicOffset = @"";
    self.dynamicItems = @[];
    [self.dynamicHeightCache removeAllObjects];
    [self.dynamicTableView reloadData];
    [self updateDynamicFooter];
    [self updateDynamicStateView];

    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchUserSpaceDynamicsForMid:self.mid offset:nil completion:^(BNDynamicPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.dynamicGeneration) return;
        self.loadingDynamics = NO;
        [self.dynamicRefreshControl endRefreshing];

        if (error || !page) {
            self.dynamicItems = @[];
            self.dynamicHasMore = NO;
            self.dynamicErrorMessage = error.localizedDescription ?: @"动态列表没能加载出来，请稍后重试。";
            [self.dynamicTableView reloadData];
            [self updateDynamicFooter];
            [self updateDynamicStateView];
            BNTrace(@"space_dynamic error mid=%lld msg=%@", self.mid, self.dynamicErrorMessage);
            return;
        }

        self.dynamicLoadedOnce = YES;
        self.dynamicErrorMessage = nil;
        self.dynamicItems = [self filterNonVideoDynamics:page.items ?: @[]];
        self.dynamicOffset = page.offset ?: @"";
        self.dynamicHasMore = page.hasMore && self.dynamicOffset.length > 0 && page.items.count > 0;
        [self.dynamicHeightCache removeAllObjects];
        [self.dynamicTableView reloadData];
        [self updateDynamicFooter];
        [self updateDynamicStateView];
        BNTrace(@"space_dynamic loaded mid=%lld posts=%lu raw=%lu more=%d",
                self.mid, (unsigned long)self.dynamicItems.count, (unsigned long)page.items.count,
                self.dynamicHasMore ? 1 : 0);
        if (self.dynamicItems.count < 4 && self.dynamicHasMore && self.dynamicAutoBackfillRemaining > 0) {
            self.dynamicAutoBackfillRemaining -= 1;
            [self loadMoreDynamics];
        } else {
            [self evaluateDualColumnAdaptationAnimated:YES];
        }
    }];
}

- (void)loadMoreDynamics {
    if (self.loadingDynamics || self.loadingMoreDynamics || !self.dynamicHasMore || self.dynamicOffset.length == 0) {
        return;
    }
    self.loadingMoreDynamics = YES;
    self.dynamicFooterRetry = NO;
    NSInteger generation = self.dynamicGeneration;
    NSString *requestOffset = self.dynamicOffset.copy;
    [self updateDynamicFooter];

    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchUserSpaceDynamicsForMid:self.mid offset:requestOffset completion:^(BNDynamicPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.dynamicGeneration) return;
        self.loadingMoreDynamics = NO;
        if (error || !page) {
            self.dynamicFooterRetry = YES;
            [self updateDynamicFooter];
            BNShowToastInView(self.view, error.localizedDescription ?: @"加载更多动态失败", YES);
            return;
        }

        NSUInteger oldCount = self.dynamicItems.count;
        NSMutableArray<BNDynamicItem *> *merged = [self.dynamicItems mutableCopy];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (BNDynamicItem *existing in self.dynamicItems) {
            if (existing.itemId.length) [seen addObject:existing.itemId];
        }
        NSArray<BNDynamicItem *> *filteredPage = [self filterNonVideoDynamics:page.items ?: @[]];
        NSInteger added = 0;
        for (BNDynamicItem *item in filteredPage) {
            if (item.itemId.length && [seen containsObject:item.itemId]) continue;
            if (item.itemId.length) [seen addObject:item.itemId];
            [merged addObject:item];
            added += 1;
        }
        self.dynamicItems = merged;
        self.dynamicOffset = page.offset ?: @"";
        self.dynamicHasMore = page.hasMore && self.dynamicOffset.length > 0 && page.items.count > 0;
        if (added > 0 && oldCount > 0 && self.dynamicTableView.window != nil &&
            [self.dynamicTableView numberOfRowsInSection:0] == (NSInteger)oldCount) {
            NSMutableArray<NSIndexPath *> *paths = [NSMutableArray arrayWithCapacity:(NSUInteger)added];
            for (NSUInteger i = oldCount; i < merged.count; i++) {
                [paths addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:0]];
            }
            [UIView performWithoutAnimation:^{
                @try {
                    [self.dynamicTableView insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
                } @catch (NSException *exception) {
                    (void)exception;
                    [self.dynamicTableView reloadData];
                }
            }];
        } else if (added > 0) {
            [self.dynamicTableView reloadData];
        }
        [self updateDynamicFooter];
        [self updateDynamicStateView];
        if (self.dynamicItems.count < 4 && self.dynamicHasMore && self.dynamicAutoBackfillRemaining > 0) {
            self.dynamicAutoBackfillRemaining -= 1;
            [self loadMoreDynamics];
        } else {
            [self evaluateDualColumnAdaptationAnimated:YES];
        }
    }];
}

- (void)updateVideoStateView {
    if (self.loadingVideos || self.showSkeleton) {
        self.videoStateView.hidden = YES;
        return;
    }
    __weak typeof(self) weakSelf = self;
    if (self.videosErrorMessage.length && self.items.count == 0) {
        [self.videoStateView configureKind:BNStateKindError
                                     title:@"加载失败"
                                   message:self.videosErrorMessage.length ? self.videosErrorMessage : @"请检查网络后重试。"
                                retryTitle:@"重试"];
        self.videoStateView.retryHandler = ^{
            [weakSelf loadProfile];
            [weakSelf loadFirstVideosPage];
        };
        self.videoStateView.hidden = NO;
        if (!self.updatingScrollFrames) {
            [self layoutStateView:self.videoStateView
                          inWidth:CGRectGetWidth(self.videoColumnView.bounds)
                              top:MAX(0.0, CGRectGetMaxY(self.toolbarView.frame))
                           height:CGRectGetHeight(self.videoColumnView.bounds)];
        }
        return;
    }
    if (self.didInitialLoad && self.items.count == 0) {
        NSString *message = self.keyword.length
            ? @"换个关键词或清空搜索试试。"
            : @"这位 UP 主暂时还没有公开的视频投稿。";
        [self.videoStateView configureKind:BNStateKindEmpty
                                     title:self.keyword.length ? @"没有找到匹配的投稿" : @"暂无视频投稿"
                                   message:message
                                retryTitle:self.keyword.length ? @"清空搜索" : @"刷新"];
        self.videoStateView.retryHandler = ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            if (self.keyword.length) {
                self.searchField.text = @"";
                self.keyword = @"";
            }
            [self loadFirstVideosPage];
        };
        self.videoStateView.hidden = NO;
        if (!self.updatingScrollFrames) {
            [self layoutStateView:self.videoStateView
                          inWidth:CGRectGetWidth(self.videoColumnView.bounds)
                              top:MAX(0.0, CGRectGetMaxY(self.toolbarView.frame))
                           height:CGRectGetHeight(self.videoColumnView.bounds)];
        }
        return;
    }
    self.videoStateView.hidden = YES;
}

- (void)updateDynamicStateView {
    if (self.loadingDynamics || (self.loadingMoreDynamics && self.dynamicItems.count == 0)) {
        self.dynamicStateView.hidden = YES;
        return;
    }
    __weak typeof(self) weakSelf = self;
    if (self.dynamicErrorMessage.length && self.dynamicItems.count == 0) {
        [self.dynamicStateView configureKind:BNStateKindError
                                       title:@"动态加载失败"
                                     message:self.dynamicErrorMessage
                                  retryTitle:@"重试"];
        self.dynamicStateView.retryHandler = ^{
            [weakSelf loadProfile];
            [weakSelf loadFirstDynamicsPage];
        };
        self.dynamicStateView.hidden = NO;
        [self layoutDynamicRootContents];
        return;
    }
    if (self.dynamicLoadedOnce && self.dynamicItems.count == 0) {
        [self.dynamicStateView configureKind:BNStateKindEmpty
                                       title:@"暂无图文与转发动态"
                                     message:@"这位 UP 主暂时没有非视频动态，所有投稿视频在左侧展示。"
                                  retryTitle:@"刷新"];
        self.dynamicStateView.retryHandler = ^{ [weakSelf loadFirstDynamicsPage]; };
        self.dynamicStateView.hidden = NO;
        [self layoutDynamicRootContents];
        return;
    }
    self.dynamicStateView.hidden = YES;
}

- (void)updateFooter {
    BNLoadMoreFooterState state = BNLoadMoreFooterStateIdle;
    if (self.loadingMore) state = BNLoadMoreFooterStateLoading;
    else if (self.footerRetry) state = BNLoadMoreFooterStateRetry;
    else if (!self.hasMore && self.items.count > 0) state = BNLoadMoreFooterStateEnd;
    [self.visibleFooter setState:state];
}

- (void)updateDynamicFooter {
    BNLoadMoreFooterState state = BNLoadMoreFooterStateIdle;
    if (self.loadingDynamics || self.loadingMoreDynamics) state = BNLoadMoreFooterStateLoading;
    else if (self.dynamicFooterRetry) state = BNLoadMoreFooterStateRetry;
    else if (!self.dynamicHasMore && self.dynamicItems.count > 0) state = BNLoadMoreFooterStateEnd;
    BNUpdateTableFooter(self.dynamicTableView, self.dynamicFooter, state != BNLoadMoreFooterStateIdle);
    [self.dynamicFooter setState:state];
}

#pragma mark - Actions

- (void)followTapped {
    if (self.followPending || self.mid <= 0) return;
    if (![BNAccountSession sharedSession].loggedIn) {
        __weak typeof(self) weakSelf = self;
        BNPresentAccountPanel(self, ^(BOOL loggedIn) {
            if (loggedIn) [weakSelf loadProfile];
        });
        return;
    }

    if (!self.profile) {
        self.profile = [[BNUserProfile alloc] initWithDictionary:@{
            @"mid": @(self.mid),
            @"name": self.initialName ?: @"",
            @"avatar": self.initialAvatar ?: @"",
        }];
    }

    BOOL previousFollowed = self.profile.followed;
    long long previousFollowers = self.profile.followers;
    BOOL desired = !previousFollowed;

    self.followPending = YES;
    self.profile.followed = desired;
    self.profile.followers = MAX(0, previousFollowers + (desired ? 1 : -1));
    [self updateProfileUI];

    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] toggleFollowStandaloneForMid:self.mid desired:desired completion:^(BOOL success, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.followPending = NO;
        if (!success) {
            self.profile.followed = previousFollowed;
            self.profile.followers = previousFollowers;
            [self updateProfileUI];
            BNShowToastInView(self.view, error.localizedDescription ?: @"关注操作失败", YES);
            return;
        }
        [self updateProfileUI];
        BNShowToastInView(self.view, desired ? @"已关注该 UP 主" : @"已取消关注", NO);
    }];
}

- (void)searchFieldChanged {
    if (self.searchDebounceWork) {
        dispatch_block_cancel(self.searchDebounceWork);
        self.searchDebounceWork = nil;
    }
    NSString *trimmed = [self.searchField.text ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    __weak typeof(self) weakSelf = self;
    dispatch_block_t work = dispatch_block_create(0, ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || [self.keyword isEqualToString:trimmed]) return;
        self.keyword = trimmed;
        [self loadFirstVideosPage];
    });
    self.searchDebounceWork = work;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), work);
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    if (self.searchDebounceWork) {
        dispatch_block_cancel(self.searchDebounceWork);
        self.searchDebounceWork = nil;
    }
    NSString *trimmed = [textField.text ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![self.keyword isEqualToString:trimmed]) {
        self.keyword = trimmed;
        [self loadFirstVideosPage];
    }
    return YES;
}

#pragma mark - Pop Guard & Dynamic Detail Routing

+ (BOOL)viewHasInteractiveHorizontalAncestor:(UIView *)hitView boundedBy:(UIView *)hostView {
    UIView *cursor = hitView;
    while (cursor && cursor != hostView) {
        if ([cursor isKindOfClass:[UISlider class]] || [cursor isKindOfClass:[BNFilterPillBar class]]) {
            return YES;
        }
        if ([cursor isKindOfClass:[UITextField class]] && cursor.isFirstResponder) {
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

- (BOOL)bn_shouldAllowInteractivePopAtPoint:(CGPoint)pointInWindow {
    if (!self.dualColumnMode && self.selectedTabIndex == 1 && self.rightPanelNav.viewControllers.count <= 1) {
        return NO;
    }
    if (self.dualColumnMode && self.rightPanelNav.viewControllers.count > 1 && self.dynamicColumnView.window) {
        CGPoint pt = [self.dynamicColumnView convertPoint:pointInWindow fromView:nil];
        if (CGRectContainsPoint(self.dynamicColumnView.bounds, pt)) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)bn_allowsFullWidthInteractivePopAtPoint:(CGPoint)pointInWindow {
    if (![self bn_shouldAllowInteractivePopAtPoint:pointInWindow]) {
        return NO;
    }
    return ![self hasHorizontalSwipeBlockerAtPointInWindow:pointInWindow];
}

- (void)dismissActiveInput {
    [self.view endEditing:YES];
    [self.rightPanelNav dismissAllInputs];
}

- (BOOL)hasHorizontalSwipeBlockerAtPointInWindow:(CGPoint)pointInWindow {
    if (self.dualColumnMode && self.rightPanelNav.viewControllers.count > 1 && self.dynamicColumnView.window) {
        CGPoint dynPt = [self.dynamicColumnView convertPoint:pointInWindow fromView:nil];
        if (CGRectContainsPoint(self.dynamicColumnView.bounds, dynPt)) {
            return YES;
        }
    }
    for (UIViewController *child in self.childViewControllers) {
        if ([child isKindOfClass:[BNImageViewerViewController class]]) return YES;
    }
    if (self.searchField.isFirstResponder) return YES;
    CGPoint local = [self.view convertPoint:pointInWindow fromView:nil];
    UIView *hit = [self.view hitTest:local withEvent:nil];
    return [self.class viewHasInteractiveHorizontalAncestor:hit boundedBy:self.view];
}

- (void)openDynamicDetail:(BNDynamicItem *)item {
    [self openDynamicDetail:item scrollToComments:NO];
}

- (void)openDynamicDetail:(BNDynamicItem *)item scrollToComments:(BOOL)scrollToComments {
    if (!item) return;
    BNDynamicDetailViewController *detail = [[BNDynamicDetailViewController alloc] initWithItem:item];
    detail.suppressAuthorSpaceMid = self.mid;
    detail.scrollToCommentsOnOpen = scrollToComments;
    __weak typeof(self) weakSelf = self;
    detail.openVideoHandler = ^(BNVideo *video) {
        [weakSelf openVideo:video];
    };
    detail.openUserSpaceHandler = ^(long long mid, NSString *name, NSString * _Nullable avatar) {
        [weakSelf openAuthorMid:mid name:name avatar:avatar];
    };
    detail.openDynamicHandler = ^(BNDynamicItem *origin) {
        [weakSelf openDynamicDetail:origin];
    };

    if (!self.dualColumnMode && self.bn_panelNavigationController) {
        BNPanelNavigationController *outerPanelNav = self.bn_panelNavigationController;
        detail.inlineMode = YES;
        __weak BNPanelNavigationController *weakOuterNav = outerPanelNav;
        detail.inlineBackHandler = ^{
            [weakOuterNav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
        };
        [outerPanelNav pushViewController:detail animated:![BNTheme sharedTheme].reduceMotion];
        return;
    }

    if (self.dualColumnMode && self.rightPanelNav) {
        detail.inlineMode = YES;
        detail.inlineBackHandler = ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self) [self.rightPanelNav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
        };
        BNTheme *theme = [BNTheme sharedTheme];
        BOOL useInlineSurface = (self.inlineMode && !self.inlineExpandedFullscreen);
        UIColor *bg = (useInlineSurface && self.inlineBackgroundColorProvider)
            ? (self.inlineBackgroundColorProvider() ?: [theme color:BNColorRoleSurface])
            : [theme color:BNColorRoleBackground];
        self.rightPanelNav.panelBackgroundColor = bg;
        [self.rightPanelNav pushViewController:detail animated:![BNTheme sharedTheme].reduceMotion];
        return;
    }

    if (self.navigationController) {
        detail.inlineMode = NO;
        [self.navigationController pushViewController:detail animated:YES];
    }
}

- (void)closeAllInlineDetails {
    [self.rightPanelNav popToRootViewControllerAnimated:NO];
    for (UIViewController *child in [self.childViewControllers copy]) {
        if ([child isKindOfClass:[BNImageViewerViewController class]]) {
            [(BNImageViewerViewController *)child dismissViewerAnimated:NO];
        }
    }
}

#pragma mark - Collection view

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    (void)collectionView;
    (void)section;
    return self.showSkeleton ? 8 : self.items.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    BNVideoCardCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"video" forIndexPath:indexPath];
    UIColor *cellSurface = nil;
    if (self.inlineMode && !self.inlineExpandedFullscreen) {
        cellSurface = self.inlineBackgroundColorProvider
            ? (self.inlineBackgroundColorProvider() ?: [[BNTheme sharedTheme] color:BNColorRoleSurface])
            : [[BNTheme sharedTheme] color:BNColorRoleSurface];
    } else if (self.inlineMode || ![BNBackgroundManager sharedManager].hasActiveBackground) {
        cellSurface = [[BNTheme sharedTheme] color:BNColorRoleBackground];
    }
    cell.surfaceBackgroundColor = cellSurface;
    if (self.showSkeleton) {
        [cell setSkeleton:YES];
    } else if (indexPath.item < (NSInteger)self.items.count) {
        BNVideo *video = self.items[indexPath.item];
        NSString *date = video.publishedAt > 0 ? BNFormatDate(video.publishedAt) : nil;
        [cell configureWithVideo:video status:date progress:0];
    }
    [cell applyTheme];
    return cell;
}

- (UICollectionReusableView *)collectionView:(UICollectionView *)collectionView
           viewForSupplementaryElementOfKind:(NSString *)kind
                                 atIndexPath:(NSIndexPath *)indexPath {
    BNLoadMoreFooter *footer = [collectionView dequeueReusableSupplementaryViewOfKind:kind
                                                                  withReuseIdentifier:@"footer"
                                                                         forIndexPath:indexPath];
    self.visibleFooter = footer;
    __weak typeof(self) weakSelf = self;
    footer.retryHandler = ^{ [weakSelf loadMoreVideos]; };
    [footer applyTheme];
    [self updateFooter];
    return footer;
}

- (void)collectionView:(UICollectionView *)collectionView willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)indexPath {
    (void)collectionView;
    if ([cell isKindOfClass:[BNVideoCardCell class]]) {
        BNVideoCardCell *card = (BNVideoCardCell *)cell;
        UIColor *cellSurface = nil;
        if (self.inlineMode && !self.inlineExpandedFullscreen) {
            cellSurface = self.inlineBackgroundColorProvider
                ? (self.inlineBackgroundColorProvider() ?: [[BNTheme sharedTheme] color:BNColorRoleSurface])
                : [[BNTheme sharedTheme] color:BNColorRoleSurface];
        } else if (self.inlineMode || ![BNBackgroundManager sharedManager].hasActiveBackground) {
            cellSurface = [[BNTheme sharedTheme] color:BNColorRoleBackground];
        }
        card.surfaceBackgroundColor = cellSurface;
        [card applyTheme];
    }
    if (!self.showSkeleton && indexPath.item >= MAX(0, (NSInteger)self.items.count - 10)) {
        [self loadMoreVideos];
    }
}

- (void)collectionView:(UICollectionView *)collectionView prefetchItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    if (collectionView != self.collectionView || self.showSkeleton) return;
    for (NSIndexPath *indexPath in indexPaths) {
        if (indexPath.section != 0 || indexPath.item < 0 || indexPath.item >= (NSInteger)self.items.count) continue;
        if (self.prefetchTokens[indexPath]) continue;
        BNVideo *video = self.items[indexPath.item];
        id token = [[BNImageLoader sharedLoader] prefetchImageAtURL:video.cover targetWidth:240];
        if (token) self.prefetchTokens[indexPath] = token;
    }
}

- (void)collectionView:(UICollectionView *)collectionView cancelPrefetchingForItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    if (collectionView != self.collectionView) return;
    for (NSIndexPath *indexPath in indexPaths) {
        id token = self.prefetchTokens[indexPath];
        if (token) {
            [[BNImageLoader sharedLoader] cancelImageLoad:token];
            [self.prefetchTokens removeObjectForKey:indexPath];
        }
    }
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (!self.updatingScrollFrames && (scrollView == self.collectionView || scrollView == self.dynamicTableView)) {
        self.activeDualScrollView = scrollView;
        [self layoutSpaceFramesAndScrollProgress];
    }

    CGFloat viewHeight = CGRectGetHeight(scrollView.bounds);
    if (viewHeight <= 0 || scrollView.contentSize.height <= 0) return;
    CGFloat remaining = scrollView.contentSize.height - (scrollView.contentOffset.y + viewHeight);
    if (scrollView == self.collectionView) {
        if (self.loadingVideos || self.loadingMore || !self.hasMore || self.showSkeleton || self.items.count == 0) return;
        if (remaining <= MAX(900.0, viewHeight * 1.4)) [self loadMoreVideos];
    } else if (scrollView == self.dynamicTableView) {
        if (self.loadingDynamics || self.loadingMoreDynamics || !self.dynamicHasMore || self.dynamicFooterRetry || self.dynamicItems.count == 0) return;
        if (remaining <= MAX(850.0, viewHeight * 1.4)) [self loadMoreDynamics];
    }
}

- (BOOL)collectionView:(UICollectionView *)collectionView shouldHighlightItemAtIndexPath:(NSIndexPath *)indexPath {
    (void)collectionView;
    return !self.showSkeleton && indexPath.item < (NSInteger)self.items.count;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    (void)collectionView;
    if (self.showSkeleton || indexPath.item >= (NSInteger)self.items.count) return;
    [self openVideo:self.items[indexPath.item]];
}

#pragma mark - Dynamics table view

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return (NSInteger)self.dynamicItems.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)self.dynamicItems.count) return 0;
    BNDynamicItem *item = self.dynamicItems[indexPath.row];
    CGFloat width = CGRectGetWidth(tableView.bounds);
    BOOL dual = self.dualColumnMode;
    NSString *key = [NSString stringWithFormat:@"%@|%ld|%.0f|%d|%d",
                     item.itemId ?: @"", (long)indexPath.row, width, dual ? 1 : 0, [BNTheme sharedTheme].isDark ? 1 : 0];
    NSNumber *cached = self.dynamicHeightCache[key];
    if (cached) return (CGFloat)cached.doubleValue;
    CGFloat height = [BNDynamicCell heightForItem:item width:width dualColumn:dual];
    self.dynamicHeightCache[key] = @(height);
    return height;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)cell;
    if (tableView != self.dynamicTableView || self.dynamicItems.count == 0) return;
    if (indexPath.row >= MAX(0, (NSInteger)self.dynamicItems.count - 4)) {
        [self loadMoreDynamics];
    }
    if (self.dynamicPrefetchTokens.count > 48) {
        [self cancelDynamicPrefetchTokens];
    }
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    NSInteger end = MIN((NSInteger)self.dynamicItems.count - 1, indexPath.row + 3);
    for (NSInteger row = indexPath.row + 1; row <= end; row++) {
        BNDynamicItem *nextItem = self.dynamicItems[row];
        NSString *url = nextItem.images.firstObject;
        CGFloat targetWidth = (nextItem.images.count == 1) ? 520 : 420;
        BOOL isSingleLong = (nextItem.images.count == 1 && nextItem.imageItems.firstObject.isLongStrip);
        if (isSingleLong) url = nil;
        if (!url.length) {
            url = nextItem.origin.images.firstObject;
            targetWidth = 160;
        }
        if (!url.length || self.dynamicPrefetchTokens[url]) continue;
        id token = [loader prefetchAspectImageAtURL:url targetWidth:targetWidth];
        if (token) self.dynamicPrefetchTokens[url] = token;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BNDynamicCell *cell = [tableView dequeueReusableCellWithIdentifier:@"dynamic" forIndexPath:indexPath];
    BNDynamicItem *item = self.dynamicItems[indexPath.row];
    [cell configureWithItem:item width:CGRectGetWidth(tableView.bounds) dualColumn:self.dualColumnMode];
    __weak typeof(self) weakSelf = self;
    cell.videoHandler = ^(BNVideo *video) {
        [weakSelf openVideo:video];
    };
    cell.detailHandler = ^(BNDynamicItem *selectedItem) {
        [weakSelf openDynamicDetail:selectedItem];
    };
    cell.commentHandler = ^(BNDynamicItem *selectedItem) {
        [weakSelf openDynamicDetail:selectedItem scrollToComments:YES];
    };
    cell.quoteHandler = ^(BNDynamicItem *origin) {
        if (origin.video) {
            [weakSelf openVideo:origin.video];
        } else {
            [weakSelf openDynamicDetail:origin];
        }
    };
    cell.imageHandler = ^(NSArray<NSString *> *urls, NSInteger index) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (self.inlineMode && !self.inlineExpandedFullscreen) {
            [BNImageViewerViewController presentInContainerViewController:self
                                                               imageURLs:urls
                                                            initialIndex:index
                                                              sourceRect:CGRectZero];
        } else {
            [BNImageViewerViewController presentFromViewController:self imageURLs:urls initialIndex:index];
        }
    };
    cell.authorHandler = ^(long long mid, NSString *name, NSString *avatar) {
        [weakSelf openAuthorMid:mid name:name avatar:avatar];
    };
    [cell applyTheme];
    return cell;
}

#pragma mark - Navigation helpers

- (void)openVideo:(BNVideo *)video {
    if (!video.bvid.length) return;
    if (self.inlineMode && self.inlineExpandedFullscreen && self.fullscreenVideoSelectionHandler) {
        self.fullscreenVideoSelectionHandler(video);
        return;
    }
    if (self.inlineMode && self.videoSelectionHandler) {
        self.videoSelectionHandler(video);
        return;
    }
    BNVideoDetailViewController *existingDetail = nil;
    for (UIViewController *vc in self.navigationController.viewControllers) {
        if ([vc isKindOfClass:BNVideoDetailViewController.class]) {
            existingDetail = (BNVideoDetailViewController *)vc;
            break;
        }
    }
    if (existingDetail) {
        [existingDetail switchToVideo:video];
        [self.navigationController popToViewController:existingDetail animated:YES];
    } else if (self.videoSelectionHandler) {
        self.videoSelectionHandler(video);
    } else if (self.navigationController) {
        BNStartupReset();
        BNStartupMark(@"tap");
        BNVideoDetailViewController *detail = [[BNVideoDetailViewController alloc] initWithVideo:video];
        [self.navigationController pushViewController:detail animated:YES];
    }
}

- (void)openAuthorMid:(long long)mid name:(NSString *)name avatar:(NSString *)avatar {
    if (mid <= 0 || mid == self.mid) return;
    if (self.inlineMode && self.inlineOpenUserSpaceHandler) {
        self.inlineOpenUserSpaceHandler(mid, name ?: @"", avatar);
        return;
    }
    if (!self.navigationController) return;
    BNUserSpaceViewController *space = [[BNUserSpaceViewController alloc] initWithMid:mid name:name avatar:avatar];
    space.videoSelectionHandler = self.videoSelectionHandler;
    [self.navigationController pushViewController:space animated:YES];
}

#if BN_AUTOMATION
- (CGPoint)qaVideoContentOffset {
    return self.collectionView ? self.collectionView.contentOffset : CGPointZero;
}

- (void)qaSetVideoContentOffset:(CGPoint)offset {
    if (!self.collectionView) return;
    [self.collectionView layoutIfNeeded];
    CGFloat minY = -self.collectionView.contentInset.top;
    CGFloat maxY = MAX(minY, self.collectionView.contentSize.height + self.collectionView.contentInset.bottom - CGRectGetHeight(self.collectionView.bounds));
    CGFloat clampedY = MIN(MAX(minY, offset.y), maxY);
    [self.collectionView setContentOffset:CGPointMake(0.0, clampedY) animated:NO];
    [self layoutSpaceFramesAndScrollProgress];
}

- (CGFloat)qaVideoContentHeight {
    return self.collectionView ? self.collectionView.contentSize.height : 0.0;
}

- (CGFloat)qaCurrentHeaderHeight {
    return CGRectGetHeight(self.profileCard.bounds);
}

- (CGFloat)qaHeaderCollapseProgress {
    return self.headerCollapseProgress;
}

- (CGFloat)qaVideoMinOffsetY {
    return self.collectionView ? -self.collectionView.contentInset.top : 0.0;
}

- (CGFloat)qaDynamicMinOffsetY {
    return self.dynamicTableView ? -self.dynamicTableView.contentInset.top : 0.0;
}

- (void)qaSwitchToDynamicsTab {
    [self switchTabToIndex:1 animated:NO];
}

- (NSInteger)qaDynamicCount {
    return (NSInteger)self.dynamicItems.count;
}

- (BOOL)qaOpenFirstDynamicDetail {
    BNDynamicItem *first = self.dynamicItems.firstObject;
    if (!first) return NO;
    [self openDynamicDetail:first];
    return YES;
}

- (BOOL)qaIsVideosColumnHidden {
    return self.videoColumnView.hidden;
}

- (BOOL)qaIsDynamicsColumnHidden {
    return self.dynamicColumnView.hidden;
}

- (CGRect)qaVideoColumnFrame {
    return self.videoColumnView.frame;
}

- (CGRect)qaDynamicColumnFrame {
    return self.dynamicColumnView.frame;
}

- (nullable BNPanelNavigationController *)qaRightPanelNav {
    return self.rightPanelNav;
}
#endif

@end
