#import "BNSettingsViewController.h"
#import "BNTheme.h"
#import "BNBackgroundManager.h"
#import "BNComponents.h"
#import "BNImageLoader.h"
#import "BNCore.h"
#import "bili_core.h"
#import "BNDockView.h"
#import "BNAccountSession.h"
#import "BNBiliClient.h"
#import "BNInteractionSheet.h"
#import "BNAccountButton.h"
#import "BNNavigationController.h"
#import "BNAutomation.h"
#import "BNTrace.h"
#import "BNThemeScheduler.h"
#import "BNThemeScheduleViewController.h"
#import "BNLogManager.h"
#import "BNDiagnosticsLogViewController.h"
#import "BNAccountManagerViewController.h"
#import "BNUpdateChecker.h"

#pragma mark - Setting row

typedef NS_ENUM(NSInteger, BNSettingRowKind) {
    BNSettingRowKindInfo = 0,
    BNSettingRowKindDisclosure,
    BNSettingRowKindSwitch,
    BNSettingRowKindAction,
};

static const CGFloat BNSettingsMaxContentWidth = 1040.0;
static const CGFloat BNSettingsRowHeight = 54.0;
static const CGFloat BNSettingsTwoColumnBreakpoint = 760.0;
static const CGFloat BNSettingsColumnGap = 28.0;

@interface BNSettingRow : UIControl
@property (nonatomic, copy) NSString *iconName;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UISwitch *switchControl;
@property (nonatomic, strong) UIImageView *chevronView;
@property (nonatomic, strong) NSLayoutConstraint *detailToSwitch;
@property (nonatomic, strong) NSLayoutConstraint *detailToChevron;
@property (nonatomic, strong) NSLayoutConstraint *detailToEdge;
@property (nonatomic, copy, nullable) void (^actionHandler)(void);
@property (nonatomic, copy, nullable) void (^valueChangedHandler)(BOOL on);
@property (nonatomic, assign) BNSettingRowKind kind;
- (instancetype)initWithTitle:(NSString *)title detail:(NSString *)detail icon:(NSString *)icon kind:(BNSettingRowKind)kind;
- (void)hideSeparator:(BOOL)hide;
- (void)setSwitchOn:(BOOL)on;
- (void)updateDetail:(nullable NSString *)detail;
- (void)applyTheme;
@end

@interface BNSettingRow ()
@property (nonatomic, strong) UIView *separator;
@end

@implementation BNSettingRow

