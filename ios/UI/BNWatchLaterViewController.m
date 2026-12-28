#import "BNWatchLaterViewController.h"
#import "BNTheme.h"
#import "BNBackgroundManager.h"
#import "BNComponents.h"
#import "BNBiliClient.h"
#import "BNPersonalModels.h"
#import "BNVideoCardCell.h"
#import "BNVideoGridLayout.h"
#import "BNImageLoader.h"
#import "BNAccountSession.h"
#import "BNAccountButton.h"
#import "BNTrace.h"
#import "BNAutomation.h"
#import "BNNavigationController.h"

@interface BNLaterBulkBar : UIView
@property (nonatomic, strong) UIButton *selectAllButton;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) UIButton *doneButton;
@property (nonatomic, strong) UIButton *deleteButton;
@property (nonatomic, copy, nullable) void (^selectAllHandler)(void);
@property (nonatomic, copy, nullable) void (^doneHandler)(void);
@property (nonatomic, copy, nullable) void (^deleteHandler)(void);
- (void)updateSelectedCount:(NSInteger)selected totalCount:(NSInteger)total busy:(BOOL)busy;
- (void)applyTheme;
@end

@implementation BNLaterBulkBar

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.clipsToBounds = YES;

    _selectAllButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _selectAllButton.translatesAutoresizingMaskIntoConstraints = NO;
    _selectAllButton.contentEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 8);
    [_selectAllButton addTarget:self action:@selector(selectAllTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_selectAllButton];

    _countLabel = [UILabel new];
    _countLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _countLabel.numberOfLines = 1;
    [_countLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self addSubview:_countLabel];

    _doneButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _doneButton.translatesAutoresizingMaskIntoConstraints = NO;
    _doneButton.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    [_doneButton setTitle:@"取消" forState:UIControlStateNormal];
    [_doneButton addTarget:self action:@selector(doneTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_doneButton];

    _deleteButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _deleteButton.translatesAutoresizingMaskIntoConstraints = NO;
    _deleteButton.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 14);
    [_deleteButton setTitle:@"移出" forState:UIControlStateNormal];
    [_deleteButton addTarget:self action:@selector(deleteTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_deleteButton];

    [NSLayoutConstraint activateConstraints:@[
        [_selectAllButton.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:BNSpace12],
        [_selectAllButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_selectAllButton.heightAnchor constraintEqualToConstant:BNTouchTargetMin],

        [_countLabel.leadingAnchor constraintEqualToAnchor:_selectAllButton.trailingAnchor constant:BNSpace8],
        [_countLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_countLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_doneButton.leadingAnchor constant:-BNSpace8],

        [_deleteButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-BNSpace12],
        [_deleteButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_deleteButton.heightAnchor constraintEqualToConstant:36],

        [_doneButton.trailingAnchor constraintEqualToAnchor:_deleteButton.leadingAnchor constant:-BNSpace8],
        [_doneButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_doneButton.heightAnchor constraintEqualToConstant:36],
    ]];
    [self applyTheme];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.selectAllButton.layer.cornerRadius = CGRectGetHeight(self.selectAllButton.bounds) / 2.0;
    self.doneButton.layer.cornerRadius = CGRectGetHeight(self.doneButton.bounds) / 2.0;
    self.deleteButton.layer.cornerRadius = CGRectGetHeight(self.deleteButton.bounds) / 2.0;
}

- (void)updateSelectedCount:(NSInteger)selected totalCount:(NSInteger)total busy:(BOOL)busy {
    BOOL allSelected = (total > 0 && selected >= total);
    [self.selectAllButton setTitle:(allSelected ? @"取消全选" : @"全选") forState:UIControlStateNormal];
    self.selectAllButton.enabled = !busy && total > 0;
    self.doneButton.enabled = !busy;
    self.countLabel.text = [NSString stringWithFormat:@"已选 %ld 项", (long)selected];
    self.deleteButton.enabled = (!busy && selected > 0);
    self.deleteButton.alpha = self.deleteButton.enabled ? 1.0 : 0.42;
    [self.deleteButton setTitle:(busy ? @"移出中…" : (selected > 0 ? [NSString stringWithFormat:@"移出 (%ld)", (long)selected] : @"移出"))
                       forState:UIControlStateNormal];
}

- (void)selectAllTapped { if (self.selectAllHandler) self.selectAllHandler(); }
- (void)doneTapped { if (self.doneHandler) self.doneHandler(); }
- (void)deleteTapped { if (self.deleteHandler) self.deleteHandler(); }

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BNStyleSurfaceCard(self, BNRadiusPanel);
    self.backgroundColor = [theme color:BNColorRoleBackgroundElevated];
    self.selectAllButton.titleLabel.font = [theme font:BNTextRoleButton];
    [self.selectAllButton setTitleColor:[theme color:BNColorRoleAccentText] forState:UIControlStateNormal];
    self.countLabel.font = [theme monospacedFont:BNTextRoleMeta];
    self.countLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.doneButton.titleLabel.font = [theme font:BNTextRoleButton];
    self.doneButton.backgroundColor = [theme color:BNColorRoleControlFill];
    [self.doneButton setTitleColor:[theme color:BNColorRoleTextPrimary] forState:UIControlStateNormal];
    self.deleteButton.titleLabel.font = [theme font:BNTextRoleButton];
    self.deleteButton.backgroundColor = [theme color:BNColorRoleDanger];
    [self.deleteButton setTitleColor:[theme color:BNColorRoleOnAccent] forState:UIControlStateNormal];
}

@end

@interface BNLaterHitButton : UIButton
@end

@implementation BNLaterHitButton

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat dx = MIN(0.0, (CGRectGetWidth(self.bounds) - BNTouchTargetMin) * 0.5);
    CGFloat dy = MIN(0.0, (CGRectGetHeight(self.bounds) - BNTouchTargetMin) * 0.5);
    return CGRectContainsPoint(CGRectInset(self.bounds, dx, dy), point);
}

@end

