#import "BNHLSServer.h"
#import <UIKit/UIKit.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <stdlib.h>
#import <unistd.h>
#import <errno.h>
#import "BNTrace.h"
#import "BNCDN.h"
#import "BNHedgedFetcher.h"

static NSString * const BNHLSUserAgent =
    @"Mozilla/5.0 (iPad; CPU OS 10_3_3 like Mac OS X) AppleWebKit/603.3.8 "
    @"(KHTML, like Gecko) Mobile/14G60";

#pragma mark - Asset

@implementation BNHLSAsset

+ (instancetype)assetFromSelection:(NSDictionary *)selection {
    NSDictionary *dash = selection[@"dash"];
    if (![dash isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *video = dash[@"video"];
    NSDictionary *audio = [dash[@"audio"] isKindOfClass:NSDictionary.class] ? dash[@"audio"] : nil;
    if (![video isKindOfClass:NSDictionary.class]) return nil;
    BOOL hasAudio = ([audio[@"url"] isKindOfClass:NSString.class]
                     && [audio[@"url"] length] > 0
                     && [audio[@"segments"] isKindOfClass:NSArray.class]
                     && [audio[@"segments"] count] > 0);
    BNHLSAsset *asset = [BNHLSAsset new];
    asset.videoURL = video[@"url"];
    asset.videoBackupURLs = [video[@"backup_urls"] isKindOfClass:NSArray.class] ? video[@"backup_urls"] : @[];
    asset.videoInitStart = [video[@"init_start"] longLongValue];
    asset.videoInitEnd = [video[@"init_end"] longLongValue];
    asset.videoSegments = [video[@"segments"] isKindOfClass:NSArray.class] ? video[@"segments"] : @[];
    asset.videoCodec = [video[@"codec"] isKindOfClass:NSString.class] ? video[@"codec"] : @"avc1.4D401F";
    asset.width = [video[@"width"] integerValue];
    asset.height = [video[@"height"] integerValue];
    asset.frameRate = [video[@"frame_rate"] isKindOfClass:NSString.class] ? video[@"frame_rate"] : @"";
    asset.hasAudio = hasAudio;
    if (hasAudio) {
        asset.audioURL = audio[@"url"];
        asset.audioBackupURLs = [audio[@"backup_urls"] isKindOfClass:NSArray.class] ? audio[@"backup_urls"] : @[];
        asset.audioInitStart = [audio[@"init_start"] longLongValue];
        asset.audioInitEnd = [audio[@"init_end"] longLongValue];
        asset.audioSegments = [audio[@"segments"] isKindOfClass:NSArray.class] ? audio[@"segments"] : @[];
        asset.audioCodec = [audio[@"codec"] isKindOfClass:NSString.class] ? audio[@"codec"] : @"mp4a.40.2";
        asset.bandwidth = [video[@"bandwidth"] longLongValue] + [audio[@"bandwidth"] longLongValue];
    } else {
        asset.audioURL = nil;
        asset.audioBackupURLs = @[];
        asset.audioInitStart = 0;
        asset.audioInitEnd = 0;
        asset.audioSegments = @[];
        asset.audioCodec = @"";
        asset.bandwidth = [video[@"bandwidth"] longLongValue];
    }
    unsigned long long total = (unsigned long long)(asset.videoInitEnd - asset.videoInitStart + 1)
        + (hasAudio ? (unsigned long long)(asset.audioInitEnd - asset.audioInitStart + 1) : 0ULL);
    for (NSDictionary *segment in asset.videoSegments) {
        total += (unsigned long long)([segment[@"end"] longLongValue] - [segment[@"start"] longLongValue] + 1);
    }
    if (hasAudio) {
        for (NSDictionary *segment in asset.audioSegments) {
            total += (unsigned long long)([segment[@"end"] longLongValue] - [segment[@"start"] longLongValue] + 1);
        }
    }
    asset.sourceBytes = total;
    if (!asset.videoURL.length || !asset.videoSegments.count) return nil;
    return asset;
}

@end

#pragma mark - Server

@interface BNHLSProxyServer ()
@property (nonatomic, assign) int listenFD;
@property (nonatomic, assign) int port;
@property (nonatomic, strong) BNHLSAsset *asset;
@property (nonatomic, strong) NSArray<NSString *> *videoCandidates;
@property (nonatomic, strong) NSArray<NSString *> *audioCandidates;
@property (nonatomic, assign) BOOL initMarked;
@property (nonatomic, strong) dispatch_queue_t acceptQueue;
@property (nonatomic, strong) dispatch_queue_t clientQueue;
@property (nonatomic, strong) NSURLSession *upstream;
@property (nonatomic, assign) BOOL ownsUpstream;
@property (nonatomic, strong) NSCache<NSString *, NSData *> *cache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<void (^)(NSData * _Nullable)> *> *inFlightWaiters;
@property (nonatomic, strong) NSMutableArray<id<BNHedgedFetchTask>> *activeFetches;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *clients;
@property (nonatomic, strong) NSData *masterPlaylistData;
@property (nonatomic, strong) NSData *videoPlaylistData;
@property (nonatomic, strong) NSData *audioPlaylistData;
@property (nonatomic, assign) BOOL stopping;
@property (nonatomic, assign) unsigned long long bytesSent;
@property (nonatomic, assign) unsigned long long rawRequestCount;
@property (nonatomic, copy) NSString *authNonce;
@end

@implementation BNHLSProxyServer

- (NSUInteger)requestCount {
    return (NSUInteger)__atomic_load_n(&_rawRequestCount, __ATOMIC_RELAXED);
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _listenFD = -1;
    uint8_t rawNonce[16];
    arc4random_buf(rawNonce, sizeof(rawNonce));
    NSMutableString *hex = [NSMutableString stringWithCapacity:sizeof(rawNonce) * 2];
    for (size_t i = 0; i < sizeof(rawNonce); i++) {
        [hex appendFormat:@"%02x", rawNonce[i]];
    }
    _authNonce = [hex copy];
    _acceptQueue = dispatch_queue_create("com.dsh.bilinative.hls.accept", DISPATCH_QUEUE_SERIAL);
    _clientQueue = dispatch_queue_create("com.dsh.bilinative.hls.client", DISPATCH_QUEUE_CONCURRENT);
    _cache = [NSCache new];
    _cache.countLimit = 96;
    _cache.totalCostLimit = 48 * 1024 * 1024;
    _inFlightWaiters = [NSMutableDictionary dictionary];
    _activeFetches = [NSMutableArray array];
    _clients = [NSMutableSet set];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleMemoryWarning:)
                                                 name:UIApplicationDidReceiveMemoryWarningNotification
                                               object:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self stop];
}