- (instancetype)initWithTitle:(NSString *)title detail:(NSString *)detail icon:(NSString *)icon kind:(BNSettingRowKind)kind {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _kind = kind;
    _iconName = [icon copy] ?: @"";
    self.userInteractionEnabled = (kind != BNSettingRowKindInfo);

    _iconView = [UIImageView new];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    _iconView.userInteractionEnabled = NO;
    [self addSubview:_iconView];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.text = title;
    _titleLabel.numberOfLines = 1;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _titleLabel.userInteractionEnabled = NO;
    [self addSubview:_titleLabel];

    _detailLabel = [UILabel new];
    _detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _detailLabel.text = detail;
    _detailLabel.numberOfLines = 1;
    _detailLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    _detailLabel.textAlignment = NSTextAlignmentRight;
    _detailLabel.userInteractionEnabled = NO;
    _detailLabel.hidden = (detail.length == 0 || kind == BNSettingRowKindSwitch || kind == BNSettingRowKindAction);
    [self addSubview:_detailLabel];

    _switchControl = [UISwitch new];
    _switchControl.translatesAutoresizingMaskIntoConstraints = NO;
    _switchControl.hidden = (kind != BNSettingRowKindSwitch);
    [_switchControl addTarget:self action:@selector(switchChanged) forControlEvents:UIControlEventValueChanged];
    [self addSubview:_switchControl];

    _chevronView = [UIImageView new];
    _chevronView.translatesAutoresizingMaskIntoConstraints = NO;
    _chevronView.contentMode = UIViewContentModeScaleAspectFit;
    _chevronView.userInteractionEnabled = NO;
    _chevronView.hidden = (kind != BNSettingRowKindDisclosure);
    [self addSubview:_chevronView];

    _separator = [UIView new];
    _separator.translatesAutoresizingMaskIntoConstraints = NO;
    _separator.userInteractionEnabled = NO;
    [self addSubview:_separator];

    [_titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_detailLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    _detailToSwitch = [_detailLabel.trailingAnchor constraintEqualToAnchor:_switchControl.leadingAnchor constant:-BNSpace12];
    _detailToChevron = [_detailLabel.trailingAnchor constraintEqualToAnchor:_chevronView.leadingAnchor constant:-BNSpace8];
    _detailToEdge = [_detailLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-BNSpace16];
    if (kind == BNSettingRowKindSwitch) _detailToSwitch.active = YES;
    else if (kind == BNSettingRowKindDisclosure) _detailToChevron.active = YES;
    else _detailToEdge.active = YES;

    [NSLayoutConstraint activateConstraints:@[
        [_iconView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:BNSpace16],
        [_iconView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_iconView.widthAnchor constraintEqualToConstant:BNIconSizeRegular],
        [_iconView.heightAnchor constraintEqualToConstant:BNIconSizeRegular],

        [_titleLabel.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:BNSpace12],
        [_titleLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_detailLabel.leadingAnchor constant:-BNSpace12],
        [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_switchControl.leadingAnchor constant:-BNSpace12],

        [_detailLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],

        [_switchControl.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_switchControl.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-BNSpace16],

        [_chevronView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_chevronView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-BNSpace16],
        [_chevronView.widthAnchor constraintEqualToConstant:BNIconSizeSmall],
        [_chevronView.heightAnchor constraintEqualToConstant:BNIconSizeSmall],

        [_separator.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_separator.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-BNSpace16],
        [_separator.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_separator.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],
    ]];
    if (kind != BNSettingRowKindInfo) {
        [self addTarget:self action:@selector(rowTapped) forControlEvents:UIControlEventTouchUpInside];
    }
    [self applyTheme];
    return self;
}

- (void)setSwitchOn:(BOOL)on {
    [self.switchControl setOn:on animated:NO];
}

- (void)updateDetail:(nullable NSString *)detail {
    NSString *text = detail ?: @"";
    self.detailLabel.text = text;
    self.detailLabel.hidden = (text.length == 0 || self.kind == BNSettingRowKindSwitch || self.kind == BNSettingRowKindAction);
}

- (void)switchChanged {
    if (self.valueChangedHandler) self.valueChangedHandler(self.switchControl.isOn);
}

- (void)rowTapped {
    if (self.kind == BNSettingRowKindSwitch) {
        [self.switchControl setOn:!self.switchControl.isOn animated:YES];
        [self switchChanged];
    } else if ((self.kind == BNSettingRowKindDisclosure || self.kind == BNSettingRowKindAction) && self.actionHandler) {
        self.actionHandler();
    }
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    if (self.kind == BNSettingRowKindDisclosure || self.kind == BNSettingRowKindAction) {
        BNTheme *theme = [BNTheme sharedTheme];
        self.backgroundColor = highlighted ? [theme color:BNColorRoleControlFill] : UIColor.clearColor;
    }
}

- (void)hideSeparator:(BOOL)hide {
    self.separator.hidden = hide;
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.backgroundColor = UIColor.clearColor;
    if (self.iconName.length) {
        self.iconView.image = [theme iconNamed:self.iconName size:BNIconSizeRegular filled:NO];
    }
    if (self.kind == BNSettingRowKindAction) {
        UIColor *danger = [theme color:BNColorRoleDanger];
        self.iconView.tintColor = danger;
        self.titleLabel.textColor = danger;
    } else if (self.kind == BNSettingRowKindInfo) {
        self.iconView.tintColor = [theme color:BNColorRoleTextTertiary];
        self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    } else {
        self.iconView.tintColor = [theme color:BNColorRoleTextSecondary];
        self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    }
    self.titleLabel.font = [theme font:BNTextRoleSettingTitle];

    if (self.kind == BNSettingRowKindInfo) {
        self.detailLabel.font = [theme monospacedFont:BNTextRoleBody];
        self.detailLabel.textColor = [theme color:BNColorRoleTextTertiary];
    } else {
        self.detailLabel.font = [theme font:BNTextRoleBody];
        self.detailLabel.textColor = [theme color:BNColorRoleTextSecondary];
    }

    self.switchControl.onTintColor = [theme color:BNColorRoleAccent];
    self.switchControl.tintColor = [theme color:BNColorRoleControlFill];
    self.chevronView.image = [theme iconNamed:@"chevron-right" size:BNIconSizeSmall filled:NO];
    self.chevronView.tintColor = [theme color:BNColorRoleTextTertiary];
    self.separator.backgroundColor = [theme color:BNColorRoleSeparator];
}

@end

#pragma mark - Licenses

@interface BNLicensesViewController : UIViewController
@end

@implementation BNLicensesViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"开源许可";
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                          target:self
                                                                                          action:@selector(done)];
    UITextView *textView = [UITextView new];
    textView.translatesAutoresizingMaskIntoConstraints = NO;
    textView.editable = NO;
    textView.alwaysBounceVertical = YES;
    textView.textContainerInset = UIEdgeInsetsMake(BNSpace24, BNSpace24, BNSpace24, BNSpace24);
    BNTheme *theme = [BNTheme sharedTheme];
    textView.backgroundColor = [theme color:BNColorRoleBackground];
    textView.textColor = [theme color:BNColorRoleTextSecondary];
    textView.font = [[BNTheme sharedTheme] font:BNTextRoleMeta];
    NSString *path = [[NSBundle mainBundle] pathForResource:@"THIRD_PARTY_NOTICES" ofType:@"txt"];
    textView.text = path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] : @"许可文件缺失。";
    [self.view addSubview:textView];
    [NSLayoutConstraint activateConstraints:@[
        [textView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [textView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [textView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [textView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
}

- (void)done {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

@end

#pragma mark - Settings

static NSString * const BNHomeAutoRefreshKey = @"BNHomeAutoRefreshEnabled";
static NSString * const BNBackgroundPlaybackEnabledKey = @"BNBackgroundPlaybackEnabled";
static NSString * const BNBackgroundPlaybackDidChangeNotification = @"BNBackgroundPlaybackDidChangeNotification";
static NSString * const BNVolumeBalanceModeKey = @"BNVolumeBalanceMode";
static NSString * const BNVolumeBalanceModeNotification = @"BNVolumeBalanceModeDidChangeNotification";

@interface BNSettingsViewController ()
@property (nonatomic, strong, nullable) BNBackdropView *backdropView;
@property (nonatomic, strong) BNPageHeaderView *headerView;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIView *contentView;
@property (nonatomic, strong) UIView *columnsContainer;
@property (nonatomic, strong) UIStackView *leftColumnStack;
@property (nonatomic, strong) UIStackView *rightColumnStack;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *twoColumnConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *singleColumnConstraints;
@property (nonatomic, strong) NSMutableArray<BNSettingRow *> *allRows;
@property (nonatomic, strong) UISwitch *darkSwitch;
@property (nonatomic, strong) BNSettingRow *themeScheduleRow;
@property (nonatomic, strong) BNSettingRow *backgroundRow;
@property (nonatomic, strong) UISwitch *dockSwitch;
@property (nonatomic, strong) UISwitch *homeRefreshSwitch;
@property (nonatomic, strong) UISwitch *backgroundPlaybackSwitch;
@property (nonatomic, strong) BNSettingRow *volumeBalanceRow;
@property (nonatomic, strong) BNSettingRow *diagnosticsRow;
@property (nonatomic, strong) UILabel *footerLabel;
@property (nonatomic, strong) BNSettingRow *accountRow;
@property (nonatomic, assign) BOOL didRunAutoOpen;
@property (nonatomic, strong) NSMutableArray<UIView *> *groups;
@property (nonatomic, strong) NSMutableArray<UILabel *> *sectionLabels;
@property (nonatomic, strong) NSLayoutConstraint *headerLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerFillConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentFillConstraint;
@property (nonatomic, strong) NSLayoutConstraint *footerLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *footerTrailingConstraint;
@property (nonatomic, assign) NSInteger appliedTwoColumn;
@property (nonatomic, assign) BOOL hasAppliedTheme;
@property (nonatomic, assign) BOOL appliedThemeDark;
@property (nonatomic, assign) BOOL appliedHasBg;
@property (nonatomic, assign) BOOL appliedPushed;
@property (nonatomic, assign) BOOL themeDirty;
@end

@implementation BNSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];
    _allRows = [NSMutableArray array];
    _groups = [NSMutableArray array];
    _sectionLabels = [NSMutableArray array];
    _appliedTwoColumn = -1;

    _headerView = [BNPageHeaderView new];
    _headerView.title = @"设置";
    _headerView.detail = @"";
    [self syncBackHandler];
    [self.view addSubview:_headerView];

    _scrollView = [UIScrollView new];
    _scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _scrollView.alwaysBounceVertical = YES;
    _scrollView.showsVerticalScrollIndicator = YES;
    BNInstallHorizontalSwipeGuard(_scrollView);
    [self.view addSubview:_scrollView];

    _contentView = [UIView new];
    _contentView.translatesAutoresizingMaskIntoConstraints = NO;
    [_scrollView addSubview:_contentView];

    _columnsContainer = [UIView new];
    _columnsContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [_contentView addSubview:_columnsContainer];

    _leftColumnStack = [UIStackView new];
    _leftColumnStack.translatesAutoresizingMaskIntoConstraints = NO;
    _leftColumnStack.axis = UILayoutConstraintAxisVertical;
    _leftColumnStack.alignment = UIStackViewAlignmentFill;
    _leftColumnStack.spacing = BNSpace24;
    [_columnsContainer addSubview:_leftColumnStack];

    _rightColumnStack = [UIStackView new];
    _rightColumnStack.translatesAutoresizingMaskIntoConstraints = NO;
    _rightColumnStack.axis = UILayoutConstraintAxisVertical;
    _rightColumnStack.alignment = UIStackViewAlignmentFill;
    _rightColumnStack.spacing = BNSpace24;
    [_columnsContainer addSubview:_rightColumnStack];

    // Left column: 账号、存储、诊断与日志、关于
    [self addSectionToStack:_leftColumnStack section:[self buildAccountSection]];
    [self addSectionToStack:_leftColumnStack section:[self buildStorageSection]];
    [self addSectionToStack:_leftColumnStack section:[self buildDiagnosticsSection]];
    [self addSectionToStack:_leftColumnStack section:[self buildAboutSection]];

    // Right column: 外观、浏览与播放
    [self addSectionToStack:_rightColumnStack section:[self buildAppearanceSection]];
    [self addSectionToStack:_rightColumnStack section:[self buildBrowseAndPlaybackSection]];

    _headerLeadingConstraint = [_headerView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _headerTrailingConstraint = [_headerView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _headerFillConstraint = [_headerView.widthAnchor constraintEqualToAnchor:self.view.widthAnchor constant:-(BNLayoutEdgeWide * 2.0)];
    _headerFillConstraint.priority = 999;

    _contentLeadingConstraint = [_contentView.leadingAnchor constraintGreaterThanOrEqualToAnchor:_scrollView.leadingAnchor constant:BNLayoutEdgeWide];
    _contentTrailingConstraint = [_contentView.trailingAnchor constraintLessThanOrEqualToAnchor:_scrollView.trailingAnchor constant:-BNLayoutEdgeWide];
    _contentFillConstraint = [_contentView.widthAnchor constraintEqualToAnchor:_scrollView.widthAnchor constant:-(BNLayoutEdgeWide * 2.0)];
    _contentFillConstraint.priority = 999;

    _footerLabel = [UILabel new];
    _footerLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _footerLabel.text = @"BiliView · 第三方客户端";
    _footerLabel.numberOfLines = 0;
    _footerLabel.textAlignment = NSTextAlignmentCenter;
    [_contentView addSubview:_footerLabel];

    _footerLeadingConstraint = [_footerLabel.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor constant:BNLayoutEdgeWide];
    _footerTrailingConstraint = [_footerLabel.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor constant:-BNLayoutEdgeWide];

    NSLayoutConstraint *leftBottomMin = [_columnsContainer.bottomAnchor constraintGreaterThanOrEqualToAnchor:_leftColumnStack.bottomAnchor];
    NSLayoutConstraint *rightBottomMin = [_columnsContainer.bottomAnchor constraintGreaterThanOrEqualToAnchor:_rightColumnStack.bottomAnchor];
    NSLayoutConstraint *hugHeight = [_columnsContainer.heightAnchor constraintEqualToConstant:0.0];
    hugHeight.priority = UILayoutPriorityFittingSizeLevel;

    _twoColumnConstraints = @[
        [_leftColumnStack.topAnchor constraintEqualToAnchor:_columnsContainer.topAnchor constant:BNSpace4],
        [_leftColumnStack.leadingAnchor constraintEqualToAnchor:_columnsContainer.leadingAnchor],

        [_rightColumnStack.topAnchor constraintEqualToAnchor:_columnsContainer.topAnchor constant:BNSpace4],
        [_rightColumnStack.leadingAnchor constraintEqualToAnchor:_leftColumnStack.trailingAnchor constant:BNSettingsColumnGap],
        [_rightColumnStack.trailingAnchor constraintEqualToAnchor:_columnsContainer.trailingAnchor],
        [_rightColumnStack.widthAnchor constraintEqualToAnchor:_leftColumnStack.widthAnchor],

        leftBottomMin,
        rightBottomMin,
        hugHeight,
    ];

    _singleColumnConstraints = @[
        [_leftColumnStack.topAnchor constraintEqualToAnchor:_columnsContainer.topAnchor constant:BNSpace4],
        [_leftColumnStack.leadingAnchor constraintEqualToAnchor:_columnsContainer.leadingAnchor],
        [_leftColumnStack.trailingAnchor constraintEqualToAnchor:_columnsContainer.trailingAnchor],

        [_rightColumnStack.topAnchor constraintEqualToAnchor:_leftColumnStack.bottomAnchor constant:BNSpace24],
        [_rightColumnStack.leadingAnchor constraintEqualToAnchor:_columnsContainer.leadingAnchor],
        [_rightColumnStack.trailingAnchor constraintEqualToAnchor:_columnsContainer.trailingAnchor],
        [_rightColumnStack.bottomAnchor constraintEqualToAnchor:_columnsContainer.bottomAnchor],
    ];

    [NSLayoutConstraint activateConstraints:@[
        [_headerView.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:BNSpace16],
        [_headerView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_headerView.widthAnchor constraintLessThanOrEqualToConstant:BNSettingsMaxContentWidth],
        [_headerView.heightAnchor constraintEqualToConstant:BNTouchTargetMin],
        _headerLeadingConstraint,
        _headerTrailingConstraint,
        _headerFillConstraint,

        [_scrollView.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor constant:BNSpace12],
        [_scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_contentView.topAnchor constraintEqualToAnchor:_scrollView.topAnchor],
        [_contentView.bottomAnchor constraintEqualToAnchor:_scrollView.bottomAnchor],
        [_contentView.centerXAnchor constraintEqualToAnchor:_scrollView.centerXAnchor],
        _contentLeadingConstraint,
        _contentTrailingConstraint,
        [_contentView.widthAnchor constraintLessThanOrEqualToConstant:BNSettingsMaxContentWidth],
        _contentFillConstraint,

        [_columnsContainer.topAnchor constraintEqualToAnchor:_contentView.topAnchor],
        [_columnsContainer.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor],
        [_columnsContainer.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor],

        [_footerLabel.topAnchor constraintEqualToAnchor:_columnsContainer.bottomAnchor constant:BNSpace24],
        _footerLeadingConstraint,
        _footerTrailingConstraint,
        [_footerLabel.bottomAnchor constraintEqualToAnchor:_contentView.bottomAnchor constant:-BNSpace32],
    ]];

    [self updateResponsiveLayoutForWidth:CGRectGetWidth(self.view.bounds)];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(themeChanged:)
                                                 name:BNThemeDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(dockExpansionChanged:)
                                                 name:BNDockExpansionDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(accountChanged:)
                                                 name:BNAccountDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(accountChanged:)
                                                 name:BNAccountSlotsDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(volumeBalanceChanged:)
                                                 name:BNVolumeBalanceModeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(backgroundPlaybackChanged:)
                                                 name:BNBackgroundPlaybackDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(backgroundChanged:)
                                                 name:BNBackgroundDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(themeScheduleChanged:)
                                                 name:BNThemeScheduleDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(diagnosticsLogChanged:)
                                                 name:BNDiagnosticsLogDidChangeNotification
                                               object:nil];
    [self applyTheme];
}

- (void)syncBackHandler {
    BOOL canPop = (self.navigationController != nil && self.navigationController.viewControllers.count > 1);
    __weak typeof(self) weakSelf = self;
    if (canPop) {
        self.headerView.backHandler = ^{
            [weakSelf.navigationController popViewControllerAnimated:YES];
        };
    } else if (self.exitHandler) {
        self.headerView.backHandler = self.exitHandler;
    } else if (self.presentingViewController != nil) {
        self.headerView.backHandler = ^{
            [weakSelf dismissViewControllerAnimated:YES completion:nil];
        };
    } else {
        self.headerView.backHandler = nil;
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self syncBackHandler];
    BOOL pushed = (self.navigationController != nil && [self.navigationController.viewControllers containsObject:self]);
    if (pushed && !self.backdropView) {
        self.backdropView = BNAttachBackdropToView(self.view);
    }
    if (self.themeDirty || (self.hasAppliedTheme && self.appliedPushed != pushed)) {
        self.themeDirty = NO;
        [self applyTheme];
    }
    [self updateAccountRow];
    [self updateThemeScheduleRow];
    [self updateBackgroundRow];
    [self.dockSwitch setOn:bili_state_dock_expanded() != 0 animated:animated];
    [self.homeRefreshSwitch setOn:[[NSUserDefaults standardUserDefaults] boolForKey:BNHomeAutoRefreshKey] animated:animated];
    [self.backgroundPlaybackSwitch setOn:[[NSUserDefaults standardUserDefaults] boolForKey:BNBackgroundPlaybackEnabledKey] animated:animated];
    [self updateVolumeBalanceRow];
    [self updateDiagnosticsRow];
    [self updateResponsiveLayoutForWidth:CGRectGetWidth(self.view.bounds)];
    [self applyTheme];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
#if BN_AUTOMATION
    BOOL pushed = (self.navigationController != nil && [self.navigationController.viewControllers containsObject:self]);
    NSInteger navCount = self.navigationController ? (NSInteger)self.navigationController.viewControllers.count : 0;
    BNTrace(@"settings appear pushed=%d nav_count=%ld back_btn=%d two_col=%d width=%.0f",
            pushed ? 1 : 0,
            (long)navCount,
            (self.headerView.backHandler != nil) ? 1 : 0,
            (self.appliedTwoColumn == 1) ? 1 : 0,
            CGRectGetWidth(self.view.bounds));
    if (!self.didRunAutoOpen) {
        if ([BNAutomationAction(@"BN_OPEN_BG_SETTINGS") isEqualToString:@"1"]) {
            self.didRunAutoOpen = YES;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf presentBackgroundSettings];
            });
        } else if ([BNAutomationAction(@"BN_OPEN_THEME_SCHEDULE") isEqualToString:@"1"]) {
            self.didRunAutoOpen = YES;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf presentThemeScheduleSettings];
            });
        } else if ([BNAutomationAction(@"BN_OPEN_LOG_VIEWER") isEqualToString:@"1"]) {
            self.didRunAutoOpen = YES;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf presentDiagnosticsLog];
            });
        } else if ([BNAutomationAction(@"BN_OPEN_ACCOUNT_MANAGER") isEqualToString:@"1"]) {
            self.didRunAutoOpen = YES;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf presentAccountManager];
            });
        } else if ([BNAutomationAction(@"BN_TEST_THEME_SCHEDULE_POP") isEqualToString:@"1"]) {
            self.didRunAutoOpen = YES;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf runThemeSchedulePopTest];
            });
        } else if (BNAutomationFlag(@"BN_QA_UPDATE_CHECK")) {
            self.didRunAutoOpen = YES;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                [self.scrollView layoutIfNeeded];
                CGFloat bottomY = MAX(0.0, self.scrollView.contentSize.height + self.scrollView.contentInset.bottom - CGRectGetHeight(self.scrollView.bounds));
                [self.scrollView setContentOffset:CGPointMake(0.0, bottomY) animated:NO];
            });
        }
    }
