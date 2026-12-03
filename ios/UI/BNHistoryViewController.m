#import "BNHistoryViewController.h"
#import "BNTheme.h"
#import "BNBackgroundManager.h"
#import "BNComponents.h"
#import "BNImageLoader.h"
#import "BNBiliClient.h"
#import "BNPersonalModels.h"
#import "BNVideoCardCell.h"
#import "BNVideoGridLayout.h"
#import "BNAccountSession.h"
#import "BNAccountButton.h"
#import "BNTrace.h"
#import "BNAutomation.h"
#import "BNNavigationController.h"

static NSString * const BNHistoryGridModeKey = @"BNHistoryGridMode";

@interface BNHistorySection : NSObject
@property (nonatomic, copy) NSString *dateTitle;
@property (nonatomic, strong) NSMutableArray<BNHistoryItem *> *items;
@end

@implementation BNHistorySection
@end

@interface BNHistoryDateHeaderView : UICollectionReusableView
@property (nonatomic, strong) UILabel *titleLabel;
- (void)applyTheme;
@end

@implementation BNHistoryDateHeaderView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_titleLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_titleLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_titleLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor constant:2],
    ]];
    [self applyTheme];
    return self;
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.backgroundColor = UIColor.clearColor;
    self.titleLabel.font = [theme monospacedFont:BNTextRoleButton];
    self.titleLabel.textColor = [theme color:BNColorRoleTextSecondary];
}

@end

@interface BNHistoryHitButton : UIButton
@end

@implementation BNHistoryHitButton

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat dx = MIN(0.0, (CGRectGetWidth(self.bounds) - BNTouchTargetMin) * 0.5);
    CGFloat dy = MIN(0.0, (CGRectGetHeight(self.bounds) - BNTouchTargetMin) * 0.5);
    return CGRectContainsPoint(CGRectInset(self.bounds, dx, dy), point);
}

@end

@interface BNHistoryViewController () <UITableViewDataSource, UITableViewDelegate, UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDelegateFlowLayout, UICollectionViewDataSourcePrefetching, UITextFieldDelegate>
@property (nonatomic, strong, nullable) BNBackdropView *backdropView;
@property (nonatomic, strong) BNSubpageHeaderView *headerView;
@property (nonatomic, strong) UIView *trailingBar;
@property (nonatomic, strong) UIButton *clearButton;
@property (nonatomic, strong) BNIconButton *layoutToggleButton;
@property (nonatomic, strong) UIView *toolbarContainer;
@property (nonatomic, strong) UIView *toolbarView;
@property (nonatomic, strong) UIView *toolbarDivider;
@property (nonatomic, strong) BNFilterPillBar *filterBar;
@property (nonatomic, strong) UITextField *searchField;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) BNVideoGridLayout *gridLayout;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UIRefreshControl *gridRefreshControl;
@property (nonatomic, strong) BNStateView *stateView;
@property (nonatomic, strong) BNLoadMoreFooter *footer;
@property (nonatomic, weak) BNLoadMoreFooter *gridFooter;
@property (nonatomic, strong) NSMutableArray<BNHistoryItem *> *items;
@property (nonatomic, strong) NSMutableArray<BNHistorySection *> *sections;
@property (nonatomic, assign) NSInteger filterIndex;
@property (nonatomic, assign) BOOL gridMode;
@property (nonatomic, assign) BOOL needsListReload;
@property (nonatomic, assign) BOOL needsGridReload;
@property (nonatomic, assign) BOOL hasMore;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL loadingMore;
@property (nonatomic, assign) BOOL footerRetry;
@property (nonatomic, assign) BOOL didLoad;
@property (nonatomic, assign) NSInteger generation;
@property (nonatomic, assign) BOOL autotestOpened;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *prefetchTokens;
@property (nonatomic, strong) NSMutableDictionary<NSIndexPath *, id> *gridPrefetchTokens;
@property (nonatomic, strong) NSLayoutConstraint *headerFill;
@property (nonatomic, strong) NSLayoutConstraint *headerLeading;
@property (nonatomic, strong) NSLayoutConstraint *headerTrailing;
@property (nonatomic, strong) NSLayoutConstraint *toolbarFill;
@property (nonatomic, strong) NSLayoutConstraint *toolbarLeading;
@property (nonatomic, strong) NSLayoutConstraint *toolbarTrailing;
@property (nonatomic, strong) NSLayoutConstraint *toolbarContainerHeight;
@property (nonatomic, strong) NSLayoutConstraint *tableFill;
@property (nonatomic, strong) NSLayoutConstraint *tableLeading;
@property (nonatomic, strong) NSLayoutConstraint *tableTrailing;
@property (nonatomic, strong) NSLayoutConstraint *gridFill;
@property (nonatomic, strong) NSLayoutConstraint *gridLeading;
@property (nonatomic, strong) NSLayoutConstraint *gridTrailing;
@property (nonatomic, strong) NSLayoutConstraint *stateLeading;
@property (nonatomic, strong) NSLayoutConstraint *stateTrailing;
@property (nonatomic, strong) NSLayoutConstraint *clearButtonZeroWidth;
@property (nonatomic, strong) NSLayoutConstraint *wideSearchToClearGap;
@property (nonatomic, strong) NSLayoutConstraint *clearToToggleGap;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *wideHeaderTrailingConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *compactHeaderTrailingConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *toolbarRegularConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *toolbarCompactConstraints;
@property (nonatomic, assign) BOOL hasAppliedResponsiveMode;
@property (nonatomic, assign) BOOL wideHeaderInline;
@property (nonatomic, assign) BOOL compactToolbar;
@property (nonatomic, assign) BOOL toolbarCollapsed;
@property (nonatomic, assign) BOOL toolbarScrolledUnder;
@property (nonatomic, assign) CGFloat lastScrollY;
@property (nonatomic, assign) CGFloat lastKeyboardOverlap;
@property (nonatomic, assign) CGFloat lastHorizontalEdge;
@property (nonatomic, assign) CGFloat lastCollectionWidth;
@end

