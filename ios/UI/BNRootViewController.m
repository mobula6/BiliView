#import "BNRootViewController.h"
#import "BNDockView.h"
#import "BNHomeViewController.h"
#import "BNSearchViewController.h"
#import "BNSettingsViewController.h"
#import "BNDynamicViewController.h"
#import "BNMeViewController.h"
#import "BNVideoDetailViewController.h"
#import "BNTheme.h"
#import "BNBackgroundManager.h"
#import "BNComponents.h"
#import "bili_core.h"
#import "BNAccountButton.h"
#import "BNAccountSession.h"
#import "BNLoginViewController.h"
#import "BNTrace.h"
#import "BNAutomation.h"
#import "BNNavigationController.h"
#import "BNUpdateChecker.h"
#if BN_AUTOMATION
#import "BNLinkRouter.h"

@interface BNSplitViewTestCoordinator : NSObject <UIViewControllerTransitionCoordinator>
@property (nonatomic, weak, nullable) UIView *container;
@property (nonatomic, assign) NSTimeInterval duration;
@property (nonatomic, copy, nullable) void (^animationBlock)(id<UIViewControllerTransitionCoordinatorContext> context);
@property (nonatomic, copy, nullable) void (^completionBlock)(id<UIViewControllerTransitionCoordinatorContext> context);
@end

@implementation BNSplitViewTestCoordinator
- (BOOL)isAnimated { return YES; }
- (UIModalPresentationStyle)presentationStyle { return UIModalPresentationNone; }
- (BOOL)initiallyInteractive { return NO; }
- (BOOL)isInterruptible { return NO; }
- (BOOL)isInteractive { return NO; }
- (BOOL)isCancelled { return NO; }
- (NSTimeInterval)transitionDuration { return self.duration; }
- (CGFloat)percentComplete { return 1.0; }
- (CGFloat)completionVelocity { return 1.0; }
- (UIViewAnimationCurve)completionCurve { return UIViewAnimationCurveEaseInOut; }
- (nullable __kindof UIViewController *)viewControllerForKey:(UITransitionContextViewControllerKey)key { (void)key; return nil; }
- (nullable __kindof UIView *)viewForKey:(UITransitionContextViewKey)key { (void)key; return nil; }
- (UIView *)containerView { return self.container ?: [UIView new]; }
- (CGAffineTransform)targetTransform { return CGAffineTransformIdentity; }

- (BOOL)animateAlongsideTransition:(void (^ __nullable)(id<UIViewControllerTransitionCoordinatorContext> context))animation
                        completion:(void (^ __nullable)(id<UIViewControllerTransitionCoordinatorContext> context))completion {
    self.animationBlock = animation;
    self.completionBlock = completion;
    return YES;
}

- (BOOL)animateAlongsideTransitionInView:(nullable UIView *)view
                               animation:(void (^ __nullable)(id<UIViewControllerTransitionCoordinatorContext> context))animation
                              completion:(void (^ __nullable)(id<UIViewControllerTransitionCoordinatorContext> context))completion {
    (void)view;
    return [self animateAlongsideTransition:animation completion:completion];
}

- (void)notifyWhenInteractionEndsUsingBlock:(void (^)(id<UIViewControllerTransitionCoordinatorContext> context))handler {
    (void)handler;
}

- (void)notifyWhenInteractionChangesUsingBlock:(void (^)(id<UIViewControllerTransitionCoordinatorContext> context))handler {
    (void)handler;
}
@end
#endif

@interface BNRootViewController () <BNDockViewDelegate>
@property (nonatomic, strong) BNBackdropView *backdropView;
@property (nonatomic, strong) UIView *contentContainer;
@property (nonatomic, strong) BNDockView *dock;
@property (nonatomic, strong) NSLayoutConstraint *dockWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentTopConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *contentBottomConstraint;
@property (nonatomic, strong) NSLayoutConstraint *topDockTopConstraint;
@property (nonatomic, strong) NSLayoutConstraint *topDockWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *topDockHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *bottomDockBottomConstraint;
@property (nonatomic, strong) NSLayoutConstraint *bottomDockWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *bottomDockHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *leftDockLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *rightDockTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *verticalDockTopMinConstraint;
@property (nonatomic, strong) NSLayoutConstraint *verticalDockBottomMaxConstraint;
@property (nonatomic, strong) NSLayoutConstraint *verticalAlignStartConstraint;
@property (nonatomic, strong) NSLayoutConstraint *verticalAlignCenterConstraint;
@property (nonatomic, strong) NSLayoutConstraint *verticalAlignEndConstraint;
@property (nonatomic, strong) NSLayoutConstraint *horizontalAlignStartConstraint;
@property (nonatomic, strong) NSLayoutConstraint *horizontalAlignCenterConstraint;
@property (nonatomic, strong) NSLayoutConstraint *horizontalAlignEndConstraint;
@property (nonatomic, strong, nullable) NSLayoutConstraint *activeDockAlignConstraint;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *leftDockConstraints;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *rightDockConstraints;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *topDockConstraints;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *bottomDockConstraints;
@property (nonatomic, assign) BOOL hasAppliedDockMode;
@property (nonatomic, assign) BNDockLayoutMode activeDockMode;
@property (nonatomic, assign) BNDockAlignment activeDockAlignment;
@property (nonatomic, assign) BOOL forceNextDockLayout;
@property (nonatomic, assign) BOOL applyingDockLayoutAnimated;
@property (nonatomic, assign) NSUInteger dockAnimationToken;
@property (nonatomic, assign) BOOL draggingDock;
@property (nonatomic, assign) BOOL quickScrubbingDock;
@property (nonatomic, assign) BOOL committingDockDrag;
@property (nonatomic, assign) CGPoint dockDragStartPoint;
@property (nonatomic, assign) CGPoint dockDragAnchorCenter;
@property (nonatomic, assign) CGPoint dockDragFingerOffset;
@property (nonatomic, assign) CFTimeInterval lastDockMorphTime;
@property (nonatomic, assign) BNDockPosition pendingDragPosition;
@property (nonatomic, assign) BNDockAlignment pendingDragAlignment;
@property (nonatomic, strong, nullable) NSLayoutConstraint *dockDragCenterXConstraint;
@property (nonatomic, strong, nullable) NSLayoutConstraint *dockDragCenterYConstraint;
@property (nonatomic, strong, nullable) NSLayoutConstraint *dockDragWidthConstraint;
@property (nonatomic, strong, nullable) NSLayoutConstraint *dockDragHeightConstraint;
@property (nonatomic, strong, nullable) UIView *dockSnapPreview;
@property (nonatomic, strong, nullable) UILabel *dockSnapLabel;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIViewController *> *pages;
@property (nonatomic, strong, nullable) UIViewController *currentPage;
@property (nonatomic, copy) NSString *currentSection;
@property (nonatomic, assign) CGSize lastContentBoundsSize;
@property (nonatomic, assign) BOOL didRunLaunchOverrides;
@property (nonatomic, assign) BOOL openingVideo;
@property (nonatomic, assign) BOOL committingDockCapsule;
@property (nonatomic, assign) BOOL committingDockEdgeHidden;
@property (nonatomic, assign) BOOL didPromptSessionExpired;
@property (nonatomic, assign) BOOL didScheduleUpdateCheck;
@property (nonatomic, assign) NSUInteger pageTransitionToken;
@property (nonatomic, assign) BOOL hasAppliedTheme;
@property (nonatomic, assign) BOOL appliedThemeDark;
@property (nonatomic, assign) BNBackgroundMode appliedBgMode;
#if BN_AUTOMATION
@property (nonatomic, assign) double qaLastApplyThemeMs;
#endif
@end

