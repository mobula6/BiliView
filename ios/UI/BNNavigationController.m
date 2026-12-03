#import "BNNavigationController.h"
#import <UIKit/UIGestureRecognizerSubclass.h>
#import "BNTheme.h"
#import "BNTrace.h"

#pragma mark - Adaptive Left-Edge Pan Gesture

@interface BNLeftEdgePanGestureRecognizer ()
@property (nonatomic, assign, readwrite) CGPoint touchStartPoint;
@property (nonatomic, assign, readwrite) BOOL touchStartedInEdgeZone;
@property (nonatomic, assign, readwrite) BOOL touchStartedFullWidth;
@property (nonatomic, assign) BOOL touchEvaluated;
@end

@implementation BNLeftEdgePanGestureRecognizer

- (CGFloat)resolvedEdgeWidth {
    if (self.edgeActivationWidth > 0.0) return self.edgeActivationWidth;
    CGFloat w = CGRectGetWidth(self.view.bounds);
    return MIN(60.0, MAX(44.0, w * 0.14));
}

- (BOOL)evaluateTouchStart:(UITouch *)touch {
    return [self evaluateTouchStart:touch allowFullWidth:NO];
}

- (BOOL)evaluateTouchStart:(UITouch *)touch allowFullWidth:(BOOL)allowFullWidth {
    self.touchEvaluated = YES;
    if (!touch || !self.view) {
        self.touchStartedInEdgeZone = NO;
        self.touchStartedFullWidth = NO;
        self.touchStartPoint = CGPointZero;
        return NO;
    }
    CGPoint pt = [touch locationInView:self.view];
    self.touchStartPoint = pt;
    BOOL inEdge = (pt.x <= [self resolvedEdgeWidth]);
    self.touchStartedInEdgeZone = inEdge;
    self.touchStartedFullWidth = (!inEdge && allowFullWidth);
    return inEdge || self.touchStartedFullWidth;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (touches.count > 1) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    UITouch *touch = touches.anyObject;
    if (!self.touchEvaluated) {
        [self evaluateTouchStart:touch allowFullWidth:NO];
    }
    if (!self.touchStartedInEdgeZone && !self.touchStartedFullWidth) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    [super touchesBegan:touches withEvent:event];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    if (self.state == UIGestureRecognizerStatePossible &&
        (self.touchStartedInEdgeZone || self.touchStartedFullWidth) &&
        self.view) {
        UITouch *touch = touches.anyObject;
        if (!touch) return;
        CGPoint cur = [touch locationInView:self.view];
        CGFloat dx = cur.x - self.touchStartPoint.x;
        CGFloat dy = cur.y - self.touchStartPoint.y;
        // Fail early on clearly leftward drags or vertical drags so list scrolling/brightness stay instant.
        CGFloat maxDy = self.touchStartedFullWidth ? 2.5 : 10.0;
        CGFloat slope = self.touchStartedFullWidth ? 0.85 : 1.45;
        if (dx < -3.0 ||
            (self.touchStartedFullWidth && fabs(dy) >= 1.5 && fabs(dy) >= fabs(dx) * 0.9) ||
            (fabs(dy) > maxDy && fabs(dy) > MAX(0.0, dx) * slope)) {
            self.state = UIGestureRecognizerStateFailed;
        }
    }
}

- (void)reset {
    self.touchStartedInEdgeZone = NO;
    self.touchStartedFullWidth = NO;
    self.touchEvaluated = NO;
    self.touchStartPoint = CGPointZero;
    [super reset];
}

@end

UIEdgeInsets BNRuntimeSafeAreaInsets(UIView * _Nullable view) {
    if (!view) return UIEdgeInsetsZero;
    static SEL safeSel = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        safeSel = NSSelectorFromString([@"safeArea" stringByAppendingString:@"Insets"]);
    });
    if (safeSel && [view respondsToSelector:safeSel]) {
        typedef UIEdgeInsets (*BNInsetsIMP)(id, SEL);
        IMP imp = [view methodForSelector:safeSel];
        return ((BNInsetsIMP)(void *)imp)(view, safeSel);
    }
    return UIEdgeInsetsZero;
}

#pragma mark - Horizontal Swipe Touch Guard

@interface BNHorizontalPanGuardRecognizer : UIPanGestureRecognizer <UIGestureRecognizerDelegate>
@property (nonatomic, assign) BOOL preserveLeftwardSwipe;
@property (nonatomic, assign) CGPoint touchStartPoint;
@property (nonatomic, assign) BOOL hasTouchStart;
@end

