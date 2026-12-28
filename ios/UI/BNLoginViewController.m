#import "BNLoginViewController.h"
#import <CoreImage/CoreImage.h>
#import "BNTheme.h"
#import "BNComponents.h"
#import "BNBiliClient.h"
#import "BNAccountSession.h"
#import "BNImageLoader.h"
#import "BNCore.h"
#import "BNTrace.h"
#import "bili_core.h"

@interface BNLoginViewController ()
@property (nonatomic, strong) UIView *scrim;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) BNIconButton *closeButton;
@property (nonatomic, strong) UIStackView *loginStack;
@property (nonatomic, strong) UIStackView *accountStack;
@property (nonatomic, strong) UILabel *loginTitleLabel;
@property (nonatomic, strong) UILabel *loginSubtitleLabel;
@property (nonatomic, strong) UILabel *loginFooterLabel;
@property (nonatomic, strong) UILabel *accountTitleLabel;
@property (nonatomic, strong) UIButton *logoutButton;
@property (nonatomic, strong) UIView *qrContainer;
@property (nonatomic, strong) UIImageView *qrImageView;
@property (nonatomic, strong) UIActivityIndicatorView *statusSpinner;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *refreshButton;
@property (nonatomic, strong) UIView *refreshWrapper;
@property (nonatomic, strong) UIImageView *successIcon;
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *avatarInitialLabel;
@property (nonatomic, strong) UILabel *accountNameLabel;
@property (nonatomic, strong) UILabel *accountIdLabel;
@property (nonatomic, strong) NSLayoutConstraint *cardHeightConstraint;
@property (nonatomic, strong, nullable) NSTimer *pollTimer;
@property (nonatomic, assign) BOOL pollInFlight;
@property (nonatomic, assign) NSInteger generation;
@property (nonatomic, assign) NSInteger lastLoggedState;
@property (nonatomic, assign) BOOL dismissing;
@property (nonatomic, assign) NSInteger targetSlot;
@property (nonatomic, assign) BOOL forceQRMode;
@property (nonatomic, copy, nullable) void (^completion)(BOOL loggedIn);
@end

@implementation BNLoginViewController

+ (UIViewController *)resolvedPresenterFromHost:(UIViewController *)host {
    UIViewController *presenter = host;
    while (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed) {
        presenter = presenter.presentedViewController;
    }
    return presenter;
}

+ (void)presentFromViewController:(UIViewController *)host completion:(void (^)(BOOL))completion {
    if (!host) return;
    UIViewController *presenter = [self resolvedPresenterFromHost:host];
    BNLoginViewController *controller = [BNLoginViewController new];
    controller.targetSlot = [BNAccountSession sharedSession].mainSlot;
    controller.forceQRMode = NO;
    controller.completion = completion;
    controller.modalPresentationStyle = UIModalPresentationOverFullScreen;
    controller.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    [presenter presentViewController:controller animated:YES completion:nil];
}

