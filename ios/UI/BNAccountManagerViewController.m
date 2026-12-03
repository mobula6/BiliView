#import "BNAccountManagerViewController.h"
#import "BNTheme.h"
#import "BNBackgroundManager.h"
#import "BNComponents.h"
#import "BNAccountSession.h"
#import "BNImageLoader.h"
#import "BNLoginViewController.h"
#import "BNNavigationController.h"
#import "BNTrace.h"

@interface BNAccountAvatarImageView : UIImageView
@end

@implementation BNAccountAvatarImageView
- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = CGRectGetHeight(self.bounds) / 2.0;
}
@end

@interface BNAccountManagerActionButton : UIButton
@end

@implementation BNAccountManagerActionButton
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.68 : 1.0;
}
@end

@interface BNAccountManagerDefaultRow : UIControl
@property (nonatomic, assign) NSInteger slotIndex;
@property (nonatomic, strong) BNIconBadgeView *iconBadge;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UIImageView *checkView;
@property (nonatomic, strong) UIView *separator;
@property (nonatomic, assign) BOOL rowSelected;
- (instancetype)initWithSlot:(NSInteger)slot
                       title:(NSString *)title
                    subtitle:(NSString *)subtitle
                    selected:(BOOL)selected
               showSeparator:(BOOL)showSeparator;
@end

@implementation BNAccountManagerDefaultRow

- (instancetype)initWithSlot:(NSInteger)slot
                       title:(NSString *)title
                    subtitle:(NSString *)subtitle
                    selected:(BOOL)selected
               showSeparator:(BOOL)showSeparator {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _slotIndex = slot;
    _rowSelected = selected;

    _iconBadge = [[BNIconBadgeView alloc] initWithIcon:@"user" iconSize:BNIconSizeMedium badgeSide:32];
    [self addSubview:_iconBadge];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.text = title;
    _titleLabel.numberOfLines = 1;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _titleLabel.userInteractionEnabled = NO;
    [self addSubview:_titleLabel];

    _subtitleLabel = [UILabel new];
    _subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _subtitleLabel.text = subtitle;
    _subtitleLabel.numberOfLines = 1;
    _subtitleLabel.userInteractionEnabled = NO;
    [self addSubview:_subtitleLabel];

    _checkView = [UIImageView new];
    _checkView.translatesAutoresizingMaskIntoConstraints = NO;
    _checkView.contentMode = UIViewContentModeScaleAspectFit;
    _checkView.userInteractionEnabled = NO;
    [self addSubview:_checkView];

    _separator = [UIView new];
    _separator.translatesAutoresizingMaskIntoConstraints = NO;
    _separator.hidden = !showSeparator;
    [self addSubview:_separator];

    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintEqualToConstant:56],
        [_iconBadge.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:BNLayoutPanelInset],
        [_iconBadge.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:_iconBadge.trailingAnchor constant:BNSpace12],
        [_titleLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:BNSpace8],
        [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_checkView.leadingAnchor constant:-BNSpace12],
        [_subtitleLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_subtitleLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:BNSpace2],
        [_subtitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_checkView.leadingAnchor constant:-BNSpace12],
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

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.68 : 1.0;
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.iconBadge.highlightedStyle = self.rowSelected;
    [self.iconBadge applyTheme];
    self.titleLabel.font = [theme font:BNTextRoleBody];
    self.titleLabel.textColor = self.rowSelected ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextPrimary];
    self.subtitleLabel.font = [theme font:BNTextRoleMeta];
    self.subtitleLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.checkView.hidden = !self.rowSelected;
    self.checkView.image = [theme iconNamed:@"check" size:BNIconSizeMedium filled:NO];
    self.checkView.tintColor = [theme color:BNColorRoleAccent];
    self.separator.backgroundColor = [theme color:BNColorRoleSeparator];
}

@end

@interface BNAccountManagerViewController () <BNInteractivePopHandling>
@property (nonatomic, strong, nullable) BNBackdropView *backdropView;
@property (nonatomic, strong) BNPageHeaderView *headerView;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIView *contentView;
@property (nonatomic, strong) UIStackView *contentStack;
@property (nonatomic, strong) NSLayoutConstraint *headerLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerFillConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentFillConstraint;
@end