#endif
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateResponsiveLayoutForWidth:CGRectGetWidth(self.view.bounds)];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        [self updateResponsiveLayoutForWidth:size.width];
        [self.view layoutIfNeeded];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        [self updateResponsiveLayoutForWidth:CGRectGetWidth(self.view.bounds)];
    }];
}

- (void)updateResponsiveLayoutForWidth:(CGFloat)width {
    if (width <= 0.0) return;
    CGFloat side = BNLayoutEdgeWide;
    if (width >= 1024.0) {
        side = BNSpace32;
    } else if (width < BNSettingsTwoColumnBreakpoint) {
        side = BNLayoutEdgeCompact;
    }
    if (fabs(self.headerLeadingConstraint.constant - side) > 0.1) {
        self.headerLeadingConstraint.constant = side;
        self.headerTrailingConstraint.constant = -side;
        self.headerFillConstraint.constant = -(side * 2.0);
        self.contentLeadingConstraint.constant = side;
        self.contentTrailingConstraint.constant = -side;
        self.contentFillConstraint.constant = -(side * 2.0);
        self.footerLeadingConstraint.constant = side;
        self.footerTrailingConstraint.constant = -side;
    }
    NSInteger twoColumnFlag = (width >= BNSettingsTwoColumnBreakpoint) ? 1 : 0;
    if (self.appliedTwoColumn != twoColumnFlag) {
        self.appliedTwoColumn = twoColumnFlag;
        if (twoColumnFlag == 1) {
            [NSLayoutConstraint deactivateConstraints:self.singleColumnConstraints];
            [NSLayoutConstraint activateConstraints:self.twoColumnConstraints];
        } else {
            [NSLayoutConstraint deactivateConstraints:self.twoColumnConstraints];
            [NSLayoutConstraint activateConstraints:self.singleColumnConstraints];
        }
    }
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)themeChanged:(NSNotification *)note {
    (void)note;
    if (!self.isViewLoaded || self.view.window == nil) {
        self.themeDirty = YES;
        return;
    }
    [self applyTheme];
}

