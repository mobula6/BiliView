#import <UIKit/UIKit.h>
#import "BNModels.h"
#import "BNPanelNavigationController.h"

NS_ASSUME_NONNULL_BEGIN

@interface BNVideoDetailViewController : UIViewController <BNPanelContentController>
@property (nonatomic, copy, nullable) void (^tagSelectionHandler)(NSString *tag);
@property (nonatomic, assign) BOOL inlineMode;
@property (nonatomic, copy, nullable) void (^inlineBackHandler)(void);
@property (nonatomic, copy, nullable) void (^inlineOpenUserSpaceHandler)(long long mid, NSString *name, NSString * _Nullable avatar);
@property (nonatomic, copy, nullable) void (^inlineOpenSearchHandler)(NSString *keyword);
@property (nonatomic, copy, nullable) void (^inlineFullscreenChangedHandler)(BOOL fullscreen);
@property (nonatomic, readonly) BOOL isFullscreen;
@property (nonatomic, readonly) BOOL isTransitioningOrInteractiveFullscreen;
- (instancetype)initWithVideo:(BNVideo *)video;
- (void)switchToVideo:(BNVideo *)video;
- (void)pausePlaybackForInlineStack;
- (void)teardownForInlineDismiss;
- (void)beginDeferredInlinePushTransition;
- (void)finishDeferredInlinePushTransition;
- (BOOL)hasInlineStackSwipeBlockerAtPointInWindow:(CGPoint)pointInWindow;
- (void)dismissActiveInlineInputs;
- (void)handleInlineEscapeKey;
#if BN_AUTOMATION
- (NSString *)qaCurrentBvid;
- (BOOL)qaIsCompactVerticalLayout;
- (BOOL)qaIsPlaying;
- (CGRect)qaPlayerFrameInWindow;
- (void)qaSetFullscreen:(BOOL)fullscreen;
- (nullable UIView *)qaInlineFullscreenPinchHost;
- (void)qaRunInteractivePinchShrink;
#endif
@end

NS_ASSUME_NONNULL_END
