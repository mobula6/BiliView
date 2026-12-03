#import "BNHomeViewController.h"
#import <QuartzCore/QuartzCore.h>
#import "BNTheme.h"
#import "BNBackgroundManager.h"
#import "BNComponents.h"
#import "BNVideoCardCell.h"
#import "BNBiliClient.h"
#import "BNVideoGridLayout.h"
#import "BNImageLoader.h"
#import "BNNetworkMonitor.h"
#import "BNNavigationController.h"
#import "BNTrace.h"
#if BN_AUTOMATION
#import "BNAutomation.h"
#import "BNDockView.h"
#endif

#pragma mark - Home

static NSString *const BNNotInterestedStorageKey = @"BNNotInterestedBvidsV1";
static const NSUInteger BNNotInterestedMaxStored = 300;

@interface BNHomeViewController () <UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching>
@property (nonatomic, assign) BNHomeMode mode;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) BNVideoGridLayout *layout;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) BNStateView *stateView;
@property (nonatomic, strong) NSArray<BNVideo *> *items;
@property (nonatomic, strong) NSMutableOrderedSet<NSString *> *notInterestedBvids;
@property (nonatomic, weak, nullable) BNVideoCardCell *activeNotInterestedCell;
@property (nonatomic, strong) NSMutableDictionary<NSIndexPath *, id> *prefetchTokens;
@property (nonatomic, assign) BOOL hasMore;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL loadingMore;
@property (nonatomic, assign) BOOL didLoad;
@property (nonatomic, assign) BOOL showSkeleton;
@property (nonatomic, assign) BOOL footerRetry;
@property (nonatomic, assign) BOOL suppressScrollLoadMore;
@property (nonatomic, assign) NSInteger freshIndex;
@property (nonatomic, assign) NSInteger page;
@property (nonatomic, assign) NSInteger generation;
@property (nonatomic, weak) BNLoadMoreFooter *visibleFooter;
@property (nonatomic, assign) BOOL hasDisappeared;
@property (nonatomic, assign) NSTimeInterval lastLoadedAt;
@property (nonatomic, assign) CGFloat lastLayoutWidth;
@property (nonatomic, assign) BOOL hasAppliedTheme;
@property (nonatomic, assign) BOOL appliedThemeDark;
@property (nonatomic, assign) BOOL appliedHasBg;
@property (nonatomic, assign) BOOL themeDirty;
#if BN_AUTOMATION
@property (nonatomic, assign) BOOL didRunScrollPerf;
@property (nonatomic, assign) BOOL scrollPerfPreloadedMore;
@property (nonatomic, strong, nullable) CADisplayLink *scrollPerfLink;
@property (nonatomic, assign) CFTimeInterval scrollPerfStartTs;
@property (nonatomic, assign) CFTimeInterval scrollPerfPrevTs;
@property (nonatomic, assign) CGFloat scrollPerfOriginY;
@property (nonatomic, assign) BOOL scrollPerfSuiteActive;
@property (nonatomic, assign) CGFloat scrollPerfTargetDistance;
@property (nonatomic, assign) CGFloat scrollPerfVelocity;
@property (nonatomic, copy, nullable) NSString *scrollPerfModeName;
@property (nonatomic, strong, nullable) NSMutableArray<NSString *> *scrollPerfPendingModes;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *scrollPerfDeltasMs;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *scrollPerfWorkMs;
@property (nonatomic, assign) BOOL didRunThemeBench;
@property (nonatomic, strong, nullable) CADisplayLink *themeBenchLink;
@property (nonatomic, assign) CFTimeInterval themeBenchStartTs;
@property (nonatomic, assign) CFTimeInterval themeBenchPrevTs;
@property (nonatomic, assign) CGFloat themeBenchOriginY;
@property (nonatomic, assign) NSInteger themeBenchNextToggleIdx;
@property (nonatomic, assign) NSUInteger themeBenchStartBakes;
@property (nonatomic, assign) NSUInteger themeBenchStartHits;
@property (nonatomic, copy, nullable) NSString *themeBenchEndMode;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *themeBenchDeltasMs;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *themeBenchToggleMs;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *themeBenchRootMs;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *themeBenchDockMs;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *themeBenchDockChromeMs;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *themeBenchDockStatusMs;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *themeBenchDockItemsMs;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *themeBenchHomeMs;
@property (nonatomic, assign) double qaLastApplyThemeMs;
@property (nonatomic, assign) BOOL didRunNotInterestedQA;
#endif
@end

@implementation BNHomeViewController

- (instancetype)initWithMode:(BNHomeMode)mode {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    _mode = mode;
    _items = @[];
    _notInterestedBvids = [NSMutableOrderedSet orderedSet];
    NSArray *savedDismissed = [[NSUserDefaults standardUserDefaults] arrayForKey:BNNotInterestedStorageKey];
    if ([savedDismissed isKindOfClass:[NSArray class]]) {
        for (id entry in savedDismissed) {
            if ([entry isKindOfClass:[NSString class]] && ((NSString *)entry).length > 0) {
                [_notInterestedBvids addObject:(NSString *)entry];
            }
        }
    }
    _prefetchTokens = [NSMutableDictionary dictionary];
    _hasMore = YES;
    _freshIndex = 1;
    _page = 1;
    self.title = mode == BNHomeModeRecommend ? @"推荐" : @"热门";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];

    _layout = [BNVideoGridLayout new];
    _layout.sectionInset = UIEdgeInsetsMake(BNSpace16, BNLayoutEdgeWide, BNSpace32, BNLayoutEdgeWide);
    _collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:_layout];
    _collectionView.translatesAutoresizingMaskIntoConstraints = NO;
    _collectionView.backgroundColor = UIColor.clearColor;
    _collectionView.alwaysBounceVertical = YES;
    _collectionView.showsVerticalScrollIndicator = YES;
    _collectionView.dataSource = self;
    _collectionView.delegate = self;
    _collectionView.prefetchDataSource = self;
    [_collectionView registerClass:BNVideoCardCell.class forCellWithReuseIdentifier:@"video"];
    [_collectionView registerClass:BNLoadMoreFooter.class
        forSupplementaryViewOfKind:UICollectionElementKindSectionFooter
               withReuseIdentifier:@"footer"];
    BNInstallHorizontalSwipeGuard(_collectionView);
    [self.view addSubview:_collectionView];

    _refreshControl = [[UIRefreshControl alloc] init];
    [_refreshControl addTarget:self action:@selector(pulledToRefresh) forControlEvents:UIControlEventValueChanged];
    _collectionView.refreshControl = _refreshControl;

    _stateView = [BNStateView new];
    _stateView.hidden = YES;
    __weak typeof(self) weakSelf = self;
    _stateView.retryHandler = ^{ [weakSelf loadFirstPage]; };
    [self.view addSubview:_stateView];

    [NSLayoutConstraint activateConstraints:@[
        [_collectionView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_collectionView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_collectionView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_collectionView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_stateView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_stateView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [_stateView.widthAnchor constraintLessThanOrEqualToConstant:460],
        [_stateView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide],
        [_stateView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide],
    ]];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(themeChanged:)
                                                 name:BNThemeDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(appWillEnterForeground:)
                                                 name:UIApplicationWillEnterForegroundNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(popularIndexUpdated:)
                                                 name:BNPopularIndexDidUpdateNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(themeChanged:)
                                                 name:BNBackgroundDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(networkReachabilityDidChange:)
                                                 name:BNNetworkReachabilityDidChangeNotification
                                               object:nil];
    [self applyTheme];
}

