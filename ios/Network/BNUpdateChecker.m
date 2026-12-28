#import "BNUpdateChecker.h"
#import "BNCore.h"
#import "BNComponents.h"
#import "BNAutomation.h"
#import "BNTrace.h"

static NSString * const BNUpdateDefaultRepoSlug = @"mobula6/BiliView";
static NSString * const BNUpdateLastCheckKey = @"BNUpdateLastCheckTs";
static NSString * const BNUpdateIgnoredVersionKey = @"BNUpdateIgnoredVersion";
static const NSTimeInterval BNUpdateQuietThrottleSeconds = 6.0 * 3600.0;

@interface BNUpdateChecker ()
@property (nonatomic, assign) BOOL checking;
@property (nonatomic, strong) NSURLSession *session;
@end

@implementation BNUpdateChecker

+ (instancetype)sharedChecker {
    static BNUpdateChecker *checker;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        checker = [[BNUpdateChecker alloc] init];
    });
    return checker;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.timeoutIntervalForRequest = 10.0;
    config.timeoutIntervalForResource = 15.0;
    _session = [NSURLSession sessionWithConfiguration:config];
    return self;
}

+ (BOOL)isValidGitHubSlug:(NSString *)slug {
    if (!slug.length) return NO;
    NSArray<NSString *> *parts = [slug componentsSeparatedByString:@"/"];
    if (parts.count != 2) return NO;
    NSString *owner = parts[0];
    NSString *repo = parts[1];
    if (!owner.length || !repo.length) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"];
    NSCharacterSet *disallowed = [allowed invertedSet];
    if ([owner rangeOfCharacterFromSet:disallowed].location != NSNotFound) return NO;
    if ([repo rangeOfCharacterFromSet:disallowed].location != NSNotFound) return NO;
    return YES;
}

- (NSString *)githubRepoSlug {
    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    NSString *raw = [info[@"BNGitHubRepo"] isKindOfClass:NSString.class] ? info[@"BNGitHubRepo"] : @"";
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![BNUpdateChecker isValidGitHubSlug:trimmed]) {
        return BNUpdateDefaultRepoSlug;
    }
    return trimmed;
}

- (BOOL)isRepoConfigured {
    NSString *slug = self.githubRepoSlug;
    if (![BNUpdateChecker isValidGitHubSlug:slug]) return NO;
    if ([slug containsString:@"YOUR_GITHUB_USER"]) return NO;
    return YES;
}

- (nullable NSURL *)githubRepoURL {
    if (!self.isRepoConfigured) return nil;
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://github.com/%@", self.githubRepoSlug]];
}

- (NSString *)currentAppVersion {
    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    NSString *ver = [info[@"CFBundleShortVersionString"] isKindOfClass:NSString.class]
        ? info[@"CFBundleShortVersionString"]
        : @"1.0.0";
    return ver.length ? ver : @"1.0.0";
}

- (nullable UIViewController *)resolvedPresenter:(nullable UIViewController *)presenter {
    UIViewController *vc = presenter;
    if (!vc || !vc.view.window) {
        UIWindow *win = [UIApplication sharedApplication].keyWindow;
        if (!win) {
            win = [UIApplication sharedApplication].windows.firstObject;
        }
        vc = win.rootViewController;
    }
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) {
        vc = vc.presentedViewController;
    }
    return vc;
}

- (void)presentUnconfiguredAlertOn:(nullable UIViewController *)presenter {
    UIViewController *host = [self resolvedPresenter:presenter];
    if (!host) {
        BNShowToast(@"请先在构建时配置 BILI_GITHUB_REPO", NO);
        return;
    }
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"尚未配置 GitHub 仓库"
                         message:@"当前版本使用占位仓库地址（YOUR_GITHUB_USER/BiliView）。请在源码构建时设置环境变量 BILI_GITHUB_REPO=\"<用户名>/BiliView\" 重新打包以启用应用内更新检查。"
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [host presentViewController:alert animated:YES completion:nil];
}

