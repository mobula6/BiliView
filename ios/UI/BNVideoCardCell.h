#import <UIKit/UIKit.h>
#import "BNModels.h"
#import "BNComponents.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, BNVideoCardStyle) {
    BNVideoCardStyleDefault = 0,
    BNVideoCardStyleRecommend,
    BNVideoCardStyleDynamic,
};

@interface BNVideoCardCell : UICollectionViewCell
@property (nonatomic, readonly, nullable) BNVideo *video;
@property (nonatomic, assign) BNVideoCardStyle cardStyle;
/// Opt-in compact UP主 avatar beside authorLabel (used by Dynamic video grid).
@property (nonatomic, assign) BOOL showsAuthorAvatar;
@property (nonatomic, strong, nullable) UIColor *surfaceBackgroundColor;
/// `status` is shown as a small capsule on the cover (history time, etc.).
/// `progress` is 0...1; values <= 0 hide the watched bar.
- (void)configureWithVideo:(BNVideo *)video status:(nullable NSString *)status progress:(double)progress;
- (void)configureWithVideo:(BNVideo *)video;
/// Watch later / favourite content only: a 44pt remove control appears over
/// the cover. The handler is called with this cell's video.
- (void)setRemoveHandler:(nullable void (^)(BNVideo *video))handler;
/// Optional in-place cover long-press "not interested" Gaussian blur overlay
/// (used by Recommend / Popular home feeds).
@property (nonatomic, copy, nullable) void (^notInterestedHandler)(BNVideo *video);
@property (nonatomic, copy, nullable) void (^notInterestedOverlayWillShowHandler)(BNVideoCardCell *cell);
@property (nonatomic, readonly, getter=isNotInterestedOverlayVisible) BOOL notInterestedOverlayVisible;
- (void)setNotInterestedOverlayVisible:(BOOL)visible animated:(BOOL)animated;
/// Multi-select edit mode: shows a circular selection badge and hides the
/// single-item remove button.
- (void)setEditingMode:(BOOL)editing selected:(BOOL)selected;
- (void)setSkeleton:(BOOL)skeleton;
- (void)applyTheme;
@end

/// List-mode counterpart to BNVideoCardCell with native multi-select ring and badge.
@interface BNSelectableVideoRowCell : BNVideoRowCell
- (void)setEditingMode:(BOOL)editing selected:(BOOL)selected;
@end

NS_ASSUME_NONNULL_END