@implementation BNRootViewController

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (!self) return nil;
    _pages = [NSMutableDictionary dictionary];
    _currentSection = @"home";
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *startSection = [defaults stringForKey:@"BNLastSection"];
    if (!startSection.length) startSection = [defaults stringForKey:@"BNStartSection"];
    if ([startSection isEqualToString:@"settings"]) startSection = @"me";
    NSString *envSection = BNAutomationValue(@"BN_START_SECTION");
    if (envSection.length) startSection = envSection;
    if ([@[@"home", @"popular", @"dynamic", @"search", @"me", @"settings"] containsObject:startSection]) {
        _currentSection = startSection;
    }
    BOOL dockExpanded = [defaults objectForKey:@"BNDockExpanded"] == nil ? YES : [defaults boolForKey:@"BNDockExpanded"];
    NSString *envDock = BNAutomationValue(@"BN_DOCK");
    if (envDock.length) dockExpanded = [envDock isEqualToString:@"expanded"];
    bili_state_set_dock_expanded(dockExpanded ? 1 : 0);
    bili_state_set_theme_dark([BNTheme sharedTheme].isDark ? 1 : 0);
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];

    _backdropView = BNAttachBackdropToView(self.view);

    _contentContainer = [UIView new];
    _contentContainer.translatesAutoresizingMaskIntoConstraints = NO;
    _contentContainer.clipsToBounds = YES;
    _contentContainer.backgroundColor = UIColor.clearColor;
    [self.view addSubview:_contentContainer];

    NSArray<NSDictionary<NSString *, NSString *> *> *sections = @[
        @{@"id": @"home", @"title": @"首页", @"icon": @"home"},
        @{@"id": @"popular", @"title": @"热门", @"icon": @"flame"},
        @{@"id": @"dynamic", @"title": @"动态", @"icon": @"layout-grid"},
        @{@"id": @"search", @"title": @"搜索", @"icon": @"search"},
        @{@"id": @"me", @"title": @"我的", @"icon": @"user"},
    ];
    BOOL expanded = bili_state_dock_expanded() != 0;
    BOOL capsule = BNCurrentDockCapsuleMode();
    BOOL edgeHidden = BNCurrentDockEdgeHidden();

    _dock = [[BNDockView alloc] initWithSections:sections];
    _dock.delegate = self;
    _dock.selectedSection = self.currentSection;
    _dock.expanded = expanded;
    _dock.capsuleMode = capsule;
    _dock.edgeHidden = edgeHidden;
    [self.view addSubview:_dock];

    UIEdgeInsets safe = BNRuntimeSafeAreaInsets(self.view);
    _contentTopConstraint = [_contentContainer.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:safe.top];
    _contentLeadingConstraint = [_contentContainer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor];
    _contentTrailingConstraint = [_contentContainer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor];
    _contentBottomConstraint = [_contentContainer.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    [NSLayoutConstraint activateConstraints:@[
        _contentTopConstraint,
        _contentLeadingConstraint,
        _contentTrailingConstraint,
        _contentBottomConstraint,
    ]];

    CGFloat vTop = MAX(20.0, safe.top + 14.0);
    CGFloat vBottom = MAX(20.0, safe.bottom + 14.0);
    _verticalDockTopMinConstraint = [_dock.topAnchor constraintGreaterThanOrEqualToAnchor:self.view.topAnchor constant:vTop];
    _verticalDockTopMinConstraint.priority = UILayoutPriorityRequired - 1;
    _verticalDockBottomMaxConstraint = [_dock.bottomAnchor constraintLessThanOrEqualToAnchor:self.view.bottomAnchor constant:-vBottom];
    _verticalDockBottomMaxConstraint.priority = UILayoutPriorityRequired - 1;

    _dockWidthConstraint = [_dock.widthAnchor constraintEqualToConstant:capsule ? 52 : (expanded ? 88 : 60)];
    _leftDockLeadingConstraint = [_dock.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:12];
    _leftDockConstraints = @[
        _leftDockLeadingConstraint,
        _dockWidthConstraint,
        _verticalDockTopMinConstraint,
        _verticalDockBottomMaxConstraint,
    ];
    _rightDockTrailingConstraint = [_dock.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-12];
    _rightDockConstraints = @[
        _rightDockTrailingConstraint,
        _dockWidthConstraint,
        _verticalDockTopMinConstraint,
        _verticalDockBottomMaxConstraint,
    ];

    _topDockTopConstraint = [_dock.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:MAX(12.0, safe.top + 8.0)];
    _topDockWidthConstraint = [_dock.widthAnchor constraintEqualToConstant:capsule ? 224.0 : 600.0];
    _topDockWidthConstraint.priority = UILayoutPriorityDefaultHigh;
    _topDockHeightConstraint = [_dock.heightAnchor constraintEqualToConstant:capsule ? 52.0 : 58.0];
    _topDockConstraints = @[
        _topDockTopConstraint,
        _topDockHeightConstraint,
        [_dock.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:12],
        [_dock.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-12],
        _topDockWidthConstraint,
    ];

    _bottomDockBottomConstraint = [_dock.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-MAX(12.0, safe.bottom + 10.0)];
    _bottomDockWidthConstraint = [_dock.widthAnchor constraintEqualToConstant:capsule ? 224.0 : 600.0];
    _bottomDockWidthConstraint.priority = UILayoutPriorityDefaultHigh;
    _bottomDockHeightConstraint = [_dock.heightAnchor constraintEqualToConstant:capsule ? 52.0 : 58.0];
    _bottomDockConstraints = @[
        _bottomDockBottomConstraint,
        _bottomDockHeightConstraint,
        [_dock.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:12],
        [_dock.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-12],
        _bottomDockWidthConstraint,
    ];

    _verticalAlignStartConstraint = [_dock.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:vTop];
    _verticalAlignStartConstraint.priority = UILayoutPriorityRequired - 2;
    _verticalAlignCenterConstraint = [_dock.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor];
    _verticalAlignCenterConstraint.priority = UILayoutPriorityRequired - 2;
    _verticalAlignEndConstraint = [_dock.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-vBottom];
    _verticalAlignEndConstraint.priority = UILayoutPriorityRequired - 2;

    _horizontalAlignStartConstraint = [_dock.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0];
    _horizontalAlignStartConstraint.priority = UILayoutPriorityRequired - 2;
    _horizontalAlignCenterConstraint = [_dock.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor];
    _horizontalAlignCenterConstraint.priority = UILayoutPriorityRequired - 2;
    _horizontalAlignEndConstraint = [_dock.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0];
    _horizontalAlignEndConstraint.priority = UILayoutPriorityRequired - 2;

    [self updateDockLayoutForSize:self.view.bounds.size animated:NO];

    [self showSection:self.currentSection animated:NO];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(themeChanged:)
                                                 name:BNThemeDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(dockPositionChanged:)
                                                 name:BNDockPositionDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(backgroundChanged:)
                                                 name:BNBackgroundDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(externalDockExpansionChanged:)
                                                 name:BNDockExpansionDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(dockCapsuleChanged:)
                                                 name:BNDockCapsuleDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(dockEdgeHiddenChanged:)
                                                 name:BNDockEdgeHiddenDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(accountDidChange:)
                                                 name:BNAccountDidChangeNotification
                                               object:nil];
    BNTrace(@"launch version=%@ build=%@ core=%@ screen=%.0fx%.0f scale=%.1f",
            [[NSBundle mainBundle] infoDictionary][@"CFBundleShortVersionString"],
            [[NSBundle mainBundle] infoDictionary][@"CFBundleVersion"],
            [self coreVersion],
            CGRectGetWidth(self.view.bounds), CGRectGetHeight(self.view.bounds),
            [UIScreen mainScreen].scale);
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (NSString *)coreVersion {
    const char *version = bili_core_version();
    return version ? [NSString stringWithUTF8String:version] : @"";
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return [BNTheme sharedTheme].isDark ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (BNDockLayoutMode)resolvedDockModeForSize:(CGSize)size {
    BNDockPosition pos = BNCurrentDockPosition();
    if (pos == BNDockPositionTop) return BNDockLayoutModeTopFloating;
    if (pos == BNDockPositionBottom) return BNDockLayoutModeBottomFloating;
    BOOL narrowOrPortrait = (size.height > size.width) || (size.width < 760.0);
    if (narrowOrPortrait) return BNDockLayoutModeBottomFloating;
    return (pos == BNDockPositionRight) ? BNDockLayoutModeRightRail : BNDockLayoutModeLeftRail;
}

- (BNDockLayoutMode)layoutModeForPosition:(BNDockPosition)pos {
    switch (pos) {
        case BNDockPositionRight: return BNDockLayoutModeRightRail;
        case BNDockPositionTop: return BNDockLayoutModeTopFloating;
        case BNDockPositionBottom: return BNDockLayoutModeBottomFloating;
        case BNDockPositionLeft:
        default: return BNDockLayoutModeLeftRail;
    }
}

- (BOOL)dockIsCapsule {
    return self.dock.isCapsuleMode;
}

- (void)dockPositionChanged:(NSNotification *)note {
    if (self.committingDockDrag) return;
    [self updateDockLayoutForSize:self.view.bounds.size animated:(![BNTheme sharedTheme].reduceMotion && self.view.window != nil)];
}

- (void)dockCapsuleChanged:(NSNotification *)note {
    (void)note;
    if (self.committingDockCapsule) return;
    [self.view layoutIfNeeded];
    BOOL animated = ![BNTheme sharedTheme].reduceMotion && self.view.window != nil;
    self.forceNextDockLayout = YES;
    [self updateDockLayoutForSize:self.view.bounds.size animated:animated];
}

- (void)dockEdgeHiddenChanged:(NSNotification *)note {
    (void)note;
    if (self.committingDockEdgeHidden) return;
    [self.view layoutIfNeeded];
    BOOL animated = ![BNTheme sharedTheme].reduceMotion && self.view.window != nil;
    self.forceNextDockLayout = YES;
    [self updateDockLayoutForSize:self.view.bounds.size animated:animated];
}

- (void)accountDidChange:(NSNotification *)note {
    (void)note;
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self maybePromptSessionExpired];
        });
        return;
    }
    [self maybePromptSessionExpired];
}

- (void)maybePromptSessionExpired {
    BNAccountSession *session = [BNAccountSession sharedSession];
    if (!session.expired) {
        self.didPromptSessionExpired = NO;
        return;
    }
    if (self.didPromptSessionExpired) return;
    UIViewController *host = self.navigationController.topViewController ?: self;
    if (!host.view.window || host.presentedViewController != nil) return;
    self.didPromptSessionExpired = YES;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"登录状态已过期"
                                                                   message:@"当前账号会话已失效，请重新扫码登录。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"稍后" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(host) weakHost = host;
    [alert addAction:[UIAlertAction actionWithTitle:@"重新登录" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        __strong typeof(weakHost) strongHost = weakHost;
        if (strongHost) {
            [BNLoginViewController presentFromViewController:strongHost
                                                  targetSlot:[BNAccountSession sharedSession].mainSlot
                                                  completion:nil];
        }
    }]];
    [host presentViewController:alert animated:YES completion:nil];
}

- (NSLayoutConstraint *)alignmentConstraintForDockMode:(BNDockLayoutMode)mode alignment:(BNDockAlignment)alignment {
    BOOL horizontal = (mode == BNDockLayoutModeTopFloating || mode == BNDockLayoutModeBottomFloating);
    if (horizontal) {
        switch (alignment) {
            case BNDockAlignmentStart: return self.horizontalAlignStartConstraint;
            case BNDockAlignmentEnd: return self.horizontalAlignEndConstraint;
            case BNDockAlignmentCenter:
            default: return self.horizontalAlignCenterConstraint;
        }
    }
    switch (alignment) {
        case BNDockAlignmentStart: return self.verticalAlignStartConstraint;
        case BNDockAlignmentEnd: return self.verticalAlignEndConstraint;
        case BNDockAlignmentCenter:
        default: return self.verticalAlignCenterConstraint;
    }
}

- (void)externalDockExpansionChanged:(NSNotification *)note {
    if (note.object == self) return;
    BOOL expanded = [self dockIsExpanded];
    BOOL capsule = BNCurrentDockCapsuleMode();
    self.dockWidthConstraint.constant = capsule ? 52 : (expanded ? 88 : 60);
    self.contentContainer.transform = CGAffineTransformIdentity;
    [self.dock setExpanded:expanded animated:NO];
    self.forceNextDockLayout = YES;
    [self.view setNeedsLayout];
}

- (void)updateDockLayoutForSize:(CGSize)size animated:(BOOL)animated {
    NSTimeInterval duration = BNAutomationFlag(@"BN_DOCK_SLOW") ? 1.6 : 0.26;
    [self updateDockLayoutForSize:size animated:animated duration:duration damping:1.0];
}

- (void)finishActiveDockTransitionWithoutAnimation {
    self.dockAnimationToken++;
    self.applyingDockLayoutAnimated = NO;
    self.dock.animatingLayoutTransition = NO;
    if (self.draggingDock) {
        self.draggingDock = NO;
        self.dock.dragging = NO;
        self.dock.transform = CGAffineTransformIdentity;
        [self.dockSnapPreview removeFromSuperview];
        self.dockSnapPreview = nil;
        self.dockSnapLabel = nil;
        self.dockDragCenterXConstraint.active = NO;
        self.dockDragCenterYConstraint.active = NO;
        self.dockDragWidthConstraint.active = NO;
        self.dockDragHeightConstraint.active = NO;
        self.hasAppliedDockMode = NO;
    }
    if (self.quickScrubbingDock) {
        self.quickScrubbingDock = NO;
    }
    [self.dock finishCapsuleTransition];
}

