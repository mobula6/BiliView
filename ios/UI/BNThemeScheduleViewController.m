#import "BNThemeScheduleViewController.h"
#import <CoreLocation/CoreLocation.h>
#import "BNThemeScheduler.h"
#import "BNTheme.h"
#import "BNComponents.h"
#import "BNBackgroundManager.h"
#import "BNNavigationController.h"
#import "bili_core.h"

typedef NS_ENUM(NSInteger, BNExpandedTimePicker) {
    BNExpandedTimePickerNone = 0,
    BNExpandedTimePickerDark = 1,
    BNExpandedTimePickerLight = 2,
};

#pragma mark - Option Row

@interface BNThemeScheduleOptionRow : UIControl
@property (nonatomic, assign) BNThemeScheduleMode scheduleMode;
@property (nonatomic, strong) BNIconBadgeView *iconBadge;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIImageView *checkView;
@property (nonatomic, strong) UIView *separator;
@property (nonatomic, assign) BOOL rowSelected;
- (instancetype)initWithMode:(BNThemeScheduleMode)mode title:(NSString *)title icon:(NSString *)icon showSeparator:(BOOL)showSeparator;
- (void)applyTheme;
@end

@implementation BNThemeScheduleOptionRow

- (instancetype)initWithMode:(BNThemeScheduleMode)mode title:(NSString *)title icon:(NSString *)icon showSeparator:(BOOL)showSeparator {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _scheduleMode = mode;

    _iconBadge = [[BNIconBadgeView alloc] initWithIcon:icon iconSize:BNIconSizeMedium badgeSide:32];
    [self addSubview:_iconBadge];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.text = title;
    _titleLabel.numberOfLines = 1;
    _titleLabel.userInteractionEnabled = NO;
    [self addSubview:_titleLabel];

    _checkView = [UIImageView new];
    _checkView.translatesAutoresizingMaskIntoConstraints = NO;
    _checkView.contentMode = UIViewContentModeScaleAspectFit;
    _checkView.userInteractionEnabled = NO;
    _checkView.hidden = YES;
    [self addSubview:_checkView];

    _separator = [UIView new];
    _separator.translatesAutoresizingMaskIntoConstraints = NO;
    _separator.hidden = !showSeparator;
    [self addSubview:_separator];

    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintEqualToConstant:52],
        [_iconBadge.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:BNLayoutPanelInset],
        [_iconBadge.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:_iconBadge.trailingAnchor constant:BNSpace12],
        [_titleLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_checkView.leadingAnchor constant:-BNSpace12],
        [_checkView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-BNLayoutPanelInset],
        [_checkView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_checkView.widthAnchor constraintEqualToConstant:BNIconSizeMedium],
        [_checkView.heightAnchor constraintEqualToConstant:BNIconSizeMedium],
        [_separator.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_separator.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_separator.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_separator.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],
    ]];
    [self applyTheme];
    return self;
}

- (void)setRowSelected:(BOOL)rowSelected {
    _rowSelected = rowSelected;
    [self applyTheme];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.64 : 1.0;
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.iconBadge.highlightedStyle = self.rowSelected;
    [self.iconBadge applyTheme];
    self.titleLabel.font = [theme font:BNTextRoleBody];
    self.titleLabel.textColor = self.rowSelected ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextPrimary];
    self.checkView.hidden = !self.rowSelected;
    self.checkView.image = [theme iconNamed:@"check" size:BNIconSizeMedium filled:NO];
    self.checkView.tintColor = [theme color:BNColorRoleAccent];
    self.separator.backgroundColor = [theme color:BNColorRoleSeparator];
}

@end

#pragma mark - Value / Action Row

@interface BNThemeScheduleDetailRow : UIControl
@property (nonatomic, strong) BNIconBadgeView *iconBadge;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *valueLabel;
@property (nonatomic, strong) UIImageView *chevronView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIView *separator;
@property (nonatomic, assign) BOOL interactiveRow;
@property (nonatomic, assign) BOOL accentTitle;
@property (nonatomic, assign) BOOL activePickerHighlight;
@property (nonatomic, assign) BOOL monospacedValue;
@property (nonatomic, strong) NSLayoutConstraint *valueToChevron;
@property (nonatomic, strong) NSLayoutConstraint *valueToEdge;
- (instancetype)initWithTitle:(NSString *)title icon:(NSString *)icon interactive:(BOOL)interactive showChevron:(BOOL)showChevron showSeparator:(BOOL)showSeparator;
- (void)setLoading:(BOOL)loading;
- (void)applyTheme;
@end

@implementation BNThemeScheduleDetailRow