- (void)presentUpdateAlertWithPayload:(NSDictionary *)payload
                        fromPresenter:(nullable UIViewController *)presenter {
    UIViewController *host = [self resolvedPresenter:presenter];
    if (!host) return;

    NSString *latest = [payload[@"latest_version"] isKindOfClass:NSString.class] ? payload[@"latest_version"] : @"";
    NSString *tagName = [payload[@"tag_name"] isKindOfClass:NSString.class] ? payload[@"tag_name"] : @"";
    NSString *titleText = [payload[@"title"] isKindOfClass:NSString.class] ? payload[@"title"] : @"";
    NSString *notes = [payload[@"notes"] isKindOfClass:NSString.class] ? payload[@"notes"] : @"";
    NSString *htmlURLStr = [payload[@"html_url"] isKindOfClass:NSString.class] ? payload[@"html_url"] : @"";
    NSString *ipaURLStr = [payload[@"ipa_url"] isKindOfClass:NSString.class] ? payload[@"ipa_url"] : @"";
    long long ipaSize = [payload[@"ipa_size"] respondsToSelector:@selector(longLongValue)]
        ? [payload[@"ipa_size"] longLongValue]
        : 0;

    NSString *displayTag = tagName.length ? tagName : (latest.length ? [NSString stringWithFormat:@"v%@", latest] : @"新版本");
    NSString *heading = titleText.length
        ? [NSString stringWithFormat:@"发现新版本 %@", titleText]
        : [NSString stringWithFormat:@"发现新版本 %@", displayTag];

    NSMutableString *msg = [NSMutableString string];
    if (notes.length) {
        [msg appendString:notes];
    } else {
        [msg appendFormat:@"BiliView %@ 已发布。", displayTag];
    }
    if (ipaSize > 0) {
        double sizeMB = (double)ipaSize / (1024.0 * 1024.0);
        [msg appendFormat:@"\n\n安装包大小：%.1f MB", sizeMB];
    }

    NSString *openStr = htmlURLStr.length ? htmlURLStr : ipaURLStr;
    NSURL *openURL = openStr.length ? [NSURL URLWithString:openStr] : nil;

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:heading
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    if (openURL) {
        [alert addAction:[UIAlertAction actionWithTitle:@"前往 GitHub 下载"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction * _Nonnull action) {
            (void)action;
            [[UIApplication sharedApplication] openURL:openURL options:@{} completionHandler:nil];
        }]];
    }
    if (latest.length) {
        [alert addAction:[UIAlertAction actionWithTitle:@"忽略此版本"
                                                  style:UIAlertActionStyleDestructive
                                                handler:^(UIAlertAction * _Nonnull action) {
            (void)action;
            [[NSUserDefaults standardUserDefaults] setObject:latest forKey:BNUpdateIgnoredVersionKey];
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"稍后" style:UIAlertActionStyleCancel handler:nil]];
    [host presentViewController:alert animated:YES completion:nil];
}

- (void)checkForUpdatesInteractive:(BOOL)interactive
                fromViewController:(nullable UIViewController *)presenter {
    if (!self.isRepoConfigured) {
        if (interactive) {
            [self presentUnconfiguredAlertOn:presenter];
        }
        return;
    }
    if (self.checking) {
        if (interactive) BNShowToast(@"正在检查更新…", NO);
        return;
    }

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (!interactive) {
        NSTimeInterval lastTs = [defaults doubleForKey:BNUpdateLastCheckKey];
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        if (lastTs > 0 && (now - lastTs) < BNUpdateQuietThrottleSeconds) {
            return;
        }
    }

    NSString *slug = self.githubRepoSlug;
    NSString *endpoint = [NSString stringWithFormat:@"https://api.github.com/repos/%@/releases/latest", slug];
    NSURL *url = [NSURL URLWithString:endpoint];
    if (!url) return;

    self.checking = YES;
    NSString *curVersion = [self currentAppVersion];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:10.0];
    [request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [request setValue:[NSString stringWithFormat:@"BiliView-iOS/%@", curVersion] forHTTPHeaderField:@"User-Agent"];

    __weak typeof(self) weakSelf = self;
    __weak typeof(presenter) weakPresenter = presenter;
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request
                                                 completionHandler:^(NSData * _Nullable data,
                                                                     NSURLResponse * _Nullable response,
                                                                     NSError * _Nullable error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
            ? [(NSHTTPURLResponse *)response statusCode]
            : 0;
        NSString *body = (data.length > 0) ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;

        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self.checking = NO;
            if (status == 200 || status == 404) {
                [defaults setDouble:[[NSDate date] timeIntervalSince1970] forKey:BNUpdateLastCheckKey];
            }
            if (error || status != 200 || !body.length) {
                if (interactive) {
                    NSString *msg = (status == 404) ? @"暂无已发布的 Release 版本" : @"检查更新失败，请稍后重试";
                    BNShowToast(msg, status != 404);
                }
                return;
            }
            NSError *parseErr = nil;
            id parsedObj = BNCoreTakeJSON(bili_update_check_parse(curVersion.UTF8String ?: "", body.UTF8String ?: ""), &parseErr);
            if (![parsedObj isKindOfClass:NSDictionary.class]) {
                if (interactive) {
                    BNShowToast(parseErr.localizedDescription ?: @"更新信息解析失败", YES);
                }
                return;
            }
            NSDictionary *info = (NSDictionary *)parsedObj;
            BOOL hasUpdate = [info[@"has_update"] boolValue];
            NSString *latest = [info[@"latest_version"] isKindOfClass:NSString.class] ? info[@"latest_version"] : @"";
            if (!hasUpdate) {
                if (interactive) {
                    BNShowToast(@"当前已是最新版本", NO);
                }
                return;
            }
            if (!interactive && latest.length) {
                NSString *ignored = [defaults stringForKey:BNUpdateIgnoredVersionKey] ?: @"";
                if ([ignored isEqualToString:latest]) {
                    return;
                }
            }
            [self presentUpdateAlertWithPayload:info fromPresenter:weakPresenter];
        });
    }];
    [task resume];
}