- (void)handleMemoryWarning:(NSNotification *)note {
    (void)note;
    [self.cache removeAllObjects];
    BNTrace(@"hls memory_warning cache_cleared");
}

- (BOOL)startWithAsset:(BNHLSAsset *)asset error:(NSError **)error {
    return [self startWithAsset:asset session:nil error:error];
}

- (void)preparePlaylistsForAsset:(BNHLSAsset *)asset {
    if (!asset) return;
    self.asset = asset;
    self.masterPlaylistData = [[self masterPlaylist] dataUsingEncoding:NSUTF8StringEncoding];
    self.videoPlaylistData = [[self mediaPlaylistForVideo:YES] dataUsingEncoding:NSUTF8StringEncoding];
    self.audioPlaylistData = asset.hasAudio ? [[self mediaPlaylistForVideo:NO] dataUsingEncoding:NSUTF8StringEncoding] : nil;
}

- (BOOL)startWithAsset:(BNHLSAsset *)asset session:(NSURLSession *)session error:(NSError **)error {
    if (session) {
        self.upstream = session;
        self.ownsUpstream = NO;
    } else if (!self.upstream) {
        NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        configuration.timeoutIntervalForRequest = 18;
        configuration.timeoutIntervalForResource = 24;
        configuration.HTTPShouldSetCookies = NO;
        configuration.HTTPCookieStorage = nil;
        configuration.HTTPMaximumConnectionsPerHost = 6;
        self.upstream = [NSURLSession sessionWithConfiguration:configuration];
        self.ownsUpstream = YES;
    }
    if (self.asset != asset || !self.masterPlaylistData.length || !self.videoPlaylistData.length) {
        [self preparePlaylistsForAsset:asset];
    }
    NSMutableArray *video = [NSMutableArray array];
    if (asset.videoURL.length) [video addObject:asset.videoURL];
    [video addObjectsFromArray:asset.videoBackupURLs ?: @[]];
    NSMutableArray *audio = [NSMutableArray array];
    if (asset.hasAudio && asset.audioURL.length) {
        [audio addObject:asset.audioURL];
        [audio addObjectsFromArray:asset.audioBackupURLs ?: @[]];
    }
    @synchronized (self) {
        self.videoCandidates = BNOrderCDNURLs(video);
        self.audioCandidates = BNOrderCDNURLs(audio);
    }
    BNTrace(@"hls cdn_order video=%lu audio=%lu snapshot=%@", (unsigned long)self.videoCandidates.count, (unsigned long)self.audioCandidates.count, BNCDNSnapshot());
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        if (error) *error = [self errorWithMessage:@"无法启动视频流服务"];
        return NO;
    }
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(0);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(fd, 16) != 0) {
        close(fd);
        if (error) *error = [self errorWithMessage:@"无法启动视频流服务"];
        return NO;
    }
    socklen_t length = sizeof(addr);
    if (getsockname(fd, (struct sockaddr *)&addr, &length) != 0) {
        close(fd);
        if (error) *error = [self errorWithMessage:@"无法启动视频流服务"];
        return NO;
    }
    self.listenFD = fd;
    self.port = ntohs(addr.sin_port);
    self.stopping = NO;
    BNTrace(@"hls start port=%d", self.port);
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.acceptQueue, ^{
        [weakSelf acceptLoop];
    });
    [self prewarmStartupSegments];
    return YES;
}