- (instancetype)initWithTitle:(NSString *)title icon:(NSString *)icon interactive:(BOOL)interactive showChevron:(BOOL)showChevron showSeparator:(BOOL)showSeparator {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _interactiveRow = interactive;
    self.userInteractionEnabled = interactive;

    _iconBadge = [[BNIconBadgeView alloc] initWithIcon:icon iconSize:18 badgeSide:32];
    [self addSubview:_iconBadge];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.text = title;
    _titleLabel.numberOfLines = 1;
    _titleLabel.userInteractionEnabled = NO;
    [self addSubview:_titleLabel];

    _valueLabel = [UILabel new];
    _valueLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _valueLabel.textAlignment = NSTextAlignmentRight;
    _valueLabel.numberOfLines = 1;
    _valueLabel.adjustsFontSizeToFitWidth = YES;
    _valueLabel.minimumScaleFactor = 0.82;
    _valueLabel.userInteractionEnabled = NO;
    [self addSubview:_valueLabel];

    _chevronView = [UIImageView new];
    _chevronView.translatesAutoresizingMaskIntoConstraints = NO;
    _chevronView.contentMode = UIViewContentModeScaleAspectFit;
    _chevronView.hidden = !showChevron;
    [self addSubview:_chevronView];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    _spinner.translatesAutoresizingMaskIntoConstraints = NO;
    _spinner.hidesWhenStopped = YES;
    [self addSubview:_spinner];

    _separator = [UIView new];
    _separator.translatesAutoresizingMaskIntoConstraints = NO;
    _separator.hidden = !showSeparator;
    [self addSubview:_separator];

    [_titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    [_valueLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    _valueToChevron = [_valueLabel.trailingAnchor constraintEqualToAnchor:_chevronView.leadingAnchor constant:-BNSpace8];
    _valueToEdge = [_valueLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-BNLayoutPanelInset];
    if (showChevron) _valueToChevron.active = YES;
    else _valueToEdge.active = YES;

    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintEqualToConstant:52],
        [_iconBadge.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:BNLayoutPanelInset],
        [_iconBadge.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:_iconBadge.trailingAnchor constant:BNSpace12],
        [_titleLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_valueLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_titleLabel.trailingAnchor constant:BNSpace12],
        [_valueLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_chevronView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-BNLayoutPanelInset],
        [_chevronView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_chevronView.widthAnchor constraintEqualToConstant:BNIconSizeSmall],
        [_chevronView.heightAnchor constraintEqualToConstant:BNIconSizeSmall],
        [_spinner.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-BNLayoutPanelInset],
        [_spinner.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_separator.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_separator.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_separator.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_separator.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],
    ]];
    [self applyTheme];
    return self;
}

- (void)setLoading:(BOOL)loading {
    if (loading) {
        self.chevronView.hidden = YES;
        [self.spinner startAnimating];
    } else {
        [self.spinner stopAnimating];
        self.chevronView.hidden = !self.valueToChevron.active;
    }
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    if (self.interactiveRow) {
        self.alpha = highlighted ? 0.64 : 1.0;
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    [self.iconBadge applyTheme];
    self.titleLabel.font = [theme font:BNTextRoleBody];
    self.titleLabel.textColor = self.accentTitle ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextPrimary];
    self.valueLabel.font = self.monospacedValue ? [theme monospacedFont:BNTextRoleBody] : [theme font:BNTextRoleMeta];
    if (self.activePickerHighlight) {
        self.valueLabel.textColor = [theme color:BNColorRoleAccentText];
    } else if (self.monospacedValue) {
        self.valueLabel.textColor = [theme color:BNColorRoleTextPrimary];
    } else {
        self.valueLabel.textColor = [theme color:BNColorRoleTextSecondary];
    }
    self.chevronView.image = [theme iconNamed:@"chevron-right" size:BNIconSizeSmall filled:NO];
    self.chevronView.tintColor = [theme color:BNColorRoleTextTertiary];
    self.spinner.activityIndicatorViewStyle = theme.isDark ? UIActivityIndicatorViewStyleWhite : UIActivityIndicatorViewStyleGray;
    self.separator.backgroundColor = [theme color:BNColorRoleSeparator];
}

@end

#pragma mark - Schedule Page

@interface BNThemeScheduleViewController () <BNInteractivePopHandling>
@property (nonatomic, strong, nullable) BNBackdropView *backdropView;
@property (nonatomic, strong) BNPageHeaderView *headerView;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIView *contentView;
@property (nonatomic, strong) UIStackView *contentStack;

@property (nonatomic, strong) UILabel *modeSectionLabel;
@property (nonatomic, strong) UIView *modeCard;
@property (nonatomic, strong) NSArray<BNThemeScheduleOptionRow *> *modeRows;

