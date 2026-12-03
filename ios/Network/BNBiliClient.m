#import "BNBiliClient.h"
#import "BNCore.h"
#import "BNAccountSession.h"
#import "BNCommentModels.h"
#import "BNCDN.h"
#import "BNHedgedFetcher.h"
#import "BNTrace.h"
#import "BNAutomation.h"

NSNotificationName const BNPopularIndexDidUpdateNotification = @"BNPopularIndexDidUpdateNotification";
NSString * const BNErrorRiskControlKey = @"BNErrorRiskControlKey";
NSString * const BNErrorAuthExpiredKey = @"BNErrorAuthExpiredKey";
NSString * const BNErrorServerCodeKey = @"BNErrorServerCodeKey";

static NSString * const kBNSavedSpiPayload = @"BNSavedSpiPayload";
static NSString * const kBNSavedNavPayload = @"BNSavedNavPayload";
static NSString * const kBNSessionSavedAt = @"BNSessionSavedAt";
static const NSTimeInterval BNSessionCacheAge = 6 * 60 * 60;
static NSTimeInterval BNLastAccountValidation = 0;

static NSString * const BNMozillaUA =
    @"Mozilla/5.0 (iPad; CPU OS 10_3_3 like Mac OS X) AppleWebKit/603.3.8 "
    @"(KHTML, like Gecko) Mobile/14G60";

@interface BNLoginRedirectDelegate : NSObject <NSURLSessionTaskDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *cookies;
@end

@implementation BNLoginRedirectDelegate
- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _cookies = [NSMutableArray array];
    return self;
}
- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest * _Nullable))completionHandler {
    [self collectCookies:response];
    completionHandler(request);
}
- (void)collectCookies:(NSHTTPURLResponse *)response {
    for (NSString *key in response.allHeaderFields) {
        if ([key caseInsensitiveCompare:@"Set-Cookie"] != NSOrderedSame) continue;
        id value = response.allHeaderFields[key];
        if ([value isKindOfClass:NSString.class]) [self.cookies addObject:value];
        else if ([value isKindOfClass:NSArray.class]) {
            for (id item in value) if ([item isKindOfClass:NSString.class]) [self.cookies addObject:item];
        }
    }
}
@end

@interface BNBiliClient ()
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong, readwrite) NSURLSession *cdnSession;
@property (nonatomic, assign) BOOL preparing;
@property (nonatomic, assign) BOOL refreshingAccountInBackground;
@property (nonatomic, strong) NSMutableArray<BNPrepareBlock> *prepareBlocks;
@property (nonatomic, strong) NSMutableArray<NSURLSessionDataTask *> *favTasks;
@property (nonatomic, copy, nullable) NSArray<BNEmotePackage *> *cachedEmotePackages;
@property (nonatomic, strong) NSMutableSet<NSString *> *popularBvids;
@property (nonatomic, assign) NSTimeInterval popularIndexLoadedAt;
@property (nonatomic, assign) BOOL popularIndexLoading;
@end

@implementation BNBiliClient

+ (instancetype)sharedClient {
    static BNBiliClient *client;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        client = [BNBiliClient new];
    });
    return client;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.HTTPShouldSetCookies = NO;
    configuration.HTTPCookieStorage = nil;
    configuration.timeoutIntervalForRequest = 18;
    configuration.timeoutIntervalForResource = 30;
    configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    configuration.HTTPMaximumConnectionsPerHost = 6;
    _session = [NSURLSession sessionWithConfiguration:configuration];

    NSURLSessionConfiguration *cdnConfig = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cdnConfig.HTTPShouldSetCookies = NO;
    cdnConfig.HTTPCookieStorage = nil;
    cdnConfig.timeoutIntervalForRequest = 18;
    cdnConfig.timeoutIntervalForResource = 24;
    cdnConfig.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    cdnConfig.HTTPMaximumConnectionsPerHost = 6;
    _cdnSession = [NSURLSession sessionWithConfiguration:cdnConfig];

    _prepareBlocks = [NSMutableArray array];
    _favTasks = [NSMutableArray array];
    _popularBvids = [NSMutableSet set];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleAccountDidChange:)
                                                 name:BNAccountDidChangeNotification
                                               object:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)handleAccountDidChange:(NSNotification *)note {
    @synchronized (self) {
        self.cachedEmotePackages = nil;
    }
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (![BNAccountSession sharedSession].loggedIn) {
        [defaults removeObjectForKey:kBNSavedNavPayload];
        [defaults removeObjectForKey:kBNSessionSavedAt];
        BNLastAccountValidation = 0;
    } else {
        // Check if cached nav matches the active main account; drop stale nav on main swap.
        NSString *savedNav = [defaults stringForKey:kBNSavedNavPayload];
        if (savedNav.length) {
            NSData *data = [savedNav dataUsingEncoding:NSUTF8StringEncoding];
            id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            long long cachedMid = [root isKindOfClass:NSDictionary.class] && [root[@"data"] isKindOfClass:NSDictionary.class]
                ? [root[@"data"][@"mid"] longLongValue] : 0;
            if (cachedMid > 0 && cachedMid != [BNAccountSession sharedSession].mid) {
                [defaults removeObjectForKey:kBNSavedNavPayload];
                BNLastAccountValidation = 0;
            }
        }
    }
}

#pragma mark - Session preparation

- (void)warmupSession {
    [self prepareWithCompletion:^(NSError *error) {
        if (!error && BNLastAccountValidation <= 0) {
            [self refreshAccountInBackgroundIfNeeded];
        }
    }];
}

- (void)refreshAccountInBackgroundIfNeeded {
    if ([BNAccountSession sharedSession].automationMockActive) return;
    @synchronized (self) {
        if (self.refreshingAccountInBackground) return;
        self.refreshingAccountInBackground = YES;
    }
    [self refreshAccountWithCompletion:^(NSError *error) {
        (void)error;
        @synchronized (self) {
            self.refreshingAccountInBackground = NO;
        }
    }];
}

- (void)prepareWithCompletion:(BNPrepareBlock)completion {
    if (!completion) return;
    @synchronized (self) {
        if (self.preparing) {
            [self.prepareBlocks addObject:[completion copy]];
            return;
        }
        self.preparing = YES;
        [self.prepareBlocks addObject:[completion copy]];
    }

    if (bili_session_ready()) {
        BOOL staleLoggedIn = bili_session_logged_in() != 0
            && ![BNAccountSession sharedSession].automationMockActive
            && [[NSDate date] timeIntervalSince1970] - BNLastAccountValidation >= 300;
        [self finishPreparingWithError:nil];
        if (staleLoggedIn) [self refreshAccountInBackgroundIfNeeded];
        return;
    }
    if ([self restoreCachedSession]) {
        BOOL staleLoggedIn = bili_session_logged_in() != 0
            && ![BNAccountSession sharedSession].automationMockActive
            && [[NSDate date] timeIntervalSince1970] - BNLastAccountValidation >= 300;
        [self finishPreparingWithError:nil];
        if (staleLoggedIn) [self refreshAccountInBackgroundIfNeeded];
        return;
    }

    [self refreshVisitorAndKeys:^(NSError *error) {
        [self finishPreparingWithError:error];
    }];
}

- (BOOL)restoreCachedSession {
    if ([BNAccountSession sharedSession].automationMockActive) {
        return NO;
    }
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSTimeInterval savedAt = [defaults doubleForKey:kBNSessionSavedAt];
    if (savedAt <= 0 || [[NSDate date] timeIntervalSince1970] - savedAt > BNSessionCacheAge) {
        return NO;
    }
    NSString *spi = [defaults stringForKey:kBNSavedSpiPayload];
    NSString *nav = [defaults stringForKey:kBNSavedNavPayload];
    if (!spi.length || !nav.length) return NO;
    if (bili_ingest_spi(spi.UTF8String) != 0) return NO;
    BNAccountSession *session = [BNAccountSession sharedSession];
    if (session.loggedIn) {
        NSData *navData = [nav dataUsingEncoding:NSUTF8StringEncoding];
        id root = navData ? [NSJSONSerialization JSONObjectWithData:navData options:0 error:nil] : nil;
        long long cachedMid = [root isKindOfClass:NSDictionary.class] && [root[@"data"] isKindOfClass:NSDictionary.class]
            ? [root[@"data"][@"mid"] longLongValue] : 0;
        if (session.mid > 0 && cachedMid > 0 && cachedMid != session.mid) {
            return NO;
        }
    }
    if (bili_ingest_nav(nav.UTF8String) != 0) return NO;
    [session refreshFromRust];
    [session updateCoinBalanceFromNavBody:nav];
    return bili_session_ready() == 1;
}

- (void)refreshVisitorAndKeys:(void (^)(NSError * _Nullable))completion {
    void (^fetchNav)(void) = ^{
        NSString *url = BNCoreTakeString(bili_api_nav_url());
        BOOL mockActive = [BNAccountSession sharedSession].automationMockActive;
        NSInteger slot = mockActive ? -2 : [BNAccountSession sharedSession].mainSlot;
        [self rawGET:url accountSlot:slot includeHeaders:NO priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSDictionary *headers, NSError *error) {
            (void)headers;
            if (error || !body.length) {
                completion(error ?: [self errorWithMessage:@"无法获取播放密钥，请稍后重试"]);
                return;
            }
            if (mockActive) {
                if (bili_ingest_nav(body.UTF8String) != 0) {
                    completion([self errorWithMessage:BNCoreLastError()]);
                    return;
                }
                completion(bili_session_ready() ? nil : [self errorWithMessage:@"播放密钥准备失败"]);
                return;
            }
            if (![[BNAccountSession sharedSession] ingestNavBody:body forSlot:slot validated:YES]) {
                completion([self errorWithMessage:BNCoreLastError()]);
                return;
            }
            BNLastAccountValidation = [[NSDate date] timeIntervalSince1970];
            [[NSUserDefaults standardUserDefaults] setObject:body forKey:kBNSavedNavPayload];
            [[NSUserDefaults standardUserDefaults] setDouble:[[NSDate date] timeIntervalSince1970]
                                                      forKey:kBNSessionSavedAt];
            completion(bili_session_ready() ? nil : [self errorWithMessage:@"播放密钥准备失败"]);
        }];
    };

    if (bili_session_has_visitor()) {
        fetchNav();
        return;
    }
    NSString *spiURL = BNCoreTakeString(bili_api_spi_url());
    [self rawGET:spiURL useCookie:NO includeHeaders:NO priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSDictionary *headers, NSError *error) {
        if (error || !body.length) {
            completion(error ?: [self errorWithMessage:@"无法建立访客会话，请稍后重试"]);
            return;
        }
        if (bili_ingest_spi(body.UTF8String) != 0) {
            completion([self errorWithMessage:BNCoreLastError()]);
            return;
        }
        [[NSUserDefaults standardUserDefaults] setObject:body forKey:kBNSavedSpiPayload];
        fetchNav();
    }];
}

- (void)finishPreparingWithError:(NSError *)error {
    NSArray<BNPrepareBlock> *blocks;
    @synchronized (self) {
        self.preparing = NO;
        blocks = self.prepareBlocks.copy;
        [self.prepareBlocks removeAllObjects];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        for (BNPrepareBlock block in blocks) {
            block(error);
        }
    });
}

#pragma mark - HTTP

- (NSString *)cookieHeaderForAccountSlot:(NSInteger)accountSlot {
    if (accountSlot == -2) return nil;
    if (accountSlot < 0) return BNCoreTakeString(bili_session_cookie());
    return BNCoreTakeString(bili_session_cookie_for_slot((int32_t)accountSlot));
}

- (void)rawPOST:(NSString *)urlString
           body:(NSString *)body
      useCookie:(BOOL)useCookie
     completion:(void (^)(NSString *, NSError *))completion {
    [self rawPOST:urlString body:body accountSlot:(useCookie ? -1 : -2) completion:completion];
}