- (void)dealloc {
#if BN_AUTOMATION
    [self.scrollPerfLink invalidate];
    self.scrollPerfLink = nil;
    [self.themeBenchLink invalidate];
    self.themeBenchLink = nil;
#endif
    [self cancelAllPrefetchTokens];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)cancelAllPrefetchTokens {
    if (!self.prefetchTokens.count) return;
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (id token in self.prefetchTokens.allValues) {
        [loader cancelImageLoad:token];
    }
    [self.prefetchTokens removeAllObjects];
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateInsetsForWidth:CGRectGetWidth(self.view.bounds)];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self updateInsetsForWidth:size.width];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self updateInsetsForWidth:CGRectGetWidth(self.view.bounds)];
    }];
}

- (void)updateInsetsForWidth:(CGFloat)width {
    if (width <= 0) return;
    CGFloat side = width < 420.0 ? BNLayoutEdgeCompact : BNLayoutEdgeWide;
    UIEdgeInsets target = UIEdgeInsetsMake(BNSpace16, side, BNSpace32, side);
    BOOL insetChanged = !UIEdgeInsetsEqualToEdgeInsets(self.layout.sectionInset, target);
    BOOL widthChanged = fabs(width - self.lastLayoutWidth) >= 0.5;
    if (insetChanged) {
        self.layout.sectionInset = target;
    }
    if (widthChanged) {
        self.lastLayoutWidth = width;
    }
    if (insetChanged || widthChanged) {
        [self.layout invalidateLayout];
    }
}

- (void)networkReachabilityDidChange:(NSNotification *)note {
    (void)note;
    if (![BNNetworkMonitor sharedMonitor].reachable) return;
    if (!self.stateView.hidden && !self.loading) {
        [self loadFirstPage];
    } else if (self.footerRetry && !self.loadingMore && !self.loading && self.items.count > 0) {
        [self loadMore];
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.themeDirty) {
        self.themeDirty = NO;
        [self applyTheme];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self dismissActiveNotInterestedOverlayAnimated:NO];
    self.hasDisappeared = YES;
#if BN_AUTOMATION
    [self.scrollPerfLink invalidate];
    self.scrollPerfLink = nil;
    [self.themeBenchLink invalidate];
    self.themeBenchLink = nil;
#endif
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.didLoad && !self.loading) {
        [self loadFirstPage];
    } else if (self.didLoad && !self.loading && self.hasDisappeared && self.mode == BNHomeModeRecommend &&
               [[NSUserDefaults standardUserDefaults] boolForKey:@"BNHomeAutoRefreshEnabled"]) {
        self.hasDisappeared = NO;
        [self loadFirstPage];
    } else {
        self.hasDisappeared = NO;
    }
}

- (void)appWillEnterForeground:(NSNotification *)note {
    if (self.mode != BNHomeModeRecommend || !self.view.window || !self.didLoad || self.loading) return;
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"BNHomeAutoRefreshEnabled"]) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - self.lastLoadedAt >= 60.0) {
        [self loadFirstPage];
    }
}

- (void)themeChanged:(NSNotification *)note {
    (void)note;
    if (!self.isViewLoaded || self.view.window == nil) {
        self.themeDirty = YES;
        return;
    }
    [self applyTheme];
}

- (void)popularIndexUpdated:(NSNotification *)note {
    if (self.mode != BNHomeModeRecommend || !self.items.count || self.showSkeleton) return;
    NSMutableArray<NSNumber *> *before = [NSMutableArray arrayWithCapacity:self.items.count];
    for (BNVideo *video in self.items) {
        [before addObject:@(video.isPopular)];
    }
    [[BNBiliClient sharedClient] annotatePopularVideos:self.items];
    for (NSIndexPath *indexPath in [self.collectionView indexPathsForVisibleItems]) {
        if (indexPath.item < 0 || indexPath.item >= (NSInteger)self.items.count) continue;
        BNVideo *video = self.items[indexPath.item];
        if (![before[indexPath.item] boolValue] && video.isPopular) {
            BNVideoCardCell *cell = (BNVideoCardCell *)[self.collectionView cellForItemAtIndexPath:indexPath];
            if ([cell isKindOfClass:[BNVideoCardCell class]]) {
                cell.cardStyle = BNVideoCardStyleRecommend;
                [cell configureWithVideo:video];
                [cell applyTheme];
            }
        }
    }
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
#if BN_AUTOMATION
    CFTimeInterval t0 = CACurrentMediaTime();
#endif
    self.hasAppliedTheme = YES;
    self.appliedThemeDark = isDark;
    self.appliedHasBg = hasBg;
    self.themeDirty = NO;
    UIColor *bg = hasBg ? UIColor.clearColor : [theme color:BNColorRoleBackground];
    BOOL solidOpaque = !hasBg;
    if (self.view.opaque != solidOpaque) {
        self.view.opaque = solidOpaque;
    }
    if (self.view.backgroundColor != bg && ![self.view.backgroundColor isEqual:bg]) {
        self.view.backgroundColor = bg;
    }
    if (self.collectionView.opaque != solidOpaque) {
        self.collectionView.opaque = solidOpaque;
    }
    if (self.collectionView.backgroundColor != bg && ![self.collectionView.backgroundColor isEqual:bg]) {
        self.collectionView.backgroundColor = bg;
    }
    self.refreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    if (!self.stateView.hidden) {
        [self.stateView applyTheme];
    }
    for (UIView *sub in self.collectionView.subviews) {
        if (sub.hidden) continue;
        if ([sub isKindOfClass:[BNVideoCardCell class]]) {
            [(BNVideoCardCell *)sub applyTheme];
        }
    }
    [self.visibleFooter applyTheme];
#if BN_AUTOMATION
    self.qaLastApplyThemeMs = (CACurrentMediaTime() - t0) * 1000.0;
#endif
}

- (void)scrollToTop {
    [self dismissActiveNotInterestedOverlayAnimated:YES];
    [self.collectionView setContentOffset:CGPointMake(0, -self.collectionView.contentInset.top) animated:YES];
}

