#import "BNLinkRouter.h"
#import "BNComponents.h"
#import "BNBiliClient.h"
#import "BNVideoDetailViewController.h"
#import "BNDynamicDetailViewController.h"
#import "BNAudioDetailViewController.h"
#import "BNUserSpaceViewController.h"
#import "BNRootViewController.h"
#import "BNSearchViewController.h"

static NSString * const BNLinkUserAgent = @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";

@interface BNShortLinkResolver : NSObject <NSURLSessionTaskDelegate>
@property (nonatomic, copy) void (^completion)(NSURL * _Nullable resolvedURL);
@property (nonatomic, strong, nullable) NSURL *latestURL;
@property (nonatomic, assign) NSInteger hops;
@end

@implementation BNShortLinkResolver

- (void)resolveURL:(NSURL *)url completion:(void (^)(NSURL * _Nullable))completion {
    self.completion = completion;
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.HTTPShouldSetCookies = NO;
    cfg.HTTPCookieStorage = nil;
    cfg.timeoutIntervalForRequest = 10;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:NSOperationQueue.mainQueue];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"GET";
    [req setValue:BNLinkUserAgent forHTTPHeaderField:@"User-Agent"];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        (void)data;
        (void)error;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSURL *finalURL = self.latestURL ?: response.URL;
        void (^cb)(NSURL * _Nullable) = self.completion;
        self.completion = nil;
        [session invalidateAndCancel];
        if (cb) cb(finalURL);
    }];
    [task resume];
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest * _Nullable))completionHandler {
    (void)session;
    (void)response;
    NSURL *nextURL = request.URL;
    if (nextURL) self.latestURL = nextURL;
    self.hops += 1;

    NSString *host = nextURL.host.lowercaseString ?: @"";
    BOOL stillShort = [host hasSuffix:@"b23.tv"] || [host hasSuffix:@"bili2233.cn"] || [host hasSuffix:@"acg.tv"];
    if (!stillShort || self.hops >= 5) {
        // Stop redirecting once we reach a canonical Bilibili URL; avoid fetching web HTML.
        completionHandler(nil);
        [task cancel];
        return;
    }
    NSMutableURLRequest *mutableReq = [request mutableCopy];
    [mutableReq setValue:BNLinkUserAgent forHTTPHeaderField:@"User-Agent"];
    completionHandler(mutableReq);
}

@end

@implementation BNLinkRouter

static NSInteger sRouteGeneration = 0;

+ (nullable UINavigationController *)navigationControllerForViewController:(nullable UIViewController *)vc {
    UIViewController *cursor = vc;
    while (cursor) {
        if ([cursor isKindOfClass:UINavigationController.class]) {
            return (UINavigationController *)cursor;
        }
        if (cursor.navigationController) {
            return cursor.navigationController;
        }
        cursor = cursor.parentViewController;
    }
    UIViewController *root = UIApplication.sharedApplication.keyWindow.rootViewController;
    if ([root isKindOfClass:UINavigationController.class]) {
        return (UINavigationController *)root;
    }
    return root.navigationController;
}

+ (nullable NSString *)firstCaptureInString:(NSString *)text pattern:(NSString *)pattern {
    if (!text.length || !pattern.length) return nil;
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!match || match.numberOfRanges < 2) return nil;
    NSRange r = [match rangeAtIndex:1];
    if (r.location == NSNotFound || r.length == 0) return nil;
    return [text substringWithRange:r];
}

+ (BOOL)isBilibiliHost:(NSString *)host {
    if (!host.length) return NO;
    return [host isEqualToString:@"bilibili.com"] ||
           [host hasSuffix:@".bilibili.com"] ||
           [host isEqualToString:@"b23.tv"] ||
           [host hasSuffix:@".b23.tv"] ||
           [host isEqualToString:@"bili2233.cn"] ||
           [host hasSuffix:@".bili2233.cn"] ||
           [host isEqualToString:@"acg.tv"] ||
           [host hasSuffix:@".acg.tv"];
}

+ (BOOL)isShortRedirectHost:(NSString *)host {
    return [host isEqualToString:@"b23.tv"] ||
           [host hasSuffix:@".b23.tv"] ||
           [host isEqualToString:@"bili2233.cn"] ||
           [host hasSuffix:@".bili2233.cn"] ||
           [host isEqualToString:@"acg.tv"] ||
           [host hasSuffix:@".acg.tv"];
}