@property (nonatomic, strong) UIView *customSectionContainer;
@property (nonatomic, strong) UILabel *customSectionLabel;
@property (nonatomic, strong) UIView *customCard;
@property (nonatomic, strong) UIStackView *customCardStack;
@property (nonatomic, strong) BNThemeScheduleDetailRow *darkTimeRow;
@property (nonatomic, strong) UIView *darkPickerContainer;
@property (nonatomic, strong) UIDatePicker *darkPicker;
@property (nonatomic, strong) UIView *darkPickerDivider;
@property (nonatomic, strong) BNThemeScheduleDetailRow *lightTimeRow;
@property (nonatomic, strong) UIView *lightPickerContainer;
@property (nonatomic, strong) UIDatePicker *lightPicker;
@property (nonatomic, assign) BNExpandedTimePicker expandedPicker;

@property (nonatomic, strong) UIView *sunSectionContainer;
@property (nonatomic, strong) UILabel *sunSectionLabel;
@property (nonatomic, strong) UIView *sunCard;
@property (nonatomic, strong) BNThemeScheduleDetailRow *sunriseRow;
@property (nonatomic, strong) BNThemeScheduleDetailRow *sunsetRow;
@property (nonatomic, strong) BNThemeScheduleDetailRow *locationStatusRow;
@property (nonatomic, strong) BNThemeScheduleDetailRow *refreshLocationRow;

@property (nonatomic, strong) UILabel *summaryFooterLabel;

@property (nonatomic, strong) NSLayoutConstraint *headerLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerFillConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentFillConstraint;
@end

@implementation BNThemeScheduleViewController

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (!self) return nil;
    self.title = @"自动切换深浅";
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
    self.backdropView = BNAttachBackdropToView(self.view);

    _headerView = [BNPageHeaderView new];
    _headerView.title = @"自动切换深浅";
    _headerView.detail = @"";
    __weak typeof(self) weakSelf = self;
    _headerView.backHandler = ^{
        [weakSelf.navigationController popViewControllerAnimated:YES];
    };
    [self.view addSubview:_headerView];

    _scrollView = [UIScrollView new];
    _scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _scrollView.alwaysBounceVertical = YES;
    _scrollView.backgroundColor = UIColor.clearColor;
    BNInstallHorizontalSwipeGuard(_scrollView);
    [self.view addSubview:_scrollView];

    _contentView = [UIView new];
    _contentView.translatesAutoresizingMaskIntoConstraints = NO;
    [_scrollView addSubview:_contentView];

    _contentStack = [UIStackView new];
    _contentStack.translatesAutoresizingMaskIntoConstraints = NO;
    _contentStack.axis = UILayoutConstraintAxisVertical;
    _contentStack.alignment = UIStackViewAlignmentFill;
    _contentStack.spacing = 0;
    [_contentView addSubview:_contentStack];

    _headerLeadingConstraint = [_headerView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _headerTrailingConstraint = [_headerView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _headerFillConstraint = [_headerView.widthAnchor constraintEqualToAnchor:self.view.widthAnchor constant:-(BNLayoutEdgeWide * 2.0)];
    _headerFillConstraint.priority = 999;

    _contentLeadingConstraint = [_contentView.leadingAnchor constraintGreaterThanOrEqualToAnchor:_scrollView.leadingAnchor constant:BNLayoutEdgeWide];
    _contentTrailingConstraint = [_contentView.trailingAnchor constraintLessThanOrEqualToAnchor:_scrollView.trailingAnchor constant:-BNLayoutEdgeWide];
    _contentFillConstraint = [_contentView.widthAnchor constraintEqualToAnchor:_scrollView.widthAnchor constant:-(BNLayoutEdgeWide * 2.0)];
    _contentFillConstraint.priority = 750;

    [NSLayoutConstraint activateConstraints:@[
        [_headerView.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:BNSpace16],
        [_headerView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_headerView.widthAnchor constraintLessThanOrEqualToConstant:820],
        [_headerView.heightAnchor constraintEqualToConstant:BNTouchTargetMin],
        _headerLeadingConstraint,
        _headerTrailingConstraint,
        _headerFillConstraint,

        [_scrollView.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor constant:BNSpace8],
        [_scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_contentView.topAnchor constraintEqualToAnchor:_scrollView.topAnchor],
        [_contentView.bottomAnchor constraintEqualToAnchor:_scrollView.bottomAnchor],
        [_contentView.centerXAnchor constraintEqualToAnchor:_scrollView.centerXAnchor],
        _contentLeadingConstraint,
        _contentTrailingConstraint,
        [_contentView.widthAnchor constraintLessThanOrEqualToConstant:820],
        _contentFillConstraint,

        [_contentStack.topAnchor constraintEqualToAnchor:_contentView.topAnchor constant:BNSpace4],
        [_contentStack.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor],
        [_contentStack.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor],
        [_contentStack.bottomAnchor constraintEqualToAnchor:_contentView.bottomAnchor constant:-BNSpace32],
    ]];

    [self buildModeSection];
    [self buildCustomSection];
    [self buildSunSection];
    [self buildSummaryFooter];

    [self updateMarginsForWidth:CGRectGetWidth(self.view.bounds)];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(scheduleChanged:) name:BNThemeScheduleDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(appBecameActive:) name:UIApplicationDidBecomeActiveNotification object:nil];

    [self applyTheme];
    [self syncFromSchedulerAnimated:NO];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self updateMarginsForWidth:CGRectGetWidth(self.view.bounds)];
    [self applyTheme];
    [self syncFromSchedulerAnimated:NO];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateMarginsForWidth:CGRectGetWidth(self.view.bounds)];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        [self updateMarginsForWidth:size.width];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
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
}