+ (void)presentFromViewController:(UIViewController *)host
                       targetSlot:(NSInteger)targetSlot
                       completion:(void (^)(BOOL))completion {
    if (!host) return;
    UIViewController *presenter = [self resolvedPresenterFromHost:host];
    BNLoginViewController *controller = [BNLoginViewController new];
    controller.targetSlot = (targetSlot == 1) ? 1 : 0;
    controller.forceQRMode = YES;
    controller.completion = completion;
    controller.modalPresentationStyle = UIModalPresentationOverFullScreen;
    controller.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    [presenter presentViewController:controller animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;

    _scrim = [UIView new];
    _scrim.translatesAutoresizingMaskIntoConstraints = NO;
    _scrim.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleOverlay];
    [self.view addSubview:_scrim];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(closeTapped)];
    [_scrim addGestureRecognizer:tap];

    _card = [UIView new];
    _card.translatesAutoresizingMaskIntoConstraints = NO;
    _card.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackgroundElevated];
    _card.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusPanel];
    _card.layer.shadowColor = UIColor.blackColor.CGColor;
    _card.layer.shadowOpacity = 0.24;
    _card.layer.shadowRadius = 28;
    _card.layer.shadowOffset = CGSizeMake(0, 12);
    [self.view addSubview:_card];

    _closeButton = [[BNIconButton alloc] initWithIcon:@"close" size:BNIconSizeMedium];
    _closeButton.accessibilityLabel = @"关闭";
    [_closeButton addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_closeButton];

    _loginStack = [self buildLoginStack];
    _accountStack = [self buildAccountStack];
    [_card addSubview:_loginStack];
    [_card addSubview:_accountStack];

    _cardHeightConstraint = [_card.heightAnchor constraintEqualToConstant:450];
    [NSLayoutConstraint activateConstraints:@[
        [_scrim.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_scrim.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_scrim.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_scrim.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_card.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_card.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [_card.widthAnchor constraintEqualToConstant:420],
        _cardHeightConstraint,

        [_closeButton.topAnchor constraintEqualToAnchor:_card.topAnchor constant:BNSpace12],
        [_closeButton.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-BNSpace12],

        [_loginStack.topAnchor constraintEqualToAnchor:_card.topAnchor constant:BNSpace24],
        [_loginStack.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:BNSpace24],
        [_loginStack.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-BNSpace24],

        [_accountStack.topAnchor constraintEqualToAnchor:_card.topAnchor constant:BNSpace24],
        [_accountStack.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:BNSpace24],
        [_accountStack.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-BNSpace24],
    ]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountChanged:) name:BNAccountDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountChanged:) name:BNAccountSlotsDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];
    [self applyTheme];
    [self refreshMode];
}

- (void)themeChanged:(NSNotification *)note {
    (void)note;
    [self applyTheme];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.avatarView.layer.cornerRadius = CGRectGetHeight(self.avatarView.bounds) / 2.0;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    BNAccountSlotInfo *slotInfo = [[BNAccountSession sharedSession] slotInfoAtIndex:self.targetSlot];
    BOOL shouldStartQR = self.forceQRMode || !slotInfo.loggedIn;
    if (shouldStartQR && self.qrImageView.image == nil && !self.pollInFlight) {
        [self startLogin];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self stopPolling];
}

