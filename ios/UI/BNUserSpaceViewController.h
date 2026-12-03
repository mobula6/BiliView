#import <UIKit/UIKit.h>
#import "BNModels.h"
#import "BNPanelNavigationController.h"

NS_ASSUME_NONNULL_BEGIN

/// In-app UP creator space: profile header, follow toggle, video search/sort,
/// and paginated video/dynamic feeds.
@interface BNUserSpaceViewController : UIViewController <BNPanelContentController>

@property (nonatomic, readonly) long long mid;
@property (nonatomic, readonly) BOOL dualColumnMode;
@property (nonatomic, copy, nullable) void (^videoSelectionHandler)(BNVideo *video);
@property (nonatomic, assign) BOOL inlineMode;
@property (nonatomic, assign) BOOL inlineExpandedFullscreen;
@property (nonatomic, assign) BOOL deferDynamicsLoadDuringExpand;
- (void)flushDeferredDynamicsLoadIfNeeded;
@property (nonatomic, copy, nullable) UIColor * _Nullable (^inlineBackgroundColorProvider)(void);
@property (nonatomic, copy, nullable) void (^inlineBackHandler)(void);
@property (nonatomic, copy, nullable) void (^inlineOpenUserSpaceHandler)(long long mid, NSString *name, NSString * _Nullable avatar);
@property (nonatomic, copy, nullable) void (^inlineToggleFullscreenHandler)(BNUserSpaceViewController *space, BOOL wantsFullscreen);
@property (nonatomic, copy, nullable) void (^fullscreenVideoSelectionHandler)(BNVideo *video);
@property (nonatomic, readonly) UIView *inlineHeaderAnchorView;

- (instancetype)initWithMid:(long long)mid
                       name:(nullable NSString *)name
                     avatar:(nullable NSString *)avatar NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithMid:(long long)mid;
- (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
- (void)applyTheme;
- (void)dismissActiveInput;
- (void)closeAllInlineDetails;
- (BOOL)hasHorizontalSwipeBlockerAtPointInWindow:(CGPoint)pointInWindow;
#if BN_AUTOMATION
- (CGPoint)qaVideoContentOffset;
- (void)qaSetVideoContentOffset:(CGPoint)offset;
- (CGFloat)qaVideoContentHeight;
- (CGFloat)qaCurrentHeaderHeight;
- (CGFloat)qaHeaderCollapseProgress;
- (CGFloat)qaVideoMinOffsetY;
- (CGFloat)qaDynamicMinOffsetY;
- (void)qaSwitchToDynamicsTab;
- (NSInteger)qaDynamicCount;
- (BOOL)qaOpenFirstDynamicDetail;
- (BOOL)qaIsVideosColumnHidden;
- (BOOL)qaIsDynamicsColumnHidden;
- (CGRect)qaVideoColumnFrame;
- (CGRect)qaDynamicColumnFrame;
- (nullable BNPanelNavigationController *)qaRightPanelNav;
#endif

@end

NS_ASSUME_NONNULL_END