@implementation BNHorizontalPanGuardRecognizer

- (instancetype)initWithPreserveLeftwardSwipe:(BOOL)preserveLeftwardSwipe {
    self = [super initWithTarget:nil action:NULL];
    if (!self) return nil;
    _preserveLeftwardSwipe = preserveLeftwardSwipe;
    self.maximumNumberOfTouches = 1;
    self.cancelsTouchesInView = YES;
    self.delaysTouchesBegan = NO;
    self.delaysTouchesEnded = NO;
    self.delegate = self;
    return self;
}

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
        if (fabs(dy) >= 2.0 && fabs(dy) >= fabs(dx) * 1.1) {
            self.state = UIGestureRecognizerStateFailed;
        }
    }
}

- (void)reset {
    self.hasTouchStart = NO;
    self.touchStartPoint = CGPointZero;
    [super reset];
}

+ (BOOL)viewHasInteractiveHorizontalAncestor:(UIView *)hitView boundedBy:(UIView *)hostView {
    UIView *cursor = hitView;
    while (cursor && cursor != hostView) {
        if ([cursor isKindOfClass:[UISlider class]]) {
            return YES;
        }
        if ([cursor isKindOfClass:[UIScrollView class]]) {
            UIScrollView *sv = (UIScrollView *)cursor;
            if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 2.0) {
                return YES;
            }
        }
        cursor = cursor.superview;
    }
    return NO;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer != self || !self.view) return YES;
    if (self.numberOfTouches > 1) return NO;
    CGPoint velocity = [self velocityInView:self.view];
    CGFloat absX = fabs(velocity.x);
    CGFloat absY = fabs(velocity.y);
    // Reject vertical scrolls and zero-velocity noise immediately for 120fps scroll performance.
    if (absX < 12.0 || absX <= absY * 1.25) {
        return NO;
    }
    if (self.preserveLeftwardSwipe && velocity.x < 0.0) {
        return NO;
    }
    CGPoint location = [self locationInView:self.view];
    UIView *hitView = [self.view hitTest:location withEvent:nil];
    if ([BNHorizontalPanGuardRecognizer viewHasInteractiveHorizontalAncestor:hitView boundedBy:self.view]) {
        return NO;
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (gestureRecognizer != self) return NO;
    if ([otherGestureRecognizer isKindOfClass:[BNLeftEdgePanGestureRecognizer class]] ||
        [otherGestureRecognizer isKindOfClass:[UIScreenEdgePanGestureRecognizer class]]) {
        return YES;
    }
    // Yield to explicit horizontal tab/pager pans (e.g. compact detail tab swipe or segmented swipe).
    if ([otherGestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]] &&
        ![otherGestureRecognizer isKindOfClass:[BNHorizontalPanGuardRecognizer class]] &&
        otherGestureRecognizer.view &&
        otherGestureRecognizer.view != self.view &&
        [self.view isDescendantOfView:otherGestureRecognizer.view]) {
        return YES;
    }
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)gestureRecognizer;
    (void)otherGestureRecognizer;
    return NO;
}

@end

UIPanGestureRecognizer *BNInstallHorizontalSwipeGuard(UIView *view) {
    return BNInstallHorizontalSwipeGuardEx(view, NO);
}

UIPanGestureRecognizer *BNInstallHorizontalSwipeGuardEx(UIView *view, BOOL preserveLeftwardSwipe) {
    BNHorizontalPanGuardRecognizer *guard = [[BNHorizontalPanGuardRecognizer alloc] initWithPreserveLeftwardSwipe:preserveLeftwardSwipe];
    [view addGestureRecognizer:guard];
    return guard;
}

#pragma mark - Bottom-Right System Gesture Scroll Guard

@interface BNBottomRightSystemGestureGuard : UIPanGestureRecognizer <UIGestureRecognizerDelegate>
@property (nonatomic, assign) BOOL touchStartedInCornerZone;
@end

@implementation BNBottomRightSystemGestureGuard

- (instancetype)init {
    self = [super initWithTarget:nil action:NULL];
    if (!self) return nil;
    self.maximumNumberOfTouches = 1;
    self.cancelsTouchesInView = YES;
    self.delaysTouchesBegan = NO;
    self.delaysTouchesEnded = NO;
    self.delegate = self;
    return self;
}