- (void)dealloc {
    [self stopPolling];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Build

- (UIStackView *)buildLoginStack {
    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = BNSpace12;

    UILabel *title = [UILabel new];
    title.text = @"登录哔哩哔哩";
    title.font = [[BNTheme sharedTheme] font:BNTextRoleSectionTitle];
    title.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextPrimary];
    _loginTitleLabel = title;
    [stack addArrangedSubview:title];

    UILabel *subtitle = [UILabel new];
    subtitle.text = @"使用手机哔哩哔哩扫码";
    subtitle.font = [[BNTheme sharedTheme] font:BNTextRoleMeta];
    subtitle.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextSecondary];
    _loginSubtitleLabel = subtitle;
    [stack addArrangedSubview:subtitle];

    UIView *qrWrapper = [UIView new];
    qrWrapper.translatesAutoresizingMaskIntoConstraints = NO;
    [qrWrapper.heightAnchor constraintEqualToConstant:224].active = YES;
    _qrContainer = [UIView new];
    _qrContainer.translatesAutoresizingMaskIntoConstraints = NO;
    _qrContainer.backgroundColor = UIColor.whiteColor;
    _qrContainer.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
    _qrContainer.layer.masksToBounds = YES;
    [qrWrapper addSubview:_qrContainer];
    _qrImageView = [UIImageView new];
    _qrImageView.translatesAutoresizingMaskIntoConstraints = NO;
    _qrImageView.contentMode = UIViewContentModeScaleAspectFit;
    [_qrContainer addSubview:_qrImageView];
    _statusSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    _statusSpinner.translatesAutoresizingMaskIntoConstraints = NO;
    _statusSpinner.hidesWhenStopped = YES;
    [_qrContainer addSubview:_statusSpinner];
    [NSLayoutConstraint activateConstraints:@[
        [_qrContainer.centerXAnchor constraintEqualToAnchor:qrWrapper.centerXAnchor],
        [_qrContainer.centerYAnchor constraintEqualToAnchor:qrWrapper.centerYAnchor],
        [_qrContainer.widthAnchor constraintEqualToConstant:224],
        [_qrContainer.heightAnchor constraintEqualToConstant:224],
        [_qrImageView.centerXAnchor constraintEqualToAnchor:_qrContainer.centerXAnchor],
        [_qrImageView.centerYAnchor constraintEqualToAnchor:_qrContainer.centerYAnchor],
        [_qrImageView.widthAnchor constraintEqualToConstant:200],
        [_qrImageView.heightAnchor constraintEqualToConstant:200],
        [_statusSpinner.centerXAnchor constraintEqualToAnchor:_qrContainer.centerXAnchor],
        [_statusSpinner.centerYAnchor constraintEqualToAnchor:_qrContainer.centerYAnchor],
    ]];
    [stack addArrangedSubview:qrWrapper];

    UIView *statusRow = [UIView new];
    statusRow.translatesAutoresizingMaskIntoConstraints = NO;
    [statusRow.heightAnchor constraintEqualToConstant:BNSpace24].active = YES;
    _successIcon = [UIImageView new];
    _successIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _successIcon.contentMode = UIViewContentModeScaleAspectFit;
    _successIcon.hidden = YES;
    [statusRow addSubview:_successIcon];
    _statusLabel = [UILabel new];
    _statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    _statusLabel.font = [[BNTheme sharedTheme] font:BNTextRoleBody];
    _statusLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextSecondary];
    _statusLabel.numberOfLines = 2;
    [statusRow addSubview:_statusLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_successIcon.centerYAnchor constraintEqualToAnchor:statusRow.centerYAnchor],
        [_successIcon.trailingAnchor constraintEqualToAnchor:_statusLabel.leadingAnchor constant:-BNSpace8],
        [_successIcon.widthAnchor constraintEqualToConstant:BNIconSizeMedium],
        [_successIcon.heightAnchor constraintEqualToConstant:BNIconSizeMedium],
        [_statusLabel.centerXAnchor constraintEqualToAnchor:statusRow.centerXAnchor],
        [_statusLabel.centerYAnchor constraintEqualToAnchor:statusRow.centerYAnchor],
        [_statusLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:statusRow.leadingAnchor constant:BNSpace24],
        [_statusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:statusRow.trailingAnchor constant:-BNSpace8],
    ]];
    [stack addArrangedSubview:statusRow];

    UIView *refreshWrapper = [UIView new];
    _refreshWrapper = refreshWrapper;
    refreshWrapper.translatesAutoresizingMaskIntoConstraints = NO;
    refreshWrapper.hidden = YES;
    _refreshButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _refreshButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_refreshButton setTitle:@"刷新二维码" forState:UIControlStateNormal];
    _refreshButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    _refreshButton.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
    _refreshButton.contentEdgeInsets = UIEdgeInsetsMake(0, BNSpace20, 0, BNSpace20);
    _refreshButton.hidden = YES;
    [_refreshButton addTarget:self action:@selector(refreshTapped) forControlEvents:UIControlEventTouchUpInside];
    [refreshWrapper addSubview:_refreshButton];
    [NSLayoutConstraint activateConstraints:@[
        [_refreshButton.centerXAnchor constraintEqualToAnchor:refreshWrapper.centerXAnchor],
        [_refreshButton.topAnchor constraintEqualToAnchor:refreshWrapper.topAnchor constant:BNSpace8],
        [_refreshButton.heightAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_refreshButton.widthAnchor constraintGreaterThanOrEqualToConstant:132],
        [_refreshButton.bottomAnchor constraintEqualToAnchor:refreshWrapper.bottomAnchor],
    ]];
    [stack addArrangedSubview:refreshWrapper];

    UILabel *footer = [UILabel new];
    footer.text = @"扫码登录后观看高画质视频";
    footer.font = [[BNTheme sharedTheme] font:BNTextRoleMicro];
    footer.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextTertiary];
    footer.textAlignment = NSTextAlignmentCenter;
    footer.numberOfLines = 2;
    _loginFooterLabel = footer;
    [stack addArrangedSubview:footer];
    return stack;
}

