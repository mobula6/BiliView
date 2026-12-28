#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface BNUpdateChecker : NSObject

+ (instancetype)sharedChecker;

@property (nonatomic, copy, readonly) NSString *githubRepoSlug;
@property (nonatomic, readonly, getter=isRepoConfigured) BOOL repoConfigured;
@property (nonatomic, readonly, nullable) NSURL *githubRepoURL;

- (void)checkForUpdatesInteractive:(BOOL)interactive
                fromViewController:(nullable UIViewController *)presenter;

#if BN_AUTOMATION
- (void)runSelfTestIfNeeded;
#endif

@end

NS_ASSUME_NONNULL_END
