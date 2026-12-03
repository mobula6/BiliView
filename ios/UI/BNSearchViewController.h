#import <UIKit/UIKit.h>
#import "BNModels.h"

NS_ASSUME_NONNULL_BEGIN

@interface BNSearchViewController : UIViewController
@property (nonatomic, copy, nullable) void (^videoSelectionHandler)(BNVideo *video);
@property (nonatomic, copy, nullable) void (^userSelectionHandler)(long long mid, NSString *name, NSString * _Nullable avatar);
@property (nonatomic, assign) BOOL inlineMode;
@property (nonatomic, copy, nullable) void (^inlineBackHandler)(void);
@property (nonatomic, copy, nullable) UIColor * _Nullable (^inlineBackgroundColorProvider)(void);
- (void)searchKeyword:(NSString *)keyword;
- (void)applyTheme;
- (void)scrollToTop;
- (void)dismissActiveInput;
- (BOOL)hasHorizontalSwipeBlockerAtPointInWindow:(CGPoint)pointInWindow;
#if BN_AUTOMATION
- (NSInteger)qaVideoResultCount;
- (nullable NSString *)qaSelectFirstVideoExcludingBvid:(nullable NSString *)excludeBvid;
- (void)qaSwitchToUsersTabAndLoad;
- (NSInteger)qaUserResultCount;
#endif
@end

NS_ASSUME_NONNULL_END