@implementation BNHistoryViewController

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (!self) return nil;
    _items = [NSMutableArray array];
    _sections = [NSMutableArray array];
    _prefetchTokens = [NSMutableDictionary dictionary];
    _gridPrefetchTokens = [NSMutableDictionary dictionary];
    _hasMore = YES;
    NSString *envLayout = BNAutomationValue(@"BN_HISTORY_LAYOUT");
    if ([envLayout isEqualToString:@"grid"] || [envLayout isEqualToString:@"card"]) {
        _gridMode = YES;
    } else if ([envLayout isEqualToString:@"list"]) {
        _gridMode = NO;
    } else {
        _gridMode = [[NSUserDefaults standardUserDefaults] boolForKey:BNHistoryGridModeKey];
    }
    self.title = @"观看历史";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];
    _backdropView = BNAttachBackdropToView(self.view);

    _headerView = [BNSubpageHeaderView new];
    _headerView.title = @"观看历史";
    __weak typeof(self) weakSelf = self;
    _headerView.backHandler = ^{ [weakSelf.navigationController popViewControllerAnimated:YES]; };

    _trailingBar = [UIView new];
    _trailingBar.translatesAutoresizingMaskIntoConstraints = NO;
    _clearButton = [BNHistoryHitButton buttonWithType:UIButtonTypeSystem];
    _clearButton.translatesAutoresizingMaskIntoConstraints = NO;
    _clearButton.contentEdgeInsets = UIEdgeInsetsMake(0, BNSpace12, 0, BNSpace12);
    _clearButton.layer.masksToBounds = YES;
    _clearButton.hidden = YES;
    [_clearButton setTitle:@"清空历史" forState:UIControlStateNormal];
    [_clearButton setContentCompressionResistancePriority:900 forAxis:UILayoutConstraintAxisHorizontal];
    [_clearButton setContentHuggingPriority:900 forAxis:UILayoutConstraintAxisHorizontal];
    [_clearButton addTarget:self action:@selector(confirmClearHistory) forControlEvents:UIControlEventTouchUpInside];
    [_trailingBar addSubview:_clearButton];

    _layoutToggleButton = [[BNIconButton alloc] initWithIcon:_gridMode ? @"list" : @"layout-grid" size:BNIconSizeRegular];
    _layoutToggleButton.accessibilityLabel = @"切换列表或卡片视图";
    [_layoutToggleButton setContentCompressionResistancePriority:900 forAxis:UILayoutConstraintAxisHorizontal];
    [_layoutToggleButton addTarget:self action:@selector(toggleLayoutMode) forControlEvents:UIControlEventTouchUpInside];
    [_trailingBar addSubview:_layoutToggleButton];

    _clearButtonZeroWidth = [_clearButton.widthAnchor constraintEqualToConstant:0.0];
    _clearButtonZeroWidth.active = YES;
    _clearToToggleGap = [_layoutToggleButton.leadingAnchor constraintEqualToAnchor:_clearButton.trailingAnchor constant:0.0];

    [NSLayoutConstraint activateConstraints:@[
        [_trailingBar.heightAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_clearButton.centerYAnchor constraintEqualToAnchor:_trailingBar.centerYAnchor],
        [_clearButton.heightAnchor constraintEqualToConstant:BNSpace32],
        _clearToToggleGap,
        [_layoutToggleButton.trailingAnchor constraintEqualToAnchor:_trailingBar.trailingAnchor],
        [_layoutToggleButton.centerYAnchor constraintEqualToAnchor:_trailingBar.centerYAnchor],
    ]];
    [_headerView setTrailingView:_trailingBar];
    [self.view addSubview:_headerView];

    _toolbarContainer = [UIView new];
    _toolbarContainer.translatesAutoresizingMaskIntoConstraints = NO;
    _toolbarContainer.clipsToBounds = YES;
    [self.view addSubview:_toolbarContainer];

    _toolbarView = [UIView new];
    _toolbarView.translatesAutoresizingMaskIntoConstraints = NO;
    [_toolbarContainer addSubview:_toolbarView];

    _toolbarDivider = [UIView new];
    _toolbarDivider.translatesAutoresizingMaskIntoConstraints = NO;
    _toolbarDivider.alpha = 0.0;
    [_toolbarView addSubview:_toolbarDivider];

    _filterBar = [[BNFilterPillBar alloc] initWithTitles:@[@"全部", @"继续观看", @"已看完"]];
    [_filterBar setContentCompressionResistancePriority:900 forAxis:UILayoutConstraintAxisHorizontal];
    [_filterBar setContentHuggingPriority:900 forAxis:UILayoutConstraintAxisHorizontal];
    _filterBar.selectionHandler = ^(NSInteger index) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.filterIndex = index;
        [self rebuildSections];
    };
    [_toolbarView addSubview:_filterBar];

    _searchField = [UITextField new];
    _searchField.translatesAutoresizingMaskIntoConstraints = NO;
    _searchField.borderStyle = UITextBorderStyleNone;
    _searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _searchField.returnKeyType = UIReturnKeySearch;
    _searchField.keyboardAppearance = [[BNTheme sharedTheme] keyboardAppearance];
    _searchField.delegate = self;
    UIView *leftPad = [[UIView alloc] initWithFrame:CGRectMake(0, 0, BNSpace32, BNSpace32)];
    UIImageView *searchIcon = [[UIImageView alloc] initWithFrame:CGRectMake(BNSpace8, BNSpace8, BNIconSizeSmall, BNIconSizeSmall)];
    searchIcon.contentMode = UIViewContentModeScaleAspectFit;
    searchIcon.tag = 901;
    [leftPad addSubview:searchIcon];
    _searchField.leftView = leftPad;
    _searchField.leftViewMode = UITextFieldViewModeAlways;
    [_searchField addTarget:self action:@selector(searchChanged) forControlEvents:UIControlEventEditingChanged];
    [_toolbarView addSubview:_searchField];

    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
    _tableView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableView.backgroundColor = UIColor.clearColor;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.alwaysBounceVertical = YES;
    _tableView.hidden = self.gridMode;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.rowHeight = 114;
    _tableView.estimatedRowHeight = 0;
    _tableView.estimatedSectionHeaderHeight = 0;
    _tableView.estimatedSectionFooterHeight = 0;
    _tableView.tableHeaderView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 1, 0.01)];
    _tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _tableView.contentInset = UIEdgeInsetsMake(BNSpace8, 0, BNSpace24, 0);
    [_tableView registerClass:BNVideoRowCell.class forCellReuseIdentifier:@"row"];
    BNInstallHorizontalSwipeGuardEx(_tableView, YES);
    [self.view insertSubview:_tableView belowSubview:_toolbarContainer];

    _refreshControl = [[UIRefreshControl alloc] init];
    [_refreshControl addTarget:self action:@selector(pulledToRefresh) forControlEvents:UIControlEventValueChanged];
    _tableView.refreshControl = _refreshControl;

    _footer = [[BNLoadMoreFooter alloc] initWithFrame:CGRectMake(0, 0, 1, 56)];
    _footer.hidden = YES;
    _tableView.tableFooterView = _footer;
    _footer.retryHandler = ^{ [weakSelf loadMore]; };

    _gridLayout = [BNVideoGridLayout new];
    _gridLayout.gap = BNLayoutGridGap;
    _gridLayout.lineGap = BNLayoutGridLineGap;
    _gridLayout.sectionInset = UIEdgeInsetsMake(BNSpace8, 0, BNSpace16, 0);
    _collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:_gridLayout];
    _collectionView.translatesAutoresizingMaskIntoConstraints = NO;
    _collectionView.backgroundColor = UIColor.clearColor;
    _collectionView.alwaysBounceVertical = YES;
    _collectionView.alwaysBounceHorizontal = NO;
    _collectionView.showsHorizontalScrollIndicator = NO;
    _collectionView.hidden = !self.gridMode;
    _collectionView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _collectionView.dataSource = self;
    _collectionView.delegate = self;
    _collectionView.prefetchDataSource = self;
    [_collectionView registerClass:BNVideoCardCell.class forCellWithReuseIdentifier:@"video"];
    [_collectionView registerClass:BNHistoryDateHeaderView.class
        forSupplementaryViewOfKind:UICollectionElementKindSectionHeader
               withReuseIdentifier:@"dateHeader"];
    [_collectionView registerClass:BNLoadMoreFooter.class
        forSupplementaryViewOfKind:UICollectionElementKindSectionFooter
               withReuseIdentifier:@"gridFooter"];
    BNInstallHorizontalSwipeGuard(_collectionView);
    [self.view insertSubview:_collectionView belowSubview:_toolbarContainer];

    _gridRefreshControl = [[UIRefreshControl alloc] init];
    [_gridRefreshControl addTarget:self action:@selector(pulledToRefresh) forControlEvents:UIControlEventValueChanged];
    _collectionView.refreshControl = _gridRefreshControl;

    _stateView = [BNStateView new];
    _stateView.hidden = YES;
    _stateView.retryHandler = ^{ [weakSelf retryTapped]; };
    [self.view addSubview:_stateView];

    _headerFill = [_headerView.widthAnchor constraintEqualToAnchor:self.view.widthAnchor constant:-BNLayoutEdgeWide * 2.0];
    _headerFill.priority = 750;
    _headerLeading = [_headerView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _headerTrailing = [_headerView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _toolbarFill = [_toolbarContainer.widthAnchor constraintEqualToAnchor:self.view.widthAnchor constant:-BNLayoutEdgeWide * 2.0];
    _toolbarFill.priority = 750;
    _toolbarLeading = [_toolbarContainer.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _toolbarTrailing = [_toolbarContainer.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _toolbarContainerHeight = [_toolbarContainer.heightAnchor constraintEqualToConstant:BNSpace32 + BNSpace16];
    _tableFill = [_tableView.widthAnchor constraintEqualToAnchor:self.view.widthAnchor constant:-BNLayoutEdgeWide * 2.0];
    _tableFill.priority = 750;
    _tableLeading = [_tableView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _tableTrailing = [_tableView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _gridFill = [_collectionView.widthAnchor constraintEqualToAnchor:self.view.widthAnchor constant:-BNLayoutEdgeWide * 2.0];
    _gridFill.priority = 750;
    _gridLeading = [_collectionView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _gridTrailing = [_collectionView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _stateLeading = [_stateView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _stateTrailing = [_stateView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _lastHorizontalEdge = BNLayoutEdgeWide;

    NSLayoutConstraint *wideSearchPreferred = [_searchField.widthAnchor constraintEqualToConstant:188.0];
    wideSearchPreferred.priority = 700;
    NSLayoutConstraint *wideSearchMin = [_searchField.widthAnchor constraintGreaterThanOrEqualToConstant:132.0];
    wideSearchMin.priority = 999;
    NSLayoutConstraint *wideSearchMax = [_searchField.widthAnchor constraintLessThanOrEqualToConstant:204.0];
    wideSearchMax.priority = 999;
    _wideSearchToClearGap = [_clearButton.leadingAnchor constraintEqualToAnchor:_searchField.trailingAnchor constant:BNSpace8];
    _wideHeaderTrailingConstraints = @[
        [_filterBar.leadingAnchor constraintEqualToAnchor:_trailingBar.leadingAnchor],
        [_filterBar.centerYAnchor constraintEqualToAnchor:_trailingBar.centerYAnchor],
        [_searchField.leadingAnchor constraintEqualToAnchor:_filterBar.trailingAnchor constant:BNSpace8],
        [_searchField.centerYAnchor constraintEqualToAnchor:_trailingBar.centerYAnchor],
        wideSearchPreferred,
        wideSearchMin,
        wideSearchMax,
        _wideSearchToClearGap,
    ];
    _compactHeaderTrailingConstraints = @[
        [_clearButton.leadingAnchor constraintEqualToAnchor:_trailingBar.leadingAnchor],
    ];

    _toolbarRegularConstraints = @[
        [_filterBar.leadingAnchor constraintEqualToAnchor:_toolbarView.leadingAnchor],
        [_filterBar.topAnchor constraintEqualToAnchor:_toolbarView.topAnchor constant:BNSpace8],
        [_searchField.trailingAnchor constraintEqualToAnchor:_toolbarView.trailingAnchor],
        [_searchField.topAnchor constraintEqualToAnchor:_toolbarView.topAnchor constant:BNSpace8],
        [_searchField.widthAnchor constraintEqualToConstant:240],
        [_searchField.leadingAnchor constraintGreaterThanOrEqualToAnchor:_filterBar.trailingAnchor constant:BNSpace12],
    ];
    _toolbarCompactConstraints = @[
        [_filterBar.topAnchor constraintEqualToAnchor:_toolbarView.topAnchor constant:BNSpace8],
        [_filterBar.leadingAnchor constraintEqualToAnchor:_toolbarView.leadingAnchor],
        [_filterBar.trailingAnchor constraintLessThanOrEqualToAnchor:_toolbarView.trailingAnchor],
        [_searchField.topAnchor constraintEqualToAnchor:_filterBar.bottomAnchor constant:BNSpace8],
        [_searchField.leadingAnchor constraintEqualToAnchor:_toolbarView.leadingAnchor],
        [_searchField.trailingAnchor constraintEqualToAnchor:_toolbarView.trailingAnchor],
    ];

    [NSLayoutConstraint activateConstraints:@[
        [_headerView.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:BNSpace8],
        [_headerView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_headerView.widthAnchor constraintLessThanOrEqualToConstant:920],
        _headerLeading,
        _headerTrailing,
        [_headerView.heightAnchor constraintEqualToConstant:52],
        _headerFill,

        [_filterBar.heightAnchor constraintEqualToConstant:BNSpace32],
        [_searchField.heightAnchor constraintEqualToConstant:BNSpace32],

        [_toolbarContainer.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor],
        [_toolbarContainer.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_toolbarContainer.widthAnchor constraintLessThanOrEqualToConstant:920],
        _toolbarLeading,
        _toolbarTrailing,
        _toolbarContainerHeight,
        _toolbarFill,

        [_toolbarView.topAnchor constraintEqualToAnchor:_toolbarContainer.topAnchor],
        [_toolbarView.leadingAnchor constraintEqualToAnchor:_toolbarContainer.leadingAnchor],
        [_toolbarView.trailingAnchor constraintEqualToAnchor:_toolbarContainer.trailingAnchor],
        [_toolbarView.bottomAnchor constraintEqualToAnchor:_toolbarContainer.bottomAnchor],

        [_toolbarDivider.leadingAnchor constraintEqualToAnchor:_toolbarView.leadingAnchor],
        [_toolbarDivider.trailingAnchor constraintEqualToAnchor:_toolbarView.trailingAnchor],
        [_toolbarDivider.bottomAnchor constraintEqualToAnchor:_toolbarView.bottomAnchor],
        [_toolbarDivider.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],

        [_tableView.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor],
        [_tableView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_tableView.widthAnchor constraintLessThanOrEqualToConstant:920],
        _tableLeading,
        _tableTrailing,
        [_tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        _tableFill,

        [_collectionView.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor],
        [_collectionView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_collectionView.widthAnchor constraintLessThanOrEqualToConstant:920],
        _gridLeading,
        _gridTrailing,
        [_collectionView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        _gridFill,

        [_stateView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_stateView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:20],
        [_stateView.widthAnchor constraintLessThanOrEqualToConstant:460],
        _stateLeading,
        _stateTrailing,
    ]];
    [self updateResponsiveLayoutForWidth:CGRectGetWidth(self.view.bounds)];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNBackgroundDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountChanged:) name:BNAccountDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [self applyTheme];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self cancelPrefetchTokens];
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.didLoad && !self.loading) [self loadFirstPage];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self cancelPrefetchTokens];
}

- (void)invalidateCollectionLayoutIfWidthChanged {
    CGFloat colWidth = CGRectGetWidth(self.collectionView.bounds);
    if (colWidth > 0.5 && fabs(colWidth - self.lastCollectionWidth) > 0.5) {
        self.lastCollectionWidth = colWidth;
        [self.gridLayout invalidateLayout];
    }
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    __weak typeof(self) weakSelf = self;
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self updateResponsiveLayoutForWidth:size.width];
        [self.gridLayout invalidateLayout];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self updateResponsiveLayoutForWidth:CGRectGetWidth(self.view.bounds)];
        [self invalidateCollectionLayoutIfWidthChanged];
    }];
}

- (CGFloat)compactToolbarAreaHeight {
    CGFloat contentH = self.compactToolbar ? (BNSpace32 * 2.0 + BNSpace8) : BNSpace32;
    return BNSpace8 + contentH + BNSpace8;
}

- (void)updateToolbarAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL hasBg = [BNBackgroundManager sharedManager].hasActiveBackground;
    BOOL useBacking = self.toolbarScrolledUnder || !hasBg;
    self.toolbarView.backgroundColor = useBacking
        ? [[theme color:BNColorRoleBackground] colorWithAlphaComponent:0.96]
        : UIColor.clearColor;
    self.toolbarDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    self.toolbarDivider.alpha = self.toolbarScrolledUnder ? 1.0 : 0.0;
}

- (void)updateScrollInsetsPreservingTop {
    CGFloat oldTableTop = self.tableView.contentInset.top;
    CGFloat oldGridTop = self.collectionView.contentInset.top;
    BOOL initialAttach = (self.view.window == nil || (!self.didLoad && self.items.count == 0));
    BOOL tableAtTop = initialAttach || (self.tableView.contentOffset.y + oldTableTop <= 2.0);
    BOOL gridAtTop = initialAttach || (self.collectionView.contentOffset.y + oldGridTop <= 2.0);

    CGFloat topPad = self.wideHeaderInline ? 0.0 : [self compactToolbarAreaHeight];
    CGFloat bottomPad = self.lastKeyboardOverlap > 0.0 ? (self.lastKeyboardOverlap + BNSpace8) : 0.0;
    CGFloat indicatorTop = (self.wideHeaderInline || self.toolbarCollapsed) ? 0.0 : topPad;

    self.tableView.contentInset = UIEdgeInsetsMake(self.wideHeaderInline ? BNSpace8 : topPad, 0.0, MAX(BNSpace24, bottomPad), 0.0);
    self.tableView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, bottomPad, 0.0);
    self.collectionView.contentInset = UIEdgeInsetsMake(topPad, 0.0, bottomPad, 0.0);
    self.collectionView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, bottomPad, 0.0);

    if (tableAtTop && (initialAttach || fabs(self.tableView.contentInset.top - oldTableTop) > 0.5)) {
        [self.tableView setContentOffset:CGPointMake(0.0, -self.tableView.contentInset.top) animated:NO];
    }
    if (gridAtTop && (initialAttach || fabs(self.collectionView.contentInset.top - oldGridTop) > 0.5)) {
        [self.collectionView setContentOffset:CGPointMake(0.0, -self.collectionView.contentInset.top) animated:NO];
    }
    UIScrollView *active = self.gridMode ? (UIScrollView *)self.collectionView : self.tableView;
    if (initialAttach || active.contentOffset.y + active.contentInset.top <= 2.0) {
        self.lastScrollY = -active.contentInset.top;
    }
}