#pragma mark - BNInteractivePopHandling

- (BOOL)bn_shouldAllowInteractivePopAtPoint:(CGPoint)point {
    if (point.x < 44.0) return YES;
    CGPoint local = [self.view convertPoint:point fromView:nil];
    UIView *hit = [self.view hitTest:local withEvent:nil];
    UIView *cursor = hit;
    while (cursor && cursor != self.view) {
        if ([cursor isKindOfClass:[UIDatePicker class]] ||
            [cursor isKindOfClass:[UISwitch class]] ||
            [cursor isKindOfClass:[UISegmentedControl class]] ||
            [cursor isKindOfClass:[UISlider class]]) {
            return NO;
        }
        cursor = cursor.superview;
    }
    return YES;
}

- (BOOL)bn_allowsFullWidthInteractivePopAtPoint:(CGPoint)point {
    return [self bn_shouldAllowInteractivePopAtPoint:point];
}

#pragma mark - Section Builders

- (UILabel *)makeSectionLabel:(NSString *)title {
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = title;
    return label;
}

- (UIView *)wrapSectionTitle:(UILabel *)titleLabel card:(UIView *)card topSpacing:(CGFloat)topSpacing {
    UIView *box = [UIView new];
    box.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:titleLabel];
    [box addSubview:card];
    [NSLayoutConstraint activateConstraints:@[
        [titleLabel.topAnchor constraintEqualToAnchor:box.topAnchor constant:topSpacing],
        [titleLabel.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:BNSpace4],
        [titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:box.trailingAnchor],
        [card.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:BNSpace8],
        [card.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
        [card.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
        [card.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
    ]];
    return box;
}

- (void)buildModeSection {
    _modeSectionLabel = [self makeSectionLabel:@"切换方式"];
    _modeCard = [UIView new];
    _modeCard.translatesAutoresizingMaskIntoConstraints = NO;

    BNThemeScheduleOptionRow *manualRow = [[BNThemeScheduleOptionRow alloc] initWithMode:BNThemeScheduleModeManual
                                                                                   title:@"关闭（手动切换）"
                                                                                    icon:@"moon"
                                                                           showSeparator:YES];
    BNThemeScheduleOptionRow *customRow = [[BNThemeScheduleOptionRow alloc] initWithMode:BNThemeScheduleModeCustom
                                                                                   title:@"自定义时间"
                                                                                    icon:@"clock"
                                                                           showSeparator:YES];
    BNThemeScheduleOptionRow *sunRow = [[BNThemeScheduleOptionRow alloc] initWithMode:BNThemeScheduleModeSun
                                                                                title:@"日落到日出"
                                                                                 icon:@"sun"
                                                                        showSeparator:NO];
    _modeRows = @[manualRow, customRow, sunRow];

    UIView *prev = nil;
    for (BNThemeScheduleOptionRow *row in _modeRows) {
        [row addTarget:self action:@selector(modeRowTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_modeCard addSubview:row];
        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:_modeCard.leadingAnchor],
            [row.trailingAnchor constraintEqualToAnchor:_modeCard.trailingAnchor],
            prev ? [row.topAnchor constraintEqualToAnchor:prev.bottomAnchor]
                 : [row.topAnchor constraintEqualToAnchor:_modeCard.topAnchor],
        ]];
        prev = row;
    }
    [prev.bottomAnchor constraintEqualToAnchor:_modeCard.bottomAnchor].active = YES;

    UIView *sectionBox = [self wrapSectionTitle:_modeSectionLabel card:_modeCard topSpacing:0];
    [_contentStack addArrangedSubview:sectionBox];
}

