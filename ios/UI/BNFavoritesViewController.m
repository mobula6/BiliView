#import "BNFavoritesViewController.h"
#import "BNTheme.h"
#import "BNBackgroundManager.h"
#import "BNComponents.h"
#import "BNBiliClient.h"
#import "BNCore.h"
#import "bili_core.h"
#import "BNPersonalModels.h"
#import "BNSocial.h"
#import "BNVideoCardCell.h"
#import "BNVideoGridLayout.h"
#import "BNImageLoader.h"
#import "BNAccountSession.h"
#import "BNAccountButton.h"
#import "BNTrace.h"
#import "BNAutomation.h"

NSNotificationName const BNFavoriteDidChangeNotification = @"BNFavoriteDidChangeNotification";
static NSString * const BNFavoritesGridModeKey = @"BNFavoritesGridMode";

@interface BNFavFolderCell : UITableViewCell
@property (nonatomic, strong) BNIconBadgeView *iconBadge;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) UIImageView *chevronView;
@property (nonatomic, strong) UIView *separator;
@property (nonatomic, assign) BOOL folderSelected;
@property (nonatomic, assign) BOOL hasAppliedTheme;
@property (nonatomic, assign) BOOL appliedDark;
- (void)configureWithFolder:(BNFavFolder *)folder selected:(BOOL)selected isLast:(BOOL)isLast;
- (void)applyTheme;
@end

@implementation BNFavFolderCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
    self.clipsToBounds = YES;

    _iconBadge = [[BNIconBadgeView alloc] initWithIcon:@"folder" iconSize:BNIconSizeMedium badgeSide:34];
    [self.contentView addSubview:_iconBadge];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.numberOfLines = 1;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.contentView addSubview:_titleLabel];

    _countLabel = [UILabel new];
    _countLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _countLabel.numberOfLines = 1;
    [self.contentView addSubview:_countLabel];

    _chevronView = [UIImageView new];
    _chevronView.translatesAutoresizingMaskIntoConstraints = NO;
    _chevronView.contentMode = UIViewContentModeScaleAspectFit;
    [self.contentView addSubview:_chevronView];

    _separator = [UIView new];
    _separator.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:_separator];

    [NSLayoutConstraint activateConstraints:@[
        [_iconBadge.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:BNSpace12],
        [_iconBadge.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:_iconBadge.trailingAnchor constant:BNSpace12],
        [_titleLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:10],
        [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_chevronView.leadingAnchor constant:-BNSpace8],
        [_countLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_countLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:BNSpace2],
        [_countLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_chevronView.leadingAnchor constant:-BNSpace8],
        [_chevronView.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-BNSpace12],
        [_chevronView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        [_chevronView.widthAnchor constraintEqualToConstant:BNIconSizeSmall],
        [_chevronView.heightAnchor constraintEqualToConstant:BNIconSizeSmall],
        [_separator.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_separator.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-BNSpace12],
        [_separator.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor],
        [_separator.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],
    ]];
    [self applyTheme];
    return self;
}

- (void)configureWithFolder:(BNFavFolder *)folder selected:(BOOL)selected isLast:(BOOL)isLast {
    self.titleLabel.text = folder.title.length ? folder.title : @"收藏夹";
    self.countLabel.text = [NSString stringWithFormat:@"%@ 个视频", BNFormatCount(folder.mediaCount)];
    self.folderSelected = selected;
    self.iconBadge.highlightedStyle = selected;
    self.separator.hidden = selected || isLast;
    [self updateSelectionColors];
}

- (void)updateSelectionColors {
    BNTheme *theme = [BNTheme sharedTheme];
    self.backgroundColor = self.folderSelected ? [theme color:BNColorRoleAccentSoft] : UIColor.clearColor;
    self.titleLabel.textColor = self.folderSelected ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextPrimary];
    self.countLabel.textColor = self.folderSelected ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextTertiary];
    self.chevronView.tintColor = self.folderSelected ? [theme color:BNColorRoleAccent] : [theme color:BNColorRoleTextTertiary];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL changed = !self.hasAppliedTheme || self.appliedDark != theme.isDark;
    self.hasAppliedTheme = YES;
    self.appliedDark = theme.isDark;
    [self.iconBadge applyTheme];
    if (changed) {
        self.titleLabel.font = [theme font:BNTextRoleButton];
        self.countLabel.font = [theme font:BNTextRoleMicro];
        self.chevronView.image = [theme iconNamed:@"chevron-right" size:BNIconSizeSmall filled:NO];
        self.separator.backgroundColor = [theme color:BNColorRoleSeparator];
    }
    [self updateSelectionColors];
}

@end

@interface BNFavFolderChipCell : UICollectionViewCell
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, assign) BOOL folderSelected;
- (void)configureWithFolder:(BNFavFolder *)folder selected:(BOOL)selected;
+ (CGSize)sizeForFolder:(BNFavFolder *)folder font:(UIFont *)font;
- (void)applyTheme;
@end

@implementation BNFavFolderChipCell

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.contentView.clipsToBounds = YES;
    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.numberOfLines = 1;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    [self.contentView addSubview:_titleLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_titleLabel.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:12],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-12],
        [_titleLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
    ]];
    [self applyTheme];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.contentView.layer.cornerRadius = CGRectGetHeight(self.contentView.bounds) / 2.0;
}

+ (NSString *)labelTextForFolder:(BNFavFolder *)folder {
    NSString *name = folder.title.length ? folder.title : @"收藏夹";
    if (folder.mediaCount > 0) {
        return [NSString stringWithFormat:@"%@ (%@)", name, BNFormatCount(folder.mediaCount)];
    }
    return name;
}

+ (CGSize)sizeForFolder:(BNFavFolder *)folder font:(UIFont *)font {
    NSString *text = [self labelTextForFolder:folder];
    CGFloat w = ceil([text sizeWithAttributes:@{NSFontAttributeName: font}].width) + BNSpace24;
    return CGSizeMake(MAX(68.0, MIN(220.0, w)), BNSpace32);
}

- (void)configureWithFolder:(BNFavFolder *)folder selected:(BOOL)selected {
    _folderSelected = selected;
    self.titleLabel.text = [BNFavFolderChipCell labelTextForFolder:folder];
    [self applyTheme];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.contentView.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    self.titleLabel.font = [theme font:BNTextRoleButton];
    if (self.folderSelected) {
        self.contentView.backgroundColor = [theme color:BNColorRoleAccentSoft];
        self.contentView.layer.borderColor = [[theme color:BNColorRoleAccent] CGColor];
        self.titleLabel.textColor = [theme color:BNColorRoleAccentText];
    } else {
        self.contentView.backgroundColor = [theme color:BNColorRoleControlFill];
        self.contentView.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
        self.titleLabel.textColor = [theme color:BNColorRoleTextSecondary];
    }
}

@end

@interface BNFavBulkBar : UIView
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

@implementation BNFavBulkBar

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
    [_deleteButton setTitle:@"移除" forState:UIControlStateNormal];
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
    [self.deleteButton setTitle:(busy ? @"移除中…" : (selected > 0 ? [NSString stringWithFormat:@"移除 (%ld)", (long)selected] : @"移除"))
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

@interface BNFavoritesHitButton : UIButton
@end

@implementation BNFavoritesHitButton

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat dx = MIN(0.0, (CGRectGetWidth(self.bounds) - BNTouchTargetMin) * 0.5);
    CGFloat dy = MIN(0.0, (CGRectGetHeight(self.bounds) - BNTouchTargetMin) * 0.5);
    return CGRectContainsPoint(CGRectInset(self.bounds, dx, dy), point);
}

@end