@interface BNWatchLaterViewController () <UITableViewDataSource, UITableViewDelegate, UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching, UITextFieldDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong, nullable) BNBackdropView *backdropView;
@property (nonatomic, strong) BNSubpageHeaderView *headerView;
@property (nonatomic, strong) UIView *trailingBar;
@property (nonatomic, strong) UIButton *multiSelectButton;
@property (nonatomic, strong) BNIconButton *layoutToggleButton;
@property (nonatomic, strong) UIView *toolbarContainer;
@property (nonatomic, strong) UIView *toolbarView;
@property (nonatomic, strong) UIView *toolbarDivider;
@property (nonatomic, strong) BNFilterPillBar *filterBar;
@property (nonatomic, strong) UITextField *searchField;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) BNVideoGridLayout *gridLayout;
@property (nonatomic, strong) UIRefreshControl *listRefreshControl;
@property (nonatomic, strong) UIRefreshControl *gridRefreshControl;
@property (nonatomic, strong) BNLaterBulkBar *bulkBar;
@property (nonatomic, strong) BNStateView *stateView;
@property (nonatomic, strong) BNLoadMoreFooter *listFooter;
@property (nonatomic, strong) BNLoadMoreFooter *gridFooter;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *wideHeaderTrailingConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *compactHeaderTrailingConstraints;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *regularToolbarConstraints;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *compactToolbarConstraints;
@property (nonatomic, strong) NSLayoutConstraint *headerTopConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *toolbarLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *toolbarTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *toolbarContainerHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *tableLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *tableTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *stateLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *stateTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *bulkBarLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *bulkBarTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *bulkBarBottomConstraint;
@property (nonatomic, strong) NSLayoutConstraint *multiSelectZeroWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *wideSearchToMultiSelectGap;
@property (nonatomic, strong) NSLayoutConstraint *multiSelectToToggleGap;
@property (nonatomic, strong) NSMutableArray<BNLaterItem *> *items;
@property (nonatomic, strong) NSMutableArray<BNLaterItem *> *filteredItems;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *selectedAids;
@property (nonatomic, assign) NSInteger filterIndex;
@property (nonatomic, assign) BOOL hasAppliedResponsiveMode;
@property (nonatomic, assign) BOOL wideHeaderInline;
@property (nonatomic, assign) BOOL compactToolbar;
@property (nonatomic, assign) BOOL toolbarCollapsed;
@property (nonatomic, assign) BOOL toolbarScrolledUnder;
@property (nonatomic, assign) CGFloat lastScrollY;
@property (nonatomic, assign) CGFloat lastKeyboardOverlap;
@property (nonatomic, assign) BOOL gridMode;
@property (nonatomic, assign) BOOL needsListReload;
@property (nonatomic, assign) BOOL needsGridReload;
@property (nonatomic, assign) BOOL editingSelection;
@property (nonatomic, assign) BOOL batchDeleting;
@property (nonatomic, assign) BOOL hasMore;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL loadingMore;
@property (nonatomic, assign) BOOL footerRetry;
@property (nonatomic, assign) BOOL didLoad;
@property (nonatomic, assign) NSInteger generation;
@property (nonatomic, assign) NSInteger themeEpoch;
@property (nonatomic, assign) BOOL autotestOpened;
@property (nonatomic, assign) CGFloat lastCollectionWidth;
@property (nonatomic, strong) NSMutableDictionary<NSIndexPath *, id> *prefetchTokens;
@end

static NSString * const BNWatchLaterGridModeKey = @"BNWatchLaterGridMode";