@implementation BNAccountManagerViewController

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (BOOL)bn_shouldAllowInteractivePopAtPoint:(CGPoint)point {
    (void)point;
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
    _headerView.title = @"双账号管理";
    _headerView.detail = @"";
    __weak typeof(self) weakSelf = self;
    _headerView.backHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (self.navigationController && self.navigationController.viewControllers.count > 1) {
            [self.navigationController popViewControllerAnimated:YES];
        } else if (self.presentingViewController) {
            [self dismissViewControllerAnimated:YES completion:nil];
        }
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
    _contentStack.spacing = BNSpace16;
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
        [_headerView.widthAnchor constraintLessThanOrEqualToConstant:720],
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
        [_contentView.widthAnchor constraintLessThanOrEqualToConstant:720],
        _contentFillConstraint,

        [_contentStack.topAnchor constraintEqualToAnchor:_contentView.topAnchor constant:BNSpace4],
        [_contentStack.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor],
        [_contentStack.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor],
        [_contentStack.bottomAnchor constraintEqualToAnchor:_contentView.bottomAnchor constant:-BNSpace32],
    ]];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(themeChanged:) name:BNBackgroundDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(accountsChanged:) name:BNAccountDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(accountsChanged:) name:BNAccountSlotsDidChangeNotification object:nil];

    [self updateMarginsForWidth:CGRectGetWidth(self.view.bounds)];
    [self rebuildContent];
    [self applyTheme];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self updateMarginsForWidth:CGRectGetWidth(self.view.bounds)];
    [self rebuildContent];
    [self applyTheme];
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
    } completion:nil];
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

- (void)themeChanged:(NSNotification *)note {
    (void)note;
    [self applyTheme];
    [self rebuildContent];
}

- (void)accountsChanged:(NSNotification *)note {
    (void)note;
    [self rebuildContent];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.view.backgroundColor = [theme color:BNColorRoleBackground];
    self.scrollView.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    [self.backdropView refreshAppearance];
    [self.headerView applyTheme];
    [self setNeedsStatusBarAppearanceUpdate];
}

- (UILabel *)sectionTitleLabel:(NSString *)text {
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text;
    label.font = [[BNTheme sharedTheme] font:BNTextRoleCommentMeta];
    label.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextSecondary];
    return label;
}

- (UILabel *)pillLabelWithText:(NSString *)text bgColor:(UIColor *)bgColor textColor:(UIColor *)textColor borderColor:(nullable UIColor *)borderColor {
    BNTheme *theme = [BNTheme sharedTheme];
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text;
    label.textAlignment = NSTextAlignmentCenter;
    label.font = [theme font:BNTextRoleBadge];
    label.textColor = textColor;
    label.backgroundColor = bgColor;
    label.clipsToBounds = YES;
    label.layer.cornerRadius = [theme radius:BNRadiusBadge];
    if (borderColor) {
        label.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
        label.layer.borderColor = borderColor.CGColor;
    }
    CGSize size = [text sizeWithAttributes:@{NSFontAttributeName: label.font}];
    [label.widthAnchor constraintEqualToConstant:ceil(size.width) + 12.0].active = YES;
    [label.heightAnchor constraintEqualToConstant:20.0].active = YES;
    return label;
}