- (void)updateDockLayoutForSize:(CGSize)size animated:(BOOL)animated duration:(NSTimeInterval)duration damping:(CGFloat)damping {
    if (size.width <= 0 || size.height <= 0 || self.draggingDock || self.quickScrubbingDock) return;
    UIEdgeInsets safe = BNRuntimeSafeAreaInsets(self.view);
    CGFloat vTop = MAX(20.0, safe.top + 14.0);
    CGFloat vBottom = MAX(20.0, safe.bottom + 14.0);
    self.contentTopConstraint.constant = safe.top;
    self.topDockTopConstraint.constant = MAX(12.0, safe.top + 8.0);
    self.bottomDockBottomConstraint.constant = -MAX(12.0, safe.bottom + 10.0);
    self.verticalDockTopMinConstraint.constant = vTop;
    self.verticalDockBottomMaxConstraint.constant = -vBottom;
    self.verticalAlignStartConstraint.constant = vTop;
    self.verticalAlignEndConstraint.constant = -vBottom;

    BNDockLayoutMode nextMode = [self resolvedDockModeForSize:size];
    BNDockAlignment nextAlignment = BNCurrentDockAlignment();
    BOOL expanded = [self dockIsExpanded];
    BOOL capsule = BNCurrentDockCapsuleMode();
    BOOL horizontalMode = (nextMode == BNDockLayoutModeTopFloating || nextMode == BNDockLayoutModeBottomFloating);
    BOOL verticalRail = !horizontalMode;
    BOOL nextEdgeHidden = (verticalRail && BNCurrentDockEdgeHidden());

    CGFloat targetWidth = capsule ? 52.0 : (expanded ? 88.0 : 60.0);
    CGFloat targetHorizWidth = capsule ? 224.0 : 600.0;
    CGFloat targetHorizHeight = capsule ? 52.0 : 58.0;
    CGFloat targetLeftLeading = nextEdgeHidden ? -(targetWidth - 16.0) : 12.0;
    CGFloat targetRightTrailing = nextEdgeHidden ? (targetWidth - 16.0) : -12.0;

    // Dock floats as a blurred overlay over full-width content across all 4 edges & states.
    CGFloat nextLeading = 0.0;
    CGFloat nextTrailing = 0.0;

    BOOL force = self.forceNextDockLayout;
    self.forceNextDockLayout = NO;
    BOOL hadApplied = self.hasAppliedDockMode;
    BOOL modeChanged = (!hadApplied || self.activeDockMode != nextMode);
    BOOL alignChanged = (!hadApplied || self.activeDockAlignment != nextAlignment);
    BOOL capsuleChanged = (self.dock.isCapsuleMode != capsule);
    BOOL edgeHiddenChanged = (self.dock.isEdgeHidden != nextEdgeHidden);
    NSInteger wantDensity = (horizontalMode && !capsule) ? ((size.width <= 0.0 || size.width >= 500.0) ? 1 : 0) : -1;
    BOOL densityChanged = (horizontalMode && !capsule && self.dock.appliedBottomDensity != wantDensity);
    BOOL widthChanged = fabs(self.dockWidthConstraint.constant - targetWidth) > 0.5 ||
                        fabs(self.topDockWidthConstraint.constant - targetHorizWidth) > 0.5;
    BOOL insetChanged = (fabs(self.contentLeadingConstraint.constant - nextLeading) > 0.5 ||
                         fabs(self.contentTrailingConstraint.constant - nextTrailing) > 0.5 ||
                         fabs(self.leftDockLeadingConstraint.constant - targetLeftLeading) > 0.5 ||
                         fabs(self.rightDockTrailingConstraint.constant - targetRightTrailing) > 0.5);
    BOOL transformChanged = !CGAffineTransformIsIdentity(self.contentContainer.transform);
    if (!force && !modeChanged && !alignChanged && !capsuleChanged && !edgeHiddenChanged && !widthChanged && !insetChanged && !transformChanged && !densityChanged) {
        if (!self.applyingDockLayoutAnimated) {
            self.dock.animatingLayoutTransition = NO;
        }
        return;
    }

    self.hasAppliedDockMode = YES;
    self.activeDockMode = nextMode;
    self.activeDockAlignment = nextAlignment;

    void (^applyLayoutChanges)(void) = ^{
        self.dockWidthConstraint.constant = targetWidth;
        self.topDockWidthConstraint.constant = targetHorizWidth;
        self.topDockHeightConstraint.constant = targetHorizHeight;
        self.bottomDockWidthConstraint.constant = targetHorizWidth;
        self.bottomDockHeightConstraint.constant = targetHorizHeight;
        self.leftDockLeadingConstraint.constant = targetLeftLeading;
        self.rightDockTrailingConstraint.constant = targetRightTrailing;
        self.dock.preferredDensityContainerWidth = size.width;

        if (!hadApplied || modeChanged) {
            [NSLayoutConstraint deactivateConstraints:self.leftDockConstraints];
            [NSLayoutConstraint deactivateConstraints:self.rightDockConstraints];
            [NSLayoutConstraint deactivateConstraints:self.topDockConstraints];
            [NSLayoutConstraint deactivateConstraints:self.bottomDockConstraints];
            switch (nextMode) {
                case BNDockLayoutModeRightRail:
                    [NSLayoutConstraint activateConstraints:self.rightDockConstraints];
                    break;
                case BNDockLayoutModeTopFloating:
                    [NSLayoutConstraint activateConstraints:self.topDockConstraints];
                    break;
                case BNDockLayoutModeBottomFloating:
                    [NSLayoutConstraint activateConstraints:self.bottomDockConstraints];
                    break;
                case BNDockLayoutModeLeftRail:
                default:
                    [NSLayoutConstraint activateConstraints:self.leftDockConstraints];
                    break;
            }
        }

        if (!hadApplied || modeChanged || alignChanged) {
            if (self.activeDockAlignConstraint) {
                self.activeDockAlignConstraint.active = NO;
            }
            NSLayoutConstraint *nextAlign = [self alignmentConstraintForDockMode:nextMode alignment:nextAlignment];
            nextAlign.active = YES;
            self.activeDockAlignConstraint = nextAlign;
        }

        [self.dock applyLayoutMode:nextMode capsuleModeForAnimation:capsule];
        if (horizontalMode && !capsule) {
            [self.dock updateHorizontalDensityForWidth:size.width];
        }
        [self.dock setEdgeHidden:nextEdgeHidden animated:NO];
        self.contentLeadingConstraint.constant = nextLeading;
        self.contentTrailingConstraint.constant = nextTrailing;
        self.contentContainer.transform = CGAffineTransformIdentity;
    };

    if (self.view.subviews.lastObject != self.dock) {
        [self.view bringSubviewToFront:self.dock];
    }

    if (animated && ![BNTheme sharedTheme].reduceMotion) {
        NSUInteger token = ++self.dockAnimationToken;
        self.applyingDockLayoutAnimated = YES;
        self.dock.animatingLayoutTransition = YES;
        [UIView performWithoutAnimation:^{
            if (capsuleChanged) {
                [self.dock prepareCapsuleTransitionTo:capsule];
            }
        }];
        [UIView animateWithDuration:duration
                              delay:0
             usingSpringWithDamping:damping
              initialSpringVelocity:0.0
                            options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            applyLayoutChanges();
            [self.view layoutIfNeeded];
        } completion:^(BOOL finished) {
            (void)finished;
            if (token != self.dockAnimationToken) return;
            self.applyingDockLayoutAnimated = NO;
            [self.dock finishCapsuleTransition];
        }];
    } else {
        [UIView performWithoutAnimation:^{
            self.dockAnimationToken++;
            self.applyingDockLayoutAnimated = NO;
            self.dock.animatingLayoutTransition = NO;
            applyLayoutChanges();
            [self.dock finishCapsuleTransition];
            [self.view setNeedsLayout];
            if (self.view.window != nil) {
                [self.view layoutIfNeeded];
            }
        }];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.draggingDock || self.quickScrubbingDock || self.dock.animatingLayoutTransition) return;
    BNDockLayoutMode prevMode = self.activeDockMode;
    [self updateDockLayoutForSize:self.view.bounds.size animated:NO];
    BOOL changedMode = (prevMode != self.activeDockMode);
    CGSize boundsSize = self.contentContainer.bounds.size;
    if (changedMode || !CGSizeEqualToSize(boundsSize, self.lastContentBoundsSize)) {
        self.lastContentBoundsSize = boundsSize;
        if (self.currentPage.view.superview == self.contentContainer &&
            CGAffineTransformIsIdentity(self.currentPage.view.transform)) {
            self.currentPage.view.frame = self.contentContainer.bounds;
        }
    }
    [self.dock refreshStaticGlassBackdrop];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    void (^applySyncForSize)(CGSize) = ^(CGSize targetSize) {
        [UIView performWithoutAnimation:^{
            [self finishActiveDockTransitionWithoutAnimation];
            self.forceNextDockLayout = YES;
            [self updateDockLayoutForSize:targetSize animated:NO];
            [self.view layoutIfNeeded];
            [self.dock syncChromeBackdropAfterSizeTransition];
            if (self.currentPage.view.superview == self.contentContainer &&
                CGAffineTransformIsIdentity(self.currentPage.view.transform)) {
                self.currentPage.view.frame = self.contentContainer.bounds;
            }
        }];
    };
    if (!coordinator) {
        applySyncForSize(size);
        return;
    }
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        applySyncForSize(size);
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        applySyncForSize(self.view.bounds.size);
    }];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.openingVideo = NO;
}

- (void)maybeCheckForAppUpdate {
    if (self.didScheduleUpdateCheck) return;
    self.didScheduleUpdateCheck = YES;
#if BN_AUTOMATION
    if (BNAutomationFlag(@"BN_QA_UPDATE_CHECK")) {
        [[BNUpdateChecker sharedChecker] runSelfTestIfNeeded];
        return;
    }
    if (BNAutomationValue(@"BN_OPEN_BVID").length > 0 ||
        BNAutomationValue(@"BN_AUTO_SECTION").length > 0 ||
        BNAutomationValue(@"BN_OPEN_TARGET").length > 0 ||
        BNAutomationValue(@"BN_SCROLL_PERF").length > 0 ||
        BNAutomationFlag(@"BN_DOCK_CAPSULE_ANIM_TEST")) {
        return;
    }
#endif
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.view.window) return;
        [[BNUpdateChecker sharedChecker] checkForUpdatesInteractive:NO fromViewController:self];
    });
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    self.openingVideo = NO;
    [self maybePromptSessionExpired];
    [self maybeCheckForAppUpdate];
    if (self.didRunLaunchOverrides) return;
    self.didRunLaunchOverrides = YES;
    NSString *autoSection = BNAutomationAction(@"BN_AUTO_SECTION");
    NSString *autoTheme = BNAutomationAction(@"BN_AUTO_THEME");
    NSString *autoDock = BNAutomationAction(@"BN_AUTO_DOCK");
    NSString *openBvid = BNAutomationAction(@"BN_OPEN_BVID");
    NSString *showLogin = BNAutomationAction(@"BN_SHOW_LOGIN");
    __weak typeof(self) weakSelf = self;
    if (showLogin.length) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            BNPresentAccountPanel(weakSelf, nil);
        });
    }
    if (openBvid.length) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            BNVideo *video = [[BNVideo alloc] initWithDictionary:@{@"bvid": openBvid, @"title": @""}];
            [weakSelf openVideo:video];
        });
    }
