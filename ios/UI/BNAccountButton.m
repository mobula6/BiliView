#import "BNAccountButton.h"
#import "BNAccountSession.h"
#import "BNLoginViewController.h"
#import "BNTheme.h"
#import "BNImageLoader.h"
#import "BNComponents.h"

@interface BNAccountButton ()
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *initialLabel;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) NSLayoutConstraint *titleLeadingLoggedIn;
@property (nonatomic, strong) NSLayoutConstraint *titleLeadingLoggedOut;
@property (nonatomic, assign) NSInteger avatarGeneration;
@end

@implementation BNAccountButton

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.layer.masksToBounds = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;

    _avatarView = [UIImageView new];
    _avatarView.translatesAutoresizingMaskIntoConstraints = NO;
    _avatarView.contentMode = UIViewContentModeScaleAspectFill;
    _avatarView.clipsToBounds = YES;
    _avatarView.hidden = YES;
    [self addSubview:_avatarView];

    _initialLabel = [UILabel new];
    _initialLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _initialLabel.textAlignment = NSTextAlignmentCenter;
    _initialLabel.hidden = YES;
    [self addSubview:_initialLabel];

    _iconView = [UIImageView new];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    [self addSubview:_iconView];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:_titleLabel];

    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintEqualToConstant:36],
        [self.widthAnchor constraintGreaterThanOrEqualToConstant:76],
        [self.widthAnchor constraintLessThanOrEqualToConstant:150],
        [_avatarView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:6],
        [_avatarView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_avatarView.widthAnchor constraintEqualToConstant:24],
        [_avatarView.heightAnchor constraintEqualToConstant:24],
        [_initialLabel.centerXAnchor constraintEqualToAnchor:_avatarView.centerXAnchor],
        [_initialLabel.centerYAnchor constraintEqualToAnchor:_avatarView.centerYAnchor],
        [_iconView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
        [_iconView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_iconView.widthAnchor constraintEqualToConstant:16],
        [_iconView.heightAnchor constraintEqualToConstant:16],
        (_titleLeadingLoggedIn = [_titleLabel.leadingAnchor constraintEqualToAnchor:_avatarView.trailingAnchor constant:8]),
        [_titleLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
        [_titleLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    _titleLeadingLoggedOut = [_titleLabel.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:6];
    _titleLeadingLoggedIn.active = NO;
    _titleLeadingLoggedOut.active = YES;
    [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountChanged:) name:BNAccountDidChangeNotification object:nil];
    [self applyTheme];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = CGRectGetHeight(self.bounds) / 2.0;
    self.avatarView.layer.cornerRadius = CGRectGetHeight(self.avatarView.bounds) / 2.0;
}

- (void)accountChanged:(NSNotification *)note {
    [self applyTheme];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BNAccountSession *account = [BNAccountSession sharedSession];
    self.backgroundColor = [theme color:BNColorRoleControlFill];
    self.titleLabel.font = [theme font:BNTextRoleButton];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.initialLabel.font = [theme font:BNTextRoleMeta];
    self.initialLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.avatarView.backgroundColor = [theme color:BNColorRoleBackgroundElevated];
    BNStyleAvatarRing(self.avatarView);
    if (account.loggedIn) {
        self.titleLeadingLoggedOut.active = NO;
        self.titleLeadingLoggedIn.active = YES;
        self.iconView.hidden = YES;
        self.avatarView.hidden = NO;
        self.initialLabel.hidden = account.face.length > 0;
        self.titleLabel.text = account.uname.length ? account.uname : @"已登录";
        self.initialLabel.text = account.uname.length ? [account.uname substringToIndex:1] : @"我";
        self.accessibilityLabel = [NSString stringWithFormat:@"账号，%@", self.titleLabel.text];
        if (account.face.length) {
            self.avatarGeneration += 1;
            NSInteger generation = self.avatarGeneration;
            __weak typeof(self) weakSelf = self;
            [[BNImageLoader sharedLoader] loadAvatarAtURL:account.face targetWidth:48 completion:^(UIImage *image) {
                if (image && generation == weakSelf.avatarGeneration) weakSelf.avatarView.image = image;
            }];
        }
    } else {
        self.titleLeadingLoggedIn.active = NO;
        self.titleLeadingLoggedOut.active = YES;
        self.iconView.hidden = NO;
        self.avatarView.hidden = YES;
        self.initialLabel.hidden = YES;
        self.avatarView.image = nil;
        self.iconView.image = [theme iconNamed:@"user" size:16 filled:NO];
        self.iconView.tintColor = [theme color:BNColorRoleTextSecondary];
        self.titleLabel.text = @"登录";
        self.accessibilityLabel = @"登录哔哩哔哩";
    }
}

- (void)tapped {
    UIViewController *host = [self bn_viewController];
    if (!host || host.presentedViewController) return;
    BNPresentAccountPanel(host, nil);
}

- (UIViewController *)bn_viewController {
    UIResponder *responder = self;
    while (responder) {
        if ([responder isKindOfClass:UIViewController.class]) return (UIViewController *)responder;
        responder = responder.nextResponder;
    }
    return nil;
}

@end

#pragma mark - Sidebar account card

@interface BNSidebarAccountCard ()
@property (nonatomic, strong) UIView *avatarRingView;
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *initialLabel;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) NSLayoutConstraint *avatarTopConstraint;
@property (nonatomic, strong) NSLayoutConstraint *avatarCenterYConstraint;
@property (nonatomic, assign) NSInteger avatarGeneration;
@property (nonatomic, assign) CGSize lastShadowBoundsSize;
@end