- (void)rebuildContent {
    for (UIView *sub in [self.contentStack.arrangedSubviews copy]) {
        [self.contentStack removeArrangedSubview:sub];
        [sub removeFromSuperview];
    }

    BNTheme *theme = [BNTheme sharedTheme];
    BNAccountSession *session = [BNAccountSession sharedSession];
    self.headerView.detail = session.hasDualAccounts
        ? @"已启用双账号（浏览与评论身份分离）"
        : (session.loggedInCount == 1 ? @"已登录 1 个账号" : @"未登录");

    // Intro hint
    UILabel *intro = [UILabel new];
    intro.translatesAutoresizingMaskIntoConstraints = NO;
    intro.text = @"主账号负责浏览推荐、播放视频、赞币藏和点赞评论；在评论区输入框旁点击头像可逐条切换发言身份。";
    intro.font = [theme font:BNTextRoleMeta];
    intro.textColor = [theme color:BNColorRoleTextSecondary];
    intro.numberOfLines = 0;
    [self.contentStack addArrangedSubview:intro];

    // Section 1: Account slots (ordered Main first if logged in, or 0/1 naturally)
    [self.contentStack addArrangedSubview:[self sectionTitleLabel:@"账号槽位"]];
    [self.contentStack addArrangedSubview:[self buildSlotCardForSlot:0]];
    [self.contentStack addArrangedSubview:[self buildSlotCardForSlot:1]];

    // Section 2: Default Comment Account
    [self.contentStack addArrangedSubview:[self sectionTitleLabel:@"默认评论账号"]];
    [self.contentStack addArrangedSubview:[self buildDefaultCommentGroup]];

    UILabel *defaultHint = [UILabel new];
    defaultHint.translatesAutoresizingMaskIntoConstraints = NO;
    defaultHint.text = @"默认评论账号绑定到具体账号槽位，切换主账号时不会被动改写；临时切换仅对当前评论生效，发送成功后恢复默认。\n两个账号的 Cookie 与 CSRF 凭据完全隔离；触发风控或登录过期时绝不自动换号重试。";
    defaultHint.font = [theme font:BNTextRoleMicro];
    defaultHint.textColor = [theme color:BNColorRoleTextTertiary];
    defaultHint.numberOfLines = 0;
    [self.contentStack addArrangedSubview:defaultHint];
}