- (void)backgroundChanged:(NSNotification *)note {
    (void)note;
    if (!self.isViewLoaded || self.view.window == nil) {
        self.themeDirty = YES;
        return;
    }
    [self updateBackgroundRow];
    [self applyTheme];
}

- (void)themeScheduleChanged:(NSNotification *)note {
    (void)note;
    [self updateThemeScheduleRow];
}

- (void)diagnosticsLogChanged:(NSNotification *)note {
    (void)note;
    [self updateDiagnosticsRow];
}

- (void)updateThemeScheduleRow {
    if (!self.themeScheduleRow) return;
    [self.themeScheduleRow updateDetail:[[BNThemeScheduler sharedScheduler] currentSummaryTitle]];
}

- (void)updateDiagnosticsRow {
    if (!self.diagnosticsRow) return;
    BNLogManager *manager = [BNLogManager sharedManager];
    NSString *detail = manager.isEnabled
        ? [NSString stringWithFormat:@"%lu 条记录", (unsigned long)manager.entryCount]
        : @"已关闭";
    [self.diagnosticsRow updateDetail:detail];
}

- (void)updateBackgroundRow {
    if (!self.backgroundRow) return;
    [self.backgroundRow updateDetail:[[BNBackgroundManager sharedManager] currentModeTitle]];
}