- (void)seedVideoInitData:(NSData *)videoInit audioInitData:(NSData *)audioInit {
    if (!self.asset) return;
    if (videoInit.length) {
        NSString *key = [self cacheKeyForVideo:YES start:self.asset.videoInitStart end:self.asset.videoInitEnd];
        [self.cache setObject:videoInit forKey:key cost:videoInit.length];
    }
    if (audioInit.length && self.asset.hasAudio) {
        NSString *key = [self cacheKeyForVideo:NO start:self.asset.audioInitStart end:self.asset.audioInitEnd];
        [self.cache setObject:audioInit forKey:key cost:audioInit.length];
    }
}

- (void)prewarmStartupSegments {
    if (!self.asset || self.stopping) return;
    [self prefetchVideo:YES init:YES segmentIndex:-1];
    [self prefetchVideo:YES init:NO segmentIndex:0];
    if (self.asset.hasAudio) {
        [self prefetchVideo:NO init:YES segmentIndex:-1];
        [self prefetchVideo:NO init:NO segmentIndex:0];
    }
}

- (void)prefetchVideo:(BOOL)video init:(BOOL)isInit segmentIndex:(NSInteger)segmentIndex {
    if (self.stopping || !self.asset) return;
    if (!video && !self.asset.hasAudio) return;
    long long start = 0;
    long long end = 0;
    if (isInit) {
        start = video ? self.asset.videoInitStart : self.asset.audioInitStart;
        end = video ? self.asset.videoInitEnd : self.asset.audioInitEnd;
    } else {
        NSArray<NSDictionary *> *segments = video ? self.asset.videoSegments : self.asset.audioSegments;
        if (segmentIndex < 0 || segmentIndex >= (NSInteger)segments.count) return;
        start = [segments[segmentIndex][@"start"] longLongValue];
        end = [segments[segmentIndex][@"end"] longLongValue];
    }
    if (start < 0 || end < start) return;
    NSString *key = [self cacheKeyForVideo:video start:start end:end];
    if ([self.cache objectForKey:key]) return;
    NSTimeInterval hedgeDelay = (isInit || segmentIndex < (video ? 3 : 2)) ? 0.50 : 1.50;
    [self fetchRangeKey:key video:video start:start end:end isInit:isInit hedgeDelay:hedgeDelay completion:nil];
}

- (unsigned long long)sourceBytes {
    return self.asset.sourceBytes;
}

- (NSString *)masterURLString {
    if (self.port <= 0) return nil;
    return [NSString stringWithFormat:@"http://127.0.0.1:%d/%@/master.m3u8", self.port, self.authNonce];
}

- (void)acceptLoop {
    while (!self.stopping && self.listenFD >= 0) {
        int client = accept(self.listenFD, NULL, NULL);
        if (client < 0) {
            if (errno == EINTR) continue;
            BNTrace(@"hls accept_error errno=%d", errno);
            break;
        }
        int yes = 1;
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
        @synchronized (self.clients) {
            [self.clients addObject:@(client)];
        }
        dispatch_async(self.clientQueue, ^{
            [self handleClient:client];
        });
    }
}

- (void)stop {
    if (self.stopping && self.listenFD < 0) return;
    self.stopping = YES;
    if (self.listenFD >= 0) {
        shutdown(self.listenFD, SHUT_RDWR);
        close(self.listenFD);
        self.listenFD = -1;
    }
    self.port = 0;
    NSArray<id<BNHedgedFetchTask>> *fetchesToCancel = nil;
    NSDictionary<NSString *, NSMutableArray<void (^)(NSData * _Nullable)> *> *waitersCopy = nil;
    @synchronized (self) {
        fetchesToCancel = self.activeFetches.copy;
        [self.activeFetches removeAllObjects];
        waitersCopy = self.inFlightWaiters.copy;
        [self.inFlightWaiters removeAllObjects];
    }
    for (id<BNHedgedFetchTask> task in fetchesToCancel) {
        [task cancel];
    }
    for (NSArray<void (^)(NSData * _Nullable)> *callbacks in waitersCopy.allValues) {
        for (void (^cb)(NSData * _Nullable) in callbacks) {
            cb(nil);
        }
    }
    if (self.ownsUpstream && self.upstream) {
        [self.upstream invalidateAndCancel];
        self.upstream = nil;
    }
    @synchronized (self.clients) {
        for (NSNumber *number in self.clients) {
            int clientFD = number.intValue;
            if (clientFD >= 0) {
                shutdown(clientFD, SHUT_RDWR);
                close(clientFD);
            }
        }
        [self.clients removeAllObjects];
    }
    [self.cache removeAllObjects];
}

