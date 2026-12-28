#import <UIKit/UIKit.h>
#import "BNPersonalModels.h"

NS_ASSUME_NONNULL_BEGIN

@interface BNDynamicCell : UITableViewCell
@property (nonatomic, copy, nullable) void (^videoHandler)(BNVideo *video);
@property (nonatomic, copy, nullable) void (^detailHandler)(BNDynamicItem *item);
@property (nonatomic, copy, nullable) void (^commentHandler)(BNDynamicItem *item);
@property (nonatomic, copy, nullable) void (^quoteHandler)(BNDynamicItem *origin);
@property (nonatomic, copy, nullable) void (^imageHandler)(NSArray<NSString *> *urls, NSInteger index);
@property (nonatomic, copy, nullable) void (^authorHandler)(long long mid, NSString *name, NSString *avatar);
- (void)configureWithItem:(BNDynamicItem *)item width:(CGFloat)width dualColumn:(BOOL)dualColumn;
- (void)applyTheme;
+ (CGFloat)heightForItem:(BNDynamicItem *)item width:(CGFloat)width dualColumn:(BOOL)dualColumn;
@end

/// Followed-UP dynamics. One compact reading feed: text, image grid, video
/// attachment and forward quote each have their own layout rather than every
/// item becoming a giant video card.
@interface BNDynamicViewController : UIViewController
@property (nonatomic, copy, nullable) void (^videoSelectionHandler)(BNVideo *video);
- (void)applyTheme;
- (void)scrollToTop;
@end

NS_ASSUME_NONNULL_END