- (void)dockExpansionChanged:(NSNotification *)note {
    (void)note;
    [self.dockSwitch setOn:bili_state_dock_expanded() != 0 animated:YES];
}

- (void)volumeBalanceChanged:(NSNotification *)note {
    (void)note;
    [self updateVolumeBalanceRow];
}

- (void)backgroundPlaybackChanged:(NSNotification *)note {
    (void)note;
    BOOL enabled = [[NSUserDefaults standardUserDefaults] boolForKey:BNBackgroundPlaybackEnabledKey];
    if (self.backgroundPlaybackSwitch && self.backgroundPlaybackSwitch.isOn != enabled) {
        [self.backgroundPlaybackSwitch setOn:enabled animated:YES];
    }
}

- (NSString *)currentVolumeBalanceMode {
    NSString *mode = [[NSUserDefaults standardUserDefaults] stringForKey:BNVolumeBalanceModeKey];
    if ([mode isEqualToString:@"standard"] || [mode isEqualToString:@"off"] || [mode isEqualToString:@"high_dynamic"]) {
        return mode;
    }
    return @"high_dynamic";
}

- (NSString *)titleForVolumeBalanceMode:(NSString *)mode {
    if ([mode isEqualToString:@"standard"]) return @"标准";
    if ([mode isEqualToString:@"off"]) return @"关闭";
    return @"高动态";
}

- (void)updateVolumeBalanceRow {
    if (!self.volumeBalanceRow) return;
    [self.volumeBalanceRow updateDetail:[self titleForVolumeBalanceMode:[self currentVolumeBalanceMode]]];
}

- (void)accountChanged:(NSNotification *)note {
    (void)note;
    [self updateAccountRow];
}

- (void)updateAccountRow {
    BNAccountSession *account = [BNAccountSession sharedSession];
    NSString *detail = @"未登录";
    if (account.hasDualAccounts) {
        BNAccountSlotInfo *mainInfo = [account slotInfoAtIndex:account.mainSlot];
        BNAccountSlotInfo *secInfo = [account slotInfoAtIndex:[account otherSlotForSlot:account.mainSlot]];
        NSString *mainName = mainInfo.uname.length ? mainInfo.uname : @"主号";
        NSString *secName = secInfo.uname.length ? secInfo.uname : @"副号";
        detail = [NSString stringWithFormat:@"主：%@ · 副：%@", mainName, secName];
    } else if (account.loggedIn) {
        NSString *mainName = account.uname.length ? account.uname : @"已登录";
        detail = [NSString stringWithFormat:@"%@（单账号）", mainName];
    } else if (account.expired) {
        detail = @"登录已过期";
    }
    [self.accountRow updateDetail:detail];
}

