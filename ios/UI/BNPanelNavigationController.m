#import "BNPanelNavigationController.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import "BNTheme.h"
#import "BNComponents.h"
#import "BNTrace.h"

static const NSUInteger BNPanelMaxStackDepth = 8;
static const CGFloat BNPanelDimAlpha = 0.26;

typedef NS_ENUM(NSInteger, BNPanelTransitionOperation) {
    BNPanelTransitionOperationNone = 0,
    BNPanelTransitionOperationPush,
    BNPanelTransitionOperationPop,
    BNPanelTransitionOperationRebound,
};

#pragma mark - UIViewController Category

@implementation UIViewController (BNPanelNavigation)

- (nullable BNPanelNavigationController *)bn_panelNavigationController {
    UIViewController *cursor = self.parentViewController;
    while (cursor) {
        if ([cursor isKindOfClass:[BNPanelNavigationController class]]) {
            return (BNPanelNavigationController *)cursor;
        }
        cursor = cursor.parentViewController;
    }
    return nil;
}

@end

#pragma mark - Fast-Fail Full-Width Interactive Pop Gesture

@interface BNPanelInteractivePopPanGestureRecognizer : UIPanGestureRecognizer
@property (nonatomic, assign) CGPoint touchStartPoint;
@property (nonatomic, assign) BOOL hasTouchStart;
@end

@implementation BNPanelInteractivePopPanGestureRecognizer

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (touches.count > 1) {
        self.hasTouchStart = NO;
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    UITouch *touch = touches.anyObject;
    if (touch && self.view) {
        self.touchStartPoint = [touch locationInView:self.view];
        self.hasTouchStart = YES;
    } else {
        self.hasTouchStart = NO;
    }
    [super touchesBegan:touches withEvent:event];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    if (self.state == UIGestureRecognizerStatePossible && self.hasTouchStart && self.view) {
        UITouch *touch = touches.anyObject;
        if (!touch) return;
        CGPoint cur = [touch locationInView:self.view];
        CGFloat dx = cur.x - self.touchStartPoint.x;
        CGFloat dy = cur.y - self.touchStartPoint.y;
        // Fast-fail leftward drags and vertical scrolling so 120Hz table scrolling feels instant.
        if (dx < -2.0 || (fabs(dy) >= 2.0 && fabs(dy) >= fabs(dx) * 1.1)) {
            self.state = UIGestureRecognizerStateFailed;
        }
    }
}

- (void)reset {
    self.hasTouchStart = NO;
    self.touchStartPoint = CGPointZero;
    [super reset];
}

@end

#pragma mark - BNPanelNavigationController

@interface BNPanelNavigationController () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSMutableArray<UIViewController *> *stack;
@property (nonatomic, strong) NSMapTable<UIViewController *, NSArray<NSLayoutConstraint *> *> *viewConstraints;
@property (nonatomic, strong) BNPanelInteractivePopPanGestureRecognizer *interactivePopGesture;
@property (nonatomic, assign, readwrite) BOOL animatingTransition;
@property (nonatomic, assign) BNPanelTransitionOperation inFlightOperation;
@property (nonatomic, assign) NSInteger transitionGeneration;
@property (nonatomic, strong, nullable) UIViewController *inFlightTopVC;
@property (nonatomic, strong, nullable) UIViewController *inFlightUnderVC;
@property (nonatomic, strong, nullable) UIView *inFlightDimView;
@property (nonatomic, strong, nullable) UIView *inFlightShadowView;
@property (nonatomic, assign) BOOL interactivePopping;
@property (nonatomic, assign) BOOL interactiveCatchWasPopping;
@property (nonatomic, assign) BOOL interactiveNeedsPopLifecycle;
@property (nonatomic, assign) CGFloat interactiveStartTx;
@property (nonatomic, strong, nullable) UIViewController *interactiveTopVC;
@property (nonatomic, strong, nullable) UIViewController *interactiveUnderVC;
@property (nonatomic, weak, nullable) UIViewController *detachedExternalViewController;
@property (nonatomic, assign) BOOL contentModalActive;
@property (nonatomic, assign) BOOL reportedModalActive;
@property (nonatomic, assign) BOOL initialRootAppeared;
@end

@implementation BNPanelNavigationController

- (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (!self) return nil;
    _stack = [NSMutableArray array];
    _viewConstraints = [NSMapTable weakToStrongObjectsMapTable];
    _fullWidthInteractivePopEnabled = YES;
    return self;
}

- (instancetype)initWithRootViewController:(nullable UIViewController *)rootViewController {
    self = [self initWithNibName:nil bundle:nil];
    if (!self) return nil;
    if (rootViewController) {
        [_stack addObject:rootViewController];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.clipsToBounds = YES;
    [self syncPanelBackgroundToView];

    _interactivePopGesture = [[BNPanelInteractivePopPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleInteractivePop:)];
    _interactivePopGesture.maximumNumberOfTouches = 1;
    _interactivePopGesture.cancelsTouchesInView = YES;
    _interactivePopGesture.delaysTouchesBegan = NO;
    _interactivePopGesture.delegate = self;
    [self.view addGestureRecognizer:_interactivePopGesture];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(themeChanged:)
                                                 name:BNThemeDidChangeNotification
                                               object:nil];

    if (self.stack.count > 0) {
        for (NSUInteger idx = 0; idx < self.stack.count; idx++) {
            UIViewController *vc = self.stack[idx];
            [self embedChildViewController:vc];
            vc.view.hidden = (idx + 1 != self.stack.count);
        }
        [self.view layoutIfNeeded];
        UIViewController *top = self.topViewController;
        if (top && !self.initialRootAppeared) {
            self.initialRootAppeared = YES;
            if ([top respondsToSelector:@selector(panelWillAppearAnimated:)]) {
                [(id<BNPanelContentController>)top panelWillAppearAnimated:NO];
            }
            if ([top respondsToSelector:@selector(panelDidAppear)]) {
                [(id<BNPanelContentController>)top panelDidAppear];
            }
        }
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.inFlightOperation == BNPanelTransitionOperationNone && !self.interactivePopping) {
        UIViewController *top = self.topViewController;
        for (UIViewController *vc in self.stack) {
            if (vc == self.detachedExternalViewController) continue;
            if (vc.isViewLoaded && vc.view.superview == self.view) {
                vc.view.hidden = (vc != top);
            }
        }
    } else if (self.inFlightShadowView && !CGRectIsEmpty(self.view.bounds)) {
        self.inFlightShadowView.layer.shadowPath = [UIBezierPath bezierPathWithRect:self.view.bounds].CGPath;
    }
}