- (void)scrollToTopAndRefresh {
    [self dismissActiveNotInterestedOverlayAnimated:YES];
    [self.collectionView setContentOffset:CGPointMake(0, -self.collectionView.contentInset.top) animated:YES];
    if (!self.loading) {
        [self loadFirstPage];
    }
}

#pragma mark - Not Interested Filter

- (void)dismissActiveNotInterestedOverlayAnimated:(BOOL)animated {
    BNVideoCardCell *active = self.activeNotInterestedCell;
    self.activeNotInterestedCell = nil;
    if (active && active.isNotInterestedOverlayVisible) {
        [active setNotInterestedOverlayVisible:NO animated:animated];
    }
}

- (void)recordNotInterestedBvid:(NSString *)bvid {
    if (!bvid.length) return;
    [self.notInterestedBvids removeObject:bvid];
    [self.notInterestedBvids addObject:bvid];
    while (self.notInterestedBvids.count > BNNotInterestedMaxStored) {
        [self.notInterestedBvids removeObjectAtIndex:0];
    }
    [[NSUserDefaults standardUserDefaults] setObject:self.notInterestedBvids.array forKey:BNNotInterestedStorageKey];
}

- (NSArray<BNVideo *> *)filterNotInterestedVideos:(NSArray<BNVideo *> *)videos {
    if (!videos.count || !self.notInterestedBvids.count) return videos ?: @[];
    NSMutableArray<BNVideo *> *filtered = [NSMutableArray arrayWithCapacity:videos.count];
    for (BNVideo *video in videos) {
        if (video.bvid.length && [self.notInterestedBvids containsObject:video.bvid]) {
            continue;
        }
        [filtered addObject:video];
    }
    return filtered;
}

- (void)handleNotInterestedVideo:(BNVideo *)video {
    if (!video.bvid.length) return;
    [self recordNotInterestedBvid:video.bvid];
    self.activeNotInterestedCell = nil;

    NSInteger matchIndex = NSNotFound;
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        if ([self.items[i].bvid isEqualToString:video.bvid]) {
            matchIndex = i;
            break;
        }
    }
    if (matchIndex != NSNotFound) {
        NSMutableArray<BNVideo *> *next = [self.items mutableCopy];
        [next removeObjectAtIndex:(NSUInteger)matchIndex];
        self.items = next;
        NSIndexPath *removedPath = [NSIndexPath indexPathForItem:matchIndex inSection:0];
        [self.prefetchTokens removeObjectForKey:removedPath];
        if (self.collectionView.window != nil &&
            !self.showSkeleton &&
            [self.collectionView numberOfItemsInSection:0] == (NSInteger)next.count + 1) {
            @try {
                [self.collectionView performBatchUpdates:^{
                    [self.collectionView deleteItemsAtIndexPaths:@[removedPath]];
                } completion:nil];
            } @catch (NSException *exception) {
                [self.collectionView reloadData];
            }
        } else {
            [self.collectionView reloadData];
        }
    }
    BNShowToast(@"已减少此类推荐", NO);
    if (self.items.count == 0 && !self.hasMore) {
        [self showEmpty];
    } else if (self.items.count < 8 && self.hasMore && !self.loading && !self.loadingMore && !self.footerRetry) {
        [self loadMore];
    }
}

#pragma mark - Loading

- (void)pulledToRefresh {
    if (self.loading) {
        [self.refreshControl endRefreshing];
        return;
    }
    [self loadFirstPage];
}

- (void)loadFirstPage {
    if (self.loading) return;
    [self dismissActiveNotInterestedOverlayAnimated:NO];
    [self cancelAllPrefetchTokens];
    self.generation += 1;
    NSInteger generation = self.generation;
    self.loading = YES;
    self.loadingMore = NO;
    self.footerRetry = NO;
    self.stateView.hidden = YES;
    if (self.items.count == 0) {
        self.showSkeleton = YES;
        [self.collectionView reloadData];
    }
    if (self.mode == BNHomeModeRecommend) self.freshIndex = 1;
    self.page = 1;

    __weak typeof(self) weakSelf = self;
    if (self.mode == BNHomeModeRecommend) {
        [[BNBiliClient sharedClient] fetchRecommendAtFreshIndex:1 completion:^(BNApiPage *page, NSError *error) {
            [weakSelf handleFirstPage:page error:error generation:generation];
        }];
    } else {
        [[BNBiliClient sharedClient] fetchPopularPage:1 completion:^(BNApiPage *page, NSError *error) {
            [weakSelf handleFirstPage:page error:error generation:generation];
        }];
    }
}

- (void)handleFirstPage:(BNApiPage *)page error:(NSError *)error generation:(NSInteger)generation {
    if (generation != self.generation) return;
    self.loading = NO;
    self.didLoad = YES;
    self.lastLoadedAt = [[NSDate date] timeIntervalSince1970];
    self.showSkeleton = NO;
    [self.refreshControl endRefreshing];
    if (error || !page) {
        [self.collectionView reloadData];
        if (self.items.count == 0) {
            [self showError:error.localizedDescription ?: @"内容加载失败，请稍后重试"];
        } else {
            BNShowToast(error.localizedDescription ?: @"刷新失败，请稍后重试", YES);
        }
        return;
    }
    self.items = [self filterNotInterestedVideos:(page.videos ?: @[])];
    self.hasMore = page.hasMore;
    self.footerRetry = NO;
    if (self.mode == BNHomeModeRecommend) self.freshIndex = 2;
    self.page = 2;
    self.suppressScrollLoadMore = YES;
    [self.collectionView reloadData];
    [self.collectionView setContentOffset:CGPointMake(0, -self.collectionView.contentInset.top) animated:NO];
    self.suppressScrollLoadMore = NO;
    if (self.items.count > 0) {
        NSInteger followed = 0, liked = 0, popular = 0, dmCount = 0;
        for (BNVideo *video in self.items) {
            if (video.isFollowedAuthor) followed += 1;
            if (video.isLikeRcmdReason) liked += 1;
            if (video.isPopular) popular += 1;
            if (video.hasDanmakuCount) dmCount += 1;
        }
        BNTrace(@"home feed_badges mode=%ld n=%lu followed=%ld like=%ld popular=%ld dm=%ld",
                (long)self.mode, (unsigned long)self.items.count,
                (long)followed, (long)liked, (long)popular, (long)dmCount);
    }
    if (self.items.count == 0) {
        [self showEmpty];
    } else if (self.hasMore && self.items.count < 24) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.generation != generation) return;
            if (self.view.window && self.hasMore && !self.loading && !self.loadingMore && !self.footerRetry && self.items.count < 24) {
                [self loadMore];
            }
        });
    }
