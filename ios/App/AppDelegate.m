#import "AppDelegate.h"
#import "BNRootViewController.h"
#import "BNNavigationController.h"
#import <AVFoundation/AVFoundation.h>
#import "BNTheme.h"
#import "BNImageLoader.h"
#import "BNAccountSession.h"
#import "BNBiliClient.h"
#import "BNNetworkMonitor.h"
#import "BNKeychain.h"
#import "BNTrace.h"
#import "BNAutomation.h"
#import "BNLogManager.h"
#import "BNThemeScheduler.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    [[BNLogManager sharedManager] startSession];
    CGRect screenBounds = [UIScreen mainScreen].bounds;
#if BN_AUTOMATION
    CGSize targetSize = screenBounds.size;
    BOOL hasTargetSize = NO;
    NSString *testOrientation = BNAutomationValue(@"BN_TEST_ORIENTATION");
    if ([testOrientation isEqualToString:@"portrait"]) {
        targetSize = CGSizeMake(MIN(CGRectGetWidth(screenBounds), CGRectGetHeight(screenBounds)),
                                MAX(CGRectGetWidth(screenBounds), CGRectGetHeight(screenBounds)));
        hasTargetSize = YES;
    }
    NSString *testViewport = BNAutomationValue(@"BN_TEST_VIEWPORT");
    if (testViewport.length) {
        NSArray<NSString *> *parts = [testViewport.lowercaseString componentsSeparatedByString:@"x"];
        if (parts.count == 2) {
            CGFloat w = parts[0].doubleValue;
            CGFloat h = parts[1].doubleValue;
            if (w >= 280.0 && h >= 320.0) {
                targetSize = CGSizeMake(w, h);
                hasTargetSize = YES;
            }
        }
    }
    if (hasTargetSize) {
        CGFloat screenW = CGRectGetWidth(screenBounds);
        CGFloat screenH = CGRectGetHeight(screenBounds);
        if (targetSize.width <= screenW + 0.5 && targetSize.height <= screenH + 0.5) {
            CGFloat x = floor((screenW - targetSize.width) / 2.0);
            CGFloat y = floor((screenH - targetSize.height) / 2.0);
            self.window = [[UIWindow alloc] initWithFrame:CGRectMake(x, y, targetSize.width, targetSize.height)];
        } else if (targetSize.height > screenH + 0.5 && targetSize.width <= screenH + 0.5 && targetSize.height <= screenW + 0.5) {
            self.window = [[UIWindow alloc] initWithFrame:screenBounds];
            self.window.bounds = CGRectMake(0, 0, targetSize.width, targetSize.height);
            self.window.center = CGPointMake(CGRectGetMidX(screenBounds), CGRectGetMidY(screenBounds));
            BOOL homeOnLeft = ([UIApplication sharedApplication].statusBarOrientation == UIInterfaceOrientationLandscapeLeft);
            self.window.transform = CGAffineTransformMakeRotation(homeOnLeft ? M_PI_2 : -M_PI_2);
        } else {
            CGFloat w = MIN(targetSize.width, screenW);
            CGFloat h = MIN(targetSize.height, screenH);
            CGFloat x = floor((screenW - w) / 2.0);
            CGFloat y = floor((screenH - h) / 2.0);
            self.window = [[UIWindow alloc] initWithFrame:CGRectMake(x, y, w, h)];
        }
        self.window.clipsToBounds = YES;
    }
#endif
    if (!self.window) {
        self.window = [[UIWindow alloc] initWithFrame:screenBounds];
    }
    [[BNAccountSession sharedSession] restoreFromKeychain];
#if BN_AUTOMATION
    if ([BNAutomationAction(@"BN_DUAL_ACCOUNT_MOCK") isEqualToString:@"1"]) {
        [[BNAccountSession sharedSession] installAutomationMockDualAccountsSingle:NO];
    } else if ([BNAutomationAction(@"BN_SINGLE_ACCOUNT_MOCK") isEqualToString:@"1"]) {
        [[BNAccountSession sharedSession] installAutomationMockDualAccountsSingle:YES];
    }