#if BN_AUTOMATION
    NSString *openTarget = BNAutomationAction(@"BN_OPEN_TARGET");
    if (openTarget.length) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self) [BNLinkRouter openBilibiliTarget:openTarget fromViewController:self];
        });
    }
    if ([BNAutomationAction(@"BN_DOCK_SNAP_TEST") isEqualToString:@"1"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            CGSize sz = self.view.bounds.size;
            struct {
                CGFloat nx, ny;
                BNDockPosition pos;
                BNDockAlignment align;
            } cases[12] = {
                {0.05, 0.15, BNDockPositionLeft, BNDockAlignmentStart},
                {0.05, 0.50, BNDockPositionLeft, BNDockAlignmentCenter},
                {0.05, 0.85, BNDockPositionLeft, BNDockAlignmentEnd},
                {0.95, 0.15, BNDockPositionRight, BNDockAlignmentStart},
                {0.95, 0.50, BNDockPositionRight, BNDockAlignmentCenter},
                {0.95, 0.85, BNDockPositionRight, BNDockAlignmentEnd},
                {0.18, 0.05, BNDockPositionTop, BNDockAlignmentStart},
                {0.50, 0.05, BNDockPositionTop, BNDockAlignmentCenter},
                {0.82, 0.05, BNDockPositionTop, BNDockAlignmentEnd},
                {0.18, 0.95, BNDockPositionBottom, BNDockAlignmentStart},
                {0.50, 0.95, BNDockPositionBottom, BNDockAlignmentCenter},
                {0.82, 0.95, BNDockPositionBottom, BNDockAlignmentEnd},
            };
            int pass = 0;
            for (int i = 0; i < 12; i++) {
                BNDockPosition p = BNDockPositionLeft;
                BNDockAlignment a = BNDockAlignmentCenter;
                [self resolveSnapForPoint:CGPointMake(sz.width * cases[i].nx, sz.height * cases[i].ny)
                                   inSize:sz
                          currentPosition:cases[i].pos
                         currentAlignment:cases[i].align
                                 position:&p
                                alignment:&a];
                if (p == cases[i].pos && a == cases[i].align) pass++;
            }
            struct {
                CGFloat nx, ny;
                BNDockPosition curPos;
            } holdCases[4] = {
                {0.50, 0.50, BNDockPositionLeft},
                {0.45, 0.55, BNDockPositionRight},
                {0.55, 0.45, BNDockPositionTop},
                {0.50, 0.65, BNDockPositionBottom},
            };
            int centerHold = 0;
            for (int i = 0; i < 4; i++) {
                BNDockPosition p = BNDockPositionLeft;
                BNDockAlignment a = BNDockAlignmentCenter;
                [self resolveSnapForPoint:CGPointMake(sz.width * holdCases[i].nx, sz.height * holdCases[i].ny)
                                   inSize:sz
                          currentPosition:holdCases[i].curPos
                         currentAlignment:BNDockAlignmentCenter
                                 position:&p
                                alignment:&a];
                if (p == holdCases[i].curPos) centerHold++;
            }
            BNTrace(@"dock snap_matrix pass=%d total=12 center_hold=%d total=4 size=%.0fx%.0f", pass, centerHold, sz.width, sz.height);
        });
    }
    NSString *scrubDemo = BNAutomationAction(@"BN_DOCK_SCRUB_DEMO");
    if (scrubDemo.length) {
        NSInteger scrubIdx = scrubDemo.integerValue;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self) [self.dock enterQuickScrubDemoAtIndex:scrubIdx];
        });
    }
    if ([BNAutomationAction(@"BN_DOCK_EXPAND_TEST") isEqualToString:@"1"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [self dock:self.dock didToggleCapsuleMode:NO];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) afterSelf = weakSelf;
                if (!afterSelf) return;
                [afterSelf.view layoutIfNeeded];
                BNTrace(@"dock expand_test status_hidden=%d status_w=%.0f dock_w=%.0f dock_h=%.0f corner=%.1f",
                        [afterSelf.dock automationIsStatusHidden] ? 1 : 0,
                        [afterSelf.dock automationStatusWidth],
                        CGRectGetWidth(afterSelf.dock.bounds),
                        CGRectGetHeight(afterSelf.dock.bounds),
                        [afterSelf.dock effectiveDockCornerRadiusForSize:afterSelf.dock.bounds.size]);
            });
        });
    }
    if ([BNAutomationAction(@"BN_DOCK_CAPSULE_ANIM_TEST") isEqualToString:@"1"]) {
        NSTimeInterval midDelay = BNAutomationFlag(@"BN_DOCK_SLOW") ? 0.40 : 0.06;
        NSTimeInterval settleDelay = BNAutomationFlag(@"BN_DOCK_SLOW") ? 2.15 : 0.65;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            if (self.dock.isEdgeHidden) {
                self.committingDockEdgeHidden = YES;
                BNSetDockEdgeHidden(NO);
                self.committingDockEdgeHidden = NO;
            }
            if (self.dock.isCapsuleMode) {
                self.committingDockCapsule = YES;
                BNSetDockCapsuleMode(NO);
                self.committingDockCapsule = NO;
            }
            if (self.dock.isEdgeHidden || self.dock.isCapsuleMode) {
                self.forceNextDockLayout = YES;
                [self updateDockLayoutForSize:self.view.bounds.size animated:NO];
                [self.view layoutIfNeeded];
            }
            dispatch_source_t (^startSampler)(dispatch_block_t) = ^dispatch_source_t(dispatch_block_t onTick) {
                dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
                dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 0), 16 * NSEC_PER_MSEC, 4 * NSEC_PER_MSEC);
                dispatch_source_set_event_handler(timer, onTick);
                dispatch_resume(timer);
                return timer;
            };

            __block BOOL shrinkMinDimMarginOk = YES;
            __block BOOL expandMinDimMarginOk = YES;
            dispatch_source_t shrinkSampler = startSampler(^{
                __strong typeof(weakSelf) s = weakSelf;
                if (s && ![s.dock automationPresentationHasSafeCornerMargin]) {
                    shrinkMinDimMarginOk = NO;
                }
            });
            [self dock:self.dock didToggleCapsuleMode:YES];

            __block BOOL shrinkZ1 = NO;
            __block BOOL shrinkCornerAnim = NO;
            __block BOOL shrinkBoundsAnim = NO;
            __block BOOL shrinkShadowAnim = NO;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(midDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) midSelf = weakSelf;
                if (!midSelf) return;
                shrinkZ1 = (midSelf.view.subviews.lastObject == midSelf.dock);
                shrinkCornerAnim = [midSelf.dock automationHasChromeCornerAnimation];
                shrinkBoundsAnim = ([midSelf.dock automationHasChromeBoundsAnimation] ||
                                    [midSelf.dock.layer animationForKey:@"bounds.size"] != nil ||
                                    [midSelf.dock.layer animationForKey:@"bounds"] != nil);
                shrinkShadowAnim = [midSelf.dock automationHasShadowPathAnimation];
            });

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(settleDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                dispatch_source_cancel(shrinkSampler);
                __strong typeof(weakSelf) midAfter = weakSelf;
                if (!midAfter) return;
                if (![midAfter.dock automationPresentationHasSafeCornerMargin]) {
                    shrinkMinDimMarginOk = NO;
                }
                BOOL shrinkOk = (midAfter.dock.isCapsuleMode &&
                                 !midAfter.dock.animatingLayoutTransition &&
                                 [midAfter.dock automationAreCapsuleHiddenViewsSettledHidden] &&
                                 shrinkBoundsAnim &&
                                 (midAfter.view.subviews.lastObject == midAfter.dock));
                dispatch_source_t expandSampler = startSampler(^{
                    __strong typeof(weakSelf) s = weakSelf;
                    if (s && ![s.dock automationPresentationHasSafeCornerMargin]) {
                        expandMinDimMarginOk = NO;
                    }
                });
                [midAfter dock:midAfter.dock didToggleCapsuleMode:NO];

                __block BOOL expandZ1 = NO;
                __block BOOL expandCornerAnim = NO;
                __block BOOL expandBoundsAnim = NO;
                __block BOOL expandShadowAnim = NO;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(midDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) expMid = weakSelf;
                    if (!expMid) return;
                    expandZ1 = (expMid.view.subviews.lastObject == expMid.dock);
                    expandCornerAnim = [expMid.dock automationHasChromeCornerAnimation];
                    expandBoundsAnim = ([expMid.dock automationHasChromeBoundsAnimation] ||
                                        [expMid.dock.layer animationForKey:@"bounds.size"] != nil ||
                                        [expMid.dock.layer animationForKey:@"bounds"] != nil);
                    expandShadowAnim = [expMid.dock automationHasShadowPathAnimation];
                });

                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(settleDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    dispatch_source_cancel(expandSampler);
                    __strong typeof(weakSelf) endSelf = weakSelf;
                    if (!endSelf) return;
                    if (![endSelf.dock automationPresentationHasSafeCornerMargin]) {
                        expandMinDimMarginOk = NO;
                    }
                    BOOL expandOk = (!endSelf.dock.isCapsuleMode &&
                                     !endSelf.dock.animatingLayoutTransition &&
                                     [endSelf.dock automationAreExpandedViewsSettledVisible] &&
                                     expandBoundsAnim &&
                                     (endSelf.view.subviews.lastObject == endSelf.dock));
                    BOOL cornerStable = (!shrinkCornerAnim && !expandCornerAnim);
                    BOOL shadowAnim = (shrinkShadowAnim && expandShadowAnim);
                    BOOL zStable = (shrinkZ1 && expandZ1 && (endSelf.view.subviews.lastObject == endSelf.dock));
                    BOOL singleBlur = [endSelf.dock automationIsSingleEngineLiveBlur];
                    BOOL blurMatched = [endSelf.dock automationHasMatchingBlurFrame];
                    BOOL minDimMarginOk = (shrinkMinDimMarginOk && expandMinDimMarginOk);
                    BOOL allPass = (shrinkOk && expandOk && cornerStable && shadowAnim && zStable &&
                                    singleBlur && blurMatched && minDimMarginOk);
                    BNTrace(@"dock capsule_anim_test shrink_ok=%d expand_ok=%d corner_stable=%d shadow_anim=%d z_stable=%d single_blur=%d blur_matched=%d min_dim_margin_ok=%d ALL_PASS=%d",
                            shrinkOk ? 1 : 0,
                            expandOk ? 1 : 0,
                            cornerStable ? 1 : 0,
                            shadowAnim ? 1 : 0,
                            zStable ? 1 : 0,
                            singleBlur ? 1 : 0,
                            blurMatched ? 1 : 0,
                            minDimMarginOk ? 1 : 0,
                            allPass ? 1 : 0);
                });
            });
        });
    }
    if ([BNAutomationAction(@"BN_DOCK_SPLITVIEW_TEST") isEqualToString:@"1"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self) [self runDockSplitViewShrinkTest];
        });
    }
#endif
    if (autoSection.length) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf showSection:autoSection animated:YES];
        });
    }
    if (autoTheme.length) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            BOOL dark = [autoTheme isEqualToString:@"toggle"] ? ![BNTheme sharedTheme].isDark : [autoTheme isEqualToString:@"dark"];
            bili_state_set_theme_dark(dark ? 1 : 0);
            [[BNTheme sharedTheme] setDark:dark notify:YES];
        });
    }
    if (autoDock.length) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf setDockExpanded:[autoDock isEqualToString:@"expanded"] animated:YES];
        });
    }
    if ([BNAutomationAction(@"BN_DOCK_CYCLE") isEqualToString:@"1"]) {
        NSArray<NSString *> *sequence = @[@"home", @"popular", @"dynamic", @"search", @"me"];
        for (NSInteger index = 0; index < (NSInteger)sequence.count; index++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((1.6 + index * 1.8) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf showSection:sequence[index] animated:YES];
            });
        }
    }
}

#if BN_AUTOMATION
- (void)executeSplitViewTestSteps:(NSArray<void (^)(dispatch_block_t)> *)steps
                            index:(NSUInteger)index
                       completion:(dispatch_block_t)completion {
    if (index >= steps.count) {
        if (completion) completion();
        return;
    }
    __weak typeof(self) weakSelf = self;
    void (^step)(dispatch_block_t) = steps[index];
    step(^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self executeSplitViewTestSteps:steps index:index + 1 completion:completion];
    });
}