- (UIDatePicker *)makeTimePickerWithAction:(SEL)action {
    UIDatePicker *picker = [UIDatePicker new];
    picker.translatesAutoresizingMaskIntoConstraints = NO;
    picker.datePickerMode = UIDatePickerModeTime;
    picker.minuteInterval = 1;
    picker.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    picker.timeZone = [NSTimeZone localTimeZone];
    picker.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    SEL styleSelector = NSSelectorFromString(@"setPreferredDatePickerStyle:");
    if ([picker respondsToSelector:styleSelector]) {
        @try {
            [picker setValue:@(1) forKey:@"preferredDatePickerStyle"];
        } @catch (NSException *exception) {
            (void)exception;
        }
    }
    [picker addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    return picker;
}

- (UIView *)wrapPicker:(UIDatePicker *)picker {
    UIView *container = [UIView new];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    container.clipsToBounds = YES;
    container.hidden = YES;
    [container addSubview:picker];
    [NSLayoutConstraint activateConstraints:@[
        [container.heightAnchor constraintEqualToConstant:184],
        [picker.topAnchor constraintEqualToAnchor:container.topAnchor constant:BNSpace2],
        [picker.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:BNSpace12],
        [picker.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-BNSpace12],
        [picker.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-BNSpace2],
    ]];
    return container;
}

- (void)buildCustomSection {
    _customSectionLabel = [self makeSectionLabel:@"定时计划"];
    _customCard = [UIView new];
    _customCard.translatesAutoresizingMaskIntoConstraints = NO;

    _customCardStack = [UIStackView new];
    _customCardStack.translatesAutoresizingMaskIntoConstraints = NO;
    _customCardStack.axis = UILayoutConstraintAxisVertical;
    _customCardStack.alignment = UIStackViewAlignmentFill;
    _customCardStack.spacing = 0;
    [_customCard addSubview:_customCardStack];

    [NSLayoutConstraint activateConstraints:@[
        [_customCardStack.topAnchor constraintEqualToAnchor:_customCard.topAnchor],
        [_customCardStack.leadingAnchor constraintEqualToAnchor:_customCard.leadingAnchor],
        [_customCardStack.trailingAnchor constraintEqualToAnchor:_customCard.trailingAnchor],
        [_customCardStack.bottomAnchor constraintEqualToAnchor:_customCard.bottomAnchor],
    ]];

    _darkTimeRow = [[BNThemeScheduleDetailRow alloc] initWithTitle:@"开启深色模式"
                                                              icon:@"moon"
                                                       interactive:YES
                                                       showChevron:NO
                                                     showSeparator:YES];
    _darkTimeRow.monospacedValue = YES;
    [_darkTimeRow addTarget:self action:@selector(darkTimeRowTapped) forControlEvents:UIControlEventTouchUpInside];

    _darkPicker = [self makeTimePickerWithAction:@selector(darkPickerChanged:)];
    _darkPickerContainer = [self wrapPicker:_darkPicker];
    _darkPickerDivider = [UIView new];
    _darkPickerDivider.translatesAutoresizingMaskIntoConstraints = NO;
    _darkPickerDivider.hidden = YES;
    [_darkPickerDivider.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale].active = YES;

    _lightTimeRow = [[BNThemeScheduleDetailRow alloc] initWithTitle:@"恢复浅色模式"
                                                               icon:@"sun"
                                                        interactive:YES
                                                        showChevron:NO
                                                      showSeparator:NO];
    _lightTimeRow.monospacedValue = YES;
    [_lightTimeRow addTarget:self action:@selector(lightTimeRowTapped) forControlEvents:UIControlEventTouchUpInside];

    _lightPicker = [self makeTimePickerWithAction:@selector(lightPickerChanged:)];
    _lightPickerContainer = [self wrapPicker:_lightPicker];

    [_customCardStack addArrangedSubview:_darkTimeRow];
    [_customCardStack addArrangedSubview:_darkPickerContainer];
    [_customCardStack addArrangedSubview:_darkPickerDivider];
    [_customCardStack addArrangedSubview:_lightTimeRow];
    [_customCardStack addArrangedSubview:_lightPickerContainer];

    _customSectionContainer = [self wrapSectionTitle:_customSectionLabel card:_customCard topSpacing:BNSpace24];
    _customSectionContainer.hidden = YES;
    [_contentStack addArrangedSubview:_customSectionContainer];
}

- (void)buildSunSection {
    _sunSectionLabel = [self makeSectionLabel:@"日落与日出"];
    _sunCard = [UIView new];
    _sunCard.translatesAutoresizingMaskIntoConstraints = NO;

    _sunriseRow = [[BNThemeScheduleDetailRow alloc] initWithTitle:@"今日日出"
                                                             icon:@"sun"
                                                      interactive:NO
                                                      showChevron:NO
                                                    showSeparator:YES];
    _sunriseRow.monospacedValue = YES;

    _sunsetRow = [[BNThemeScheduleDetailRow alloc] initWithTitle:@"今日日落"
                                                            icon:@"moon"
                                                     interactive:NO
                                                     showChevron:NO
                                                   showSeparator:YES];
    _sunsetRow.monospacedValue = YES;

    _locationStatusRow = [[BNThemeScheduleDetailRow alloc] initWithTitle:@"位置来源"
                                                                    icon:@"alert-circle"
                                                             interactive:NO
                                                             showChevron:NO
                                                           showSeparator:YES];

    _refreshLocationRow = [[BNThemeScheduleDetailRow alloc] initWithTitle:@"更新当前位置"
                                                                     icon:@"refresh"
                                                              interactive:YES
                                                              showChevron:YES
                                                            showSeparator:NO];
    _refreshLocationRow.accentTitle = YES;
    [_refreshLocationRow addTarget:self action:@selector(refreshLocationTapped) forControlEvents:UIControlEventTouchUpInside];

    NSArray<UIView *> *rows = @[_sunriseRow, _sunsetRow, _locationStatusRow, _refreshLocationRow];
    UIView *prev = nil;
    for (UIView *row in rows) {
        [_sunCard addSubview:row];
        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:_sunCard.leadingAnchor],
            [row.trailingAnchor constraintEqualToAnchor:_sunCard.trailingAnchor],
            prev ? [row.topAnchor constraintEqualToAnchor:prev.bottomAnchor]
                 : [row.topAnchor constraintEqualToAnchor:_sunCard.topAnchor],
        ]];
        prev = row;
    }
    [prev.bottomAnchor constraintEqualToAnchor:_sunCard.bottomAnchor].active = YES;

    _sunSectionContainer = [self wrapSectionTitle:_sunSectionLabel card:_sunCard topSpacing:BNSpace24];
    _sunSectionContainer.hidden = YES;
    [_contentStack addArrangedSubview:_sunSectionContainer];
}