- (void)rawPOST:(NSString *)urlString
           body:(NSString *)body
    accountSlot:(NSInteger)accountSlot
     completion:(void (^)(NSString *, NSError *))completion {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        completion(nil, [self errorWithMessage:@"请求地址无效"]);
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 18;
    [request setValue:BNMozillaUA forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://www.bilibili.com/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"https://www.bilibili.com" forHTTPHeaderField:@"Origin"];
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json, text/plain, */*" forHTTPHeaderField:@"Accept"];
    NSString *cookie = [self cookieHeaderForAccountSlot:accountSlot];
    if (cookie.length) [request setValue:cookie forHTTPHeaderField:@"Cookie"];
    request.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            completion(nil, [self friendlyNetworkError:error]);
            return;
        }
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
            ? ((NSHTTPURLResponse *)response).statusCode : 0;
        if (status < 200 || status >= 300) {
            BOOL risk = (status == 412);
            NSError *httpError = [self errorWithMessage:(risk ? @"请求被暂时限制，请稍后再试" : @"服务暂时不可用，请稍后重试")
                                                 code:status
                                          riskControl:risk
                                          authExpired:(status == 401)];
            completion(nil, httpError);
            return;
        }
        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!text.length) {
            completion(nil, [self errorWithMessage:@"服务返回了空数据，请稍后重试"]);
            return;
        }
        completion(text, nil);
    }];
    task.priority = NSURLSessionTaskPriorityHigh;
    [task resume];
}

- (NSURLSessionDataTask *)rawGET:(NSString *)urlString
                       useCookie:(BOOL)useCookie
                      completion:(void (^)(NSString *, NSError *))completion {
    return [self rawGET:urlString useCookie:useCookie includeHeaders:NO priority:NSURLSessionTaskPriorityDefault completion:^(NSString *body, NSDictionary *headers, NSError *error) {
        completion(body, error);
    }];
}

- (NSURLSessionDataTask *)rawGET:(NSString *)urlString
                       useCookie:(BOOL)useCookie
                        priority:(float)priority
                      completion:(void (^)(NSString *, NSError *))completion {
    return [self rawGET:urlString useCookie:useCookie includeHeaders:NO priority:priority completion:^(NSString *body, NSDictionary *headers, NSError *error) {
        completion(body, error);
    }];
}

- (NSURLSessionDataTask *)rawGET:(NSString *)urlString
                       useCookie:(BOOL)useCookie
                  includeHeaders:(BOOL)includeHeaders
                      completion:(void (^)(NSString *, NSDictionary *, NSError *))completion {
    return [self rawGET:urlString useCookie:useCookie includeHeaders:includeHeaders priority:NSURLSessionTaskPriorityDefault completion:completion];
}

- (NSURLSessionDataTask *)rawGET:(NSString *)urlString
                       useCookie:(BOOL)useCookie
                  includeHeaders:(BOOL)includeHeaders
                        priority:(float)priority
                      completion:(void (^)(NSString *, NSDictionary *, NSError *))completion {
    return [self rawGET:urlString accountSlot:(useCookie ? -1 : -2) includeHeaders:includeHeaders priority:priority completion:completion];
}

- (NSURLSessionDataTask *)rawGET:(NSString *)urlString
                     accountSlot:(NSInteger)accountSlot
                  includeHeaders:(BOOL)includeHeaders
                        priority:(float)priority
                      completion:(void (^)(NSString *, NSDictionary *, NSError *))completion {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        completion(nil, nil, [self errorWithMessage:@"请求地址无效"]);
        return nil;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"GET";
    [request setValue:BNMozillaUA forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://www.bilibili.com/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"https://www.bilibili.com" forHTTPHeaderField:@"Origin"];
    [request setValue:@"application/json, text/plain, */*" forHTTPHeaderField:@"Accept"];
    [request setValue:@"zh-CN,zh;q=0.9" forHTTPHeaderField:@"Accept-Language"];
    NSString *cookie = [self cookieHeaderForAccountSlot:accountSlot];
    if (cookie.length) [request setValue:cookie forHTTPHeaderField:@"Cookie"];
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            if (error.code == NSURLErrorCancelled) {
                completion(nil, nil, error);
                return;
            }
            completion(nil, nil, [self friendlyNetworkError:error]);
            return;
        }
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
            ? ((NSHTTPURLResponse *)response).statusCode : 0;
        if (status < 200 || status >= 300) {
            completion(nil, nil, [self errorWithMessage:status == 412 ? @"请求被暂时限制，请稍后再试"
                                                                  : @"服务暂时不可用，请稍后重试"]);
            return;
        }
        NSString *body = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!body.length) {
            completion(nil, nil, [self errorWithMessage:@"服务返回了空数据，请稍后重试"]);
            return;
        }
        NSDictionary *headers = nil;
        if (includeHeaders && [response isKindOfClass:NSHTTPURLResponse.class]) {
            NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
            NSMutableArray *cookies = [NSMutableArray array];
            for (NSString *key in http.allHeaderFields) {
                if ([key caseInsensitiveCompare:@"Set-Cookie"] == NSOrderedSame) {
                    id value = http.allHeaderFields[key];
                    if ([value isKindOfClass:NSString.class]) {
                        [cookies addObject:value];
                    } else if ([value isKindOfClass:NSArray.class]) {
                        for (id item in value) {
                            if ([item isKindOfClass:NSString.class]) [cookies addObject:item];
                        }
                    }
                }
            }
            headers = cookies.count ? @{@"Set-Cookie": [cookies componentsJoinedByString:@"\n"]} : @{};
        }
        completion(body, headers, nil);
    }];
    task.priority = priority;
    [task resume];
    return task;
}

- (NSError *)friendlyNetworkError:(NSError *)error {
    if (error.code == NSURLErrorNotConnectedToInternet || error.code == NSURLErrorNetworkConnectionLost) {
        return [self errorWithMessage:@"网络不可用，请检查连接后重试"];
    }
    if (error.code == NSURLErrorTimedOut) {
        return [self errorWithMessage:@"连接超时，请稍后重试"];
    }
    return [self errorWithMessage:@"网络请求失败，请稍后重试"];
}

- (NSError *)errorWithMessage:(NSString *)message {
    return [self errorWithMessage:message code:1 riskControl:NO authExpired:NO];
}

- (NSError *)errorWithMessage:(NSString *)message
                         code:(NSInteger)code
                  riskControl:(BOOL)riskControl
                  authExpired:(BOOL)authExpired {
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithCapacity:4];
    info[NSLocalizedDescriptionKey] = message.length ? message : @"请求失败，请稍后重试";
    if (code != 0) info[BNErrorServerCodeKey] = @(code);
    if (riskControl) info[BNErrorRiskControlKey] = @YES;
    if (authExpired) info[BNErrorAuthExpiredKey] = @YES;
    return [NSError errorWithDomain:@"BiliNativeRS.Network"
                               code:(code != 0 ? code : 1)
                           userInfo:info.copy];
}

#pragma mark - Parsing

- (BNApiPage *)pageFromJSON:(id)object error:(NSError **)error {
    if (![object isKindOfClass:NSDictionary.class]) {
        if (error) *error = [self errorWithMessage:@"数据格式异常"];
        return nil;
    }
    NSDictionary *dictionary = object;
    BNApiPage *page = [BNApiPage new];
    page.videos = [BNVideo videosFromItems:dictionary[@"items"]];
    page.hasMore = [dictionary[@"has_more"] boolValue];
    page.total = [dictionary[@"total"] longLongValue];
    return page;
}

- (void)loadFeedURL:(NSString *)url source:(BNFeedSource)source completion:(BNVideoPageBlock)completion {
    if (!url) {
        [self completePage:nil error:[self errorWithMessage:BNCoreLastError()] completion:completion];
        return;
    }
    [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *networkError) {
        if (networkError) {
            [self completePage:nil error:networkError completion:completion];
            return;
        }
        char *json = bili_parse_feed(body.UTF8String, (int32_t)source);
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(json, &parseError);
        BNApiPage *page = [self pageFromJSON:object error:&parseError];
        if (!page) {
            [self completePage:nil error:parseError completion:completion];
            return;
        }
        if (source == BNFeedSourcePopular) {
            @synchronized (self) {
                for (BNVideo *video in page.videos) {
                    video.isPopular = YES;
                    if (video.bvid.length) [self.popularBvids addObject:video.bvid];
                }
                self.popularIndexLoadedAt = [[NSDate date] timeIntervalSince1970];
            }
        } else if (source == BNFeedSourceRecommend) {
            [self annotatePopularVideos:page.videos];
        }
        [self completePage:page error:nil completion:completion];
    }];
}

- (void)completePage:(BNApiPage *)page error:(NSError *)error completion:(BNVideoPageBlock)completion {
    if (!completion) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        completion(page, error);
    });
}

- (void)fetchRecommendAtFreshIndex:(NSInteger)freshIndex completion:(BNVideoPageBlock)completion {
    [self ensurePopularIndexLoaded];
    [self prepareWithCompletion:^(NSError *prepareError) {
        if (prepareError) {
            [self completePage:nil error:prepareError completion:completion];
            return;
        }
        NSString *url = BNCoreTakeString(bili_api_feed_url((int32_t)MAX(freshIndex, 1)));
        [self loadFeedURL:url source:BNFeedSourceRecommend completion:completion];
    }];
}

- (void)ensurePopularIndexLoaded {
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    @synchronized (self) {
        if (self.popularIndexLoading) return;
        if (self.popularBvids.count > 0 && (now - self.popularIndexLoadedAt) < 600.0) return;
        self.popularIndexLoading = YES;
    }
    __weak typeof(self) weakSelf = self;
    void (^absorbBody)(NSString *) = ^(NSString *body) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !body.length) return;
        NSData *jsonData = [body dataUsingEncoding:NSUTF8StringEncoding];
        id parsed = jsonData ? [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil] : nil;
        if (![parsed isKindOfClass:NSDictionary.class]) return;
        NSDictionary *data = [parsed[@"data"] isKindOfClass:NSDictionary.class] ? parsed[@"data"] : nil;
        NSArray *list = [data[@"list"] isKindOfClass:NSArray.class] ? data[@"list"] : nil;
        if (!list.count) return;
        @synchronized (self) {
            for (id entry in list) {
                if (![entry isKindOfClass:NSDictionary.class]) continue;
                NSString *bv = entry[@"bvid"];
                if ([bv isKindOfClass:NSString.class] && bv.length) {
                    [self.popularBvids addObject:bv];
                }
            }
            self.popularIndexLoadedAt = [[NSDate date] timeIntervalSince1970];
        }
    };

    NSString *url1 = @"https://api.bilibili.com/x/web-interface/popular?ps=50&pn=1";
    [self rawGET:url1 useCookie:NO priority:NSURLSessionTaskPriorityLow completion:^(NSString *body1, NSError *error1) {
        if (!error1 && body1.length) absorbBody(body1);
        NSString *url2 = @"https://api.bilibili.com/x/web-interface/popular?ps=50&pn=2";
        [weakSelf rawGET:url2 useCookie:NO priority:NSURLSessionTaskPriorityLow completion:^(NSString *body2, NSError *error2) {
            if (!error2 && body2.length) absorbBody(body2);
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            BOOL updated = NO;
            @synchronized (self) {
                self.popularIndexLoading = NO;
                updated = (self.popularBvids.count > 0);
            }
            if (updated) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [[NSNotificationCenter defaultCenter] postNotificationName:BNPopularIndexDidUpdateNotification object:self];
                });
            }
        }];
    }];
}

- (void)annotatePopularVideos:(NSArray<BNVideo *> *)videos {
    if (!videos.count) return;
    NSSet<NSString *> *popularSet = nil;
    @synchronized (self) {
        if (self.popularBvids.count > 0) {
            popularSet = [self.popularBvids copy];
        }
    }
    if (!popularSet.count) return;
    for (BNVideo *video in videos) {
        if (!video.isPopular && video.bvid.length && [popularSet containsObject:video.bvid]) {
            video.isPopular = YES;
        }
    }
}

- (void)fetchPopularPage:(NSInteger)page completion:(BNVideoPageBlock)completion {
    NSString *url = BNCoreTakeString(bili_api_popular_url((int32_t)MAX(page, 1)));
    [self loadFeedURL:url source:BNFeedSourcePopular completion:completion];
}

- (void)fetchSearchPage:(NSInteger)page keyword:(NSString *)keyword completion:(BNVideoPageBlock)completion {
    [self fetchSearchPage:page keyword:keyword order:nil completion:completion];
}

- (void)fetchSearchPage:(NSInteger)page keyword:(NSString *)keyword order:(NSString *)order completion:(BNVideoPageBlock)completion {
    NSString *clean = [keyword stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!clean.length) {
        [self completePage:nil error:[self errorWithMessage:@"请输入搜索内容"] completion:completion];
        return;
    }
    [self prepareWithCompletion:^(NSError *prepareError) {
        NSString *ord = order.length ? order : @"totalrank";
        NSString *url = BNCoreTakeString(bili_api_search_video_url(clean.UTF8String, (int32_t)MAX(page, 1), ord.UTF8String));
        [self loadFeedURL:url source:BNFeedSourceSearch completion:completion];
    }];
}

- (void)fetchUserSearchPage:(NSInteger)page keyword:(NSString *)keyword completion:(BNUserSearchPageBlock)completion {
    NSString *clean = [keyword stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!clean.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"请输入搜索内容"]);
        });
        return;
    }
    [self prepareWithCompletion:^(NSError *prepareError) {
        NSString *url = BNCoreTakeString(bili_api_search_user_url(clean.UTF8String, (int32_t)MAX(page, 1)));
        if (!url.length) {
            NSError *err = [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, err); });
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
            if (error) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
                return;
            }
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(bili_parse_user_search(body.UTF8String), &parseError);
            BNUserSearchPage *pageObj = nil;
            if ([object isKindOfClass:NSDictionary.class]) {
                pageObj = [BNUserSearchPage new];
                pageObj.users = [BNUserSearchItem usersFromItems:[object[@"items"] isKindOfClass:NSArray.class] ? object[@"items"] : @[]];
                pageObj.hasMore = [object[@"has_more"] boolValue];
            } else if (!parseError) {
                parseError = [self errorWithMessage:@"用户搜索数据异常"];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(pageObj, parseError);
            });
        }];
    }];
}

- (void)fetchSuggestions:(NSString *)term completion:(BNStringsBlock)completion {
    NSString *clean = [term stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!clean.length) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(@[], nil); });
        return;
    }
    NSString *url = BNCoreTakeString(bili_api_suggest_url(clean.UTF8String));
    [self rawGET:url useCookie:NO priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
            return;
        }
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(bili_parse_suggest(body.UTF8String), &parseError);
        NSArray *items = [object isKindOfClass:NSDictionary.class] ? object[@"items"] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion([items isKindOfClass:NSArray.class] ? items : @[], parseError);
        });
    }];
}