#endif
    [[BNNetworkMonitor sharedMonitor] startMonitoring];
    [[BNBiliClient sharedClient] warmupSession];
    if ([BNAccountSession sharedSession].loggedInCount > 0 && ![BNAccountSession sharedSession].automationMockActive) {
        [[BNBiliClient sharedClient] refreshAllLoggedInAccountsWithCompletion:^(NSError *error) {
            if (error) BNTrace(@"account refresh failed: %@", error.localizedDescription ?: @"");
        }];
    }
    if ([BNAutomationAction(@"BN_LOGOUT") isEqualToString:@"1"]) {
        [[BNAccountSession sharedSession] logout];
    }
    if ([BNAutomationAction(@"BN_KEYCHAIN_SELFTEST") isEqualToString:@"1"]) {
        NSString *service = @"com.dsh.bilinative.keychain-selftest";
        NSString *account = @"probe";
        NSData *probe = [@"probe" dataUsingEncoding:NSUTF8StringEncoding];
        NSError *saveError = nil;
        BOOL saved = [BNKeychain saveData:probe service:service account:account error:&saveError];
        NSData *readBack = [BNKeychain dataForService:service account:account error:nil];
        BOOL matched = [readBack isEqualToData:probe];
        [BNKeychain deleteService:service account:account error:nil];
        BNTrace(@"keychain_selftest saved=%d read=%d status=%ld", saved, matched, (long)saveError.code);
    }
    BNRootViewController *root = [BNRootViewController new];
    BNNavigationController *navigation = [[BNNavigationController alloc] initWithRootViewController:root];
    self.window.rootViewController = navigation;
    [[BNThemeScheduler sharedScheduler] startMonitoring];
    NSError *audioError = nil;
    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:&audioError];
    if (audioError) BNTrace(@"audio session error: %@", audioError.localizedDescription ?: @"");
    NSString *snapshotDelay = BNAutomationAction(@"BN_SNAPSHOT");
    if (snapshotDelay.length) {
        NSString *snapshotPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"bn_snapshot.png"];
        BNScheduleWindowSnapshot(snapshotDelay.doubleValue, snapshotPath);
    }
    if ([BNAutomationValue(@"BN_KEEP_AWAKE") isEqualToString:@"1"]) {
        [UIApplication sharedApplication].idleTimerDisabled = YES;
    }
    if ([BNAutomationValue(@"BN_HEARTBEAT") isEqualToString:@"1"]) {
        static dispatch_source_t timer;
        static dispatch_queue_t heartbeatQueue;
        heartbeatQueue = dispatch_queue_create("com.dsh.bilinative.heartbeat", DISPATCH_QUEUE_SERIAL);
        timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, heartbeatQueue);
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 0), 2ull * NSEC_PER_SEC, 0);
        dispatch_source_set_event_handler(timer, ^{
            BNTrace(@"heartbeat main=%d", [NSThread isMainThread]);
        });
        dispatch_resume(timer);
    }
    self.window.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];
    self.window.tintColor = [[BNTheme sharedTheme] color:BNColorRoleAccent];
    [self.window makeKeyAndVisible];
    return YES;
}

- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
    if ([url.scheme isEqualToString:@"bilinative"]) {
        BNNavigationController *navigation = (BNNavigationController *)self.window.rootViewController;
        BNRootViewController *root = (BNRootViewController *)navigation.viewControllers.firstObject;
        [root handleURL:url];
        return YES;
    }
    return NO;
}

static void BNHaltActiveScrollViews(UIView *view) {
    if (!view || view.hidden || view.alpha <= 0.01) return;
    if ([view isKindOfClass:[UIScrollView class]]) {
        UIScrollView *sv = (UIScrollView *)view;
        if (sv.isDragging || sv.isTracking || sv.isDecelerating) {
            UIEdgeInsets insets = sv.contentInset;
            CGFloat minX = -insets.left;
            CGFloat minY = -insets.top;
            CGFloat maxX = MAX(minX, sv.contentSize.width - CGRectGetWidth(sv.bounds) + insets.right);
            CGFloat maxY = MAX(minY, sv.contentSize.height - CGRectGetHeight(sv.bounds) + insets.bottom);
            CGPoint current = sv.contentOffset;
            CGPoint clamped = CGPointMake(MAX(minX, MIN(maxX, current.x)),
                                          MAX(minY, MIN(maxY, current.y)));
            [sv setContentOffset:clamped animated:NO];
        }
    }
    for (UIView *sub in view.subviews) {
        BNHaltActiveScrollViews(sub);
    }
}

- (void)applicationWillResignActive:(UIApplication *)application {
    (void)application;
    if (self.window) {
        BNHaltActiveScrollViews(self.window);
    }
}

- (void)applicationWillEnterForeground:(UIApplication *)application {
    (void)application;
    [[BNThemeScheduler sharedScheduler] evaluateScheduleIfNeeded];
}

- (void)applicationDidReceiveMemoryWarning:(UIApplication *)application {
    [[BNImageLoader sharedLoader] clearMemoryCache];
}

@end