- (void)reset {
    self.touchStartedInCornerZone = NO;
    [super reset];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer != self) return YES;
    UIView *coord = self.view.window ?: self.view;
    if (!coord) {
        self.touchStartedInCornerZone = NO;
        return NO;
    }
    CGSize sz = coord.bounds.size;
    CGPoint pt = [touch locationInView:coord];
    BOOL inZone = (pt.y >= sz.height - 28.0 && (pt.x <= sz.width * 0.28 || pt.x >= sz.width * 0.72));
    self.touchStartedInCornerZone = inZone;
    return inZone;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer != self || !self.view) return YES;
    if (self.numberOfTouches > 1) return NO;
    CGPoint velocity = [self velocityInView:self.view];
    return (velocity.y < -15.0 && fabs(velocity.y) >= fabs(velocity.x) * 0.8);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (gestureRecognizer != self || !self.touchStartedInCornerZone) return NO;
    if ([otherGestureRecognizer.view isKindOfClass:[UIScrollView class]] &&
        otherGestureRecognizer == ((UIScrollView *)otherGestureRecognizer.view).panGestureRecognizer) {
        return YES;
    }
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)gestureRecognizer;
    (void)otherGestureRecognizer;
    return NO;
}

@end

#pragma mark - Navigation Slide Animator

@interface BNNavSlideTransitionAnimator : NSObject <UIViewControllerAnimatedTransitioning>
@property (nonatomic, assign) UINavigationControllerOperation operation;
- (instancetype)initWithOperation:(UINavigationControllerOperation)operation;
@end

@implementation BNNavSlideTransitionAnimator

- (instancetype)initWithOperation:(UINavigationControllerOperation)operation {
    self = [super init];
    if (!self) return nil;
    _operation = operation;
    return self;
}

- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)transitionContext {
    if ([BNTheme sharedTheme].reduceMotion) return 0.01;
    return [transitionContext isInteractive] ? 0.30 : BNMotionPage;
}