- (void)runDockSplitViewShrinkTest {
    UIWindow *win = self.view.window;
    if (!win) return;
    BNDockPosition origPos = BNCurrentDockPosition();
    BNDockAlignment origAlign = BNCurrentDockAlignment();
    BOOL origCapsule = BNCurrentDockCapsuleMode();
    BOOL origEdgeHidden = BNCurrentDockEdgeHidden();
    CGRect origBounds = win.bounds;
    CGPoint origCenter = win.center;
    NSTimeInterval animSettle = BNAutomationFlag(@"BN_DOCK_SLOW") ? 2.05 : 0.62;

    __block BOOL rightOk = YES;
    __block BOOL bottomOk = YES;
    __block BOOL transitionsOk = YES;
    __block BOOL densityOk = YES;
    __block BOOL blurSyncOk = YES;
    __block BOOL layoutOk = YES;

    __weak typeof(self) weakSelf = self;
    void (^simulateSize)(CGSize, dispatch_block_t) = ^(CGSize sz, dispatch_block_t done) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.view.window) { if (done) done(); return; }
        UIWindow *w = self.view.window;
        BNSplitViewTestCoordinator *coord = [BNSplitViewTestCoordinator new];
        coord.container = w;
        coord.duration = 0.08;
        [self viewWillTransitionToSize:sz withTransitionCoordinator:coord];
        [UIView animateWithDuration:0.08 animations:^{
            w.bounds = CGRectMake(0.0, 0.0, sz.width, sz.height);
            [w layoutIfNeeded];
            if (coord.animationBlock) coord.animationBlock(coord);
        } completion:^(BOOL finished) {
            (void)finished;
            if (coord.completionBlock) coord.completionBlock(coord);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (done) done();
            });
        }];
    };

    BOOL (^verifyState)(NSString *, BNDockLayoutMode, NSInteger, BOOL, BOOL) = ^BOOL(NSString *tag, BNDockLayoutMode expectedMode, NSInteger expectedDensity, BOOL expectedCapsule, BOOL expectedStatusHidden) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return NO;
        [self.view layoutIfNeeded];
        [self.dock layoutIfNeeded];
        BOOL modeMatch = (self.dock.layoutMode == expectedMode);
        BOOL capMatch = (self.dock.isCapsuleMode == expectedCapsule);
        BOOL densMatch = (self.dock.appliedBottomDensity == expectedDensity);
        BOOL statusMatch = ([self.dock automationIsStatusHidden] == expectedStatusHidden);
        BOOL blurMatch = [self.dock automationHasMatchingBlurFrame] && [self.dock automationIsSingleEngineLiveBlur];
        BOOL clipMatch = [self.dock automationChromeClipsToBounds];
        BOOL nonOverlap = [self.dock automationHasNonOverlappingVisibleStackItems];
        BOOL noStale = ![self.dock automationHasStaleBackdropOrChromeAnimations];
        BOOL noAmbig = (!self.dock.hasAmbiguousLayout && !self.view.hasAmbiguousLayout);
        BOOL settledViews = expectedCapsule
            ? [self.dock automationAreCapsuleHiddenViewsSettledHidden]
            : [self.dock automationAreExpandedViewsSettledVisible];
        BOOL contained = CGRectContainsRect(CGRectInset(self.view.bounds, -1.0, -1.0), self.dock.frame);

        if (!modeMatch || !capMatch || !contained) transitionsOk = NO;
        if (!densMatch || !statusMatch) densityOk = NO;
        if (!blurMatch || !clipMatch || !noStale) blurSyncOk = NO;
        if (!nonOverlap || !noAmbig || !settledViews) layoutOk = NO;

        BOOL ok = (modeMatch && capMatch && densMatch && statusMatch && blurMatch && clipMatch && nonOverlap && noStale && noAmbig && settledViews && contained);
        if (!ok) {
            BNTrace(@"dock splitview_step_fail tag=%@ mode=%ld/%ld cap=%d/%d dens=%ld/%ld status=%d/%d blur=%d clip=%d nonoverlap=%d stale=%d ambig=%d settled=%d contained=%d dock=%@",
                    tag,
                    (long)self.dock.layoutMode, (long)expectedMode,
                    self.dock.isCapsuleMode ? 1 : 0, expectedCapsule ? 1 : 0,
                    (long)self.dock.appliedBottomDensity, (long)expectedDensity,
                    [self.dock automationIsStatusHidden] ? 1 : 0, expectedStatusHidden ? 1 : 0,
                    blurMatch ? 1 : 0, clipMatch ? 1 : 0, nonOverlap ? 1 : 0,
                    noStale ? 1 : 0, noAmbig ? 1 : 0, settledViews ? 1 : 0, contained ? 1 : 0,
                    NSStringFromCGRect(self.dock.frame));
        }
        return ok;
    };

    NSMutableArray<void (^)(dispatch_block_t)> *steps = [NSMutableArray array];
    NSArray<NSNumber *> *positions = @[@(BNDockPositionRight), @(BNDockPositionBottom)];
    for (NSNumber *posNum in positions) {
        BNDockPosition edgePos = (BNDockPosition)posNum.integerValue;
        BOOL isRight = (edgePos == BNDockPositionRight);
        NSString *edgeTag = isRight ? @"right" : @"bottom";
        BNDockLayoutMode fullMode = isRight ? BNDockLayoutModeRightRail : BNDockLayoutModeBottomFloating;
        NSInteger fullDensity = isRight ? -1 : 1;

        [steps addObject:^(dispatch_block_t done) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) { done(); return; }
            self.committingDockEdgeHidden = YES;
            BNSetDockEdgeHidden(NO);
            self.committingDockEdgeHidden = NO;
            self.committingDockCapsule = YES;
            BNSetDockCapsuleMode(NO);
            self.committingDockCapsule = NO;
            self.committingDockDrag = YES;
            BNSetDockPositionAndAlignment(edgePos, BNDockAlignmentCenter);
            self.committingDockDrag = NO;
            simulateSize(CGSizeMake(1112.0, 834.0), ^{
                BOOL ok = verifyState([NSString stringWithFormat:@"%@_full_init", edgeTag], fullMode, fullDensity, NO, NO);
                if (isRight) rightOk = rightOk && ok; else bottomOk = bottomOk && ok;
                done();
            });
        }];

        NSArray<NSDictionary<NSString *, NSNumber *> *> *phases = @[
            @{@"w": @1112, @"h": @834, @"mode": @(fullMode), @"dens": @(fullDensity), @"sh": @NO},
            @{@"w": @507,  @"h": @834, @"mode": @(BNDockLayoutModeBottomFloating), @"dens": @1, @"sh": @NO},
            @{@"w": @320,  @"h": @834, @"mode": @(BNDockLayoutModeBottomFloating), @"dens": @0, @"sh": @YES},
        ];
        for (NSDictionary<NSString *, NSNumber *> *phase in phases) {
            CGSize sz = CGSizeMake(phase[@"w"].doubleValue, phase[@"h"].doubleValue);
            BNDockLayoutMode expMode = (BNDockLayoutMode)phase[@"mode"].integerValue;
            NSInteger expDens = phase[@"dens"].integerValue;
            BOOL expStatusHidden = phase[@"sh"].boolValue;

            [steps addObject:^(dispatch_block_t done) {
                simulateSize(sz, ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self) { done(); return; }
                    BOOL ok = verifyState([NSString stringWithFormat:@"%@_%.0fx%.0f_open", edgeTag, sz.width, sz.height],
                                          expMode, expDens, NO, expStatusHidden);
                    if (isRight) rightOk = rightOk && ok; else bottomOk = bottomOk && ok;
                    [self dock:self.dock didToggleCapsuleMode:YES];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(animSettle * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        BOOL capOk = verifyState([NSString stringWithFormat:@"%@_%.0fx%.0f_shrink", edgeTag, sz.width, sz.height],
                                                 expMode, -1, YES, YES);
                        if (isRight) rightOk = rightOk && capOk; else bottomOk = bottomOk && capOk;
                        [self dock:self.dock didToggleCapsuleMode:NO];
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(animSettle * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            BOOL expOk = verifyState([NSString stringWithFormat:@"%@_%.0fx%.0f_expand", edgeTag, sz.width, sz.height],
                                                     expMode, expDens, NO, expStatusHidden);
                            if (isRight) rightOk = rightOk && expOk; else bottomOk = bottomOk && expOk;
                            done();
                        });
                    });
                });
            }];
        }

        [steps addObject:^(dispatch_block_t done) {
            simulateSize(CGSizeMake(1112.0, 834.0), ^{
                BOOL ok = verifyState([NSString stringWithFormat:@"%@_full_restore", edgeTag], fullMode, fullDensity, NO, NO);
                if (isRight) rightOk = rightOk && ok; else bottomOk = bottomOk && ok;
                done();
            });
        }];
    }

    [self executeSplitViewTestSteps:steps index:0 completion:^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        UIWindow *w = self.view.window;
        self.committingDockDrag = YES;
        BNSetDockPositionAndAlignment(origPos, origAlign);
        self.committingDockDrag = NO;
        self.committingDockCapsule = YES;
        BNSetDockCapsuleMode(origCapsule);
        self.committingDockCapsule = NO;
        self.committingDockEdgeHidden = YES;
        BNSetDockEdgeHidden(origEdgeHidden);
        self.committingDockEdgeHidden = NO;
        if (w) {
            [UIView performWithoutAnimation:^{
                w.bounds = origBounds;
                w.center = origCenter;
                [w layoutIfNeeded];
                [self finishActiveDockTransitionWithoutAnimation];
                self.forceNextDockLayout = YES;
                [self updateDockLayoutForSize:origBounds.size animated:NO];
                [self.view layoutIfNeeded];
                [self.dock syncChromeBackdropAfterSizeTransition];
            }];
        }
        BOOL finalSingleBlur = [self.dock automationIsSingleEngineLiveBlur];
        BOOL finalBlurMatch = [self.dock automationHasMatchingBlurFrame];
        BOOL finalNoStale = ![self.dock automationHasStaleBackdropOrChromeAnimations];
        if (!finalSingleBlur || !finalBlurMatch || !finalNoStale) blurSyncOk = NO;
        BOOL allPass = (transitionsOk && rightOk && bottomOk && densityOk && blurSyncOk && layoutOk);
        BNTrace(@"dock splitview_shrink_test transitions_ok=%d right_ok=%d bottom_ok=%d density_ok=%d blur_sync_ok=%d layout_ok=%d single_blur=%d blur_matched=%d ALL_PASS=%d",
                transitionsOk ? 1 : 0,
                rightOk ? 1 : 0,
                bottomOk ? 1 : 0,
                densityOk ? 1 : 0,
                blurSyncOk ? 1 : 0,
                layoutOk ? 1 : 0,
                finalSingleBlur ? 1 : 0,
                finalBlurMatch ? 1 : 0,
                allPass ? 1 : 0);
    }];
}
#endif

- (void)themeChanged:(NSNotification *)note {
    [self applyTheme];
}