- (void)fetchHotSearchesWithCompletion:(BNStringsBlock)completion {
    NSString *url = BNCoreTakeString(bili_api_hot_search_url());
    [self rawGET:url useCookie:NO priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
            return;
        }
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(bili_parse_hot_search(body.UTF8String), &parseError);
        NSArray *items = [object isKindOfClass:NSDictionary.class] ? object[@"items"] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion([items isKindOfClass:NSArray.class] ? items : @[], parseError);
        });
    }];
}

- (void)fetchVideoDetailAtURL:(NSString *)url completion:(BNVideoBlock)completion {
    if (!url.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:BNCoreLastError()]);
        });
        return;
    }
    [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
            return;
        }
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(bili_parse_view(body.UTF8String), &parseError);
        NSDictionary *videoDictionary = [object isKindOfClass:NSDictionary.class] ? object[@"video"] : nil;
        if (![videoDictionary isKindOfClass:NSDictionary.class]) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, parseError); });
            return;
        }
        BNVideo *video = [[BNVideo alloc] initWithDictionary:videoDictionary];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(video, nil); });
    }];
}

- (void)fetchVideoDetail:(NSString *)bvid completion:(BNVideoBlock)completion {
    NSString *url = BNCoreTakeString(bili_api_view_url(bvid.UTF8String));
    [self fetchVideoDetailAtURL:url completion:completion];
}

- (void)fetchVideoDetailForAid:(long long)aid completion:(BNVideoBlock)completion {
    if (aid <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"视频编号无效"]);
        });
        return;
    }
    NSString *url = [NSString stringWithFormat:@"https://api.bilibili.com/x/web-interface/view?aid=%lld", aid];
    [self fetchVideoDetailAtURL:url completion:completion];
}

- (void)fetchRelatedVideosForBvid:(NSString *)bvid completion:(BNVideoPageBlock)completion {
    NSString *url = BNCoreTakeString(bili_api_related_url(bvid.UTF8String));
    if (!url.length) {
        [self completePage:nil error:[self errorWithMessage:BNCoreLastError()] completion:completion];
        return;
    }
    [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityLow completion:^(NSString *body, NSError *error) {
        if (error) {
            [self completePage:nil error:error completion:completion];
            return;
        }
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(bili_parse_related(body.UTF8String), &parseError);
        BNApiPage *page = [self pageFromJSON:object error:&parseError];
        [self completePage:page error:parseError completion:completion];
    }];
}

- (void)fetchTagsForBvid:(NSString *)bvid completion:(BNVideoTagsBlock)completion {
    NSString *url = BNCoreTakeString(bili_api_video_tags_url(bvid.UTF8String));
    if (!url.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(@[], [self errorWithMessage:BNCoreLastError()]);
        });
        return;
    }
    [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityLow completion:^(NSString *body, NSError *error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
            return;
        }
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(bili_parse_video_tags(body.UTF8String), &parseError);
        NSMutableArray<BNVideoTag *> *tags = [NSMutableArray array];
        NSArray *rawTags = [object isKindOfClass:NSDictionary.class] && [object[@"tags"] isKindOfClass:NSArray.class]
            ? object[@"tags"] : @[];
        for (NSDictionary *dict in rawTags) {
            if (![dict isKindOfClass:NSDictionary.class]) continue;
            NSString *name = [dict[@"name"] isKindOfClass:NSString.class] ? dict[@"name"] : @"";
            if (!name.length) continue;
            BNVideoTag *tag = [BNVideoTag new];
            tag.tagId = [dict[@"id"] longLongValue];
            tag.name = name;
            [tags addObject:tag];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(tags.copy, parseError);
        });
    }];
}

- (void)fetchUserSpaceProfileForMid:(long long)mid completion:(BNUserProfileBlock)completion {
    NSString *url = BNCoreTakeString(bili_api_space_card_url(mid));
    if (!url.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:BNCoreLastError()]);
        });
        return;
    }
    [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
            return;
        }
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(bili_parse_space_card(body.UTF8String), &parseError);
        NSDictionary *dict = [object isKindOfClass:NSDictionary.class] ? object[@"profile"] : nil;
        BNUserProfile *profile = [dict isKindOfClass:NSDictionary.class] ? [[BNUserProfile alloc] initWithDictionary:dict] : nil;
        if (!profile && !parseError) parseError = [self errorWithMessage:@"UP主信息格式异常"];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(profile, parseError);
        });
    }];
}

- (void)fetchUserSpaceAccInfoForMid:(long long)mid completion:(BNUserProfileBlock)completion {
    if (mid <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, nil);
        });
        return;
    }
    [self prepareWithCompletion:^(NSError *prepareError) {
        if (prepareError) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, prepareError); });
            return;
        }
        NSString *url = BNCoreTakeString(bili_api_space_acc_info_url(mid));
        if (!url.length) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, nil); });
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityLow completion:^(NSString *body, NSError *error) {
            if (error || !body.length) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
                return;
            }
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(bili_parse_space_acc_info(body.UTF8String), &parseError);
            NSDictionary *dict = [object isKindOfClass:NSDictionary.class] ? object[@"profile"] : nil;
            BNUserProfile *profile = [dict isKindOfClass:NSDictionary.class] ? [[BNUserProfile alloc] initWithDictionary:dict] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(profile, parseError);
            });
        }];
    }];
}

- (void)fetchUserSpaceVideosForMid:(long long)mid
                              page:(NSInteger)page
                             order:(NSString *)order
                           keyword:(NSString *)keyword
                        completion:(BNVideoPageBlock)completion {
    [self prepareWithCompletion:^(NSError *prepareError) {
        if (prepareError) {
            [self completePage:nil error:prepareError completion:completion];
            return;
        }
        NSString *ord = order.length ? order : @"pubdate";
        NSString *kw = keyword ?: @"";
        NSString *url = BNCoreTakeString(bili_api_space_videos_url(mid, (int32_t)MAX(page, 1), ord.UTF8String, kw.UTF8String));
        if (!url.length) {
            [self completePage:nil error:[self errorWithMessage:BNCoreLastError()] completion:completion];
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
            if (error) {
                [self completePage:nil error:error completion:completion];
                return;
            }
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(bili_parse_space_videos(body.UTF8String), &parseError);
            BNApiPage *pageObj = [self pageFromJSON:object error:&parseError];
            [self completePage:pageObj error:parseError completion:completion];
        }];
    }];
}

- (void)fetchPlayURLForBvid:(NSString *)bvid cid:(long long)cid completion:(BNStringBlock)completion {
    [self fetchPlayURLForBvid:bvid cid:cid quality:64 useDASH:NO completion:completion];
}

- (void)fetchPlayURLForBvid:(NSString *)bvid
                         cid:(long long)cid
                     quality:(NSInteger)quality
                     useDASH:(BOOL)useDASH
                  completion:(BNStringBlock)completion {
    if (!bvid.length || cid <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"视频分P信息不完整"]);
        });
        return;
    }
    [self prepareWithCompletion:^(NSError *prepareError) {
        if (prepareError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, prepareError);
            });
            return;
        }
        char *urlText = useDASH
            ? bili_api_dash_playurl_url(bvid.UTF8String, (int64_t)cid, (int32_t)quality)
            : bili_api_playurl_url(bvid.UTF8String, (int64_t)cid, (int32_t)quality);
        NSString *url = BNCoreTakeString(urlText);
        if (!url.length) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, [self errorWithMessage:BNCoreLastError()]);
            });
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(error ? nil : body, error);
            });
        }];
    }];
}

- (void)fetchPlayerSubtitlesForBvid:(NSString *)bvid
                                aid:(long long)aid
                                cid:(long long)cid
                         completion:(void (^)(NSDictionary *, NSError *))completion {
    if (cid <= 0 || (!bvid.length && aid <= 0)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"字幕参数不完整"]);
        });
        return;
    }
    [self prepareWithCompletion:^(NSError *prepareError) {
        if (prepareError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, prepareError);
            });
            return;
        }
        NSString *url = BNCoreTakeString(bili_api_player_v2_url((int64_t)aid, (int64_t)cid, (bvid ?: @"").UTF8String));
        if (!url.length) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, [self errorWithMessage:BNCoreLastError()]);
            });
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityLow completion:^(NSString *body, NSError *error) {
            if (error) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
                return;
            }
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(bili_parse_subtitle_tracks(body.UTF8String), &parseError);
            NSDictionary *dict = [object isKindOfClass:NSDictionary.class] ? object : nil;
            if (!dict && !parseError) parseError = [self errorWithMessage:@"字幕信息解析失败"];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(dict, parseError);
            });
        }];
    }];
}

- (void)fetchSubtitleBCCAtURL:(NSString *)urlString
                   completion:(void (^)(NSArray<NSDictionary *> *, NSError *))completion {
    if (!urlString.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"字幕地址无效"]);
        });
        return;
    }
    [self rawGET:urlString useCookie:NO priority:NSURLSessionTaskPriorityDefault completion:^(NSString *body, NSError *error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
            return;
        }
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(bili_parse_subtitle_bcc(body.UTF8String), &parseError);
        NSArray *cues = [object isKindOfClass:NSDictionary.class] && [object[@"cues"] isKindOfClass:NSArray.class]
            ? object[@"cues"] : nil;
        if (!cues && !parseError) parseError = [self errorWithMessage:@"字幕内容解析失败"];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(cues, parseError);
        });
    }];
}

- (void)fetchVideoshotForBvid:(NSString *)bvid
                          aid:(long long)aid
                          cid:(long long)cid
                   completion:(void (^)(NSDictionary *, NSError *))completion {
    if (cid <= 0 || (!bvid.length && aid <= 0)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"缩略图参数不完整"]);
        });
        return;
    }
    NSString *url = BNCoreTakeString(bili_api_videoshot_url((int64_t)aid, (int64_t)cid, (bvid ?: @"").UTF8String));
    if (!url.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:BNCoreLastError()]);
        });
        return;
    }
    [self rawGET:url useCookie:NO priority:NSURLSessionTaskPriorityLow completion:^(NSString *body, NSError *error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
            return;
        }
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(bili_parse_videoshot(body.UTF8String), &parseError);
        NSDictionary *dict = [object isKindOfClass:NSDictionary.class] ? object : nil;
        if (!dict && !parseError) parseError = [self errorWithMessage:@"缩略图解析失败"];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(dict, parseError);
        });
    }];
}

- (void)fetchOnlineTotalForAid:(long long)aid
                           cid:(long long)cid
                          bvid:(NSString *)bvid
                    completion:(void (^)(NSString *text, NSError *error))completion {
    if (cid <= 0 || (!bvid.length && aid <= 0)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, nil);
        });
        return;
    }
    NSString *url = BNCoreTakeString(bili_api_online_total_url((int64_t)aid, (int64_t)cid, (bvid ?: @"").UTF8String));
    if (!url.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:BNCoreLastError()]);
        });
        return;
    }
    [self rawGET:url useCookie:NO priority:NSURLSessionTaskPriorityLow completion:^(NSString *body, NSError *error) {
        if (error || !body.length) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, error);
            });
            return;
        }
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(bili_parse_online_total(body.UTF8String), &parseError);
        NSDictionary *dict = [object isKindOfClass:NSDictionary.class] ? object : nil;
        NSString *text = [dict[@"text"] isKindOfClass:NSString.class] ? dict[@"text"] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(text.length ? text : nil, parseError);
        });
    }];
}

- (void)rawDataGET:(NSString *)urlString useCookie:(BOOL)useCookie completion:(BNDataBlock)completion {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        completion(nil, [self errorWithMessage:@"请求地址无效"]);
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"GET";
    request.timeoutInterval = 18;
    [request setValue:BNMozillaUA forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://www.bilibili.com/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"https://www.bilibili.com" forHTTPHeaderField:@"Origin"];
    [request setValue:@"application/octet-stream" forHTTPHeaderField:@"Accept"];
    if (useCookie) {
        NSString *cookie = BNCoreTakeString(bili_session_cookie());
        if (cookie.length) [request setValue:cookie forHTTPHeaderField:@"Cookie"];
    }
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            completion(nil, [self friendlyNetworkError:error]);
            return;
        }
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
            ? ((NSHTTPURLResponse *)response).statusCode : 0;
        if (status == 204 || status == 304) {
            completion([NSData data], nil);
            return;
        }
        if (status < 200 || status >= 300) {
            completion(nil, [self errorWithMessage:status == 412 ? @"请求被暂时限制，请稍后再试"
                                                                  : @"弹幕加载失败，请稍后重试"]);
            return;
        }
        completion(data ?: [NSData data], nil);
    }];
    task.priority = NSURLSessionTaskPriorityLow;
    [task resume];
}

- (void)fetchDanmakuSegmentForCid:(long long)cid
                              aid:(long long)aid
                           segment:(NSInteger)segment
                        completion:(BNDataBlock)completion {
    if (cid <= 0 || aid <= 0 || segment <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion([NSData data], nil);
        });
        return;
    }
    NSString *url = BNCoreTakeString(bili_api_danmaku_segment_url(cid, aid, (int32_t)segment));
    if (!url.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:BNCoreLastError()]);
        });
        return;
    }
    [self rawDataGET:url useCookie:YES completion:^(NSData *data, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(error ? nil : (data ?: [NSData data]), error);
        });
    }];
}