- (void)animateTransition:(id<UIViewControllerContextTransitioning>)transitionContext {
    UIViewController *fromVC = [transitionContext viewControllerForKey:UITransitionContextFromViewControllerKey];
    UIViewController *toVC = [transitionContext viewControllerForKey:UITransitionContextToViewControllerKey];
    UIView *container = [transitionContext containerView];
    UIView *fromView = [transitionContext viewForKey:UITransitionContextFromViewKey] ?: fromVC.view;
    UIView *toView = [transitionContext viewForKey:UITransitionContextToViewKey] ?: toVC.view;
    CGRect finalFrame = [transitionContext finalFrameForViewController:toVC];
    if (CGRectIsEmpty(finalFrame)) finalFrame = container.bounds;

    CGFloat width = MAX(1.0, CGRectGetWidth(finalFrame));
    BOOL isPush = (self.operation == UINavigationControllerOperationPush);
    UIView *topView = isPush ? toView : fromView;

    UIView *dimView = [[UIView alloc] initWithFrame:finalFrame];
    dimView.backgroundColor = [[[BNTheme sharedTheme] color:BNColorRoleOverlay] colorWithAlphaComponent:0.26];
    dimView.userInteractionEnabled = NO;

    [UIView performWithoutAnimation:^{
        if (isPush) {
            fromView.transform = CGAffineTransformIdentity;
            fromView.frame = finalFrame;
            toView.transform = CGAffineTransformIdentity;
            toView.frame = finalFrame;
            [container insertSubview:dimView aboveSubview:fromView];
            [container insertSubview:toView aboveSubview:dimView];
            [toView setNeedsLayout];
            [toView layoutIfNeeded];
            toView.transform = CGAffineTransformMakeTranslation(width, 0.0);
            dimView.alpha = 0.0;
        } else {
            toView.transform = CGAffineTransformIdentity;
            toView.frame = finalFrame;
            fromView.transform = CGAffineTransformIdentity;
            fromView.frame = finalFrame;
            [container insertSubview:toView belowSubview:fromView];
            [container insertSubview:dimView aboveSubview:toView];
            [toView setNeedsLayout];
            [toView layoutIfNeeded];
            toView.transform = CGAffineTransformMakeTranslation(-width * BNMotionParallaxRatio, 0.0);
            dimView.alpha = 1.0;
        }
        topView.layer.shadowColor = UIColor.blackColor.CGColor;
        topView.layer.shadowOpacity = 0.16f;
        topView.layer.shadowRadius = 10.0f;
        topView.layer.shadowOffset = CGSizeMake(-3.0, 0.0);
        topView.layer.shadowPath = [UIBezierPath bezierPathWithRect:finalFrame].CGPath;
    }];

    NSTimeInterval duration = [self transitionDuration:transitionContext];
    BOOL interactive = [transitionContext isInteractive];
    BOOL reduce = [BNTheme sharedTheme].reduceMotion;
    void (^animateBlock)(void) = ^{
        if (isPush) {
            toView.transform = CGAffineTransformIdentity;
            fromView.transform = CGAffineTransformMakeTranslation(-width * BNMotionParallaxRatio, 0.0);
            dimView.alpha = 1.0;
        } else {
            fromView.transform = CGAffineTransformMakeTranslation(width, 0.0);
            toView.transform = CGAffineTransformIdentity;
            dimView.alpha = 0.0;
        }
    };
    void (^completeBlock)(BOOL) = ^(BOOL finished) {
        (void)finished;
        BOOL cancelled = [transitionContext transitionWasCancelled];
        [dimView removeFromSuperview];
        topView.layer.shadowOpacity = 0.0f;
        topView.layer.shadowPath = NULL;
        fromView.transform = CGAffineTransformIdentity;
        toView.transform = CGAffineTransformIdentity;
        if (isPush) {
            fromView.frame = finalFrame;
            if (cancelled) {
                [toView removeFromSuperview];
            } else {
                toView.frame = finalFrame;
                toView.userInteractionEnabled = YES;
            }
        } else {
            if (cancelled) {
                [toView removeFromSuperview];
                fromView.frame = finalFrame;
            } else {
                toView.frame = finalFrame;
                toView.userInteractionEnabled = YES;
            }
        }
        [transitionContext completeTransition:!cancelled];
    };

    BNTrace(@"nav slide_anim op=%@ dur=%.2f interactive=%d", isPush ? @"push" : @"pop", duration, interactive ? 1 : 0);
    if (interactive || reduce) {
        UIViewAnimationOptions options = interactive
            ? UIViewAnimationOptionCurveLinear
            : UIViewAnimationOptionCurveEaseOut;
        [UIView animateWithDuration:duration delay:0 options:options animations:animateBlock completion:completeBlock];
    } else {
        // Yield once so initial subview layout finishes before Core Animation samples frame 0.
        dispatch_async(dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:duration
                                  delay:0
                 usingSpringWithDamping:BNMotionSpringDamping
                  initialSpringVelocity:0.0
                                options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction
                             animations:animateBlock
                             completion:completeBlock];
        });
    }
}

@end

#pragma mark - Navigation Controller

@interface BNNavigationController () <UIGestureRecognizerDelegate, UINavigationControllerDelegate>
@property (nonatomic, strong, readwrite) BNLeftEdgePanGestureRecognizer *edgePopGesture;
@property (nonatomic, strong, nullable) UIPercentDrivenInteractiveTransition *activeInteraction;
@end

@implementation BNNavigationController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationBarHidden = YES;
    self.delegate = self;
    self.interactivePopGestureRecognizer.delegate = self;
    self.interactivePopGestureRecognizer.enabled = NO;
    self.view.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];

    _edgePopGesture = [[BNLeftEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(handleEdgePop:)];
    _edgePopGesture.maximumNumberOfTouches = 1;
    _edgePopGesture.cancelsTouchesInView = YES;
    _edgePopGesture.delaysTouchesBegan = NO;
    _edgePopGesture.delegate = self;
    [self.view addGestureRecognizer:_edgePopGesture];
    BNTrace(@"nav edge_pop_ready");

    BNBottomRightSystemGestureGuard *bottomRightGuard = [[BNBottomRightSystemGestureGuard alloc] init];
    [self.view addGestureRecognizer:bottomRightGuard];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(themeChanged:)
                                                 name:BNThemeDidChangeNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)themeChanged:(NSNotification *)note {
    (void)note;
    self.view.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];
}

- (void)setInteractivePopEnabled:(BOOL)enabled {
    self.edgePopGesture.enabled = enabled;
}

- (UIViewController *)childForStatusBarStyle {
    return self.topViewController;
}