+ (void)pushDestination:(UIViewController *)destination
     fromViewController:(nullable UIViewController *)origin {
    dispatch_async(dispatch_get_main_queue(), ^{
        UINavigationController *nav = [self navigationControllerForViewController:origin];
        if (!nav) return;
        if (nav.presentedViewController) {
            [nav dismissViewControllerAnimated:NO completion:nil];
        }

        __weak UINavigationController *weakNav = nav;
        void (^openVideo)(BNVideo *) = ^(BNVideo *video) {
            UINavigationController *strongNav = weakNav;
            if (!strongNav || !video.bvid.length) return;
            BNVideoDetailViewController *detail = [[BNVideoDetailViewController alloc] initWithVideo:video];
            [strongNav pushViewController:detail animated:YES];
        };

        if ([destination isKindOfClass:BNDynamicDetailViewController.class]) {
            ((BNDynamicDetailViewController *)destination).videoSelectionHandler = openVideo;
        } else if ([destination isKindOfClass:BNUserSpaceViewController.class]) {
            ((BNUserSpaceViewController *)destination).videoSelectionHandler = openVideo;
        }
        [nav pushViewController:destination animated:YES];
    });
}

+ (void)openVideoWithBvid:(NSString *)bvid
                     page:(NSInteger)pageNumber
       fromViewController:(nullable UIViewController *)origin {
    if (!bvid.length) return;
    if (pageNumber > 1) {
        sRouteGeneration += 1;
        NSInteger gen = sRouteGeneration;
        [[BNBiliClient sharedClient] fetchVideoDetail:bvid completion:^(BNVideo *video, NSError *error) {
            if (gen != sRouteGeneration) return;
            if (!video) {
                BNVideo *fallback = [[BNVideo alloc] initWithDictionary:@{@"bvid": bvid}];
                [self pushDestination:[[BNVideoDetailViewController alloc] initWithVideo:fallback] fromViewController:origin];
                return;
            }
            for (BNVideoPage *p in video.pages) {
                if (p.page == pageNumber && p.cid > 0) {
                    video.cid = p.cid;
                    break;
                }
            }
            [self pushDestination:[[BNVideoDetailViewController alloc] initWithVideo:video] fromViewController:origin];
        }];
        return;
    }
    BNVideo *video = [[BNVideo alloc] initWithDictionary:@{@"bvid": bvid}];
    [self pushDestination:[[BNVideoDetailViewController alloc] initWithVideo:video] fromViewController:origin];
}

+ (void)openVideoWithAid:(long long)aid
                    page:(NSInteger)pageNumber
      fromViewController:(nullable UIViewController *)origin {
    if (aid <= 0) return;
    sRouteGeneration += 1;
    NSInteger gen = sRouteGeneration;
    [[BNBiliClient sharedClient] fetchVideoDetailForAid:aid completion:^(BNVideo *video, NSError *error) {
        if (gen != sRouteGeneration) return;
        if (error || !video || !video.bvid.length) {
            BNShowToast(error.localizedDescription ?: @"无法打开该视频", YES);
            return;
        }
        if (pageNumber > 1) {
            for (BNVideoPage *p in video.pages) {
                if (p.page == pageNumber && p.cid > 0) {
                    video.cid = p.cid;
                    break;
                }
            }
        }
        [self pushDestination:[[BNVideoDetailViewController alloc] initWithVideo:video] fromViewController:origin];
    }];
}

+ (void)openDynamicWithId:(NSString *)dynamicId
       fromViewController:(nullable UIViewController *)origin {
    if (!dynamicId.length) return;
    sRouteGeneration += 1;
    NSInteger gen = sRouteGeneration;
    [[BNBiliClient sharedClient] fetchDynamicDetailForId:dynamicId completion:^(BNDynamicItem *item, NSError *error) {
        if (gen != sRouteGeneration) return;
        if (error || !item) {
            BNShowToast(error.localizedDescription ?: @"动态内容加载失败", YES);
            return;
        }
        [self pushDestination:[[BNDynamicDetailViewController alloc] initWithItem:item] fromViewController:origin];
    }];
}