- (UIStackView *)buildAccountStack {
    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = BNSpace12;

    UILabel *title = [UILabel new];
    title.text = @"账号";
    title.font = [[BNTheme sharedTheme] font:BNTextRoleSectionTitle];
    title.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextPrimary];
    title.textAlignment = NSTextAlignmentLeft;
    _accountTitleLabel = title;
    [stack addArrangedSubview:title];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [title.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;

    UIView *avatarWrapper = [UIView new];
    avatarWrapper.translatesAutoresizingMaskIntoConstraints = NO;
    [avatarWrapper.heightAnchor constraintEqualToConstant:84].active = YES;
    _avatarView = [UIImageView new];
    _avatarView.translatesAutoresizingMaskIntoConstraints = NO;
    _avatarView.contentMode = UIViewContentModeScaleAspectFill;
    _avatarView.clipsToBounds = YES;
    _avatarView.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleControlFill];
    [avatarWrapper addSubview:_avatarView];
    _avatarInitialLabel = [UILabel new];
    _avatarInitialLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _avatarInitialLabel.textAlignment = NSTextAlignmentCenter;
    _avatarInitialLabel.font = [[BNTheme sharedTheme] font:BNTextRolePageTitle];
    _avatarInitialLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextSecondary];
    [avatarWrapper addSubview:_avatarInitialLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_avatarView.centerXAnchor constraintEqualToAnchor:avatarWrapper.centerXAnchor],
        [_avatarView.centerYAnchor constraintEqualToAnchor:avatarWrapper.centerYAnchor],
        [_avatarView.widthAnchor constraintEqualToConstant:64],
        [_avatarView.heightAnchor constraintEqualToConstant:64],
        [_avatarInitialLabel.centerXAnchor constraintEqualToAnchor:_avatarView.centerXAnchor],
        [_avatarInitialLabel.centerYAnchor constraintEqualToAnchor:_avatarView.centerYAnchor],
    ]];
    [stack addArrangedSubview:avatarWrapper];

    _accountNameLabel = [UILabel new];
    _accountNameLabel.font = [[BNTheme sharedTheme] font:BNTextRoleSectionTitle];
    _accountNameLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextPrimary];
    _accountNameLabel.textAlignment = NSTextAlignmentCenter;
    _accountNameLabel.numberOfLines = 1;
    [stack addArrangedSubview:_accountNameLabel];

    _accountIdLabel = [UILabel new];
    _accountIdLabel.font = [[BNTheme sharedTheme] font:BNTextRoleMeta];
    _accountIdLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextTertiary];
    _accountIdLabel.textAlignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:_accountIdLabel];

    UIButton *logout = [UIButton buttonWithType:UIButtonTypeSystem];
    logout.translatesAutoresizingMaskIntoConstraints = NO;
    [logout setTitle:@"退出登录" forState:UIControlStateNormal];
    logout.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    [logout setTitleColor:[[BNTheme sharedTheme] color:BNColorRoleDanger] forState:UIControlStateNormal];
    logout.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
    logout.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleControlFill];
    [logout addTarget:self action:@selector(logoutTapped) forControlEvents:UIControlEventTouchUpInside];
    [logout.heightAnchor constraintEqualToConstant:BNTouchTargetMin].active = YES;
    [logout.widthAnchor constraintEqualToConstant:160].active = YES;
    _logoutButton = logout;
    [stack addArrangedSubview:logout];

    UILabel *footer = [UILabel new];
    footer.text = @"";
    footer.hidden = YES;
    footer.font = [[BNTheme sharedTheme] font:BNTextRoleMicro];
    footer.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextTertiary];
    footer.textAlignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:footer];
    return stack;
}

#pragma mark - Mode

- (void)refreshMode {
    BNAccountSession *session = [BNAccountSession sharedSession];
    BNAccountSlotInfo *slotInfo = [session slotInfoAtIndex:self.targetSlot];
    BOOL showAccount = !self.forceQRMode && slotInfo.loggedIn;
    self.loginStack.hidden = showAccount;
    self.accountStack.hidden = !showAccount;
    self.cardHeightConstraint.constant = showAccount ? 330 : 450;
    if (showAccount) {
        [self stopPolling];
        [self updateAccountView];
    } else {
        if (slotInfo.expired) {
            self.loginTitleLabel.text = slotInfo.uname.length
                ? [NSString stringWithFormat:@"重新登录「%@」", slotInfo.uname]
                : @"重新扫码登录";
            self.loginSubtitleLabel.text = @"使用手机哔哩哔哩扫码恢复当前槽位会话";
        } else if (session.loggedInCount > 0 && self.targetSlot != session.mainSlot) {
            self.loginTitleLabel.text = @"添加第二个账号";
            self.loginSubtitleLabel.text = @"副账号与主账号凭据完全隔离，可用于评论区独立发言";
        } else {
            self.loginTitleLabel.text = @"登录哔哩哔哩";
            self.loginSubtitleLabel.text = @"使用手机哔哩哔哩扫码";
        }
    }
}