- (void)presentAccountManager {
    if (self.navigationController) {
        BNAccountManagerViewController *manager = [BNAccountManagerViewController new];
        [self.navigationController pushViewController:manager animated:YES];
    } else {
        BNPresentAccountPanel(self, nil);
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL pushed = (self.navigationController != nil && [self.navigationController.viewControllers containsObject:self]);
    BOOL hasBg = [BNBackgroundManager sharedManager].hasActiveBackground;
    BOOL isDark = theme.isDark;
    if (self.hasAppliedTheme &&
        self.appliedThemeDark == isDark &&
        self.appliedHasBg == hasBg &&
        self.appliedPushed == pushed &&
        !self.themeDirty) {
        return;
    }
    self.hasAppliedTheme = YES;
    self.appliedThemeDark = isDark;
    self.appliedHasBg = hasBg;
    self.appliedPushed = pushed;
    self.themeDirty = NO;
    self.view.backgroundColor = (!pushed && hasBg) ? UIColor.clearColor : [theme color:BNColorRoleBackground];
    self.scrollView.indicatorStyle = isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    [self.backdropView refreshAppearance];
    [self.headerView applyTheme];
    [self.darkSwitch setOn:theme.isDark animated:NO];
    for (BNSettingRow *row in self.allRows) [row applyTheme];
    for (UIView *group in self.groups) {
        BNStyleSurfaceCard(group, BNRadiusSurface);
    }
    for (UILabel *label in self.sectionLabels) {
        label.font = [theme font:BNTextRoleCommentMeta];
        label.textColor = [theme color:BNColorRoleTextSecondary];
    }
    self.footerLabel.font = [theme font:BNTextRoleMicro];
    self.footerLabel.textColor = [theme color:BNColorRoleTextTertiary];
}

- (void)scrollToTop {
    [self.scrollView setContentOffset:CGPointMake(0, -self.scrollView.contentInset.top) animated:YES];
}

#pragma mark - Sections

- (UILabel *)sectionTitle:(NSString *)title {
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = title;
    label.font = [[BNTheme sharedTheme] font:BNTextRoleCommentMeta];
    label.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextSecondary];
    [self.sectionLabels addObject:label];
    return label;
}

- (UIView *)sectionContainerWithTitle:(NSString *)titleText rows:(NSArray<BNSettingRow *> *)rows {
    UIView *container = [UIView new];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *title = [self sectionTitle:titleText];
    UIView *group = [self groupWithRows:rows];
    [container addSubview:title];
    [container addSubview:group];
    [NSLayoutConstraint activateConstraints:@[
        [title.topAnchor constraintEqualToAnchor:container.topAnchor],
        [title.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:BNSpace4],
        [title.trailingAnchor constraintLessThanOrEqualToAnchor:container.trailingAnchor],
        [group.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:BNSpace8],
        [group.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [group.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [group.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
    ]];
    return container;
}

- (void)addSectionToStack:(UIStackView *)stack section:(UIView *)sectionView {
    if (stack && sectionView) {
        [stack addArrangedSubview:sectionView];
    }
}

- (UIView *)groupWithRows:(NSArray<BNSettingRow *> *)rows {
    UIView *group = [UIView new];
    group.translatesAutoresizingMaskIntoConstraints = NO;
    group.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleSurface];
    group.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
    group.layer.masksToBounds = YES;
    [self.groups addObject:group];
    UIView *previous = nil;
    for (NSInteger index = 0; index < (NSInteger)rows.count; index++) {
        BNSettingRow *row = rows[index];
        [group addSubview:row];
        [row hideSeparator:(index == (NSInteger)rows.count - 1)];
        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:group.leadingAnchor],
            [row.trailingAnchor constraintEqualToAnchor:group.trailingAnchor],
            [row.heightAnchor constraintEqualToConstant:BNSettingsRowHeight],
            previous ? [row.topAnchor constraintEqualToAnchor:previous.bottomAnchor]
                     : [row.topAnchor constraintEqualToAnchor:group.topAnchor],
        ]];
        previous = row;
    }
    if (previous) {
        [previous.bottomAnchor constraintEqualToAnchor:group.bottomAnchor].active = YES;
    } else {
        [group.heightAnchor constraintEqualToConstant:1].active = YES;
    }
    [_allRows addObjectsFromArray:rows];
    return group;
}

- (UIView *)buildAccountSection {
    BNSettingRow *account = [[BNSettingRow alloc] initWithTitle:@"双账号管理" detail:@"" icon:@"user" kind:BNSettingRowKindDisclosure];
    self.accountRow = account;
    __weak typeof(self) weakSelf = self;
    account.actionHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self presentAccountManager];
    };
    [self updateAccountRow];
    return [self sectionContainerWithTitle:@"账号" rows:@[account]];
}

- (UIView *)buildStorageSection {
    BNSettingRow *clear = [[BNSettingRow alloc] initWithTitle:@"清除图片缓存" detail:@"" icon:@"trash" kind:BNSettingRowKindAction];
    clear.actionHandler = ^{
        [[BNImageLoader sharedLoader] clearAllCaches];
        BNShowToast(@"图片缓存已清理", NO);
    };
    return [self sectionContainerWithTitle:@"存储" rows:@[clear]];
}

- (UIView *)buildDiagnosticsSection {
    BNSettingRow *diagnostics = [[BNSettingRow alloc] initWithTitle:@"诊断日志与导出"
                                                             detail:@""
                                                               icon:@"inbox"
                                                               kind:BNSettingRowKindDisclosure];
    self.diagnosticsRow = diagnostics;
    __weak typeof(self) weakSelf = self;
    diagnostics.actionHandler = ^{
        [weakSelf presentDiagnosticsLog];
    };
    [self updateDiagnosticsRow];
    return [self sectionContainerWithTitle:@"诊断与日志" rows:@[diagnostics]];
}

- (void)presentDiagnosticsLog {
    if (!self.navigationController) return;
    BNDiagnosticsLogViewController *logVC = [BNDiagnosticsLogViewController new];
    [self.navigationController pushViewController:logVC animated:YES];
}

