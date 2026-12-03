#import <UIKit/UIKit.h>
#import "BNModels.h"

NS_ASSUME_NONNULL_BEGIN

/// Server-side watch later. It is deliberately independent from favourites:
/// the list and remove action use the watch-later endpoints only.
@interface BNWatchLaterViewController : UIViewController
@property (nonatomic, copy, nullable) void (^videoSelectionHandler)(BNVideo *video);
- (void)applyTheme;
- (void)scrollToTop;
@end

NS_ASSUME_NONNULL_END