- (UIViewController *)childForStatusBarHidden {
    return nil;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (BOOL)defaultAllowsFullWidthPopAtView:(nullable UIView *)hitView
                         inViewController:(UIViewController *)top
                            pointInWindow:(CGPoint)windowPoint {
    if (!top || top.presentedViewController != nil) return NO;
    if ([top respondsToSelector:@selector(bn_shouldAllowInteractivePopAtPoint:)]) {
        if (![(id<BNInteractivePopHandling>)top bn_shouldAllowInteractivePopAtPoint:windowPoint]) {
            return NO;
        }
    }
    Class sheetClass = NSClassFromString(@"BNInteractionSheet");
    UIView *cursor = hitView;
    while (cursor) {
        if ([cursor isKindOfClass:[UISlider class]] || [cursor isKindOfClass:[UISwitch class]]) {
            return NO;
        }
        if (([cursor isKindOfClass:[UITextField class]] || [cursor isKindOfClass:[UITextView class]]) &&
            cursor.isFirstResponder) {
            return NO;
        }
        if ([cursor isKindOfClass:[UIScrollView class]]) {
            UIScrollView *sv = (UIScrollView *)cursor;
            if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 2.0) {
                return NO;
            }
        }
        if (sheetClass && [cursor isKindOfClass:sheetClass]) {
            return NO;
        }
        if (cursor == top.view) break;
        cursor = cursor.superview;
    }
    return YES;
}

- (BOOL)allowsFullWidthPopForViewController:(UIViewController *)top atPointInWindow:(CGPoint)windowPoint {
    if (!top || self.viewControllers.count <= 1) return NO;
    if ([top respondsToSelector:@selector(bn_allowsFullWidthInteractivePopAtPoint:)]) {
        return [(id<BNInteractivePopHandling>)top bn_allowsFullWidthInteractivePopAtPoint:windowPoint];
    }
    CGPoint localPt = [top.view convertPoint:windowPoint fromView:nil];
    UIView *hitView = [top.view hitTest:localPt withEvent:nil];
    return [self defaultAllowsFullWidthPopAtView:hitView inViewController:top pointInWindow:windowPoint];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer == self.edgePopGesture) {
        if (!self.edgePopGesture.enabled || self.viewControllers.count <= 1 ||
            self.transitionCoordinator != nil || self.activeInteraction != nil) {
            return NO;
        }
        UIViewController *top = self.topViewController;
        CGPoint windowPoint = [touch locationInView:nil];
        BOOL allowFullWidth = NO;
        if ([top respondsToSelector:@selector(bn_allowsFullWidthInteractivePopAtPoint:)]) {
            allowFullWidth = [(id<BNInteractivePopHandling>)top bn_allowsFullWidthInteractivePopAtPoint:windowPoint];
        } else {
            allowFullWidth = [self defaultAllowsFullWidthPopAtView:touch.view inViewController:top pointInWindow:windowPoint];
        }
        return [self.edgePopGesture evaluateTouchStart:touch allowFullWidth:allowFullWidth];
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer == self.interactivePopGestureRecognizer) {
        return NO;
    }
    if (gestureRecognizer == self.edgePopGesture) {
        if (!self.edgePopGesture.enabled || self.viewControllers.count <= 1 ||
            self.transitionCoordinator != nil || self.activeInteraction != nil) {
            return NO;
        }
        BOOL inEdge = self.edgePopGesture.touchStartedInEdgeZone;
        BOOL fullWidth = self.edgePopGesture.touchStartedFullWidth;
        if (!inEdge && !fullWidth) {
            return NO;
        }
        CGPoint velocity = [self.edgePopGesture velocityInView:self.view];
        CGPoint trans = [self.edgePopGesture translationInView:self.view];
        if (trans.x < 0.0 || (trans.x <= 0.0 && velocity.x <= 0.0)) {
            return NO;
        }
        if (fullWidth) {
            BOOL cleanTrans = (trans.x > 4.0 && trans.x >= fabs(trans.y) * 1.05);
            BOOL cleanVel = (velocity.x > 60.0 && velocity.x >= fabs(velocity.y) * 1.05);
            if (!cleanTrans && !cleanVel) {
                return NO;
            }
        } else {
            BOOL horizByTrans = (trans.x > 0.0 && trans.x >= fabs(trans.y) * 0.55);
            BOOL horizByVel = (velocity.x > 0.0 && velocity.x >= fabs(velocity.y) * 0.55);
            if (!horizByTrans && !horizByVel) {
                return NO;
            }
        }
        UIViewController *top = self.topViewController;
        if ([top respondsToSelector:@selector(bn_shouldAllowInteractivePopAtPoint:)]) {
            CGPoint point = [self.view convertPoint:self.edgePopGesture.touchStartPoint toView:nil];
            return [(id<BNInteractivePopHandling>)top bn_shouldAllowInteractivePopAtPoint:point];
        }
        return YES;
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (gestureRecognizer == self.edgePopGesture &&
        otherGestureRecognizer != self.edgePopGesture &&
        [otherGestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]] &&
        ![otherGestureRecognizer isKindOfClass:[BNBottomRightSystemGestureGuard class]]) {
        return self.edgePopGesture.enabled &&
               self.viewControllers.count > 1 &&
               (self.edgePopGesture.touchStartedInEdgeZone || self.edgePopGesture.touchStartedFullWidth);
    }
    return NO;
}