- (UIView *)buildAboutSection {
    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    NSString *version = [NSString stringWithFormat:@"%@ (%@)",
                         info[@"CFBundleShortVersionString"] ?: @"1.0.0",
                         info[@"CFBundleVersion"] ?: @"1"];
    BNSettingRow *versionRow = [[BNSettingRow alloc] initWithTitle:@"BiliView" detail:version icon:@"play" kind:BNSettingRowKindInfo];
    BNSettingRow *core = [[BNSettingRow alloc] initWithTitle:@"Rust 核心" detail:BNCoreVersion() icon:@"settings" kind:BNSettingRowKindInfo];
    BNUpdateChecker *updater = [BNUpdateChecker sharedChecker];
    BNSettingRow *checkUpdate = [[BNSettingRow alloc] initWithTitle:@"检查更新"
                                                             detail:updater.isRepoConfigured ? @"GitHub" : @"未配置"
                                                               icon:@"refresh"
                                                               kind:BNSettingRowKindDisclosure];
    __weak typeof(self) weakSelf = self;
    checkUpdate.actionHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self) [[BNUpdateChecker sharedChecker] checkForUpdatesInteractive:YES fromViewController:self];
    };
    BNSettingRow *githubRow = [[BNSettingRow alloc] initWithTitle:@"GitHub 项目主页"
                                                           detail:updater.isRepoConfigured ? updater.githubRepoSlug : @"未配置"
                                                             icon:@"external-link"
                                                             kind:BNSettingRowKindDisclosure];
    githubRow.actionHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSURL *repoURL = [BNUpdateChecker sharedChecker].githubRepoURL;
        if (repoURL) {
            [[UIApplication sharedApplication] openURL:repoURL options:@{} completionHandler:nil];
        } else {
            [[BNUpdateChecker sharedChecker] checkForUpdatesInteractive:YES fromViewController:self];
        }
    };
    BNSettingRow *licenses = [[BNSettingRow alloc] initWithTitle:@"开源许可" detail:@"" icon:@"alert-circle" kind:BNSettingRowKindDisclosure];
    licenses.actionHandler = ^{ [weakSelf presentLicenses]; };
    return [self sectionContainerWithTitle:@"关于" rows:@[versionRow, core, checkUpdate, githubRow, licenses]];
}

- (UIView *)buildAppearanceSection {
    BNSettingRow *dark = [[BNSettingRow alloc] initWithTitle:@"深色模式" detail:@"" icon:@"moon" kind:BNSettingRowKindSwitch];
    dark.switchControl.on = [BNTheme sharedTheme].isDark;
    self.darkSwitch = dark.switchControl;
    __weak typeof(self) weakSelf = self;
    dark.valueChangedHandler = ^(BOOL on) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        bili_state_set_theme_dark(on ? 1 : 0);
        [[BNTheme sharedTheme] setDark:on notify:YES];
    };

    BNSettingRow *themeSchedule = [[BNSettingRow alloc] initWithTitle:@"自动切换深浅"
                                                               detail:[[BNThemeScheduler sharedScheduler] currentSummaryTitle]
                                                                 icon:@"clock"
                                                                 kind:BNSettingRowKindDisclosure];
    self.themeScheduleRow = themeSchedule;
    themeSchedule.actionHandler = ^{
        [weakSelf presentThemeScheduleSettings];
    };

    BNSettingRow *backgroundRow = [[BNSettingRow alloc] initWithTitle:@"自定义背景"
                                                               detail:[[BNBackgroundManager sharedManager] currentModeTitle]
                                                                 icon:@"photo"
                                                                 kind:BNSettingRowKindDisclosure];
    self.backgroundRow = backgroundRow;
    backgroundRow.actionHandler = ^{
        [weakSelf presentBackgroundSettings];
    };

    BNSettingRow *dock = [[BNSettingRow alloc] initWithTitle:@"展开导航栏" detail:@"" icon:@"layout-grid" kind:BNSettingRowKindSwitch];
    self.dockSwitch = dock.switchControl;
    [dock setSwitchOn:bili_state_dock_expanded() != 0];
    dock.valueChangedHandler = ^(BOOL on) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (self.dockExpansionHandler) {
            self.dockExpansionHandler(on);
        } else {
            bili_state_set_dock_expanded(on ? 1 : 0);
            [[NSUserDefaults standardUserDefaults] setBool:on forKey:@"BNDockExpanded"];
            [[NSNotificationCenter defaultCenter] postNotificationName:BNDockExpansionDidChangeNotification object:self];
        }
    };

    return [self sectionContainerWithTitle:@"外观" rows:@[dark, themeSchedule, backgroundRow, dock]];
}

- (UIView *)buildBrowseAndPlaybackSection {
    BNSettingRow *autoRefresh = [[BNSettingRow alloc] initWithTitle:@"进入首页自动刷新" detail:@"" icon:@"refresh" kind:BNSettingRowKindSwitch];
    self.homeRefreshSwitch = autoRefresh.switchControl;
    [autoRefresh setSwitchOn:[[NSUserDefaults standardUserDefaults] boolForKey:BNHomeAutoRefreshKey]];
    autoRefresh.valueChangedHandler = ^(BOOL on) {
        [[NSUserDefaults standardUserDefaults] setBool:on forKey:BNHomeAutoRefreshKey];
    };

    BNSettingRow *backgroundPlayback = [[BNSettingRow alloc] initWithTitle:@"后台播放" detail:@"" icon:@"headphones" kind:BNSettingRowKindSwitch];
    self.backgroundPlaybackSwitch = backgroundPlayback.switchControl;
    [backgroundPlayback setSwitchOn:[[NSUserDefaults standardUserDefaults] boolForKey:BNBackgroundPlaybackEnabledKey]];
    backgroundPlayback.valueChangedHandler = ^(BOOL on) {
        [[NSUserDefaults standardUserDefaults] setBool:on forKey:BNBackgroundPlaybackEnabledKey];
        [[NSNotificationCenter defaultCenter] postNotificationName:BNBackgroundPlaybackDidChangeNotification object:nil];
    };

    BNSettingRow *volume = [[BNSettingRow alloc] initWithTitle:@"音量均衡" detail:@"" icon:@"sliders" kind:BNSettingRowKindDisclosure];
    self.volumeBalanceRow = volume;
    __weak typeof(self) weakSelf = self;
    volume.actionHandler = ^{
        [weakSelf presentVolumeBalancePicker];
    };
    [self updateVolumeBalanceRow];

    return [self sectionContainerWithTitle:@"浏览与播放" rows:@[autoRefresh, backgroundPlayback, volume]];
}