#if BN_AUTOMATION
    [self triggerScrollPerfIfReadyWithDelay:2.2];
    [self triggerThemeScrollBenchIfReadyWithDelay:2.0];
    if (self.mode == BNHomeModeRecommend && BNAutomationFlag(@"BN_SHOW_NOT_INTERESTED") && self.items.count > 0 && !self.didRunNotInterestedQA) {
        self.didRunNotInterestedQA = YES;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.showSkeleton || self.items.count == 0) return;
            NSIndexPath *firstPath = [NSIndexPath indexPathForItem:0 inSection:0];
            BNVideoCardCell *cell = (BNVideoCardCell *)[self.collectionView cellForItemAtIndexPath:firstPath];
            if ([cell isKindOfClass:[BNVideoCardCell class]] && cell.video) {
                self.activeNotInterestedCell = cell;
                [cell setNotInterestedOverlayVisible:YES animated:NO];
                BNTrace(@"qa not_interested_shown bvid=%@", cell.video.bvid ?: @"");
            }
        });
    }
#endif
}

#if BN_AUTOMATION
+ (CGFloat)velocityForScrollPerfMode:(NSString *)mode {
    if ([mode isEqualToString:@"us12"]) return 12.0;
    if ([mode isEqualToString:@"us24"]) return 24.0;
    if ([mode isEqualToString:@"us36"]) return 36.0;
    if ([mode isEqualToString:@"us60"]) return 60.0;
    if ([mode isEqualToString:@"vslow"]) return 60.0;
    if ([mode isEqualToString:@"fast"]) return 1400.0;
    return 180.0;
}

- (NSArray<NSString *> *)resolvedScrollPerfModes {
    NSString *raw = BNAutomationValue(@"BN_SCROLL_PERF_MODE");
    if (!raw.length || [raw isEqualToString:@"all"]) {
        if ([BNAutomationValue(@"BN_SCROLL_PERF") isEqualToString:@"ultraslow"]) {
            return @[@"us12", @"us24", @"us36", @"us60"];
        }
        return @[@"vslow", @"slow", @"fast"];
    }
    NSSet<NSString *> *allowed = [NSSet setWithObjects:@"us12", @"us24", @"us36", @"us60", @"vslow", @"slow", @"fast", nil];
    NSMutableArray<NSString *> *modes = [NSMutableArray array];
    for (NSString *part in [raw componentsSeparatedByString:@","]) {
        NSString *clean = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
        if ([allowed containsObject:clean]) {
            [modes addObject:clean];
        }
    }
    return modes.count > 0 ? modes : @[@"slow"];
}

- (BOOL)isActiveSectionForPerf {
    if (!self.view.window) return NO;
    if (BNAutomationValue(@"BN_OPEN_BVID").length > 0) return NO;
    NSString *mySection = (self.mode == BNHomeModeRecommend) ? @"home" : @"popular";
    NSString *autoSection = BNAutomationValue(@"BN_AUTO_SECTION");
    if (autoSection.length > 0 && ![autoSection isEqualToString:mySection]) {
        return NO;
    }
    if (self.navigationController && self.navigationController.topViewController != self.parentViewController &&
        self.navigationController.topViewController != self) {
        return NO;
    }
    return YES;
}

- (void)triggerScrollPerfIfReadyWithDelay:(NSTimeInterval)delay {
    NSString *perfVal = BNAutomationValue(@"BN_SCROLL_PERF");
    BOOL legacy = [perfVal isEqualToString:@"1"];
    BOOL ultraslow = [perfVal isEqualToString:@"ultraslow"];
    BOOL suite = [perfVal isEqualToString:@"suite"] || ultraslow;
    if (self.items.count < 8 || self.didRunScrollPerf || (!legacy && !suite)) {
        return;
    }
    if (BNAutomationValue(@"BN_OPEN_BVID").length > 0) return;
    NSString *mySection = (self.mode == BNHomeModeRecommend) ? @"home" : @"popular";
    NSString *autoSection = BNAutomationValue(@"BN_AUTO_SECTION");
    if (autoSection.length > 0 && ![autoSection isEqualToString:mySection]) {
        return;
    }
    self.didRunScrollPerf = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || ![self isActiveSectionForPerf]) return;
        if (suite) {
            [self.collectionView layoutIfNeeded];
            CGFloat originY = -self.collectionView.contentInset.top;
            if (ultraslow) {
                [self.collectionView setContentOffset:CGPointMake(0.0, originY + 100.125) animated:NO];
                CGFloat got = self.collectionView.contentOffset.y - originY;
                [self.collectionView setContentOffset:CGPointMake(0.0, originY) animated:NO];
                BNTrace(@"scroll_subpixel_probe req=100.125 got=%.4f scale=%.1f", got, [UIScreen mainScreen].scale);
            }
            CGFloat maxScrollable = MAX(0.0, self.collectionView.contentSize.height + self.collectionView.contentInset.bottom - CGRectGetHeight(self.collectionView.bounds));
            if (maxScrollable < 1200.0 && self.hasMore && !self.loading && !self.loadingMore && !self.scrollPerfPreloadedMore) {
                self.scrollPerfPreloadedMore = YES;
                [self loadMore];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) s2 = weakSelf;
                    if (!s2 || ![s2 isActiveSectionForPerf]) return;
                    s2.scrollPerfPendingModes = [[s2 resolvedScrollPerfModes] mutableCopy];
                    [s2 startNextScrollPerfSuiteMode];
                });
                return;
            }
            self.scrollPerfPendingModes = [[self resolvedScrollPerfModes] mutableCopy];
            [self startNextScrollPerfSuiteMode];
        } else {
            [self startScrollPerfBenchmark];
        }
    });
}

- (void)startNextScrollPerfSuiteMode {
    if (![self isActiveSectionForPerf] || self.scrollPerfLink || self.scrollPerfPendingModes.count == 0) return;
    NSString *modeName = self.scrollPerfPendingModes.firstObject;
    [self.scrollPerfPendingModes removeObjectAtIndex:0];

    [self.collectionView layoutIfNeeded];
    CGFloat originY = -self.collectionView.contentInset.top;
    [self.collectionView setContentOffset:CGPointMake(0.0, originY) animated:NO];
    CGFloat bottomOffsetY = MAX(originY, self.collectionView.contentSize.height + self.collectionView.contentInset.bottom - CGRectGetHeight(self.collectionView.bounds));
    CGFloat velocity = [BNHomeViewController velocityForScrollPerfMode:modeName];
    CGFloat maxCap = [modeName hasPrefix:@"us"] ? (velocity * 5.0) : 1800.0;
    CGFloat distance = MIN(maxCap, MAX(0.0, bottomOffsetY - originY));
    NSString *pageName = (self.mode == BNHomeModeRecommend) ? @"home" : @"popular";
    if (distance < 40.0) {
        BNTrace(@"perf_skip page=%@ mode=%@ max_offset=%.1f items=%lu",
                pageName, modeName, bottomOffsetY - originY, (unsigned long)self.items.count);
        if (self.scrollPerfPendingModes.count > 0) {
            [self startNextScrollPerfSuiteMode];
        }
        return;
    }

    self.scrollPerfSuiteActive = YES;
    self.scrollPerfModeName = modeName;
    self.scrollPerfVelocity = velocity;
    self.scrollPerfTargetDistance = distance;
    self.scrollPerfOriginY = originY;
    self.scrollPerfStartTs = 0.0;
    self.scrollPerfPrevTs = 0.0;
    self.scrollPerfDeltasMs = [NSMutableArray arrayWithCapacity:512];
    self.scrollPerfWorkMs = [NSMutableArray arrayWithCapacity:512];

    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(scrollPerfTick:)];
    link.preferredFramesPerSecond = 120;
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.scrollPerfLink = link;
}