- (void)fetchRangeFromURL:(NSString *)urlString
                    start:(long long)start
                      end:(long long)end
               completion:(BNDataBlock)completion {
    if (!urlString.length || start < 0 || end < start) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"视频资源无效"]);
        });
        return;
    }
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"视频资源无效"]);
        });
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"GET";
    request.timeoutInterval = 24;
    [request setValue:BNMozillaUA forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://www.bilibili.com/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"https://www.bilibili.com" forHTTPHeaderField:@"Origin"];
    [request setValue:@"*/*" forHTTPHeaderField:@"Accept"];
    [request setValue:[NSString stringWithFormat:@"bytes=%lld-%lld", start, end] forHTTPHeaderField:@"Range"];
    NSURLSessionDataTask *task = [self.cdnSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, [self friendlyNetworkError:error]);
            });
            return;
        }
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
            ? ((NSHTTPURLResponse *)response).statusCode : 0;
        NSData *wanted = data;
        if (status == 200 && start > 0) {
            if ((long long)data.length <= end) {
                wanted = nil;
            } else {
                wanted = [data subdataWithRange:NSMakeRange((NSUInteger)start, (NSUInteger)(end - start + 1))];
            }
        }
        if ((status != 200 && status != 206) || wanted.length == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, [self errorWithMessage:@"视频资源读取失败，请重试"]);
            });
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(wanted, nil);
        });
    }];
    task.priority = NSURLSessionTaskPriorityHigh;
    [task resume];
}

- (void)fetchRangeFromURLs:(NSArray<NSString *> *)urlStrings
                     start:(long long)start
                       end:(long long)end
                completion:(BNDataBlock)completion {
    NSArray *ordered = BNOrderCDNURLs(urlStrings ?: @[]);
    if (!ordered.count || start < 0 || end < start) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"视频资源无效"]);
        });
        return;
    }
    [BNHedgedFetcher fetchURLs:ordered
                         start:start
                           end:end
                       timeout:6
                    hedgeDelay:0.45
                       session:self.cdnSession
                    completion:^(NSData *data, NSString *winner, NSTimeInterval ttfb, NSArray<NSString *> *failedURLs, NSError *error) {
        for (NSString *url in failedURLs) BNNoteCDNResult(url, NO, 0);
        if (data.length && winner.length) {
            BNNoteCDNResult(winner, YES, ttfb);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(data, nil);
            });
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, error ?: [self errorWithMessage:@"视频资源读取失败，请重试"]);
        });
    }];
}

- (void)fetchLoginQRCodeWithCompletion:(BNStringBlock)completion {
    NSString *url = BNCoreTakeString(bili_api_qr_generate_url());
    [self rawGET:url useCookie:NO priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(error ? nil : body, error);
        });
    }];
}

- (void)pollLoginQRCodeWithCompletion:(BNStringBlock)completion {
    NSString *url = BNCoreTakeString(bili_login_poll_url());
    if (!url.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:BNCoreLastError()]);
        });
        return;
    }
    [self rawGET:url useCookie:NO includeHeaders:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSDictionary *headers, NSError *error) {
        NSString *cookies = headers[@"Set-Cookie"];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!completion) return;
            if (error) {
                completion(nil, error);
                return;
            }
            BNTrace(@"login poll cookie_bytes=%lu has_jct=%d", (unsigned long)cookies.length,
                  [cookies rangeOfString:@"bili_jct"].location != NSNotFound ? 1 : 0);
            char *snapshot = bili_login_parse_poll(body.UTF8String, cookies.length ? cookies.UTF8String : "");
            NSString *text = BNCoreTakeString(snapshot);
            if (!text.length) {
                completion(nil, [self errorWithMessage:BNCoreLastError()]);
                return;
            }
            NSDictionary *parsed = [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            NSDictionary *credential = [parsed isKindOfClass:NSDictionary.class] ? parsed[@"credential"] : nil;
            NSString *jct = [credential isKindOfClass:NSDictionary.class] ? credential[@"bili_jct"] : nil;
            NSString *redirect = [parsed isKindOfClass:NSDictionary.class] ? parsed[@"redirect_url"] : nil;
            BNTrace(@"login confirmed state=%ld cred=%d jct_len=%lu redirect_len=%lu cookie_names=%@",
                  (long)[parsed[@"state"] integerValue], credential ? 1 : 0,
                  (unsigned long)jct.length, (unsigned long)redirect.length,
                  [self cookieNames:cookies]);
            if ([parsed[@"state"] integerValue] == 4 && !jct.length && redirect.length) {
                [self followLoginRedirect:redirect completion:^(NSString *redirectCookies, NSError *redirectError) {
                    NSString *merged = text;
                    if (redirectCookies.length && [redirectCookies rangeOfString:@"bili_jct"].location == NSNotFound) {
                        redirectCookies = @"";
                    }
                    if (!redirectCookies.length) {
                        NSMutableDictionary *incomplete = [parsed mutableCopy];
                        incomplete[@"state"] = @6;
                        incomplete[@"message"] = @"登录凭据不完整，请刷新二维码重试";
                        NSString *failed = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:incomplete options:0 error:nil] encoding:NSUTF8StringEncoding];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (completion) completion(failed, nil);
                        });
                        return;
                    }
                    if (redirectCookies.length) {
                        char *updated = bili_login_ingest_cookie(redirectCookies.UTF8String);
                        NSString *updatedText = BNCoreTakeString(updated);
                        if (updatedText.length) merged = updatedText;
                    }
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (!completion) return;
                        if (!merged.length) {
                            completion(nil, redirectError ?: [self errorWithMessage:@"登录凭据不完整，请重新扫码"]);
                            return;
                        }
                        completion(merged, nil);
                    });
                }];
                return;
            }
            completion(text, nil);
        });
    }];
}

- (NSString *)cookieNames:(NSString *)cookies {
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *line in [cookies componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        for (NSString *pair in [line componentsSeparatedByString:@";"]) {
            NSString *trimmed = [pair stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            NSRange equals = [trimmed rangeOfString:@"="];
            if (equals.location == NSNotFound || equals.location == 0) continue;
            NSString *name = [trimmed substringToIndex:equals.location];
            if ([name isEqualToString:@"Path"] || [name isEqualToString:@"Domain"] || [name isEqualToString:@"Expires"] || [name isEqualToString:@"Max-Age"] || [name isEqualToString:@"HttpOnly"] || [name isEqualToString:@"Secure"] || [name isEqualToString:@"SameSite"]) continue;
            [names addObject:name];
        }
    }
    return [names componentsJoinedByString:@","];
}

- (void)followLoginRedirect:(NSString *)urlString completion:(void (^)(NSString *cookies, NSError *error))completion {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        completion(nil, [self errorWithMessage:@"登录跳转地址无效"]);
        return;
    }
    BNTrace(@"login redirect_host=%@", url.host ?: @"");
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 18;
    [request setValue:BNMozillaUA forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://www.bilibili.com/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"https://www.bilibili.com" forHTTPHeaderField:@"Origin"];
    BNLoginRedirectDelegate *delegate = [BNLoginRedirectDelegate new];
    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.HTTPShouldSetCookies = NO;
    configuration.HTTPCookieStorage = nil;
    configuration.timeoutIntervalForRequest = 18;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration delegate:delegate delegateQueue:nil];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            [session invalidateAndCancel];
            completion(nil, [self friendlyNetworkError:error]);
            return;
        }
        NSMutableArray *cookies = [delegate.cookies mutableCopy] ?: [NSMutableArray array];
        if ([response isKindOfClass:NSHTTPURLResponse.class]) {
            NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
            for (NSString *key in http.allHeaderFields) {
                if ([key caseInsensitiveCompare:@"Set-Cookie"] != NSOrderedSame) continue;
                id value = http.allHeaderFields[key];
                if ([value isKindOfClass:NSString.class]) [cookies addObject:value];
                else if ([value isKindOfClass:NSArray.class]) {
                    for (id item in value) if ([item isKindOfClass:NSString.class]) [cookies addObject:item];
                }
            }
            BNTrace(@"login redirect_status=%ld", (long)http.statusCode);
        }
        NSString *joined = [cookies componentsJoinedByString:@"\n"];
        BNTrace(@"login redirect cookie_bytes=%lu has_jct=%d names=%@", (unsigned long)joined.length,
              (joined.length && [joined rangeOfString:@"bili_jct"].location != NSNotFound) ? 1 : 0,
              [self cookieNames:joined]);
        [session finishTasksAndInvalidate];
        completion(joined, nil);
    }];
    [task resume];
}

#pragma mark - Social

static NSString * const kBNLikeURL = @"https://api.bilibili.com/x/web-interface/archive/like";
static NSString * const kBNTripleURL = @"https://api.bilibili.com/x/web-interface/archive/like/triple";
static NSString * const kBNCoinURL = @"https://api.bilibili.com/x/web-interface/coin/add";
static NSString * const kBNFavDealURL = @"https://api.bilibili.com/x/v3/fav/resource/deal";
static NSString * const kBNFavBatchDelURL = @"https://api.bilibili.com/x/v3/fav/resource/batch-del";
static NSString * const kBNFollowURL = @"https://api.bilibili.com/x/relation/modify";
static NSString * const kBNCommentLikeURL = @"https://api.bilibili.com/x/v2/reply/action";
static NSString * const kBNCommentReplyURL = @"https://api.bilibili.com/x/v2/reply/add";
static NSString * const kBNCommentDeleteURL = @"https://api.bilibili.com/x/v2/reply/del";
static NSString * const kBNHistoryDeleteURL = @"https://api.bilibili.com/x/v2/history/delete";
static NSString * const kBNHistoryClearURL = @"https://api.bilibili.com/x/v2/history/clear";

- (NSDictionary *)snapshotFromOwned:(char *)owned {
    if (!owned) return nil;
    NSError *error = nil;
    id object = BNCoreTakeJSON(owned, &error);
    return [object isKindOfClass:NSDictionary.class] ? object : nil;
}

- (void)resetSocialForBvid:(NSString *)bvid aid:(long long)aid mid:(long long)mid likeCount:(long long)likeCount {
    [self resetSocialForBvid:bvid aid:aid mid:mid likeCount:likeCount coinCount:0 favoriteCount:0 shareCount:0];
}

- (void)resetSocialForBvid:(NSString *)bvid
                       aid:(long long)aid
                       mid:(long long)mid
                 likeCount:(long long)likeCount
                 coinCount:(long long)coinCount
             favoriteCount:(long long)favoriteCount
                shareCount:(long long)shareCount {
    char *snapshot = bili_social_reset_counts(bvid.UTF8String, aid, mid, likeCount, coinCount, favoriteCount, shareCount);
    if (snapshot) bili_string_free(snapshot);
}

- (void)loadSocialStateForBvid:(NSString *)bvid
                           aid:(long long)aid
                           mid:(long long)mid
                     likeCount:(long long)likeCount
                    completion:(BNSocialBlock)completion {
    [self loadSocialStateForBvid:bvid
                             aid:aid
                             mid:mid
                       likeCount:likeCount
                       coinCount:0
                   favoriteCount:0
                      shareCount:0
                      completion:completion];
}

- (void)loadSocialStateForBvid:(NSString *)bvid
                           aid:(long long)aid
                           mid:(long long)mid
                     likeCount:(long long)likeCount
                     coinCount:(long long)coinCount
                 favoriteCount:(long long)favoriteCount
                    shareCount:(long long)shareCount
                    completion:(BNSocialBlock)completion {
    NSString *keyBvid = [bvid copy] ?: @"";
    [self resetSocialForBvid:keyBvid
                          aid:aid
                          mid:mid
                    likeCount:likeCount
                    coinCount:coinCount
                favoriteCount:favoriteCount
                   shareCount:shareCount];
    if (![BNAccountSession sharedSession].loggedIn) {
        NSDictionary *snapshot = [self snapshotFromOwned:bili_social_snapshot_for(keyBvid.UTF8String)];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(snapshot, nil); });
        return;
    }
    [self prepareWithCompletion:^(NSError *prepareError) {
        if (prepareError) {
            NSDictionary *snapshot = [self snapshotFromOwned:bili_social_snapshot_for(keyBvid.UTF8String)];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(snapshot, prepareError); });
            return;
        }
        dispatch_group_t group = dispatch_group_create();
        void (^fetch)(NSString *url, char *(*ingest)(const char *, const char *)) = ^(NSString *url, char *(*ingest)(const char *, const char *)) {
            dispatch_group_enter(group);
            [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityLow completion:^(NSString *body, NSError *error) {
                if (!error && body.length && ingest) {
                    char *owned = ingest(keyBvid.UTF8String, body.UTF8String);
                    if (owned) bili_string_free(owned);
                }
                dispatch_group_leave(group);
            }];
        };
        fetch(BNCoreTakeString(bili_api_archive_relation_url(keyBvid.UTF8String)), bili_social_ingest_archive_for);
        fetch(BNCoreTakeString(bili_api_archive_coins_url(keyBvid.UTF8String)), bili_social_ingest_coins_for);
        fetch(BNCoreTakeString(bili_api_relation_url(mid)), bili_social_ingest_relation_for);
        fetch(BNCoreTakeString(bili_api_relation_stat_url(mid)), bili_social_ingest_followers_for);
        fetch(BNCoreTakeString(bili_api_fav_state_url(aid)), bili_social_ingest_favoured_for);
        dispatch_group_notify(group, dispatch_get_main_queue(), ^{
            NSDictionary *snapshot = [self snapshotFromOwned:bili_social_snapshot_for(keyBvid.UTF8String)];
            if (completion) completion(snapshot, nil);
        });
    }];
}