- (void)backgroundChanged:(NSNotification *)note {
    [self applyTheme];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BNBackgroundMode bgMode = [BNBackgroundManager sharedManager].mode;
    if (self.hasAppliedTheme &&
        self.appliedThemeDark == theme.isDark &&
        self.appliedBgMode == bgMode) {
        return;
    }
#if BN_AUTOMATION
    CFTimeInterval t0 = CACurrentMediaTime();
#endif
    self.hasAppliedTheme = YES;
    self.appliedThemeDark = theme.isDark;
    self.appliedBgMode = bgMode;
    self.view.backgroundColor = [theme color:BNColorRoleBackground];
    self.contentContainer.backgroundColor = UIColor.clearColor;
    [self.dock applyTheme];
#if BN_AUTOMATION
    self.qaLastApplyThemeMs = (CACurrentMediaTime() - t0) * 1000.0;
#endif
}

#pragma mark - Sections

- (UIViewController *)pageForSection:(NSString *)section {
    UIViewController *cached = self.pages[section];
    if (cached) return cached;

    UIViewController *page = nil;
    if ([section isEqualToString:@"home"]) {
        BNHomeViewController *home = [[BNHomeViewController alloc] initWithMode:BNHomeModeRecommend];
        __weak typeof(self) weakSelf = self;
        home.videoSelectionHandler = ^(BNVideo *video) { [weakSelf openVideo:video]; };
        page = home;
    } else if ([section isEqualToString:@"popular"]) {
        BNHomeViewController *popular = [[BNHomeViewController alloc] initWithMode:BNHomeModePopular];
        __weak typeof(self) weakSelf = self;
        popular.videoSelectionHandler = ^(BNVideo *video) { [weakSelf openVideo:video]; };
        page = popular;
    } else if ([section isEqualToString:@"dynamic"]) {
        BNDynamicViewController *dynamic = [BNDynamicViewController new];
        __weak typeof(self) weakSelf = self;
        dynamic.videoSelectionHandler = ^(BNVideo *video) { [weakSelf openVideo:video]; };
        page = dynamic;
    } else if ([section isEqualToString:@"search"]) {
        BNSearchViewController *search = [BNSearchViewController new];
        __weak typeof(self) weakSelf = self;
        search.videoSelectionHandler = ^(BNVideo *video) { [weakSelf openVideo:video]; };
        page = search;
    } else if ([section isEqualToString:@"me"]) {
        BNMeViewController *me = [BNMeViewController new];
        __weak typeof(self) weakSelf = self;
        me.videoSelectionHandler = ^(BNVideo *video) { [weakSelf openVideo:video]; };
        me.sectionHandler = ^(NSString *target) { [weakSelf showSection:target animated:YES]; };
        page = me;
    } else if ([section isEqualToString:@"settings"]) {
        BNSettingsViewController *settings = [BNSettingsViewController new];
        __weak typeof(self) weakSelf = self;
        settings.dockExpansionHandler = ^(BOOL expanded) { [weakSelf setDockExpanded:expanded animated:YES]; };
        settings.exitHandler = ^{ [weakSelf showSection:@"me" animated:YES]; };
        page = settings;
    }
    if (page) self.pages[section] = page;
    return page;
}

- (NSInteger)orderIndexForSection:(NSString *)section {
    static NSArray<NSString *> *order = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        order = @[@"home", @"popular", @"dynamic", @"search", @"me", @"settings"];
    });
    NSUInteger index = [order indexOfObject:section ?: @""];
    return index == NSNotFound ? 0 : (NSInteger)index;
}

- (void)showSection:(NSString *)section animated:(BOOL)animated {
    if (bili_state_select_section(section.UTF8String) != 0) return;
    UIViewController *page = [self pageForSection:section];
    if (!page) return;
    if (self.currentPage == page) {
        if ([section isEqualToString:@"home"]) {
            return;
        }
        if ([page respondsToSelector:@selector(scrollToTop)]) [(id)page scrollToTop];
        return;
    }
    UIViewController *oldPage = self.currentPage;
    NSString *oldSection = self.currentSection;
    NSUInteger transitionToken = ++self.pageTransitionToken;
    if (page.parentViewController != self) {
        [self addChildViewController:page];
    }
    [page.view.layer removeAllAnimations];
    page.view.transform = CGAffineTransformIdentity;
    page.view.frame = self.contentContainer.bounds;
    page.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.currentPage = page;
    self.currentSection = section;
    self.dock.selectedSection = section;
    if (![section isEqualToString:@"settings"]) {
        [[NSUserDefaults standardUserDefaults] setObject:section forKey:@"BNLastSection"];
    }

    if ([page respondsToSelector:@selector(applyTheme)]) {
        [(id)page applyTheme];
    }
    [self setNeedsStatusBarAppearanceUpdate];

    if (!oldPage) {
        page.view.alpha = 1.0;
        page.view.transform = CGAffineTransformIdentity;
        [self.contentContainer addSubview:page.view];
        [page didMoveToParentViewController:self];
        return;
    }

    if (!animated || [BNTheme sharedTheme].reduceMotion) {
        page.view.alpha = 1.0;
        page.view.transform = CGAffineTransformIdentity;
        [self.contentContainer addSubview:page.view];
        [page didMoveToParentViewController:self];
        if (oldPage != self.currentPage) {
            oldPage.view.transform = CGAffineTransformIdentity;
            oldPage.view.alpha = 1.0;
            [oldPage willMoveToParentViewController:nil];
            [oldPage.view removeFromSuperview];
            [oldPage removeFromParentViewController];
        }
        return;
    }

    NSInteger oldIndex = [self orderIndexForSection:oldSection];
    NSInteger newIndex = [self orderIndexForSection:section];
    CGFloat dir = (newIndex >= oldIndex) ? 1.0 : -1.0;
    BOOL horizontalDock = (self.activeDockMode == BNDockLayoutModeTopFloating || self.activeDockMode == BNDockLayoutModeBottomFloating);
    CGAffineTransform enterTransform = horizontalDock
        ? CGAffineTransformConcat(CGAffineTransformMakeScale(0.975, 0.975), CGAffineTransformMakeTranslation(40.0 * dir, 0.0))
        : CGAffineTransformConcat(CGAffineTransformMakeScale(0.975, 0.975), CGAffineTransformMakeTranslation(0.0, 36.0 * dir));
    CGAffineTransform exitTransform = horizontalDock
        ? CGAffineTransformConcat(CGAffineTransformMakeScale(0.985, 0.985), CGAffineTransformMakeTranslation(-26.0 * dir, 0.0))
        : CGAffineTransformConcat(CGAffineTransformMakeScale(0.985, 0.985), CGAffineTransformMakeTranslation(0.0, -24.0 * dir));

    [self.contentContainer addSubview:page.view];
    [page.view layoutIfNeeded];
    page.view.alpha = 0.0;
    page.view.transform = enterTransform;

    [UIView animateWithDuration:0.38
                          delay:0
         usingSpringWithDamping:0.92
          initialSpringVelocity:0.15
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        page.view.alpha = 1.0;
        page.view.transform = CGAffineTransformIdentity;
        oldPage.view.alpha = 0.0;
        oldPage.view.transform = exitTransform;
    } completion:^(BOOL finished) {
        (void)finished;
        if (oldPage != self.currentPage) {
            oldPage.view.transform = CGAffineTransformIdentity;
            oldPage.view.alpha = 1.0;
            [oldPage willMoveToParentViewController:nil];
            [oldPage.view removeFromSuperview];
            [oldPage removeFromParentViewController];
        }
        if (transitionToken == self.pageTransitionToken && page == self.currentPage && page.parentViewController == self) {
            [page didMoveToParentViewController:self];
        }
    }];
}

#pragma mark - Dock

- (void)dock:(BNDockView *)dock didSelectSection:(NSString *)section {
    [self showSection:section animated:YES];
}

- (void)dock:(BNDockView *)dock didDoubleTapSection:(NSString *)section {
    (void)dock;
    if ([section isEqualToString:@"home"]) {
        UIViewController *page = self.pages[@"home"];
        if (page == self.currentPage && [page isKindOfClass:[BNHomeViewController class]]) {
            [(BNHomeViewController *)page scrollToTopAndRefresh];
        }
    }
}

- (void)dockDidToggleTheme:(BNDockView *)dock {
    (void)dock;
    BOOL dark = ![BNTheme sharedTheme].isDark;
    bili_state_set_theme_dark(dark ? 1 : 0);
    [[BNTheme sharedTheme] setDark:dark notify:YES];
}

- (void)dockDidToggleCompact:(BNDockView *)dock {
    (void)dock;
    [self setDockExpanded:![self dockIsExpanded] animated:YES];
}

- (void)dock:(BNDockView *)dock didSetExpanded:(BOOL)expanded {
    (void)dock;
    [self setDockExpanded:expanded animated:YES];
}

- (void)dock:(BNDockView *)dock didToggleCapsuleMode:(BOOL)capsuleMode {
    (void)dock;
    [self.view layoutIfNeeded];
    self.committingDockCapsule = YES;
    BNSetDockCapsuleMode(capsuleMode);
    self.committingDockCapsule = NO;
    self.forceNextDockLayout = YES;
    BOOL animated = ![BNTheme sharedTheme].reduceMotion && self.view.window != nil;
    [self updateDockLayoutForSize:self.view.bounds.size animated:animated];
    BNTrace(@"dock capsule_toggle capsule=%d mode=%ld", capsuleMode ? 1 : 0, (long)self.activeDockMode);
}

- (void)dock:(BNDockView *)dock didToggleEdgeHidden:(BOOL)edgeHidden {
    (void)dock;
    [self.view layoutIfNeeded];
    self.committingDockEdgeHidden = YES;
    BNSetDockEdgeHidden(edgeHidden);
    self.committingDockEdgeHidden = NO;
    self.forceNextDockLayout = YES;
    BOOL animated = ![BNTheme sharedTheme].reduceMotion && self.view.window != nil;
    [self updateDockLayoutForSize:self.view.bounds.size animated:animated];
    BNTrace(@"dock edge_hidden=%d mode=%ld", edgeHidden ? 1 : 0, (long)self.activeDockMode);
}

- (void)dockDidBeginQuickScrub:(BNDockView *)dock {
    (void)dock;
    self.quickScrubbingDock = YES;
    if (self.view.subviews.lastObject != self.dock) {
        [self.view bringSubviewToFront:self.dock];
    }
    void (^updates)(void) = ^{
        self.dockWidthConstraint.constant = 60.0;
        self.leftDockLeadingConstraint.constant = 12.0;
        self.rightDockTrailingConstraint.constant = -12.0;
        self.contentLeadingConstraint.constant = 0.0;
        self.contentTrailingConstraint.constant = 0.0;
        self.contentContainer.transform = CGAffineTransformIdentity;
        [self.view layoutIfNeeded];
    };
    if (![BNTheme sharedTheme].reduceMotion && self.view.window != nil) {
        NSUInteger token = ++self.dockAnimationToken;
        self.applyingDockLayoutAnimated = YES;
        self.dock.animatingLayoutTransition = YES;
        [UIView animateWithDuration:0.24
                              delay:0
             usingSpringWithDamping:1.0
              initialSpringVelocity:0.0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            updates();
        } completion:^(BOOL finished) {
            (void)finished;
            if (token != self.dockAnimationToken) return;
            self.applyingDockLayoutAnimated = NO;
            self.dock.animatingLayoutTransition = NO;
        }];
    } else {
        [UIView performWithoutAnimation:^{
            self.dockAnimationToken++;
            self.applyingDockLayoutAnimated = NO;
            updates();
            self.dock.animatingLayoutTransition = NO;
        }];
    }
}