- (void)themeChanged:(NSNotification *)note {
    (void)note;
    [self applyTheme];
}

#pragma mark - Accessors & Background

- (NSArray<UIViewController *> *)viewControllers {
    return [self.stack copy];
}

- (nullable UIViewController *)topViewController {
    return self.stack.lastObject;
}

- (nullable UIViewController *)rootViewController {
    return self.stack.firstObject;
}

- (void)setPanelBackgroundColor:(nullable UIColor *)panelBackgroundColor {
    _panelBackgroundColor = panelBackgroundColor;
    if (self.isViewLoaded) {
        [self syncPanelBackgroundToView];
        UIColor *bg = [self resolvedBackgroundColor];
        for (UIViewController *vc in self.stack) {
            if (vc == self.detachedExternalViewController) continue;
            if (vc.isViewLoaded && (!vc.view.backgroundColor || [vc.view.backgroundColor isEqual:UIColor.clearColor] || panelBackgroundColor != nil)) {
                vc.view.backgroundColor = bg;
            }
        }
    }
}

- (UIColor *)resolvedBackgroundColor {
    return self.panelBackgroundColor ?: [[BNTheme sharedTheme] color:BNColorRoleBackground];
}

- (BOOL)isOpaqueColor:(nullable UIColor *)color {
    if (!color || [color isEqual:UIColor.clearColor]) return NO;
    CGFloat alpha = 0.0;
    if ([color getRed:NULL green:NULL blue:NULL alpha:&alpha]) {
        return alpha >= 0.99;
    }
    return NO;
}

- (void)syncPanelBackgroundToView {
    if (!self.isViewLoaded) return;
    UIColor *bg = [self resolvedBackgroundColor];
    self.view.backgroundColor = bg;
    self.view.opaque = [self isOpaqueColor:bg];
}

- (void)setContentModalActive:(BOOL)active {
    if (_contentModalActive == active) return;
    _contentModalActive = active;
    [self updateReportedModalState];
}

- (void)updateReportedModalState {
    BOOL effective = self.contentModalActive;
    if (self.reportedModalActive == effective) return;
    self.reportedModalActive = effective;
    if (self.modalStateChangedHandler) {
        self.modalStateChangedHandler(effective);
    }
}

#pragma mark - Child Embedding & Teardown Helpers

- (void)removeConstraintsForViewController:(UIViewController *)vc {
    NSArray<NSLayoutConstraint *> *existing = [self.viewConstraints objectForKey:vc];
    if (existing.count > 0) {
        [NSLayoutConstraint deactivateConstraints:existing];
    }
    [self.viewConstraints removeObjectForKey:vc];
}