- (void)closeClient:(int)client {
    BOOL shouldClose = NO;
    @synchronized (self.clients) {
        if ([self.clients containsObject:@(client)]) {
            shouldClose = YES;
            [self.clients removeObject:@(client)];
        }
    }
    if (shouldClose && client >= 0) {
        shutdown(client, SHUT_RDWR);
        close(client);
    }
}

- (NSError *)errorWithMessage:(NSString *)message {
    return [NSError errorWithDomain:@"BiliNativeRS.HLS" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

#pragma mark - HTTP

- (void)handleClient:(int)client {
    @autoreleasepool {
        struct timeval timeout;
        timeout.tv_sec = 8;
        timeout.tv_usec = 0;
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
        NSData *requestData = [self readRequest:client];
        if (!requestData.length) {
            [self closeClient:client];
            return;
        }
        NSString *request = [[NSString alloc] initWithData:requestData encoding:NSUTF8StringEncoding];
        NSArray<NSString *> *lines = [request componentsSeparatedByString:@"\r\n"];
        if (!lines.count) {
            [self closeClient:client];
            return;
        }
        NSArray<NSString *> *requestLine = [lines.firstObject componentsSeparatedByString:@" "];
        if (requestLine.count < 2) {
            [self closeClient:client];
            return;
        }
        NSString *path = [requestLine[1] componentsSeparatedByString:@"?"].firstObject;
        NSString *rangeHeader = nil;
        for (NSString *line in lines) {
            if ([line.lowercaseString hasPrefix:@"range:"]) {
                rangeHeader = [line substringFromIndex:6];
                break;
            }
        }
        [self respondToClient:client path:path rangeHeader:rangeHeader];
    }
}

- (NSString *)cacheKeyForVideo:(BOOL)video start:(long long)start end:(long long)end {
    return [NSString stringWithFormat:@"%@|%lld-%lld", video ? @"v" : @"a", start, end];
}

- (void)respondToClient:(int)client path:(NSString *)path rangeHeader:(NSString *)rangeHeader {
    NSString *noncePrefix = [NSString stringWithFormat:@"/%@/", self.authNonce];
    if (!path.length || ![path hasPrefix:noncePrefix]) {
        [self sendBody:nil type:@"text/plain" range:nil client:client status:403];
        return;
    }
    __atomic_fetch_add(&_rawRequestCount, 1, __ATOMIC_RELAXED);
    NSString *routePath = [path substringFromIndex:noncePrefix.length - 1];
    if ([routePath isEqualToString:@"/master.m3u8"]) {
        NSData *master = self.masterPlaylistData ?: [[self masterPlaylist] dataUsingEncoding:NSUTF8StringEncoding];
        [self sendBody:master
                  type:@"application/vnd.apple.mpegurl"
                 range:nil
                client:client];
        return;
    }
    if ([routePath isEqualToString:@"/video.m3u8"] || [routePath isEqualToString:@"/audio.m3u8"]) {
        BOOL video = [routePath isEqualToString:@"/video.m3u8"];
        if (!video && !self.asset.hasAudio) {
            [self sendBody:nil type:@"text/plain" range:nil client:client status:404];
            return;
        }
        BNTrace(@"hls variant video=%d", video);
        NSData *playlistData = video
            ? (self.videoPlaylistData ?: [[self mediaPlaylistForVideo:YES] dataUsingEncoding:NSUTF8StringEncoding])
            : (self.audioPlaylistData ?: [[self mediaPlaylistForVideo:NO] dataUsingEncoding:NSUTF8StringEncoding]);
        [self sendBody:playlistData
                  type:@"application/vnd.apple.mpegurl"
                 range:nil
                client:client];
        return;
    }
    long long start = 0;
    long long end = 0;
    BOOL isInit = NO;
    NSInteger segmentIndex = -1;
    if ([routePath isEqualToString:@"/v/init.mp4"]) {
        BNTrace(@"hls init video");
        isInit = YES;
        start = self.asset.videoInitStart;
        end = self.asset.videoInitEnd;
    } else if ([routePath isEqualToString:@"/a/init.mp4"]) {
        if (!self.asset.hasAudio) {
            [self sendBody:nil type:@"text/plain" range:nil client:client status:404];
            return;
        }
        BNTrace(@"hls init audio");
        isInit = YES;
        start = self.asset.audioInitStart;
        end = self.asset.audioInitEnd;
    } else if ([routePath hasPrefix:@"/v/seg/"] || [routePath hasPrefix:@"/a/seg/"]) {
        BOOL video = [routePath hasPrefix:@"/v/"];
        if (!video && !self.asset.hasAudio) {
            [self sendBody:nil type:@"text/plain" range:nil client:client status:404];
            return;
        }
        NSString *prefix = video ? @"/v/seg/" : @"/a/seg/";
        NSString *number = [routePath substringFromIndex:prefix.length];
        number = [number componentsSeparatedByString:@"."].firstObject;
        NSInteger index = number.integerValue;
        NSArray<NSDictionary *> *segments = video ? self.asset.videoSegments : self.asset.audioSegments;
        if (index < 0 || index >= (NSInteger)segments.count) {
            [self sendBody:nil type:@"text/plain" range:nil client:client status:404];
            return;
        }
        segmentIndex = index;
        NSDictionary *segment = segments[index];
        if (index < 2) BNTrace(@"hls seg video=%d index=%ld", video, (long)index);
        start = [segment[@"start"] longLongValue];
        end = [segment[@"end"] longLongValue];
    } else {
        [self sendBody:nil type:@"text/plain" range:nil client:client status:404];
        return;
    }
    BOOL video = [routePath hasPrefix:@"/v/"];
    NSString *key = [self cacheKeyForVideo:video start:start end:end];
    NSData *cached = [self.cache objectForKey:key];
    if (cached.length) {
        [self sendBody:cached type:@"video/mp4" range:rangeHeader client:client];
        if (!isInit) {
            [self prefetchVideo:video init:NO segmentIndex:segmentIndex + 1];
            [self prefetchVideo:video init:NO segmentIndex:segmentIndex + 2];
        }
        return;
    }
    NSTimeInterval hedgeDelay = (isInit || segmentIndex < (video ? 3 : 2)) ? 0.50 : 1.50;
    __weak typeof(self) weakSelf = self;
    [self fetchRangeKey:key video:video start:start end:end isInit:isInit hedgeDelay:hedgeDelay completion:^(NSData *data) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.stopping) {
            [self closeClient:client];
            return;
        }
        if (!data.length) {
            [self sendBody:nil type:@"text/plain" range:nil client:client status:502];
            return;
        }
        [self sendBody:data type:@"video/mp4" range:rangeHeader client:client];
        if (!isInit) {
            [self prefetchVideo:video init:NO segmentIndex:segmentIndex + 1];
            [self prefetchVideo:video init:NO segmentIndex:segmentIndex + 2];
        }
    }];
}