+ (void)openArticleWithCvid:(long long)cvid
         fromViewController:(nullable UIViewController *)origin {
    if (cvid <= 0) return;
    sRouteGeneration += 1;
    NSInteger gen = sRouteGeneration;
    [[BNBiliClient sharedClient] fetchArticleDetailForCvid:cvid completion:^(BNDynamicItem *item, NSError *error) {
        if (gen != sRouteGeneration) return;
        if (error || !item) {
            BNShowToast(error.localizedDescription ?: @"专栏内容加载失败", YES);
            return;
        }
        [self pushDestination:[[BNDynamicDetailViewController alloc] initWithItem:item] fromViewController:origin];
    }];
}

+ (NSInteger)queryPageNumberFromURL:(NSURL *)url {
    NSURLComponents *comps = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    for (NSURLQueryItem *item in comps.queryItems) {
        if ([item.name isEqualToString:@"p"] && item.value.integerValue > 0) {
            return item.value.integerValue;
        }
    }
    return 1;
}

+ (nullable NSString *)queryValueNamed:(NSString *)name inURL:(NSURL *)url {
    NSURLComponents *comps = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    for (NSURLQueryItem *item in comps.queryItems) {
        if ([item.name isEqualToString:name] && item.value.length) {
            return item.value;
        }
    }
    return nil;
}

+ (nullable NSString *)searchKeywordFromURL:(nullable NSURL *)url {
    return [self searchKeywordFromURL:url depth:0];
}