- (void)setCompactToolbarCollapsed:(BOOL)collapsed animated:(BOOL)animated {
    if (self.wideHeaderInline || self.searchField.isFirstResponder || self.sections.count == 0) {
        collapsed = NO;
    }
    if (self.toolbarCollapsed == collapsed) return;
    self.toolbarCollapsed = collapsed;
    CGFloat slideH = [self compactToolbarAreaHeight];
    CGAffineTransform targetTransform = collapsed
        ? CGAffineTransformMakeTranslation(0.0, -slideH)
        : CGAffineTransformIdentity;
    CGFloat targetAlpha = collapsed ? 0.0 : 1.0;
    self.toolbarContainer.userInteractionEnabled = !collapsed;

    CGFloat topPad = self.wideHeaderInline ? 0.0 : slideH;
    CGFloat bottomPad = self.lastKeyboardOverlap > 0.0 ? (self.lastKeyboardOverlap + BNSpace8) : 0.0;
    CGFloat indicatorTop = (self.wideHeaderInline || collapsed) ? 0.0 : topPad;
    self.tableView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, bottomPad, 0.0);
    self.collectionView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, bottomPad, 0.0);

    if (animated && ![BNTheme sharedTheme].reduceMotion && self.view.window != nil) {
        [UIView animateWithDuration:BNMotionFade
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            self.toolbarView.transform = targetTransform;
            self.toolbarView.alpha = targetAlpha;
        } completion:nil];
    } else {
        [self.toolbarView.layer removeAllAnimations];
        self.toolbarView.transform = targetTransform;
        self.toolbarView.alpha = targetAlpha;
    }
}

