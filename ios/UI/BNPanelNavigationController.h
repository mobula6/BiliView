#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class BNPanelNavigationController;

/// Optional lifecycle and swipe-coordination hooks for view controllers hosted
/// inside a `BNPanelNavigationController` side panel stack.
@protocol BNPanelContentController <NSObject>
@optional
/// Unique identity used to avoid pushing a duplicate instance onto the top of
/// the panel stack (e.g. `"reply:<oid>:<type>:<rpid>"`, `"space:<mid>"`, `"search:<kw>"`).
- (nullable NSString *)panelUniqueKey;
- (void)panelWillAppearAnimated:(BOOL)animated;
- (void)panelDidAppear;
- (void)panelWillDisappearAnimated:(BOOL)animated;
/// Called when the controller is permanently removed from the stack (popped or evicted).
- (void)panelTeardownOnPop;
/// Return `NO` to veto full-width interactive right-swipe pop at `pointInView`
/// (in the content controller's own `view` coordinate space).
- (BOOL)panelShouldBeginInteractivePopAtPoint:(CGPoint)pointInView;
/// Called before stack transitions or when the host asks the panel to dismiss
/// keyboards, emoji drawers, or active input overlays.
- (void)panelDismissActiveInputs;
@end

@interface UIViewController (BNPanelNavigation)
/// Walks `parentViewController` links to find the nearest enclosing `BNPanelNavigationController`.
@property (nonatomic, readonly, nullable) BNPanelNavigationController *bn_panelNavigationController;
@end

/// Reusable stack navigation container for iPad side panels (`VideoDetail` right pane,
/// `Dynamic` right column, `UserSpace` fullscreen right column) with spatial push/pop,
/// state preservation on underlying views, and interruptible full-width right-swipe back.
@interface BNPanelNavigationController : UIViewController

@property (nonatomic, copy, readonly) NSArray<UIViewController *> *viewControllers;
@property (nonatomic, strong, readonly, nullable) UIViewController *topViewController;
@property (nonatomic, strong, nullable) UIViewController *rootViewController;
@property (nonatomic, assign) BOOL fullWidthInteractivePopEnabled;
@property (nonatomic, strong, nullable) UIColor *panelBackgroundColor;
@property (nonatomic, copy, nullable) void (^stackDidChangeHandler)(void);
@property (nonatomic, copy, nullable) void (^modalStateChangedHandler)(BOOL active);
@property (nonatomic, assign, readonly) BOOL animatingTransition;

- (instancetype)initWithRootViewController:(nullable UIViewController *)rootViewController;
- (void)setRootViewController:(nullable UIViewController *)rootViewController;
- (void)pushViewController:(UIViewController *)viewController animated:(BOOL)animated;
- (nullable UIViewController *)popViewControllerAnimated:(BOOL)animated;
- (nullable NSArray<UIViewController *> *)popToRootViewControllerAnimated:(BOOL)animated;
- (void)popAllExceptRootAnimated:(BOOL)animated;

/// Temporarily detaches a stacked child view controller's parenting and view for
/// external fullscreen presentation (such as UserSpace split <-> fullscreen)
/// without popping or tearing down its stack entry.
- (void)detachViewControllerForExternalPresentation:(UIViewController *)viewController;
- (void)reattachExternalViewController:(UIViewController *)viewController;

- (void)dismissAllInputs;
- (void)applyTheme;
- (void)setContentModalActive:(BOOL)active;

@end

NS_ASSUME_NONNULL_END