- (void)accountChanged:(NSNotification *)note {
    (void)note;
    if (self.dismissing || self.forceQRMode) return;
    [self refreshMode];
}

- (void)updateAccountView {
    BNAccountSlotInfo *account = [[BNAccountSession sharedSession] slotInfoAtIndex:self.targetSlot];
    self.accountNameLabel.text = account.uname.length ? account.uname : @"已登录";
    self.accountIdLabel.text = account.mid > 0 ? [NSString stringWithFormat:@"UID %lld", account.mid] : @"";
    self.accountIdLabel.hidden = account.mid <= 0;
    self.avatarInitialLabel.text = account.uname.length ? [account.uname substringToIndex:1] : @"我";
    self.avatarInitialLabel.hidden = account.face.length > 0;
    self.avatarView.image = nil;
    if (account.face.length) {
        __weak typeof(self) weakSelf = self;
        [[BNImageLoader sharedLoader] loadImageAtURL:account.face targetWidth:128 completion:^(UIImage *image) {
            if (image && weakSelf.accountStack.hidden == NO) weakSelf.avatarView.image = image;
        }];
    }
}

#pragma mark - QR

- (void)startLogin {
    BNTrace(@"login qr_request slot=%ld", (long)self.targetSlot);
    [self stopPolling];
    char *reset = bili_login_reset_for_slot((int32_t)self.targetSlot);
    if (reset) bili_string_free(reset);
    self.generation += 1;
    NSInteger generation = self.generation;
    self.statusLabel.text = @"正在生成二维码";
    self.statusLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextSecondary];
    self.successIcon.hidden = YES;
    self.qrImageView.image = nil;
    self.qrImageView.hidden = YES;
    self.refreshButton.hidden = YES;
    self.refreshWrapper.hidden = YES;
    self.cardHeightConstraint.constant = 450;
    [self.statusSpinner startAnimating];
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchLoginQRCodeWithCompletion:^(NSString *body, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.generation || self.dismissing) return;
        if (error || !body.length) {
            [self showLoginError:error.localizedDescription ?: @"二维码加载失败，请重试"];
            return;
        }
        char *snapshotText = bili_login_parse_generate(body.UTF8String);
        NSError *parseError = nil;
        NSDictionary *snapshot = BNCoreTakeJSON(snapshotText, &parseError);
        if (![snapshot isKindOfClass:NSDictionary.class]) {
            [self showLoginError:parseError.localizedDescription ?: @"二维码解析失败，请重试"];
            return;
        }
        BNTrace(@"login qr_ready");
        [self applySnapshot:snapshot];
        [self startPolling];
    }];
}

- (void)startPolling {
    [self stopPolling];
    __weak typeof(self) weakSelf = self;
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer *timer) {
        [weakSelf poll];
    }];
}

- (void)stopPolling {
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    self.pollInFlight = NO;
}

- (void)poll {
    if (self.pollInFlight || self.dismissing) return;
    self.pollInFlight = YES;
    NSInteger generation = self.generation;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] pollLoginQRCodeWithCompletion:^(NSString *body, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.pollInFlight = NO;
        if (generation != self.generation || self.dismissing) return;
        if (error || !body.length) {
            // A transient poll failure must not destroy a valid QR; the timer
            // simply tries again on the next tick.
            return;
        }
        NSError *parseError = nil;
        id object = [NSJSONSerialization JSONObjectWithData:[body dataUsingEncoding:NSUTF8StringEncoding] options:0 error:&parseError];
        if (![object isKindOfClass:NSDictionary.class]) return;
        [self applySnapshot:object];
    }];
}