@interface BNFavoritesViewController () <UITableViewDataSource, UITableViewDelegate, UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDelegateFlowLayout, UICollectionViewDataSourcePrefetching, UIGestureRecognizerDelegate>
@property (nonatomic, strong, nullable) BNBackdropView *backdropView;
@property (nonatomic, strong) BNSubpageHeaderView *headerView;
@property (nonatomic, strong) UIView *trailingBar;
@property (nonatomic, strong) UICollectionView *folderStrip;
@property (nonatomic, strong) UIView *leftPanel;
@property (nonatomic, strong) UILabel *foldersHeaderLabel;
@property (nonatomic, strong) UIView *leftHeaderDivider;
@property (nonatomic, strong) UITableView *folderTable;
@property (nonatomic, strong) UIView *rightPanel;
@property (nonatomic, strong) UIView *rightHeaderContainer;
@property (nonatomic, strong) UIView *rightHeaderView;
@property (nonatomic, strong) BNIconBadgeView *folderBadge;
@property (nonatomic, strong) UILabel *folderTitleLabel;
@property (nonatomic, strong) UILabel *folderDetailLabel;
@property (nonatomic, strong) UIButton *multiSelectButton;
@property (nonatomic, strong) BNIconButton *layoutToggleButton;
@property (nonatomic, strong) UIView *rightHeaderDivider;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) BNVideoGridLayout *layout;
@property (nonatomic, strong) UIRefreshControl *listRefreshControl;
@property (nonatomic, strong) UIRefreshControl *gridRefreshControl;
@property (nonatomic, strong) BNFavBulkBar *bulkBar;
@property (nonatomic, strong) BNStateView *stateView;
@property (nonatomic, strong) BNLoadMoreFooter *listFooter;
@property (nonatomic, strong) BNLoadMoreFooter *gridFooter;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *wideConstraints;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *compactConstraints;
@property (nonatomic, strong) NSLayoutConstraint *headerTopConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *leftPanelLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *leftPanelBottomConstraint;
@property (nonatomic, strong) NSLayoutConstraint *wideRightTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *compactRightLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *compactRightTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *compactRightBottomConstraint;
@property (nonatomic, strong) NSLayoutConstraint *folderBadgeLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *multiSelectZeroWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *multiSelectToToggleGap;
@property (nonatomic, strong) NSLayoutConstraint *tableLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *tableTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *bulkBarLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *bulkBarTrailingConstraint;
@property (nonatomic, strong) NSMutableArray<BNFavFolder *> *folders;
@property (nonatomic, strong) NSMutableArray<BNFavMedia *> *items;
@property (nonatomic, strong) BNFavFolder *selectedFolder;
@property (nonatomic, assign) BOOL compactLayout;
@property (nonatomic, assign) BOOL rightHeaderCollapsed;
@property (nonatomic, assign) CGFloat lastScrollY;
@property (nonatomic, assign) BOOL gridMode;
@property (nonatomic, assign) BOOL needsListReload;
@property (nonatomic, assign) BOOL needsGridReload;
@property (nonatomic, assign) BOOL editingSelection;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *selectedAids;
@property (nonatomic, assign) BOOL batchDeleting;
@property (nonatomic, assign) BOOL loadingFolders;
@property (nonatomic, assign) BOOL foldersFailed;
@property (nonatomic, copy, nullable) NSString *foldersError;
@property (nonatomic, assign) BOOL loadingContent;
@property (nonatomic, assign) BOOL loadingMore;
@property (nonatomic, assign) BOOL contentFailed;
@property (nonatomic, assign) BOOL footerRetry;
@property (nonatomic, assign) BOOL hasMore;
@property (nonatomic, assign) BOOL didLoad;
@property (nonatomic, assign) BOOL refreshOnAppear;
@property (nonatomic, assign) NSInteger generation;
@property (nonatomic, assign) CGFloat lastCollectionWidth;
@property (nonatomic, assign) CGFloat lastFolderStripWidth;
@property (nonatomic, strong) NSMutableDictionary<NSIndexPath *, id> *prefetchTokens;
@end

