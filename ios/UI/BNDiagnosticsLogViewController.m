#import "BNDiagnosticsLogViewController.h"
#import "BNBackgroundManager.h"
#import "BNComponents.h"
#import "BNLogManager.h"
#import "BNNavigationController.h"
#import "BNTheme.h"

@interface BNDiagnosticsLogViewController ()
@property (nonatomic, strong, nullable) BNBackdropView *backdropView;
@property (nonatomic, strong) BNPageHeaderView *headerView;
@property (nonatomic, strong) UIView *contentContainer;

@property (nonatomic, strong) UIControl *switchCard;
@property (nonatomic, strong) BNIconBadgeView *switchBadge;
@property (nonatomic, strong) UILabel *switchTitleLabel;
@property (nonatomic, strong) UILabel *switchSubtitleLabel;
@property (nonatomic, strong) UISwitch *enableSwitch;

@property (nonatomic, strong) UIStackView *actionBar;
@property (nonatomic, strong) UIButton *exportButton;
@property (nonatomic, strong) UIButton *clipboardButton;
@property (nonatomic, strong) UIButton *clearButton;

@property (nonatomic, strong) UIView *logCard;
@property (nonatomic, strong) UITextView *logTextView;

@property (nonatomic, copy) NSString *currentReportText;
@property (nonatomic, assign) BOOL didInitialScroll;

@property (nonatomic, strong) NSLayoutConstraint *headerLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerFillConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentFillConstraint;
@end

