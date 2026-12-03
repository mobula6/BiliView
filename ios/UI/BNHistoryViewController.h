#import <UIKit/UIKit.h>
#import "BNModels.h"

NS_ASSUME_NONNULL_BEGIN

/// Server-side watch history for the signed-in account, rendered with the
/// shared video card and grid. Resume position is carried on `BNVideo`.
@interface BNHistoryViewController : UIViewController
@property (nonatomic, copy, nullable) void (^videoSelectionHandler)(BNVideo *video);
- (void)applyTheme;
- (void)scrollToTop;
@end

NS_ASSUME_NONNULL_END