- (BOOL)beginSocialRequest:(char *)owned error:(NSError **)error {
    if (owned) {
        bili_string_free(owned);
        return YES;
    }
    if (error) {
        *error = [self errorWithMessage:BNCoreLastError()];
    }
    return NO;
}

- (void)finishSocialWithSnapshot:(char *)owned error:(NSError *)error completion:(BNSocialBlock)completion {
    NSDictionary *snapshot = [self snapshotFromOwned:owned];
    dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(snapshot, error); });
}

- (void)postActionBody:(NSString *)body url:(NSString *)url completion:(void (^)(BOOL success, NSError *error))completion {
    if (!body.length) {
        if (completion) completion(NO, [self errorWithMessage:BNCoreLastError()]);
        return;
    }
    [self rawPOST:url body:body useCookie:YES completion:^(NSString *response, NSError *error) {
        if (error) {
            if (completion) completion(NO, error);
            return;
        }
        char *parsed = bili_parse_action_result(response.UTF8String);
        if (!parsed) {
            if (completion) completion(NO, [self errorWithMessage:BNCoreLastError()]);
            return;
        }
        bili_string_free(parsed);
        if (completion) completion(YES, nil);
    }];
}

- (void)toggleLikeForBvid:(NSString *)bvid desired:(BOOL)desired completion:(BNSocialBlock)completion {
    NSString *keyBvid = [bvid copy] ?: @"";
    NSError *beginError = nil;
    if (![self beginSocialRequest:bili_social_begin_like_for(keyBvid.UTF8String, desired ? 1 : 0) error:&beginError]) {
        [self finishSocialWithSnapshot:bili_social_snapshot_for(keyBvid.UTF8String) error:beginError completion:completion];
        return;
    }
    NSString *body = BNCoreTakeString(bili_api_like_body(keyBvid.UTF8String, desired ? 1 : 0));
    [self postActionBody:body url:kBNLikeURL completion:^(BOOL success, NSError *error) {
        char *snapshot = bili_social_finish_like_for(keyBvid.UTF8String, success ? 1 : 0);
        [self finishSocialWithSnapshot:snapshot error:error completion:completion];
    }];
}

- (void)sendTripleForBvid:(NSString *)bvid completion:(BNSocialBlock)completion {
    NSString *keyBvid = [bvid copy] ?: @"";
    NSError *beginError = nil;
    if (![self beginSocialRequest:bili_social_begin_triple_for(keyBvid.UTF8String) error:&beginError]) {
        [self finishSocialWithSnapshot:bili_social_snapshot_for(keyBvid.UTF8String) error:beginError completion:completion];
        return;
    }
    NSString *body = BNCoreTakeString(bili_api_triple_body(keyBvid.UTF8String));
    if (!body.length) {
        char *snapshot = bili_social_cancel_triple_for(keyBvid.UTF8String);
        [self finishSocialWithSnapshot:snapshot error:[self errorWithMessage:BNCoreLastError()] completion:completion];
        return;
    }
    [self rawPOST:kBNTripleURL body:body useCookie:YES completion:^(NSString *response, NSError *error) {
        if (error || !response.length) {
            char *snapshot = bili_social_cancel_triple_for(keyBvid.UTF8String);
            [self finishSocialWithSnapshot:snapshot error:error ?: [self errorWithMessage:@"三连失败，请重试"] completion:completion];
            return;
        }
        char *snapshot = bili_social_finish_triple_for(keyBvid.UTF8String, response.UTF8String);
        if (!snapshot) {
            NSError *parseErr = [self errorWithMessage:BNCoreLastError()];
            [self finishSocialWithSnapshot:bili_social_snapshot_for(keyBvid.UTF8String) error:parseErr completion:completion];
            return;
        }
        [self finishSocialWithSnapshot:snapshot error:nil completion:completion];
    }];
}

- (void)toggleFollowForMid:(long long)mid desired:(BOOL)desired completion:(BNSocialBlock)completion {
    [self toggleFollowForBvid:nil mid:mid desired:desired completion:completion];
}

- (void)toggleFollowForBvid:(nullable NSString *)bvid mid:(long long)mid desired:(BOOL)desired completion:(BNSocialBlock)completion {
    NSString *keyBvid = [bvid copy] ?: @"";
    NSError *beginError = nil;
    if (![self beginSocialRequest:bili_social_begin_follow_for(keyBvid.UTF8String, desired ? 1 : 0) error:&beginError]) {
        [self finishSocialWithSnapshot:bili_social_snapshot_for(keyBvid.UTF8String) error:beginError completion:completion];
        return;
    }
    NSInteger act = desired ? 1 : 2;
    NSString *body = BNCoreTakeString(bili_api_follow_body(mid, (int32_t)act));
    [self postActionBody:body url:kBNFollowURL completion:^(BOOL success, NSError *error) {
        char *snapshot = bili_social_finish_follow_for(keyBvid.UTF8String, success ? 1 : 0);
        [self finishSocialWithSnapshot:snapshot error:error completion:completion];
    }];
}

- (void)toggleFollowStandaloneForMid:(long long)mid desired:(BOOL)desired completion:(BNActionBlock)completion {
    NSInteger act = desired ? 1 : 2;
    NSString *body = BNCoreTakeString(bili_api_follow_body(mid, (int32_t)act));
    [self postActionBody:body url:kBNFollowURL completion:^(BOOL success, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(success, error);
        });
    }];
}

- (void)sendFavoriteForAid:(long long)aid
                       add:(NSString *)add
                    remove:(NSString *)remove
                completion:(BNSocialBlock)completion {
    [self sendFavoriteForBvid:nil aid:aid add:add remove:remove completion:completion];
}

- (void)sendFavoriteForBvid:(nullable NSString *)bvid
                        aid:(long long)aid
                        add:(NSString *)add
                     remove:(NSString *)remove
                 completion:(BNSocialBlock)completion {
    NSString *keyBvid = [bvid copy] ?: @"";
    BOOL desired = add.length > 0;
    NSError *beginError = nil;
    if (![self beginSocialRequest:bili_social_begin_favorite_for(keyBvid.UTF8String, desired ? 1 : 0) error:&beginError]) {
        [self finishSocialWithSnapshot:bili_social_snapshot_for(keyBvid.UTF8String) error:beginError completion:completion];
        return;
    }
    NSString *body = BNCoreTakeString(bili_api_fav_body(aid, add.UTF8String, remove.UTF8String));
    [self postActionBody:body url:kBNFavDealURL completion:^(BOOL success, NSError *error) {
        char *snapshot = bili_social_finish_favorite_for(keyBvid.UTF8String, success ? 1 : 0);
        [self finishSocialWithSnapshot:snapshot error:error completion:completion];
    }];
}

- (void)sendCoinForBvid:(NSString *)bvid multiply:(NSInteger)multiply completion:(BNSocialBlock)completion {
    NSString *keyBvid = [bvid copy] ?: @"";
    NSError *beginError = nil;
    if (![self beginSocialRequest:bili_social_begin_coin_for(keyBvid.UTF8String, (int32_t)multiply) error:&beginError]) {
        [self finishSocialWithSnapshot:bili_social_snapshot_for(keyBvid.UTF8String) error:beginError completion:completion];
        return;
    }
    NSString *body = BNCoreTakeString(bili_api_coin_body(keyBvid.UTF8String, (int32_t)multiply));
    [self postActionBody:body url:kBNCoinURL completion:^(BOOL success, NSError *error) {
        if (success) {
            [[BNAccountSession sharedSession] adjustCoinBalanceBy:-(double)multiply];
        }
        char *snapshot = bili_social_finish_coin_for(keyBvid.UTF8String, success ? 1 : 0, (int32_t)multiply);
        [self finishSocialWithSnapshot:snapshot error:error completion:completion];
    }];
}

static NSString * const kBNCommentHateURL = @"https://api.bilibili.com/x/v2/reply/hate";

- (void)toggleCommentHateForOid:(long long)oid
                      replyType:(NSInteger)replyType
                           rpid:(long long)rpid
                        desired:(BOOL)desired
                          liked:(BOOL)liked
                          count:(long long)count
                     completion:(BNSocialBlock)completion {
    NSError *beginError = nil;
    if (![self beginSocialRequest:bili_social_begin_comment_hate(rpid, desired ? 1 : 0, liked ? 1 : 0, count)
                            error:&beginError]) {
        [self finishSocialWithSnapshot:bili_social_snapshot() error:beginError completion:completion];
        return;
    }
    char *rawBody = bili_api_comment_hate_body_with_type(oid, (int32_t)replyType, rpid, desired ? 1 : 0);
    NSString *body = BNCoreTakeString(rawBody);
    if (!body.length) {
        char *snapshot = bili_social_finish_comment_hate(rpid, 0);
        [self finishSocialWithSnapshot:snapshot
                                 error:[self errorWithMessage:BNCoreLastError()]
                            completion:completion];
        return;
    }
    [self postActionBody:body url:kBNCommentHateURL completion:^(BOOL success, NSError *error) {
        char *snapshot = bili_social_finish_comment_hate(rpid, success ? 1 : 0);
        [self finishSocialWithSnapshot:snapshot error:error completion:completion];
    }];
}

- (void)fetchCommentEmotePackagesWithCompletion:(void (^)(NSArray<BNEmotePackage *> * _Nullable packages,
                                                          NSError * _Nullable error))completion {
    NSArray<BNEmotePackage *> *cached = nil;
    @synchronized (self) {
        cached = self.cachedEmotePackages;
    }
    if (cached.count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(cached, nil);
        });
        return;
    }

    __weak typeof(self) weakSelf = self;
    void (^completePackages)(NSArray<BNEmotePackage *> *, NSError *) = ^(NSArray<BNEmotePackage *> *packages, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(packages, error);
        });
    };
    void (^handlePanelBody)(NSString *, NSError *, void (^)(NSArray<BNEmotePackage *> *, NSError *)) = ^(NSString *body, NSError *networkError, void (^done)(NSArray<BNEmotePackage *> *, NSError *)) {
        if (networkError || !body.length) {
            done(nil, networkError ?: [weakSelf errorWithMessage:@"表情加载失败"]);
            return;
        }
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(bili_parse_emote_panel(body.UTF8String), &parseError);
        NSArray *rawPackages = [object isKindOfClass:NSDictionary.class] ? object[@"packages"] : nil;
        NSArray<BNEmotePackage *> *packages = [rawPackages isKindOfClass:NSArray.class]
            ? [BNEmotePackage packagesFromArray:rawPackages]
            : @[];
        if (packages.count) {
            @synchronized (weakSelf) {
                weakSelf.cachedEmotePackages = packages;
            }
            done(packages, nil);
        } else {
            done(nil, parseError ?: [weakSelf errorWithMessage:@"暂无可用表情"]);
        }
    };
    void (^fetchDefaultPackages)(void) = ^{
        NSString *fallbackURL = BNCoreTakeString(bili_api_emote_default_packages_url());
        [self rawGET:fallbackURL useCookie:NO completion:^(NSString *body, NSError *networkError) {
            handlePanelBody(body, networkError, completePackages);
        }];
    };

    if (![BNAccountSession sharedSession].loggedIn) {
        fetchDefaultPackages();
        return;
    }
    NSString *panelURL = BNCoreTakeString(bili_api_emote_panel_url());
    [self rawGET:panelURL useCookie:YES completion:^(NSString *body, NSError *networkError) {
        handlePanelBody(body, networkError, ^(NSArray<BNEmotePackage *> *packages, NSError *error) {
            if (packages.count) {
                completePackages(packages, nil);
            } else {
                fetchDefaultPackages();
            }
        });
    }];
}

- (void)fetchSearchSquareWithCompletion:(void (^)(NSArray<NSDictionary *> * _Nullable hotItems,
                                                  NSArray<NSString *> * _Nullable discoverItems,
                                                  NSError * _Nullable error))completion {
    NSString *url = BNCoreTakeString(bili_api_search_square_url());
    [self rawGET:url useCookie:YES completion:^(NSString *body, NSError *networkError) {
        if (networkError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, nil, networkError);
            });
            return;
        }
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(bili_parse_search_square(body.UTF8String), &parseError);
        if (![object isKindOfClass:NSDictionary.class]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, nil, parseError ?: [self errorWithMessage:@"搜索推荐格式异常"]);
            });
            return;
        }
        NSDictionary *dict = object;
        NSArray<NSDictionary *> *hot = [dict[@"hot"] isKindOfClass:NSArray.class] ? dict[@"hot"] : @[];
        NSArray *rawDiscover = [dict[@"discover"] isKindOfClass:NSArray.class] ? dict[@"discover"] : @[];
        NSMutableArray<NSString *> *discover = [NSMutableArray arrayWithCapacity:rawDiscover.count];
        for (id term in rawDiscover) {
            if ([term isKindOfClass:NSString.class] && [term length]) {
                [discover addObject:term];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(hot, discover.copy, nil);
        });
    }];
}