@implementation BNDiagnosticsLogViewController

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (!self) return nil;
    self.title = @"诊断日志";
    return self;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];
    _backdropView = BNAttachBackdropToView(self.view);

    _headerView = [BNPageHeaderView new];
    _headerView.title = @"诊断日志";
    _headerView.detail = @"";
    __weak typeof(self) weakSelf = self;
    _headerView.backHandler = ^{
        [weakSelf.navigationController popViewControllerAnimated:YES];
    };
    [self.view addSubview:_headerView];

    _contentContainer = [UIView new];
    _contentContainer.translatesAutoresizingMaskIntoConstraints = NO;
    _contentContainer.backgroundColor = UIColor.clearColor;
    [self.view addSubview:_contentContainer];

    [self buildSwitchCard];
    [self buildActionBar];
    [self buildLogCard];

    _headerLeadingConstraint = [_headerView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _headerTrailingConstraint = [_headerView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _headerFillConstraint = [_headerView.widthAnchor constraintEqualToAnchor:self.view.widthAnchor constant:-(BNLayoutEdgeWide * 2.0)];
    _headerFillConstraint.priority = 999;

    _contentLeadingConstraint = [_contentContainer.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _contentTrailingConstraint = [_contentContainer.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _contentFillConstraint = [_contentContainer.widthAnchor constraintEqualToAnchor:self.view.widthAnchor constant:-(BNLayoutEdgeWide * 2.0)];
    _contentFillConstraint.priority = 999;

    [NSLayoutConstraint activateConstraints:@[
        [_headerView.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:BNSpace16],
        [_headerView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_headerView.widthAnchor constraintLessThanOrEqualToConstant:820],
        [_headerView.heightAnchor constraintEqualToConstant:BNTouchTargetMin],
        _headerLeadingConstraint,
        _headerTrailingConstraint,
        _headerFillConstraint,

        [_contentContainer.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor constant:BNSpace12],
        [_contentContainer.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_contentContainer.widthAnchor constraintLessThanOrEqualToConstant:820],
        [_contentContainer.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-BNSpace24],
        _contentLeadingConstraint,
        _contentTrailingConstraint,
        _contentFillConstraint,

        [_switchCard.topAnchor constraintEqualToAnchor:_contentContainer.topAnchor],
        [_switchCard.leadingAnchor constraintEqualToAnchor:_contentContainer.leadingAnchor],
        [_switchCard.trailingAnchor constraintEqualToAnchor:_contentContainer.trailingAnchor],

        [_actionBar.topAnchor constraintEqualToAnchor:_switchCard.bottomAnchor constant:BNSpace12],
        [_actionBar.leadingAnchor constraintEqualToAnchor:_contentContainer.leadingAnchor],
        [_actionBar.trailingAnchor constraintLessThanOrEqualToAnchor:_contentContainer.trailingAnchor],

        [_logCard.topAnchor constraintEqualToAnchor:_actionBar.bottomAnchor constant:BNSpace12],
        [_logCard.leadingAnchor constraintEqualToAnchor:_contentContainer.leadingAnchor],
        [_logCard.trailingAnchor constraintEqualToAnchor:_contentContainer.trailingAnchor],
        [_logCard.bottomAnchor constraintEqualToAnchor:_contentContainer.bottomAnchor],
    ]];

    [self updateMarginsForWidth:CGRectGetWidth(self.view.bounds)];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(themeChanged:)
                                                 name:BNThemeDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(diagnosticsLogChanged:)
                                                 name:BNDiagnosticsLogDidChangeNotification
                                               object:nil];

    [self applyTheme];
    [self refreshReportScrollingToBottom:YES];
}

- (void)buildSwitchCard {
    _switchCard = [UIControl new];
    _switchCard.translatesAutoresizingMaskIntoConstraints = NO;
    _switchCard.clipsToBounds = YES;
    [_switchCard addTarget:self action:@selector(switchCardTapped) forControlEvents:UIControlEventTouchUpInside];
    [_contentContainer addSubview:_switchCard];

    _switchBadge = [[BNIconBadgeView alloc] initWithIcon:@"inbox" iconSize:BNIconSizeMedium badgeSide:32];
    [_switchCard addSubview:_switchBadge];

    _switchTitleLabel = [UILabel new];
    _switchTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _switchTitleLabel.text = @"记录诊断日志";
    _switchTitleLabel.numberOfLines = 1;
    _switchTitleLabel.userInteractionEnabled = NO;
    [_switchCard addSubview:_switchTitleLabel];

    _switchSubtitleLabel = [UILabel new];
    _switchSubtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _switchSubtitleLabel.text = @"本地脱敏环形缓存（最多 800 条，512 KB 自动轮转）";
    _switchSubtitleLabel.numberOfLines = 1;
    _switchSubtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _switchSubtitleLabel.userInteractionEnabled = NO;
    [_switchCard addSubview:_switchSubtitleLabel];

    _enableSwitch = [UISwitch new];
    _enableSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    _enableSwitch.on = [BNLogManager sharedManager].isEnabled;
    [_enableSwitch addTarget:self action:@selector(enableSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    [_switchCard addSubview:_enableSwitch];

    [_switchTitleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_switchSubtitleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    [NSLayoutConstraint activateConstraints:@[
        [_switchBadge.leadingAnchor constraintEqualToAnchor:_switchCard.leadingAnchor constant:BNLayoutPanelInset],
        [_switchBadge.centerYAnchor constraintEqualToAnchor:_switchCard.centerYAnchor],

        [_switchTitleLabel.leadingAnchor constraintEqualToAnchor:_switchBadge.trailingAnchor constant:BNSpace12],
        [_switchTitleLabel.topAnchor constraintEqualToAnchor:_switchCard.topAnchor constant:BNSpace12],
        [_switchTitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_enableSwitch.leadingAnchor constant:-BNSpace12],

        [_switchSubtitleLabel.leadingAnchor constraintEqualToAnchor:_switchTitleLabel.leadingAnchor],
        [_switchSubtitleLabel.topAnchor constraintEqualToAnchor:_switchTitleLabel.bottomAnchor constant:BNSpace2],
        [_switchSubtitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_enableSwitch.leadingAnchor constant:-BNSpace12],
        [_switchSubtitleLabel.bottomAnchor constraintEqualToAnchor:_switchCard.bottomAnchor constant:-BNSpace12],

        [_enableSwitch.trailingAnchor constraintEqualToAnchor:_switchCard.trailingAnchor constant:-BNLayoutPanelInset],
        [_enableSwitch.centerYAnchor constraintEqualToAnchor:_switchCard.centerYAnchor],
    ]];
}

- (UIButton *)actionButtonWithTitle:(NSString *)title iconName:(nullable NSString *)iconName action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.accessibilityLabel = title;
    [button setTitle:title forState:UIControlStateNormal];
    button.contentEdgeInsets = UIEdgeInsetsMake(0, BNSpace16, 0, BNSpace16);
    if (iconName.length) {
        UIImage *icon = [[BNTheme sharedTheme] iconNamed:iconName size:BNIconSizeSmall filled:NO];
        [button setImage:icon forState:UIControlStateNormal];
        button.imageEdgeInsets = UIEdgeInsetsMake(0, -BNSpace4, 0, BNSpace4);
        button.titleEdgeInsets = UIEdgeInsetsMake(0, BNSpace4, 0, -BNSpace4);
        button.contentEdgeInsets = UIEdgeInsetsMake(0, BNSpace16, 0, BNSpace16);
    }
    [button.heightAnchor constraintEqualToConstant:BNTouchTargetMin].active = YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)buildActionBar {
    _actionBar = [UIStackView new];
    _actionBar.translatesAutoresizingMaskIntoConstraints = NO;
    _actionBar.axis = UILayoutConstraintAxisHorizontal;
    _actionBar.alignment = UIStackViewAlignmentCenter;
    _actionBar.spacing = BNSpace12;
    [_contentContainer addSubview:_actionBar];

    _exportButton = [self actionButtonWithTitle:@"导出日志文件" iconName:@"share" action:@selector(exportTapped:)];
    _clipboardButton = [self actionButtonWithTitle:@"复制日志" iconName:nil action:@selector(copyTapped)];
    _clearButton = [self actionButtonWithTitle:@"清空" iconName:@"trash" action:@selector(clearTapped)];

    [_actionBar addArrangedSubview:_exportButton];
    [_actionBar addArrangedSubview:_clipboardButton];
    [_actionBar addArrangedSubview:_clearButton];
}

- (void)buildLogCard {
    _logCard = [UIView new];
    _logCard.translatesAutoresizingMaskIntoConstraints = NO;
    _logCard.clipsToBounds = YES;
    [_contentContainer addSubview:_logCard];

    _logTextView = [UITextView new];
    _logTextView.translatesAutoresizingMaskIntoConstraints = NO;
    _logTextView.editable = NO;
    _logTextView.selectable = YES;
    _logTextView.alwaysBounceVertical = YES;
    _logTextView.alwaysBounceHorizontal = NO;
    _logTextView.showsHorizontalScrollIndicator = NO;
    _logTextView.backgroundColor = UIColor.clearColor;
    _logTextView.textContainerInset = UIEdgeInsetsMake(BNLayoutPanelInset, BNLayoutPanelInset, BNLayoutPanelInset, BNLayoutPanelInset);
    _logTextView.textContainer.lineFragmentPadding = 0;
    [_logCard addSubview:_logTextView];

    [NSLayoutConstraint activateConstraints:@[
        [_logTextView.topAnchor constraintEqualToAnchor:_logCard.topAnchor],
        [_logTextView.leadingAnchor constraintEqualToAnchor:_logCard.leadingAnchor],
        [_logTextView.trailingAnchor constraintEqualToAnchor:_logCard.trailingAnchor],
        [_logTextView.bottomAnchor constraintEqualToAnchor:_logCard.bottomAnchor],
    ]];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.didInitialScroll) {
        self.didInitialScroll = YES;
        [self scrollTextViewToBottom];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateMarginsForWidth:CGRectGetWidth(self.view.bounds)];
    if (!self.didInitialScroll && self.currentReportText.length > 0 && CGRectGetHeight(self.logTextView.bounds) > 0.0) {
        self.didInitialScroll = YES;
        [self scrollTextViewToBottom];
    }
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self updateMarginsForWidth:size.width];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self updateMarginsForWidth:CGRectGetWidth(self.view.bounds)];
    }];
}