@implementation BNWatchLaterViewController

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (!self) return nil;
    _items = [NSMutableArray array];
    _filteredItems = [NSMutableArray array];
    _selectedAids = [NSMutableSet set];
    _prefetchTokens = [NSMutableDictionary dictionary];
    _hasMore = YES;
    _themeEpoch = 1;
    NSString *envLayout = BNAutomationValue(@"BN_WATCHLATER_LAYOUT");
    if ([envLayout isEqualToString:@"grid"] || [envLayout isEqualToString:@"card"]) {
        _gridMode = YES;
    } else if ([envLayout isEqualToString:@"list"]) {
        _gridMode = NO;
    } else {
        _gridMode = [[NSUserDefaults standardUserDefaults] boolForKey:BNWatchLaterGridModeKey];
    }
    self.title = @"稍后再看";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];
    _backdropView = BNAttachBackdropToView(self.view);

    _headerView = [BNSubpageHeaderView new];
    _headerView.title = @"稍后再看";
    __weak typeof(self) weakSelf = self;
    _headerView.backHandler = ^{ [weakSelf.navigationController popViewControllerAnimated:YES]; };

    _trailingBar = [UIView new];
    _trailingBar.translatesAutoresizingMaskIntoConstraints = NO;
    _multiSelectButton = [BNLaterHitButton buttonWithType:UIButtonTypeSystem];
    _multiSelectButton.translatesAutoresizingMaskIntoConstraints = NO;
    _multiSelectButton.contentEdgeInsets = UIEdgeInsetsMake(0, BNSpace12, 0, BNSpace12);
    _multiSelectButton.accessibilityLabel = @"多选管理";
    _multiSelectButton.hidden = YES;
    [_multiSelectButton setTitle:@"多选" forState:UIControlStateNormal];
    [_multiSelectButton setContentCompressionResistancePriority:900 forAxis:UILayoutConstraintAxisHorizontal];
    [_multiSelectButton setContentHuggingPriority:900 forAxis:UILayoutConstraintAxisHorizontal];
    [_multiSelectButton addTarget:self action:@selector(toggleMultiSelect) forControlEvents:UIControlEventTouchUpInside];
    [_trailingBar addSubview:_multiSelectButton];

    _layoutToggleButton = [[BNIconButton alloc] initWithIcon:self.gridMode ? @"list" : @"layout-grid" size:BNIconSizeRegular];
    _layoutToggleButton.accessibilityLabel = @"切换列表或卡片视图";
    [_layoutToggleButton setContentCompressionResistancePriority:900 forAxis:UILayoutConstraintAxisHorizontal];
    [_layoutToggleButton addTarget:self action:@selector(toggleLayoutMode) forControlEvents:UIControlEventTouchUpInside];
    [_trailingBar addSubview:_layoutToggleButton];

    _multiSelectZeroWidthConstraint = [_multiSelectButton.widthAnchor constraintEqualToConstant:0.0];
    _multiSelectZeroWidthConstraint.active = YES;
    _multiSelectToToggleGap = [_layoutToggleButton.leadingAnchor constraintEqualToAnchor:_multiSelectButton.trailingAnchor constant:0.0];

    [NSLayoutConstraint activateConstraints:@[
        [_trailingBar.heightAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_multiSelectButton.centerYAnchor constraintEqualToAnchor:_trailingBar.centerYAnchor],
        [_multiSelectButton.heightAnchor constraintEqualToConstant:BNSpace32],
        _multiSelectToToggleGap,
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

    _filterBar = [[BNFilterPillBar alloc] initWithTitles:@[@"全部", @"未看完"]];
    [_filterBar setContentCompressionResistancePriority:900 forAxis:UILayoutConstraintAxisHorizontal];
    [_filterBar setContentHuggingPriority:900 forAxis:UILayoutConstraintAxisHorizontal];
    _filterBar.selectionHandler = ^(NSInteger index) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.filterIndex = index;
        [self rebuildFilteredItems];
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
    searchIcon.tag = 902;
    [leftPad addSubview:searchIcon];
    _searchField.leftView = leftPad;
    _searchField.leftViewMode = UITextFieldViewModeAlways;
    [_searchField addTarget:self action:@selector(searchChanged) forControlEvents:UIControlEventEditingChanged];
    [_toolbarView addSubview:_searchField];

    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _tableView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableView.backgroundColor = UIColor.clearColor;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.alwaysBounceVertical = YES;
    _tableView.alwaysBounceHorizontal = NO;
    _tableView.showsHorizontalScrollIndicator = NO;
    _tableView.hidden = self.gridMode;
    _tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.rowHeight = 114;
    _tableView.estimatedRowHeight = 0;
    _tableView.contentInset = UIEdgeInsetsMake(BNSpace8, 0, BNSpace24, 0);
    [_tableView registerClass:BNSelectableVideoRowCell.class forCellReuseIdentifier:@"row"];
    BNInstallHorizontalSwipeGuard(_tableView);
    [self.view insertSubview:_tableView belowSubview:_toolbarContainer];

    UILongPressGestureRecognizer *listLongPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleListLongPress:)];
    listLongPress.minimumPressDuration = 0.45;
    listLongPress.delegate = self;
    [_tableView addGestureRecognizer:listLongPress];

    _listRefreshControl = [[UIRefreshControl alloc] init];
    [_listRefreshControl addTarget:self action:@selector(pulledToRefresh) forControlEvents:UIControlEventValueChanged];
    _tableView.refreshControl = _listRefreshControl;

    _listFooter = [[BNLoadMoreFooter alloc] initWithFrame:CGRectMake(0, 0, 1, 56)];
    _listFooter.hidden = YES;
    _listFooter.retryHandler = ^{ [weakSelf loadMore]; };
    _tableView.tableFooterView = _listFooter;

    _gridLayout = [BNVideoGridLayout new];
    _gridLayout.gap = BNLayoutGridGap;
    _gridLayout.lineGap = BNLayoutGridLineGap;
    _gridLayout.sectionInset = UIEdgeInsetsMake(BNSpace8, BNLayoutEdgeWide, BNSpace32, BNLayoutEdgeWide);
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
    [_collectionView registerClass:BNLoadMoreFooter.class
        forSupplementaryViewOfKind:UICollectionElementKindSectionFooter
               withReuseIdentifier:@"footer"];
    BNInstallHorizontalSwipeGuard(_collectionView);
    [self.view insertSubview:_collectionView belowSubview:_toolbarContainer];

    UILongPressGestureRecognizer *gridLongPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleGridLongPress:)];
    gridLongPress.minimumPressDuration = 0.45;
    gridLongPress.delegate = self;
    [_collectionView addGestureRecognizer:gridLongPress];

    _gridRefreshControl = [[UIRefreshControl alloc] init];
    [_gridRefreshControl addTarget:self action:@selector(pulledToRefresh) forControlEvents:UIControlEventValueChanged];
    _collectionView.refreshControl = _gridRefreshControl;

    _stateView = [BNStateView new];
    _stateView.hidden = YES;
    _stateView.retryHandler = ^{ [weakSelf retryTapped]; };
    [self.view addSubview:_stateView];

    _bulkBar = [BNLaterBulkBar new];
    _bulkBar.hidden = YES;
    _bulkBar.selectAllHandler = ^{ [weakSelf toggleSelectAll]; };
    _bulkBar.doneHandler = ^{ [weakSelf exitSelectionMode]; };
    _bulkBar.deleteHandler = ^{ [weakSelf confirmBatchRemove]; };
    [self.view addSubview:_bulkBar];

    _headerTopConstraint = [_headerView.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:BNSpace8];
    _headerLeadingConstraint = [_headerView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _headerTrailingConstraint = [_headerView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _toolbarLeadingConstraint = [_toolbarContainer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _toolbarTrailingConstraint = [_toolbarContainer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _toolbarContainerHeightConstraint = [_toolbarContainer.heightAnchor constraintEqualToConstant:BNSpace32 + BNSpace16];
    _tableLeadingConstraint = [_tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _tableTrailingConstraint = [_tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _stateLeadingConstraint = [_stateView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _stateTrailingConstraint = [_stateView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _bulkBarLeadingConstraint = [_bulkBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _bulkBarTrailingConstraint = [_bulkBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _bulkBarBottomConstraint = [_bulkBar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-BNLayoutEdgeWide];

    NSLayoutConstraint *wideSearchPreferred = [_searchField.widthAnchor constraintEqualToConstant:210.0];
    wideSearchPreferred.priority = 700;
    NSLayoutConstraint *wideSearchMin = [_searchField.widthAnchor constraintGreaterThanOrEqualToConstant:140.0];
    wideSearchMin.priority = 999;
    NSLayoutConstraint *wideSearchMax = [_searchField.widthAnchor constraintLessThanOrEqualToConstant:240.0];
    wideSearchMax.priority = 999;
    _wideSearchToMultiSelectGap = [_multiSelectButton.leadingAnchor constraintEqualToAnchor:_searchField.trailingAnchor constant:BNSpace8];
    _wideHeaderTrailingConstraints = @[
        [_filterBar.leadingAnchor constraintEqualToAnchor:_trailingBar.leadingAnchor],
        [_filterBar.centerYAnchor constraintEqualToAnchor:_trailingBar.centerYAnchor],
        [_searchField.leadingAnchor constraintEqualToAnchor:_filterBar.trailingAnchor constant:BNSpace8],
        [_searchField.centerYAnchor constraintEqualToAnchor:_trailingBar.centerYAnchor],
        wideSearchPreferred,
        wideSearchMin,
        wideSearchMax,
        _wideSearchToMultiSelectGap,
    ];
    _compactHeaderTrailingConstraints = @[
        [_multiSelectButton.leadingAnchor constraintEqualToAnchor:_trailingBar.leadingAnchor],
    ];

    [NSLayoutConstraint activateConstraints:@[
        _headerTopConstraint,
        _headerLeadingConstraint,
        _headerTrailingConstraint,
        [_headerView.heightAnchor constraintEqualToConstant:52],

        [_filterBar.heightAnchor constraintEqualToConstant:BNSpace32],
        [_searchField.heightAnchor constraintEqualToConstant:BNSpace32],

        [_toolbarContainer.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor],
        _toolbarLeadingConstraint,
        _toolbarTrailingConstraint,
        _toolbarContainerHeightConstraint,

        [_toolbarView.topAnchor constraintEqualToAnchor:_toolbarContainer.topAnchor],
        [_toolbarView.leadingAnchor constraintEqualToAnchor:_toolbarContainer.leadingAnchor],
        [_toolbarView.trailingAnchor constraintEqualToAnchor:_toolbarContainer.trailingAnchor],
        [_toolbarView.bottomAnchor constraintEqualToAnchor:_toolbarContainer.bottomAnchor],

        [_toolbarDivider.leadingAnchor constraintEqualToAnchor:_toolbarView.leadingAnchor],
        [_toolbarDivider.trailingAnchor constraintEqualToAnchor:_toolbarView.trailingAnchor],
        [_toolbarDivider.bottomAnchor constraintEqualToAnchor:_toolbarView.bottomAnchor],
        [_toolbarDivider.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],

        [_tableView.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor],
        _tableLeadingConstraint,
        _tableTrailingConstraint,
        [_tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_collectionView.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor],
        [_collectionView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_collectionView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_collectionView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_stateView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_stateView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:20],
        [_stateView.widthAnchor constraintLessThanOrEqualToConstant:460],
        _stateLeadingConstraint,
        _stateTrailingConstraint,

        _bulkBarLeadingConstraint,
        _bulkBarTrailingConstraint,
        _bulkBarBottomConstraint,
        [_bulkBar.heightAnchor constraintEqualToConstant:56],
    ]];

    _regularToolbarConstraints = @[
        [_filterBar.leadingAnchor constraintEqualToAnchor:_toolbarView.leadingAnchor],
        [_filterBar.topAnchor constraintEqualToAnchor:_toolbarView.topAnchor constant:BNSpace8],
        [_searchField.trailingAnchor constraintEqualToAnchor:_toolbarView.trailingAnchor],
        [_searchField.topAnchor constraintEqualToAnchor:_toolbarView.topAnchor constant:BNSpace8],
        [_searchField.widthAnchor constraintEqualToConstant:260],
        [_searchField.leadingAnchor constraintGreaterThanOrEqualToAnchor:_filterBar.trailingAnchor constant:BNSpace12],
    ];

    _compactToolbarConstraints = @[
        [_filterBar.leadingAnchor constraintEqualToAnchor:_toolbarView.leadingAnchor],
        [_filterBar.topAnchor constraintEqualToAnchor:_toolbarView.topAnchor constant:BNSpace8],
        [_filterBar.trailingAnchor constraintLessThanOrEqualToAnchor:_toolbarView.trailingAnchor],
        [_searchField.topAnchor constraintEqualToAnchor:_filterBar.bottomAnchor constant:BNSpace8],
        [_searchField.leadingAnchor constraintEqualToAnchor:_toolbarView.leadingAnchor],
        [_searchField.trailingAnchor constraintEqualToAnchor:_toolbarView.trailingAnchor],
    ];

    [self updateResponsiveLayoutForSize:self.view.bounds.size];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNBackgroundDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountChanged:) name:BNAccountDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [self applyTheme];
    if (!self.didLoad && !self.loading) [self loadFirstPage];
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
    CGFloat tableBottom = MAX(self.editingSelection ? 86.0 : BNSpace24, self.lastKeyboardOverlap > 0.0 ? (self.lastKeyboardOverlap + BNSpace8) : 0.0);
    CGFloat gridBottom = MAX(self.editingSelection ? 72.0 : 0.0, self.lastKeyboardOverlap > 0.0 ? (self.lastKeyboardOverlap + BNSpace8) : 0.0);
    CGFloat indicatorTop = (self.wideHeaderInline || self.toolbarCollapsed) ? 0.0 : topPad;

    self.tableView.contentInset = UIEdgeInsetsMake(self.wideHeaderInline ? BNSpace8 : topPad, 0.0, tableBottom, 0.0);
    self.tableView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, tableBottom, 0.0);
    self.collectionView.contentInset = UIEdgeInsetsMake(topPad, 0.0, gridBottom, 0.0);
    self.collectionView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, gridBottom, 0.0);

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
    if (self.wideHeaderInline || self.searchField.isFirstResponder || self.filteredItems.count == 0) {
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
    CGFloat tableBottom = MAX(self.editingSelection ? 86.0 : BNSpace24, self.lastKeyboardOverlap > 0.0 ? (self.lastKeyboardOverlap + BNSpace8) : 0.0);
    CGFloat gridBottom = MAX(self.editingSelection ? 72.0 : 0.0, self.lastKeyboardOverlap > 0.0 ? (self.lastKeyboardOverlap + BNSpace8) : 0.0);
    CGFloat indicatorTop = (self.wideHeaderInline || collapsed) ? 0.0 : topPad;
    self.tableView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, tableBottom, 0.0);
    self.collectionView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, gridBottom, 0.0);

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

- (void)updateResponsiveLayoutForSize:(CGSize)size {
    if (size.width <= 0 || size.height <= 0) return;
    BOOL narrow = (size.width < 420.0);
    BOOL nextWideInline = (size.width >= 760.0);
    BOOL nextCompactToolbar = (!nextWideInline && size.width < 520.0);
    CGFloat side = narrow ? BNLayoutEdgeCompact : BNLayoutEdgeWide;

    self.headerTopConstraint.constant = BNSpace8;
    self.headerLeadingConstraint.constant = side;
    self.headerTrailingConstraint.constant = -side;
    self.toolbarLeadingConstraint.constant = side;
    self.toolbarTrailingConstraint.constant = -side;
    self.tableLeadingConstraint.constant = side;
    self.tableTrailingConstraint.constant = -side;
    self.stateLeadingConstraint.constant = side;
    self.stateTrailingConstraint.constant = -side;
    self.bulkBarLeadingConstraint.constant = side;
    self.bulkBarTrailingConstraint.constant = -side;
    self.bulkBarBottomConstraint.constant = -side;

    UIEdgeInsets nextInset = UIEdgeInsetsMake(BNSpace8, side, BNSpace32, side);
    if (!UIEdgeInsetsEqualToEdgeInsets(self.gridLayout.sectionInset, nextInset)) {
        self.gridLayout.sectionInset = nextInset;
        [self.gridLayout invalidateLayout];
    }

    BOOL modeChanged = (!self.hasAppliedResponsiveMode || nextWideInline != self.wideHeaderInline);
    BOOL toolbarRowChanged = (!self.hasAppliedResponsiveMode || nextCompactToolbar != self.compactToolbar);
    if (modeChanged || toolbarRowChanged) {
        self.hasAppliedResponsiveMode = YES;
        self.wideHeaderInline = nextWideInline;
        self.compactToolbar = nextCompactToolbar;

        [NSLayoutConstraint deactivateConstraints:self.wideHeaderTrailingConstraints];
        [NSLayoutConstraint deactivateConstraints:self.compactHeaderTrailingConstraints];
        [NSLayoutConstraint deactivateConstraints:self.regularToolbarConstraints];
        [NSLayoutConstraint deactivateConstraints:self.compactToolbarConstraints];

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
            [NSLayoutConstraint activateConstraints:nextCompactToolbar ? self.compactToolbarConstraints : self.regularToolbarConstraints];
            CGFloat areaH = [self compactToolbarAreaHeight];
            self.toolbarContainerHeightConstraint.constant = areaH;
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

- (void)cancelAllPrefetches {
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (id token in self.prefetchTokens.allValues) {
        [loader cancelImageLoad:token];
    }
    [self.prefetchTokens removeAllObjects];
}

- (void)dealloc {
    [self cancelAllPrefetches];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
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
    [self cancelAllPrefetches];
}

- (void)invalidateGridLayoutIfWidthChanged {
    CGFloat colWidth = CGRectGetWidth(self.collectionView.bounds);
    if (colWidth > 0.5 && fabs(colWidth - self.lastCollectionWidth) > 0.5) {
        self.lastCollectionWidth = colWidth;
        [self.gridLayout invalidateLayout];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateResponsiveLayoutForSize:self.view.bounds.size];
    [self invalidateGridLayoutIfWidthChanged];
    self.searchField.layer.cornerRadius = CGRectGetHeight(self.searchField.bounds) / 2.0;
    self.multiSelectButton.layer.cornerRadius = CGRectGetHeight(self.multiSelectButton.bounds) / 2.0;
    BNUpdateTableFooter(self.tableView, self.listFooter, self.listFooter && !self.listFooter.hidden);
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    __weak typeof(self) weakSelf = self;
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self updateResponsiveLayoutForSize:size];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self updateResponsiveLayoutForSize:self.view.bounds.size];
        [self invalidateGridLayoutIfWidthChanged];
    }];
}

- (void)themeChanged:(NSNotification *)note {
    self.themeEpoch += 1;
    [self applyTheme];
}

- (void)accountChanged:(NSNotification *)note {
    if (![BNAccountSession sharedSession].loggedIn && self.didLoad) {
        self.didLoad = NO;
        [self cancelAllPrefetches];
        [self exitSelectionMode];
        [self.items removeAllObjects];
        [self.filteredItems removeAllObjects];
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
    self.tableView.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    self.collectionView.opaque = solidOpaque;
    self.collectionView.backgroundColor = colBg;
    self.collectionView.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    self.listRefreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    self.gridRefreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    self.searchField.backgroundColor = [theme color:BNColorRoleSurface];
    self.searchField.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    self.searchField.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
    self.searchField.font = [theme font:BNTextRoleMeta];
    self.searchField.textColor = [theme color:BNColorRoleTextPrimary];
    self.searchField.tintColor = [theme color:BNColorRoleAccent];
    self.searchField.keyboardAppearance = [theme keyboardAppearance];
    if (self.searchField.isFirstResponder) [self.searchField reloadInputViews];
    self.searchField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"搜索稍后再看"
                                                                           attributes:@{
        NSForegroundColorAttributeName: [theme color:BNColorRoleTextTertiary],
        NSFontAttributeName: [theme font:BNTextRoleMeta],
    }];
    UIImageView *icon = [self.searchField.leftView viewWithTag:902];
    icon.image = [theme iconNamed:@"search" size:BNIconSizeSmall filled:NO];
    icon.tintColor = [theme color:BNColorRoleTextTertiary];
    self.multiSelectButton.titleLabel.font = [theme font:BNTextRoleButton];
    [self updateMultiSelectButtonAppearance];
    [self.layoutToggleButton applyTheme];
    [self.headerView applyTheme];
    [self.filterBar applyTheme];
    [self updateToolbarAppearance];
    [self.stateView applyTheme];
    [self.listFooter applyTheme];
    [self.gridFooter applyTheme];
    [self.bulkBar applyTheme];
    for (UITableViewCell *cell in self.tableView.visibleCells) {
        if ([cell isKindOfClass:BNSelectableVideoRowCell.class]) {
            BNSelectableVideoRowCell *rowCell = (BNSelectableVideoRowCell *)cell;
            [rowCell applyTheme];
            rowCell.tag = self.themeEpoch;
            NSIndexPath *path = [self.tableView indexPathForCell:rowCell];
            if (path && path.row < (NSInteger)self.filteredItems.count) {
                [rowCell setEditingMode:self.editingSelection
                               selected:[self.selectedAids containsObject:@(self.filteredItems[path.row].video.aid)]];
            }
        }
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
}

- (void)updateHeaderActionSpacing {
    BOOL hideMulti = self.multiSelectButton.hidden;
    self.multiSelectZeroWidthConstraint.active = hideMulti;
    self.multiSelectToToggleGap.constant = hideMulti ? 0.0 : BNSpace4;
    self.wideSearchToMultiSelectGap.constant = BNSpace8;
}

- (void)updateMultiSelectButtonAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    self.multiSelectButton.hidden = (self.filteredItems.count == 0);
    if (self.editingSelection) {
        self.multiSelectButton.backgroundColor = [theme color:BNColorRoleAccentSoft];
        [self.multiSelectButton setTitleColor:[theme color:BNColorRoleAccentText] forState:UIControlStateNormal];
        [self.multiSelectButton setTitle:@"完成" forState:UIControlStateNormal];
    } else {
        self.multiSelectButton.backgroundColor = [theme color:BNColorRoleControlFill];
        [self.multiSelectButton setTitleColor:[theme color:BNColorRoleTextPrimary] forState:UIControlStateNormal];
        [self.multiSelectButton setTitle:@"多选" forState:UIControlStateNormal];
    }
    [self updateHeaderActionSpacing];
}

- (void)toggleLayoutMode {
    self.gridMode = !self.gridMode;
    [[NSUserDefaults standardUserDefaults] setBool:self.gridMode forKey:BNWatchLaterGridModeKey];
    self.tableView.hidden = self.gridMode;
    self.collectionView.hidden = !self.gridMode;
    self.layoutToggleButton.iconName = self.gridMode ? @"list" : @"layout-grid";
    if (self.gridMode) {
        [self invalidateGridLayoutIfWidthChanged];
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
    [self updateVisibleSelectionCells];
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
    [self rebuildFilteredItems];
    if (self.filteredItems.count == 0) {
        [self setCompactToolbarCollapsed:NO animated:YES];
    }
}

- (void)pulledToRefresh {
    if (self.loading) {
        [self.listRefreshControl endRefreshing];
        [self.gridRefreshControl endRefreshing];
        return;
    }
    [self loadFirstPage];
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
    [self updateMultiSelectButtonAppearance];
}

- (NSString *)normalizedSearchQuery {
    return [[self.searchField.text ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
}

- (BOOL)itemMatchesFilter:(BNLaterItem *)item query:(NSString *)query {
    BOOL completed = item.video.duration > 0 && item.progress >= item.video.duration - 2;
    if (self.filterIndex == 1 && completed) return NO;
    if (query.length) {
        NSString *title = (item.video.title ?: @"").lowercaseString;
        NSString *author = (item.video.author ?: @"").lowercaseString;
        if (![title containsString:query] && ![author containsString:query]) return NO;
    }
    return YES;
}

- (void)rebuildFilteredItems {
    [self cancelAllPrefetches];
    [self.filteredItems removeAllObjects];
    NSString *query = [self normalizedSearchQuery];
    for (BNLaterItem *item in self.items) {
        if ([self itemMatchesFilter:item query:query]) {
            [self.filteredItems addObject:item];
        }
    }
    if (self.editingSelection) {
        NSMutableSet<NSNumber *> *visibleAids = [NSMutableSet set];
        for (BNLaterItem *item in self.filteredItems) [visibleAids addObject:@(item.video.aid)];
        [self.selectedAids intersectSet:visibleAids];
        if (self.filteredItems.count == 0) [self exitSelectionMode];
        else [self updateSelectionBarState];
    }
    [self reloadActiveContentView];
    [self updateHeader];
    if (self.didLoad && self.filteredItems.count == 0 && self.items.count > 0) {
        [self.stateView configureKind:BNStateKindEmpty
                                title:@"没有匹配的视频"
                              message:@"可调整筛选条件或清空关键词。"
                           retryTitle:@""];
        self.stateView.hidden = NO;
    } else if (self.items.count > 0) {
        self.stateView.hidden = YES;
    }
}

#pragma mark - Multi-Select Edit Mode

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([gestureRecognizer isKindOfClass:UILongPressGestureRecognizer.class]) {
        return !self.loading && !self.batchDeleting && self.filteredItems.count > 0 && !self.editingSelection;
    }
    return YES;
}

- (void)handleListLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    CGPoint point = [gesture locationInView:self.tableView];
    NSIndexPath *indexPath = [self.tableView indexPathForRowAtPoint:point];
    if (!indexPath || indexPath.row >= (NSInteger)self.filteredItems.count) return;
    [self enterSelectionModeWithInitialAid:self.filteredItems[indexPath.row].video.aid];
}

- (void)handleGridLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    CGPoint point = [gesture locationInView:self.collectionView];
    NSIndexPath *indexPath = [self.collectionView indexPathForItemAtPoint:point];
    if (!indexPath || indexPath.item >= (NSInteger)self.filteredItems.count) return;
    [self enterSelectionModeWithInitialAid:self.filteredItems[indexPath.item].video.aid];
}

- (void)toggleMultiSelect {
    if (self.editingSelection) [self exitSelectionMode];
    else [self enterSelectionModeWithInitialAid:0];
}

- (void)enterSelectionModeWithInitialAid:(long long)aid {
    if (self.filteredItems.count == 0) return;
    self.editingSelection = YES;
    [self.selectedAids removeAllObjects];
    if (aid > 0) [self.selectedAids addObject:@(aid)];
    [self updateMultiSelectButtonAppearance];
    [self updateSelectionBarState];
    [self setBulkBarVisible:YES];
    if (self.gridMode) {
        [self reloadActiveContentView];
    } else {
        self.needsGridReload = YES;
        [self syncVisibleListCellsWithActions];
    }
    if ([UIImpactFeedbackGenerator class]) {
        UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [generator impactOccurred];
    }
}

- (void)exitSelectionMode {
    if (!self.editingSelection) return;
    self.editingSelection = NO;
    [self.selectedAids removeAllObjects];
    [self updateMultiSelectButtonAppearance];
    [self setBulkBarVisible:NO];
    if (self.gridMode) {
        [self reloadActiveContentView];
    } else {
        self.needsGridReload = YES;
        [self syncVisibleListCellsWithActions];
    }
}

- (void)setBulkBarVisible:(BOOL)visible {
    [self updateScrollInsetsPreservingTop];
    if (visible) {
        self.bulkBar.hidden = NO;
        if (![BNTheme sharedTheme].reduceMotion) {
            self.bulkBar.alpha = 0;
            self.bulkBar.transform = CGAffineTransformMakeTranslation(0, 14);
            [UIView animateWithDuration:BNMotionPanel delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
                self.bulkBar.alpha = 1;
                self.bulkBar.transform = CGAffineTransformIdentity;
            } completion:nil];
        } else {
            self.bulkBar.alpha = 1;
            self.bulkBar.transform = CGAffineTransformIdentity;
        }
    } else {
        if ([BNTheme sharedTheme].reduceMotion) {
            self.bulkBar.hidden = YES;
        } else {
            [UIView animateWithDuration:BNMotionFade delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
                self.bulkBar.alpha = 0;
                self.bulkBar.transform = CGAffineTransformMakeTranslation(0, 14);
            } completion:^(BOOL finished) {
                if (!self.editingSelection) {
                    self.bulkBar.hidden = YES;
                    self.bulkBar.transform = CGAffineTransformIdentity;
                    self.bulkBar.alpha = 1;
                }
            }];
        }
    }
}

- (void)updateSelectionBarState {
    [self.bulkBar updateSelectedCount:self.selectedAids.count totalCount:self.filteredItems.count busy:self.batchDeleting];
}

- (void)toggleSelectAll {
    if (self.batchDeleting || self.filteredItems.count == 0) return;
    if ((NSInteger)self.selectedAids.count >= (NSInteger)self.filteredItems.count) {
        [self.selectedAids removeAllObjects];
    } else {
        for (BNLaterItem *item in self.filteredItems) {
            if (item.video.aid > 0) [self.selectedAids addObject:@(item.video.aid)];
        }
    }
    [self updateSelectionBarState];
    [self updateVisibleSelectionCells];
}

- (void)syncVisibleListCellsWithActions {
    for (BNSelectableVideoRowCell *cell in self.tableView.visibleCells) {
        NSIndexPath *path = [self.tableView indexPathForCell:cell];
        if (path && path.row < (NSInteger)self.filteredItems.count) {
            [self configureRowCell:cell forItem:self.filteredItems[path.row]];
        }
    }
}

- (void)updateVisibleSelectionCells {
    for (BNSelectableVideoRowCell *cell in self.tableView.visibleCells) {
        NSIndexPath *path = [self.tableView indexPathForCell:cell];
        if (path && path.row < (NSInteger)self.filteredItems.count) {
            BNVideo *video = self.filteredItems[path.row].video;
            [cell setEditingMode:self.editingSelection selected:[self.selectedAids containsObject:@(video.aid)]];
        }
    }
    for (BNVideoCardCell *cell in self.collectionView.visibleCells) {
        NSIndexPath *path = [self.collectionView indexPathForCell:cell];
        if (path && path.item < (NSInteger)self.filteredItems.count) {
            BNVideo *video = self.filteredItems[path.item].video;
            [cell setEditingMode:self.editingSelection selected:[self.selectedAids containsObject:@(video.aid)]];
        }
    }
}

- (void)toggleAidSelected:(long long)aid atIndexPath:(NSIndexPath *)indexPath {
    if (aid <= 0 || self.batchDeleting) return;
    NSNumber *key = @(aid);
    if ([self.selectedAids containsObject:key]) [self.selectedAids removeObject:key];
    else [self.selectedAids addObject:key];
    [self updateSelectionBarState];
    if (self.gridMode) {
        BNVideoCardCell *cell = (BNVideoCardCell *)[self.collectionView cellForItemAtIndexPath:indexPath];
        if (cell) [cell setEditingMode:YES selected:[self.selectedAids containsObject:key]];
    } else {
        BNSelectableVideoRowCell *cell = (BNSelectableVideoRowCell *)[self.tableView cellForRowAtIndexPath:indexPath];
        if (cell && indexPath.row < (NSInteger)self.filteredItems.count) {
            [cell setEditingMode:YES selected:[self.selectedAids containsObject:key]];
        }
    }
}

#pragma mark - Loading

- (void)loadFirstPage {
    if (self.loading) return;
    if (![BNAccountSession sharedSession].loggedIn) {
        [self showLoginState];
        return;
    }
    if (self.editingSelection) [self exitSelectionMode];
    self.generation += 1;
    NSInteger generation = self.generation;
    self.loading = YES;
    self.loadingMore = NO;
    self.footerRetry = NO;
    self.hasMore = YES;
    self.stateView.hidden = YES;
    [self cancelAllPrefetches];
    [self.items removeAllObjects];
    [self.filteredItems removeAllObjects];
    [self reloadActiveContentView];
    [self updateFooter];
    [[BNBiliClient sharedClient] resetWatchLater];
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] loadNextWatchLaterPageWithCompletion:^(BNLaterPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.generation) return;
        self.loading = NO;
        [self.listRefreshControl endRefreshing];
        [self.gridRefreshControl endRefreshing];
        if (error || !page) {
            if (self.items.count == 0) [self showError:error.localizedDescription];
            else BNShowToast(error.localizedDescription ?: @"刷新失败", YES);
            [self updateFooter];
            BNTrace(@"later first_error message=%@", error.localizedDescription ?: @"");
            return;
        }
        self.didLoad = YES;
        [self.items addObjectsFromArray:page.items];
        self.hasMore = page.hasMore;
        [self rebuildFilteredItems];
        [self updateFooter];
        if (self.items.count == 0) [self showEmpty];
        BNTrace(@"later page n=%lu more=%d", (unsigned long)self.items.count, self.hasMore);
        if (!self.autotestOpened && [BNAutomationAction(@"BN_LATER_OPEN_FIRST") isEqualToString:@"1"] && self.items.count > 0) {
            self.autotestOpened = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || self.items.count == 0) return;
                BNVideo *video = self.items.firstObject.video;
                BNTrace(@"later autotest_open bvid=%@", video.bvid);
                if (self.videoSelectionHandler) self.videoSelectionHandler(video);
            });
        }
        if ([BNAutomationAction(@"BN_LATER_SCROLL") isEqualToString:@"bottom"]) {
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
    [[BNBiliClient sharedClient] loadNextWatchLaterPageWithCompletion:^(BNLaterPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.generation) return;
        self.loadingMore = NO;
        if (error || !page) {
            self.footerRetry = YES;
            [self updateFooter];
            BNTrace(@"later more_error message=%@", error.localizedDescription ?: @"");
            BNShowToast(error.localizedDescription ?: @"稍后再看加载失败", YES);
            return;
        }
        NSMutableSet *seen = [NSMutableSet set];
        for (BNLaterItem *item in self.items) if (item.video.bvid.length) [seen addObject:item.video.bvid];
        NSString *query = [self normalizedSearchQuery];
        NSInteger prevFilteredCount = (NSInteger)self.filteredItems.count;
        NSMutableArray<BNLaterItem *> *newFiltered = [NSMutableArray array];
        NSInteger added = 0;
        for (BNLaterItem *item in page.items) {
            if ([seen containsObject:item.video.bvid]) continue;
            [self.items addObject:item];
            added += 1;
            if ([self itemMatchesFilter:item query:query]) {
                [newFiltered addObject:item];
            }
        }
        self.hasMore = page.hasMore && added > 0;
        BNTrace(@"later more n=%lu added=%ld has=%d", (unsigned long)self.items.count, (long)added, self.hasMore);
        if (newFiltered.count > 0) {
            [self.filteredItems addObjectsFromArray:newFiltered];
            NSInteger filteredAdded = (NSInteger)newFiltered.count;
            if (self.gridMode) {
                self.needsListReload = YES;
                self.needsGridReload = NO;
                if (self.collectionView.window && !self.collectionView.hidden &&
                    prevFilteredCount > 0 && [self.collectionView numberOfItemsInSection:0] == prevFilteredCount) {
                    NSMutableArray<NSIndexPath *> *paths = [NSMutableArray arrayWithCapacity:filteredAdded];
                    for (NSInteger i = 0; i < filteredAdded; i++) {
                        [paths addObject:[NSIndexPath indexPathForItem:prevFilteredCount + i inSection:0]];
                    }
                    @try {
                        [UIView performWithoutAnimation:^{
                            [self.collectionView insertItemsAtIndexPaths:paths];
                        }];
                    } @catch (NSException *exception) {
                        [self.collectionView reloadData];
                    }
                } else {
                    [self.collectionView reloadData];
                }
            } else {
                self.needsGridReload = YES;
                self.needsListReload = NO;
                if (self.tableView.window && !self.tableView.hidden &&
                    prevFilteredCount > 0 && [self.tableView numberOfRowsInSection:0] == prevFilteredCount) {
                    NSMutableArray<NSIndexPath *> *paths = [NSMutableArray arrayWithCapacity:filteredAdded];
                    for (NSInteger i = 0; i < filteredAdded; i++) {
                        [paths addObject:[NSIndexPath indexPathForRow:prevFilteredCount + i inSection:0]];
                    }
                    @try {
                        [UIView performWithoutAnimation:^{
                            [self.tableView insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
                        }];
                    } @catch (NSException *exception) {
                        [self.tableView reloadData];
                    }
                } else {
                    [self.tableView reloadData];
                }
            }
            if (self.items.count > 0) self.stateView.hidden = YES;
        }
        [self updateMultiSelectButtonAppearance];
        if (self.editingSelection) [self updateSelectionBarState];
        [self updateHeader];
        [self updateFooter];
    }];
}

