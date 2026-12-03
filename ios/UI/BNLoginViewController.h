#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Compact scrim + card. Signed-out shows a real Bilibili QR; signed-in shows
/// the target slot account with an explicit logout confirmation unless
/// `targetSlot` is presented specifically to add/re-authenticate a slot.
@interface BNLoginViewController : UIViewController

+ (void)presentFromViewController:(UIViewController *)host
                       completion:(nullable void (^)(BOOL loggedIn))completion;

+ (void)presentFromViewController:(UIViewController *)host
                       targetSlot:(NSInteger)targetSlot
                       completion:(nullable void (^)(BOOL loggedIn))completion;

@end

NS_ASSUME_NONNULL_END
