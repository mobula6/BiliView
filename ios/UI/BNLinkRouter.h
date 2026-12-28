#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Native in-app Bilibili link router (videos, dynamics/opus, articles, audio,
/// UP spaces, and b23.tv short redirects). Never opens Bilibili links in Safari.
@interface BNLinkRouter : NSObject

/// Extracts a non-empty search keyword from Bilibili search URLs
/// (`search.bilibili.com`, `bilibili://search`, `/search`, including `?url=` wrappers).
+ (nullable NSString *)searchKeywordFromURL:(nullable NSURL *)url;
+ (BOOL)openURL:(NSURL *)url fromViewController:(UIViewController *)viewController;
+ (BOOL)openBilibiliTarget:(NSString *)rawTarget fromViewController:(UIViewController *)viewController;

@end

NS_ASSUME_NONNULL_END