#pragma mark - Delete Confirmation & Batch Remove

- (void)confirmBatchRemove {
    if (self.batchDeleting || self.selectedAids.count == 0) return;
    NSString *message = [NSString stringWithFormat:@"确定将选中的 %lu 个视频移出稍后再看吗？",
                         (unsigned long)self.selectedAids.count];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"批量移出稍后再看"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"确认移出" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [weakSelf performBatchRemove];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)performBatchRemove {
    if (self.batchDeleting || self.selectedAids.count == 0) return;
    NSArray<NSNumber *> *aids = self.selectedAids.allObjects;
    self.batchDeleting = YES;
    [self updateSelectionBarState];
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] removeWatchLaterForAids:aids completion:^(NSArray<NSNumber *> *removedAids, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.batchDeleting = NO;
        if (removedAids.count > 0) {
            NSSet<NSNumber *> *removedSet = [NSSet setWithArray:removedAids];
            NSIndexSet *matches = [self.items indexesOfObjectsPassingTest:^BOOL(BNLaterItem *item, NSUInteger idx, BOOL *stop) {
                return [removedSet containsObject:@(item.video.aid)];
            }];
            if (matches.count) {
                [self.items removeObjectsAtIndexes:matches];
            }
            [self.selectedAids minusSet:removedSet];
            [self rebuildFilteredItems];
            [self updateFooter];
        }
        if (error || removedAids.count < aids.count) {
            [self updateSelectionBarState];
            BNShowToast(error.localizedDescription ?: @"部分视频移出失败，请重试", YES);
            return;
        }
        [self exitSelectionMode];
        BNShowToast([NSString stringWithFormat:@"已移出 %lu 个视频", (unsigned long)removedAids.count], NO);
        if (self.items.count == 0) [self showEmpty];
    }];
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
                           title:@"登录后使用稍后再看"
                         message:@"在视频详情页点按“稍后再看”，内容会同步到账号。"
                      retryTitle:@"登录"];
    self.stateView.hidden = NO;
    [self updateHeader];
}