- (void)fetchSearchDefaultPlaceholderWithCompletion:(void (^)(NSString * _Nullable showName,
                                                              NSString * _Nullable keyword))completion {
    NSString *url = BNCoreTakeString(bili_api_search_default_url());
    [self rawGET:url useCookie:YES completion:^(NSString *body, NSError *networkError) {
        if (networkError || !body.length) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, nil);
            });
            return;
        }
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(bili_parse_search_default(body.UTF8String), &parseError);
        NSString *showName = nil;
        NSString *keyword = nil;
        if ([object isKindOfClass:NSDictionary.class]) {
            id rawShow = object[@"show_name"];
            id rawKeyword = object[@"keyword"];
            if ([rawShow isKindOfClass:NSString.class] && [rawShow length]) showName = rawShow;
            if ([rawKeyword isKindOfClass:NSString.class] && [rawKeyword length]) keyword = rawKeyword;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(showName, keyword);
        });
    }];
}

- (void)toggleCommentLikeForOid:(long long)oid
                           rpid:(long long)rpid
                        desired:(BOOL)desired
                          count:(long long)count
                     completion:(BNSocialBlock)completion {
    [self toggleCommentLikeForOid:oid replyType:1 rpid:rpid desired:desired count:count completion:completion];
}

- (void)toggleCommentLikeForOid:(long long)oid
                      replyType:(NSInteger)replyType
                           rpid:(long long)rpid
                        desired:(BOOL)desired
                          count:(long long)count
                     completion:(BNSocialBlock)completion {
    NSError *beginError = nil;
    if (![self beginSocialRequest:bili_social_begin_comment_like(rpid, desired ? 1 : 0, count) error:&beginError]) {
        [self finishSocialWithSnapshot:bili_social_snapshot() error:beginError completion:completion];
        return;
    }
    NSInteger rtype = replyType > 0 ? replyType : 1;
    NSString *body = BNCoreTakeString(bili_api_comment_like_body_with_type(oid, (int32_t)rtype, rpid, desired ? 1 : 0));
    [self postActionBody:body url:kBNCommentLikeURL completion:^(BOOL success, NSError *error) {
        char *snapshot = bili_social_finish_comment_like(rpid, success ? 1 : 0);
        [self finishSocialWithSnapshot:snapshot error:error completion:completion];
    }];
}

- (void)sendCommentReplyOid:(long long)oid
                       root:(long long)root
                     parent:(long long)parent
                    message:(NSString *)message
                 completion:(BNCommentReplyBlock)completion {
    [self sendCommentReplyOid:oid replyType:1 root:root parent:parent message:message completion:completion];
}

- (void)sendCommentReplyOid:(long long)oid
                  replyType:(NSInteger)replyType
                       root:(long long)root
                     parent:(long long)parent
                    message:(NSString *)message
                 completion:(BNCommentReplyBlock)completion {
    [self sendCommentReplyOid:oid
                    replyType:replyType
                         root:root
                       parent:parent
                      message:message
                  accountSlot:[BNAccountSession sharedSession].mainSlot
                   completion:completion];
}

- (void)sendCommentReplyOid:(long long)oid
                  replyType:(NSInteger)replyType
                       root:(long long)root
                     parent:(long long)parent
                    message:(NSString *)message
                accountSlot:(NSInteger)slot
                 completion:(BNCommentWriteBlock)completion {
    if ([BNAutomationAction(@"BN_SIMULATE_COMMENT_RISK_CONTROL") isEqualToString:@"1"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSError *riskError = [self errorWithMessage:@"触发风控限制，需要验证"
                                                   code:12015
                                            riskControl:YES
                                            authExpired:NO];
            if (completion) completion(0, riskError);
        });
        return;
    }
    if ([BNAutomationAction(@"BN_COMMENT_REPLY_FAIL") isEqualToString:@"1"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(0, [self errorWithMessage:@"网络开小差了，输入内容已保留"]);
        });
        return;
    }
    if ([BNAccountSession sharedSession].automationMockActive) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(0, [self errorWithMessage:@"演示模式已拦截真实发评写入"]);
        });
        return;
    }
    NSInteger rtype = replyType > 0 ? replyType : 1;
    NSString *body = BNCoreTakeString(bili_api_comment_reply_body_for_slot((int32_t)slot, oid, (int32_t)rtype, root, parent, message.UTF8String));
    [self executeCommentWriteURL:kBNCommentReplyURL body:body accountSlot:slot expectRpid:YES completion:completion];
}

- (void)deleteCommentOid:(long long)oid
               replyType:(NSInteger)replyType
                    rpid:(long long)rpid
             accountSlot:(NSInteger)slot
              completion:(BNCommentWriteBlock)completion {
    if ([BNAccountSession sharedSession].automationMockActive) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(0, [self errorWithMessage:@"演示模式已拦截真实删评写入"]);
        });
        return;
    }
    NSInteger rtype = replyType > 0 ? replyType : 1;
    NSString *body = BNCoreTakeString(bili_api_comment_delete_body_for_slot((int32_t)slot, oid, (int32_t)rtype, rpid));
    [self executeCommentWriteURL:kBNCommentDeleteURL body:body accountSlot:slot expectRpid:NO completion:completion];
}

- (void)executeCommentWriteURL:(NSString *)urlString
                          body:(nullable NSString *)body
                   accountSlot:(NSInteger)slot
                    expectRpid:(BOOL)expectRpid
                    completion:(BNCommentWriteBlock)completion {
    if (!body.length) {
        NSString *errMsg = BNCoreLastError();
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(0, [self errorWithMessage:errMsg]);
        });
        return;
    }
    [self rawPOST:urlString body:body accountSlot:slot completion:^(NSString *response, NSError *error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(0, error); });
            return;
        }
        char *parsed = bili_parse_comment_write_result(response.UTF8String, expectRpid ? 1 : 0);
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(parsed, &parseError);
        if (![object isKindOfClass:NSDictionary.class]) {
            NSError *err = parseError ?: [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(0, err); });
            return;
        }
        NSDictionary *result = (NSDictionary *)object;
        BOOL ok = [result[@"ok"] boolValue];
        long long rpid = [result[@"rpid"] longLongValue];
        NSInteger code = [result[@"code"] integerValue];
        BOOL riskControl = [result[@"risk_control"] boolValue];
        BOOL authExpired = [result[@"auth_expired"] boolValue];
        NSString *msg = [result[@"message"] isKindOfClass:NSString.class] ? result[@"message"] : @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            if (authExpired) {
                [[BNAccountSession sharedSession] markSlotExpired:slot];
            }
            if (!ok) {
                NSError *apiErr = [self errorWithMessage:(msg.length ? msg : @"操作失败，请稍后重试")
                                                    code:code
                                             riskControl:riskControl
                                             authExpired:authExpired];
                if (completion) completion(0, apiErr);
                return;
            }
            if (expectRpid && rpid <= 0) {
                if (completion) completion(0, [self errorWithMessage:@"回复已提交但没有返回编号，请刷新确认"]);
                return;
            }
            if (completion) completion(rpid, nil);
        });
    }];
}

- (void)fetchFavFoldersForMid:(long long)mid completion:(BNFavFoldersBlock)completion {
    [self fetchFavFoldersForMid:mid aid:0 completion:completion];
}

- (void)fetchFavFoldersForMid:(long long)mid aid:(long long)aid completion:(BNFavFoldersBlock)completion {
    NSString *url = BNCoreTakeString(bili_api_fav_folders_for_url(mid, aid));
    if (!url.length) {
        NSError *error = [self errorWithMessage:BNCoreLastError()];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
        return;
    }
    [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
            return;
        }
        char *parsed = bili_content_fav_folders_json(body.UTF8String);
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(parsed, &parseError);
        NSArray *folders = [object isKindOfClass:NSDictionary.class] && [object[@"items"] isKindOfClass:NSArray.class]
            ? object[@"items"] : nil;
        if (!folders && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(folders, parseError); });
    }];
}

- (void)fetchFavIdsForAid:(long long)aid completion:(BNFavIdsBlock)completion {
    NSString *url = BNCoreTakeString(bili_api_fav_ids_url(aid));
    [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityDefault completion:^(NSString *body, NSError *error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
            return;
        }
        char *parsed = bili_parse_fav_ids(body.UTF8String);
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(parsed, &parseError);
        if (![object isKindOfClass:NSArray.class] && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion([object isKindOfClass:NSArray.class] ? object : nil, parseError); });
    }];
}

#pragma mark - Personal content

- (void)resetDynamicFeed {
    char *snapshot = bili_content_reset_dynamic();
    if (snapshot) bili_string_free(snapshot);
}

- (void)loadNextDynamicPageWithCompletion:(BNDynamicPageBlock)completion {
    [self ensurePopularIndexLoaded];
    [self prepareWithCompletion:^(NSError *prepareError) {
        if (prepareError) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, prepareError); });
            return;
        }
        NSString *url = BNCoreTakeString(bili_content_dynamic_url());
        if (!url.length) {
            char *owned = bili_content_dynamic_snapshot();
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(owned, &parseError);
            BNDynamicPage *page = [object isKindOfClass:NSDictionary.class] ? [BNDynamicPage pageFromSnapshot:object] : nil;
            if (page) {
                NSMutableArray<BNVideo *> *all = [NSMutableArray array];
                for (BNDynamicItem *item in page.items) {
                    if (item.video) [all addObject:item.video];
                    if (item.origin.video) [all addObject:item.origin.video];
                }
                [self annotatePopularVideos:all];
            }
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, parseError); });
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
            if (error) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
                return;
            }
            char *owned = bili_content_ingest_dynamic(body.UTF8String);
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(owned, &parseError);
            BNDynamicPage *page = [object isKindOfClass:NSDictionary.class] ? [BNDynamicPage pageFromSnapshot:object] : nil;
            if (page) {
                NSMutableArray<BNVideo *> *all = [NSMutableArray array];
                for (BNDynamicItem *item in page.items) {
                    if (item.video) [all addObject:item.video];
                    if (item.origin.video) [all addObject:item.origin.video];
                }
                [self annotatePopularVideos:all];
            }
            if (!page && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, parseError); });
        }];
    }];
}

- (void)fetchUserSpaceDynamicsForMid:(long long)mid
                              offset:(NSString *)offset
                          completion:(BNDynamicPageBlock)completion {
    if (mid <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"UP主编号无效"]);
        });
        return;
    }
    NSString *cleanOffset = [offset isKindOfClass:NSString.class] ? offset : @"";
    [self prepareWithCompletion:^(NSError *prepareError) {
        if (prepareError) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, prepareError); });
            return;
        }
        NSString *url = BNCoreTakeString(bili_api_space_dynamic_url(mid, cleanOffset.UTF8String));
        if (!url.length) {
            NSError *err = [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, err); });
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
            if (error) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
                return;
            }
            char *owned = bili_parse_space_dynamic(body.UTF8String);
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(owned, &parseError);
            BNDynamicPage *page = [object isKindOfClass:NSDictionary.class] ? [BNDynamicPage pageFromSnapshot:object] : nil;
            if (page) {
                NSMutableArray<BNVideo *> *all = [NSMutableArray array];
                for (BNDynamicItem *item in page.items) {
                    if (item.video) [all addObject:item.video];
                    if (item.origin.video) [all addObject:item.origin.video];
                }
                [self annotatePopularVideos:all];
            }
            if (!page && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, parseError); });
        }];
    }];
}

- (void)fetchDynamicDetailForId:(NSString *)dynamicId completion:(BNDynamicItemBlock)completion {
    NSString *clean = [dynamicId stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!clean.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"动态编号无效"]);
        });
        return;
    }
    [self prepareWithCompletion:^(NSError *prepareError) {
        NSString *url = BNCoreTakeString(bili_api_dynamic_detail_url(clean.UTF8String));
        if (!url.length) {
            NSError *err = [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, err); });
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
            if (error) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
                return;
            }
            char *owned = bili_content_parse_dynamic_detail(body.UTF8String);
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(owned, &parseError);
            BNDynamicItem *item = [object isKindOfClass:NSDictionary.class] ? [BNDynamicItem itemFromDetailSnapshot:object] : nil;
            if (!item && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(item, parseError); });
        }];
    }];
}

- (void)fetchArticleDetailForCvid:(long long)cvid completion:(BNDynamicItemBlock)completion {
    if (cvid <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"专栏编号无效"]);
        });
        return;
    }
    [self prepareWithCompletion:^(NSError *prepareError) {
        BNDynamicItem * (^parseBody)(NSString *, NSError **) = ^BNDynamicItem *(NSString *body, NSError **outError) {
            if (!body.length) return nil;
            char *owned = bili_parse_article_detail((int64_t)cvid, body.UTF8String);
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(owned, &parseError);
            BNDynamicItem *item = [object isKindOfClass:NSDictionary.class] ? [BNDynamicItem itemFromDetailSnapshot:object] : nil;
            if (!item && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
            if (outError) *outError = parseError;
            return item;
        };

        void (^fetchHTMLFallback)(BNDynamicItem *, NSError *) = ^(BNDynamicItem *initialItem, NSError *initialError) {
            NSString *webURL = [NSString stringWithFormat:@"https://www.bilibili.com/read/cv%lld", cvid];
            [self rawGET:webURL useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *htmlBody, NSError *htmlError) {
                NSError *htmlParseError = nil;
                BNDynamicItem *htmlItem = htmlError ? nil : parseBody(htmlBody, &htmlParseError);
                BNDynamicItem *result = htmlItem ?: initialItem;
                NSError *finalError = result ? nil : (htmlParseError ?: htmlError ?: initialError);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (completion) completion(result, finalError);
                });
            }];
        };

        NSString *url = BNCoreTakeString(bili_api_article_detail_url((int64_t)cvid));
        if (!url.length) {
            fetchHTMLFallback(nil, [self errorWithMessage:BNCoreLastError()]);
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
            if (error) {
                fetchHTMLFallback(nil, error);
                return;
            }
            NSError *parseError = nil;
            BNDynamicItem *item = parseBody(body, &parseError);
            if (item && (item.blocks.count > 0 || item.text.length > 0)) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (completion) completion(item, nil);
                });
                return;
            }
            fetchHTMLFallback(item, parseError);
        }];
    }];
}