@implementation BNSidebarAccountCard

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.clipsToBounds = NO;
    self.accessibilityTraits = UIAccessibilityTraitButton;

    BNTheme *theme = [BNTheme sharedTheme];
    self.layer.cornerRadius = [theme radius:BNRadiusSurface];
    self.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowRadius = 14;
    self.layer.shadowOffset = CGSizeMake(0, 6);

    _avatarRingView = [UIView new];
    _avatarRingView.translatesAutoresizingMaskIntoConstraints = NO;
    _avatarRingView.clipsToBounds = YES;
    _avatarRingView.userInteractionEnabled = NO;
    [self addSubview:_avatarRingView];

    _avatarView = [UIImageView new];
    _avatarView.translatesAutoresizingMaskIntoConstraints = NO;
    _avatarView.contentMode = UIViewContentModeScaleAspectFill;
    _avatarView.clipsToBounds = YES;
    _avatarView.hidden = YES;
    [_avatarRingView addSubview:_avatarView];

    _initialLabel = [UILabel new];
    _initialLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _initialLabel.textAlignment = NSTextAlignmentCenter;
    _initialLabel.hidden = YES;
    [_avatarRingView addSubview:_initialLabel];

    _iconView = [UIImageView new];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    [_avatarRingView addSubview:_iconView];

    _nameLabel = [UILabel new];
    _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _nameLabel.textAlignment = NSTextAlignmentCenter;
    _nameLabel.numberOfLines = 1;
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _nameLabel.userInteractionEnabled = NO;
    [self addSubview:_nameLabel];

    _avatarTopConstraint = [_avatarRingView.topAnchor constraintEqualToAnchor:self.topAnchor constant:8];
    _avatarCenterYConstraint = [_avatarRingView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor];
    _avatarTopConstraint.active = YES;

    [NSLayoutConstraint activateConstraints:@[
        [_avatarRingView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_avatarRingView.widthAnchor constraintEqualToConstant:34],
        [_avatarRingView.heightAnchor constraintEqualToConstant:34],

        [_avatarView.topAnchor constraintEqualToAnchor:_avatarRingView.topAnchor],
        [_avatarView.leadingAnchor constraintEqualToAnchor:_avatarRingView.leadingAnchor],
        [_avatarView.trailingAnchor constraintEqualToAnchor:_avatarRingView.trailingAnchor],
        [_avatarView.bottomAnchor constraintEqualToAnchor:_avatarRingView.bottomAnchor],

        [_initialLabel.centerXAnchor constraintEqualToAnchor:_avatarRingView.centerXAnchor],
        [_initialLabel.centerYAnchor constraintEqualToAnchor:_avatarRingView.centerYAnchor],

        [_iconView.centerXAnchor constraintEqualToAnchor:_avatarRingView.centerXAnchor],
        [_iconView.centerYAnchor constraintEqualToAnchor:_avatarRingView.centerYAnchor],
        [_iconView.widthAnchor constraintEqualToConstant:18],
        [_iconView.heightAnchor constraintEqualToConstant:18],

        [_nameLabel.topAnchor constraintEqualToAnchor:_avatarRingView.bottomAnchor constant:4],
        [_nameLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:6],
        [_nameLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
        [_nameLabel.heightAnchor constraintEqualToConstant:14],
    ]];

    [self addTarget:self action:@selector(pressed) forControlEvents:UIControlEventTouchDown];
    [self addTarget:self action:@selector(released) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(accountChanged:) name:BNAccountDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];
    [self applyTheme];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.avatarRingView.layer.cornerRadius = CGRectGetHeight(self.avatarRingView.bounds) / 2.0;
    if (!CGSizeEqualToSize(self.bounds.size, self.lastShadowBoundsSize)) {
        self.lastShadowBoundsSize = self.bounds.size;
        CGFloat radius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
        CGPathRef nextPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:radius].CGPath;
        CAAnimation *boundsAnim = [self.layer animationForKey:@"bounds.size"] ?: [self.layer animationForKey:@"bounds"];
        if (boundsAnim && self.layer.shadowPath) {
            CABasicAnimation *pathAnim = [CABasicAnimation animationWithKeyPath:@"shadowPath"];
            pathAnim.fromValue = (__bridge id)self.layer.shadowPath;
            pathAnim.toValue = (__bridge id)nextPath;
            pathAnim.duration = boundsAnim.duration;
            pathAnim.timingFunction = boundsAnim.timingFunction;
            [self.layer addAnimation:pathAnim forKey:@"shadowPath"];
        }
        self.layer.shadowPath = nextPath;
    }
}