- (void)dockDidEndQuickScrub:(BNDockView *)dock {
    (void)dock;
    self.quickScrubbingDock = NO;
    self.forceNextDockLayout = YES;
    BOOL animated = ![BNTheme sharedTheme].reduceMotion && self.view.window != nil;
    [self updateDockLayoutForSize:self.view.bounds.size animated:animated duration:0.34 damping:1.0];
}

- (void)resolveSnapForPoint:(CGPoint)pt
                     inSize:(CGSize)size
            currentPosition:(BNDockPosition)currentPos
           currentAlignment:(BNDockAlignment)currentAlign
                   position:(BNDockPosition *)outPos
                  alignment:(BNDockAlignment *)outAlign {
    CGFloat w = MAX(1.0, size.width);
    CGFloat h = MAX(1.0, size.height);
    CGFloat nx = MAX(0.0, MIN(1.0, pt.x / w));
    CGFloat ny = MAX(0.0, MIN(1.0, pt.y / h));

    BOOL allowRails = !(h > w || w < 760.0);
    BNDockPosition pos = currentPos;
    if (!allowRails) {
        if (ny <= 0.26) pos = BNDockPositionTop;
        else if (ny >= 0.74) pos = BNDockPositionBottom;
        else if (pos == BNDockPositionLeft || pos == BNDockPositionRight) {
            pos = (ny < 0.5) ? BNDockPositionTop : BNDockPositionBottom;
        }
    } else {
        BOOL inLeft = (nx <= 0.22);
        BOOL inRight = (nx >= 0.78);
        BOOL inTop = (ny <= 0.24);
        BOOL inBottom = (ny >= 0.76);
        if (inLeft || inRight || inTop || inBottom) {
            CGFloat best = 2.0;
            if (inLeft && nx < best) { best = nx; pos = BNDockPositionLeft; }
            if (inRight && (1.0 - nx) < best) { best = 1.0 - nx; pos = BNDockPositionRight; }
            if (inTop && ny < best) { best = ny; pos = BNDockPositionTop; }
            if (inBottom && (1.0 - ny) < best) { pos = BNDockPositionBottom; }
        }
    }

    CGFloat t = (pos == BNDockPositionLeft || pos == BNDockPositionRight) ? ny : nx;
    BNDockAlignment align;
    if (t < 0.33) {
        align = BNDockAlignmentStart;
    } else if (t > 0.67) {
        align = BNDockAlignmentEnd;
    } else if (t >= 0.37 && t <= 0.63) {
        align = BNDockAlignmentCenter;
    } else if (pos == currentPos) {
        align = currentAlign;
    } else {
        align = BNDockAlignmentCenter;
    }
    if (outPos) *outPos = pos;
    if (outAlign) *outAlign = align;
}

- (CGRect)targetFrameForPosition:(BNDockPosition)pos
                       alignment:(BNDockAlignment)align
                          inSize:(CGSize)size {
    UIEdgeInsets safe = BNRuntimeSafeAreaInsets(self.view);
    CGFloat vTop = MAX(20.0, safe.top + 14.0);
    CGFloat vBottom = MAX(20.0, safe.bottom + 14.0);
    CGFloat topY = MAX(12.0, safe.top + 8.0);
    CGFloat bottomPad = MAX(12.0, safe.bottom + 10.0);
    BOOL capsule = [self dockIsCapsule];

    if (pos == BNDockPositionLeft || pos == BNDockPositionRight) {
        CGFloat rw = capsule ? 52.0 : ([self dockIsExpanded] ? 88.0 : 60.0);
        CGFloat preferredH = capsule ? 216.0 : 400.0;
        CGFloat rh = MIN(preferredH, MAX(120.0, size.height - vTop - vBottom));
        CGFloat rx = (pos == BNDockPositionRight) ? (size.width - 12.0 - rw) : 12.0;
        CGFloat ry;
        if (align == BNDockAlignmentStart) {
            ry = vTop;
        } else if (align == BNDockAlignmentEnd) {
            ry = size.height - vBottom - rh;
        } else {
            ry = round((size.height - rh) * 0.5);
        }
        return CGRectMake(rx, ry, rw, rh);
    }

    CGFloat hw = capsule ? 224.0 : MIN(600.0, MAX(240.0, size.width - 24.0));
    CGFloat hh = capsule ? 52.0 : 58.0;
    CGFloat ry = (pos == BNDockPositionTop) ? topY : (size.height - bottomPad - hh);
    CGFloat rx;
    if (align == BNDockAlignmentStart) {
        rx = 16.0;
    } else if (align == BNDockAlignmentEnd) {
        rx = size.width - 16.0 - hw;
    } else {
        rx = round((size.width - hw) * 0.5);
    }
    if (rx < 12.0) rx = 12.0;
    if (rx + hw > size.width - 12.0) rx = MAX(12.0, size.width - 12.0 - hw);
    return CGRectMake(rx, ry, hw, hh);
}

- (CGSize)dockDragSizeForPosition:(BNDockPosition)pos inSize:(CGSize)size {
    BOOL capsule = [self dockIsCapsule];
    if (pos == BNDockPositionTop || pos == BNDockPositionBottom) {
        CGFloat hw = capsule ? 224.0 : MIN(600.0, MAX(240.0, size.width - 24.0));
        return CGSizeMake(hw, capsule ? 52.0 : 58.0);
    }
    CGFloat rw = capsule ? 52.0 : ([self dockIsExpanded] ? 88.0 : 60.0);
    CGFloat rh = capsule ? 216.0 : 400.0;
    return CGSizeMake(rw, MIN(rh, MAX(120.0, size.height - 28.0)));
}

- (CGPoint)clampedDockCenter:(CGPoint)center
                 forDockSize:(CGSize)dockSize
             inContainerSize:(CGSize)containerSize {
    CGFloat halfW = MIN(containerSize.width * 0.5, dockSize.width * 0.5);
    CGFloat halfH = MIN(containerSize.height * 0.5, dockSize.height * 0.5);
    CGFloat minX = halfW;
    CGFloat maxX = MAX(minX, containerSize.width - halfW);
    CGFloat minY = halfH;
    CGFloat maxY = MAX(minY, containerSize.height - halfH);
    return CGPointMake(MAX(minX, MIN(maxX, center.x)),
                       MAX(minY, MIN(maxY, center.y)));
}

- (void)ensureDockDragConstraints {
    if (self.dockDragCenterXConstraint) return;
    self.dockDragCenterXConstraint = [self.dock.centerXAnchor constraintEqualToAnchor:self.view.leadingAnchor];
    self.dockDragCenterYConstraint = [self.dock.centerYAnchor constraintEqualToAnchor:self.view.topAnchor];
    self.dockDragWidthConstraint = [self.dock.widthAnchor constraintEqualToConstant:60.0];
    self.dockDragHeightConstraint = [self.dock.heightAnchor constraintEqualToConstant:58.0];
}

- (void)dockDidBeginDragging:(BNDockView *)dock atPointInWindow:(CGPoint)point {
    if (self.dock.isEdgeHidden) {
        self.committingDockEdgeHidden = YES;
        BNSetDockEdgeHidden(NO);
        self.committingDockEdgeHidden = NO;
        [self.dock setEdgeHidden:NO animated:YES];
    }
    CGPoint pt = [self.view convertPoint:point fromView:nil];
    CGPoint initialCenter = self.dock.center;
    self.draggingDock = YES;
    self.dockDragStartPoint = pt;
    self.lastDockMorphTime = 0.0;

    CGSize sz = self.view.bounds.size;
    BOOL allowRails = !(sz.height > sz.width || sz.width < 760.0);
    BNDockPosition pos = BNCurrentDockPosition();
    if (!allowRails && (pos == BNDockPositionLeft || pos == BNDockPositionRight)) {
        pos = BNDockPositionBottom;
    }
    BNDockAlignment align = BNCurrentDockAlignment();
    self.pendingDragPosition = pos;
    self.pendingDragAlignment = align;

    [self ensureDockDragConstraints];
    self.hasAppliedDockMode = NO;
    [NSLayoutConstraint deactivateConstraints:self.leftDockConstraints];
    [NSLayoutConstraint deactivateConstraints:self.rightDockConstraints];
    [NSLayoutConstraint deactivateConstraints:self.topDockConstraints];
    [NSLayoutConstraint deactivateConstraints:self.bottomDockConstraints];
    if (self.activeDockAlignConstraint) {
        self.activeDockAlignConstraint.active = NO;
    }

    BOOL isHoriz = (pos == BNDockPositionTop || pos == BNDockPositionBottom);
    CGSize dragSize = [self dockDragSizeForPosition:pos inSize:sz];
    CGPoint clampedStart = [self clampedDockCenter:initialCenter forDockSize:dragSize inContainerSize:sz];
    self.dockDragAnchorCenter = clampedStart;
    self.dockDragFingerOffset = CGPointMake(clampedStart.x - pt.x, clampedStart.y - pt.y);
    self.dockDragCenterXConstraint.constant = clampedStart.x;
    self.dockDragCenterYConstraint.constant = clampedStart.y;
    self.dockDragWidthConstraint.constant = dragSize.width;
    self.dockDragHeightConstraint.constant = dragSize.height;
    self.dockDragCenterXConstraint.active = YES;
    self.dockDragCenterYConstraint.active = YES;
    self.dockDragWidthConstraint.active = YES;
    self.dockDragHeightConstraint.active = isHoriz;
    [self.view layoutIfNeeded];

    [self.dockSnapPreview removeFromSuperview];
    self.dockSnapPreview = nil;
    self.dockSnapLabel = nil;

    BNTheme *theme = [BNTheme sharedTheme];
    CGRect previewFrame = [self targetFrameForPosition:pos alignment:align inSize:sz];
    UIView *preview = [[UIView alloc] initWithFrame:previewFrame];
    preview.userInteractionEnabled = NO;
    preview.backgroundColor = [theme color:BNColorRoleAccentSoft];
    preview.layer.cornerRadius = [self.dock effectiveDockCornerRadiusForSize:previewFrame.size];
    preview.layer.borderWidth = 1.5;
    preview.layer.borderColor = [[[theme color:BNColorRoleAccent] colorWithAlphaComponent:0.65] CGColor];
    preview.alpha = 0.0;

    UILabel *label = [[UILabel alloc] initWithFrame:preview.bounds];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    label.font = [theme font:BNTextRoleBadge];
    label.textColor = [theme color:BNColorRoleAccentText];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 2;
    label.text = [NSString stringWithFormat:@"%@ · %@", BNDockPositionTitle(pos), BNDockAlignmentTitle(pos, align)];
    [preview addSubview:label];

    [self.view insertSubview:preview belowSubview:self.dock];
    self.dockSnapPreview = preview;
    self.dockSnapLabel = label;

    [UIView animateWithDuration:0.16 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
        preview.alpha = 1.0;
        self.dock.transform = CGAffineTransformMakeScale(1.03, 1.03);
    } completion:nil];
}