- (void)embedChildViewController:(UIViewController *)vc {
    if (!vc || !self.isViewLoaded) return;
    BOOL needsChildAttach = (vc.parentViewController != self);
    if (needsChildAttach) {
        [self addChildViewController:vc];
    }
    vc.view.translatesAutoresizingMaskIntoConstraints = NO;
    vc.view.transform = CGAffineTransformIdentity;
    vc.view.alpha = 1.0;
    UIColor *bg = [self resolvedBackgroundColor];
    if (self.panelBackgroundColor != nil || !vc.view.backgroundColor || [vc.view.backgroundColor isEqual:UIColor.clearColor]) {
        vc.view.backgroundColor = bg;
    }
    if (vc.view.superview != self.view) {
        [self insertSubviewForViewController:vc];
    }
    [self removeConstraintsForViewController:vc];
    NSArray<NSLayoutConstraint *> *constraints = @[
        [vc.view.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [vc.view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [vc.view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [vc.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ];
    [NSLayoutConstraint activateConstraints:constraints];
    [self.viewConstraints setObject:constraints forKey:vc];
    if (needsChildAttach) {
        [vc didMoveToParentViewController:self];
    }
}

- (void)insertSubviewForViewController:(UIViewController *)vc {
    NSUInteger idx = [self.stack indexOfObject:vc];
    if (idx != NSNotFound) {
        for (NSInteger i = (NSInteger)idx - 1; i >= 0; i--) {
            UIViewController *prev = self.stack[(NSUInteger)i];
            if (prev.isViewLoaded && prev.view.superview == self.view) {
                [self.view insertSubview:vc.view aboveSubview:prev.view];
                return;
            }
        }
        for (NSUInteger i = idx + 1; i < self.stack.count; i++) {
            UIViewController *next = self.stack[i];
            if (next.isViewLoaded && next.view.superview == self.view) {
                [self.view insertSubview:vc.view belowSubview:next.view];
                return;
            }
        }
    }
    [self.view addSubview:vc.view];
}

- (void)dismissInputsOnController:(nullable UIViewController *)vc {
    if (!vc) return;
    if ([vc respondsToSelector:@selector(panelDismissActiveInputs)]) {
        [(id<BNPanelContentController>)vc panelDismissActiveInputs];
    }
    if (vc.isViewLoaded) {
        [vc.view endEditing:YES];
    }
}

- (void)teardownRemovedController:(UIViewController *)vc notifyTeardown:(BOOL)notifyTeardown {
    if (!vc) return;
    if (self.detachedExternalViewController == vc) {
        self.detachedExternalViewController = nil;
    }
    [self dismissInputsOnController:vc];
    if (vc.isViewLoaded) {
        [vc.view.layer removeAllAnimations];
        vc.view.transform = CGAffineTransformIdentity;
        vc.view.alpha = 1.0;
    }
    if (notifyTeardown && [vc respondsToSelector:@selector(panelTeardownOnPop)]) {
        [(id<BNPanelContentController>)vc panelTeardownOnPop];
    }
    [self removeConstraintsForViewController:vc];
    if (vc.parentViewController == self) {
        [vc willMoveToParentViewController:nil];
        if (vc.isViewLoaded && vc.view.superview == self.view) {
            [vc.view removeFromSuperview];
        }
        [vc removeFromParentViewController];
    } else if (vc.isViewLoaded && vc.view.superview == self.view) {
        [vc.view removeFromSuperview];
    }
}

#pragma mark - Transition Chrome & Finalization

- (void)clearTransitionChrome {
    [self.inFlightDimView.layer removeAllAnimations];
    [self.inFlightDimView removeFromSuperview];
    self.inFlightDimView = nil;

    [self.inFlightShadowView.layer removeAllAnimations];
    [self.inFlightShadowView removeFromSuperview];
    self.inFlightShadowView = nil;
}

- (void)installTransitionChromeBetweenUnderView:(nullable UIView *)underView
                                      andTopView:(UIView *)topView
                                        dimAlpha:(CGFloat)dimAlpha
                                     topOffsetTx:(CGFloat)tx {
    [self clearTransitionChrome];
    if (!self.isViewLoaded || !topView || topView.superview != self.view) return;
    CGRect bounds = self.view.bounds;

    UIView *dim = [[UIView alloc] initWithFrame:bounds];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dim.backgroundColor = [[[BNTheme sharedTheme] color:BNColorRoleOverlay] colorWithAlphaComponent:BNPanelDimAlpha];
    dim.alpha = dimAlpha;
    dim.userInteractionEnabled = NO;
    if (underView && underView.superview == self.view) {
        [self.view insertSubview:dim aboveSubview:underView];
    } else {
        [self.view insertSubview:dim belowSubview:topView];
    }
    self.inFlightDimView = dim;

    UIView *shadowView = [[UIView alloc] initWithFrame:bounds];
    shadowView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    shadowView.backgroundColor = UIColor.clearColor;
    shadowView.userInteractionEnabled = NO;
    shadowView.layer.shadowColor = UIColor.blackColor.CGColor;
    shadowView.layer.shadowOpacity = 0.16f;
    shadowView.layer.shadowRadius = 10.0f;
    shadowView.layer.shadowOffset = CGSizeMake(-3.0, 0.0);
    shadowView.layer.shadowPath = [UIBezierPath bezierPathWithRect:bounds].CGPath;
    shadowView.transform = CGAffineTransformMakeTranslation(tx, 0.0);
    [self.view insertSubview:shadowView belowSubview:topView];
    self.inFlightShadowView = shadowView;
}

- (void)finalizeInFlightTransition {
    if (self.inFlightOperation == BNPanelTransitionOperationNone && !self.interactivePopping) {
        return;
    }
    self.transitionGeneration += 1;
    BNPanelTransitionOperation op = self.inFlightOperation;
    UIViewController *top = self.inFlightTopVC ?: self.interactiveTopVC;
    UIViewController *under = self.inFlightUnderVC ?: self.interactiveUnderVC;
    BOOL wasInteractiveCatchPop = self.interactivePopping && self.interactiveCatchWasPopping;

    self.inFlightOperation = BNPanelTransitionOperationNone;
    self.inFlightTopVC = nil;
    self.inFlightUnderVC = nil;
    self.interactivePopping = NO;
    self.interactiveCatchWasPopping = NO;
    self.interactiveStartTx = 0.0;
    self.interactiveTopVC = nil;
    self.interactiveUnderVC = nil;
    self.animatingTransition = NO;

    [self clearTransitionChrome];

    if (under && under.isViewLoaded) {
        [under.view.layer removeAllAnimations];
        under.view.transform = CGAffineTransformIdentity;
        under.view.alpha = 1.0;
    }
    if (top && top.isViewLoaded) {
        [top.view.layer removeAllAnimations];
        top.view.transform = CGAffineTransformIdentity;
        top.view.alpha = 1.0;
    }

    if (op == BNPanelTransitionOperationPop) {
        if (top && ![self.stack containsObject:top]) {
            [self teardownRemovedController:top notifyTeardown:YES];
        }
        if (under && under == self.topViewController) {
            if (under.isViewLoaded) under.view.hidden = NO;
            if ([under respondsToSelector:@selector(panelDidAppear)]) {
                [(id<BNPanelContentController>)under panelDidAppear];
            }
        }
    } else if (op == BNPanelTransitionOperationPush || op == BNPanelTransitionOperationRebound) {
        if (under && under != self.topViewController && under.isViewLoaded) {
            under.view.hidden = YES;
        }
        if (top && top == self.topViewController) {
            if (top.isViewLoaded) top.view.hidden = NO;
            if ([top respondsToSelector:@selector(panelDidAppear)]) {
                [(id<BNPanelContentController>)top panelDidAppear];
            }
        }
    } else if (wasInteractiveCatchPop && top && ![self.stack containsObject:top]) {
        [self teardownRemovedController:top notifyTeardown:YES];
        if (under && under == self.topViewController) {
            if (under.isViewLoaded) under.view.hidden = NO;
            if ([under respondsToSelector:@selector(panelDidAppear)]) {
                [(id<BNPanelContentController>)under panelDidAppear];
            }
        }
    }
}

#pragma mark - Stack API

- (void)setRootViewController:(nullable UIViewController *)rootViewController {
    [self finalizeInFlightTransition];
    self.detachedExternalViewController = nil;

    if (rootViewController && self.stack.count == 1 && self.stack.firstObject == rootViewController) {
        if (self.isViewLoaded) {
            [self embedChildViewController:rootViewController];
            rootViewController.view.hidden = NO;
        }
        return;
    }

    NSArray<UIViewController *> *oldStack = [self.stack copy];
    [self.stack removeAllObjects];
    for (UIViewController *vc in [oldStack reverseObjectEnumerator]) {
        if (vc == rootViewController) continue;
        if ([vc respondsToSelector:@selector(panelWillDisappearAnimated:)]) {
            [(id<BNPanelContentController>)vc panelWillDisappearAnimated:NO];
        }
        [self teardownRemovedController:vc notifyTeardown:YES];
    }

    if (rootViewController) {
        [self.stack addObject:rootViewController];
        if (self.isViewLoaded) {
            [self embedChildViewController:rootViewController];
            rootViewController.view.hidden = NO;
            [self.view layoutIfNeeded];
        }
        self.initialRootAppeared = YES;
        if ([rootViewController respondsToSelector:@selector(panelWillAppearAnimated:)]) {
            [(id<BNPanelContentController>)rootViewController panelWillAppearAnimated:NO];
        }
        if ([rootViewController respondsToSelector:@selector(panelDidAppear)]) {
            [(id<BNPanelContentController>)rootViewController panelDidAppear];
        }
    } else {
        self.initialRootAppeared = NO;
    }

    [self setContentModalActive:NO];
    if (self.stackDidChangeHandler) {
        self.stackDidChangeHandler();
    }
}

- (void)pushViewController:(UIViewController *)viewController animated:(BOOL)animated {
    if (!viewController) return;
    if ([self.stack containsObject:viewController]) return;

    UIViewController *currentTop = self.topViewController;
    if (currentTop &&
        [viewController respondsToSelector:@selector(panelUniqueKey)] &&
        [currentTop respondsToSelector:@selector(panelUniqueKey)]) {
        NSString *incomingKey = [(id<BNPanelContentController>)viewController panelUniqueKey];
        NSString *topKey = [(id<BNPanelContentController>)currentTop panelUniqueKey];
        if (incomingKey.length > 0 && [incomingKey isEqualToString:topKey]) {
            BNTrace(@"panel_nav push_dedup key=%@ class=%@", incomingKey, NSStringFromClass(viewController.class));
            return;
        }
    }

    [self finalizeInFlightTransition];

    if (self.stack.count == 0) {
        [self setRootViewController:viewController];
        return;
    }

    while (self.stack.count >= BNPanelMaxStackDepth) {
        UIViewController *evicted = self.stack[1];
        [self.stack removeObjectAtIndex:1];
        [self teardownRemovedController:evicted notifyTeardown:YES];
    }

    UIViewController *prevVC = self.stack.lastObject;
    [self dismissInputsOnController:prevVC];
    [self setContentModalActive:NO];

    [self.stack addObject:viewController];

    BOOL canAnimate = animated &&
                      self.isViewLoaded &&
                      CGRectGetWidth(self.view.bounds) > 1.0 &&
                      self.view.window != nil &&
                      ![BNTheme sharedTheme].reduceMotion;

    if (prevVC && [prevVC respondsToSelector:@selector(panelWillDisappearAnimated:)]) {
        [(id<BNPanelContentController>)prevVC panelWillDisappearAnimated:canAnimate];
    }

    if (self.isViewLoaded) {
        [self embedChildViewController:viewController];
        viewController.view.hidden = NO;
        if (prevVC && prevVC != self.detachedExternalViewController && prevVC.isViewLoaded) {
            prevVC.view.hidden = NO;
        }
        [self.view layoutIfNeeded];
    }

    if ([viewController respondsToSelector:@selector(panelWillAppearAnimated:)]) {
        [(id<BNPanelContentController>)viewController panelWillAppearAnimated:canAnimate];
    }

    if (self.stackDidChangeHandler) {
        self.stackDidChangeHandler();
    }

    if (!canAnimate) {
        if (prevVC && prevVC != self.detachedExternalViewController && prevVC.isViewLoaded) {
            prevVC.view.hidden = YES;
        }
        if ([viewController respondsToSelector:@selector(panelDidAppear)]) {
            [(id<BNPanelContentController>)viewController panelDidAppear];
        }
        BNTrace(@"panel_nav push animated=0 stack=%lu class=%@",
                (unsigned long)self.stack.count, NSStringFromClass(viewController.class));
        return;
    }

    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    self.transitionGeneration += 1;
    NSInteger gen = self.transitionGeneration;
    self.inFlightOperation = BNPanelTransitionOperationPush;
    self.inFlightTopVC = viewController;
    self.inFlightUnderVC = prevVC;
    self.animatingTransition = YES;

    UIView *underView = (prevVC && prevVC != self.detachedExternalViewController && prevVC.isViewLoaded) ? prevVC.view : nil;
    viewController.view.transform = CGAffineTransformMakeTranslation(width, 0.0);
    [self installTransitionChromeBetweenUnderView:underView
                                       andTopView:viewController.view
                                         dimAlpha:0.0
                                      topOffsetTx:width];

    BNTrace(@"panel_nav push animated=1 stack=%lu class=%@ width=%.0f",
            (unsigned long)self.stack.count, NSStringFromClass(viewController.class), width);

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || gen != self.transitionGeneration) return;
        [UIView animateWithDuration:BNMotionPage
                              delay:0.0
             usingSpringWithDamping:BNMotionSpringDamping
              initialSpringVelocity:0.0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            viewController.view.transform = CGAffineTransformIdentity;
            self.inFlightShadowView.transform = CGAffineTransformIdentity;
            if (underView) {
                underView.transform = CGAffineTransformMakeTranslation(-width * BNMotionParallaxRatio, 0.0);
            }
            self.inFlightDimView.alpha = 1.0;
        } completion:^(BOOL finished) {
            (void)finished;
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || gen != strongSelf.transitionGeneration) return;
            strongSelf.inFlightOperation = BNPanelTransitionOperationNone;
            strongSelf.inFlightTopVC = nil;
            strongSelf.inFlightUnderVC = nil;
            strongSelf.animatingTransition = NO;
            [strongSelf clearTransitionChrome];
            viewController.view.transform = CGAffineTransformIdentity;
            if (underView) {
                underView.transform = CGAffineTransformIdentity;
                if (strongSelf.topViewController == viewController && prevVC != viewController) {
                    underView.hidden = YES;
                }
            }
            if ([viewController respondsToSelector:@selector(panelDidAppear)]) {
                [(id<BNPanelContentController>)viewController panelDidAppear];
            }
        }];
    });
}