- (void)showEmpty {
    [self.stateView configureKind:BNStateKindEmpty
                           title:@"稍后再看是空的"
                         message:@"在视频详情页点按“稍后再看”即可添加。"
                      retryTitle:@"重新加载"];
    self.stateView.hidden = NO;
}

- (void)showError:(NSString *)message {
    [self.stateView configureKind:BNStateKindError
                           title:@"稍后再看没能加载出来"
                         message:message.length ? message : @"请检查网络后重试"
                      retryTitle:@"重试"];
    self.stateView.hidden = NO;
}

- (void)updateHeader {
    self.headerView.detail = self.items.count ? [NSString stringWithFormat:@"%lu 个视频", (unsigned long)self.items.count] : @"";
}

- (void)updateFooter {
    BNLoadMoreFooterState state = BNLoadMoreFooterStateIdle;
    if (self.loadingMore) state = BNLoadMoreFooterStateLoading;
    else if (self.footerRetry) state = BNLoadMoreFooterStateRetry;
    else if (!self.hasMore && self.items.count > 0) state = BNLoadMoreFooterStateEnd;
    BNUpdateTableFooter(self.tableView, self.listFooter, state != BNLoadMoreFooterStateIdle);
    [self.listFooter setState:state];
    [self.gridFooter setState:state];
}

