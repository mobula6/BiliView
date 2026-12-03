#import <UIKit/UIKit.h>
#import "BNModels.h"

NS_ASSUME_NONNULL_BEGIN

/// Favourite folders as an iPad master-detail page: folders stay on the left,
/// the selected folder's videos use the shared grid on the right. Switching a
/// folder never pushes a second page per folder.
@interface BNFavoritesViewController : UIViewController
@property (nonatomic, copy, nullable) void (^videoSelectionHandler)(BNVideo *video);
- (void)applyTheme;
- (void)scrollToTop;
@end

FOUNDATION_EXPORT NSNotificationName const BNFavoriteDidChangeNotification;

NS_ASSUME_NONNULL_END