- (void)updateResponsiveLayoutForWidth:(CGFloat)width {
    if (width <= 0.0) return;
    CGFloat edge = width < 420.0 ? BNLayoutEdgeCompact : BNLayoutEdgeWide;
    if (fabs(edge - self.lastHorizontalEdge) > 0.5) {
        self.lastHorizontalEdge = edge;
        self.headerLeading.constant = edge;
        self.headerTrailing.constant = -edge;
        self.headerFill.constant = -edge * 2.0;
        self.toolbarLeading.constant = edge;
        self.toolbarTrailing.constant = -edge;
        self.toolbarFill.constant = -edge * 2.0;
        self.tableLeading.constant = edge;
        self.tableTrailing.constant = -edge;
        self.tableFill.constant = -edge * 2.0;
        self.gridLeading.constant = edge;
        self.gridTrailing.constant = -edge;
        self.gridFill.constant = -edge * 2.0;
        self.stateLeading.constant = edge;
        self.stateTrailing.constant = -edge;
        [self.gridLayout invalidateLayout];
    }

    BOOL nextWideInline = (width >= 760.0);
    BOOL nextCompactToolbar = (!nextWideInline && width < 520.0);
    BOOL modeChanged = (!self.hasAppliedResponsiveMode || nextWideInline != self.wideHeaderInline);
    BOOL toolbarRowChanged = (!self.hasAppliedResponsiveMode || nextCompactToolbar != self.compactToolbar);

    if (modeChanged || toolbarRowChanged) {
        self.hasAppliedResponsiveMode = YES;
        self.wideHeaderInline = nextWideInline;
        self.compactToolbar = nextCompactToolbar;

        [NSLayoutConstraint deactivateConstraints:self.wideHeaderTrailingConstraints];
        [NSLayoutConstraint deactivateConstraints:self.compactHeaderTrailingConstraints];
        [NSLayoutConstraint deactivateConstraints:self.toolbarRegularConstraints];
        [NSLayoutConstraint deactivateConstraints:self.toolbarCompactConstraints];

        if (nextWideInline) {
            if (self.filterBar.superview != self.trailingBar) {
                [self.filterBar removeFromSuperview];
                [self.trailingBar addSubview:self.filterBar];
            }
            if (self.searchField.superview != self.trailingBar) {
                [self.searchField removeFromSuperview];
                [self.trailingBar addSubview:self.searchField];
            }
            [NSLayoutConstraint activateConstraints:self.wideHeaderTrailingConstraints];
            self.toolbarContainer.hidden = YES;
            self.toolbarContainer.userInteractionEnabled = NO;
            self.toolbarCollapsed = NO;
            self.toolbarScrolledUnder = NO;
            [self.toolbarView.layer removeAllAnimations];
            self.toolbarView.transform = CGAffineTransformIdentity;
            self.toolbarView.alpha = 1.0;
        } else {
            if (self.filterBar.superview != self.toolbarView) {
                [self.filterBar removeFromSuperview];
                [self.toolbarView addSubview:self.filterBar];
            }
            if (self.searchField.superview != self.toolbarView) {
                [self.searchField removeFromSuperview];
                [self.toolbarView addSubview:self.searchField];
            }
            [NSLayoutConstraint activateConstraints:self.compactHeaderTrailingConstraints];
            [NSLayoutConstraint activateConstraints:nextCompactToolbar ? self.toolbarCompactConstraints : self.toolbarRegularConstraints];
            CGFloat areaH = [self compactToolbarAreaHeight];
            self.toolbarContainerHeight.constant = areaH;
            self.toolbarContainer.hidden = NO;
            self.toolbarContainer.userInteractionEnabled = !self.toolbarCollapsed;
            if (self.toolbarCollapsed) {
                self.toolbarView.transform = CGAffineTransformMakeTranslation(0.0, -areaH);
                self.toolbarView.alpha = 0.0;
            } else {
                self.toolbarView.transform = CGAffineTransformIdentity;
                self.toolbarView.alpha = 1.0;
            }
        }
        [self updateHeaderActionSpacing];
        [self updateScrollInsetsPreservingTop];
        [self updateToolbarAppearance];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateResponsiveLayoutForWidth:CGRectGetWidth(self.view.bounds)];
    [self invalidateCollectionLayoutIfWidthChanged];
    self.searchField.layer.cornerRadius = CGRectGetHeight(self.searchField.bounds) / 2.0;
    BNUpdateTableFooter(self.tableView, self.footer, self.footer && !self.footer.hidden);
}

- (void)themeChanged:(NSNotification *)note {
    [self applyTheme];
}