- (void)resetWatchHistory {
    char *snapshot = bili_content_reset_history();
    if (snapshot) bili_string_free(snapshot);
}

- (void)loadNextHistoryPageWithCompletion:(BNHistoryPageBlock)completion {
    void (^run)(void) = ^{
        NSString *url = BNCoreTakeString(bili_content_history_url());
        if (!url.length) {
            char *owned = bili_content_history_snapshot();
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(owned, &parseError);
            BNHistoryPage *page = [object isKindOfClass:NSDictionary.class] ? [BNHistoryPage pageFromSnapshot:object] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, parseError); });
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
            if (error) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
                return;
            }
            char *owned = bili_content_ingest_history(body.UTF8String);
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(owned, &parseError);
            BNHistoryPage *page = [object isKindOfClass:NSDictionary.class] ? [BNHistoryPage pageFromSnapshot:object] : nil;
            if (!page && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, parseError); });
        }];
    };
    if (bili_session_logged_in()) {
        run();
    } else {
        [self prepareWithCompletion:^(NSError *prepareError) {
            if (prepareError) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, prepareError); });
                return;
            }
            run();
        }];
    }
}

- (void)deleteHistoryWithKid:(NSString *)kid completion:(BNActionBlock)completion {
    NSString *body = BNCoreTakeString(bili_api_history_delete_body((kid ?: @"").UTF8String));
    if (!body.length) {
        NSError *err = [self errorWithMessage:BNCoreLastError()];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(NO, err); });
        return;
    }
    [self postActionBody:body url:kBNHistoryDeleteURL completion:^(BOOL success, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(success, error); });
    }];
}

- (void)clearHistoryWithCompletion:(BNActionBlock)completion {
    NSString *body = BNCoreTakeString(bili_api_history_clear_body());
    if (!body.length) {
        NSError *err = [self errorWithMessage:BNCoreLastError()];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(NO, err); });
        return;
    }
    [self postActionBody:body url:kBNHistoryClearURL completion:^(BOOL success, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(success, error); });
    }];
}

- (void)resetWatchLater {
    char *snapshot = bili_content_reset_later_list();
    if (snapshot) bili_string_free(snapshot);
}

- (void)loadNextWatchLaterPageWithCompletion:(BNLaterPageBlock)completion {
    void (^run)(void) = ^{
        NSString *url = BNCoreTakeString(bili_content_later_url());
        if (!url.length) {
            char *owned = bili_content_later_snapshot();
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(owned, &parseError);
            BNLaterPage *page = [object isKindOfClass:NSDictionary.class] ? [BNLaterPage pageFromSnapshot:object] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, parseError); });
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
            if (error) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
                return;
            }
            char *owned = bili_content_ingest_later(body.UTF8String);
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(owned, &parseError);
            BNLaterPage *page = [object isKindOfClass:NSDictionary.class] ? [BNLaterPage pageFromSnapshot:object] : nil;
            if (!page && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, parseError); });
        }];
    };
    if (bili_session_logged_in()) {
        run();
    } else {
        [self prepareWithCompletion:^(NSError *prepareError) {
            if (prepareError) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, prepareError); });
                return;
            }
            run();
        }];
    }
}

- (void)setWatchLaterForAid:(long long)aid added:(BOOL)added completion:(BNLaterActionBlock)completion {
    char *begin = bili_content_begin_later(aid, added ? 1 : 0);
    if (!begin) {
        NSError *error = [self errorWithMessage:BNCoreLastError()];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
        return;
    }
    bili_string_free(begin);
    NSString *body = BNCoreTakeString(bili_api_later_body(aid, added ? 1 : 0));
    if (!body.length) {
        char *snapshot = bili_content_finish_later(0);
        NSError *error = [self errorWithMessage:BNCoreLastError()];
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(snapshot, &parseError);
        BNLaterAction *action = [object isKindOfClass:NSDictionary.class] ? [BNLaterAction actionFromSnapshot:object] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(action, error); });
        return;
    }
    NSString *path = added ? @"add" : @"del";
    NSString *url = [NSString stringWithFormat:@"https://api.bilibili.com/x/v2/history/toview/%@", path];
    [self postActionBody:body url:url completion:^(BOOL success, NSError *error) {
        if (success && !added) {
            char *removed = bili_content_remove_later_item(aid);
            if (removed) bili_string_free(removed);
        }
        char *snapshot = bili_content_finish_later(success ? 1 : 0);
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(snapshot, &parseError);
        BNLaterAction *action = [object isKindOfClass:NSDictionary.class] ? [BNLaterAction actionFromSnapshot:object] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(action, error); });
    }];
}

- (void)removeWatchLaterForAid:(long long)aid completion:(BNLaterActionBlock)completion {
    [self setWatchLaterForAid:aid added:NO completion:completion];
}

- (void)removeWatchLaterForAids:(NSArray<NSNumber *> *)aids
                     completion:(void (^)(NSArray<NSNumber *> *, NSError *))completion {
    if (!aids.count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(@[], nil);
        });
        return;
    }
    NSMutableArray<NSNumber *> *removed = [NSMutableArray array];
    __block NSError *lastError = nil;
    __block void (^step)(NSUInteger index);
    __weak typeof(self) weakSelf = self;
    step = ^(NSUInteger index) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || index >= aids.count) {
            step = nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(removed.copy, removed.count > 0 ? nil : lastError);
            });
            return;
        }
        long long aid = [aids[index] longLongValue];
        NSString *body = BNCoreTakeString(bili_api_later_body(aid, 0));
        if (!body.length) {
            lastError = [self errorWithMessage:BNCoreLastError()];
            step(index + 1);
            return;
        }
        [self postActionBody:body url:@"https://api.bilibili.com/x/v2/history/toview/del" completion:^(BOOL success, NSError *error) {
            if (success) {
                char *snap = bili_content_remove_later_item(aid);
                if (snap) bili_string_free(snap);
                [removed addObject:@(aid)];
            } else if (error) {
                lastError = error;
            }
            step(index + 1);
        }];
    };
    step(0);
}

- (void)resetFavContentForFolder:(long long)folderId title:(NSString *)title {
    char *snapshot = bili_content_reset_fav_content(folderId, title.UTF8String);
    if (snapshot) bili_string_free(snapshot);
}

- (void)cancelFavContentRequests {
    NSArray<NSURLSessionDataTask *> *tasks;
    @synchronized (self.favTasks) {
        tasks = [self.favTasks copy];
        [self.favTasks removeAllObjects];
    }
    for (NSURLSessionDataTask *task in tasks) {
        [task cancel];
    }
}

- (nullable NSURLSessionDataTask *)loadNextFavContentPageWithCompletion:(BNFavContentBlock)completion {
    __block NSURLSessionDataTask *createdTask = nil;
    void (^run)(void) = ^{
        NSString *url = BNCoreTakeString(bili_content_fav_url());
        if (!url.length) {
            char *owned = bili_content_fav_snapshot();
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(owned, &parseError);
            BNFavContentPage *page = [object isKindOfClass:NSDictionary.class] ? [BNFavContentPage pageFromSnapshot:object] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, parseError); });
            return;
        }
        __block NSURLSessionDataTask *task = nil;
        task = [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
            @synchronized (self.favTasks) {
                if (task) [self.favTasks removeObject:task];
            }
            if (error) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
                return;
            }
            char *owned = bili_content_ingest_fav(body.UTF8String);
            NSError *parseError = nil;
            id object = BNCoreTakeJSON(owned, &parseError);
            BNFavContentPage *page = [object isKindOfClass:NSDictionary.class] ? [BNFavContentPage pageFromSnapshot:object] : nil;
            if (!page && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, parseError); });
        }];
        if (task) {
            @synchronized (self.favTasks) {
                [self.favTasks addObject:task];
            }
            createdTask = task;
        }
    };
    if (bili_session_logged_in()) {
        run();
    } else {
        [self prepareWithCompletion:^(NSError *prepareError) {
            if (prepareError) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, prepareError); });
                return;
            }
            run();
        }];
    }
    return createdTask;
}

- (void)reportPlaybackForBvid:(NSString *)bvid
                          aid:(long long)aid
                          cid:(long long)cid
                   playedTime:(NSInteger)playedTime
                     duration:(NSInteger)duration
                    completed:(BOOL)completed
                   completion:(BNActionBlock)completion {
    if (!bvid.length || aid <= 0 || cid <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(NO, nil); });
        return;
    }
    NSString *url = BNCoreTakeString(bili_api_playback_heartbeat_url());
    NSString *body = BNCoreTakeString(bili_api_playback_heartbeat_body(aid, cid, bvid.UTF8String,
                                                                      (int64_t)playedTime,
                                                                      (int64_t)duration,
                                                                      completed ? 1 : 0));
    if (!url.length || !body.length) {
        BNTrace(@"heartbeat skipped error=%@", BNCoreLastError());
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(NO, nil); });
        return;
    }
    [self rawPOST:url body:body useCookie:YES completion:^(NSString *response, NSError *error) {
        if (error) {
            BNTrace(@"heartbeat error=%@ played=%ld", error.localizedDescription, (long)playedTime);
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(NO, error); });
            return;
        }
        char *parsed = bili_parse_action_result(response.UTF8String);
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(parsed, &parseError);
        BOOL ok = [object isKindOfClass:NSDictionary.class] && [object[@"ok"] boolValue];
        if (!ok) {
            BNTrace(@"heartbeat rejected error=%@", parseError.localizedDescription ?: @"未知错误");
        }
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(ok, parseError); });
    }];
}

- (void)removeFavoriteForAid:(long long)aid folderId:(long long)folderId completion:(BNActionBlock)completion {
    NSString *body = BNCoreTakeString(bili_api_fav_body(aid, "", [NSString stringWithFormat:@"%lld", folderId].UTF8String));
    if (!body.length) {
        NSError *error = [self errorWithMessage:BNCoreLastError()];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(NO, error); });
        return;
    }
    [self postActionBody:body url:kBNFavDealURL completion:^(BOOL success, NSError *error) {
        if (success) {
            char *removed = bili_content_remove_fav_item(aid);
            if (removed) bili_string_free(removed);
        }
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(success, error); });
    }];
}

- (void)removeFavoritesForAids:(NSArray<NSNumber *> *)aids
                      folderId:(long long)folderId
                    completion:(BNActionBlock)completion {
    if (!aids.count || folderId <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(NO, [self errorWithMessage:@"请选择要取消收藏的视频"]);
        });
        return;
    }
    NSMutableArray<NSString *> *chunks = [NSMutableArray array];
    NSUInteger batchSize = 50;
    for (NSUInteger idx = 0; idx < aids.count; idx += batchSize) {
        NSRange range = NSMakeRange(idx, MIN(batchSize, aids.count - idx));
        NSArray<NSNumber *> *slice = [aids subarrayWithRange:range];
        NSMutableArray<NSString *> *strs = [NSMutableArray arrayWithCapacity:slice.count];
        for (NSNumber *num in slice) {
            [strs addObject:[NSString stringWithFormat:@"%lld", num.longLongValue]];
        }
        [chunks addObject:[strs componentsJoinedByString:@","]];
    }
    __block NSError *lastError = nil;
    __block BOOL anySucceeded = NO;
    __block void (^step)(NSUInteger index);
    __weak typeof(self) weakSelf = self;
    step = ^(NSUInteger index) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || index >= chunks.count) {
            step = nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(anySucceeded && !lastError, lastError);
            });
            return;
        }
        NSString *csv = chunks[index];
        NSString *body = BNCoreTakeString(bili_api_fav_batch_del_body(csv.UTF8String, folderId));
        if (!body.length) {
            lastError = [self errorWithMessage:BNCoreLastError()];
            step(index + 1);
            return;
        }
        [self postActionBody:body url:kBNFavBatchDelURL completion:^(BOOL success, NSError *error) {
            if (success) {
                anySucceeded = YES;
                char *snap = bili_content_remove_fav_items(csv.UTF8String);
                if (snap) bili_string_free(snap);
            } else if (error) {
                lastError = error;
            }
            step(index + 1);
        }];
    };
    step(0);
}

#pragma mark - Comments

- (void)resetCommentsForOid:(long long)oid
                       mode:(NSInteger)mode
                   upperMid:(long long)upperMid {
    char *snapshot = bili_comment_list_reset(oid, (int32_t)mode, upperMid);
    if (snapshot) bili_string_free(snapshot);
}

- (void)resetCommentsForOid:(long long)oid
                  replyType:(NSInteger)replyType
                       mode:(NSInteger)mode
                   upperMid:(long long)upperMid {
    char *snapshot = bili_comment_list_reset_with_type(oid, (int32_t)replyType, (int32_t)mode, upperMid);
    if (snapshot) bili_string_free(snapshot);
}

