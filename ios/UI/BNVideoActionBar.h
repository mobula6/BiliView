#import <UIKit/UIKit.h>
#import "BNSocial.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, BNSocialAction) {
    BNSocialActionLike = 0,
    BNSocialActionDislike,
    BNSocialActionCoin,
    BNSocialActionFavorite,
    BNSocialActionShare,
};

/// Video social actions. Visual state is small; hit areas stay 44pt.
@interface BNVideoActionBar : UIView
@property (nonatomic, copy, nullable) void (^actionHandler)(BNSocialAction action);
@property (nonatomic, copy, nullable) void (^tripleActionHandler)(void);
- (void)applySocial:(BNVideoSocial *)social;
- (void)applyTheme;
- (void)playTriplePreviewAnimationForTesting;
@end

NS_ASSUME_NONNULL_END