#pragma mark - Table (List Mode)

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.filteredItems.count;
}

- (void)configureRowCell:(BNSelectableVideoRowCell *)cell forItem:(BNLaterItem *)item {
    if (cell.tag != 0 && cell.tag != self.themeEpoch) {
        [cell applyTheme];
    }
    cell.tag = self.themeEpoch;
    BNVideo *video = item.video;
    NSMutableArray *meta = [NSMutableArray array];
    if (video.author.length) [meta addObject:video.author];
    if (item.addedAt > 0) [meta addObject:[NSString stringWithFormat:@"保存于 %@", BNFormatDate(item.addedAt)]];
    [cell configureWithVideo:video
                        meta:[meta componentsJoinedByString:@" · "]
                trailingText:nil
           primaryActionTitle:(self.editingSelection ? nil : @"▶ 播放")];
    [cell configureProgressSeconds:item.progress duration:video.duration completed:NO show:(item.progress > 0 && video.duration > 0)];
    cell.removeHandler = nil;
    if (self.editingSelection) {
        cell.primaryActionHandler = nil;
    } else {
        __weak typeof(self) weakSelf = self;
        cell.primaryActionHandler = ^{
            if (weakSelf.videoSelectionHandler) weakSelf.videoSelectionHandler(video);
        };
    }
    [cell setEditingMode:self.editingSelection selected:[self.selectedAids containsObject:@(video.aid)]];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BNSelectableVideoRowCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row" forIndexPath:indexPath];
    [self configureRowCell:cell forItem:self.filteredItems[indexPath.row]];
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView != self.tableView || ![cell isKindOfClass:BNSelectableVideoRowCell.class]) return;
    if (indexPath.row >= (NSInteger)self.filteredItems.count) return;
    BNVideo *video = self.filteredItems[indexPath.row].video;
    [(BNSelectableVideoRowCell *)cell setEditingMode:self.editingSelection selected:[self.selectedAids containsObject:@(video.aid)]];
    if (self.filteredItems.count > 0 && indexPath.row >= (NSInteger)self.filteredItems.count - 10) [self loadMore];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.row >= (NSInteger)self.filteredItems.count) return;
    BNVideo *video = self.filteredItems[indexPath.row].video;
    if (self.editingSelection) {
        [self toggleAidSelected:video.aid atIndexPath:indexPath];
        return;
    }
    if (self.videoSelectionHandler) self.videoSelectionHandler(video);
}