- (void)setCompact:(BOOL)compact {
    [self setCompact:compact animated:NO];
}

- (void)setCompact:(BOOL)compact animated:(BOOL)animated {
    if (_compact == compact) return;
    _compact = compact;
    self.nameLabel.hidden = compact;
    self.avatarTopConstraint.active = !compact;
    self.avatarCenterYConstraint.active = compact;
    void (^updates)(void) = ^{
        [self layoutIfNeeded];
    };
    if (animated && ![BNTheme sharedTheme].reduceMotion) {
        [UIView animateWithDuration:BNMotionPage delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:updates completion:nil];
    } else {
        updates();
    }
}

- (void)accountChanged:(NSNotification *)note {
    [self applyTheme];
}

- (void)themeChanged:(NSNotification *)note {
    [self applyTheme];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BNAccountSession *account = [BNAccountSession sharedSession];
    self.backgroundColor = [theme color:BNColorRoleBackgroundElevated];
    self.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
    self.layer.shadowOpacity = theme.isDark ? 0.34 : 0.08;

    self.avatarRingView.backgroundColor = [theme color:BNColorRoleControlFill];
    BNStyleAvatarRing(self.avatarRingView);
    self.nameLabel.font = [theme font:BNTextRoleDockLabel];
    self.nameLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.initialLabel.font = [theme font:BNTextRoleButton];
    self.initialLabel.textColor = [theme color:BNColorRoleTextSecondary];

    if (account.loggedIn) {
        self.iconView.hidden = YES;
        self.avatarView.hidden = NO;
        self.initialLabel.hidden = account.face.length > 0 && self.avatarView.image != nil;
        self.nameLabel.text = account.uname.length ? account.uname : @"已登录";
        self.initialLabel.text = account.uname.length ? [account.uname substringToIndex:1] : @"我";
        self.accessibilityLabel = [NSString stringWithFormat:@"账号，%@", self.nameLabel.text];
        if (account.face.length) {
            self.avatarGeneration += 1;
            NSInteger generation = self.avatarGeneration;
            __weak typeof(self) weakSelf = self;
            [[BNImageLoader sharedLoader] loadAvatarAtURL:account.face targetWidth:72 completion:^(UIImage *image) {
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || generation != self.avatarGeneration) return;
                if (image) {
                    self.avatarView.image = image;
                    self.initialLabel.hidden = YES;
                }
            }];
        } else {
            self.avatarView.image = nil;
            self.initialLabel.hidden = NO;
        }
    } else {
        self.avatarGeneration += 1;
        self.iconView.hidden = NO;
        self.avatarView.hidden = YES;
        self.initialLabel.hidden = YES;
        self.avatarView.image = nil;
        self.iconView.image = [theme iconNamed:@"user" size:18 filled:NO];
        self.iconView.tintColor = [theme color:BNColorRoleTextSecondary];
        self.nameLabel.text = @"登录";
        self.accessibilityLabel = @"登录哔哩哔哩";
    }
}

- (void)pressed {
    if ([BNTheme sharedTheme].reduceMotion) return;
    [UIView animateWithDuration:BNMotionPress delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.transform = CGAffineTransformMakeScale(0.94, 0.94);
        self.alpha = 0.78;
    } completion:nil];
}

- (void)released {
    [UIView animateWithDuration:BNMotionRelease delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.transform = CGAffineTransformIdentity;
        self.alpha = 1.0;
    } completion:nil];
}

- (void)tapped {
    UIViewController *host = [self bn_hostViewController];
    if (!host || host.presentedViewController) return;
    BNPresentAccountPanel(host, nil);
}

- (UIViewController *)bn_hostViewController {
    UIResponder *responder = self;
    while (responder) {
        if ([responder isKindOfClass:UIViewController.class]) return (UIViewController *)responder;
        responder = responder.nextResponder;
    }
    return nil;
}

@end

void BNPresentAccountPanel(UIViewController *host, void (^completion)(BOOL)) {
    if (!host) return;
    [BNLoginViewController presentFromViewController:host completion:completion];
}