- (void)fetchRangeKey:(NSString *)key
                video:(BOOL)video
                start:(long long)start
                  end:(long long)end
               isInit:(BOOL)isInit
           hedgeDelay:(NSTimeInterval)hedgeDelay
           completion:(nullable void (^)(NSData * _Nullable data))completion {
    NSData *cached = [self.cache objectForKey:key];
    if (cached.length) {
        if (completion) completion(cached);
        return;
    }
    NSArray<NSString *> *candidates = nil;
    @synchronized (self) {
        if (self.stopping) {
            if (completion) completion(nil);
            return;
        }
        NSMutableArray *waiters = self.inFlightWaiters[key];
        if (waiters) {
            if (completion) [waiters addObject:[completion copy]];
            return;
        }
        waiters = [NSMutableArray array];
        if (completion) [waiters addObject:[completion copy]];
        self.inFlightWaiters[key] = waiters;
        candidates = video ? self.videoCandidates : self.audioCandidates;
    }
    if (!candidates.count) {
        NSArray *waitersCopy = nil;
        @synchronized (self) {
            waitersCopy = self.inFlightWaiters[key].copy;
            [self.inFlightWaiters removeObjectForKey:key];
        }
        for (void (^cb)(NSData * _Nullable) in waitersCopy) cb(nil);
        return;
    }
    [self performRangeFetchForKey:key
                            video:video
                            start:start
                              end:end
                           isInit:isInit
                       hedgeDelay:hedgeDelay
                       allowRetry:YES
                       candidates:candidates];
}

