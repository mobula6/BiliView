#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Allows pushed view controllers (such as fullscreen video playback) to veto
/// the left-edge interactive pop gesture at a given window point, or opt in to
/// mid/right-screen rightward interactive pop.
@protocol BNInteractivePopHandling <NSObject>
@optional
- (BOOL)bn_shouldAllowInteractivePopAtPoint:(CGPoint)point;
- (BOOL)bn_allowsFullWidthInteractivePopAtPoint:(CGPoint)point;
@end

/// Runtime safe-area query compatible with iOS 10.3.3 (returns UIEdgeInsetsZero)
/// through iPadOS 18 / iOS 27 without referencing iOS 11+ compile-time symbols.
UIEdgeInsets BNRuntimeSafeAreaInsets(UIView * _Nullable view);

/// Installs a lightweight directional horizontal-pan touch guard on non-swipeable
/// list or detail views so horizontal swipes cancel cell/row taps without
/// adding overhead to 120fps vertical scrolling or nested horizontal scrollers.
UIPanGestureRecognizer *BNInstallHorizontalSwipeGuard(UIView *view);
UIPanGestureRecognizer *BNInstallHorizontalSwipeGuardEx(UIView *view, BOOL preserveLeftwardSwipe);

/// Left-edge swipe-right recognizer with adaptive activation band (`44–60pt`)
/// that locks its touch-start point in `touchesBegan` so fast bezel swipes and
/// slight diagonal right-hand flicks are never rejected after moving past 36pt.
@interface BNLeftEdgePanGestureRecognizer : UIPanGestureRecognizer
@property (nonatomic, assign) CGFloat edgeActivationWidth;
@property (nonatomic, assign, readonly) CGPoint touchStartPoint;
@property (nonatomic, assign, readonly) BOOL touchStartedInEdgeZone;
@property (nonatomic, assign, readonly) BOOL touchStartedFullWidth;
- (BOOL)evaluateTouchStart:(UITouch *)touch;
- (BOOL)evaluateTouchStart:(UITouch *)touch allowFullWidth:(BOOL)allowFullWidth;
@end

/// Full-screen navigation shell. The bar is hidden because the app has its own
/// dock and page headers; push, pop and left-edge interactive pop transitions
/// stay spatial and GPU-composited.
@interface BNNavigationController : UINavigationController
@property (nonatomic, readonly) BNLeftEdgePanGestureRecognizer *edgePopGesture;
- (void)setInteractivePopEnabled:(BOOL)enabled;
@end

NS_ASSUME_NONNULL_END