- (void)accountChanged:(NSNotification *)note {
    if (![BNAccountSession sharedSession].loggedIn && self.didLoad) {
        self.didLoad = NO;
        [self.items removeAllObjects];
        [self.sections removeAllObjects];
        [self reloadActiveContentView];
        [self showLoginState];
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.view.backgroundColor = [theme color:BNColorRoleBackground];
    [self.backdropView refreshAppearance];
    BOOL hasBg = [BNBackgroundManager sharedManager].hasActiveBackground;
    BOOL solidOpaque = !hasBg;
    UIColor *colBg = solidOpaque ? [theme color:BNColorRoleBackground] : UIColor.clearColor;
    self.tableView.opaque = solidOpaque;
    self.tableView.backgroundColor = colBg;
    self.collectionView.opaque = solidOpaque;
    self.collectionView.backgroundColor = colBg;
    UIScrollViewIndicatorStyle indStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    self.tableView.indicatorStyle = indStyle;
    self.collectionView.indicatorStyle = indStyle;
    self.refreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    self.gridRefreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    self.searchField.backgroundColor = [theme color:BNColorRoleSurface];
    self.searchField.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    self.searchField.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
    self.searchField.font = [theme font:BNTextRoleMeta];
    self.searchField.textColor = [theme color:BNColorRoleTextPrimary];
    self.searchField.tintColor = [theme color:BNColorRoleAccent];
    self.searchField.keyboardAppearance = [theme keyboardAppearance];
    if (self.searchField.isFirstResponder) [self.searchField reloadInputViews];
    self.searchField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"搜索历史记录"
                                                                           attributes:@{
        NSForegroundColorAttributeName: [theme color:BNColorRoleTextTertiary],
        NSFontAttributeName: [theme font:BNTextRoleMeta],
    }];
    UIImageView *icon = [self.searchField.leftView viewWithTag:901];
    icon.image = [theme iconNamed:@"search" size:BNIconSizeSmall filled:NO];
    icon.tintColor = [theme color:BNColorRoleTextTertiary];
    [self.headerView applyTheme];
    [self.layoutToggleButton applyTheme];
    self.clearButton.titleLabel.font = [theme font:BNTextRoleButton];
    [self.clearButton setTitleColor:[theme color:BNColorRoleDanger] forState:UIControlStateNormal];
    self.clearButton.backgroundColor = [theme color:BNColorRoleControlFill];
    self.clearButton.layer.cornerRadius = [theme radius:BNRadiusControl];
    [self.filterBar applyTheme];
    [self updateToolbarAppearance];
    [self.stateView applyTheme];
    [self.footer applyTheme];
    [self.gridFooter applyTheme];
    for (BNVideoRowCell *cell in self.tableView.visibleCells) {
        if ([cell respondsToSelector:@selector(applyTheme)]) [cell applyTheme];
    }
    UIColor *cellSurface = solidOpaque ? [theme color:BNColorRoleBackground] : nil;
    for (UIView *sub in self.collectionView.subviews) {
        if (sub.hidden) continue;
        if ([sub isKindOfClass:[BNVideoCardCell class]]) {
            BNVideoCardCell *card = (BNVideoCardCell *)sub;
            card.surfaceBackgroundColor = cellSurface;
            [card applyTheme];
        }
    }
    for (UICollectionReusableView *header in [self.collectionView visibleSupplementaryViewsOfKind:UICollectionElementKindSectionHeader]) {
        if ([header isKindOfClass:BNHistoryDateHeaderView.class]) [(BNHistoryDateHeaderView *)header applyTheme];
    }
    [self reloadActiveContentView];
}

- (void)toggleLayoutMode {
    self.gridMode = !self.gridMode;
    [[NSUserDefaults standardUserDefaults] setBool:self.gridMode forKey:BNHistoryGridModeKey];
    self.tableView.hidden = self.gridMode;
    self.collectionView.hidden = !self.gridMode;
    self.layoutToggleButton.iconName = self.gridMode ? @"list" : @"layout-grid";
    if (self.gridMode) {
        [self invalidateCollectionLayoutIfWidthChanged];
        if (self.needsGridReload) {
            self.needsGridReload = NO;
            [self.collectionView reloadData];
        }
        self.lastScrollY = self.collectionView.contentOffset.y;
    } else {
        if (self.needsListReload) {
            self.needsListReload = NO;
            [self.tableView reloadData];
        }
        self.lastScrollY = self.tableView.contentOffset.y;
    }
    UIScrollView *active = self.gridMode ? (UIScrollView *)self.collectionView : self.tableView;
    if (active.contentOffset.y + active.contentInset.top <= 16.0) {
        [self setCompactToolbarCollapsed:NO animated:YES];
    }
    BNTrace(@"history layout_mode grid=%d", self.gridMode ? 1 : 0);
}

- (void)reloadActiveContentView {
    if (self.gridMode) {
        self.needsGridReload = NO;
        self.needsListReload = YES;
        [self.collectionView reloadData];
    } else {
        self.needsListReload = NO;
        self.needsGridReload = YES;
        [self.tableView reloadData];
    }
}

- (void)scrollToTop {
    [self setCompactToolbarCollapsed:NO animated:YES];
    UIScrollView *active = self.gridMode ? (UIScrollView *)self.collectionView : self.tableView;
    [active setContentOffset:CGPointMake(0, -active.contentInset.top) animated:YES];
    self.lastScrollY = -active.contentInset.top;
}

- (void)textFieldDidBeginEditing:(UITextField *)textField {
    if (textField == self.searchField) {
        [self setCompactToolbarCollapsed:NO animated:YES];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)keyboardChanged:(NSNotification *)note {
    CGRect rawFrame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect endInView = [self.view convertRect:rawFrame fromView:nil];
    CGRect intersection = CGRectIntersection(self.view.bounds, endInView);
    CGFloat overlap = CGRectIsNull(intersection) ? 0.0 : MAX(0.0, CGRectGetHeight(intersection));
    self.lastKeyboardOverlap = overlap;
    [self updateScrollInsetsPreservingTop];
}

- (void)searchChanged {
    [self rebuildSections];
    if (self.sections.count == 0) {
        [self setCompactToolbarCollapsed:NO animated:YES];
    }
}

- (void)pulledToRefresh {
    if (self.loading) {
        [self.refreshControl endRefreshing];
        [self.gridRefreshControl endRefreshing];
        return;
    }
    [self loadFirstPage];
}

- (BOOL)isItemCompleted:(BNHistoryItem *)item {
    return item.video.duration > 0 && item.progress >= item.video.duration - 2;
}

- (void)cancelPrefetchTokens {
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (id token in self.prefetchTokens.allValues) {
        [loader cancelImageLoad:token];
    }
    [self.prefetchTokens removeAllObjects];
    for (id token in self.gridPrefetchTokens.allValues) {
        [loader cancelImageLoad:token];
    }
    [self.gridPrefetchTokens removeAllObjects];
}

- (BOOL)itemMatchesCurrentFilter:(BNHistoryItem *)item {
    BOOL completed = [self isItemCompleted:item];
    if (self.filterIndex == 1 && completed) return NO;
    if (self.filterIndex == 2 && !completed) return NO;
    NSString *query = [[self.searchField.text ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    if (query.length) {
        NSString *title = (item.video.title ?: @"").lowercaseString;
        NSString *author = (item.video.author ?: @"").lowercaseString;
        if (![title containsString:query] && ![author containsString:query]) return NO;
    }
    return YES;
}

- (NSString *)sectionDayForItem:(BNHistoryItem *)item {
    NSString *day = item.viewedAt > 0 ? BNFormatDate(item.viewedAt) : @"";
    return day.length ? day : @"较早";
}

- (void)rebuildSections {
    [self.sections removeAllObjects];
    NSMutableDictionary<NSString *, BNHistorySection *> *map = [NSMutableDictionary dictionary];
    NSMutableArray<BNHistorySection *> *ordered = [NSMutableArray array];
    for (BNHistoryItem *item in self.items) {
        if (![self itemMatchesCurrentFilter:item]) continue;
        NSString *day = [self sectionDayForItem:item];
        BNHistorySection *section = map[day];
        if (!section) {
            section = [BNHistorySection new];
            section.dateTitle = day;
            section.items = [NSMutableArray array];
            map[day] = section;
            [ordered addObject:section];
        }
        [section.items addObject:item];
    }
    [self.sections addObjectsFromArray:ordered];
    [self reloadActiveContentView];
    [self updateHeader];
    if (self.didLoad && self.sections.count == 0 && self.items.count > 0) {
        [self.stateView configureKind:BNStateKindEmpty
                                title:@"没有匹配的记录"
                              message:@"可以切换筛选条件或清空关键词。"
                           retryTitle:@""];
        self.stateView.hidden = NO;
    } else if (self.items.count > 0) {
        self.stateView.hidden = YES;
    }
}

- (void)loadFirstPage {
    if (self.loading) return;
    if (![BNAccountSession sharedSession].loggedIn) {
        [self showLoginState];
        return;
    }
    [self cancelPrefetchTokens];
    self.generation += 1;
    NSInteger generation = self.generation;
    self.loading = YES;
    self.loadingMore = NO;
    self.footerRetry = NO;
    self.hasMore = YES;
    self.stateView.hidden = YES;
    [self.items removeAllObjects];
    [self.sections removeAllObjects];
    [self reloadActiveContentView];
    [self updateFooter];
    [[BNBiliClient sharedClient] resetWatchHistory];
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] loadNextHistoryPageWithCompletion:^(BNHistoryPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.generation) return;
        self.loading = NO;
        [self.refreshControl endRefreshing];
        [self.gridRefreshControl endRefreshing];
        if (error || !page) {
            if (self.items.count == 0) [self showError:error.localizedDescription];
            else BNShowToast(error.localizedDescription ?: @"刷新失败", YES);
            [self updateFooter];
            BNTrace(@"history first_error message=%@", error.localizedDescription ?: @"");
            return;
        }
        self.didLoad = YES;
        [self.items addObjectsFromArray:page.items];
        self.hasMore = page.hasMore;
        [self rebuildSections];
        [self updateFooter];
        if (self.items.count == 0) [self showEmpty];
        BNTrace(@"history page n=%lu more=%d grid=%d",
                (unsigned long)self.items.count, self.hasMore, self.gridMode ? 1 : 0);
        if (!self.autotestOpened && [BNAutomationAction(@"BN_HISTORY_OPEN_FIRST") isEqualToString:@"1"] && self.items.count > 0) {
            self.autotestOpened = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || self.items.count == 0) return;
                BNVideo *video = self.items.firstObject.video;
                BNTrace(@"history autotest_open bvid=%@ resume=%ld", video.bvid, (long)video.resumeSeconds);
                if (self.videoSelectionHandler) self.videoSelectionHandler(video);
            });
        }
        if ([BNAutomationAction(@"BN_HISTORY_SCROLL") isEqualToString:@"bottom"]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                UIScrollView *active = self.gridMode ? (UIScrollView *)self.collectionView : self.tableView;
                [active layoutIfNeeded];
                CGFloat bottom = MAX(0, active.contentSize.height - CGRectGetHeight(active.bounds));
                [active setContentOffset:CGPointMake(0, bottom) animated:NO];
                [self loadMore];
            });
        }
    }];
}