- (void)updateMarginsForWidth:(CGFloat)width {
    if (width <= 0) return;
    CGFloat side = width < 420.0 ? BNLayoutEdgeCompact : BNLayoutEdgeWide;
    if (fabs(self.headerLeadingConstraint.constant - side) > 0.1) {
        self.headerLeadingConstraint.constant = side;
        self.headerTrailingConstraint.constant = -side;
        self.headerFillConstraint.constant = -(side * 2.0);
        self.contentLeadingConstraint.constant = side;
        self.contentTrailingConstraint.constant = -side;
        self.contentFillConstraint.constant = -(side * 2.0);
    }
    self.actionBar.spacing = (width < 420.0) ? BNSpace8 : BNSpace12;
}

#pragma mark - Actions

- (void)switchCardTapped {
    BOOL next = !self.enableSwitch.isOn;
    [self.enableSwitch setOn:next animated:YES];
    [BNLogManager sharedManager].enabled = next;
}

- (void)enableSwitchChanged:(UISwitch *)sender {
    [BNLogManager sharedManager].enabled = sender.isOn;
}

- (void)exportTapped:(UIButton *)sender {
    NSError *error = nil;
    NSURL *fileURL = [[BNLogManager sharedManager] writeExportFileReturningError:&error];
    if (!fileURL) {
        BNShowToastInView(self.view, @"导出诊断日志失败", YES);
        return;
    }
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[fileURL]
                                                                         applicationActivities:nil];
    UIPopoverPresentationController *popover = activity.popoverPresentationController;
    if (popover) {
        popover.sourceView = sender;
        popover.sourceRect = sender.bounds;
        popover.permittedArrowDirections = UIPopoverArrowDirectionAny;
    }
    [self presentViewController:activity animated:YES completion:nil];
}

- (void)copyTapped {
    NSString *report = self.currentReportText.length
        ? self.currentReportText
        : [[BNLogManager sharedManager] formattedDiagnosticReport];
    [UIPasteboard generalPasteboard].string = report ?: @"";
    BNShowToast(@"诊断日志已复制", NO);
}

- (void)clearTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"清空诊断日志"
                                                                   message:@"将清除本地缓存的诊断日志与历史崩溃记录，确定继续吗？"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [[BNLogManager sharedManager] clearLogs];
        [self refreshReportScrollingToBottom:NO];
        BNShowToast(@"诊断日志已清空", NO);
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Refresh & Theme