- (void)loadNextCommentPageWithCompletion:(BNCommentPageBlock)completion {
    [self prepareWithCompletion:^(NSError *prepareError) {
        if (prepareError) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, prepareError); });
            return;
        }
        NSString *url = BNCoreTakeString(bili_comment_list_url());
        if (!url.length) {
            NSDictionary *snapshot = [self commentSnapshot:bili_comment_list_snapshot()];
            BNCommentPage *page = snapshot ? [BNCommentPage pageFromSnapshot:snapshot] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, nil); });
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityLow completion:^(NSString *body, NSError *error) {
            if (error) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
                return;
            }
            char *owned = bili_comment_list_ingest(body.UTF8String);
            NSError *parseError = nil;
            id snapshot = BNCoreTakeJSON(owned, &parseError);
            BNCommentPage *page = [snapshot isKindOfClass:NSDictionary.class] ? [BNCommentPage pageFromSnapshot:snapshot] : nil;
            if (!page && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, parseError); });
        }];
    }];
}

- (void)loadNextCommentPageForOid:(long long)oid
                        replyType:(NSInteger)replyType
                             mode:(NSInteger)mode
                       completion:(BNCommentPageBlock)completion {
    NSInteger rtype = replyType > 0 ? replyType : 1;
    [self prepareWithCompletion:^(NSError *prepareError) {
        if (prepareError) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, prepareError); });
            return;
        }
        NSString *url = BNCoreTakeString(bili_comment_list_url_for(oid, (int32_t)rtype, (int32_t)mode));
        if (!url.length) {
            NSDictionary *snapshot = [self commentSnapshot:bili_comment_list_snapshot_for(oid, (int32_t)rtype, (int32_t)mode)];
            BNCommentPage *page = snapshot ? [BNCommentPage pageFromSnapshot:snapshot] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, nil); });
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityLow completion:^(NSString *body, NSError *error) {
            if (error) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
                return;
            }
            char *owned = bili_comment_list_ingest_for(oid, (int32_t)rtype, (int32_t)mode, body.UTF8String);
            NSError *parseError = nil;
            id snapshot = BNCoreTakeJSON(owned, &parseError);
            BNCommentPage *page = [snapshot isKindOfClass:NSDictionary.class] ? [BNCommentPage pageFromSnapshot:snapshot] : nil;
            if (!page && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, parseError); });
        }];
    }];
}

- (NSDictionary *)commentSnapshot:(char *)owned {
    if (!owned) return nil;
    NSError *error = nil;
    id snapshot = BNCoreTakeJSON(owned, &error);
    return [snapshot isKindOfClass:NSDictionary.class] ? snapshot : nil;
}

- (void)resetRepliesForOid:(long long)oid
                      root:(long long)rootRpid
                  upperMid:(long long)upperMid
                      mode:(NSInteger)mode {
    char *snapshot = bili_comment_replies_reset(oid, rootRpid, upperMid, (int32_t)mode);
    if (snapshot) bili_string_free(snapshot);
}

- (void)resetRepliesForOid:(long long)oid
                 replyType:(NSInteger)replyType
                      root:(long long)rootRpid
                  upperMid:(long long)upperMid
                      mode:(NSInteger)mode {
    char *snapshot = bili_comment_replies_reset_with_type(oid, (int32_t)replyType, rootRpid, upperMid, (int32_t)mode);
    if (snapshot) bili_string_free(snapshot);
}

- (void)loadNextReplyPageWithCompletion:(BNReplyPageBlock)completion {
    [self prepareWithCompletion:^(NSError *prepareError) {
        if (prepareError) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, prepareError); });
            return;
        }
        NSString *url = BNCoreTakeString(bili_comment_replies_url());
        if (!url.length) {
            NSDictionary *snapshot = [self commentSnapshot:bili_comment_replies_snapshot()];
            BNReplyPage *page = snapshot ? [BNReplyPage pageFromSnapshot:snapshot] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, nil); });
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityDefault completion:^(NSString *body, NSError *error) {
            if (error) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
                return;
            }
            char *owned = bili_comment_replies_ingest(body.UTF8String);
            NSError *parseError = nil;
            id snapshot = BNCoreTakeJSON(owned, &parseError);
            BNReplyPage *page = [snapshot isKindOfClass:NSDictionary.class] ? [BNReplyPage pageFromSnapshot:snapshot] : nil;
            if (!page && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, parseError); });
        }];
    }];
}

- (void)loadNextReplyPageForOid:(long long)oid
                      replyType:(NSInteger)replyType
                           root:(long long)rootRpid
                           mode:(NSInteger)mode
                     completion:(BNReplyPageBlock)completion {
    NSInteger rtype = replyType > 0 ? replyType : 1;
    [self prepareWithCompletion:^(NSError *prepareError) {
        if (prepareError) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, prepareError); });
            return;
        }
        NSString *url = BNCoreTakeString(bili_comment_replies_url_for(oid, (int32_t)rtype, rootRpid, (int32_t)mode));
        if (!url.length) {
            NSDictionary *snapshot = [self commentSnapshot:bili_comment_replies_snapshot_for(oid, (int32_t)rtype, rootRpid, (int32_t)mode)];
            BNReplyPage *page = snapshot ? [BNReplyPage pageFromSnapshot:snapshot] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, nil); });
            return;
        }
        [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityDefault completion:^(NSString *body, NSError *error) {
            if (error) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
                return;
            }
            char *owned = bili_comment_replies_ingest_for(oid, (int32_t)rtype, rootRpid, (int32_t)mode, body.UTF8String);
            NSError *parseError = nil;
            id snapshot = BNCoreTakeJSON(owned, &parseError);
            BNReplyPage *page = [snapshot isKindOfClass:NSDictionary.class] ? [BNReplyPage pageFromSnapshot:snapshot] : nil;
            if (!page && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(page, parseError); });
        }];
    }];
}

- (void)fetchReplyPreviewsForOid:(long long)oid
                            root:(long long)root
                        upperMid:(long long)upperMid
                      completion:(void (^)(NSArray<BNComment *> *, NSError *))completion {
    [self fetchReplyPreviewsForOid:oid replyType:1 root:root upperMid:upperMid completion:completion];
}

- (void)fetchReplyPreviewsForOid:(long long)oid
                       replyType:(NSInteger)replyType
                            root:(long long)root
                        upperMid:(long long)upperMid
                      completion:(void (^)(NSArray<BNComment *> *, NSError *))completion {
    if (oid <= 0 || root <= 0) {
        NSError *error = [self errorWithMessage:@"评论信息不完整"];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
        return;
    }
    NSString *url = BNCoreTakeString(bili_comment_preview_url_with_type(oid, (int32_t)replyType, root));
    [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityLow completion:^(NSString *body, NSError *error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
            return;
        }
        char *parsed = bili_comment_parse_preview(body.UTF8String, upperMid);
        NSError *parseError = nil;
        id object = BNCoreTakeJSON(parsed, &parseError);
        NSArray *raw = [object isKindOfClass:NSArray.class] ? object : nil;
        NSArray<BNComment *> *replies = raw ? [BNComment commentsFromArray:raw] : nil;
        if (!replies && !parseError) parseError = [self errorWithMessage:BNCoreLastError()];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(replies, parseError); });
    }];
}

- (void)refreshAccountWithCompletion:(BNPrepareBlock)completion {
    [self refreshAccountForSlot:[BNAccountSession sharedSession].mainSlot completion:completion];
}

- (void)refreshAccountForSlot:(NSInteger)slot completion:(nullable BNPrepareBlock)completion {
    if ([BNAccountSession sharedSession].automationMockActive) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil);
        });
        return;
    }
    if (slot < 0 || slot >= 2) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion([self errorWithMessage:@"账号槽位无效"]);
        });
        return;
    }
    NSString *url = BNCoreTakeString(bili_api_nav_url());
    [self rawGET:url accountSlot:slot includeHeaders:NO priority:NSURLSessionTaskPriorityDefault completion:^(NSString *body, NSDictionary *headers, NSError *error) {
        (void)headers;
        if (error || !body.length) {
            NSError *failure = error ?: [self errorWithMessage:@"账号状态获取失败"];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(failure); });
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            BNAccountSession *session = [BNAccountSession sharedSession];
            if (![session ingestNavBody:body forSlot:slot validated:YES]) {
                NSError *err = [self errorWithMessage:BNCoreLastError()];
                if (completion) completion(err);
                return;
            }
            if (slot == session.mainSlot) {
                BNLastAccountValidation = [[NSDate date] timeIntervalSince1970];
                NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
                [defaults setObject:body forKey:kBNSavedNavPayload];
                [defaults setDouble:BNLastAccountValidation forKey:kBNSessionSavedAt];
            }
            if (completion) completion(nil);
        });
    }];
}

- (void)refreshAllLoggedInAccountsWithCompletion:(nullable BNPrepareBlock)completion {
    BNAccountSession *session = [BNAccountSession sharedSession];
    NSArray<BNAccountSlotInfo *> *slots = [session loggedInSlots];
    if (!slots.count || session.automationMockActive) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil);
        });
        return;
    }
    __block NSInteger remaining = (NSInteger)slots.count;
    __block NSError *firstError = nil;
    for (BNAccountSlotInfo *info in slots) {
        [self refreshAccountForSlot:info.slot completion:^(NSError *error) {
            if (error && !firstError) firstError = error;
            remaining -= 1;
            if (remaining <= 0 && completion) {
                completion(firstError);
            }
        }];
    }
}

static NSString *BNNormalizeHTTPSURLString(NSString *raw) {
    if (![raw isKindOfClass:NSString.class] || !raw.length) return @"";
    if ([raw hasPrefix:@"//"]) return [@"https:" stringByAppendingString:raw];
    if ([raw hasPrefix:@"http://"]) return [@"https://" stringByAppendingString:[raw substringFromIndex:7]];
    return raw;
}

- (void)fetchAudioInfoForSid:(long long)sid
                  completion:(void (^)(NSDictionary * _Nullable info, NSError * _Nullable error))completion {
    if (sid <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"音频编号无效"]);
        });
        return;
    }
    NSString *url = [NSString stringWithFormat:@"https://www.bilibili.com/audio/music-service-c/web/song/info?sid=%lld", sid];
    [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
        if (error || !body.length) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, error ?: [self errorWithMessage:@"音频详情加载失败"]);
            });
            return;
        }
        NSData *jsonData = [body dataUsingEncoding:NSUTF8StringEncoding];
        id parsed = jsonData ? [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil] : nil;
        if (![parsed isKindOfClass:NSDictionary.class]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, [self errorWithMessage:@"音频信息格式异常"]);
            });
            return;
        }
        NSInteger code = [parsed[@"code"] integerValue];
        NSDictionary *data = [parsed[@"data"] isKindOfClass:NSDictionary.class] ? parsed[@"data"] : nil;
        if (code != 0 || !data) {
            NSString *msg = [parsed[@"msg"] isKindOfClass:NSString.class] ? parsed[@"msg"] :
                            ([parsed[@"message"] isKindOfClass:NSString.class] ? parsed[@"message"] : @"该音频暂不可访问");
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, [self errorWithMessage:msg]);
            });
            return;
        }
        NSMutableDictionary *normalized = [data mutableCopy];
        NSString *cover = BNNormalizeHTTPSURLString(data[@"cover"]);
        if (cover.length) normalized[@"cover"] = cover;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(normalized.copy, nil);
        });
    }];
}

- (void)fetchAudioStreamURLForSid:(long long)sid
                       completion:(BNStringBlock)completion {
    if (sid <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, [self errorWithMessage:@"音频编号无效"]);
        });
        return;
    }
    NSString *url = [NSString stringWithFormat:@"https://www.bilibili.com/audio/music-service-c/web/url?sid=%lld&privilege=2&quality=2", sid];
    [self rawGET:url useCookie:YES priority:NSURLSessionTaskPriorityHigh completion:^(NSString *body, NSError *error) {
        if (error || !body.length) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, error ?: [self errorWithMessage:@"音频流地址获取失败"]);
            });
            return;
        }
        NSData *jsonData = [body dataUsingEncoding:NSUTF8StringEncoding];
        id parsed = jsonData ? [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil] : nil;
        if (![parsed isKindOfClass:NSDictionary.class]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, [self errorWithMessage:@"音频流格式异常"]);
            });
            return;
        }
        NSInteger code = [parsed[@"code"] integerValue];
        NSDictionary *data = [parsed[@"data"] isKindOfClass:NSDictionary.class] ? parsed[@"data"] : nil;
        NSArray *cdns = [data[@"cdns"] isKindOfClass:NSArray.class] ? data[@"cdns"] : @[];
        NSString *chosen = nil;
        for (id candidate in cdns) {
            NSString *norm = BNNormalizeHTTPSURLString(candidate);
            if (norm.length) {
                chosen = norm;
                break;
            }
        }
        if (code != 0 || !chosen.length) {
            NSString *msg = [parsed[@"msg"] isKindOfClass:NSString.class] ? parsed[@"msg"] :
                            ([parsed[@"message"] isKindOfClass:NSString.class] ? parsed[@"message"] : @"暂无可播放音频源");
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, [self errorWithMessage:msg]);
            });
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(chosen, nil);
        });
    }];
}

@end