@implementation BNFavoritesViewController

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (!self) return nil;
    _folders = [NSMutableArray array];
    _items = [NSMutableArray array];
    _selectedAids = [NSMutableSet set];
    _prefetchTokens = [NSMutableDictionary dictionary];
    _hasMore = YES;
    NSString *envLayout = BNAutomationValue(@"BN_FAVORITES_LAYOUT");
    if ([envLayout isEqualToString:@"grid"] || [envLayout isEqualToString:@"card"]) {
        _gridMode = YES;
    } else if ([envLayout isEqualToString:@"list"]) {
        _gridMode = NO;
    } else {
        _gridMode = [[NSUserDefaults standardUserDefaults] boolForKey:BNFavoritesGridModeKey];
    }
    self.title = @"收藏夹";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];
    _backdropView = BNAttachBackdropToView(self.view);

    _headerView = [BNSubpageHeaderView new];
    _headerView.title = @"收藏夹";
    __weak typeof(self) weakSelf = self;
    _headerView.backHandler = ^{ [weakSelf.navigationController popViewControllerAnimated:YES]; };

    _trailingBar = [UIView new];
    _trailingBar.translatesAutoresizingMaskIntoConstraints = NO;
    _multiSelectButton = [BNFavoritesHitButton buttonWithType:UIButtonTypeSystem];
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
        [_multiSelectButton.leadingAnchor constraintEqualToAnchor:_trailingBar.leadingAnchor],
        [_multiSelectButton.centerYAnchor constraintEqualToAnchor:_trailingBar.centerYAnchor],
        [_multiSelectButton.heightAnchor constraintEqualToConstant:BNSpace32],
        _multiSelectToToggleGap,
        [_layoutToggleButton.trailingAnchor constraintEqualToAnchor:_trailingBar.trailingAnchor],
        [_layoutToggleButton.centerYAnchor constraintEqualToAnchor:_trailingBar.centerYAnchor],
    ]];
    [_headerView setTrailingView:_trailingBar];
    [self.view addSubview:_headerView];

    _leftPanel = [UIView new];
    _leftPanel.translatesAutoresizingMaskIntoConstraints = NO;
    _leftPanel.clipsToBounds = YES;
    [self.view addSubview:_leftPanel];

    _foldersHeaderLabel = [UILabel new];
    _foldersHeaderLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _foldersHeaderLabel.text = @"我的收藏夹";
    [_leftPanel addSubview:_foldersHeaderLabel];

    _leftHeaderDivider = [UIView new];
    _leftHeaderDivider.translatesAutoresizingMaskIntoConstraints = NO;
    [_leftPanel addSubview:_leftHeaderDivider];

    _folderTable = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _folderTable.translatesAutoresizingMaskIntoConstraints = NO;
    _folderTable.backgroundColor = UIColor.clearColor;
    _folderTable.separatorStyle = UITableViewCellSeparatorStyleNone;
    _folderTable.rowHeight = 58;
    _folderTable.alwaysBounceVertical = YES;
    _folderTable.alwaysBounceHorizontal = NO;
    _folderTable.showsHorizontalScrollIndicator = NO;
    _folderTable.dataSource = self;
    _folderTable.delegate = self;
    _folderTable.contentInset = UIEdgeInsetsMake(8, 0, 8, 0);
    [_folderTable registerClass:BNFavFolderCell.class forCellReuseIdentifier:@"folder"];
    [_leftPanel addSubview:_folderTable];

    _rightPanel = [UIView new];
    _rightPanel.translatesAutoresizingMaskIntoConstraints = NO;
    _rightPanel.clipsToBounds = YES;
    [self.view addSubview:_rightPanel];

    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _tableView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableView.backgroundColor = UIColor.clearColor;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.alwaysBounceVertical = YES;
    _tableView.alwaysBounceHorizontal = NO;
    _tableView.showsHorizontalScrollIndicator = NO;
    _tableView.hidden = self.gridMode;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.rowHeight = 114;
    _tableView.estimatedRowHeight = 0;
    _tableView.contentInset = UIEdgeInsetsMake(48.0 + BNSpace8, 0, BNSpace24, 0);
    _tableView.scrollIndicatorInsets = UIEdgeInsetsMake(48.0, 0, BNSpace24, 0);
    [_tableView registerClass:BNSelectableVideoRowCell.class forCellReuseIdentifier:@"row"];
    [_rightPanel addSubview:_tableView];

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

    _layout = [BNVideoGridLayout new];
    _layout.gap = BNLayoutGridGap;
    _layout.lineGap = BNLayoutGridLineGap;
    _layout.sectionInset = UIEdgeInsetsMake(BNSpace12, BNLayoutPanelInset, BNSpace24, BNLayoutPanelInset);
    _collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:_layout];
    _collectionView.translatesAutoresizingMaskIntoConstraints = NO;
    _collectionView.backgroundColor = UIColor.clearColor;
    _collectionView.alwaysBounceVertical = YES;
    _collectionView.alwaysBounceHorizontal = NO;
    _collectionView.showsHorizontalScrollIndicator = NO;
    _collectionView.hidden = !self.gridMode;
    _collectionView.contentInset = UIEdgeInsetsMake(48.0, 0, 0, 0);
    _collectionView.scrollIndicatorInsets = UIEdgeInsetsMake(48.0, 0, 0, 0);
    _collectionView.dataSource = self;
    _collectionView.delegate = self;
    _collectionView.prefetchDataSource = self;
    [_collectionView registerClass:BNVideoCardCell.class forCellWithReuseIdentifier:@"video"];
    [_collectionView registerClass:BNLoadMoreFooter.class
        forSupplementaryViewOfKind:UICollectionElementKindSectionFooter
               withReuseIdentifier:@"footer"];
    [_rightPanel addSubview:_collectionView];

    UILongPressGestureRecognizer *gridLongPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleGridLongPress:)];
    gridLongPress.minimumPressDuration = 0.45;
    gridLongPress.delegate = self;
    [_collectionView addGestureRecognizer:gridLongPress];

    _gridRefreshControl = [[UIRefreshControl alloc] init];
    [_gridRefreshControl addTarget:self action:@selector(pulledToRefresh) forControlEvents:UIControlEventValueChanged];
    _collectionView.refreshControl = _gridRefreshControl;

    _rightHeaderContainer = [UIView new];
    _rightHeaderContainer.translatesAutoresizingMaskIntoConstraints = NO;
    _rightHeaderContainer.clipsToBounds = YES;
    [_rightPanel addSubview:_rightHeaderContainer];

    _rightHeaderView = [UIView new];
    _rightHeaderView.translatesAutoresizingMaskIntoConstraints = NO;
    [_rightHeaderContainer addSubview:_rightHeaderView];

    _folderBadge = [[BNIconBadgeView alloc] initWithIcon:@"folder" iconSize:BNIconSizeSmall badgeSide:28];
    [_rightHeaderView addSubview:_folderBadge];

    _folderTitleLabel = [UILabel new];
    _folderTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _folderTitleLabel.numberOfLines = 1;
    _folderTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_rightHeaderView addSubview:_folderTitleLabel];

    _folderDetailLabel = [UILabel new];
    _folderDetailLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _folderDetailLabel.textAlignment = NSTextAlignmentRight;
    [_folderDetailLabel setContentCompressionResistancePriority:900 forAxis:UILayoutConstraintAxisHorizontal];
    [_folderDetailLabel setContentHuggingPriority:900 forAxis:UILayoutConstraintAxisHorizontal];
    [_rightHeaderView addSubview:_folderDetailLabel];

    UICollectionViewFlowLayout *stripLayout = [UICollectionViewFlowLayout new];
    stripLayout.scrollDirection = UICollectionViewScrollDirectionHorizontal;
    stripLayout.minimumInteritemSpacing = BNSpace8;
    stripLayout.minimumLineSpacing = BNSpace8;
    _folderStrip = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:stripLayout];
    _folderStrip.translatesAutoresizingMaskIntoConstraints = NO;
    _folderStrip.backgroundColor = UIColor.clearColor;
    _folderStrip.alwaysBounceHorizontal = YES;
    _folderStrip.alwaysBounceVertical = NO;
    _folderStrip.showsHorizontalScrollIndicator = NO;
    _folderStrip.showsVerticalScrollIndicator = NO;
    _folderStrip.contentInset = UIEdgeInsetsMake(BNSpace8, BNLayoutPanelInset, BNSpace8, BNLayoutPanelInset);
    _folderStrip.hidden = YES;
    _folderStrip.dataSource = self;
    _folderStrip.delegate = self;
    [_folderStrip registerClass:BNFavFolderChipCell.class forCellWithReuseIdentifier:@"folderChip"];
    [_rightHeaderView addSubview:_folderStrip];

    _rightHeaderDivider = [UIView new];
    _rightHeaderDivider.translatesAutoresizingMaskIntoConstraints = NO;
    [_rightHeaderView addSubview:_rightHeaderDivider];

    _stateView = [BNStateView new];
    _stateView.hidden = YES;
    _stateView.retryHandler = ^{ [weakSelf retryTapped]; };
    [_rightPanel addSubview:_stateView];

    _bulkBar = [BNFavBulkBar new];
    _bulkBar.hidden = YES;
    _bulkBar.selectAllHandler = ^{ [weakSelf toggleSelectAll]; };
    _bulkBar.doneHandler = ^{ [weakSelf exitSelectionMode]; };
    _bulkBar.deleteHandler = ^{ [weakSelf confirmBatchRemove]; };
    [_rightPanel addSubview:_bulkBar];

    _headerTopConstraint = [_headerView.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:BNSpace8];
    _headerLeadingConstraint = [_headerView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _headerTrailingConstraint = [_headerView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _leftPanelLeadingConstraint = [_leftPanel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _leftPanelBottomConstraint = [_leftPanel.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-BNLayoutEdgeWide];
    _wideRightTrailingConstraint = [_rightPanel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _compactRightLeadingConstraint = [_rightPanel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _compactRightTrailingConstraint = [_rightPanel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _compactRightBottomConstraint = [_rightPanel.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-BNLayoutEdgeWide];
    _folderBadgeLeadingConstraint = [_folderBadge.leadingAnchor constraintEqualToAnchor:_rightHeaderView.leadingAnchor constant:BNLayoutPanelInset];
    _tableLeadingConstraint = [_tableView.leadingAnchor constraintEqualToAnchor:_rightPanel.leadingAnchor constant:BNLayoutPanelInset];
    _tableTrailingConstraint = [_tableView.trailingAnchor constraintEqualToAnchor:_rightPanel.trailingAnchor constant:-BNLayoutPanelInset];
    _bulkBarLeadingConstraint = [_bulkBar.leadingAnchor constraintEqualToAnchor:_rightPanel.leadingAnchor constant:BNLayoutPanelInset];
    _bulkBarTrailingConstraint = [_bulkBar.trailingAnchor constraintEqualToAnchor:_rightPanel.trailingAnchor constant:-BNLayoutPanelInset];

    [NSLayoutConstraint activateConstraints:@[
        _headerTopConstraint,
        _headerLeadingConstraint,
        _headerTrailingConstraint,
        [_headerView.heightAnchor constraintEqualToConstant:52],

        [_foldersHeaderLabel.topAnchor constraintEqualToAnchor:_leftPanel.topAnchor constant:BNSpace12],
        [_foldersHeaderLabel.leadingAnchor constraintEqualToAnchor:_leftPanel.leadingAnchor constant:BNLayoutPanelInset],
        [_foldersHeaderLabel.trailingAnchor constraintEqualToAnchor:_leftPanel.trailingAnchor constant:-BNLayoutPanelInset],
        [_foldersHeaderLabel.heightAnchor constraintEqualToConstant:BNSpace24],
        [_leftHeaderDivider.topAnchor constraintEqualToAnchor:_foldersHeaderLabel.bottomAnchor constant:BNSpace12],
        [_leftHeaderDivider.leadingAnchor constraintEqualToAnchor:_leftPanel.leadingAnchor],
        [_leftHeaderDivider.trailingAnchor constraintEqualToAnchor:_leftPanel.trailingAnchor],
        [_leftHeaderDivider.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],
        [_folderTable.topAnchor constraintEqualToAnchor:_leftHeaderDivider.bottomAnchor],
        [_folderTable.leadingAnchor constraintEqualToAnchor:_leftPanel.leadingAnchor constant:BNSpace8],
        [_folderTable.trailingAnchor constraintEqualToAnchor:_leftPanel.trailingAnchor constant:-BNSpace8],
        [_folderTable.bottomAnchor constraintEqualToAnchor:_leftPanel.bottomAnchor],

        [_rightHeaderContainer.topAnchor constraintEqualToAnchor:_rightPanel.topAnchor],
        [_rightHeaderContainer.leadingAnchor constraintEqualToAnchor:_rightPanel.leadingAnchor],
        [_rightHeaderContainer.trailingAnchor constraintEqualToAnchor:_rightPanel.trailingAnchor],
        [_rightHeaderContainer.heightAnchor constraintEqualToConstant:48],

        [_rightHeaderView.topAnchor constraintEqualToAnchor:_rightHeaderContainer.topAnchor],
        [_rightHeaderView.leadingAnchor constraintEqualToAnchor:_rightHeaderContainer.leadingAnchor],
        [_rightHeaderView.trailingAnchor constraintEqualToAnchor:_rightHeaderContainer.trailingAnchor],
        [_rightHeaderView.bottomAnchor constraintEqualToAnchor:_rightHeaderContainer.bottomAnchor],

        [_folderBadge.centerYAnchor constraintEqualToAnchor:_rightHeaderView.centerYAnchor],
        _folderBadgeLeadingConstraint,
        [_folderTitleLabel.centerYAnchor constraintEqualToAnchor:_rightHeaderView.centerYAnchor],
        [_folderTitleLabel.leadingAnchor constraintEqualToAnchor:_folderBadge.trailingAnchor constant:BNSpace12],
        [_folderTitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_folderDetailLabel.leadingAnchor constant:-BNSpace12],
        [_folderDetailLabel.centerYAnchor constraintEqualToAnchor:_rightHeaderView.centerYAnchor],
        [_folderDetailLabel.trailingAnchor constraintEqualToAnchor:_rightHeaderView.trailingAnchor constant:-BNLayoutPanelInset],

        [_folderStrip.topAnchor constraintEqualToAnchor:_rightHeaderView.topAnchor],
        [_folderStrip.leadingAnchor constraintEqualToAnchor:_rightHeaderView.leadingAnchor],
        [_folderStrip.trailingAnchor constraintEqualToAnchor:_rightHeaderView.trailingAnchor],
        [_folderStrip.bottomAnchor constraintEqualToAnchor:_rightHeaderDivider.topAnchor],

        [_rightHeaderDivider.leadingAnchor constraintEqualToAnchor:_rightHeaderView.leadingAnchor],
        [_rightHeaderDivider.trailingAnchor constraintEqualToAnchor:_rightHeaderView.trailingAnchor],
        [_rightHeaderDivider.bottomAnchor constraintEqualToAnchor:_rightHeaderView.bottomAnchor],
        [_rightHeaderDivider.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],

        [_tableView.topAnchor constraintEqualToAnchor:_rightPanel.topAnchor],
        _tableLeadingConstraint,
        _tableTrailingConstraint,
        [_tableView.bottomAnchor constraintEqualToAnchor:_rightPanel.bottomAnchor],

        [_collectionView.topAnchor constraintEqualToAnchor:_rightPanel.topAnchor],
        [_collectionView.leadingAnchor constraintEqualToAnchor:_rightPanel.leadingAnchor],
        [_collectionView.trailingAnchor constraintEqualToAnchor:_rightPanel.trailingAnchor],
        [_collectionView.bottomAnchor constraintEqualToAnchor:_rightPanel.bottomAnchor],

        [_stateView.centerXAnchor constraintEqualToAnchor:_rightPanel.centerXAnchor],
        [_stateView.centerYAnchor constraintEqualToAnchor:_rightPanel.centerYAnchor constant:BNSpace12],
        [_stateView.widthAnchor constraintLessThanOrEqualToConstant:420],
        [_stateView.leadingAnchor constraintGreaterThanOrEqualToAnchor:_rightPanel.leadingAnchor constant:BNLayoutPanelInset],
        [_stateView.trailingAnchor constraintLessThanOrEqualToAnchor:_rightPanel.trailingAnchor constant:-BNLayoutPanelInset],

        _bulkBarLeadingConstraint,
        _bulkBarTrailingConstraint,
        [_bulkBar.bottomAnchor constraintEqualToAnchor:_rightPanel.bottomAnchor constant:-BNLayoutPanelInset],
        [_bulkBar.heightAnchor constraintEqualToConstant:56],
    ]];

    _wideConstraints = @[
        [_leftPanel.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor constant:BNSpace8],
        _leftPanelLeadingConstraint,
        _leftPanelBottomConstraint,
        [_leftPanel.widthAnchor constraintEqualToConstant:268],

        [_rightPanel.topAnchor constraintEqualToAnchor:_leftPanel.topAnchor],
        [_rightPanel.leadingAnchor constraintEqualToAnchor:_leftPanel.trailingAnchor constant:BNLayoutGridGap],
        _wideRightTrailingConstraint,
        [_rightPanel.bottomAnchor constraintEqualToAnchor:_leftPanel.bottomAnchor],
    ];

    _compactConstraints = @[
        [_rightPanel.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor constant:BNSpace8],
        _compactRightLeadingConstraint,
        _compactRightTrailingConstraint,
        _compactRightBottomConstraint,
    ];

    [self updateResponsiveLayoutForSize:self.view.bounds.size];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNBackgroundDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountChanged:) name:BNAccountDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(favoriteChanged:) name:BNFavoriteDidChangeNotification object:nil];
    [self applyTheme];
    if (!self.didLoad && !self.loadingFolders) [self loadFolders];
}

- (void)updateRightScrollInsetsPreservingTop {
    CGFloat oldTableTop = self.tableView.contentInset.top;
    CGFloat oldGridTop = self.collectionView.contentInset.top;
    BOOL initialAttach = (self.view.window == nil || (!self.didLoad && self.items.count == 0));
    BOOL tableAtTop = initialAttach || (self.tableView.contentOffset.y + oldTableTop <= 2.0);
    BOOL gridAtTop = initialAttach || (self.collectionView.contentOffset.y + oldGridTop <= 2.0);

    CGFloat tableBottom = self.editingSelection ? 86.0 : BNSpace24;
    CGFloat gridBottom = self.editingSelection ? 72.0 : 0.0;
    CGFloat indicatorTop = self.rightHeaderCollapsed ? 0.0 : 48.0;

    self.tableView.contentInset = UIEdgeInsetsMake(48.0 + BNSpace8, 0.0, tableBottom, 0.0);
    self.tableView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, tableBottom, 0.0);
    self.collectionView.contentInset = UIEdgeInsetsMake(48.0, 0.0, gridBottom, 0.0);
    self.collectionView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, gridBottom, 0.0);

    if (initialAttach && tableAtTop) {
        [self.tableView setContentOffset:CGPointMake(0.0, -self.tableView.contentInset.top) animated:NO];
    }
    if (initialAttach && gridAtTop) {
        [self.collectionView setContentOffset:CGPointMake(0.0, -self.collectionView.contentInset.top) animated:NO];
    }
    UIScrollView *active = self.gridMode ? (UIScrollView *)self.collectionView : self.tableView;
    if (initialAttach || active.contentOffset.y + active.contentInset.top <= 2.0) {
        self.lastScrollY = -active.contentInset.top;
    }
}

- (void)setRightHeaderCollapsed:(BOOL)collapsed animated:(BOOL)animated {
    if (self.items.count == 0) {
        collapsed = NO;
    }
    if (self.rightHeaderCollapsed == collapsed) return;
    self.rightHeaderCollapsed = collapsed;
    CGAffineTransform targetTransform = collapsed
        ? CGAffineTransformMakeTranslation(0.0, -48.0)
        : CGAffineTransformIdentity;
    CGFloat targetAlpha = collapsed ? 0.0 : 1.0;
    self.rightHeaderContainer.userInteractionEnabled = !collapsed;

    CGFloat tableBottom = self.editingSelection ? 86.0 : BNSpace24;
    CGFloat gridBottom = self.editingSelection ? 72.0 : 0.0;
    CGFloat indicatorTop = collapsed ? 0.0 : 48.0;
    self.tableView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, tableBottom, 0.0);
    self.collectionView.scrollIndicatorInsets = UIEdgeInsetsMake(indicatorTop, 0.0, gridBottom, 0.0);

    if (animated && ![BNTheme sharedTheme].reduceMotion && self.view.window != nil) {
        [UIView animateWithDuration:BNMotionFade
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            self.rightHeaderView.transform = targetTransform;
            self.rightHeaderView.alpha = targetAlpha;
        } completion:nil];
    } else {
        [self.rightHeaderView.layer removeAllAnimations];
        self.rightHeaderView.transform = targetTransform;
        self.rightHeaderView.alpha = targetAlpha;
    }
}

