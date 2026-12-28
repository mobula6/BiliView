#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const BNDockExpansionDidChangeNotification;
FOUNDATION_EXPORT NSNotificationName const BNDockPositionDidChangeNotification;
FOUNDATION_EXPORT NSNotificationName const BNDockCapsuleDidChangeNotification;
FOUNDATION_EXPORT NSNotificationName const BNDockEdgeHiddenDidChangeNotification;
FOUNDATION_EXPORT NSString * const BNDockPositionDefaultsKey;
FOUNDATION_EXPORT NSString * const BNDockAlignmentDefaultsKey;
FOUNDATION_EXPORT NSString * const BNDockCapsuleDefaultsKey;
FOUNDATION_EXPORT NSString * const BNDockEdgeHiddenDefaultsKey;

typedef NS_ENUM(NSInteger, BNDockPosition) {
    BNDockPositionLeft = 0,
    BNDockPositionRight,
    BNDockPositionTop,
    BNDockPositionBottom,
};

typedef NS_ENUM(NSInteger, BNDockAlignment) {
    BNDockAlignmentStart = 0,  // Left/Right: 偏上 | Top/Bottom: 偏左
    BNDockAlignmentCenter = 1, // Left/Right: 偏中 | Top/Bottom: 中间
    BNDockAlignmentEnd = 2,    // Left/Right: 偏下 | Top/Bottom: 偏右
};

typedef NS_ENUM(NSInteger, BNDockLayoutMode) {
    BNDockLayoutModeLeftRail = 0,
    BNDockLayoutModeRightRail,
    BNDockLayoutModeTopFloating,
    BNDockLayoutModeBottomFloating,
};

FOUNDATION_EXPORT BNDockPosition BNCurrentDockPosition(void);
FOUNDATION_EXPORT BNDockAlignment BNCurrentDockAlignment(void);
FOUNDATION_EXPORT BOOL BNCurrentDockCapsuleMode(void);
FOUNDATION_EXPORT BOOL BNCurrentDockEdgeHidden(void);
FOUNDATION_EXPORT void BNSetDockPosition(BNDockPosition position);
FOUNDATION_EXPORT void BNSetDockPositionAndAlignment(BNDockPosition position, BNDockAlignment alignment);
FOUNDATION_EXPORT void BNSetDockCapsuleMode(BOOL capsule);
FOUNDATION_EXPORT void BNSetDockEdgeHidden(BOOL edgeHidden);
FOUNDATION_EXPORT NSString *BNDockPositionTitle(BNDockPosition position);
FOUNDATION_EXPORT NSString *BNDockAlignmentTitle(BNDockPosition position, BNDockAlignment alignment);

@class BNDockView;

@protocol BNDockViewDelegate <NSObject>
- (void)dock:(BNDockView *)dock didSelectSection:(NSString *)section;
- (void)dockDidToggleTheme:(BNDockView *)dock;
- (void)dockDidToggleCompact:(BNDockView *)dock;
@optional
- (void)dock:(BNDockView *)dock didDoubleTapSection:(NSString *)section;
- (void)dockDidBeginDragging:(BNDockView *)dock atPointInWindow:(CGPoint)point;
- (void)dock:(BNDockView *)dock didDragToPointInWindow:(CGPoint)point;
- (void)dock:(BNDockView *)dock didEndDraggingAtPointInWindow:(CGPoint)point cancelled:(BOOL)cancelled;
- (void)dock:(BNDockView *)dock didToggleCapsuleMode:(BOOL)capsuleMode;
- (void)dock:(BNDockView *)dock didToggleEdgeHidden:(BOOL)edgeHidden;
- (void)dock:(BNDockView *)dock didSetExpanded:(BOOL)expanded;
- (void)dockDidBeginQuickScrub:(BNDockView *)dock;
- (void)dockDidEndQuickScrub:(BNDockView *)dock;
@end

/// The single navigation bar. Floating frosted glass pill along any screen
/// edge (left/right vertical rail or top/bottom floating capsule).
@interface BNDockView : UIView
@property (nonatomic, weak, nullable) id<BNDockViewDelegate> delegate;
@property (nonatomic, assign, getter=isExpanded) BOOL expanded;
@property (nonatomic, assign, getter=isCapsuleMode) BOOL capsuleMode;
@property (nonatomic, assign, getter=isEdgeHidden) BOOL edgeHidden;
@property (nonatomic, assign) BOOL animatingLayoutTransition;
@property (nonatomic, assign) BNDockLayoutMode layoutMode;
@property (nonatomic, assign) CGFloat preferredDensityContainerWidth;
@property (nonatomic, assign, readonly) NSInteger appliedBottomDensity;
@property (nonatomic, copy) NSString *selectedSection;
@property (nonatomic, assign, getter=isDragging) BOOL dragging;
@property (nonatomic, assign, readonly, getter=isScrubbing) BOOL scrubbing;

- (instancetype)initWithSections:(NSArray<NSDictionary<NSString *, NSString *> *> *)sections;
- (void)setExpanded:(BOOL)expanded animated:(BOOL)animated;
- (void)setCapsuleMode:(BOOL)capsuleMode animated:(BOOL)animated;
- (void)prepareCapsuleTransitionTo:(BOOL)capsuleMode;
- (void)applyCapsuleStateForAnimation:(BOOL)capsuleMode;
- (void)applyLayoutMode:(BNDockLayoutMode)layoutMode capsuleModeForAnimation:(BOOL)capsuleMode;
- (void)finishCapsuleTransition;
- (void)updateHorizontalDensityForWidth:(CGFloat)containerWidth;
- (void)syncChromeBackdropAfterSizeTransition;
- (void)setEdgeHidden:(BOOL)edgeHidden animated:(BOOL)animated;
- (void)applyTheme;
- (void)refreshStaticGlassBackdrop;
- (CGFloat)effectiveDockCornerRadiusForSize:(CGSize)size;
#if BN_AUTOMATION
- (void)enterQuickScrubDemoAtIndex:(NSInteger)targetIndex;
- (BOOL)automationIsStatusHidden;
- (CGFloat)automationStatusWidth;
- (BOOL)automationHasChromeCornerAnimation;
- (BOOL)automationHasChromeBoundsAnimation;
- (BOOL)automationHasShadowPathAnimation;
- (BOOL)automationAreCapsuleHiddenViewsSettledHidden;
- (BOOL)automationAreExpandedViewsSettledVisible;
- (BOOL)automationIsSingleEngineLiveBlur;
- (BOOL)automationHasMatchingBlurFrame;
- (BOOL)automationChromeClipsToBounds;
- (BOOL)automationHasNonOverlappingVisibleStackItems;
- (BOOL)automationHasStaleBackdropOrChromeAnimations;
- (CGRect)automationBlurFrame;
- (CGRect)automationChromeBounds;
- (BOOL)automationPresentationHasSafeCornerMargin;
#endif
@end

NS_ASSUME_NONNULL_END