- (nullable UIViewController *)popViewControllerAnimated:(BOOL)animated {
    if (self.stack.count <= 1) return nil;
    [self finalizeInFlightTransition];

    UIViewController *topVC = self.stack.lastObject;
    UIViewController *underVC = self.stack[self.stack.count - 2];
    [self dismissInputsOnController:topVC];
    [self setContentModalActive:NO];

    [self.stack removeLastObject];

    BOOL topDetached = (topVC == self.detachedExternalViewController);
    if (topDetached) {
        self.detachedExternalViewController = nil;
    }

    BOOL canAnimate = animated &&
                      !topDetached &&
                      self.isViewLoaded &&
                      topVC.isViewLoaded &&
                      topVC.view.superview == self.view &&
                      CGRectGetWidth(self.view.bounds) > 1.0 &&
                      self.view.window != nil &&
                      ![BNTheme sharedTheme].reduceMotion;

    if ([topVC respondsToSelector:@selector(panelWillDisappearAnimated:)]) {
        [(id<BNPanelContentController>)topVC panelWillDisappearAnimated:canAnimate];
    }
    if (underVC != self.detachedExternalViewController && self.isViewLoaded) {
        [self embedChildViewController:underVC];
        underVC.view.hidden = NO;
    }
    if ([underVC respondsToSelector:@selector(panelWillAppearAnimated:)]) {
        [(id<BNPanelContentController>)underVC panelWillAppearAnimated:canAnimate];
    }

    if (self.stackDidChangeHandler) {
        self.stackDidChangeHandler();
    }

    if (!canAnimate) {
        [self teardownRemovedController:topVC notifyTeardown:YES];
        if (underVC.isViewLoaded) {
            underVC.view.transform = CGAffineTransformIdentity;
            underVC.view.hidden = NO;
        }
        if ([underVC respondsToSelector:@selector(panelDidAppear)]) {
            [(id<BNPanelContentController>)underVC panelDidAppear];
        }
        BNTrace(@"panel_nav pop animated=0 stack=%lu", (unsigned long)self.stack.count);
        return topVC;
    }

    [self startPopAnimationFromTopVC:topVC
                             underVC:underVC
                           currentTx:0.0
                           velocityX:0.0
                            duration:BNMotionPage
                     notifyLifecycle:NO];
    BNTrace(@"panel_nav pop animated=1 stack=%lu", (unsigned long)self.stack.count);
    return topVC;
}

