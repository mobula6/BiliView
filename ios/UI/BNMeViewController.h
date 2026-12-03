#import <UIKit/UIKit.h>
#import "BNModels.h"

NS_ASSUME_NONNULL_BEGIN

/// Account + personal content hub. It is a card-based centre rather than a
/// settings list: identity first, then the four content destinations, then
/// account/settings actions.
@interface BNMeViewController : UIViewController
@property (nonatomic, copy, nullable) void (^videoSelectionHandler)(BNVideo *video);
@property (nonatomic, copy, nullable) void (^sectionHandler)(NSString *section);
- (void)applyTheme;
- (void)scrollToTop;
@end

NS_ASSUME_NONNULL_END