- (UIView *)buildSlotCardForSlot:(NSInteger)slot {
    BNTheme *theme = [BNTheme sharedTheme];
    BNAccountSession *session = [BNAccountSession sharedSession];
    BNAccountSlotInfo *info = [session slotInfoAtIndex:slot];
    CGFloat onePx = 1.0 / [UIScreen mainScreen].scale;

    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    BNStyleSurfaceCard(card, BNRadiusPanel);

    if (!info.loggedIn && !info.expired) {
        BNAccountManagerActionButton *tapRow = [BNAccountManagerActionButton buttonWithType:UIButtonTypeCustom];
        tapRow.translatesAutoresizingMaskIntoConstraints = NO;
        tapRow.tag = slot;
        [tapRow addTarget:self action:@selector(loginSlotTapped:) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:tapRow];

        BNIconBadgeView *plusBadge = [[BNIconBadgeView alloc] initWithIcon:@"plus" iconSize:BNIconSizeRegular badgeSide:40];
        plusBadge.highlightedStyle = (session.loggedInCount > 0);
        [plusBadge applyTheme];
        plusBadge.userInteractionEnabled = NO;
        [tapRow addSubview:plusBadge];

        UILabel *title = [UILabel new];
        title.translatesAutoresizingMaskIntoConstraints = NO;
        title.text = (session.loggedInCount == 0 && slot == 0)
            ? @"扫码登录主账号"
            : [NSString stringWithFormat:@"添加账号 %ld%@", (long)(slot + 1), session.loggedInCount > 0 ? @"（副账号）" : @""];
        title.font = [theme font:BNTextRoleSectionTitle];
        title.textColor = [theme color:BNColorRoleTextPrimary];
        title.userInteractionEnabled = NO;
        [tapRow addSubview:title];

        UILabel *sub = [UILabel new];
        sub.translatesAutoresizingMaskIntoConstraints = NO;
        sub.text = @"点击扫码绑定独立账号，评论时可随时选号";
        sub.font = [theme font:BNTextRoleMeta];
        sub.textColor = [theme color:BNColorRoleTextSecondary];
        sub.numberOfLines = 1;
        sub.userInteractionEnabled = NO;
        [tapRow addSubview:sub];

        UIImageView *chevron = [UIImageView new];
        chevron.translatesAutoresizingMaskIntoConstraints = NO;
        chevron.image = [theme iconNamed:@"chevron-right" size:BNIconSizeMedium filled:NO];
        chevron.tintColor = [theme color:BNColorRoleTextTertiary];
        chevron.userInteractionEnabled = NO;
        [tapRow addSubview:chevron];

        [NSLayoutConstraint activateConstraints:@[
            [tapRow.topAnchor constraintEqualToAnchor:card.topAnchor],
            [tapRow.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
            [tapRow.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
            [tapRow.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
            [tapRow.heightAnchor constraintGreaterThanOrEqualToConstant:72],

            [plusBadge.leadingAnchor constraintEqualToAnchor:tapRow.leadingAnchor constant:BNLayoutPanelInset],
            [plusBadge.centerYAnchor constraintEqualToAnchor:tapRow.centerYAnchor],
            [title.leadingAnchor constraintEqualToAnchor:plusBadge.trailingAnchor constant:BNSpace12],
            [title.topAnchor constraintEqualToAnchor:tapRow.topAnchor constant:BNSpace16],
            [title.trailingAnchor constraintLessThanOrEqualToAnchor:chevron.leadingAnchor constant:-BNSpace8],
            [sub.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
            [sub.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:BNSpace4],
            [sub.trailingAnchor constraintLessThanOrEqualToAnchor:chevron.leadingAnchor constant:-BNSpace8],
            [sub.bottomAnchor constraintEqualToAnchor:tapRow.bottomAnchor constant:-BNSpace16],
            [chevron.trailingAnchor constraintEqualToAnchor:tapRow.trailingAnchor constant:-BNLayoutPanelInset],
            [chevron.centerYAnchor constraintEqualToAnchor:tapRow.centerYAnchor],
            [chevron.widthAnchor constraintEqualToConstant:BNIconSizeMedium],
            [chevron.heightAnchor constraintEqualToConstant:BNIconSizeMedium],
        ]];
        return card;
    }

    // Occupied slot (loggedIn or expired)
    BNAccountAvatarImageView *avatar = [BNAccountAvatarImageView new];
    avatar.translatesAutoresizingMaskIntoConstraints = NO;
    avatar.contentMode = UIViewContentModeScaleAspectFill;
    avatar.clipsToBounds = YES;
    avatar.backgroundColor = [theme color:BNColorRoleControlFill];
    avatar.alpha = info.expired ? 0.55 : 1.0;
    BNStyleAvatarRing(avatar);
    [card addSubview:avatar];

    NSString *displayName = info.uname.length ? info.uname : [NSString stringWithFormat:@"账号 %ld", (long)(slot + 1)];
    UILabel *initialLabel = [UILabel new];
    initialLabel.translatesAutoresizingMaskIntoConstraints = NO;
    initialLabel.textAlignment = NSTextAlignmentCenter;
    initialLabel.font = [theme font:BNTextRoleSectionTitle];
    initialLabel.textColor = [theme color:BNColorRoleTextSecondary];
    initialLabel.text = displayName.length ? [displayName substringToIndex:1] : @"账";
    [avatar addSubview:initialLabel];

    if (info.face.length) {
        [[BNImageLoader sharedLoader] loadAvatarAtURL:info.face targetWidth:96 completion:^(UIImage *image) {
            if (!image) return;
            avatar.image = image;
            initialLabel.hidden = YES;
        }];
    }

    UILabel *nameLabel = [UILabel new];
    nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    nameLabel.text = displayName;
    nameLabel.font = [theme font:BNTextRoleSectionTitle];
    nameLabel.textColor = info.expired ? [theme color:BNColorRoleTextSecondary] : [theme color:BNColorRoleTextPrimary];
    nameLabel.numberOfLines = 1;
    nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [nameLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [card addSubview:nameLabel];

    UIStackView *badgeStack = [UIStackView new];
    badgeStack.translatesAutoresizingMaskIntoConstraints = NO;
    badgeStack.axis = UILayoutConstraintAxisHorizontal;
    badgeStack.alignment = UIStackViewAlignmentCenter;
    badgeStack.spacing = BNSpace4;
    [card addSubview:badgeStack];

    if (info.expired) {
        [badgeStack addArrangedSubview:[self pillLabelWithText:@"已过期"
                                                        bgColor:[[theme color:BNColorRoleDanger] colorWithAlphaComponent:0.14]
                                                      textColor:[theme color:BNColorRoleDanger]
                                                    borderColor:nil]];
    } else if (info.isMain) {
        [badgeStack addArrangedSubview:[self pillLabelWithText:@"主账号"
                                                        bgColor:[theme color:BNColorRoleAccentSoft]
                                                      textColor:[theme color:BNColorRoleAccent]
                                                    borderColor:nil]];
    } else {
        [badgeStack addArrangedSubview:[self pillLabelWithText:@"副账号"
                                                        bgColor:[theme color:BNColorRoleControlFill]
                                                      textColor:[theme color:BNColorRoleTextSecondary]
                                                    borderColor:nil]];
    }
    if (!info.expired && info.isDefaultComment) {
        [badgeStack addArrangedSubview:[self pillLabelWithText:@"默认评论"
                                                        bgColor:UIColor.clearColor
                                                      textColor:[theme color:BNColorRoleAccent]
                                                    borderColor:[theme color:BNColorRoleAccent]]];
    }

    UILabel *uidLabel = [UILabel new];
    uidLabel.translatesAutoresizingMaskIntoConstraints = NO;
    uidLabel.text = info.mid > 0
        ? [NSString stringWithFormat:@"槽位 %ld · UID %lld", (long)(slot + 1), info.mid]
        : [NSString stringWithFormat:@"槽位 %ld", (long)(slot + 1)];
    uidLabel.font = [theme font:BNTextRoleMeta];
    uidLabel.textColor = [theme color:BNColorRoleTextSecondary];
    [card addSubview:uidLabel];

    UIView *divider = [UIView new];
    divider.translatesAutoresizingMaskIntoConstraints = NO;
    divider.backgroundColor = [theme color:BNColorRoleSeparator];
    [card addSubview:divider];

    UIStackView *actionsStack = [UIStackView new];
    actionsStack.translatesAutoresizingMaskIntoConstraints = NO;
    actionsStack.axis = UILayoutConstraintAxisHorizontal;
    actionsStack.alignment = UIStackViewAlignmentFill;
    actionsStack.distribution = UIStackViewDistributionFillEqually;
    actionsStack.spacing = BNSpace8;
    [card addSubview:actionsStack];

    if (info.expired) {
        BNAccountManagerActionButton *reloginBtn = [BNAccountManagerActionButton buttonWithType:UIButtonTypeSystem];
        reloginBtn.tag = slot;
        [reloginBtn setTitle:@"重新扫码" forState:UIControlStateNormal];
        reloginBtn.titleLabel.font = [theme font:BNTextRoleButton];
        reloginBtn.backgroundColor = [theme color:BNColorRoleAccent];
        [reloginBtn setTitleColor:[theme color:BNColorRoleOnAccent] forState:UIControlStateNormal];
        reloginBtn.layer.cornerRadius = [theme radius:BNRadiusControl];
        [reloginBtn addTarget:self action:@selector(loginSlotTapped:) forControlEvents:UIControlEventTouchUpInside];
        [reloginBtn.heightAnchor constraintEqualToConstant:40].active = YES;
        [actionsStack addArrangedSubview:reloginBtn];
    } else if (!info.isMain) {
        BNAccountManagerActionButton *makeMainBtn = [BNAccountManagerActionButton buttonWithType:UIButtonTypeSystem];
        makeMainBtn.tag = slot;
        [makeMainBtn setTitle:@"设为主账号" forState:UIControlStateNormal];
        makeMainBtn.titleLabel.font = [theme font:BNTextRoleButton];
        makeMainBtn.backgroundColor = [theme color:BNColorRoleAccentSoft];
        [makeMainBtn setTitleColor:[theme color:BNColorRoleAccentText] forState:UIControlStateNormal];
        makeMainBtn.layer.cornerRadius = [theme radius:BNRadiusControl];
        [makeMainBtn addTarget:self action:@selector(makeMainTapped:) forControlEvents:UIControlEventTouchUpInside];
        [makeMainBtn.heightAnchor constraintEqualToConstant:40].active = YES;
        [actionsStack addArrangedSubview:makeMainBtn];
    }

    BNAccountManagerActionButton *logoutBtn = [BNAccountManagerActionButton buttonWithType:UIButtonTypeSystem];
    logoutBtn.tag = slot;
    [logoutBtn setTitle:(info.expired ? @"移除账号" : @"退出登录") forState:UIControlStateNormal];
    logoutBtn.titleLabel.font = [theme font:BNTextRoleButton];
    logoutBtn.backgroundColor = [theme color:BNColorRoleControlFill];
    [logoutBtn setTitleColor:[theme color:BNColorRoleDanger] forState:UIControlStateNormal];
    logoutBtn.layer.cornerRadius = [theme radius:BNRadiusControl];
    logoutBtn.layer.borderWidth = onePx;
    logoutBtn.layer.borderColor = [[theme color:BNColorRoleDanger] colorWithAlphaComponent:0.35].CGColor;
    [logoutBtn addTarget:self action:@selector(logoutSlotTapped:) forControlEvents:UIControlEventTouchUpInside];
    [logoutBtn.heightAnchor constraintEqualToConstant:40].active = YES;
    [actionsStack addArrangedSubview:logoutBtn];

    [NSLayoutConstraint activateConstraints:@[
        [avatar.topAnchor constraintEqualToAnchor:card.topAnchor constant:BNSpace16],
        [avatar.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:BNLayoutPanelInset],
        [avatar.widthAnchor constraintEqualToConstant:48],
        [avatar.heightAnchor constraintEqualToConstant:48],
        [initialLabel.centerXAnchor constraintEqualToAnchor:avatar.centerXAnchor],
        [initialLabel.centerYAnchor constraintEqualToAnchor:avatar.centerYAnchor],

        [nameLabel.leadingAnchor constraintEqualToAnchor:avatar.trailingAnchor constant:BNSpace12],
        [nameLabel.topAnchor constraintEqualToAnchor:avatar.topAnchor constant:BNSpace2],
        [badgeStack.leadingAnchor constraintEqualToAnchor:nameLabel.trailingAnchor constant:BNSpace8],
        [badgeStack.centerYAnchor constraintEqualToAnchor:nameLabel.centerYAnchor],
        [badgeStack.trailingAnchor constraintLessThanOrEqualToAnchor:card.trailingAnchor constant:-BNLayoutPanelInset],

        [uidLabel.leadingAnchor constraintEqualToAnchor:nameLabel.leadingAnchor],
        [uidLabel.topAnchor constraintEqualToAnchor:nameLabel.bottomAnchor constant:BNSpace4],
        [uidLabel.trailingAnchor constraintLessThanOrEqualToAnchor:card.trailingAnchor constant:-BNLayoutPanelInset],

        [divider.topAnchor constraintEqualToAnchor:avatar.bottomAnchor constant:BNSpace16],
        [divider.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:BNLayoutPanelInset],
        [divider.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-BNLayoutPanelInset],
        [divider.heightAnchor constraintEqualToConstant:onePx],

        [actionsStack.topAnchor constraintEqualToAnchor:divider.bottomAnchor constant:BNSpace12],
        [actionsStack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:BNLayoutPanelInset],
        [actionsStack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-BNLayoutPanelInset],
        [actionsStack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-BNSpace16],
    ]];
    return card;
}

- (UIView *)buildDefaultCommentGroup {
    BNTheme *theme = [BNTheme sharedTheme];
    BNAccountSession *session = [BNAccountSession sharedSession];
    NSArray<BNAccountSlotInfo *> *live = [session loggedInSlots];

    UIView *group = [UIView new];
    group.translatesAutoresizingMaskIntoConstraints = NO;
    BNStyleSurfaceCard(group, BNRadiusSurface);

    if (live.count == 0) {
        UILabel *empty = [UILabel new];
        empty.translatesAutoresizingMaskIntoConstraints = NO;
        empty.text = @"登录后可配置默认评论发送身份";
        empty.font = [theme font:BNTextRoleBody];
        empty.textColor = [theme color:BNColorRoleTextSecondary];
        [group addSubview:empty];
        [NSLayoutConstraint activateConstraints:@[
            [empty.topAnchor constraintEqualToAnchor:group.topAnchor constant:BNSpace16],
            [empty.leadingAnchor constraintEqualToAnchor:group.leadingAnchor constant:BNLayoutPanelInset],
            [empty.trailingAnchor constraintEqualToAnchor:group.trailingAnchor constant:-BNLayoutPanelInset],
            [empty.bottomAnchor constraintEqualToAnchor:group.bottomAnchor constant:-BNSpace16],
        ]];
        return group;
    }

    UIView *previous = nil;
    for (NSInteger i = 0; i < (NSInteger)live.count; i++) {
        BNAccountSlotInfo *info = live[i];
        NSString *name = info.uname.length ? info.uname : [NSString stringWithFormat:@"账号 %ld", (long)(info.slot + 1)];
        NSString *role = info.isMain ? @"主账号（当前浏览）" : @"副账号";
        NSString *sub = info.mid > 0 ? [NSString stringWithFormat:@"%@ · UID %lld", role, info.mid] : role;
        BNAccountManagerDefaultRow *row = [[BNAccountManagerDefaultRow alloc] initWithSlot:info.slot
                                                                                      title:name
                                                                                   subtitle:sub
                                                                                   selected:(info.slot == session.defaultCommentSlot)
                                                                              showSeparator:(i + 1 < (NSInteger)live.count)];
        [row addTarget:self action:@selector(defaultCommentRowTapped:) forControlEvents:UIControlEventTouchUpInside];
        [group addSubview:row];
        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:group.leadingAnchor],
            [row.trailingAnchor constraintEqualToAnchor:group.trailingAnchor],
            previous ? [row.topAnchor constraintEqualToAnchor:previous.bottomAnchor]
                     : [row.topAnchor constraintEqualToAnchor:group.topAnchor],
        ]];
        previous = row;
    }
    if (previous) {
        [previous.bottomAnchor constraintEqualToAnchor:group.bottomAnchor].active = YES;
    }
    return group;
}

#pragma mark - Actions

- (void)loginSlotTapped:(UIButton *)sender {
    NSInteger slot = (sender.tag == 1) ? 1 : 0;
    [BNLoginViewController presentFromViewController:self targetSlot:slot completion:^(BOOL loggedIn) {
        if (loggedIn) {
            BNShowToast(@"账号已登录", NO);
        }
    }];
}

- (void)makeMainTapped:(UIButton *)sender {
    NSInteger slot = (sender.tag == 1) ? 1 : 0;
    BNAccountSlotInfo *info = [[BNAccountSession sharedSession] slotInfoAtIndex:slot];
    if (!info.loggedIn || info.expired) return;
    if ([[BNAccountSession sharedSession] switchMainSlot:slot]) {
        NSString *name = info.uname.length ? info.uname : [NSString stringWithFormat:@"账号 %ld", (long)(slot + 1)];
        BNShowToast([NSString stringWithFormat:@"已将「%@」设为主账号", name], NO);
    }
}

- (void)defaultCommentRowTapped:(BNAccountManagerDefaultRow *)sender {
    NSInteger slot = sender.slotIndex;
    BNAccountSlotInfo *info = [[BNAccountSession sharedSession] slotInfoAtIndex:slot];
    if (!info.loggedIn || info.expired) return;
    if (slot == [BNAccountSession sharedSession].defaultCommentSlot) return;
    if ([[BNAccountSession sharedSession] selectDefaultCommentSlot:slot]) {
        NSString *name = info.uname.length ? info.uname : [NSString stringWithFormat:@"账号 %ld", (long)(slot + 1)];
        BNShowToast([NSString stringWithFormat:@"默认评论账号已设为「%@」", name], NO);
    }
}

- (void)logoutSlotTapped:(UIButton *)sender {
    NSInteger slot = (sender.tag == 1) ? 1 : 0;
    BNAccountSession *session = [BNAccountSession sharedSession];
    BNAccountSlotInfo *target = [session slotInfoAtIndex:slot];
    BNAccountSlotInfo *other = [session slotInfoAtIndex:[session otherSlotForSlot:slot]];
    NSString *targetName = target.uname.length ? target.uname : [NSString stringWithFormat:@"账号 %ld", (long)(slot + 1)];
    BOOL willPromoteOther = (slot == session.mainSlot && other.loggedIn && !other.expired);
    NSString *otherName = other.uname.length ? other.uname : [NSString stringWithFormat:@"账号 %ld", (long)(other.slot + 1)];

    NSString *title = target.expired ? @"移除失效账号" : @"退出登录";
    NSString *message = willPromoteOther
        ? [NSString stringWithFormat:@"确定退出主账号「%@」吗？退出后将自动切换「%@」为主账号。", targetName, otherName]
        : [NSString stringWithFormat:@"确定要%@「%@」吗？", target.expired ? @"移除" : @"退出", targetName];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:(target.expired ? @"移除" : @"退出登录")
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
        (void)action;
        NSInteger promoted = -1;
        [[BNAccountSession sharedSession] logoutSlot:slot promotedToSlot:&promoted];
        if (promoted >= 0) {
            BNShowToast([NSString stringWithFormat:@"已退出「%@」，已自动切换「%@」为主账号", targetName, otherName], NO);
        } else {
            BNShowToast([NSString stringWithFormat:@"已退出「%@」", targetName], NO);
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