- (nullable NSArray<UIViewController *> *)popToRootViewControllerAnimated:(BOOL)animated {
    if (self.stack.count <= 1) return nil;
    [self finalizeInFlightTransition];

    UIViewController *rootVC = self.stack.firstObject;
    UIViewController *topVC = self.stack.lastObject;
    NSArray<UIViewController *> *popped = [self.stack subarrayWithRange:NSMakeRange(1, self.stack.count - 1)];

    if (self.stack.count > 2) {
        for (NSUInteger i = self.stack.count - 2; i >= 1; i--) {
            UIViewController *mid = self.stack[i];
            if ([mid respondsToSelector:@selector(panelWillDisappearAnimated:)]) {
                [(id<BNPanelContentController>)mid panelWillDisappearAnimated:NO];
            }
            [self teardownRemovedController:mid notifyTeardown:YES];
        }
    }
    [self.stack removeObjectsInRange:NSMakeRange(1, self.stack.count - 1)];
    [self dismissInputsOnController:topVC];
    [self setContentModalActive:NO];

    BOOL topDetached = (topVC == self.detachedExternalViewController);
    if (topDetached) {
        self.detachedExternalViewController = nil;
    }

    BOOL canAnimate = animated &&
                      !topDetached &&
                      self.isViewLoaded &&
                      topVC.isViewLoaded &&
                      topVC.view.superview == self.view &&
                      CGRectGetWidth(self.view.bounds) > 1.0 &&
                      self.view.window != nil &&
                      ![BNTheme sharedTheme].reduceMotion;

    if ([topVC respondsToSelector:@selector(panelWillDisappearAnimated:)]) {
        [(id<BNPanelContentController>)topVC panelWillDisappearAnimated:canAnimate];
    }
    if (rootVC != self.detachedExternalViewController && self.isViewLoaded) {
        [self embedChildViewController:rootVC];
        rootVC.view.hidden = NO;
    }
    if ([rootVC respondsToSelector:@selector(panelWillAppearAnimated:)]) {
        [(id<BNPanelContentController>)rootVC panelWillAppearAnimated:canAnimate];
    }

    if (self.stackDidChangeHandler) {
        self.stackDidChangeHandler();
    }

    if (!canAnimate) {
        [self teardownRemovedController:topVC notifyTeardown:YES];
        if (rootVC.isViewLoaded) {
            rootVC.view.transform = CGAffineTransformIdentity;
            rootVC.view.hidden = NO;
        }
        if ([rootVC respondsToSelector:@selector(panelDidAppear)]) {
            [(id<BNPanelContentController>)rootVC panelDidAppear];
        }
        BNTrace(@"panel_nav pop_to_root animated=0 popped=%lu", (unsigned long)popped.count);
        return popped;
    }

    [self startPopAnimationFromTopVC:topVC
                             underVC:rootVC
                           currentTx:0.0
                           velocityX:0.0
                            duration:BNMotionPage
                     notifyLifecycle:NO];
    BNTrace(@"panel_nav pop_to_root animated=1 popped=%lu", (unsigned long)popped.count);
    return popped;
}

- (void)popAllExceptRootAnimated:(BOOL)animated {
    (void)[self popToRootViewControllerAnimated:animated];
}

