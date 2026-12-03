#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface BNRootViewController : UIViewController
- (void)handleURL:(NSURL *)url;
- (void)openSearchWithKeyword:(NSString *)keyword;
@end

NS_ASSUME_NONNULL_END