- (void)buildSummaryFooter {
    UIView *footerBox = [UIView new];
    footerBox.translatesAutoresizingMaskIntoConstraints = NO;

    _summaryFooterLabel = [UILabel new];
    _summaryFooterLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _summaryFooterLabel.numberOfLines = 0;
    [footerBox addSubview:_summaryFooterLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_summaryFooterLabel.topAnchor constraintEqualToAnchor:footerBox.topAnchor constant:BNSpace12],
        [_summaryFooterLabel.leadingAnchor constraintEqualToAnchor:footerBox.leadingAnchor constant:BNSpace4],
        [_summaryFooterLabel.trailingAnchor constraintEqualToAnchor:footerBox.trailingAnchor constant:-BNSpace4],
        [_summaryFooterLabel.bottomAnchor constraintEqualToAnchor:footerBox.bottomAnchor],
    ]];
    [_contentStack addArrangedSubview:footerBox];
}

#pragma mark - Actions

- (void)modeRowTapped:(BNThemeScheduleOptionRow *)row {
    if (row.scheduleMode != BNThemeScheduleModeCustom) {
        self.expandedPicker = BNExpandedTimePickerNone;
    }
    [BNThemeScheduler sharedScheduler].mode = row.scheduleMode;
    [self syncFromSchedulerAnimated:YES];
}

- (void)darkTimeRowTapped {
    self.expandedPicker = (self.expandedPicker == BNExpandedTimePickerDark)
        ? BNExpandedTimePickerNone
        : BNExpandedTimePickerDark;
    [self syncPickerVisibilityAnimated:YES];
}

- (void)lightTimeRowTapped {
    self.expandedPicker = (self.expandedPicker == BNExpandedTimePickerLight)
        ? BNExpandedTimePickerNone
        : BNExpandedTimePickerLight;
    [self syncPickerVisibilityAnimated:YES];
}

- (NSInteger)minutesFromPicker:(UIDatePicker *)picker {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone localTimeZone];
    NSDateComponents *comps = [calendar components:(NSCalendarUnitHour | NSCalendarUnitMinute) fromDate:picker.date];
    return comps.hour * 60 + comps.minute;
}

- (NSDate *)dateForMinutesOfDay:(NSInteger)minutes {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone localTimeZone];
    NSInteger clamped = ((minutes % 1440) + 1440) % 1440;
    NSDate *today = [calendar startOfDayForDate:[NSDate date]];
    return [calendar dateBySettingHour:(clamped / 60) minute:(clamped % 60) second:0 ofDate:today options:0] ?: [NSDate date];
}