#if BN_AUTOMATION
- (void)runSelfTestIfNeeded {
    if (!BNAutomationFlag(@"BN_QA_UPDATE_CHECK")) return;
    NSString *curVersion = [self currentAppVersion];
    NSString *newerJSON = @"{\"tag_name\":\"v9.9.9\",\"name\":\"BiliView v9.9.9\",\"body\":\"测试版本更新说明\",\"html_url\":\"https://github.com/test/BiliView/releases/tag/v9.9.9\",\"draft\":false,\"prerelease\":false,\"assets\":[{\"name\":\"BiliView-9.9.9-iOS10.3.3.ipa\",\"browser_download_url\":\"https://github.com/test/BiliView/releases/download/v9.9.9/BiliView-9.9.9-iOS10.3.3.ipa\",\"size\":1048576}]}";
    id p1 = BNCoreTakeJSON(bili_update_check_parse(curVersion.UTF8String, newerJSON.UTF8String), NULL);
    BOOL newerOK = [p1 isKindOfClass:NSDictionary.class]
        && [p1[@"has_update"] boolValue]
        && [p1[@"ipa_url"] isKindOfClass:NSString.class]
        && [p1[@"ipa_url"] length] > 0;

    NSString *draftJSON = @"{\"tag_name\":\"v9.9.9\",\"html_url\":\"https://github.com/test/BiliView/releases/tag/v9.9.9\",\"draft\":true,\"prerelease\":false}";
    id p2 = BNCoreTakeJSON(bili_update_check_parse(curVersion.UTF8String, draftJSON.UTF8String), NULL);
    BOOL draftBlocked = [p2 isKindOfClass:NSDictionary.class] && ![p2[@"has_update"] boolValue];

    NSString *badURLJSON = @"{\"tag_name\":\"v9.9.9\",\"html_url\":\"https://evil.example/a\",\"draft\":false,\"prerelease\":false,\"assets\":[{\"name\":\"BiliView.ipa\",\"browser_download_url\":\"http://github.com/insecure.ipa\",\"size\":10}]}";
    id p3 = BNCoreTakeJSON(bili_update_check_parse(curVersion.UTF8String, badURLJSON.UTF8String), NULL);
    BOOL badURLBlocked = [p3 isKindOfClass:NSDictionary.class]
        && [p3[@"html_url"] length] == 0
        && [p3[@"ipa_url"] length] == 0;

    BNTrace(@"qa_update_check newer=%d draft=%d bad_url_blocked=%d repo=%@",
            newerOK ? 1 : 0, draftBlocked ? 1 : 0, badURLBlocked ? 1 : 0, self.githubRepoSlug);
}
#endif

@end