- (void)presentThemeScheduleSettings {
    if (!self.navigationController) return;
    BNThemeScheduleViewController *scheduleVC = [BNThemeScheduleViewController new];
    [self.navigationController pushViewController:scheduleVC animated:YES];
}

#if BN_AUTOMATION
- (void)runThemeSchedulePopTest {
    if (!self.navigationController) return;
    BNThemeScheduleViewController *scheduleVC = [BNThemeScheduleViewController new];
    [self.navigationController pushViewController:scheduleVC animated:YES];
    __weak typeof(self) weakSelf = self;
    __weak BNThemeScheduleViewController *weakSchedule = scheduleVC;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        __strong BNThemeScheduleViewController *schedule = weakSchedule;
        if (!self || !schedule || !self.navigationController) return;
        CGPoint edgePoint = CGPointMake(12.0, 200.0);
        CGPoint centerPoint = CGPointMake(CGRectGetMidX(schedule.view.bounds), CGRectGetMidY(schedule.view.bounds));
        CGPoint edgeWindowPoint = [schedule.view convertPoint:edgePoint toView:nil];
        CGPoint centerWindowPoint = [schedule.view convertPoint:centerPoint toView:nil];
        BOOL respondsShould = [schedule respondsToSelector:@selector(bn_shouldAllowInteractivePopAtPoint:)];
        BOOL respondsFull = [schedule respondsToSelector:@selector(bn_allowsFullWidthInteractivePopAtPoint:)];
        BOOL allowEdge = respondsShould
            ? [(id<BNInteractivePopHandling>)schedule bn_shouldAllowInteractivePopAtPoint:edgeWindowPoint]
            : NO;
        BOOL allowFull = respondsFull
            ? [(id<BNInteractivePopHandling>)schedule bn_allowsFullWidthInteractivePopAtPoint:centerWindowPoint]
            : NO;

        id<UIGestureRecognizerDelegate> popDelegate = self.navigationController.interactivePopGestureRecognizer.delegate;
        if (popDelegate && [popDelegate respondsToSelector:@selector(gestureRecognizerShouldBegin:)]) {
            (void)[popDelegate gestureRecognizerShouldBegin:self.navigationController.interactivePopGestureRecognizer];
        }
        if ([self.navigationController isKindOfClass:[BNNavigationController class]]) {
            BNNavigationController *bnNav = (BNNavigationController *)self.navigationController;
            if (bnNav.edgePopGesture.delegate &&
                [bnNav.edgePopGesture.delegate respondsToSelector:@selector(gestureRecognizerShouldBegin:)]) {
                (void)[bnNav.edgePopGesture.delegate gestureRecognizerShouldBegin:bnNav.edgePopGesture];
            }
        }

        [self.navigationController popViewControllerAnimated:YES];
        if (respondsShould && respondsFull && allowEdge && allowFull) {
            BNTrace(@"nav theme_schedule_pop_safe=1");
        }
    });
}
#endif

- (void)presentBackgroundSettings {
    if (!self.navigationController) return;
    BNBackgroundSettingsViewController *bgVC = [BNBackgroundSettingsViewController new];
    [self.navigationController pushViewController:bgVC animated:YES];
}

- (void)presentVolumeBalancePicker {
    NSString *current = [self currentVolumeBalanceMode];
    NSArray<NSString *> *modes = @[@"standard", @"high_dynamic", @"off"];
    NSArray<BNSheetRow *> *rows = @[
        [BNSheetRow rowWithTitle:@"标准" subtitle:@"均衡多数视频音量" identifier:0 selected:[current isEqualToString:@"standard"] enabled:YES],
        [BNSheetRow rowWithTitle:@"高动态" subtitle:@"保留更多动态起伏" identifier:1 selected:[current isEqualToString:@"high_dynamic"] enabled:YES],
        [BNSheetRow rowWithTitle:@"关闭" subtitle:@"保持原始音频输出" identifier:2 selected:[current isEqualToString:@"off"] enabled:YES],
    ];
    BNInteractionSheet *sheet = [[BNInteractionSheet alloc] initWithTitle:@"音量均衡" message:@"" rows:rows mode:BNSheetModeSingle confirmTitle:@"确定"];
    __weak typeof(self) weakSelf = self;
    __weak BNInteractionSheet *weakSheet = sheet;
    sheet.confirmHandler = ^(NSArray<NSNumber *> *selected) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || selected.count == 0) {
            [weakSheet dismiss];
            return;
        }
        NSInteger idx = selected.firstObject.integerValue;
        NSString *chosen = (idx >= 0 && idx < (NSInteger)modes.count) ? modes[idx] : @"high_dynamic";
        [[NSUserDefaults standardUserDefaults] setObject:chosen forKey:BNVolumeBalanceModeKey];
        [self updateVolumeBalanceRow];
        [[NSNotificationCenter defaultCenter] postNotificationName:BNVolumeBalanceModeNotification object:nil];
        [weakSheet dismiss];
    };
    [sheet showInView:self.view];
}

- (void)presentLicenses {
    BNLicensesViewController *licenses = [BNLicensesViewController new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:licenses];
    BNTheme *theme = [BNTheme sharedTheme];
    nav.navigationBar.barTintColor = [theme color:BNColorRoleBackgroundElevated];
    nav.navigationBar.translucent = NO;
    nav.navigationBar.tintColor = [theme color:BNColorRoleAccentText];
    nav.navigationBar.titleTextAttributes = @{
        NSForegroundColorAttributeName: [theme color:BNColorRoleTextPrimary],
        NSFontAttributeName: [theme font:BNTextRoleSectionTitle],
    };
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}

@end