- (void)darkPickerChanged:(UIDatePicker *)picker {
    [BNThemeScheduler sharedScheduler].darkStartMinutes = [self minutesFromPicker:picker];
    [self updateTimeLabelsOnly];
}

- (void)lightPickerChanged:(UIDatePicker *)picker {
    [BNThemeScheduler sharedScheduler].lightStartMinutes = [self minutesFromPicker:picker];
    [self updateTimeLabelsOnly];
}

- (void)refreshLocationTapped {
    CLAuthorizationStatus status = [CLLocationManager authorizationStatus];
    BOOL enabled = [CLLocationManager locationServicesEnabled];
    if (!enabled || status == kCLAuthorizationStatusDenied || status == kCLAuthorizationStatusRestricted) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"未获得定位权限"
                                                                       message:@"请在系统「设置 → 隐私 → 定位服务」中允许本应用在使用期间访问位置，以便按当地日出与日落时间自动切换外观。未授权时将按当前时区估算。"
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"前往设置"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            (void)action;
            NSURL *url = [NSURL URLWithString:UIApplicationOpenSettingsURLString];
            if (url) {
                [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
            }
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    [[BNThemeScheduler sharedScheduler] requestLocationRefresh];
    [self syncFromSchedulerAnimated:NO];
}

#pragma mark - Sync & Theme

- (void)themeChanged:(NSNotification *)note {
    (void)note;
    [self applyTheme];
}

- (void)scheduleChanged:(NSNotification *)note {
    (void)note;
    [self syncFromSchedulerAnimated:NO];
}

- (void)appBecameActive:(NSNotification *)note {
    (void)note;
    [self syncFromSchedulerAnimated:NO];
}

- (NSString *)formattedMinutes:(NSInteger)minutes {
    NSInteger m = ((minutes % 1440) + 1440) % 1440;
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)(m / 60), (long)(m % 60)];
}

- (void)updateTimeLabelsOnly {
    BNThemeScheduler *scheduler = [BNThemeScheduler sharedScheduler];
    self.darkTimeRow.valueLabel.text = [self formattedMinutes:scheduler.darkStartMinutes];
    self.lightTimeRow.valueLabel.text = [self formattedMinutes:scheduler.lightStartMinutes];
    self.summaryFooterLabel.text = [scheduler nextTransitionSummary];
}

- (void)syncPickerVisibilityAnimated:(BOOL)animated {
    BOOL showDark = (self.expandedPicker == BNExpandedTimePickerDark);
    BOOL showLight = (self.expandedPicker == BNExpandedTimePickerLight);

    self.darkTimeRow.activePickerHighlight = showDark;
    self.lightTimeRow.activePickerHighlight = showLight;
    [self.darkTimeRow applyTheme];
    [self.lightTimeRow applyTheme];

    void (^applyChanges)(void) = ^{
        if (self.darkPickerContainer.hidden == showDark) {
            self.darkPickerContainer.hidden = !showDark;
        }
        if (self.darkPickerDivider.hidden == showDark) {
            self.darkPickerDivider.hidden = !showDark;
        }
        if (self.lightPickerContainer.hidden == showLight) {
            self.lightPickerContainer.hidden = !showLight;
        }
        [self.view layoutIfNeeded];
    };

    if (animated && ![BNTheme sharedTheme].reduceMotion) {
        [UIView animateWithDuration:BNMotionPanel
                              delay:0
                            options:UIViewAnimationOptionCurveEaseInOut
                         animations:applyChanges
                         completion:nil];
    } else {
        applyChanges();
    }
}