- (void)updateResponsiveLayoutForSize:(CGSize)size {
    if (size.width <= 0 || size.height <= 0) return;
    BOOL nextCompact = (size.height > size.width) || (size.width < 760.0);
    BOOL narrow = (size.width < 420.0);
    CGFloat side = narrow ? BNLayoutEdgeCompact : BNLayoutEdgeWide;
    CGFloat panelPad = BNLayoutPanelInset;

    self.headerTopConstraint.constant = BNSpace8;
    self.headerLeadingConstraint.constant = side;
    self.headerTrailingConstraint.constant = -side;
    self.leftPanelLeadingConstraint.constant = side;
    self.leftPanelBottomConstraint.constant = -side;
    self.wideRightTrailingConstraint.constant = -side;
    self.compactRightLeadingConstraint.constant = side;
    self.compactRightTrailingConstraint.constant = -side;
    self.compactRightBottomConstraint.constant = -side;
    self.folderStrip.contentInset = UIEdgeInsetsMake(BNSpace8, panelPad, BNSpace8, panelPad);

    self.folderBadgeLeadingConstraint.constant = panelPad;
    self.tableLeadingConstraint.constant = panelPad;
    self.tableTrailingConstraint.constant = -panelPad;
    self.bulkBarLeadingConstraint.constant = panelPad;
    self.bulkBarTrailingConstraint.constant = -panelPad;
    UIEdgeInsets nextInset = UIEdgeInsetsMake(BNSpace12, panelPad, BNSpace24, panelPad);
    if (!UIEdgeInsetsEqualToEdgeInsets(self.layout.sectionInset, nextInset)) {
        self.layout.sectionInset = nextInset;
        [self.layout invalidateLayout];
    }

    BOOL needsSwap = (nextCompact != self.compactLayout) ||
        (!self.wideConstraints.firstObject.active && !self.compactConstraints.firstObject.active);
    if (needsSwap) {
        self.compactLayout = nextCompact;
        [NSLayoutConstraint deactivateConstraints:nextCompact ? self.wideConstraints : self.compactConstraints];
        [NSLayoutConstraint activateConstraints:nextCompact ? self.compactConstraints : self.wideConstraints];
        self.leftPanel.hidden = nextCompact;
        self.folderBadge.hidden = nextCompact;
        self.folderTitleLabel.hidden = nextCompact;
        self.folderDetailLabel.hidden = nextCompact;
        self.folderStrip.hidden = !nextCompact;
        if (nextCompact && self.folders.count > 0) {
            [self.folderStrip reloadData];
            [self scrollSelectedFolderChipIntoViewAnimated:NO];
        }
        [self setRightHeaderCollapsed:NO animated:NO];
        [self updateRightScrollInsetsPreservingTop];
    }
}