- (void)performRangeFetchForKey:(NSString *)key
                          video:(BOOL)video
                          start:(long long)start
                            end:(long long)end
                         isInit:(BOOL)isInit
                     hedgeDelay:(NSTimeInterval)hedgeDelay
                     allowRetry:(BOOL)allowRetry
                     candidates:(NSArray<NSString *> *)candidates {
    __weak typeof(self) weakSelf = self;
    __block id<BNHedgedFetchTask> fetchTask = nil;
    fetchTask = [BNHedgedFetcher fetchURLs:candidates
                                     start:start
                                       end:end
                                   timeout:12
                                hedgeDelay:hedgeDelay
                                   session:self.upstream
                                completion:^(NSData *data, NSString *winner, NSTimeInterval ttfb, NSArray<NSString *> *failedURLs, NSError *error) {
        (void)error;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        for (NSString *failed in failedURLs) BNNoteCDNResult(failed, NO, 0);

        BOOL shouldRetry = NO;
        @synchronized (self) {
            if (fetchTask) [self.activeFetches removeObject:fetchTask];
            if (!data.length && allowRetry && !self.stopping && self.inFlightWaiters[key] != nil) {
                shouldRetry = YES;
            }
        }
        if (shouldRetry) {
            BNTrace(@"hls fetch_retry video=%d start=%lld", video, start);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                           dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                __strong typeof(weakSelf) inner = weakSelf;
                if (!inner) return;
                NSArray<NSString *> *retryCandidates = nil;
                NSArray *abortWaiters = nil;
                @synchronized (inner) {
                    if (inner.stopping || !inner.inFlightWaiters[key]) {
                        abortWaiters = inner.inFlightWaiters[key].copy;
                        [inner.inFlightWaiters removeObjectForKey:key];
                    } else {
                        retryCandidates = video ? inner.videoCandidates : inner.audioCandidates;
                    }
                }
                if (abortWaiters.count) {
                    for (void (^cb)(NSData * _Nullable) in abortWaiters) cb(nil);
                    return;
                }
                if (!retryCandidates.count) {
                    NSArray *waitersCopy = nil;
                    @synchronized (inner) {
                        waitersCopy = inner.inFlightWaiters[key].copy;
                        [inner.inFlightWaiters removeObjectForKey:key];
                    }
                    for (void (^cb)(NSData * _Nullable) in waitersCopy) cb(nil);
                    return;
                }
                [inner performRangeFetchForKey:key
                                         video:video
                                         start:start
                                           end:end
                                        isInit:isInit
                                    hedgeDelay:hedgeDelay
                                    allowRetry:NO
                                    candidates:retryCandidates];
            });
            return;
        }

        NSArray *waitersCopy = nil;
        BOOL markInit = NO;
        @synchronized (self) {
            waitersCopy = self.inFlightWaiters[key].copy;
            [self.inFlightWaiters removeObjectForKey:key];
            if (data.length && !self.stopping) {
                if (isInit && !self.initMarked) {
                    self.initMarked = YES;
                    markInit = YES;
                }
                [self promoteWinnerLocked:winner video:video];
            }
        }
        if (self.stopping) {
            for (void (^cb)(NSData * _Nullable) in waitersCopy) cb(nil);
            return;
        }
        if (!data.length) {
            BNTrace(@"hls fetch_failed video=%d start=%lld", video, start);
            for (void (^cb)(NSData * _Nullable) in waitersCopy) cb(nil);
            return;
        }
        BNNoteCDNResult(winner, YES, ttfb);
        if (markInit) BNStartupMark(@"cdn_init");
        BNTrace(@"hls fetch ok video=%d start=%lld bytes=%lu ttfb_ms=%.0f winner=%@ failed=%lu",
              video, start, (unsigned long)data.length, ttfb * 1000.0, [[NSURL URLWithString:winner] host] ?: @"", (unsigned long)failedURLs.count);
        [self.cache setObject:data forKey:key cost:data.length];
        for (void (^cb)(NSData * _Nullable) in waitersCopy) cb(data);
    }];
    if (fetchTask) {
        @synchronized (self) {
            if (!self.stopping && self.inFlightWaiters[key]) {
                [self.activeFetches addObject:fetchTask];
            } else {
                [fetchTask cancel];
            }
        }
    }
}

- (void)promoteWinnerLocked:(NSString *)winner video:(BOOL)video {
    if (!winner.length) return;
    NSArray *current = video ? self.videoCandidates : self.audioCandidates;
    if (!current.count || [current.firstObject isEqualToString:winner]) return;
    NSMutableArray *ordered = [current mutableCopy];
    [ordered removeObject:winner];
    [ordered insertObject:winner atIndex:0];
    if (video) self.videoCandidates = ordered.copy; else self.audioCandidates = ordered.copy;
}

- (void)sendBody:(NSData *)source type:(NSString *)contentType range:(NSString *)rangeHeader client:(int)client {
    [self sendBody:source type:contentType range:rangeHeader client:client status:200];
}