- (void)startScrollPerfBenchmark {
    if (![self isActiveSectionForPerf] || self.scrollPerfLink || self.items.count < 8) return;
    [self.collectionView layoutIfNeeded];
    CGFloat maxOffsetY = self.collectionView.contentSize.height - CGRectGetHeight(self.collectionView.bounds);
    if (maxOffsetY < 60.0) {
        BNTrace(@"home scroll_perf_skip maxOffsetY=%.1f items=%lu", maxOffsetY, (unsigned long)self.items.count);
        return;
    }
    self.scrollPerfSuiteActive = NO;
    self.scrollPerfStartTs = 0.0;
    self.scrollPerfPrevTs = 0.0;
    self.scrollPerfOriginY = self.collectionView.contentOffset.y;
    self.scrollPerfDeltasMs = [NSMutableArray arrayWithCapacity:420];
    self.scrollPerfWorkMs = [NSMutableArray arrayWithCapacity:420];
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(scrollPerfTick:)];
    link.preferredFramesPerSecond = 120;
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.scrollPerfLink = link;
}

- (void)scrollPerfTick:(CADisplayLink *)link {
    CFTimeInterval ts = link.timestamp;
    if (self.scrollPerfStartTs <= 0.0) {
        self.scrollPerfStartTs = ts;
        self.scrollPerfPrevTs = ts;
        return;
    }
    double deltaMs = (ts - self.scrollPerfPrevTs) * 1000.0;
    self.scrollPerfPrevTs = ts;
    [self.scrollPerfDeltasMs addObject:@(deltaMs)];

    CFTimeInterval elapsed = ts - self.scrollPerfStartTs;
    const CFTimeInterval totalDuration = 3.0;
    BOOL done = self.scrollPerfSuiteActive
        ? ((CGFloat)(elapsed * self.scrollPerfVelocity) >= self.scrollPerfTargetDistance)
        : (elapsed >= totalDuration);
    if (done) {
        [link invalidate];
        self.scrollPerfLink = nil;
        [self.collectionView setContentOffset:CGPointMake(0.0, self.scrollPerfOriginY) animated:NO];

        NSArray<NSNumber *> *sorted = [self.scrollPerfDeltasMs sortedArrayUsingSelector:@selector(compare:)];
        NSUInteger n = sorted.count;
        double sumMs = 0.0;
        double maxMs = 0.0;
        NSInteger gt10 = 0;
        NSInteger gt16 = 0;
        for (NSNumber *num in sorted) {
            double v = num.doubleValue;
            sumMs += v;
            if (v > maxMs) maxMs = v;
            if (v > 10.5) gt10 += 1;
            if (v > 16.7) gt16 += 1;
        }
        double avgMs = n > 0 ? (sumMs / (double)n) : 0.0;
        double fps = (sumMs > 0.0 && n > 0) ? ((double)n * 1000.0 / sumMs) : 0.0;
        NSUInteger p95Idx = n > 0 ? MIN(n - 1, (NSUInteger)floor((double)(n - 1) * 0.95)) : 0;
        double p95Ms = n > 0 ? sorted[p95Idx].doubleValue : 0.0;

        double workSum = 0.0;
        double workMax = 0.0;
        for (NSNumber *w in self.scrollPerfWorkMs) {
            double wv = w.doubleValue;
            workSum += wv;
            if (wv > workMax) workMax = wv;
        }
        double workAvg = self.scrollPerfWorkMs.count > 0 ? (workSum / (double)self.scrollPerfWorkMs.count) : 0.0;

        if (self.scrollPerfSuiteActive) {
            NSString *pageName = (self.mode == BNHomeModeRecommend) ? @"home" : @"popular";
            BNTrace(@"perf_result page=%@ mode=%@ frames=%lu fps=%.1f avg_ms=%.2f p95_ms=%.2f max_ms=%.2f work_avg=%.2f work_max=%.2f gt10=%ld gt16=%ld",
                    pageName,
                    self.scrollPerfModeName ?: @"slow",
                    (unsigned long)n, fps, avgMs, p95Ms, maxMs, workAvg, workMax, (long)gt10, (long)gt16);
        } else {
            BNTrace(@"home scroll_perf dock=%ld bg=%ld blur=%d frames=%lu fps=%.1f avg_ms=%.2f p95_ms=%.2f max_ms=%.2f work_avg=%.2f work_max=%.2f gt10=%ld gt16=%ld",
                    (long)BNCurrentDockPosition(),
                    (long)[BNBackgroundManager sharedManager].mode,
                    [BNBackgroundManager sharedManager].blurEnabled ? 1 : 0,
                    (unsigned long)n, fps, avgMs, p95Ms, maxMs, workAvg, workMax, (long)gt10, (long)gt16);
        }
        self.scrollPerfDeltasMs = nil;
        self.scrollPerfWorkMs = nil;
        if (self.scrollPerfSuiteActive && self.scrollPerfPendingModes.count > 0) {
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf startNextScrollPerfSuiteMode];
            });
        }
        return;
    }

    CFTimeInterval t0 = CACurrentMediaTime();
    CGFloat offsetY = 0.0;
    if (self.scrollPerfSuiteActive) {
        CGFloat maxOffsetY = MAX(self.scrollPerfOriginY, self.collectionView.contentSize.height + self.collectionView.contentInset.bottom - CGRectGetHeight(self.collectionView.bounds));
        CGFloat traveled = (CGFloat)(elapsed * self.scrollPerfVelocity);
        offsetY = MIN(maxOffsetY, self.scrollPerfOriginY + traveled);
    } else {
        CGFloat maxOffsetY = MAX(0.0, self.collectionView.contentSize.height - CGRectGetHeight(self.collectionView.bounds));
        CGFloat amplitude = MAX(80.0, MIN(280.0, maxOffsetY - self.scrollPerfOriginY));
        double phase = 2.0 * M_PI * 2.0 * (elapsed / totalDuration);
        offsetY = self.scrollPerfOriginY + amplitude * (CGFloat)(0.5 * (1.0 - cos(phase)));
    }
    [self.collectionView setContentOffset:CGPointMake(0.0, offsetY) animated:NO];
    double workMs = (CACurrentMediaTime() - t0) * 1000.0;
    [self.scrollPerfWorkMs addObject:@(workMs)];
}

