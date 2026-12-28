#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Compact iOS 10.3.3 frosted-glass popover anchored above the composer's
/// account avatar button, enabling dual-SIM-style per-comment sender selection
/// without disturbing playback, scroll position, or typed text.
@interface BNCommentAccountPopoverView : UIView

+ (instancetype)presentInView:(UIView *)hostView
                   anchorRect:(CGRect)anchorRect
                 selectedSlot:(NSInteger)selectedSlot
                selectHandler:(void (^)(NSInteger slot))selectHandler
            addAccountHandler:(void (^)(NSInteger targetSlot))addAccountHandler
               dismissHandler:(nullable void (^)(void))dismissHandler;

- (void)dismissAnimated:(BOOL)animated;

@end

NS_ASSUME_NONNULL_END