- (void)startPopAnimationFromTopVC:(UIViewController *)topVC
                           underVC:(nullable UIViewController *)underVC
                         currentTx:(CGFloat)currentTx
                         velocityX:(CGFloat)velocityX
                          duration:(NSTimeInterval)duration
                   notifyLifecycle:(BOOL)notifyLifecycle {
    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    CGFloat clampedTx = MAX(0.0, MIN(width, currentTx));
    CGFloat progress = clampedTx / width;

    if (notifyLifecycle) {
        if ([topVC respondsToSelector:@selector(panelWillDisappearAnimated:)]) {
            [(id<BNPanelContentController>)topVC panelWillDisappearAnimated:YES];
        }
        if (underVC && [underVC respondsToSelector:@selector(panelWillAppearAnimated:)]) {
            [(id<BNPanelContentController>)underVC panelWillAppearAnimated:YES];
        }
    }

    self.transitionGeneration += 1;
    NSInteger gen = self.transitionGeneration;
    self.inFlightOperation = BNPanelTransitionOperationPop;
    self.inFlightTopVC = topVC;
    self.inFlightUnderVC = underVC;
    self.animatingTransition = YES;

    UIView *underView = (underVC && underVC != self.detachedExternalViewController && underVC.isViewLoaded) ? underVC.view : nil;
    if (underView) {
        underView.hidden = NO;
        underView.transform = CGAffineTransformMakeTranslation(-width * BNMotionParallaxRatio * (1.0 - progress), 0.0);
    }
    topVC.view.transform = CGAffineTransformMakeTranslation(clampedTx, 0.0);

    if (!self.inFlightDimView || !self.inFlightShadowView || self.inFlightShadowView.superview != self.view) {
        [self installTransitionChromeBetweenUnderView:underView
                                           andTopView:topVC.view
                                             dimAlpha:(1.0 - progress)
                                          topOffsetTx:clampedTx];
    } else {
        self.inFlightDimView.alpha = (1.0 - progress);
        self.inFlightShadowView.transform = CGAffineTransformMakeTranslation(clampedTx, 0.0);
    }

    CGFloat remaining = MAX(40.0, width - clampedTx);
    CGFloat springVel = (velocityX > 0.0) ? MIN(4.0, velocityX / remaining) : 0.0;

    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:duration
                          delay:0.0
         usingSpringWithDamping:BNMotionSpringDamping
          initialSpringVelocity:springVel
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        topVC.view.transform = CGAffineTransformMakeTranslation(width, 0.0);
        self.inFlightShadowView.transform = CGAffineTransformMakeTranslation(width, 0.0);
        if (underView) {
            underView.transform = CGAffineTransformIdentity;
        }
        self.inFlightDimView.alpha = 0.0;
    } completion:^(BOOL finished) {
        (void)finished;
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || gen != strongSelf.transitionGeneration) return;
        strongSelf.inFlightOperation = BNPanelTransitionOperationNone;
        strongSelf.inFlightTopVC = nil;
        strongSelf.inFlightUnderVC = nil;
        strongSelf.animatingTransition = NO;
        [strongSelf clearTransitionChrome];
        [strongSelf teardownRemovedController:topVC notifyTeardown:YES];
        if (underView) {
            underView.transform = CGAffineTransformIdentity;
            underView.hidden = NO;
        }
        if (underVC && underVC == strongSelf.topViewController && [underVC respondsToSelector:@selector(panelDidAppear)]) {
            [(id<BNPanelContentController>)underVC panelDidAppear];
        }
    }];
}

#pragma mark - External Fullscreen Detach / Reattach

- (void)detachViewControllerForExternalPresentation:(UIViewController *)viewController {
    if (!viewController || ![self.stack containsObject:viewController]) return;
    [self finalizeInFlightTransition];
    [self dismissInputsOnController:viewController];
    self.detachedExternalViewController = viewController;
    [self removeConstraintsForViewController:viewController];
    if (viewController.parentViewController == self) {
        [viewController willMoveToParentViewController:nil];
        if (viewController.isViewLoaded && viewController.view.superview == self.view) {
            [viewController.view removeFromSuperview];
        }
        [viewController removeFromParentViewController];
    } else if (viewController.isViewLoaded && viewController.view.superview == self.view) {
        [viewController.view removeFromSuperview];
    }
    BNTrace(@"panel_nav detach_external class=%@ stack=%lu",
            NSStringFromClass(viewController.class), (unsigned long)self.stack.count);
}

- (void)reattachExternalViewController:(UIViewController *)viewController {
    if (self.detachedExternalViewController == viewController) {
        self.detachedExternalViewController = nil;
    }
    if (!viewController || ![self.stack containsObject:viewController]) return;
    if (!self.isViewLoaded) return;
    CGFloat zeroRadius = 0.0;
    viewController.view.layer.cornerRadius = zeroRadius;
    [self embedChildViewController:viewController];
    viewController.view.hidden = (viewController != self.topViewController);
    [self.view layoutIfNeeded];
    BNTrace(@"panel_nav reattach_external class=%@ stack=%lu",
            NSStringFromClass(viewController.class), (unsigned long)self.stack.count);
}

#pragma mark - Inputs & Theme

- (void)dismissAllInputs {
    for (UIViewController *vc in self.stack) {
        [self dismissInputsOnController:vc];
    }
    if (self.inFlightTopVC && ![self.stack containsObject:self.inFlightTopVC]) {
        [self dismissInputsOnController:self.inFlightTopVC];
    }
    if (self.isViewLoaded) {
        [self.view endEditing:YES];
    }
    [self setContentModalActive:NO];
}

- (void)applyTheme {
    [self syncPanelBackgroundToView];
    UIColor *bg = [self resolvedBackgroundColor];
    if (self.inFlightDimView) {
        self.inFlightDimView.backgroundColor = [[[BNTheme sharedTheme] color:BNColorRoleOverlay] colorWithAlphaComponent:BNPanelDimAlpha];
    }
    for (UIViewController *vc in self.stack) {
        if (vc == self.detachedExternalViewController) continue;
        if (vc.isViewLoaded && self.panelBackgroundColor != nil) {
            vc.view.backgroundColor = bg;
        }
        if ([vc respondsToSelector:@selector(applyTheme)]) {
            [(id)vc applyTheme];
        }
    }
}

#pragma mark - Full-Width Interactive Right-Swipe Back

- (BOOL)canBeginInteractivePopForController:(nullable UIViewController *)topVC atPointInSelfView:(CGPoint)point {
    if (!topVC || topVC == self.detachedExternalViewController || topVC.presentedViewController != nil) {
        return NO;
    }
    if (self.contentModalActive) {
        return NO;
    }
    Class imageViewerClass = NSClassFromString(@"BNImageViewerViewController");
    for (UIViewController *child in topVC.childViewControllers) {
        if (imageViewerClass && [child isKindOfClass:imageViewerClass]) {
            return NO;
        }
    }
    if (!topVC.isViewLoaded) return NO;
    CGPoint pointInTop = [topVC.view convertPoint:point fromView:self.view];
    if ([topVC respondsToSelector:@selector(panelShouldBeginInteractivePopAtPoint:)]) {
        if (![(id<BNPanelContentController>)topVC panelShouldBeginInteractivePopAtPoint:pointInTop]) {
            return NO;
        }
    }
    UIView *hitView = [topVC.view hitTest:pointInTop withEvent:nil];
    return ![self viewHasHorizontalSwipeBlocker:hitView boundedBy:topVC.view];
}