- (void)applySnapshot:(NSDictionary *)snapshot {
    NSInteger state = [snapshot[@"state"] integerValue];
    if (state != self.lastLoggedState) {
        self.lastLoggedState = state;
        BNTrace(@"login state=%ld", (long)state);
    }
    NSString *message = [snapshot[@"message"] isKindOfClass:NSString.class] ? snapshot[@"message"] : @"";
    if (state == 2 || state == 3) {
        if (self.qrImageView.image == nil) {
            NSString *url = [snapshot[@"qr_url"] isKindOfClass:NSString.class] ? snapshot[@"qr_url"] : @"";
            UIImage *image = [self QRImageWithString:url size:200];
            if (image) {
                self.qrImageView.image = image;
                self.qrImageView.hidden = NO;
            }
        }
        self.statusLabel.text = message.length ? message : (state == 3 ? @"已扫描，请在手机上确认" : @"等待手机扫码");
        self.statusLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextSecondary];
        self.successIcon.hidden = YES;
        self.refreshButton.hidden = YES;
        self.refreshWrapper.hidden = YES;
        self.cardHeightConstraint.constant = 450;
        [self.statusSpinner stopAnimating];
    } else if (state == 4) {
        NSDictionary *credential = snapshot[@"credential"];
        if (![credential isKindOfClass:NSDictionary.class]) {
            [self showLoginError:@"登录信息缺失，请重新扫码"];
            return;
        }
        NSError *saveError = nil;
        BOOL saved = [[BNAccountSession sharedSession] saveCredentialObject:credential
                                                                    forSlot:self.targetSlot
                                                                      error:&saveError];
        BNTrace(@"login slot=%ld keychain_saved=%d csrf=%d",
                (long)self.targetSlot, saved, [credential[@"bili_jct"] length] > 0 ? 1 : 0);
        if (!saved) {
            [self showLoginError:saveError.localizedDescription ?: @"登录信息保存失败，请重试"];
            return;
        }
        [self stopPolling];
        [self showSuccess];
        __weak typeof(self) weakSelf = self;
        [[BNBiliClient sharedClient] refreshAccountForSlot:self.targetSlot completion:^(NSError *error) {
            (void)error;
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.dismissing) return;
            [self finishSuccess];
        }];
    } else if (state == 5) {
        [self stopPolling];
        self.statusLabel.text = message.length ? message : @"二维码已失效，请刷新";
        self.statusLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextSecondary];
        self.refreshButton.hidden = NO;
        self.refreshWrapper.hidden = NO;
        self.cardHeightConstraint.constant = 500;
        [self.statusSpinner stopAnimating];
        self.qrImageView.alpha = 0.28;
    } else if (state == 6) {
        [self showLoginError:message.length ? message : @"登录没有完成，请重试"];
    }
}

- (void)showSuccess {
    [self stopPolling];
    [self.statusSpinner stopAnimating];
    self.qrContainer.hidden = NO;
    self.qrImageView.alpha = 0.16;
    self.successIcon.hidden = NO;
    self.successIcon.image = [[BNTheme sharedTheme] iconNamed:@"check-filled" size:BNIconSizeMedium filled:YES];
    self.successIcon.tintColor = [[BNTheme sharedTheme] color:BNColorRoleSuccess];
    self.statusLabel.text = @"登录成功";
    self.statusLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleSuccess];
    self.refreshButton.hidden = YES;
    self.refreshWrapper.hidden = YES;
    self.cardHeightConstraint.constant = 450;
}

- (void)finishSuccess {
    if (self.dismissing) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.85 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf dismissWithLoggedIn:YES];
    });
}

- (void)showLoginError:(NSString *)message {
    [self stopPolling];
    [self.statusSpinner stopAnimating];
    self.qrImageView.alpha = 1;
    self.qrContainer.hidden = NO;
    self.qrImageView.hidden = self.qrImageView.image == nil;
    self.statusLabel.text = message;
    self.statusLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextSecondary];
    self.successIcon.hidden = YES;
    self.refreshButton.hidden = NO;
    self.refreshWrapper.hidden = NO;
    self.cardHeightConstraint.constant = 500;
}

