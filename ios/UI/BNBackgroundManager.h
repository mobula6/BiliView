#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const BNBackgroundDidChangeNotification;

typedef NS_ENUM(NSInteger, BNBackgroundMode) {
    BNBackgroundModeNone = 0,
    BNBackgroundModePresetMist = 1,
    BNBackgroundModePresetArch = 2,
    BNBackgroundModeCustom = 3,
};

/// Single owner for user background preferences, bundled minimalist presets,
/// saved custom album wallpaper, and a shared decoded backing UIImage.
@interface BNBackgroundManager : NSObject

@property (nonatomic, assign) BNBackgroundMode mode;
@property (nonatomic, assign) CGFloat dimLevel; // 0.45 .. 0.92
@property (nonatomic, assign) BOOL blurEnabled;
@property (nonatomic, readonly) BOOL hasActiveBackground;
@property (nonatomic, readonly) BOOL hasCustomImage;

+ (instancetype)sharedManager;
- (nullable UIImage *)activeImage;
- (nullable UIImage *)bakedBackdropImageForDark:(BOOL)dark;
- (nullable UIImage *)frostedGlassImageForRect:(CGRect)dockFrame
                               inContainerSize:(CGSize)containerSize
                                          dark:(BOOL)dark;
- (nullable UIImage *)previewThumbnailForMode:(BNBackgroundMode)mode;
- (NSString *)titleForMode:(BNBackgroundMode)mode;
- (NSString *)currentModeTitle;
- (CGFloat)effectiveVeilAlphaForDark:(BOOL)dark;

- (void)setCustomBackgroundImage:(UIImage *)image completion:(nullable void (^)(BOOL saved))completion;
- (void)resetToDefaultMinimalist;
#if BN_AUTOMATION
@property (nonatomic, readonly) NSUInteger qaBackdropBakeCount;
@property (nonatomic, readonly) NSUInteger qaBackdropCacheHitCount;
- (void)qaResetBackdropCounters;
#endif
@end

/// Full-bleed calm backdrop view inserted behind browsing views (never on playback detail).
@interface BNBackdropView : UIView
- (void)refreshAppearance;
@end

/// Attaches a BNBackdropView pinned to all 4 edges at index 0 if one is not already present.
FOUNDATION_EXPORT BNBackdropView *BNAttachBackdropToView(UIView *view);

/// Dedicated Settings subpage to pick/preview curated minimalist or Photo Library backgrounds.
@interface BNBackgroundSettingsViewController : UIViewController
@end

NS_ASSUME_NONNULL_END