- (void)scrollSelectedFolderChipIntoViewAnimated:(BOOL)animated {
    if (self.folderStrip.hidden || !self.selectedFolder) return;
    NSUInteger idx = [self.folders indexOfObjectIdenticalTo:self.selectedFolder];
    if (idx != NSNotFound && (NSInteger)idx < [self.folderStrip numberOfItemsInSection:0]) {
        [self.folderStrip scrollToItemAtIndexPath:[NSIndexPath indexPathForItem:(NSInteger)idx inSection:0]
                                  atScrollPosition:UICollectionViewScrollPositionCenteredHorizontally
                                          animated:animated];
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
    if (!self.didLoad && !self.loadingFolders) [self loadFolders];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self cancelAllPrefetches];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.refreshOnAppear && self.selectedFolder && !self.loadingContent) {
        self.refreshOnAppear = NO;
        [self loadContentForFolder:self.selectedFolder forceRefresh:YES];
    }
}

- (void)invalidateCollectionLayoutsIfWidthChanged {
    CGFloat colWidth = CGRectGetWidth(self.collectionView.bounds);
    if (colWidth > 0.5 && fabs(colWidth - self.lastCollectionWidth) > 0.5) {
        self.lastCollectionWidth = colWidth;
        [self.layout invalidateLayout];
    }
    CGFloat stripWidth = CGRectGetWidth(self.folderStrip.bounds);
    if (stripWidth > 0.5 && fabs(stripWidth - self.lastFolderStripWidth) > 0.5) {
        self.lastFolderStripWidth = stripWidth;
        [self.folderStrip.collectionViewLayout invalidateLayout];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateResponsiveLayoutForSize:self.view.bounds.size];
    [self invalidateCollectionLayoutsIfWidthChanged];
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
        [self invalidateCollectionLayoutsIfWidthChanged];
    }];
}

- (void)themeChanged:(NSNotification *)note {
    [self applyTheme];
}

- (void)accountChanged:(NSNotification *)note {
    if (![BNAccountSession sharedSession].loggedIn && self.didLoad) {
        self.didLoad = NO;
        [self cancelAllPrefetches];
        [self exitSelectionMode];
        [self.folders removeAllObjects];
        [self.items removeAllObjects];
        self.selectedFolder = nil;
        [self.folderTable reloadData];
        [self.folderStrip reloadData];
        [self reloadActiveContentView];
        [self showLoginState];
    }
}

- (void)favoriteChanged:(NSNotification *)note {
    self.refreshOnAppear = YES;
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.view.backgroundColor = [theme color:BNColorRoleBackground];
    [self.backdropView refreshAppearance];
    BNStyleSurfaceCard(self.leftPanel, BNRadiusPanel);
    BNStyleSurfaceCard(self.rightPanel, BNRadiusPanel);
    self.foldersHeaderLabel.font = [theme font:BNTextRoleSectionTitle];
    self.foldersHeaderLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.leftHeaderDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    self.rightHeaderDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    UIColor *panelBg = [theme color:BNColorRoleSurface];
    self.rightHeaderView.backgroundColor = panelBg;
    self.folderTable.opaque = YES;
    self.folderTable.backgroundColor = panelBg;
    self.folderTable.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    self.tableView.opaque = YES;
    self.tableView.backgroundColor = panelBg;
    self.tableView.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    self.collectionView.opaque = YES;
    self.collectionView.backgroundColor = panelBg;
    self.collectionView.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    self.listRefreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    self.gridRefreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    self.folderTitleLabel.font = [theme font:BNTextRoleSectionTitle];
    self.folderTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.folderDetailLabel.font = [theme font:BNTextRoleMeta];
    self.folderDetailLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.multiSelectButton.titleLabel.font = [theme font:BNTextRoleButton];
    [self updateMultiSelectButtonAppearance];
    [self.folderBadge applyTheme];
    [self.layoutToggleButton applyTheme];
    [self.headerView applyTheme];
    [self.stateView applyTheme];
    [self.listFooter applyTheme];
    [self.gridFooter applyTheme];
    [self.bulkBar applyTheme];
    for (BNFavFolderCell *cell in self.folderTable.visibleCells) {
        [cell applyTheme];
    }
    for (BNFavFolderChipCell *cell in self.folderStrip.visibleCells) {
        [cell applyTheme];
    }
    for (UITableViewCell *cell in self.tableView.visibleCells) {
        if ([cell isKindOfClass:BNSelectableVideoRowCell.class]) {
            BNSelectableVideoRowCell *rowCell = (BNSelectableVideoRowCell *)cell;
            [rowCell applyTheme];
            NSIndexPath *path = [self.tableView indexPathForCell:rowCell];
            if (path && path.row < (NSInteger)self.items.count) {
                [rowCell setEditingMode:self.editingSelection
                               selected:[self.selectedAids containsObject:@(self.items[path.row].video.aid)]];
            }
        }
    }
    for (UIView *sub in self.collectionView.subviews) {
        if (sub.hidden) continue;
        if ([sub isKindOfClass:[BNVideoCardCell class]]) {
            BNVideoCardCell *card = (BNVideoCardCell *)sub;
            card.surfaceBackgroundColor = panelBg;
            [card applyTheme];
        }
    }
}

- (void)updateMultiSelectButtonAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL hidden = (self.items.count == 0);
    self.multiSelectButton.hidden = hidden;
    self.multiSelectZeroWidthConstraint.active = hidden;
    self.multiSelectToToggleGap.constant = hidden ? 0.0 : BNSpace4;
    if (self.editingSelection) {
        self.multiSelectButton.backgroundColor = [theme color:BNColorRoleAccentSoft];
        [self.multiSelectButton setTitleColor:[theme color:BNColorRoleAccentText] forState:UIControlStateNormal];
        [self.multiSelectButton setTitle:@"完成" forState:UIControlStateNormal];
    } else {
        self.multiSelectButton.backgroundColor = [theme color:BNColorRoleControlFill];
        [self.multiSelectButton setTitleColor:[theme color:BNColorRoleTextPrimary] forState:UIControlStateNormal];
        [self.multiSelectButton setTitle:@"多选" forState:UIControlStateNormal];
    }
}

- (void)toggleLayoutMode {
    self.gridMode = !self.gridMode;
    [[NSUserDefaults standardUserDefaults] setBool:self.gridMode forKey:BNFavoritesGridModeKey];
    self.tableView.hidden = self.gridMode;
    self.collectionView.hidden = !self.gridMode;
    self.layoutToggleButton.iconName = self.gridMode ? @"list" : @"layout-grid";
    BNTrace(@"favorites layout_mode grid=%d", self.gridMode ? 1 : 0);
    if (self.gridMode) {
        [self invalidateCollectionLayoutsIfWidthChanged];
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
        [self setRightHeaderCollapsed:NO animated:YES];
    }
    [self updateVisibleSelectionCells];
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

- (void)scrollToTop {
    [self setRightHeaderCollapsed:NO animated:YES];
    UIScrollView *active = self.gridMode ? (UIScrollView *)self.collectionView : self.tableView;
    [active setContentOffset:CGPointMake(0, -active.contentInset.top) animated:YES];
    self.lastScrollY = -active.contentInset.top;
}

#pragma mark - Multi-Select Edit Mode

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([gestureRecognizer isKindOfClass:UILongPressGestureRecognizer.class]) {
        return !self.loadingContent && !self.batchDeleting && self.items.count > 0 && !self.editingSelection;
    }
    return YES;
}

- (void)handleListLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    CGPoint point = [gesture locationInView:self.tableView];
    NSIndexPath *indexPath = [self.tableView indexPathForRowAtPoint:point];
    if (!indexPath || indexPath.row >= (NSInteger)self.items.count) return;
    [self enterSelectionModeWithInitialAid:self.items[indexPath.row].video.aid];
}

