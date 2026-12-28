#import <UIKit/UIKit.h>
#import "BNModels.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, BNHomeMode) {
    BNHomeModeRecommend = 0,
    BNHomeModePopular = 1,
};

@interface BNHomeViewController : UIViewController
@property (nonatomic, copy, nullable) void (^videoSelectionHandler)(BNVideo *video);

- (instancetype)initWithMode:(BNHomeMode)mode;
- (void)applyTheme;
- (void)scrollToTop;
- (void)scrollToTopAndRefresh;
@end

NS_ASSUME_NONNULL_END