- (BOOL)viewHasHorizontalSwipeBlocker:(nullable UIView *)hitView boundedBy:(UIView *)rootView {
    Class sheetClass = NSClassFromString(@"BNInteractionSheet");
    UIView *cursor = hitView;
    while (cursor) {
        if ([cursor isKindOfClass:[UISlider class]] || [cursor isKindOfClass:[UISwitch class]]) {
            return YES;
        }
        if ([cursor isKindOfClass:[BNFilterPillBar class]]) {
            return YES;
        }
        if ([cursor isKindOfClass:[UITextField class]] && cursor.isFirstResponder) {
            return YES;
        }
        if ([cursor isKindOfClass:[UITextView class]]) {
            UITextView *tv = (UITextView *)cursor;
            if (tv.isEditable && tv.isFirstResponder) {
                return YES;
            }
        }
        if ([cursor isKindOfClass:[UIScrollView class]]) {
            UIScrollView *sv = (UIScrollView *)cursor;
            if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 2.0) {
                return YES;
            }
        }
        if (sheetClass && [cursor isKindOfClass:sheetClass]) {
            return YES;
        }
        if (cursor == rootView) break;
        cursor = cursor.superview;
    }
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer != self.interactivePopGesture) return YES;
    if (!self.fullWidthInteractivePopEnabled || self.detachedExternalViewController != nil) {
        return NO;
    }
    BOOL canCatchInFlight = (self.inFlightOperation != BNPanelTransitionOperationNone && self.inFlightTopVC != nil);
    if (self.stack.count <= 1 && !canCatchInFlight) {
        return NO;
    }
    UIViewController *candidate = canCatchInFlight ? self.inFlightTopVC : self.topViewController;
    CGPoint pt = [touch locationInView:self.view];
    return [self canBeginInteractivePopForController:candidate atPointInSelfView:pt];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer != self.interactivePopGesture) return YES;
    if (!self.fullWidthInteractivePopEnabled || self.detachedExternalViewController != nil) {
        return NO;
    }
    BOOL canCatchInFlight = (self.inFlightOperation != BNPanelTransitionOperationNone && self.inFlightTopVC != nil);
    if (self.stack.count <= 1 && !canCatchInFlight) {
        return NO;
    }
    if (self.interactivePopGesture.numberOfTouches > 1) return NO;
    CGPoint trans = [self.interactivePopGesture translationInView:self.view];
    CGPoint vel = [self.interactivePopGesture velocityInView:self.view];
    if (trans.x <= 0.0 && vel.x <= 0.0) return NO;
    if (trans.x < 0.0 || vel.x <= 0.0) return NO;
    if (fabs(vel.y) >= vel.x * 0.9) return NO;
    if (fabs(trans.y) >= 2.0 && fabs(trans.y) >= fabs(trans.x) * 1.1) return NO;

    UIViewController *candidate = canCatchInFlight ? self.inFlightTopVC : self.topViewController;
    return [self canBeginInteractivePopForController:candidate atPointInSelfView:self.interactivePopGesture.touchStartPoint];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (gestureRecognizer != self.interactivePopGesture) return NO;
    if (!self.fullWidthInteractivePopEnabled || self.detachedExternalViewController != nil) return NO;
    BOOL canCatchInFlight = (self.inFlightOperation != BNPanelTransitionOperationNone && self.inFlightTopVC != nil);
    if (self.stack.count <= 1 && !canCatchInFlight) return NO;
    if (otherGestureRecognizer == gestureRecognizer || ![otherGestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        return NO;
    }
    UIView *otherView = otherGestureRecognizer.view;
    if (!otherView || ![otherView isDescendantOfView:self.view]) return NO;
    if ([otherView isKindOfClass:[UISlider class]]) return NO;
    if ([otherView isKindOfClass:[UIScrollView class]]) {
        UIScrollView *sv = (UIScrollView *)otherView;
        if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 2.0) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)gestureRecognizer;
    (void)otherGestureRecognizer;
    return NO;
}