- (void)handleGridLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    CGPoint point = [gesture locationInView:self.collectionView];
    NSIndexPath *indexPath = [self.collectionView indexPathForItemAtPoint:point];
    if (!indexPath || indexPath.item >= (NSInteger)self.items.count) return;
    [self enterSelectionModeWithInitialAid:self.items[indexPath.item].video.aid];
}

- (void)toggleMultiSelect {
    if (self.editingSelection) [self exitSelectionMode];
    else [self enterSelectionModeWithInitialAid:0];
}

- (void)enterSelectionModeWithInitialAid:(long long)aid {
    if (self.items.count == 0) return;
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
        [self updateVisibleSelectionCells];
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
        [self updateVisibleSelectionCells];
    }
}

- (void)setBulkBarVisible:(BOOL)visible {
    [self updateRightScrollInsetsPreservingTop];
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
    [self.bulkBar updateSelectedCount:self.selectedAids.count totalCount:self.items.count busy:self.batchDeleting];
}

- (void)toggleSelectAll {
    if (self.batchDeleting || self.items.count == 0) return;
    if ((NSInteger)self.selectedAids.count >= (NSInteger)self.items.count) {
        [self.selectedAids removeAllObjects];
    } else {
        for (BNFavMedia *item in self.items) {
            if (item.video.aid > 0) [self.selectedAids addObject:@(item.video.aid)];
        }
    }
    [self updateSelectionBarState];
    [self updateVisibleSelectionCells];
}

- (void)updateVisibleSelectionCells {
    for (BNSelectableVideoRowCell *cell in self.tableView.visibleCells) {
        NSIndexPath *path = [self.tableView indexPathForCell:cell];
        if (path && path.row < (NSInteger)self.items.count) {
            BNVideo *video = self.items[path.row].video;
            cell.removeHandler = nil;
            [cell setEditingMode:self.editingSelection selected:[self.selectedAids containsObject:@(video.aid)]];
        }
    }
    for (BNVideoCardCell *cell in self.collectionView.visibleCells) {
        NSIndexPath *path = [self.collectionView indexPathForCell:cell];
        if (path && path.item < (NSInteger)self.items.count) {
            BNVideo *video = self.items[path.item].video;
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
        if (cell && indexPath.row < (NSInteger)self.items.count) {
            [cell setEditingMode:YES selected:[self.selectedAids containsObject:key]];
        }
    }
}

#pragma mark - Folders

- (void)loadFolders {
    if (![BNAccountSession sharedSession].loggedIn) {
        [self showLoginState];
        return;
    }
    self.loadingFolders = YES;
    self.foldersFailed = NO;
    self.stateView.hidden = YES;
    __weak typeof(self) weakSelf = self;
    long long mid = [BNAccountSession sharedSession].mid;
    [[BNBiliClient sharedClient] fetchFavFoldersForMid:mid aid:0 completion:^(NSArray<NSDictionary *> *folders, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.loadingFolders = NO;
        if (error || folders.count == 0) {
            self.foldersFailed = YES;
            self.foldersError = error.localizedDescription ?: @"没有可用的收藏夹";
            [self showFoldersError];
            BNTrace(@"favorites folders_error message=%@", self.foldersError ?: @"");
            return;
        }
        [self.folders removeAllObjects];
        [self.folders addObjectsFromArray:[BNFavFolder foldersFromArray:folders]];
        self.foldersHeaderLabel.text = [NSString stringWithFormat:@"我的收藏夹 (%lu)", (unsigned long)self.folders.count];
        [self.folderTable reloadData];
        [self.folderStrip reloadData];
        BNFavFolder *target = nil;
        if (self.selectedFolder) {
            for (BNFavFolder *folder in self.folders) {
                if (folder.folderId == self.selectedFolder.folderId) { target = folder; break; }
            }
        }
        if (!target) target = self.folders.firstObject;
        if (target) [self selectFolder:target reload:YES];
        self.headerView.detail = [NSString stringWithFormat:@"%lu 个", (unsigned long)self.folders.count];
        self.didLoad = YES;
        BNTrace(@"favorites folders n=%lu", (unsigned long)self.folders.count);
    }];
}

- (void)selectFolder:(BNFavFolder *)folder reload:(BOOL)reload {
    if (!folder) return;
    if (self.editingSelection) [self exitSelectionMode];
    BNFavFolder *previous = self.selectedFolder;
    self.selectedFolder = folder;
    if (previous) {
        NSUInteger oldIdx = [self.folders indexOfObjectIdenticalTo:previous];
        if (oldIdx != NSNotFound) {
            BNFavFolderCell *oldCell = [self.folderTable cellForRowAtIndexPath:[NSIndexPath indexPathForRow:(NSInteger)oldIdx inSection:0]];
            if (oldCell) [oldCell configureWithFolder:previous selected:NO isLast:(oldIdx + 1 == self.folders.count)];
        }
    }
    NSUInteger newIdx = [self.folders indexOfObjectIdenticalTo:folder];
    if (newIdx != NSNotFound) {
        NSIndexPath *path = [NSIndexPath indexPathForRow:(NSInteger)newIdx inSection:0];
        BNFavFolderCell *newCell = [self.folderTable cellForRowAtIndexPath:path];
        if (newCell) [newCell configureWithFolder:folder selected:YES isLast:(newIdx + 1 == self.folders.count)];
        [self.folderTable selectRowAtIndexPath:path animated:NO scrollPosition:UITableViewScrollPositionNone];
    }
    if (!self.folderStrip.hidden) {
        [self.folderStrip reloadData];
        [self scrollSelectedFolderChipIntoViewAnimated:YES];
    }
    self.folderTitleLabel.text = folder.title.length ? folder.title : @"收藏夹";
    self.folderDetailLabel.text = [NSString stringWithFormat:@"%@ 个内容", BNFormatCount(folder.mediaCount)];
    [self setRightHeaderCollapsed:NO animated:YES];
    if (previous && previous != folder) {
        [self.tableView setContentOffset:CGPointMake(0.0, -self.tableView.contentInset.top) animated:NO];
        [self.collectionView setContentOffset:CGPointMake(0.0, -self.collectionView.contentInset.top) animated:NO];
        self.lastScrollY = self.gridMode ? -self.collectionView.contentInset.top : -self.tableView.contentInset.top;
    }
    if (previous && previous != folder && ![BNTheme sharedTheme].reduceMotion && self.view.window) {
        NSUInteger prevIdx = [self.folders indexOfObjectIdenticalTo:previous];
        BOOL forward = (prevIdx == NSNotFound || newIdx == NSNotFound) ? YES : (newIdx > prevIdx);
        BOOL stripMode = !self.folderStrip.hidden;
        CGFloat dx = stripMode ? (forward ? 28.0 : -28.0) : 0.0;
        CGFloat dy = stripMode ? 0.0 : (forward ? 18.0 : -18.0);
        UIView *contentView = self.gridMode ? (UIView *)self.collectionView : self.tableView;
        contentView.alpha = 0.0;
        contentView.transform = CGAffineTransformMakeTranslation(dx, dy);
        self.folderTitleLabel.alpha = 0.25;
        self.folderDetailLabel.alpha = 0.25;
        [UIView animateWithDuration:BNMotionFade
                              delay:0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            contentView.alpha = 1.0;
            contentView.transform = CGAffineTransformIdentity;
            self.folderTitleLabel.alpha = 1.0;
            self.folderDetailLabel.alpha = 1.0;
        } completion:nil];
    }
    if (reload) [self loadContentForFolder:folder forceRefresh:NO];
}