- (nullable UIViewController *)qaRootThemeHost {
    SEL toggleSel = NSSelectorFromString(@"dockDidToggleTheme:");
    UIViewController *cursor = self.parentViewController;
    while (cursor) {
        if ([cursor respondsToSelector:toggleSel]) {
            return cursor;
        }
        cursor = cursor.parentViewController;
    }
    UIViewController *root = self.view.window.rootViewController;
    if ([root respondsToSelector:toggleSel]) return root;
    if ([root isKindOfClass:[UINavigationController class]]) {
        UIViewController *first = [(UINavigationController *)root viewControllers].firstObject;
        if ([first respondsToSelector:toggleSel]) return first;
    }
    return nil;
}

- (void)triggerThemeScrollBenchIfReadyWithDelay:(NSTimeInterval)delay {
    NSString *benchVal = BNAutomationValue(@"BN_QA_THEME_SCROLL_BENCH");
    if (self.mode != BNHomeModeRecommend || self.items.count < 8 || self.didRunThemeBench || !benchVal.length) {
        return;
    }
    if (BNAutomationValue(@"BN_OPEN_BVID").length > 0) return;
    if (!([benchVal isEqualToString:@"1"] || [benchVal isEqualToString:@"dark"] || [benchVal isEqualToString:@"light"])) {
        return;
    }
    self.didRunThemeBench = YES;
    self.themeBenchEndMode = benchVal;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || ![self isActiveSectionForPerf] || self.themeBenchLink) return;
        [self.collectionView layoutIfNeeded];
        CGFloat originY = -self.collectionView.contentInset.top;
        CGFloat maxOffsetY = MAX(originY, self.collectionView.contentSize.height + self.collectionView.contentInset.bottom - CGRectGetHeight(self.collectionView.bounds));
        if (maxOffsetY - originY < 60.0) {
            BNTrace(@"theme_scroll_bench_skip max_offset=%.1f items=%lu", maxOffsetY - originY, (unsigned long)self.items.count);
            return;
        }
        BNBackgroundManager *bg = [BNBackgroundManager sharedManager];
        self.themeBenchOriginY = originY;
        self.themeBenchStartTs = 0.0;
        self.themeBenchPrevTs = 0.0;
        self.themeBenchNextToggleIdx = 0;
        self.themeBenchStartBakes = bg.qaBackdropBakeCount;
        self.themeBenchStartHits = bg.qaBackdropCacheHitCount;
        self.themeBenchDeltasMs = [NSMutableArray arrayWithCapacity:360];
        self.themeBenchToggleMs = [NSMutableArray arrayWithCapacity:8];
        self.themeBenchRootMs = [NSMutableArray arrayWithCapacity:8];
        self.themeBenchDockMs = [NSMutableArray arrayWithCapacity:8];
        self.themeBenchDockChromeMs = [NSMutableArray arrayWithCapacity:8];
        self.themeBenchDockStatusMs = [NSMutableArray arrayWithCapacity:8];
        self.themeBenchDockItemsMs = [NSMutableArray arrayWithCapacity:8];
        self.themeBenchHomeMs = [NSMutableArray arrayWithCapacity:8];

        CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(themeBenchTick:)];
        link.preferredFramesPerSecond = 120;
        [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        self.themeBenchLink = link;
    });
}

