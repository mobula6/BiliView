#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface BNSettingsViewController : UIViewController
@property (nonatomic, copy, nullable) void (^dockExpansionHandler)(BOOL expanded);
@property (nonatomic, copy, nullable) void (^exitHandler)(void);
- (void)applyTheme;
- (void)scrollToTop;
@end

NS_ASSUME_NONNULL_END
