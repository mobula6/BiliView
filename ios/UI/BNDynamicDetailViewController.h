#import <UIKit/UIKit.h>
#import "BNPanelNavigationController.h"
#import "BNPersonalModels.h"

NS_ASSUME_NONNULL_BEGIN

/// Single-column continuous detail screen for dynamics and articles (`专栏`).
/// Unifies author/body/media/video/quote/stats rows (Section 0) and interactive
/// comments (Section 1) inside a single 120Hz `BNCommentsViewController` table,
/// participating cleanly in `BNPanelNavigationController` side-panel stacks.
@interface BNDynamicDetailViewController : UIViewController <BNPanelContentController>
@property (nonatomic, copy, nullable) void (^videoSelectionHandler)(BNVideo *video);
@property (nonatomic, copy, nullable) void (^openVideoHandler)(BNVideo *video);
@property (nonatomic, copy, nullable) void (^openUserSpaceHandler)(long long mid, NSString *uname, NSString * _Nullable avatar);
@property (nonatomic, assign) BOOL inlineMode;
@property (nonatomic, assign) BOOL scrollToCommentsOnOpen;
@property (nonatomic, assign) long long suppressAuthorSpaceMid;
@property (nonatomic, copy, nullable) void (^inlineBackHandler)(void);
@property (nonatomic, copy, nullable) void (^openDynamicHandler)(BNDynamicItem *item);
- (instancetype)initWithItem:(BNDynamicItem *)item;
- (BOOL)hasActiveInlineSubOverlay;
- (void)dismissActiveSubOverlaysAnimated:(BOOL)animated;
- (void)applyTheme;
@end

NS_ASSUME_NONNULL_END