- (void)handleInteractivePop:(BNPanelInteractivePopPanGestureRecognizer *)pan {
    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    if (pan.state == UIGestureRecognizerStateBegan) {
        UIViewController *topVC = nil;
        UIViewController *underVC = nil;
        CGFloat startTx = 0.0;
        BOOL caughtInFlight = (self.inFlightOperation != BNPanelTransitionOperationNone && self.inFlightTopVC != nil);
        if (caughtInFlight) {
            topVC = self.inFlightTopVC;
            underVC = self.inFlightUnderVC;
            CALayer *presTop = topVC.view.layer.presentationLayer;
            startTx = presTop ? presTop.affineTransform.tx : topVC.view.transform.tx;
            startTx = MAX(0.0, MIN(width, startTx));
            self.interactiveCatchWasPopping = (self.inFlightOperation == BNPanelTransitionOperationPop);
            self.interactiveNeedsPopLifecycle = (self.inFlightOperation == BNPanelTransitionOperationPush ||
                                                 self.inFlightOperation == BNPanelTransitionOperationRebound);
            self.transitionGeneration += 1;
            [topVC.view.layer removeAllAnimations];
            if (underVC && underVC.isViewLoaded) {
                [underVC.view.layer removeAllAnimations];
            }
            [self.inFlightDimView.layer removeAllAnimations];
            [self.inFlightShadowView.layer removeAllAnimations];
            self.inFlightOperation = BNPanelTransitionOperationNone;
            self.inFlightTopVC = nil;
            self.inFlightUnderVC = nil;
            self.animatingTransition = NO;
        } else {
            if (self.stack.count <= 1) return;
            topVC = self.stack.lastObject;
            underVC = self.stack[self.stack.count - 2];
            startTx = 0.0;
            self.interactiveCatchWasPopping = NO;
            self.interactiveNeedsPopLifecycle = NO;
        }
        if (!topVC || !underVC) return;

        self.interactivePopping = YES;
        self.interactiveStartTx = startTx;
        self.interactiveTopVC = topVC;
        self.interactiveUnderVC = underVC;

        [self dismissInputsOnController:topVC];
        [self setContentModalActive:NO];

        if (underVC != self.detachedExternalViewController) {
            [self embedChildViewController:underVC];
            underVC.view.hidden = NO;
        }
        if (!self.interactiveCatchWasPopping && !caughtInFlight) {
            if ([topVC respondsToSelector:@selector(panelWillDisappearAnimated:)]) {
                [(id<BNPanelContentController>)topVC panelWillDisappearAnimated:YES];
            }
            if ([underVC respondsToSelector:@selector(panelWillAppearAnimated:)]) {
                [(id<BNPanelContentController>)underVC panelWillAppearAnimated:YES];
            }
        }

        CGFloat progress = startTx / width;
        UIView *underView = (underVC != self.detachedExternalViewController && underVC.isViewLoaded) ? underVC.view : nil;
        topVC.view.transform = CGAffineTransformMakeTranslation(startTx, 0.0);
        if (underView) {
            underView.transform = CGAffineTransformMakeTranslation(-width * BNMotionParallaxRatio * (1.0 - progress), 0.0);
        }
        if (!self.inFlightDimView || !self.inFlightShadowView || self.inFlightShadowView.superview != self.view) {
            [self installTransitionChromeBetweenUnderView:underView
                                               andTopView:topVC.view
                                                 dimAlpha:(1.0 - progress)
                                              topOffsetTx:startTx];
        } else {
            self.inFlightDimView.alpha = (1.0 - progress);
            self.inFlightShadowView.transform = CGAffineTransformMakeTranslation(startTx, 0.0);
        }
        return;
    }

    if (!self.interactivePopping || !self.interactiveTopVC) return;
    UIViewController *topVC = self.interactiveTopVC;
    UIViewController *underVC = self.interactiveUnderVC;
    UIView *underView = (underVC && underVC != self.detachedExternalViewController && underVC.isViewLoaded) ? underVC.view : nil;

    CGFloat tx = MAX(0.0, MIN(width, self.interactiveStartTx + [pan translationInView:self.view].x));
    CGFloat progress = tx / width;

    if (pan.state == UIGestureRecognizerStateChanged) {
        topVC.view.transform = CGAffineTransformMakeTranslation(tx, 0.0);
        self.inFlightShadowView.transform = CGAffineTransformMakeTranslation(tx, 0.0);
        if (underView) {
            underView.transform = CGAffineTransformMakeTranslation(-width * BNMotionParallaxRatio * (1.0 - progress), 0.0);
        }
        self.inFlightDimView.alpha = (1.0 - progress);
        return;
    }

    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled ||
        pan.state == UIGestureRecognizerStateFailed) {
        CGFloat vx = [pan velocityInView:self.view].x;
        BOOL finish = (pan.state == UIGestureRecognizerStateEnded) &&
                      (tx >= width * 0.28 || (vx >= 360.0 && tx >= 18.0)) &&
                      (vx > -180.0);

        BOOL wasCatchPop = self.interactiveCatchWasPopping;
        BOOL needsPopLifecycle = self.interactiveNeedsPopLifecycle;
        self.interactivePopping = NO;
        self.interactiveCatchWasPopping = NO;
        self.interactiveNeedsPopLifecycle = NO;
        self.interactiveStartTx = 0.0;
        self.interactiveTopVC = nil;
        self.interactiveUnderVC = nil;

        BNTrace(@"panel_nav interactive_pop tx=%.0f vx=%.0f width=%.0f finish=%d", tx, vx, width, finish ? 1 : 0);

        if (finish) {
            BOOL removedNow = NO;
            if ([self.stack containsObject:topVC] && self.stack.count > 1) {
                [self.stack removeObject:topVC];
                removedNow = YES;
            }
            if (removedNow && self.stackDidChangeHandler) {
                self.stackDidChangeHandler();
            }
            [self startPopAnimationFromTopVC:topVC
                                     underVC:underVC
                                   currentTx:tx
                                   velocityX:vx
                                    duration:BNMotionPage
                             notifyLifecycle:needsPopLifecycle];
            return;
        }

        // Rebound back to topVC active state.
        if (wasCatchPop && ![self.stack containsObject:topVC]) {
            [self.stack addObject:topVC];
            if (self.stackDidChangeHandler) {
                self.stackDidChangeHandler();
            }
        }
        if (underVC && [underVC respondsToSelector:@selector(panelWillDisappearAnimated:)]) {
            [(id<BNPanelContentController>)underVC panelWillDisappearAnimated:YES];
        }
        if ([topVC respondsToSelector:@selector(panelWillAppearAnimated:)]) {
            [(id<BNPanelContentController>)topVC panelWillAppearAnimated:YES];
        }

        self.transitionGeneration += 1;
        NSInteger gen = self.transitionGeneration;
        self.inFlightOperation = BNPanelTransitionOperationRebound;
        self.inFlightTopVC = topVC;
        self.inFlightUnderVC = underVC;
        self.animatingTransition = YES;

        CGFloat springVel = (vx < 0.0 && tx > 1.0) ? MIN(4.0, fabs(vx) / MAX(40.0, tx)) : 0.0;
        __weak typeof(self) weakSelf = self;
        [UIView animateWithDuration:BNMotionPage
                              delay:0.0
             usingSpringWithDamping:BNMotionSpringDamping
              initialSpringVelocity:springVel
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            topVC.view.transform = CGAffineTransformIdentity;
            self.inFlightShadowView.transform = CGAffineTransformIdentity;
            if (underView) {
                underView.transform = CGAffineTransformMakeTranslation(-width * BNMotionParallaxRatio, 0.0);
            }
            self.inFlightDimView.alpha = 1.0;
        } completion:^(BOOL finished) {
            (void)finished;
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || gen != strongSelf.transitionGeneration) return;
            strongSelf.inFlightOperation = BNPanelTransitionOperationNone;
            strongSelf.inFlightTopVC = nil;
            strongSelf.inFlightUnderVC = nil;
            strongSelf.animatingTransition = NO;
            [strongSelf clearTransitionChrome];
            topVC.view.transform = CGAffineTransformIdentity;
            if (underView) {
                underView.transform = CGAffineTransformIdentity;
                if (strongSelf.topViewController == topVC) {
                    underView.hidden = YES;
                }
            }
            if ([topVC respondsToSelector:@selector(panelDidAppear)]) {
                [(id<BNPanelContentController>)topVC panelDidAppear];
            }
        }];
    }
}

@end