- (void)loadContentForFolder:(BNFavFolder *)folder forceRefresh:(BOOL)forceRefresh {
    self.generation += 1;
    NSInteger generation = self.generation;
    [[BNBiliClient sharedClient] cancelFavContentRequests];
    [self cancelAllPrefetches];
    self.loadingMore = NO;
    self.contentFailed = NO;
    self.footerRetry = NO;
    self.stateView.hidden = YES;
    [self setRightHeaderCollapsed:NO animated:YES];

    if (!forceRefresh) {
        NSError *cacheError = nil;
        id snapshot = BNCoreTakeJSON(bili_content_select_fav_folder(folder.folderId, (folder.title ?: @"").UTF8String), &cacheError);
        BNFavContentPage *cached = [snapshot isKindOfClass:NSDictionary.class] ? [BNFavContentPage pageFromSnapshot:snapshot] : nil;
        if (cached && cached.cached) {
            self.loadingContent = NO;
            self.hasMore = cached.hasMore;
            [self.items removeAllObjects];
            [self.items addObjectsFromArray:cached.items];
            if (cached.title.length) self.folderTitleLabel.text = cached.title;
            if (cached.total > 0) self.folderDetailLabel.text = [NSString stringWithFormat:@"%@ 个内容", BNFormatCount(cached.total)];
            [self reloadActiveContentView];
            [self updateFooter];
            if (self.items.count == 0) [self showEmptyFolder];
            BNTrace(@"favorites content_cached folder=%lld n=%lu more=%d", folder.folderId, (unsigned long)self.items.count, self.hasMore);
            if (self.items.count > 0) {
                BNFavMedia *top = self.items.firstObject;
                BNTrace(@"fav top_item bvid=%@ dur=%ld title=%@", top.video.bvid ?: @"", (long)top.video.duration, top.video.title ?: @"");
            }
            return;
        }
    } else {
        [[BNBiliClient sharedClient] resetFavContentForFolder:folder.folderId title:folder.title];
    }

    self.loadingContent = YES;
    self.hasMore = YES;
    [self.items removeAllObjects];
    [self reloadActiveContentView];
    [self updateFooter];
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] loadNextFavContentPageWithCompletion:^(BNFavContentPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.generation) return;
        self.loadingContent = NO;
        [self.listRefreshControl endRefreshing];
        [self.gridRefreshControl endRefreshing];
        if (error || !page) {
            self.contentFailed = YES;
            [self showContentError:error.localizedDescription];
            BNTrace(@"favorites content_error folder=%lld message=%@", folder.folderId, error.localizedDescription ?: @"");
            return;
        }
        [self.items addObjectsFromArray:page.items];
        if (page.title.length) self.folderTitleLabel.text = page.title;
        if (page.total > 0) self.folderDetailLabel.text = [NSString stringWithFormat:@"%@ 个内容", BNFormatCount(page.total)];
        self.hasMore = page.hasMore;
        [self reloadActiveContentView];
        [self updateFooter];
        if (self.items.count == 0) [self showEmptyFolder];
        BNTrace(@"favorites content folder=%lld n=%lu more=%d", folder.folderId, (unsigned long)self.items.count, self.hasMore);
        if (self.items.count > 0) {
            BNFavMedia *top = self.items.firstObject;
            BNTrace(@"fav top_item bvid=%@ dur=%ld title=%@", top.video.bvid ?: @"", (long)top.video.duration, top.video.title ?: @"");
        }
        if ([BNAutomationAction(@"BN_FAVORITES_SCROLL") isEqualToString:@"bottom"]) {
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
    if (self.loadingContent || self.loadingMore || !self.hasMore || !self.selectedFolder) return;
    self.loadingMore = YES;
    self.footerRetry = NO;
    [self updateFooter];
    NSInteger generation = self.generation;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] loadNextFavContentPageWithCompletion:^(BNFavContentPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.generation) return;
        self.loadingMore = NO;
        if (error || !page) {
            self.footerRetry = YES;
            [self updateFooter];
            BNTrace(@"favorites more_error message=%@", error.localizedDescription ?: @"");
            BNShowToast(error.localizedDescription ?: @"加载更多失败", YES);
            return;
        }
        NSMutableSet *seen = [NSMutableSet set];
        for (BNFavMedia *item in self.items) if (item.video.bvid.length) [seen addObject:item.video.bvid];
        NSInteger prevCount = (NSInteger)self.items.count;
        NSMutableArray<BNFavMedia *> *newItems = [NSMutableArray array];
        NSInteger added = 0;
        for (BNFavMedia *item in page.items) {
            if ([seen containsObject:item.video.bvid]) continue;
            [newItems addObject:item];
            added += 1;
        }
        self.hasMore = page.hasMore && added > 0;
        BNTrace(@"favorites more n=%lu added=%ld has=%d", (unsigned long)(prevCount + added), (long)added, self.hasMore);
        if (added > 0) {
            [self.items addObjectsFromArray:newItems];
            if (self.gridMode) {
                self.needsListReload = YES;
                self.needsGridReload = NO;
                if (self.collectionView.window && !self.collectionView.hidden &&
                    prevCount > 0 && [self.collectionView numberOfItemsInSection:0] == prevCount) {
                    NSMutableArray<NSIndexPath *> *paths = [NSMutableArray arrayWithCapacity:added];
                    for (NSInteger i = 0; i < added; i++) {
                        [paths addObject:[NSIndexPath indexPathForItem:prevCount + i inSection:0]];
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
                    prevCount > 0 && [self.tableView numberOfRowsInSection:0] == prevCount) {
                    NSMutableArray<NSIndexPath *> *paths = [NSMutableArray arrayWithCapacity:added];
                    for (NSInteger i = 0; i < added; i++) {
                        [paths addObject:[NSIndexPath indexPathForRow:prevCount + i inSection:0]];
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
            [self updateMultiSelectButtonAppearance];
            if (self.editingSelection) [self updateSelectionBarState];
        }
        [self updateFooter];
    }];
}

#pragma mark - Delete Confirmation & Batch Remove

- (void)confirmBatchRemove {
    if (self.batchDeleting || self.selectedAids.count == 0 || !self.selectedFolder) return;
    NSString *folderName = self.selectedFolder.title.length ? self.selectedFolder.title : @"当前收藏夹";
    NSString *message = [NSString stringWithFormat:@"确定将选中的 %lu 个视频从「%@」中移出吗？",
                         (unsigned long)self.selectedAids.count, folderName];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"批量取消收藏"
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
    if (self.batchDeleting || self.selectedAids.count == 0 || !self.selectedFolder) return;
    NSArray<NSNumber *> *aids = self.selectedAids.allObjects;
    long long folderId = self.selectedFolder.folderId;
    self.batchDeleting = YES;
    [self updateSelectionBarState];
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] removeFavoritesForAids:aids folderId:folderId completion:^(BOOL success, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.batchDeleting = NO;
        if (!success || error) {
            [self updateSelectionBarState];
            BNShowToast(error.localizedDescription ?: @"批量取消收藏失败", YES);
            return;
        }
        NSSet<NSNumber *> *removedSet = [NSSet setWithArray:aids];
        NSIndexSet *matches = [self.items indexesOfObjectsPassingTest:^BOOL(BNFavMedia *item, NSUInteger idx, BOOL *stop) {
            return [removedSet containsObject:@(item.video.aid)];
        }];
        if (matches.count) {
            [self.items removeObjectsAtIndexes:matches];
        }
        [self decrementFolderCountBy:MAX((NSInteger)aids.count, (NSInteger)matches.count)];
        [self exitSelectionMode];
        if (!self.gridMode) [self reloadActiveContentView];
        [self updateFooter];
        BNShowToast([NSString stringWithFormat:@"已移出 %lu 个视频", (unsigned long)aids.count], NO);
        [[NSNotificationCenter defaultCenter] postNotificationName:BNFavoriteDidChangeNotification object:self];
        if (self.items.count == 0) [self showEmptyFolder];
    }];
}

- (void)decrementFolderCountBy:(NSInteger)delta {
    if (!self.selectedFolder || delta <= 0) return;
    self.selectedFolder.mediaCount = MAX(0, self.selectedFolder.mediaCount - delta);
    self.folderDetailLabel.text = [NSString stringWithFormat:@"%@ 个内容", BNFormatCount(self.selectedFolder.mediaCount)];
    NSUInteger idx = [self.folders indexOfObjectIdenticalTo:self.selectedFolder];
    if (idx != NSNotFound) {
        BNFavFolderCell *cell = [self.folderTable cellForRowAtIndexPath:[NSIndexPath indexPathForRow:(NSInteger)idx inSection:0]];
        if (cell) [cell configureWithFolder:self.selectedFolder selected:YES isLast:(idx + 1 == self.folders.count)];
    }
    if (!self.folderStrip.hidden) {
        [self.folderStrip reloadData];
    }
}

- (void)pulledToRefresh {
    if (self.selectedFolder) {
        [self loadContentForFolder:self.selectedFolder forceRefresh:YES];
    } else {
        [self.listRefreshControl endRefreshing];
        [self.gridRefreshControl endRefreshing];
        [self loadFolders];
    }
}

- (void)retryTapped {
    if (![BNAccountSession sharedSession].loggedIn) {
        [self presentLogin];
        return;
    }
    if (self.foldersFailed || self.folders.count == 0) [self loadFolders];
    else if (self.selectedFolder) [self loadContentForFolder:self.selectedFolder forceRefresh:YES];
}

- (void)presentLogin {
    __weak typeof(self) weakSelf = self;
    BNPresentAccountPanel(self, ^(BOOL loggedIn) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (loggedIn) [self loadFolders];
        else [self showLoginState];
    });
}

- (void)showLoginState {
    [self setRightHeaderCollapsed:NO animated:YES];
    [self.stateView configureKind:BNStateKindEmpty
                           title:@"登录后查看收藏夹"
                         message:@"收藏夹和其中的视频来自你的哔哩哔哩账号。"
                      retryTitle:@"登录"];
    self.stateView.hidden = NO;
}