- (void)themeChanged:(NSNotification *)note {
    [self applyTheme];
    [self refreshReportScrollingToBottom:NO];
}

- (void)diagnosticsLogChanged:(NSNotification *)note {
    BOOL shouldScroll = !self.logTextView.isDragging && !self.logTextView.isTracking && !self.logTextView.isDecelerating;
    [self refreshReportScrollingToBottom:shouldScroll];
}

- (void)refreshReportScrollingToBottom:(BOOL)scrollToBottom {
    BNLogManager *manager = [BNLogManager sharedManager];
    [self.enableSwitch setOn:manager.isEnabled animated:NO];
    NSUInteger count = manager.entryCount;
    self.headerView.detail = manager.isEnabled
        ? [NSString stringWithFormat:@"%lu 条记录", (unsigned long)count]
        : @"已关闭";

    NSString *report = [manager formattedDiagnosticReport];
    self.currentReportText = report ?: @"";
    self.logTextView.text = self.currentReportText;
    if (scrollToBottom) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self scrollTextViewToBottom];
        });
    }
}

- (void)scrollTextViewToBottom {
    NSUInteger len = self.logTextView.text.length;
    if (len == 0) return;
    [self.logTextView layoutIfNeeded];
    CGFloat contentHeight = self.logTextView.contentSize.height;
    CGFloat boundsHeight = CGRectGetHeight(self.logTextView.bounds);
    if (boundsHeight > 0.0 && contentHeight > boundsHeight) {
        CGFloat maxOffsetY = MAX(-self.logTextView.contentInset.top,
                                 contentHeight - boundsHeight + self.logTextView.contentInset.bottom);
        [self.logTextView setContentOffset:CGPointMake(0.0, maxOffsetY) animated:NO];
    } else {
        [self.logTextView scrollRangeToVisible:NSMakeRange(len - 1, 1)];
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.view.backgroundColor = [theme color:BNColorRoleBackground];
    [self.backdropView refreshAppearance];
    [self.headerView applyTheme];

    BNStyleSurfaceCard(self.switchCard, BNRadiusSurface);
    [self.switchBadge applyTheme];
    self.switchTitleLabel.font = [theme font:BNTextRoleBody];
    self.switchTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.switchSubtitleLabel.font = [theme font:BNTextRoleMicro];
    self.switchSubtitleLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.enableSwitch.onTintColor = [theme color:BNColorRoleAccent];
    self.enableSwitch.tintColor = [theme color:BNColorRoleControlFill];

    CGFloat btnRadius = [theme radius:BNRadiusControl];
    CGFloat borderWidth = 1.0 / [UIScreen mainScreen].scale;
    CGColorRef borderColor = [[theme color:BNColorRoleCardBorder] CGColor];

    self.exportButton.backgroundColor = [theme color:BNColorRoleAccent];
    self.exportButton.tintColor = [theme color:BNColorRoleOnAccent];
    self.exportButton.titleLabel.font = [theme font:BNTextRoleButton];
    [self.exportButton setTitleColor:[theme color:BNColorRoleOnAccent] forState:UIControlStateNormal];
    [self.exportButton setImage:[theme iconNamed:@"share" size:BNIconSizeSmall filled:NO] forState:UIControlStateNormal];
    self.exportButton.layer.cornerRadius = btnRadius;

    self.clipboardButton.backgroundColor = [theme color:BNColorRoleSurface];
    self.clipboardButton.titleLabel.font = [theme font:BNTextRoleButton];
    [self.clipboardButton setTitleColor:[theme color:BNColorRoleTextPrimary] forState:UIControlStateNormal];
    self.clipboardButton.layer.cornerRadius = btnRadius;
    self.clipboardButton.layer.borderWidth = borderWidth;
    self.clipboardButton.layer.borderColor = borderColor;

    self.clearButton.backgroundColor = [theme color:BNColorRoleSurface];
    self.clearButton.tintColor = [theme color:BNColorRoleDanger];
    self.clearButton.titleLabel.font = [theme font:BNTextRoleButton];
    [self.clearButton setTitleColor:[theme color:BNColorRoleDanger] forState:UIControlStateNormal];
    [self.clearButton setImage:[theme iconNamed:@"trash" size:BNIconSizeSmall filled:NO] forState:UIControlStateNormal];
    self.clearButton.layer.cornerRadius = btnRadius;
    self.clearButton.layer.borderWidth = borderWidth;
    self.clearButton.layer.borderColor = borderColor;

    BNStyleSurfaceCard(self.logCard, BNRadiusSurface);
    self.logTextView.font = [theme monospacedFont:BNTextRoleMeta];
    self.logTextView.textColor = [theme color:BNColorRoleTextSecondary];
}

@end