- (void)refreshTapped {
    self.qrImageView.alpha = 1;
    self.statusLabel.text = @"正在刷新二维码";
    [self startLogin];
}

- (UIImage *)QRImageWithString:(NSString *)string size:(CGFloat)size {
    if (!string.length) return nil;
    NSData *data = [string dataUsingEncoding:NSUTF8StringEncoding];
    CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    [filter setValue:data forKey:@"inputMessage"];
    [filter setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage *output = filter.outputImage;
    if (!output) return nil;
    CIContext *context = [CIContext contextWithOptions:nil];
    CGImageRef cgImage = [context createCGImage:output fromRect:output.extent];
    if (!cgImage) return nil;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
    CGContextDrawImage(ctx, CGRectMake(0, 0, size, size), cgImage);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    CGImageRelease(cgImage);
    return image;
}

#pragma mark - Logout / close

- (void)logoutTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"退出登录"
                                                                   message:@"确定要退出当前账号吗？"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"退出登录" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        (void)action;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [[BNAccountSession sharedSession] logoutSlot:self.targetSlot promotedToSlot:NULL];
        [self refreshMode];
        [self startLogin];
        BNShowToastInView(self.view, @"已退出登录", NO);
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)closeTapped {
    BNAccountSlotInfo *info = [[BNAccountSession sharedSession] slotInfoAtIndex:self.targetSlot];
    [self dismissWithLoggedIn:info.loggedIn];
}

- (void)dismissWithLoggedIn:(BOOL)loggedIn {
    if (self.dismissing) return;
    self.dismissing = YES;
    [self stopPolling];
    void (^completion)(BOOL) = self.completion;
    self.completion = nil;
    [self dismissViewControllerAnimated:YES completion:^{
        if (completion) completion(loggedIn);
    }];
}

#pragma mark - Theme

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.scrim.backgroundColor = [theme color:BNColorRoleOverlay];
    self.card.backgroundColor = [theme color:BNColorRoleBackgroundElevated];
    self.card.layer.cornerRadius = [theme radius:BNRadiusPanel];
    self.qrContainer.layer.cornerRadius = [theme radius:BNRadiusSurface];
    self.loginTitleLabel.font = [theme font:BNTextRoleSectionTitle];
    self.loginTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.loginSubtitleLabel.font = [theme font:BNTextRoleMeta];
    self.loginSubtitleLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.loginFooterLabel.font = [theme font:BNTextRoleMicro];
    self.loginFooterLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.statusLabel.font = [theme font:BNTextRoleBody];
    if (self.successIcon.hidden) {
        self.statusLabel.textColor = [theme color:BNColorRoleTextSecondary];
    } else {
        self.statusLabel.textColor = [theme color:BNColorRoleSuccess];
        self.successIcon.tintColor = [theme color:BNColorRoleSuccess];
    }
    self.accountTitleLabel.font = [theme font:BNTextRoleSectionTitle];
    self.accountTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.avatarView.backgroundColor = [theme color:BNColorRoleControlFill];
    self.avatarInitialLabel.font = [theme font:BNTextRolePageTitle];
    self.avatarInitialLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.accountNameLabel.font = [theme font:BNTextRoleSectionTitle];
    self.accountNameLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.accountIdLabel.font = [theme font:BNTextRoleMeta];
    self.accountIdLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.refreshButton.titleLabel.font = [theme font:BNTextRoleButton];
    self.refreshButton.layer.cornerRadius = [theme radius:BNRadiusControl];
    self.refreshButton.backgroundColor = [theme color:BNColorRoleControlFill];
    [self.refreshButton setTitleColor:[theme color:BNColorRoleTextPrimary] forState:UIControlStateNormal];
    self.logoutButton.titleLabel.font = [theme font:BNTextRoleButton];
    self.logoutButton.layer.cornerRadius = [theme radius:BNRadiusControl];
    self.logoutButton.backgroundColor = [theme color:BNColorRoleControlFill];
    [self.logoutButton setTitleColor:[theme color:BNColorRoleDanger] forState:UIControlStateNormal];
    [self.closeButton applyTheme];
    [self setNeedsStatusBarAppearanceUpdate];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return [BNTheme sharedTheme].isDark ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

@end