#pragma mark - Collection (Grid Mode)

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return self.filteredItems.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    BNVideoCardCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"video" forIndexPath:indexPath];
    BOOL solidOpaque = ![BNBackgroundManager sharedManager].hasActiveBackground;
    cell.surfaceBackgroundColor = solidOpaque ? [[BNTheme sharedTheme] color:BNColorRoleBackground] : nil;
    BNLaterItem *item = self.filteredItems[indexPath.item];
    double progress = item.video.duration > 0 ? MIN(1.0, MAX(0.0, (double)item.progress / (double)item.video.duration)) : 0;
    [cell configureWithVideo:item.video status:nil progress:progress];
    [cell setRemoveHandler:nil];
    [cell setEditingMode:self.editingSelection selected:[self.selectedAids containsObject:@(item.video.aid)]];
    [cell applyTheme];
    return cell;
}

- (UICollectionReusableView *)collectionView:(UICollectionView *)collectionView
           viewForSupplementaryElementOfKind:(NSString *)kind
                                 atIndexPath:(NSIndexPath *)indexPath {
    BNLoadMoreFooter *footer = [collectionView dequeueReusableSupplementaryViewOfKind:kind
                                                                  withReuseIdentifier:@"footer"
                                                                         forIndexPath:indexPath];
    self.gridFooter = footer;
    __weak typeof(self) weakSelf = self;
    footer.retryHandler = ^{ [weakSelf loadMore]; };
    [footer applyTheme];
    [self updateFooter];
    return footer;
}