- (void)sendBody:(NSData *)source
            type:(NSString *)contentType
           range:(NSString *)rangeHeader
          client:(int)client
          status:(NSInteger)status {
    NSData *body = source ?: [NSData data];
    NSInteger finalStatus = status;
    NSString *contentRange = nil;
    NSUInteger fullLength = body.length;
    if (finalStatus == 200 && rangeHeader.length) {
        NSRange requested = [self parseRange:rangeHeader length:body.length];
        if (requested.location != NSNotFound) {
            body = [body subdataWithRange:requested];
            finalStatus = 206;
            contentRange = [NSString stringWithFormat:@"bytes %lu-%lu/%lu",
                            (unsigned long)requested.location,
                            (unsigned long)(requested.location + requested.length - 1),
                            (unsigned long)fullLength];
        }
    }
    NSString *reason = finalStatus == 200 ? @"OK"
        : (finalStatus == 206 ? @"Partial Content"
        : (finalStatus == 403 ? @"Forbidden"
        : (finalStatus == 404 ? @"Not Found" : @"Error")));
    NSString *head = [NSString stringWithFormat:
        @"HTTP/1.1 %ld %@\r\nContent-Type: %@\r\nContent-Length: %lu\r\n"
        @"Cache-Control: no-cache\r\nConnection: close\r\n%@\r\n",
        (long)finalStatus, reason, contentType, (unsigned long)body.length,
        contentRange.length ? [NSString stringWithFormat:@"Content-Range: %@\r\n", contentRange] : @""];
    NSMutableData *response = [NSMutableData dataWithData:[head dataUsingEncoding:NSUTF8StringEncoding]];
    if (body.length) [response appendData:body];
    @synchronized (self) {
        self.bytesSent += body.length;
    }
    BNTrace(@"hls send status=%ld bytes=%lu type=%@", (long)finalStatus, (unsigned long)body.length, contentType);
    [self sendAll:client data:response];
    [self closeClient:client];
}