+ (nullable NSString *)searchKeywordFromURL:(nullable NSURL *)url depth:(NSInteger)depth {
    if (!url) return nil;
    NSString *wrappedURL = [self queryValueNamed:@"url" inURL:url];
    if (wrappedURL.length && depth < 3) {
        NSURL *inner = [NSURL URLWithString:wrappedURL];
        if (inner && ([self isBilibiliHost:inner.host.lowercaseString ?: @""] ||
                      [inner.scheme.lowercaseString isEqualToString:@"bilibili"])) {
            NSString *innerKW = [self searchKeywordFromURL:inner depth:depth + 1];
            if (innerKW.length) return innerKW;
        }
    }
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    NSString *host = url.host.lowercaseString ?: @"";
    NSString *path = url.path ?: @"";
    BOOL isBiliScheme = [scheme isEqualToString:@"bilibili"];
    BOOL isBiliHost = [self isBilibiliHost:host];
    BOOL isSearchLink = [host isEqualToString:@"search.bilibili.com"] ||
                        (isBiliScheme && [host isEqualToString:@"search"]) ||
                        ((isBiliHost || isBiliScheme) && [path hasPrefix:@"/search"]);
    if (!isSearchLink) return nil;
    NSString *kw = [self queryValueNamed:@"keyword" inURL:url]
        ?: [self queryValueNamed:@"q" inURL:url]
        ?: [self queryValueNamed:@"word" inURL:url];
    if (!kw.length && [path hasPrefix:@"/all/"]) {
        kw = [path substringFromIndex:5];
    }
    NSString *cleanKW = [kw ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return cleanKW.length ? cleanKW : nil;
}

+ (BOOL)openBilibiliTarget:(NSString *)rawTarget fromViewController:(UIViewController *)viewController {
    NSString *trimmed = [rawTarget ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) return NO;

    NSString *bv = [self firstCaptureInString:trimmed pattern:@"^(BV[0-9A-Za-z]{8,14})$"];
    if (bv.length) {
        [self openVideoWithBvid:bv page:1 fromViewController:viewController];
        return YES;
    }
    NSString *av = [self firstCaptureInString:trimmed pattern:@"^av([0-9]+)$"];
    if (av.length) {
        [self openVideoWithAid:av.longLongValue page:1 fromViewController:viewController];
        return YES;
    }
    NSString *cv = [self firstCaptureInString:trimmed pattern:@"^cv([0-9]+)$"];
    if (cv.length) {
        [self openArticleWithCvid:cv.longLongValue fromViewController:viewController];
        return YES;
    }
    NSString *au = [self firstCaptureInString:trimmed pattern:@"^au([0-9]+)$"];
    if (au.length) {
        [self pushDestination:[[BNAudioDetailViewController alloc] initWithAudioSid:au.longLongValue] fromViewController:viewController];
        return YES;
    }

    NSString *normalized = trimmed;
    if ([normalized hasPrefix:@"//"]) {
        normalized = [@"https:" stringByAppendingString:normalized];
    } else if ([normalized rangeOfString:@"://"].location == NSNotFound) {
        normalized = [@"https://" stringByAppendingString:normalized];
    }
    NSURL *url = [NSURL URLWithString:normalized];
    if (!url) {
        NSString *encoded = [normalized stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
        url = encoded.length ? [NSURL URLWithString:encoded] : nil;
    }
    return url ? [self openURL:url fromViewController:viewController] : NO;
}

+ (BOOL)openURL:(NSURL *)url fromViewController:(UIViewController *)viewController {
    return [self openURL:url fromViewController:viewController depth:0];
}

+ (BOOL)openURL:(NSURL *)url fromViewController:(UIViewController *)viewController depth:(NSInteger)depth {
    if (!url) return NO;
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    NSString *host = url.host.lowercaseString ?: @"";
    NSString *path = url.path ?: @"";
    NSString *full = url.absoluteString ?: @"";

    // Unwrap wrapped redirect targets if Bilibili query includes ?url=
    NSString *wrappedURL = [self queryValueNamed:@"url" inURL:url];
    if (wrappedURL.length && depth < 3) {
        NSURL *inner = [NSURL URLWithString:wrappedURL];
        if (inner && ([self isBilibiliHost:inner.host.lowercaseString] || [inner.scheme.lowercaseString isEqualToString:@"bilibili"])) {
            return [self openURL:inner fromViewController:viewController depth:depth + 1];
        }
    }

    BOOL isBiliScheme = [scheme isEqualToString:@"bilibili"];
    BOOL isBiliHost = [self isBilibiliHost:host];
    if (!isBiliScheme && !isBiliHost) {
        return NO;
    }

    // Resolve b23.tv / bili2233.cn / acg.tv short links in-app.
    if ([self isShortRedirectHost:host]) {
        NSString *directBV = [self firstCaptureInString:path pattern:@"^/(BV[0-9A-Za-z]{8,14})(?:[/?#]|$)"];
        if (directBV.length) {
            [self openVideoWithBvid:directBV page:[self queryPageNumberFromURL:url] fromViewController:viewController];
            return YES;
        }
        if (depth >= 4) {
            BNShowToast(@"短链接重定向次数过多", YES);
            return YES;
        }
        sRouteGeneration += 1;
        NSInteger gen = sRouteGeneration;
        BNShortLinkResolver *resolver = [BNShortLinkResolver new];
        [resolver resolveURL:url completion:^(NSURL *resolvedURL) {
            (void)resolver;
            if (gen != sRouteGeneration) return;
            if (!resolvedURL) {
                BNShowToast(@"无法解析该短链接", YES);
                return;
            }
            [self openURL:resolvedURL fromViewController:viewController depth:depth + 1];
        }];
        return YES;
    }

    // 1. Audio (`au12345`, `/audio/au12345`, `bilibili://music/detail/12345`)
    NSString *auId = [self firstCaptureInString:path pattern:@"/(?:audio/)?au([0-9]+)"];
    if (!auId.length && isBiliScheme && [host isEqualToString:@"music"]) {
        auId = [self firstCaptureInString:path pattern:@"/(?:detail/)?([0-9]+)"];
    }
    if (auId.length && auId.longLongValue > 0) {
        [self pushDestination:[[BNAudioDetailViewController alloc] initWithAudioSid:auId.longLongValue] fromViewController:viewController];
        return YES;
    }

    // 2. Article / Column (`/read/cv12345`, `/read/mobile/12345`, `bilibili://article/12345`)
    NSString *cvId = [self firstCaptureInString:path pattern:@"/read/(?:cv|mobile/|mobile-read/cv)([0-9]+)"];
    if (!cvId.length) cvId = [self firstCaptureInString:path pattern:@"^/cv([0-9]+)$"];
    if (!cvId.length && isBiliScheme && [host isEqualToString:@"article"]) {
        cvId = [self firstCaptureInString:path pattern:@"/([0-9]+)"];
    }
    if (cvId.length && cvId.longLongValue > 0) {
        [self openArticleWithCvid:cvId.longLongValue fromViewController:viewController];
        return YES;
    }

    // 3. Dynamic / Opus (`t.bilibili.com/123`, `/opus/123`, `/dynamic/123`, `bilibili://following/detail/123`)
    NSString *dynId = nil;
    if ([host isEqualToString:@"t.bilibili.com"]) {
        dynId = [self firstCaptureInString:path pattern:@"^/([0-9]+)"];
    }
    if (!dynId.length) {
        dynId = [self firstCaptureInString:path pattern:@"/(?:opus|dynamic)/([0-9]+)"];
    }
    if (!dynId.length && isBiliScheme && ([host isEqualToString:@"following"] || [host isEqualToString:@"opus"])) {
        dynId = [self firstCaptureInString:path pattern:@"/(?:detail/)?([0-9]+)"];
    }
    if (dynId.length) {
        [self openDynamicWithId:dynId fromViewController:viewController];
        return YES;
    }

    // 4. User Space (`space.bilibili.com/123`, `/space/123`, `bilibili://space/123`, `bilibili://author/123`)
    NSString *mid = nil;
    if ([host isEqualToString:@"space.bilibili.com"]) {
        mid = [self firstCaptureInString:path pattern:@"^/([0-9]+)"];
    }
    if (!mid.length) {
        mid = [self firstCaptureInString:path pattern:@"/space/([0-9]+)"];
    }
    if (!mid.length && isBiliScheme && ([host isEqualToString:@"space"] || [host isEqualToString:@"author"])) {
        mid = [self firstCaptureInString:path pattern:@"/([0-9]+)"];
    }
    if (mid.length && mid.longLongValue > 0) {
        NSString *userName = [self queryValueNamed:@"name" inURL:url];
        [self pushDestination:[[BNUserSpaceViewController alloc] initWithMid:mid.longLongValue name:userName avatar:nil] fromViewController:viewController];
        return YES;
    }

    // 5. Search (`search.bilibili.com/all?keyword=...`, `bilibili://search?keyword=...`)
    NSString *cleanKW = [self searchKeywordFromURL:url depth:0];
    if (cleanKW.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            UINavigationController *nav = [self navigationControllerForViewController:viewController];
            if (!nav) return;
            if (nav.presentedViewController) {
                [nav dismissViewControllerAnimated:NO completion:nil];
            }
            BNRootViewController *root = nil;
            for (UIViewController *candidate in nav.viewControllers) {
                if ([candidate isKindOfClass:BNRootViewController.class]) {
                    root = (BNRootViewController *)candidate;
                    break;
                }
            }
            if (root && nav.topViewController == root) {
                [root openSearchWithKeyword:cleanKW];
                return;
            }
            BNSearchViewController *search = [BNSearchViewController new];
            __weak UINavigationController *weakNav = nav;
            search.videoSelectionHandler = ^(BNVideo *video) {
                UINavigationController *strongNav = weakNav;
                if (!strongNav || !video.bvid.length) return;
                for (UIViewController *candidate in strongNav.viewControllers) {
                    if ([candidate isKindOfClass:BNVideoDetailViewController.class]) {
                        BNVideoDetailViewController *detail = (BNVideoDetailViewController *)candidate;
                        [detail switchToVideo:video];
                        [strongNav popToViewController:detail animated:YES];
                        return;
                    }
                }
                [strongNav pushViewController:[[BNVideoDetailViewController alloc] initWithVideo:video] animated:YES];
            };
            [nav pushViewController:search animated:YES];
            [search searchKeyword:cleanKW];
        });
        return YES;
    }

    // 6. Video (`BV...`, `/video/av...`, `bilibili://video/...`)
    NSString *bvid = [self firstCaptureInString:full pattern:@"(?:^|[/=?&])(BV[0-9A-Za-z]{8,14})(?:[/?#&]|$)"];
    if (bvid.length) {
        [self openVideoWithBvid:bvid page:[self queryPageNumberFromURL:url] fromViewController:viewController];
        return YES;
    }
    NSString *aid = [self firstCaptureInString:full pattern:@"(?:^|/av|aid=)([0-9]+)(?:[/?#&]|$)"];
    if (!aid.length && isBiliScheme && [host isEqualToString:@"video"]) {
        aid = [self firstCaptureInString:path pattern:@"/([0-9]+)"];
    }
    if (aid.length && aid.longLongValue > 0) {
        [self openVideoWithAid:aid.longLongValue page:[self queryPageNumberFromURL:url] fromViewController:viewController];
        return YES;
    }

    // Never hand Bilibili links off to Safari.
    BNShowToast(@"暂不支持打开该 B 站链接", NO);
    return YES;
}

@end