- (void)loadMore {
    if (self.loading || self.loadingMore || !self.hasMore || self.items.count == 0) return;
    self.loadingMore = YES;
    self.footerRetry = NO;
    [self updateFooter];
    NSInteger generation = self.generation;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] loadNextHistoryPageWithCompletion:^(BNHistoryPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.generation) return;
        self.loadingMore = NO;
        if (error || !page) {
            self.footerRetry = YES;
            [self updateFooter];
            BNTrace(@"history more_error message=%@", error.localizedDescription ?: @"");
            BNShowToast(error.localizedDescription ?: @"历史加载失败", YES);
            return;
        }
        NSMutableSet *seen = [NSMutableSet set];
        for (BNHistoryItem *item in self.items) if (item.video.bvid.length) [seen addObject:item.video.bvid];
        NSMutableArray<BNHistoryItem *> *addedItems = [NSMutableArray array];
        for (BNHistoryItem *item in page.items) {
            if ([seen containsObject:item.video.bvid]) continue;
            if (item.video.bvid.length) [seen addObject:item.video.bvid];
            [self.items addObject:item];
            [addedItems addObject:item];
        }
        self.hasMore = page.hasMore && addedItems.count > 0;
        BNTrace(@"history more n=%lu added=%lu has_more=%d",
                (unsigned long)self.items.count, (unsigned long)addedItems.count, self.hasMore);
        [self appendLoadedItemsIncrementally:addedItems];
        [self updateFooter];
    }];
}

- (void)appendLoadedItemsIncrementally:(NSArray<BNHistoryItem *> *)addedItems {
    if (addedItems.count == 0) return;
    NSMutableArray<BNHistoryItem *> *filtered = [NSMutableArray array];
    for (BNHistoryItem *item in addedItems) {
        if ([self itemMatchesCurrentFilter:item]) [filtered addObject:item];
    }
    if (filtered.count == 0) {
        [self updateHeader];
        return;
    }

    NSUInteger oldSectionCount = self.sections.count;
    BOOL listActive = (!self.gridMode && self.tableView.window != nil && !self.tableView.hidden &&
                       oldSectionCount > 0 && [self.tableView numberOfSections] == (NSInteger)oldSectionCount);
    BOOL gridActive = (self.gridMode && self.collectionView.window != nil && !self.collectionView.hidden &&
                       oldSectionCount > 0 && [self.collectionView numberOfSections] == (NSInteger)oldSectionCount);
    if (!listActive && !gridActive) {
        [self rebuildSections];
        return;
    }

    NSMutableSet<NSString *> *earlierDays = [NSMutableSet set];
    for (NSUInteger s = 0; s + 1 < oldSectionCount; s++) {
        if (self.sections[s].dateTitle.length) [earlierDays addObject:self.sections[s].dateTitle];
    }
    for (BNHistoryItem *item in filtered) {
        if ([earlierDays containsObject:[self sectionDayForItem:item]]) {
            [self rebuildSections];
            return;
        }
    }

    NSInteger lastSectionIndex = (NSInteger)oldSectionCount - 1;
    BNHistorySection *lastSection = self.sections.lastObject;
    NSInteger oldLastRows = (NSInteger)lastSection.items.count;
    NSInteger visibleLastCount = listActive
        ? [self.tableView numberOfRowsInSection:lastSectionIndex]
        : [self.collectionView numberOfItemsInSection:lastSectionIndex];
    if (visibleLastCount != oldLastRows) {
        [self rebuildSections];
        return;
    }

    NSMutableArray<NSIndexPath *> *insertedPaths = [NSMutableArray array];
    NSMutableIndexSet *insertedSections = [NSMutableIndexSet indexSet];
    for (BNHistoryItem *item in filtered) {
        NSString *day = [self sectionDayForItem:item];
        BNHistorySection *tail = self.sections.lastObject;
        if (tail && [tail.dateTitle isEqualToString:day]) {
            NSInteger row = (NSInteger)tail.items.count;
            [tail.items addObject:item];
            if ((NSInteger)(self.sections.count - 1) == lastSectionIndex) {
                [insertedPaths addObject:[NSIndexPath indexPathForRow:row inSection:lastSectionIndex]];
            }
        } else {
            BNHistorySection *section = [BNHistorySection new];
            section.dateTitle = day;
            section.items = [NSMutableArray arrayWithObject:item];
            [self.sections addObject:section];
            [insertedSections addIndex:self.sections.count - 1];
        }
    }

    [UIView performWithoutAnimation:^{
        @try {
            if (listActive) {
                self.needsGridReload = YES;
                [self.tableView beginUpdates];
                if (insertedPaths.count > 0) {
                    [self.tableView insertRowsAtIndexPaths:insertedPaths withRowAnimation:UITableViewRowAnimationNone];
                }
                if (insertedSections.count > 0) {
                    [self.tableView insertSections:insertedSections withRowAnimation:UITableViewRowAnimationNone];
                }
                [self.tableView endUpdates];
            } else {
                self.needsListReload = YES;
                [self.collectionView performBatchUpdates:^{
                    if (insertedPaths.count > 0) {
                        [self.collectionView insertItemsAtIndexPaths:insertedPaths];
                    }
                    if (insertedSections.count > 0) {
                        [self.collectionView insertSections:insertedSections];
                    }
                } completion:nil];
            }
        } @catch (NSException *exception) {
            BNTrace(@"history insert_fallback reason=%@", exception.reason ?: @"");
            [self rebuildSections];
        }
    }];
    [self updateHeader];
    self.stateView.hidden = YES;
}