- (void)dock:(BNDockView *)dock didDragToPointInWindow:(CGPoint)point {
    if (!self.draggingDock) return;
    CGSize sz = self.view.bounds.size;
    CGPoint pt = [self.view convertPoint:point fromView:nil];
    CGPoint fingerInBounds = CGPointMake(MAX(0.0, MIN(sz.width, pt.x)),
                                         MAX(0.0, MIN(sz.height, pt.y)));

    BNDockPosition pos = BNDockPositionLeft;
    BNDockAlignment align = BNDockAlignmentCenter;
    [self resolveSnapForPoint:fingerInBounds
                       inSize:sz
              currentPosition:self.pendingDragPosition
             currentAlignment:self.pendingDragAlignment
                     position:&pos
                    alignment:&align];

    BOOL prevHoriz = (self.pendingDragPosition == BNDockPositionTop || self.pendingDragPosition == BNDockPositionBottom);
    BOOL nextHoriz = (pos == BNDockPositionTop || pos == BNDockPositionBottom);

    CFTimeInterval now = CACurrentMediaTime();
    if (prevHoriz != nextHoriz && (now - self.lastDockMorphTime) < 0.18) {
        pos = self.pendingDragPosition;
        align = self.pendingDragAlignment;
        nextHoriz = prevHoriz;
    }

    if (prevHoriz != nextHoriz) {
        self.lastDockMorphTime = now;
        self.dockDragFingerOffset = CGPointZero;
        CGSize nextSize = [self dockDragSizeForPosition:pos inSize:sz];
        CGPoint nextCenter = [self clampedDockCenter:fingerInBounds forDockSize:nextSize inContainerSize:sz];

        CGAffineTransform currentTransform = self.dock.transform;
        CGPoint visualCenter = CGPointMake(self.dockDragAnchorCenter.x + currentTransform.tx,
                                           self.dockDragAnchorCenter.y + currentTransform.ty);
        [UIView performWithoutAnimation:^{
            self.dockDragCenterXConstraint.constant = visualCenter.x;
            self.dockDragCenterYConstraint.constant = visualCenter.y;
            self.dock.transform = CGAffineTransformMakeScale(1.03, 1.03);
            [self.view layoutIfNeeded];
        }];

        NSUInteger morphToken = ++self.dockAnimationToken;
        self.dock.animatingLayoutTransition = YES;
        self.dockDragHeightConstraint.active = NO;
        self.dock.layoutMode = [self layoutModeForPosition:pos];
        self.dockDragWidthConstraint.constant = nextSize.width;
        self.dockDragHeightConstraint.constant = nextSize.height;
        self.dockDragHeightConstraint.active = nextHoriz;
        self.dockDragCenterXConstraint.constant = nextCenter.x;
        self.dockDragCenterYConstraint.constant = nextCenter.y;
        self.dockDragAnchorCenter = nextCenter;

        [UIView animateWithDuration:0.22
                              delay:0
             usingSpringWithDamping:1.0
              initialSpringVelocity:0.0
                            options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            [self.view layoutIfNeeded];
        } completion:^(BOOL finished) {
            (void)finished;
            if (morphToken == self.dockAnimationToken) {
                self.dock.animatingLayoutTransition = NO;
            }
        }];
    } else {
        CGSize dragSize = [self dockDragSizeForPosition:self.pendingDragPosition inSize:sz];
        CGFloat dist = hypot(pt.x - self.dockDragStartPoint.x, pt.y - self.dockDragStartPoint.y);
        CGFloat blend = MAX(0.0, 1.0 - dist / 40.0);
        CGPoint desired = CGPointMake(fingerInBounds.x + self.dockDragFingerOffset.x * blend,
                                      fingerInBounds.y + self.dockDragFingerOffset.y * blend);
        CGPoint clamped = [self clampedDockCenter:desired forDockSize:dragSize inContainerSize:sz];
        CGFloat tx = clamped.x - self.dockDragAnchorCenter.x;
        CGFloat ty = clamped.y - self.dockDragAnchorCenter.y;
        self.dock.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(1.03, 1.03),
                                                      CGAffineTransformMakeTranslation(tx, ty));
    }

    if (pos != self.pendingDragPosition || align != self.pendingDragAlignment) {
        self.pendingDragPosition = pos;
        self.pendingDragAlignment = align;
        self.dockSnapLabel.text = [NSString stringWithFormat:@"%@ · %@", BNDockPositionTitle(pos), BNDockAlignmentTitle(pos, align)];
        CGRect targetRect = [self targetFrameForPosition:pos alignment:align inSize:sz];
        CGFloat targetRadius = [self.dock effectiveDockCornerRadiusForSize:targetRect.size];
        [UIView animateWithDuration:0.15 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
            self.dockSnapPreview.frame = targetRect;
            self.dockSnapPreview.layer.cornerRadius = targetRadius;
        } completion:nil];
    }
}

- (void)dock:(BNDockView *)dock didEndDraggingAtPointInWindow:(CGPoint)point cancelled:(BOOL)cancelled {
    (void)point;
    if (!self.draggingDock) return;
    self.draggingDock = NO;

    UIView *preview = self.dockSnapPreview;
    self.dockSnapPreview = nil;
    self.dockSnapLabel = nil;
    if (preview) {
        [UIView animateWithDuration:0.16 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            preview.alpha = 0.0;
        } completion:^(BOOL finished) {
            (void)finished;
            [preview removeFromSuperview];
        }];
    }

    CGAffineTransform currentTransform = self.dock.transform;
    CGPoint releaseCenter = CGPointMake(self.dockDragAnchorCenter.x + currentTransform.tx,
                                        self.dockDragAnchorCenter.y + currentTransform.ty);
    self.dock.transform = CGAffineTransformIdentity;
    self.dock.center = releaseCenter;

    self.dockDragCenterXConstraint.active = NO;
    self.dockDragCenterYConstraint.active = NO;
    self.dockDragWidthConstraint.active = NO;
    self.dockDragHeightConstraint.active = NO;

    if (cancelled) {
        self.forceNextDockLayout = YES;
        [self updateDockLayoutForSize:self.view.bounds.size animated:YES];
        return;
    }

    self.committingDockDrag = YES;
    BNSetDockPositionAndAlignment(self.pendingDragPosition, self.pendingDragAlignment);
    self.committingDockDrag = NO;
    self.forceNextDockLayout = YES;
    [self updateDockLayoutForSize:self.view.bounds.size animated:YES];
    BNTrace(@"dock drag_commit pos=%ld align=%ld", (long)self.pendingDragPosition, (long)self.pendingDragAlignment);
}

- (BOOL)dockIsExpanded {
    return bili_state_dock_expanded() != 0;
}

- (void)setDockExpanded:(BOOL)expanded animated:(BOOL)animated {
    if ([self dockIsExpanded] == expanded) return;
    bili_state_set_dock_expanded(expanded ? 1 : 0);
    [[NSUserDefaults standardUserDefaults] setBool:expanded forKey:@"BNDockExpanded"];
    BOOL capsule = BNCurrentDockCapsuleMode();
    BOOL edgeHidden = self.dock.isEdgeHidden;
    CGFloat targetWidth = capsule ? 52 : (expanded ? 88 : 60);
    BOOL horizontalMode = (self.activeDockMode == BNDockLayoutModeTopFloating || self.activeDockMode == BNDockLayoutModeBottomFloating);
    [[NSNotificationCenter defaultCenter] postNotificationName:BNDockExpansionDidChangeNotification object:self];
    void (^updates)(void) = ^{
        self.dockWidthConstraint.constant = targetWidth;
        if (edgeHidden && !horizontalMode) {
            self.leftDockLeadingConstraint.constant = -(targetWidth - 16.0);
            self.rightDockTrailingConstraint.constant = (targetWidth - 16.0);
        }
        self.contentContainer.transform = CGAffineTransformIdentity;
        [self.dock setExpanded:expanded animated:NO];
        [self.view layoutIfNeeded];
    };
    if (animated && ![BNTheme sharedTheme].reduceMotion) {
        NSUInteger token = ++self.dockAnimationToken;
        self.applyingDockLayoutAnimated = YES;
        self.dock.animatingLayoutTransition = YES;
        NSTimeInterval duration = BNAutomationFlag(@"BN_DOCK_SLOW") ? 1.6 : 0.26;
        [UIView animateWithDuration:duration
                              delay:0
             usingSpringWithDamping:1.0
              initialSpringVelocity:0.0
                            options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            updates();
        } completion:^(BOOL finished) {
            (void)finished;
            if (token != self.dockAnimationToken) return;
            self.applyingDockLayoutAnimated = NO;
            [self.dock finishCapsuleTransition];
        }];
    } else {
        [UIView performWithoutAnimation:^{
            self.dockAnimationToken++;
            self.applyingDockLayoutAnimated = NO;
            self.dock.animatingLayoutTransition = NO;
            updates();
            [self.dock finishCapsuleTransition];
        }];
    }
    BNTrace(@"root dock_toggle expanded=%d mode=%ld bounds=%.0fx%.0f tx=0",
            expanded ? 1 : 0, (long)self.activeDockMode,
            CGRectGetWidth(self.contentContainer.bounds), CGRectGetHeight(self.contentContainer.bounds));
}

#pragma mark - Deep links

- (void)handleURL:(NSURL *)url {
    if (![url.scheme isEqualToString:@"bilinative"]) return;
    NSString *host = url.host;
    NSString *value = [url.path stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]];
    if ([host isEqualToString:@"section"] && value.length) {
        NSArray *allowed = @[@"home", @"popular", @"dynamic", @"search", @"me", @"settings"];
        if ([allowed containsObject:value]) [self showSection:value animated:YES];
    } else if ([host isEqualToString:@"theme"]) {
        BOOL dark = [value isEqualToString:@"dark"];
        bili_state_set_theme_dark(dark ? 1 : 0);
        [[BNTheme sharedTheme] setDark:dark notify:YES];
    } else if ([host isEqualToString:@"dock"]) {
        [self setDockExpanded:[value isEqualToString:@"expanded"] animated:YES];
    } else if ([host isEqualToString:@"video"] && value.length) {
        BNVideo *video = [[BNVideo alloc] initWithDictionary:@{@"bvid": value, @"title": @""}];
        [self openVideo:video];
    }
}

- (void)openSearchWithKeyword:(NSString *)keyword {
    if (!keyword.length) return;
    [self showSection:@"search" animated:YES];
    UIViewController *page = [self pageForSection:@"search"];
    if ([page isKindOfClass:BNSearchViewController.class]) {
        [(BNSearchViewController *)page searchKeyword:keyword];
    }
}

#pragma mark - Video selection

- (void)openVideo:(BNVideo *)video {
    if (!video.bvid.length || self.openingVideo) return;
    UINavigationController *navigation = self.navigationController;
    if (!navigation || navigation.transitionCoordinator != nil) return;
    for (UIViewController *vc in navigation.viewControllers) {
        if ([vc isKindOfClass:BNVideoDetailViewController.class]) {
            [(BNVideoDetailViewController *)vc switchToVideo:video];
            [navigation popToViewController:vc animated:YES];
            return;
        }
    }
    self.openingVideo = YES;
    BNStartupReset();
    BNStartupMark(@"tap");
    BNVideoDetailViewController *detail = [[BNVideoDetailViewController alloc] initWithVideo:video];
    __weak typeof(self) weakSelf = self;
    detail.tagSelectionHandler = ^(NSString *tag) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self.navigationController popToViewController:self animated:YES];
        [self openSearchWithKeyword:tag];
    };
    [navigation pushViewController:detail animated:YES];
    // The navigation stack now owns the guard; leaving this set would block
    // the next video opened from a pushed personal page (history/favourites).
    self.openingVideo = NO;
}

@end