- (void)showFoldersError {
    [self setRightHeaderCollapsed:NO animated:YES];
    [self.stateView configureKind:BNStateKindError
                           title:@"收藏夹没能加载出来"
                         message:self.foldersError.length ? self.foldersError : @"请稍后重试"
                      retryTitle:@"重试"];
    self.stateView.hidden = NO;
}

- (void)showContentError:(NSString *)message {
    [self setRightHeaderCollapsed:NO animated:YES];
    [self.stateView configureKind:BNStateKindError
                           title:@"收藏内容没能加载出来"
                         message:message.length ? message : @"请稍后重试"
                      retryTitle:@"重试"];
    self.stateView.hidden = NO;
    [self updateFooter];
}

- (void)showEmptyFolder {
    [self setRightHeaderCollapsed:NO animated:YES];
    [self.stateView configureKind:BNStateKindEmpty
                           title:@"这个收藏夹还是空的"
                         message:@"在视频详情页点按收藏，就能把视频放进这里。"
                      retryTitle:@"重新加载"];
    self.stateView.hidden = NO;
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

#pragma mark - Tables

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (tableView == self.folderTable) return self.folders.count;
    return self.items.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.folderTable) {
        BNFavFolderCell *cell = [tableView dequeueReusableCellWithIdentifier:@"folder" forIndexPath:indexPath];
        BNFavFolder *folder = self.folders[indexPath.row];
        BOOL selected = self.selectedFolder && folder.folderId == self.selectedFolder.folderId;
        [cell configureWithFolder:folder selected:selected isLast:(indexPath.row + 1 == (NSInteger)self.folders.count)];
        return cell;
    }
    BNSelectableVideoRowCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row" forIndexPath:indexPath];
    BNFavMedia *media = self.items[indexPath.row];
    BNVideo *video = media.video;
    NSMutableArray *meta = [NSMutableArray array];
    if (video.author.length) [meta addObject:[NSString stringWithFormat:@"UP %@", video.author]];
    if (video.playCount > 0) [meta addObject:[NSString stringWithFormat:@"%@ 播放", BNFormatCount(video.playCount)]];
    if (media.favTime > 0) [meta addObject:BNFormatDate(media.favTime)];
    [cell configureWithVideo:video
                        meta:[meta componentsJoinedByString:@" · "]
                trailingText:nil
           primaryActionTitle:nil];
    [cell configureProgressSeconds:0 duration:0 completed:NO show:NO];
    cell.removeHandler = nil;
    [cell setEditingMode:self.editingSelection selected:[self.selectedAids containsObject:@(video.aid)]];
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView != self.tableView || ![cell isKindOfClass:BNSelectableVideoRowCell.class]) return;
    if (indexPath.row >= (NSInteger)self.items.count) return;
    BNVideo *video = self.items[indexPath.row].video;
    [(BNSelectableVideoRowCell *)cell setEditingMode:self.editingSelection selected:[self.selectedAids containsObject:@(video.aid)]];
    if (self.items.count > 0 && indexPath.row >= (NSInteger)self.items.count - 10) [self loadMore];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.folderTable) {
        if (indexPath.row >= (NSInteger)self.folders.count) return;
        BNFavFolder *folder = self.folders[indexPath.row];
        if (self.selectedFolder && folder.folderId == self.selectedFolder.folderId) return;
        [self selectFolder:folder reload:YES];
        return;
    }
    if (indexPath.row >= (NSInteger)self.items.count) return;
    BNVideo *video = self.items[indexPath.row].video;
    if (self.editingSelection) {
        [self toggleAidSelected:video.aid atIndexPath:indexPath];
        return;
    }
    self.refreshOnAppear = YES;
    self.didLoad = YES;
    if (self.videoSelectionHandler) self.videoSelectionHandler(video);
}

#pragma mark - Collection (Grid Mode & Compact Folder Strip)

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    if (collectionView == self.folderStrip) return self.folders.count;
    return self.items.count;
}

- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)collectionViewLayout sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    if (collectionView == self.folderStrip && indexPath.item < (NSInteger)self.folders.count) {
        return [BNFavFolderChipCell sizeForFolder:self.folders[indexPath.item]
                                             font:[[BNTheme sharedTheme] font:BNTextRoleButton]];
    }
    if ([collectionViewLayout isKindOfClass:UICollectionViewFlowLayout.class]) {
        return ((UICollectionViewFlowLayout *)collectionViewLayout).itemSize;
    }
    return CGSizeZero;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    if (collectionView == self.folderStrip) {
        BNFavFolderChipCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"folderChip" forIndexPath:indexPath];
        BNFavFolder *folder = self.folders[indexPath.item];
        BOOL selected = self.selectedFolder && folder.folderId == self.selectedFolder.folderId;
        [cell configureWithFolder:folder selected:selected];
        return cell;
    }
    BNVideoCardCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"video" forIndexPath:indexPath];
    cell.surfaceBackgroundColor = [[BNTheme sharedTheme] color:BNColorRoleSurface];
    BNFavMedia *media = self.items[indexPath.item];
    [cell configureWithVideo:media.video];
    [cell setRemoveHandler:nil];
    [cell setEditingMode:self.editingSelection selected:[self.selectedAids containsObject:@(media.video.aid)]];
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
    if (collectionView == self.folderStrip) return;
    if ([cell isKindOfClass:[BNVideoCardCell class]]) [(BNVideoCardCell *)cell applyTheme];
    if (self.items.count > 0 && indexPath.item >= (NSInteger)self.items.count - 10) [self loadMore];
}

- (void)collectionView:(UICollectionView *)collectionView prefetchItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    if (collectionView == self.folderStrip) return;
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (NSIndexPath *indexPath in indexPaths) {
        if (indexPath.item < 0 || indexPath.item >= (NSInteger)self.items.count) continue;
        id existing = self.prefetchTokens[indexPath];
        if (existing) {
            [loader cancelImageLoad:existing];
            [self.prefetchTokens removeObjectForKey:indexPath];
        }
        NSString *cover = self.items[indexPath.item].video.cover;
        if (!cover.length) continue;
        id token = [loader prefetchImageAtURL:cover targetWidth:240];
        if (token) self.prefetchTokens[indexPath] = token;
    }
}

- (void)collectionView:(UICollectionView *)collectionView cancelPrefetchingForItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    if (collectionView == self.folderStrip) return;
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
    if (collectionView == self.folderStrip) {
        if (indexPath.item >= (NSInteger)self.folders.count) return;
        BNFavFolder *folder = self.folders[indexPath.item];
        if (self.selectedFolder && folder.folderId == self.selectedFolder.folderId) return;
        [self selectFolder:folder reload:YES];
        return;
    }
    if (indexPath.item >= (NSInteger)self.items.count) return;
    BNVideo *video = self.items[indexPath.item].video;
    if (self.editingSelection) {
        [self toggleAidSelected:video.aid atIndexPath:indexPath];
        return;
    }
    self.refreshOnAppear = YES;
    self.didLoad = YES;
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

    if (self.items.count == 0) {
        [self setRightHeaderCollapsed:NO animated:YES];
    } else {
        CGFloat offsetY = scrollView.contentOffset.y;
        CGFloat topInset = scrollView.contentInset.top;
        CGFloat maxOffsetY = MAX(-topInset, scrollView.contentSize.height + scrollView.contentInset.bottom - viewHeight);
        CGFloat clampedY = MIN(offsetY, maxOffsetY);
        if (clampedY + topInset <= 16.0) {
            [self setRightHeaderCollapsed:NO animated:YES];
            self.lastScrollY = clampedY;
        } else if ((maxOffsetY + topInset) > 100.0 && offsetY <= maxOffsetY + 1.0) {
            CGFloat deltaY = clampedY - self.lastScrollY;
            if (!self.rightHeaderCollapsed) {
                if (deltaY > 14.0 && (clampedY + topInset) > 44.0) {
                    [self setRightHeaderCollapsed:YES animated:YES];
                    self.lastScrollY = clampedY;
                } else if (clampedY < self.lastScrollY) {
                    self.lastScrollY = clampedY;
                }
            } else {
                if (deltaY < -10.0) {
                    [self setRightHeaderCollapsed:NO animated:YES];
                    self.lastScrollY = clampedY;
                } else if (clampedY > self.lastScrollY) {
                    self.lastScrollY = clampedY;
                }
            }
        }
    }

    if (self.loadingContent || self.loadingMore || !self.hasMore || !self.selectedFolder || self.items.count == 0) return;
    CGFloat preloadDistance = MAX(900.0, viewHeight * 1.4);
    CGFloat remaining = scrollView.contentSize.height - viewHeight - scrollView.contentOffset.y;
    if (remaining <= preloadDistance) [self loadMore];
}

@end