- (void)retryTapped {
    if (![BNAccountSession sharedSession].loggedIn) {
        [self presentLogin];
        return;
    }
    [self loadFirstPage];
}

- (void)presentLogin {
    __weak typeof(self) weakSelf = self;
    BNPresentAccountPanel(self, ^(BOOL loggedIn) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (loggedIn) [self loadFirstPage];
        else [self showLoginState];
    });
}

- (void)showLoginState {
    [self.stateView configureKind:BNStateKindEmpty
                           title:@"登录后查看观看历史"
                         message:@"播放过的视频会出现在这里，并保留上次看到的位置。"
                      retryTitle:@"登录"];
    self.stateView.hidden = NO;
    [self updateHeader];
}

- (void)showEmpty {
    [self.stateView configureKind:BNStateKindEmpty
                           title:@"还没有观看记录"
                         message:@"播放任意视频后，进度会同步到这里。"
                      retryTitle:@"重新加载"];
    self.stateView.hidden = NO;
}

- (void)showError:(NSString *)message {
    [self.stateView configureKind:BNStateKindError
                           title:@"观看历史没能加载出来"
                         message:message.length ? message : @"请检查网络后重试"
                      retryTitle:@"重试"];
    self.stateView.hidden = NO;
}

- (void)updateHeaderActionSpacing {
    BOOL hideClear = self.clearButton.hidden;
    self.clearButtonZeroWidth.active = hideClear;
    self.clearToToggleGap.constant = hideClear ? 0.0 : BNSpace4;
    self.wideSearchToClearGap.constant = BNSpace8;
}

- (void)updateHeader {
    self.headerView.detail = self.items.count ? [NSString stringWithFormat:@"%lu 条", (unsigned long)self.items.count] : @"";
    self.clearButton.hidden = (self.items.count == 0 || ![BNAccountSession sharedSession].loggedIn);
    [self updateHeaderActionSpacing];
}

- (BNLoadMoreFooterState)currentFooterState {
    if (self.loadingMore) return BNLoadMoreFooterStateLoading;
    if (self.footerRetry) return BNLoadMoreFooterStateRetry;
    if (!self.hasMore && self.items.count > 0) return BNLoadMoreFooterStateEnd;
    return BNLoadMoreFooterStateIdle;
}

- (void)updateFooter {
    BNLoadMoreFooterState state = [self currentFooterState];
    BNUpdateTableFooter(self.tableView, self.footer, state != BNLoadMoreFooterStateIdle);
    [self.footer setState:state];
    [self.gridFooter setState:state];
}

#pragma mark - Actions

- (void)confirmDeleteItem:(BNHistoryItem *)item {
    NSString *title = item.video.title.length ? item.video.title : @"该视频";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"删除这条历史记录？"
                                                                   message:title
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [weakSelf deleteHistoryItem:item];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)deleteHistoryItem:(BNHistoryItem *)item {
    NSString *kid = item.kid.length ? item.kid : (item.video.aid > 0 ? [NSString stringWithFormat:@"archive_%lld", item.video.aid] : @"");
    if (!kid.length) {
        BNShowToastInView(self.view, @"该记录缺少可删除的标识", YES);
        return;
    }
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] deleteHistoryWithKid:kid completion:^(BOOL success, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (!success) {
            BNShowToastInView(self.view, error.localizedDescription ?: @"删除历史记录失败", YES);
            return;
        }
        [self.items removeObject:item];
        [self rebuildSections];
        if (self.items.count == 0) {
            [self showEmpty];
        }
        [self updateFooter];
        BNShowToastInView(self.view, @"已删除历史记录", NO);
    }];
}

- (void)confirmClearHistory {
    if (self.items.count == 0) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"清空全部观看历史？"
                                                                   message:@"清空后不可恢复，确定要继续吗？"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [weakSelf clearAllHistory];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)clearAllHistory {
    self.clearButton.enabled = NO;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] clearHistoryWithCompletion:^(BOOL success, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.clearButton.enabled = YES;
        if (!success) {
            BNShowToastInView(self.view, error.localizedDescription ?: @"清空历史失败", YES);
            return;
        }
        [self.items removeAllObjects];
        [self.sections removeAllObjects];
        self.hasMore = NO;
        [self reloadActiveContentView];
        [self updateHeader];
        [self updateFooter];
        [self showEmpty];
        BNShowToastInView(self.view, @"已清空观看历史", NO);
    }];
}

#pragma mark - Table (List Mode)

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.sections[section].items.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return 32;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return 4.0;
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    return [UIView new];
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    BNTheme *theme = [BNTheme sharedTheme];
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CGRectGetWidth(tableView.bounds), 32)];
    header.backgroundColor = UIColor.clearColor;
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 6, CGRectGetWidth(tableView.bounds), 22)];
    label.font = [theme monospacedFont:BNTextRoleButton];
    label.textColor = [theme color:BNColorRoleTextSecondary];
    label.text = self.sections[section].dateTitle;
    [header addSubview:label];
    return header;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BNVideoRowCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row" forIndexPath:indexPath];
    BNHistoryItem *item = self.sections[indexPath.section].items[indexPath.row];
    BNVideo *video = item.video;
    NSMutableArray *meta = [NSMutableArray array];
    if (video.author.length) [meta addObject:video.author];
    if (video.playCount > 0) [meta addObject:[NSString stringWithFormat:@"%@ 播放", BNFormatCount(video.playCount)]];
    if (item.part.length && ![item.part isEqualToString:video.title]) [meta addObject:item.part];
    [cell configureWithVideo:video
                        meta:[meta componentsJoinedByString:@" · "]
                trailingText:BNFormatDateTime(item.viewedAt)
           primaryActionTitle:nil];
    [cell configureProgressSeconds:item.progress
                          duration:video.duration
                         completed:[self isItemCompleted:item]
                              show:YES];
    __weak typeof(self) weakSelf = self;
    cell.removeHandler = ^{ [weakSelf confirmDeleteItem:item]; };
    [cell applyTheme];
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section < (NSInteger)self.sections.count && indexPath.row < (NSInteger)self.sections[indexPath.section].items.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)indexPath {
    return @"删除";
}

- (void)tableView:(UITableView *)tableView
commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    if (indexPath.section >= (NSInteger)self.sections.count) return;
    NSArray<BNHistoryItem *> *sectionItems = self.sections[indexPath.section].items;
    if (indexPath.row >= (NSInteger)sectionItems.count) return;
    [self deleteHistoryItem:sectionItems[indexPath.row]];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.sections.count == 0) return;
    NSInteger sec = indexPath.section;
    NSInteger row = indexPath.row + 1;
    NSInteger prefetched = 0;
    if (self.prefetchTokens.count > 36) [self cancelPrefetchTokens];
    while (prefetched < 3 && sec < (NSInteger)self.sections.count) {
        NSArray<BNHistoryItem *> *secItems = self.sections[sec].items;
        while (prefetched < 3 && row < (NSInteger)secItems.count) {
            NSString *url = secItems[row].video.cover;
            if (url.length && !self.prefetchTokens[url]) {
                id token = [[BNImageLoader sharedLoader] prefetchImageAtURL:url targetWidth:320];
                if (token) self.prefetchTokens[url] = token;
            }
            prefetched += 1;
            row += 1;
        }
        sec += 1;
        row = 0;
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    BNVideo *video = self.sections[indexPath.section].items[indexPath.row].video;
    if (self.videoSelectionHandler) self.videoSelectionHandler(video);
}

#pragma mark - Collection (Card Mode)

- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView *)collectionView {
    return (NSInteger)self.sections.count;
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    if (section < 0 || section >= (NSInteger)self.sections.count) return 0;
    return (NSInteger)self.sections[section].items.count;
}

- (CGSize)collectionView:(UICollectionView *)collectionView
                  layout:(UICollectionViewLayout *)collectionViewLayout
referenceSizeForHeaderInSection:(NSInteger)section {
    CGFloat w = CGRectGetWidth(collectionView.bounds);
    return (w > 0 && self.sections.count > 0) ? CGSizeMake(w, 34.0) : CGSizeZero;
}

- (CGSize)collectionView:(UICollectionView *)collectionView
                  layout:(UICollectionViewLayout *)collectionViewLayout
referenceSizeForFooterInSection:(NSInteger)section {
    if (section != (NSInteger)self.sections.count - 1) return CGSizeZero;
    if ([self currentFooterState] == BNLoadMoreFooterStateIdle) return CGSizeZero;
    CGFloat w = CGRectGetWidth(collectionView.bounds);
    return (w > 0) ? CGSizeMake(w, 56.0) : CGSizeZero;
}

- (UICollectionReusableView *)collectionView:(UICollectionView *)collectionView
           viewForSupplementaryElementOfKind:(NSString *)kind
                                 atIndexPath:(NSIndexPath *)indexPath {
    if ([kind isEqualToString:UICollectionElementKindSectionHeader]) {
        BNHistoryDateHeaderView *header = [collectionView dequeueReusableSupplementaryViewOfKind:kind
                                                                             withReuseIdentifier:@"dateHeader"
                                                                                    forIndexPath:indexPath];
        if (indexPath.section < (NSInteger)self.sections.count) {
            header.titleLabel.text = self.sections[indexPath.section].dateTitle;
        } else {
            header.titleLabel.text = @"";
        }
        [header applyTheme];
        return header;
    }
    BNLoadMoreFooter *footer = [collectionView dequeueReusableSupplementaryViewOfKind:kind
                                                                  withReuseIdentifier:@"gridFooter"
                                                                         forIndexPath:indexPath];
    self.gridFooter = footer;
    __weak typeof(self) weakSelf = self;
    footer.retryHandler = ^{ [weakSelf loadMore]; };
    [footer applyTheme];
    [footer setState:[self currentFooterState]];
    return footer;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    BNVideoCardCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"video" forIndexPath:indexPath];
    BOOL solidOpaque = ![BNBackgroundManager sharedManager].hasActiveBackground;
    cell.surfaceBackgroundColor = solidOpaque ? [[BNTheme sharedTheme] color:BNColorRoleBackground] : nil;
    BNHistoryItem *item = self.sections[indexPath.section].items[indexPath.item];
    BNVideo *video = item.video;
    BOOL completed = [self isItemCompleted:item];
    double frac = 0.0;
    if (completed) {
        frac = 1.0;
    } else if (video.duration > 0 && item.progress > 0) {
        frac = MIN(1.0, (double)item.progress / (double)video.duration);
    }
    [cell configureWithVideo:video status:(completed ? @"已看完" : nil) progress:frac];
    __weak typeof(self) weakSelf = self;
    [cell setRemoveHandler:^(BNVideo *targetVideo) {
        (void)targetVideo;
        [weakSelf confirmDeleteItem:item];
    }];
    [cell applyTheme];
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)indexPath {
    if (collectionView != self.collectionView || self.sections.count == 0) return;
    if ([cell isKindOfClass:[BNVideoCardCell class]]) [(BNVideoCardCell *)cell applyTheme];
    if (indexPath.section == (NSInteger)self.sections.count - 1 &&
        indexPath.item >= MAX(0, (NSInteger)self.sections[indexPath.section].items.count - 8)) {
        [self loadMore];
    }
}

- (void)collectionView:(UICollectionView *)collectionView prefetchItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    if (collectionView != self.collectionView) return;
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (NSIndexPath *indexPath in indexPaths) {
        if (indexPath.section >= (NSInteger)self.sections.count) continue;
        NSArray<BNHistoryItem *> *secItems = self.sections[indexPath.section].items;
        if (indexPath.item < 0 || indexPath.item >= (NSInteger)secItems.count) continue;
        if (self.gridPrefetchTokens[indexPath]) continue;
        NSString *cover = secItems[indexPath.item].video.cover;
        if (!cover.length) continue;
        id token = [loader prefetchImageAtURL:cover targetWidth:240];
        if (token) self.gridPrefetchTokens[indexPath] = token;
    }
}

- (void)collectionView:(UICollectionView *)collectionView cancelPrefetchingForItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    if (collectionView != self.collectionView) return;
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (NSIndexPath *indexPath in indexPaths) {
        id token = self.gridPrefetchTokens[indexPath];
        if (token) {
            [loader cancelImageLoad:token];
            [self.gridPrefetchTokens removeObjectForKey:indexPath];
        }
    }
}

- (BOOL)collectionView:(UICollectionView *)collectionView shouldHighlightItemAtIndexPath:(NSIndexPath *)indexPath {
    return self.videoSelectionHandler != nil;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= (NSInteger)self.sections.count) return;
    NSArray<BNHistoryItem *> *secItems = self.sections[indexPath.section].items;
    if (indexPath.item >= (NSInteger)secItems.count) return;
    BNVideo *video = secItems[indexPath.item].video;
    if (self.videoSelectionHandler) self.videoSelectionHandler(video);
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    BOOL isActive = (scrollView == self.tableView && !self.gridMode) ||
                    (scrollView == self.collectionView && self.gridMode);
    if (!isActive) return;
    self.lastScrollY = scrollView.contentOffset.y;
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    BOOL isActive = (scrollView == self.tableView && !self.gridMode) ||
                    (scrollView == self.collectionView && self.gridMode);
    if (!isActive) return;
    CGFloat viewHeight = CGRectGetHeight(scrollView.bounds);
    if (viewHeight <= 0 || scrollView.contentSize.height <= 0) return;

    if (!self.wideHeaderInline) {
        CGFloat offsetY = scrollView.contentOffset.y;
        CGFloat topInset = scrollView.contentInset.top;
        BOOL scrolledUnder = (offsetY + topInset > 4.0);
        if (scrolledUnder != self.toolbarScrolledUnder) {
            self.toolbarScrolledUnder = scrolledUnder;
            [self updateToolbarAppearance];
        }
        if (self.searchField.isFirstResponder || self.sections.count == 0) {
            [self setCompactToolbarCollapsed:NO animated:YES];
        } else {
            CGFloat maxOffsetY = MAX(-topInset, scrollView.contentSize.height + scrollView.contentInset.bottom - viewHeight);
            CGFloat clampedY = MIN(offsetY, maxOffsetY);
            if (clampedY + topInset <= 16.0) {
                [self setCompactToolbarCollapsed:NO animated:YES];
                self.lastScrollY = clampedY;
            } else if ((maxOffsetY + topInset) > 100.0 && offsetY <= maxOffsetY + 1.0) {
                CGFloat deltaY = clampedY - self.lastScrollY;
                if (!self.toolbarCollapsed) {
                    if (deltaY > 14.0 && (clampedY + topInset) > 44.0) {
                        [self setCompactToolbarCollapsed:YES animated:YES];
                        self.lastScrollY = clampedY;
                    } else if (clampedY < self.lastScrollY) {
                        self.lastScrollY = clampedY;
                    }
                } else {
                    if (deltaY < -10.0) {
                        [self setCompactToolbarCollapsed:NO animated:YES];
                        self.lastScrollY = clampedY;
                    } else if (clampedY > self.lastScrollY) {
                        self.lastScrollY = clampedY;
                    }
                }
            }
        }
    }

    if (self.loading || self.loadingMore || !self.hasMore || self.items.count == 0) return;
    CGFloat remaining = scrollView.contentSize.height - (scrollView.contentOffset.y + viewHeight);
    if (remaining <= MAX(800.0, viewHeight * 1.35)) [self loadMore];
}

@end