- (NSData *)readRequest:(int)client {
    NSMutableData *data = [NSMutableData data];
    char buffer[4096];
    while (data.length < 16384) {
        ssize_t count = read(client, buffer, sizeof(buffer));
        if (count <= 0) break;
        [data appendBytes:buffer length:(NSUInteger)count];
        if ([data rangeOfData:[@"\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding]
                      options:0 range:NSMakeRange(0, data.length)].location != NSNotFound) {
            break;
        }
    }
    return data;
}

- (void)sendAll:(int)client data:(NSData *)data {
    const uint8_t *bytes = data.bytes;
    NSUInteger remaining = data.length;
    while (remaining > 0) {
        ssize_t written = send(client, bytes, remaining, 0);
        if (written <= 0) break;
        bytes += written;
        remaining -= (NSUInteger)written;
    }
}

- (NSRange)parseRange:(NSString *)header length:(NSUInteger)length {
    NSRange dash = [header rangeOfString:@"-"];
    if (dash.location == NSNotFound) return NSMakeRange(NSNotFound, 0);
    NSString *startText = [[header substringToIndex:dash.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSString *endText = [[header substringFromIndex:dash.location + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSInteger start = startText.integerValue;
    NSInteger end = endText.length ? endText.integerValue : (NSInteger)length - 1;
    if (start < 0 || start >= (NSInteger)length) return NSMakeRange(NSNotFound, 0);
    if (end < start) return NSMakeRange(NSNotFound, 0);
    end = MIN(end, (NSInteger)length - 1);
    return NSMakeRange((NSUInteger)start, (NSUInteger)(end - start + 1));
}

#pragma mark - Playlists

static NSString *BNManifestSafeVideoCodec(NSString *codec) {
    if (![codec isKindOfClass:NSString.class] || codec.length == 0) {
        return @"avc1.4D401F";
    }
    if (![[codec lowercaseString] hasPrefix:@"avc1."]) {
        return codec;
    }
    NSRange dotRange = [codec rangeOfString:@"."];
    if (dotRange.location == NSNotFound) return codec;
    NSString *profile = [codec substringFromIndex:dotRange.location + 1];
    if (profile.length != 6) return codec;
    NSCharacterSet *nonHex = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet];
    if ([profile rangeOfCharacterFromSet:nonHex].location != NSNotFound) {
        return codec;
    }
    NSString *prefix = [profile substringToIndex:4];
    NSString *levelHex = [profile substringFromIndex:4];
    unsigned int level = 0;
    if (![[NSScanner scannerWithString:levelHex] scanHexInt:&level]) {
        return codec;
    }
    // iPad7,3 / iOS 10.3.3 hardware-decodes AVC Level 5.2 (0x34) streams smoothly,
    // while AVFoundation's HLS manifest parser rejects avc1.* levels > 0x33.
    // Clamp only #EXT-X-STREAM-INF CODECS; keep the real avcC intact in init.mp4.
    if (level > 0x33) {
        return [NSString stringWithFormat:@"%@.%@33", [codec substringToIndex:dotRange.location], prefix];
    }
    return codec;
}

- (NSString *)masterPlaylist {
    long long bandwidth = self.asset.bandwidth > 0 ? self.asset.bandwidth : 2000000;
    NSInteger width = self.asset.width > 0 ? self.asset.width : 1920;
    NSInteger height = self.asset.height > 0 ? self.asset.height : 1080;
    NSString *videoCodec = BNManifestSafeVideoCodec(self.asset.videoCodec);
    if (!self.asset.hasAudio) {
        return [NSString stringWithFormat:
            @"#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-INDEPENDENT-SEGMENTS\n"
             "#EXT-X-STREAM-INF:BANDWIDTH=%lld,RESOLUTION=%ldx%ld,CODECS=\"%@\"\n"
             "/%@/video.m3u8\n",
            bandwidth, (long)width, (long)height, videoCodec, self.authNonce];
    }
    return [NSString stringWithFormat:
        @"#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-INDEPENDENT-SEGMENTS\n"
         "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"音频\",DEFAULT=YES,AUTOSELECT=YES,URI=\"/%@/audio.m3u8\"\n"
         "#EXT-X-STREAM-INF:BANDWIDTH=%lld,RESOLUTION=%ldx%ld,CODECS=\"%@,%@\",AUDIO=\"aud\"\n"
         "/%@/video.m3u8\n",
        self.authNonce, bandwidth, (long)width, (long)height, videoCodec, self.asset.audioCodec, self.authNonce];
}

- (NSString *)mediaPlaylistForVideo:(BOOL)video {
    NSArray<NSDictionary *> *segments = video ? self.asset.videoSegments : self.asset.audioSegments;
    long long maxMs = 0;
    NSMutableString *out = [NSMutableString stringWithCapacity:256 + segments.count * 38];
    [out appendString:@"#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-PLAYLIST-TYPE:VOD\n"];
    for (NSDictionary *segment in segments) {
        maxMs = MAX(maxMs, [segment[@"duration_ms"] longLongValue]);
    }
    NSInteger target = (NSInteger)((maxMs + 999) / 1000);
    if (target < 1) target = 1;
    [out appendFormat:@"#EXT-X-TARGETDURATION:%ld\n#EXT-X-MEDIA-SEQUENCE:0\n", (long)target];
    [out appendFormat:@"#EXT-X-MAP:URI=\"/%@/%@/init.mp4\"\n", self.authNonce, video ? @"v" : @"a"];
    for (NSInteger index = 0; index < (NSInteger)segments.count; index++) {
        double duration = [segments[index][@"duration_ms"] longLongValue] / 1000.0;
        if (duration <= 0) duration = 0.001;
        [out appendFormat:@"#EXTINF:%.3f,\n/%@/%@/seg/%ld.m4s\n", duration, self.authNonce, video ? @"v" : @"a", (long)index];
    }
    [out appendString:@"#EXT-X-ENDLIST\n"];
    return out;
}

#pragma mark - Upstream range

- (void)fetchURLs:(NSArray<NSString *> *)urls
             start:(long long)start
               end:(long long)end
        completion:(void (^)(NSData * _Nullable))completion {
    [self tryURLs:urls index:0 start:start end:end completion:completion];
}

- (void)tryURLs:(NSArray<NSString *> *)urls
           index:(NSInteger)index
           start:(long long)start
             end:(long long)end
      completion:(void (^)(NSData * _Nullable))completion {
    if (index >= (NSInteger)urls.count) {
        completion(nil);
        return;
    }
    NSString *urlString = urls[index];
    NSString *key = [NSString stringWithFormat:@"%@|%lld-%lld", urlString, start, end];
    NSData *cached = [self.cache objectForKey:key];
    if (cached.length) {
        completion(cached);
        return;
    }
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        [self tryURLs:urls index:index + 1 start:start end:end completion:completion];
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 6;
    [request setValue:BNHLSUserAgent forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://www.bilibili.com/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"https://www.bilibili.com" forHTTPHeaderField:@"Origin"];
    [request setValue:@"*/*" forHTTPHeaderField:@"Accept"];
    [request setValue:[NSString stringWithFormat:@"bytes=%lld-%lld", start, end] forHTTPHeaderField:@"Range"];
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [self.upstream dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.stopping) {
            completion(nil);
            return;
        }
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
            ? ((NSHTTPURLResponse *)response).statusCode : 0;
        NSData *wanted = nil;
        if (!error && (status == 200 || status == 206)) {
            if (status == 200 && start > 0) {
                if ((long long)data.length > end) {
                    wanted = [data subdataWithRange:NSMakeRange((NSUInteger)start, (NSUInteger)(end - start + 1))];
                }
            } else {
                wanted = data;
            }
        }
        if (wanted.length) {
            [self.cache setObject:wanted forKey:key cost:wanted.length];
            BNTrace(@"hls fetch status=%ld bytes=%lu start=%lld", (long)status, (unsigned long)wanted.length, start);
            completion(wanted);
        } else {
            BNTrace(@"hls fetch_retry status=%ld start=%lld", (long)status, start);
            [self tryURLs:urls index:index + 1 start:start end:end completion:completion];
        }
    }];
    [task resume];
}

@end