- (void)collectionView:(UICollectionView *)collectionView willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)indexPath {
    if ([cell isKindOfClass:[BNVideoCardCell class]]) [(BNVideoCardCell *)cell applyTheme];
    if (self.filteredItems.count > 0 && indexPath.item >= (NSInteger)self.filteredItems.count - 10) [self loadMore];
}

- (void)collectionView:(UICollectionView *)collectionView prefetchItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (NSIndexPath *indexPath in indexPaths) {
        if (indexPath.item < 0 || indexPath.item >= (NSInteger)self.filteredItems.count) continue;
        id existing = self.prefetchTokens[indexPath];
        if (existing) {
            [loader cancelImageLoad:existing];
            [self.prefetchTokens removeObjectForKey:indexPath];
        }
        NSString *cover = self.filteredItems[indexPath.item].video.cover;
        if (!cover.length) continue;
        id token = [loader prefetchImageAtURL:cover targetWidth:240];
        if (token) self.prefetchTokens[indexPath] = token;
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

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.item >= (NSInteger)self.filteredItems.count) return;
    BNVideo *video = self.filteredItems[indexPath.item].video;
    if (self.editingSelection) {
        [self toggleAidSelected:video.aid atIndexPath:indexPath];
        return;
    }
    if (self.videoSelectionHandler) self.videoSelectionHandler(video);
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    BOOL activeTable = (scrollView == self.tableView && !self.gridMode);
    BOOL activeGrid = (scrollView == self.collectionView && self.gridMode);
    if (!activeTable && !activeGrid) return;
    self.lastScrollY = scrollView.contentOffset.y;
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    BOOL activeTable = (scrollView == self.tableView && !self.gridMode);
    BOOL activeGrid = (scrollView == self.collectionView && self.gridMode);
    if (!activeTable && !activeGrid) return;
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
        if (self.searchField.isFirstResponder || self.filteredItems.count == 0) {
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
    CGFloat preloadDistance = MAX(900.0, viewHeight * 1.4);
    CGFloat remaining = scrollView.contentSize.height - viewHeight - scrollView.contentOffset.y;
    if (remaining <= preloadDistance) [self loadMore];
}

@end