- (void)themeBenchTick:(CADisplayLink *)link {
    CFTimeInterval ts = link.timestamp;
    if (self.themeBenchStartTs <= 0.0) {
        self.themeBenchStartTs = ts;
        self.themeBenchPrevTs = ts;
        return;
    }
    double deltaMs = (ts - self.themeBenchPrevTs) * 1000.0;
    self.themeBenchPrevTs = ts;
    [self.themeBenchDeltasMs addObject:@(deltaMs)];

    CFTimeInterval elapsed = ts - self.themeBenchStartTs;
    const NSInteger totalToggles = 8;
    if (self.themeBenchNextToggleIdx < totalToggles &&
        elapsed >= (0.25 * (double)(self.themeBenchNextToggleIdx + 1))) {
        self.themeBenchNextToggleIdx += 1;
        UIViewController *root = [self qaRootThemeHost];
        SEL toggleSel = NSSelectorFromString(@"dockDidToggleTheme:");
        CFTimeInterval t0 = CACurrentMediaTime();
        if (root && [root respondsToSelector:toggleSel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [root performSelector:toggleSel withObject:nil];
#pragma clang diagnostic pop
        }
        double toggleMs = (CACurrentMediaTime() - t0) * 1000.0;
        [self.themeBenchToggleMs addObject:@(toggleMs)];
        double rootMs = root ? [[root valueForKey:@"qaLastApplyThemeMs"] doubleValue] : 0.0;
        id dockObj = root ? [root valueForKey:@"_dock"] : nil;
        double dockMs = dockObj ? [[dockObj valueForKey:@"qaLastApplyThemeMs"] doubleValue] : 0.0;
        double dockChromeMs = dockObj ? [[dockObj valueForKey:@"qaLastChromeMs"] doubleValue] : 0.0;
        double dockStatusMs = dockObj ? [[dockObj valueForKey:@"qaLastStatusMs"] doubleValue] : 0.0;
        double dockItemsMs = dockObj ? [[dockObj valueForKey:@"qaLastItemsMs"] doubleValue] : 0.0;
        [self.themeBenchRootMs addObject:@(rootMs)];
        [self.themeBenchDockMs addObject:@(dockMs)];
        [self.themeBenchDockChromeMs addObject:@(dockChromeMs)];
        [self.themeBenchDockStatusMs addObject:@(dockStatusMs)];
        [self.themeBenchDockItemsMs addObject:@(dockItemsMs)];
        [self.themeBenchHomeMs addObject:@(self.qaLastApplyThemeMs)];
    }

    const CFTimeInterval totalDuration = 2.6;
    if (elapsed >= totalDuration) {
        [link invalidate];
        self.themeBenchLink = nil;

        NSArray<NSNumber *> *sorted = [self.themeBenchDeltasMs sortedArrayUsingSelector:@selector(compare:)];
        NSUInteger n = sorted.count;
        double sumMs = 0.0;
        double maxMs = 0.0;
        NSInteger gt10 = 0;
        NSInteger gt16 = 0;
        for (NSNumber *num in sorted) {
            double v = num.doubleValue;
            sumMs += v;
            if (v > maxMs) maxMs = v;
            if (v > 10.5) gt10 += 1;
            if (v > 16.7) gt16 += 1;
        }
        double fps = (sumMs > 0.0 && n > 0) ? ((double)n * 1000.0 / sumMs) : 0.0;
        NSUInteger p95Idx = n > 0 ? MIN(n - 1, (NSUInteger)floor((double)(n - 1) * 0.95)) : 0;
        double p95Ms = n > 0 ? sorted[p95Idx].doubleValue : 0.0;

        double toggleSum = 0.0;
        double toggleMax = 0.0;
        for (NSNumber *t in self.themeBenchToggleMs) {
            double tv = t.doubleValue;
            toggleSum += tv;
            if (tv > toggleMax) toggleMax = tv;
        }
        double toggleAvg = self.themeBenchToggleMs.count > 0
            ? (toggleSum / (double)self.themeBenchToggleMs.count)
            : 0.0;
        double (^avgOf)(NSArray<NSNumber *> *) = ^double(NSArray<NSNumber *> *arr) {
            if (arr.count == 0) return 0.0;
            double s = 0.0;
            for (NSNumber *x in arr) s += x.doubleValue;
            return s / (double)arr.count;
        };
        double rootAvg = avgOf(self.themeBenchRootMs);
        double dockAvg = avgOf(self.themeBenchDockMs);
        double dockMax = 0.0;
        for (NSNumber *d in self.themeBenchDockMs) {
            if (d.doubleValue > dockMax) dockMax = d.doubleValue;
        }
        double dockChromeAvg = avgOf(self.themeBenchDockChromeMs);
        double dockStatusAvg = avgOf(self.themeBenchDockStatusMs);
        double dockItemsAvg = avgOf(self.themeBenchDockItemsMs);
        double homeAvg = avgOf(self.themeBenchHomeMs);
        BNBackgroundManager *bg = [BNBackgroundManager sharedManager];
        NSUInteger bakes = (bg.qaBackdropBakeCount >= self.themeBenchStartBakes)
            ? (bg.qaBackdropBakeCount - self.themeBenchStartBakes)
            : bg.qaBackdropBakeCount;
        NSUInteger hits = (bg.qaBackdropCacheHitCount >= self.themeBenchStartHits)
            ? (bg.qaBackdropCacheHitCount - self.themeBenchStartHits)
            : bg.qaBackdropCacheHitCount;

        BNTrace(@"theme_scroll_bench toggles=%lu toggle_avg_ms=%.2f toggle_max_ms=%.2f root_avg_ms=%.2f dock_avg_ms=%.2f dock_max_ms=%.2f dock_chrome_ms=%.2f dock_status_ms=%.2f dock_items_ms=%.2f home_avg_ms=%.2f fps=%.1f p95_ms=%.2f max_ms=%.2f gt10=%ld gt16=%ld bg_bakes=%lu bg_hits=%lu",
                (unsigned long)self.themeBenchToggleMs.count,
                toggleAvg, toggleMax, rootAvg, dockAvg, dockMax,
                dockChromeAvg, dockStatusAvg, dockItemsAvg, homeAvg,
                fps, p95Ms, maxMs,
                (long)gt10, (long)gt16,
                (unsigned long)bakes, (unsigned long)hits);

        UIViewController *root = [self qaRootThemeHost];
        SEL toggleSel = NSSelectorFromString(@"dockDidToggleTheme:");
        BOOL wantLight = [self.themeBenchEndMode isEqualToString:@"light"];
        BOOL wantDark = [self.themeBenchEndMode isEqualToString:@"dark"];
        if ((wantLight && [BNTheme sharedTheme].isDark) || (wantDark && ![BNTheme sharedTheme].isDark)) {
            if (root && [root respondsToSelector:toggleSel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [root performSelector:toggleSel withObject:nil];
#pragma clang diagnostic pop
            }
        }
        [self.collectionView setContentOffset:CGPointMake(0.0, self.themeBenchOriginY) animated:NO];
        BNTrace(@"theme_scroll_bench_done dark=%d mode=%@",
                [BNTheme sharedTheme].isDark ? 1 : 0, self.themeBenchEndMode ?: @"");
        self.themeBenchDeltasMs = nil;
        self.themeBenchToggleMs = nil;
        self.themeBenchRootMs = nil;
        self.themeBenchDockMs = nil;
        self.themeBenchDockChromeMs = nil;
        self.themeBenchDockStatusMs = nil;
        self.themeBenchDockItemsMs = nil;
        self.themeBenchHomeMs = nil;
        return;
    }

    CGFloat maxOffsetY = MAX(self.themeBenchOriginY, self.collectionView.contentSize.height + self.collectionView.contentInset.bottom - CGRectGetHeight(self.collectionView.bounds));
    CGFloat amplitude = MAX(60.0, MIN(900.0, maxOffsetY - self.themeBenchOriginY));
    double phase = 2.0 * M_PI * (elapsed / totalDuration);
    CGFloat offsetY = self.themeBenchOriginY + amplitude * (CGFloat)(0.5 * (1.0 - cos(phase)));
    [self.collectionView setContentOffset:CGPointMake(0.0, offsetY) animated:NO];
}
#endif

- (void)showEmpty {
    [self.stateView configureKind:BNStateKindEmpty
                           title:@"这里还没有内容"
                         message:@"稍后再来看看，或者回到推荐页。"
                      retryTitle:@"重新加载"];
    [self.stateView applyTheme];
    self.stateView.hidden = NO;
    __weak typeof(self) weakSelf = self;
    self.stateView.retryHandler = ^{ [weakSelf loadFirstPage]; };
}

- (void)showError:(NSString *)message {
    [self.stateView configureKind:BNStateKindError
                           title:@"内容没能加载出来"
                         message:message
                      retryTitle:@"重试"];
    [self.stateView applyTheme];
    self.stateView.hidden = NO;
    __weak typeof(self) weakSelf = self;
    self.stateView.retryHandler = ^{ [weakSelf loadFirstPage]; };
}

- (void)loadMore {
    if (self.loading || self.loadingMore || !self.hasMore || self.showSkeleton || self.items.count == 0) return;
    self.loadingMore = YES;
    self.footerRetry = NO;
    NSInteger generation = self.generation;
    [self updateFooter];
    __weak typeof(self) weakSelf = self;
    if (self.mode == BNHomeModeRecommend) {
        [[BNBiliClient sharedClient] fetchRecommendAtFreshIndex:self.freshIndex completion:^(BNApiPage *page, NSError *error) {
            [weakSelf handleMorePage:page error:error generation:generation];
        }];
    } else {
        [[BNBiliClient sharedClient] fetchPopularPage:self.page completion:^(BNApiPage *page, NSError *error) {
            [weakSelf handleMorePage:page error:error generation:generation];
        }];
    }
}

- (void)handleMorePage:(BNApiPage *)page error:(NSError *)error generation:(NSInteger)generation {
    if (generation != self.generation) return;
    self.loadingMore = NO;
    if (error || !page) {
        self.footerRetry = YES;
        [self updateFooter];
        BNShowToast(error.localizedDescription ?: @"加载更多失败", YES);
        return;
    }
    NSInteger oldCount = (NSInteger)self.items.count;
    NSMutableArray<BNVideo *> *merged = [self.items mutableCopy];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (BNVideo *video in self.items) {
        if (video.bvid.length) [seen addObject:video.bvid];
    }
    NSInteger added = 0;
    for (BNVideo *video in [self filterNotInterestedVideos:(page.videos ?: @[])]) {
        if (video.bvid.length && ![seen containsObject:video.bvid]) {
            [seen addObject:video.bvid];
            [merged addObject:video];
            added += 1;
        }
    }
    self.items = merged;
    self.hasMore = page.hasMore && added > 0;
    self.footerRetry = NO;
    if (self.mode == BNHomeModeRecommend) self.freshIndex += 1;
    self.page += 1;
    if (added > 0) {
        BOOL canInsertIncrementally = (self.collectionView.window != nil &&
                                       !self.showSkeleton &&
                                       [self.collectionView numberOfItemsInSection:0] == oldCount);
        if (canInsertIncrementally) {
            NSMutableArray<NSIndexPath *> *newPaths = [NSMutableArray arrayWithCapacity:(NSUInteger)added];
            for (NSInteger index = 0; index < added; index++) {
                [newPaths addObject:[NSIndexPath indexPathForItem:(oldCount + index) inSection:0]];
            }
            @try {
                [UIView performWithoutAnimation:^{
                    [self.collectionView insertItemsAtIndexPaths:newPaths];
                }];
            } @catch (NSException *exception) {
                [self.collectionView reloadData];
            }
        } else {
            [self.collectionView reloadData];
        }
    }
    [self updateFooter];
}

- (void)updateFooter {
    BNLoadMoreFooterState state = BNLoadMoreFooterStateIdle;
    if (self.loadingMore) state = BNLoadMoreFooterStateLoading;
    else if (self.footerRetry) state = BNLoadMoreFooterStateRetry;
    else if (!self.hasMore && self.items.count > 0) state = BNLoadMoreFooterStateEnd;
    [self.visibleFooter setState:state];
}

#pragma mark - Collection view

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return self.showSkeleton ? 8 : self.items.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    BNVideoCardCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"video" forIndexPath:indexPath];
    cell.cardStyle = (self.mode == BNHomeModeRecommend) ? BNVideoCardStyleRecommend : BNVideoCardStyleDefault;
    if (self.showSkeleton) {
        cell.notInterestedOverlayWillShowHandler = nil;
        cell.notInterestedHandler = nil;
        [cell setSkeleton:YES];
    } else if (indexPath.item < (NSInteger)self.items.count) {
        BNVideo *itemVideo = self.items[indexPath.item];
        __weak typeof(self) weakSelf = self;
        cell.notInterestedOverlayWillShowHandler = ^(BNVideoCardCell *targetCell) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if (strongSelf.activeNotInterestedCell && strongSelf.activeNotInterestedCell != targetCell) {
                [strongSelf.activeNotInterestedCell setNotInterestedOverlayVisible:NO animated:YES];
            }
            strongSelf.activeNotInterestedCell = targetCell;
        };
        cell.notInterestedHandler = ^(BNVideo *video) {
            [weakSelf handleNotInterestedVideo:video];
        };
        [cell configureWithVideo:itemVideo];
        if (self.activeNotInterestedCell == cell && !cell.isNotInterestedOverlayVisible) {
            self.activeNotInterestedCell = nil;
        }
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
    footer.retryHandler = ^{ [weakSelf loadMore]; };
    [footer applyTheme];
    [self updateFooter];
    return footer;
}

