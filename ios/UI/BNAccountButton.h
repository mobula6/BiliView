#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Compact account entry used by page headers. Shows the avatar and name when
/// signed in, otherwise a quiet “登录” pill.
@interface BNAccountButton : UIControl
- (void)applyTheme;
@end

/// Sidebar account card shown at the bottom of the left navigation rail.
@interface BNSidebarAccountCard : UIControl
@property (nonatomic, assign, getter=isCompact) BOOL compact;
- (void)setCompact:(BOOL)compact animated:(BOOL)animated;
- (void)applyTheme;
@end

/// Presents the login/account panel from any view controller.
FOUNDATION_EXPORT void BNPresentAccountPanel(UIViewController *host, void (^ _Nullable completion)(BOOL loggedIn));

NS_ASSUME_NONNULL_END