- (void)handleEdgePop:(BNLeftEdgePanGestureRecognizer *)gesture {
    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    CGFloat tx = MAX(0.0, [gesture translationInView:self.view].x);
    CGFloat progress = MAX(0.0, MIN(1.0, tx / width));
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
            self.activeInteraction = [UIPercentDrivenInteractiveTransition new];
            self.activeInteraction.completionCurve = UIViewAnimationCurveEaseOut;
            [self popViewControllerAnimated:YES];
            break;
        case UIGestureRecognizerStateChanged:
            [self.activeInteraction updateInteractiveTransition:progress];
            break;
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            CGFloat vx = [gesture velocityInView:self.view].x;
            BOOL finish = (gesture.state == UIGestureRecognizerStateEnded) &&
                          (tx >= 88.0 || progress >= 0.16 || vx >= 260.0) &&
                          (vx >= -100.0);
            BNTrace(@"nav edge_pop end start_x=%.0f full_width=%d tx=%.0f vx=%.0f finish=%d",
                    gesture.touchStartPoint.x,
                    gesture.touchStartedFullWidth ? 1 : 0,
                    tx, vx, finish ? 1 : 0);
            [self.activeInteraction updateInteractiveTransition:progress];
            if (finish) {
                [self.activeInteraction finishInteractiveTransition];
            } else {
                [self.activeInteraction cancelInteractiveTransition];
            }
            self.activeInteraction = nil;
            break;
        }
        default:
            break;
    }
}

- (id<UIViewControllerAnimatedTransitioning>)navigationController:(UINavigationController *)navigationController
                                  animationControllerForOperation:(UINavigationControllerOperation)operation
                                               fromViewController:(UIViewController *)fromVC
                                                  toViewController:(UIViewController *)toVC {
    (void)navigationController;
    (void)fromVC;
    (void)toVC;
    if (operation == UINavigationControllerOperationPush || operation == UINavigationControllerOperationPop) {
        return [[BNNavSlideTransitionAnimator alloc] initWithOperation:operation];
    }
    return nil;
}

- (id<UIViewControllerInteractiveTransitioning>)navigationController:(UINavigationController *)navigationController
                         interactionControllerForAnimationController:(id<UIViewControllerAnimatedTransitioning>)animationController {
    (void)navigationController;
    if ([animationController isKindOfClass:BNNavSlideTransitionAnimator.class]) {
        BNNavSlideTransitionAnimator *animator = (BNNavSlideTransitionAnimator *)animationController;
        if (animator.operation == UINavigationControllerOperationPop) {
            return self.activeInteraction;
        }
    }
    return nil;
}

- (void)navigationController:(UINavigationController *)navigationController
       didShowViewController:(UIViewController *)viewController
                    animated:(BOOL)animated {
    (void)navigationController;
    (void)animated;
    self.activeInteraction = nil;
    self.view.userInteractionEnabled = YES;
    viewController.view.userInteractionEnabled = YES;
    if (self.viewControllers.count > 1) {
        CGPoint center = CGPointMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds));
        CGPoint winCenter = [self.view convertPoint:center toView:nil];
        BOOL fullWidth = [self allowsFullWidthPopForViewController:viewController atPointInWindow:winCenter];
        BNTrace(@"nav pop_policy vc=%@ stack=%lu full_width=%d",
                NSStringFromClass(viewController.class),
                (unsigned long)self.viewControllers.count,
                fullWidth ? 1 : 0);
    }
}

@end