- (void)collectionView:(UICollectionView *)collectionView willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)indexPath {
    if ([cell isKindOfClass:[BNVideoCardCell class]]) {
        [(BNVideoCardCell *)cell applyTheme];
    }
    [self.prefetchTokens removeObjectForKey:indexPath];
    if (!self.showSkeleton && !self.footerRetry && indexPath.item >= (NSInteger)self.items.count - 10) {
        [self loadMore];
    }
}

- (void)collectionView:(UICollectionView *)collectionView prefetchItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    if (self.showSkeleton) return;
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (NSIndexPath *indexPath in indexPaths) {
        if (indexPath.section != 0 || indexPath.item < 0 || indexPath.item >= (NSInteger)self.items.count) continue;
        if (self.prefetchTokens[indexPath]) continue;
        BNVideo *video = self.items[indexPath.item];
        if (!video.cover.length) continue;
        id token = [loader prefetchImageAtURL:video.cover targetWidth:240];
        if (token) {
            self.prefetchTokens[indexPath] = token;
        }
    }
}

- (void)collectionView:(UICollectionView *)collectionView cancelPrefetchingForItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (NSIndexPath *indexPath in indexPaths) {
        id token = self.prefetchTokens[indexPath];
        if (token) {
            [loader cancelImageLoad:token];
            [self.prefetchTokens removeObjectForKey:indexPath];
        }
    }
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    (void)scrollView;
    [self dismissActiveNotInterestedOverlayAnimated:YES];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (self.suppressScrollLoadMore || self.loading || self.loadingMore || self.footerRetry || !self.hasMore || self.showSkeleton || self.items.count == 0) {
        return;
    }
    CGFloat contentHeight = scrollView.contentSize.height;
    CGFloat visibleHeight = CGRectGetHeight(scrollView.bounds);
    if (contentHeight <= 0 || visibleHeight <= 0) return;
    CGFloat remaining = contentHeight - (scrollView.contentOffset.y + visibleHeight);
    CGFloat threshold = MAX(900.0, visibleHeight * 1.4);
    if (remaining <= threshold) {
        [self loadMore];
    }
}

- (BOOL)collectionView:(UICollectionView *)collectionView shouldHighlightItemAtIndexPath:(NSIndexPath *)indexPath {
    return self.videoSelectionHandler != nil;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    if (self.activeNotInterestedCell && self.activeNotInterestedCell.isNotInterestedOverlayVisible) {
        [self dismissActiveNotInterestedOverlayAnimated:YES];
        return;
    }
    if (self.showSkeleton || indexPath.item >= (NSInteger)self.items.count) return;
    BNVideo *video = self.items[indexPath.item];
    if (self.videoSelectionHandler) self.videoSelectionHandler(video);
}

@end