- (void)syncFromSchedulerAnimated:(BOOL)animated {
    BNThemeScheduler *scheduler = [BNThemeScheduler sharedScheduler];
    BNThemeScheduleMode mode = scheduler.mode;

    for (BNThemeScheduleOptionRow *row in self.modeRows) {
        row.rowSelected = (row.scheduleMode == mode);
    }

    if (mode != BNThemeScheduleModeCustom) {
        self.expandedPicker = BNExpandedTimePickerNone;
    }

    self.darkTimeRow.valueLabel.text = [self formattedMinutes:scheduler.darkStartMinutes];
    self.lightTimeRow.valueLabel.text = [self formattedMinutes:scheduler.lightStartMinutes];
    [self.darkPicker setDate:[self dateForMinutesOfDay:scheduler.darkStartMinutes] animated:NO];
    [self.lightPicker setDate:[self dateForMinutesOfDay:scheduler.lightStartMinutes] animated:NO];

    NSString *locSummary = [scheduler locationStatusSummary];
    self.locationStatusRow.valueLabel.text = locSummary;
    [self.refreshLocationRow setLoading:[locSummary isEqualToString:@"正在获取位置…"]];

    NSInteger sunrise = scheduler.todaySunriseMinutes;
    NSInteger sunset = scheduler.todaySunsetMinutes;
    if (sunrise == 0 && sunset == 1439) {
        self.sunriseRow.valueLabel.text = @"极昼";
        self.sunsetRow.valueLabel.text = @"极昼";
    } else if (sunrise == 0 && sunset == 0) {
        self.sunriseRow.valueLabel.text = @"极夜";
        self.sunsetRow.valueLabel.text = @"极夜";
    } else {
        self.sunriseRow.valueLabel.text = [self formattedMinutes:sunrise];
        self.sunsetRow.valueLabel.text = [self formattedMinutes:sunset];
    }

    self.summaryFooterLabel.text = [scheduler nextTransitionSummary];

    BOOL showCustom = (mode == BNThemeScheduleModeCustom);
    BOOL showSun = (mode == BNThemeScheduleModeSun);

    void (^applySections)(void) = ^{
        if (self.customSectionContainer.hidden == showCustom) {
            self.customSectionContainer.hidden = !showCustom;
        }
        if (self.sunSectionContainer.hidden == showSun) {
            self.sunSectionContainer.hidden = !showSun;
        }
        BOOL showDark = showCustom && (self.expandedPicker == BNExpandedTimePickerDark);
        BOOL showLight = showCustom && (self.expandedPicker == BNExpandedTimePickerLight);
        if (self.darkPickerContainer.hidden == showDark) {
            self.darkPickerContainer.hidden = !showDark;
        }
        if (self.darkPickerDivider.hidden == showDark) {
            self.darkPickerDivider.hidden = !showDark;
        }
        if (self.lightPickerContainer.hidden == showLight) {
            self.lightPickerContainer.hidden = !showLight;
        }
        self.darkTimeRow.activePickerHighlight = showDark;
        self.lightTimeRow.activePickerHighlight = showLight;
        [self.darkTimeRow applyTheme];
        [self.lightTimeRow applyTheme];
        [self.view layoutIfNeeded];
    };

    if (animated && ![BNTheme sharedTheme].reduceMotion) {
        [UIView animateWithDuration:BNMotionPanel
                              delay:0
                            options:UIViewAnimationOptionCurveEaseInOut
                         animations:applySections
                         completion:nil];
    } else {
        applySections();
    }
}

- (void)applyDatePickerTheme:(UIDatePicker *)picker {
    BNTheme *theme = [BNTheme sharedTheme];
    picker.backgroundColor = [theme color:BNColorRoleSurface];
    picker.tintColor = [theme color:BNColorRoleAccent];
    @try {
        [picker setValue:[theme color:BNColorRoleTextPrimary] forKey:@"textColor"];
        [picker setValue:@NO forKey:@"highlightsToday"];
    } @catch (NSException *exception) {
        (void)exception;
    }
    // Force iOS 10 wheel labels to pick up updated textColor immediately on theme flip.
    NSDate *current = picker.date;
    [picker setDate:current animated:NO];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.view.backgroundColor = [theme color:BNColorRoleBackground];
    [self.backdropView refreshAppearance];
    [self.headerView applyTheme];

    for (UILabel *sectionLabel in @[self.modeSectionLabel, self.customSectionLabel, self.sunSectionLabel]) {
        sectionLabel.font = [theme font:BNTextRoleMeta];
        sectionLabel.textColor = [theme color:BNColorRoleTextSecondary];
    }

    BNStyleSurfaceCard(self.modeCard, BNRadiusSurface);
    BNStyleSurfaceCard(self.customCard, BNRadiusSurface);
    BNStyleSurfaceCard(self.sunCard, BNRadiusSurface);

    for (BNThemeScheduleOptionRow *row in self.modeRows) {
        [row applyTheme];
    }
    for (BNThemeScheduleDetailRow *row in @[self.darkTimeRow, self.lightTimeRow, self.sunriseRow, self.sunsetRow, self.locationStatusRow, self.refreshLocationRow]) {
        [row applyTheme];
    }

    self.darkPickerDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    self.darkPickerContainer.backgroundColor = [theme color:BNColorRoleSurface];
    self.lightPickerContainer.backgroundColor = [theme color:BNColorRoleSurface];
    [self applyDatePickerTheme:self.darkPicker];
    [self applyDatePickerTheme:self.lightPicker];

    self.summaryFooterLabel.font = [theme font:BNTextRoleMicro];
    self.summaryFooterLabel.textColor = [theme color:BNColorRoleTextTertiary];
}

@end
