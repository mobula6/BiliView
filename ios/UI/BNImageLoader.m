#import "BNImageLoader.h"
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>

static NSString * const BNImageUserAgent =
    @"Mozilla/5.0 (iPad; CPU OS 10_3_3 like Mac OS X) AppleWebKit/603.3.8 "
    @"(KHTML, like Gecko) Mobile/14G60";

static const NSUInteger BNMaxConcurrentPrefetchCount = 6;
static const NSUInteger BNHotCacheMaxCount = 64;
static const NSUInteger BNMaxCallbacksPerFrame = 3;

typedef NS_ENUM(NSInteger, BNImageOptimizeMode) {
    BNImageOptimizeModeEmoji = 0,
    BNImageOptimizeModeCover16x9,
    BNImageOptimizeModeSquareAvatar,
    BNImageOptimizeModeAspectWidth,
    BNImageOptimizeModeFull,
};

@interface BNImageToken : NSObject
@property (nonatomic, copy) NSString *cacheKey;
@property (nonatomic, copy) NSString *waiterId;
@property (nonatomic, assign) BOOL prefetch;
@property (atomic, assign) BOOL cancelled;
@property (nonatomic, copy, nullable) void (^completion)(UIImage * _Nullable image);
@end

@implementation BNImageToken
@end

@interface BNImageDeliveryItem : NSObject
@property (nonatomic, strong) BNImageToken *token;
@property (nonatomic, strong, nullable) UIImage *image;
@end

@implementation BNImageDeliveryItem
@end

@interface BNImageLoader () {
    NSCache<NSString *, NSString *> *_urlKeyCaches[5][7];
}
@property (nonatomic, assign) CGFloat screenScale;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *cache;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *emojiCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *hotCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *hotTicks;
@property (nonatomic, assign) uint64_t hotTickCounter;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSOperationQueue *decodeQueue;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<BNImageToken *> *> *inFlight;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSURLSessionDataTask *> *inFlightTasks;
@property (nonatomic, strong) NSMutableSet<NSString *> *activePrefetchKeys;
@property (nonatomic, strong) NSMutableArray<BNImageDeliveryItem *> *pendingDeliveries;
@property (nonatomic, assign) BOOL drainScheduled;
@property (nonatomic, strong, nullable) CADisplayLink *batchDisplayLink;
@end

@implementation BNImageLoader

+ (instancetype)sharedLoader {
    static BNImageLoader *loader;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ loader = [BNImageLoader new]; });
    return loader;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _screenScale = MAX(1.0, [UIScreen mainScreen].scale);
    _cache = [NSCache new];
    _cache.countLimit = 260;
    _cache.totalCostLimit = 96 * 1024 * 1024;
    _emojiCache = [NSCache new];
    _emojiCache.countLimit = 400;
    _emojiCache.totalCostLimit = 24 * 1024 * 1024;
    for (NSInteger m = 0; m < 5; m++) {
        for (NSInteger b = 0; b < 7; b++) {
            NSCache<NSString *, NSString *> *kc = [NSCache new];
            kc.countLimit = 400;
            _urlKeyCaches[m][b] = kc;
        }
    }
    _hotCache = [NSMutableDictionary dictionaryWithCapacity:BNHotCacheMaxCount];
    _hotTicks = [NSMutableDictionary dictionaryWithCapacity:BNHotCacheMaxCount];
    _inFlight = [NSMutableDictionary dictionary];
    _inFlightTasks = [NSMutableDictionary dictionary];
    _activePrefetchKeys = [NSMutableSet set];
    _pendingDeliveries = [NSMutableArray array];

    // Keep 1 A10X active core free for 120Hz main-thread scrolling while decoding images.
    _decodeQueue = [[NSOperationQueue alloc] init];
    _decodeQueue.name = @"com.dsh.bilinative.image.decode";
    _decodeQueue.maxConcurrentOperationCount = 2;
    _decodeQueue.qualityOfService = NSQualityOfServiceUtility;

    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration defaultSessionConfiguration];
    configuration.timeoutIntervalForRequest = 20;
    configuration.timeoutIntervalForResource = 30;
    configuration.HTTPMaximumConnectionsPerHost = 6;
    NSURLCache *cache = [[NSURLCache alloc] initWithMemoryCapacity:24 * 1024 * 1024
                                                      diskCapacity:128 * 1024 * 1024
                                                          diskPath:@"bn-images"];
    configuration.URLCache = cache;
    configuration.requestCachePolicy = NSURLRequestUseProtocolCachePolicy;
    _session = [NSURLSession sessionWithConfiguration:configuration];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleMemoryWarning:)
                                                 name:UIApplicationDidReceiveMemoryWarningNotification
                                               object:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_batchDisplayLink invalidate];
    _batchDisplayLink = nil;
}

- (void)handleMemoryWarning:(NSNotification *)notification {
    (void)notification;
    [self clearMemoryCache];
}

- (nullable id)loadImageAtURL:(NSString *)url targetWidth:(CGFloat)targetWidth completion:(void (^)(UIImage *))completion {
    return [self loadImageAtURL:url targetWidth:targetWidth mode:BNImageOptimizeModeCover16x9 completion:completion];
}

- (nullable id)loadAvatarAtURL:(NSString *)url targetWidth:(CGFloat)targetWidth completion:(void (^)(UIImage *))completion {
    return [self loadImageAtURL:url targetWidth:targetWidth mode:BNImageOptimizeModeSquareAvatar completion:completion];
}

- (nullable id)loadAspectImageAtURL:(NSString *)url targetWidth:(CGFloat)targetWidth completion:(void (^)(UIImage *))completion {
    return [self loadImageAtURL:url targetWidth:targetWidth mode:BNImageOptimizeModeAspectWidth completion:completion];
}

- (nullable id)prefetchImageAtURL:(NSString *)url targetWidth:(CGFloat)targetWidth {
    return [self enqueueImageAtURL:url targetWidth:targetWidth mode:BNImageOptimizeModeCover16x9 isPrefetch:YES completion:nil];
}

- (nullable id)prefetchAspectImageAtURL:(NSString *)url targetWidth:(CGFloat)targetWidth {
    return [self enqueueImageAtURL:url targetWidth:targetWidth mode:BNImageOptimizeModeAspectWidth isPrefetch:YES completion:nil];
}

- (nullable id)loadEmojiAtURL:(NSString *)url completion:(void (^)(UIImage *))completion {
    return [self loadImageAtURL:url targetWidth:36 mode:BNImageOptimizeModeEmoji completion:completion];
}

- (nullable id)loadFullImageAtURL:(NSString *)url completion:(void (^)(UIImage *))completion {
    return [self loadImageAtURL:url targetWidth:1024 mode:BNImageOptimizeModeFull completion:completion];
}

- (nullable UIImage *)cachedEmojiAtURL:(NSString *)url {
    if (!url.length) return nil;
    UIImage *direct = [self.emojiCache objectForKey:url];
    if (direct) return direct;
    NSString *key = [self resolvedKeyForURL:url targetWidth:36 mode:BNImageOptimizeModeEmoji pixelWidth:NULL];
    return key.length ? [self.emojiCache objectForKey:key] : nil;
}

- (void)cancelImageLoad:(nullable id)token {
    if (![token isKindOfClass:BNImageToken.class]) return;
    BNImageToken *item = (BNImageToken *)token;
    item.cancelled = YES;
    NSURLSessionDataTask *taskToCancel = nil;
    @synchronized (self.inFlight) {
        NSMutableArray<BNImageToken *> *waiters = self.inFlight[item.cacheKey];
        if (waiters) {
            [waiters removeObjectIdenticalTo:item];
            BOOL anyPrefetchLeft = NO;
            for (BNImageToken *waiter in waiters) {
                if (waiter.prefetch) {
                    anyPrefetchLeft = YES;
                    break;
                }
            }
            if (!anyPrefetchLeft) {
                [self.activePrefetchKeys removeObject:item.cacheKey];
            }
            if (waiters.count == 0) {
                [self.inFlight removeObjectForKey:item.cacheKey];
                taskToCancel = self.inFlightTasks[item.cacheKey];
                [self.inFlightTasks removeObjectForKey:item.cacheKey];
            }
        }
    }
    if (taskToCancel) {
        [taskToCancel cancel];
    }
}

- (NSInteger)widthBucketIndexForWidth:(CGFloat)targetWidth mode:(BNImageOptimizeMode)mode {
    if (mode == BNImageOptimizeModeEmoji) return 0;
    if (mode == BNImageOptimizeModeFull) return 6;
    CGFloat pixels = targetWidth * self.screenScale;
    if (pixels <= 160.0) return 1;
    if (pixels <= 360.0) return 2;
    if (pixels <= 520.0) return 3;
    if (pixels <= 760.0) return 4;
    return 5;
}

- (NSString *)pixelWidthForBucketIndex:(NSInteger)bucket {
    switch (bucket) {
        case 0: return @"80";
        case 1: return @"160";
        case 2: return @"360";
        case 3: return @"480";
        case 4: return @"720";
        case 5: return @"960";
        default: return @"2048";
    }
}

- (nullable NSString *)resolvedKeyForURL:(NSString *)url
                             targetWidth:(CGFloat)targetWidth
                                    mode:(BNImageOptimizeMode)mode
                              pixelWidth:(NSString * _Nullable * _Nullable)outPixelWidth {
    if (!url.length) return nil;
    NSInteger bucket = [self widthBucketIndexForWidth:targetWidth mode:mode];
    NSString *pw = [self pixelWidthForBucketIndex:bucket];
    if (outPixelWidth) *outPixelWidth = pw;
    NSCache<NSString *, NSString *> *keyCache = _urlKeyCaches[(NSInteger)mode][bucket];
    NSString *cachedKey = [keyCache objectForKey:url];
    if (cachedKey) return cachedKey.length ? cachedKey : nil;

    NSString *normalized = [self httpsNormalizedURL:url];
    if (!normalized.length) {
        [keyCache setObject:@"" forKey:url];
        return nil;
    }
    NSString *resolved = [self optimizedURL:normalized width:pw mode:mode];
    if (resolved.length) {
        [keyCache setObject:resolved forKey:url];
    }
    return resolved.length ? resolved : nil;
}

- (nullable UIImage *)hotImageForKey:(NSString *)key {
    if (!key.length) return nil;
    UIImage *image = nil;
    @synchronized (self.hotCache) {
        image = self.hotCache[key];
        if (image) {
            self.hotTickCounter += 1;
            self.hotTicks[key] = @(self.hotTickCounter);
        }
    }
    if (image) {
        NSUInteger cost = (NSUInteger)(image.size.width * image.size.height * image.scale * image.scale * 4);
        [self.cache setObject:image forKey:key cost:cost];
    }
    return image;
}

- (void)storeHotImage:(UIImage *)image forKey:(NSString *)key {
    if (!image || !key.length) return;
    @synchronized (self.hotCache) {
        self.hotTickCounter += 1;
        self.hotCache[key] = image;
        self.hotTicks[key] = @(self.hotTickCounter);
        while (self.hotCache.count > BNHotCacheMaxCount) {
            NSString *oldestKey = nil;
            uint64_t oldestTick = UINT64_MAX;
            for (NSString *candidate in self.hotTicks) {
                uint64_t t = self.hotTicks[candidate].unsignedLongLongValue;
                if (t < oldestTick) {
                    oldestTick = t;
                    oldestKey = candidate;
                }
            }
            if (!oldestKey) break;
            [self.hotTicks removeObjectForKey:oldestKey];
            [self.hotCache removeObjectForKey:oldestKey];
        }
    }
}

- (nullable UIImage *)cachedImageAtURL:(NSString *)url targetWidth:(CGFloat)targetWidth {
    if (!url.length) return nil;
    NSString *key = [self resolvedKeyForURL:url targetWidth:targetWidth mode:BNImageOptimizeModeCover16x9 pixelWidth:NULL];
    if (!key.length) return nil;
    UIImage *img = [self.cache objectForKey:key];
    return img ?: [self hotImageForKey:key];
}

- (nullable UIImage *)cachedAvatarAtURL:(NSString *)url targetWidth:(CGFloat)targetWidth {
    if (!url.length) return nil;
    NSString *key = [self resolvedKeyForURL:url targetWidth:targetWidth mode:BNImageOptimizeModeSquareAvatar pixelWidth:NULL];
    if (!key.length) return nil;
    UIImage *img = [self.cache objectForKey:key];
    return img ?: [self hotImageForKey:key];
}

- (nullable UIImage *)cachedAspectImageAtURL:(NSString *)url targetWidth:(CGFloat)targetWidth {
    if (!url.length) return nil;
    NSString *key = [self resolvedKeyForURL:url targetWidth:targetWidth mode:BNImageOptimizeModeAspectWidth pixelWidth:NULL];
    if (!key.length) return nil;
    return [self.cache objectForKey:key];
}

- (nullable id)loadImageAtURL:(NSString *)url
                  targetWidth:(CGFloat)targetWidth
                         mode:(BNImageOptimizeMode)mode
                   completion:(void (^)(UIImage *))completion {
    return [self enqueueImageAtURL:url targetWidth:targetWidth mode:mode isPrefetch:NO completion:completion];
}

- (nullable id)enqueueImageAtURL:(NSString *)url
                     targetWidth:(CGFloat)targetWidth
                            mode:(BNImageOptimizeMode)mode
                      isPrefetch:(BOOL)isPrefetch
                      completion:(nullable void (^)(UIImage * _Nullable))completion {
    if (!isPrefetch && !completion) return nil;
    if (!url.length) {
        if (!isPrefetch && completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        }
        return nil;
    }
    NSString *pixelWidth = nil;
    NSString *key = [self resolvedKeyForURL:url targetWidth:targetWidth mode:mode pixelWidth:&pixelWidth];
    if (!key.length) {
        if (!isPrefetch && completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        }
        return nil;
    }
    NSCache<NSString *, UIImage *> *targetCache = (mode == BNImageOptimizeModeEmoji) ? self.emojiCache : self.cache;
    UIImage *cached = [targetCache objectForKey:key];
    if (!cached && (mode == BNImageOptimizeModeCover16x9 || mode == BNImageOptimizeModeSquareAvatar)) {
        cached = [self hotImageForKey:key];
    }
    if (!cached && mode == BNImageOptimizeModeEmoji) {
        cached = [targetCache objectForKey:url];
    }
    if (cached) {
        if (!isPrefetch && completion) {
            if ([NSThread isMainThread]) {
                completion(cached);
            } else {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(cached); });
            }
        }
        return nil;
    }

    NSURL *URL = [NSURL URLWithString:key];
    if (!URL) {
        if (!isPrefetch && completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        }
        return nil;
    }

    BNImageToken *token = [BNImageToken new];
    token.cacheKey = key;
    token.waiterId = NSUUID.UUID.UUIDString;
    token.prefetch = isPrefetch;
    token.completion = completion;

    @synchronized (self.inFlight) {
        NSMutableArray<BNImageToken *> *waiters = self.inFlight[key];
        if (waiters) {
            if (isPrefetch) {
                return nil;
            }
            [waiters addObject:token];
            // Upgrade any active prefetch-only request when a visible view asks for the same URL.
            [self.activePrefetchKeys removeObject:key];
            NSURLSessionDataTask *existingTask = self.inFlightTasks[key];
            if (existingTask && existingTask.priority < NSURLSessionTaskPriorityDefault) {
                existingTask.priority = NSURLSessionTaskPriorityDefault;
            }
            return token;
        }
        if (isPrefetch && self.activePrefetchKeys.count >= BNMaxConcurrentPrefetchCount) {
            return nil;
        }
        self.inFlight[key] = [NSMutableArray arrayWithObject:token];
        if (isPrefetch) {
            [self.activePrefetchKeys addObject:key];
        }
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:URL];
    [request setValue:BNImageUserAgent forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://www.bilibili.com/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"image/jpeg,image/png,image/*;q=0.8" forHTTPHeaderField:@"Accept"];
    NSInteger maxPixels = pixelWidth.integerValue;
    NSString *aliasKey = (mode == BNImageOptimizeModeEmoji && ![url isEqualToString:key]) ? [url copy] : nil;

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        (void)response;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (error || !data.length) {
            [self finishKey:key aliasKey:aliasKey image:nil];
            return;
        }
        BOOL stillNeeded = NO;
        BOOL hasVisibleWaiter = NO;
        @synchronized (self.inFlight) {
            NSArray<BNImageToken *> *currentWaiters = self.inFlight[key];
            stillNeeded = currentWaiters.count > 0;
            for (BNImageToken *waiter in currentWaiters) {
                if (!waiter.prefetch) {
                    hasVisibleWaiter = YES;
                    break;
                }
            }
        }
        if (!stillNeeded) return;

        NSBlockOperation *decodeOp = [NSBlockOperation blockOperationWithBlock:^{
            // Skip decoding if all waiters already cancelled while waiting in queue.
            BOOL waiterActive = NO;
            @synchronized (self.inFlight) {
                waiterActive = self.inFlight[key].count > 0;
            }
            if (!waiterActive) return;
            UIImage *image = [self decodeData:data maxPixelWidth:maxPixels];
            if (image) {
                NSUInteger cost = (NSUInteger)(image.size.width * image.size.height * image.scale * image.scale * 4);
                [targetCache setObject:image forKey:key cost:cost];
                if (mode == BNImageOptimizeModeCover16x9 || mode == BNImageOptimizeModeSquareAvatar) {
                    [self storeHotImage:image forKey:key];
                }
                if (aliasKey.length) {
                    [targetCache setObject:image forKey:aliasKey cost:cost];
                }
            }
            [self finishKey:key aliasKey:aliasKey image:image];
        }];
        decodeOp.queuePriority = hasVisibleWaiter ? NSOperationQueuePriorityNormal : NSOperationQueuePriorityLow;
        [self.decodeQueue addOperation:decodeOp];
    }];
    task.priority = isPrefetch ? NSURLSessionTaskPriorityLow : NSURLSessionTaskPriorityDefault;
    @synchronized (self.inFlight) {
        if (self.inFlight[key]) {
            self.inFlightTasks[key] = task;
        } else {
            [self.activePrefetchKeys removeObject:key];
            task = nil;
        }
    }
    [task resume];
    return task ? token : nil;
}

- (void)finishKey:(NSString *)key aliasKey:(nullable NSString *)aliasKey image:(nullable UIImage *)image {
    (void)aliasKey;
    NSArray<BNImageToken *> *waiters;
    @synchronized (self.inFlight) {
        waiters = [self.inFlight[key] copy];
        [self.inFlight removeObjectForKey:key];
        [self.inFlightTasks removeObjectForKey:key];
        [self.activePrefetchKeys removeObject:key];
    }
    if (!waiters.count) return;
    NSMutableArray<BNImageDeliveryItem *> *newItems = nil;
    for (BNImageToken *token in waiters) {
        if (token.completion && !token.cancelled) {
            if (!newItems) newItems = [NSMutableArray arrayWithCapacity:waiters.count];
            BNImageDeliveryItem *item = [BNImageDeliveryItem new];
            item.token = token;
            item.image = image;
            [newItems addObject:item];
        }
    }
    if (!newItems.count) return;

    BOOL shouldSchedule = NO;
    @synchronized (self.pendingDeliveries) {
        [self.pendingDeliveries addObjectsFromArray:newItems];
        if (!self.drainScheduled) {
            self.drainScheduled = YES;
            shouldSchedule = YES;
        }
    }
    if (shouldSchedule) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self drainPendingDeliveryBatch];
        });
    }
}

- (void)batchLinkTick:(CADisplayLink *)link {
    (void)link;
    [self drainPendingDeliveryBatch];
}

- (void)drainPendingDeliveryBatch {
    NSMutableArray<BNImageDeliveryItem *> *batch = [NSMutableArray arrayWithCapacity:BNMaxCallbacksPerFrame];
    @synchronized (self.pendingDeliveries) {
        while (self.pendingDeliveries.count > 0 && batch.count < BNMaxCallbacksPerFrame) {
            BNImageDeliveryItem *next = self.pendingDeliveries.firstObject;
            [self.pendingDeliveries removeObjectAtIndex:0];
            if (next.token.cancelled || !next.token.completion) {
                continue;
            }
            [batch addObject:next];
        }
    }

    for (BNImageDeliveryItem *item in batch) {
        if (!item.token.cancelled && item.token.completion) {
            item.token.completion(item.image);
        }
    }

    BOOL hasRemaining = NO;
    @synchronized (self.pendingDeliveries) {
        // Discard trailing cancelled items so we don't spin an idle frame for dead tokens.
        while (self.pendingDeliveries.count > 0) {
            BNImageDeliveryItem *peek = self.pendingDeliveries.firstObject;
            if (peek.token.cancelled || !peek.token.completion) {
                [self.pendingDeliveries removeObjectAtIndex:0];
            } else {
                break;
            }
        }
        hasRemaining = (self.pendingDeliveries.count > 0);
        if (!hasRemaining) {
            self.drainScheduled = NO;
        }
    }

    if (hasRemaining) {
        if (!self.batchDisplayLink) {
            CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(batchLinkTick:)];
            link.preferredFramesPerSecond = 120;
            [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
            self.batchDisplayLink = link;
        }
    } else if (self.batchDisplayLink) {
        [self.batchDisplayLink invalidate];
        self.batchDisplayLink = nil;
    }
}

- (NSString *)httpsNormalizedURL:(NSString *)url {
    NSString *trimmed = [url stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) return @"";
    if ([trimmed hasPrefix:@"//"]) return [@"https:" stringByAppendingString:trimmed];
    if ([trimmed hasPrefix:@"http://"]) return [@"https://" stringByAppendingString:[trimmed substringFromIndex:7]];
    return trimmed;
}

- (NSString *)optimizedURL:(NSString *)url width:(NSString *)width mode:(BNImageOptimizeMode)mode {
    if (![url containsString:@"hdslb.com"] || ![url containsString:@"/bfs/"]) {
        return url;
    }
    NSRange atRange = [url rangeOfString:@"@"];
    NSString *lower = url.lowercaseString;
    BOOL isWebp = [lower hasSuffix:@".webp"] || [lower containsString:@".webp?"];
    NSString *base = atRange.location != NSNotFound ? [url substringToIndex:atRange.location] : url;

    if (mode == BNImageOptimizeModeEmoji) {
        // iOS 10 ImageIO cannot decode WebP; Bilibili CDN transcodes to PNG on @Nw_Nh.png.
        // Never double-append '@' if an '@' suffix was already present.
        if (isWebp || atRange.location != NSNotFound) {
            return [NSString stringWithFormat:@"%@@%@w_%@h.png", base, width, width];
        }
        return url;
    }

    if (mode == BNImageOptimizeModeFull) {
        if (isWebp) {
            NSString *baseLower = base.lowercaseString;
            NSString *ext = ([baseLower hasSuffix:@".png"] || [baseLower hasSuffix:@".gif"] || [baseLower hasSuffix:@".webp"]) ? @"png" : @"jpg";
            return [NSString stringWithFormat:@"%@@.%@", base, ext];
        }
        return url;
    }

    if (atRange.location != NSNotFound && !isWebp) {
        return url;
    }

    NSInteger widthValue = width.integerValue;
    NSString *baseLower = base.lowercaseString;
    BOOL keepAlpha = [baseLower hasSuffix:@".png"] || [baseLower hasSuffix:@".gif"] || [baseLower hasSuffix:@".webp"];
    NSString *ext = keepAlpha ? @"png" : @"jpg";

    if (mode == BNImageOptimizeModeSquareAvatar) {
        return [NSString stringWithFormat:@"%@@%ldw_%ldh_1c.%@", base, (long)widthValue, (long)widthValue, ext];
    }
    if (mode == BNImageOptimizeModeAspectWidth) {
        return [NSString stringWithFormat:@"%@@%ldw.%@", base, (long)widthValue, ext];
    }
    NSInteger heightValue = (NSInteger)llround(widthValue * 9.0 / 16.0);
    return [NSString stringWithFormat:@"%@@%ldw_%ldh_1c.jpg", base, (long)widthValue, (long)heightValue];
}

- (nullable UIImage *)nativeBGRAImageFromCGImage:(CGImageRef)imageRef {
    if (!imageRef) return nil;
    size_t width = CGImageGetWidth(imageRef);
    size_t height = CGImageGetHeight(imageRef);
    if (width == 0 || height == 0 || width > 8192 || height > 16384) {
        return nil;
    }
    CGImageAlphaInfo alphaInfo = CGImageGetAlphaInfo(imageRef);
    BOOL hasAlpha = (alphaInfo == kCGImageAlphaFirst ||
                     alphaInfo == kCGImageAlphaLast ||
                     alphaInfo == kCGImageAlphaPremultipliedFirst ||
                     alphaInfo == kCGImageAlphaPremultipliedLast ||
                     alphaInfo == kCGImageAlphaOnly);
    CGBitmapInfo bitmapInfo = kCGBitmapByteOrder32Little | (hasAlpha ? kCGImageAlphaPremultipliedFirst : kCGImageAlphaNoneSkipFirst);
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, width, height, 8, 0, colorSpace, bitmapInfo);
    CGColorSpaceRelease(colorSpace);
    if (!ctx) {
        return [UIImage imageWithCGImage:imageRef scale:self.screenScale orientation:UIImageOrientationUp];
    }
    CGContextDrawImage(ctx, CGRectMake(0.0, 0.0, (CGFloat)width, (CGFloat)height), imageRef);
    CGImageRef decodedRef = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!decodedRef) {
        return [UIImage imageWithCGImage:imageRef scale:self.screenScale orientation:UIImageOrientationUp];
    }
    UIImage *image = [UIImage imageWithCGImage:decodedRef scale:self.screenScale orientation:UIImageOrientationUp];
    CGImageRelease(decodedRef);
    return image;
}

- (nullable UIImage *)decodeData:(NSData *)data maxPixelWidth:(NSInteger)maxPixelWidth {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) {
        UIImage *raw = [UIImage imageWithData:data scale:self.screenScale];
        return raw.CGImage ? [self nativeBGRAImageFromCGImage:raw.CGImage] : raw;
    }
    NSDictionary *options = @{
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (__bridge NSString *)kCGImageSourceShouldCache: @NO,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(MAX(maxPixelWidth, 64)),
    };
    CGImageRef imageRef = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    if (!imageRef) {
        NSDictionary *fallbackOptions = @{
            (__bridge NSString *)kCGImageSourceShouldCache: @NO,
        };
        imageRef = CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)fallbackOptions);
    }
    CFRelease(source);
    if (!imageRef) return nil;
    UIImage *image = [self nativeBGRAImageFromCGImage:imageRef];
    CGImageRelease(imageRef);
    return image;
}

- (void)clearMemoryCache {
    [self.cache removeAllObjects];
    [self.emojiCache removeAllObjects];
    for (NSInteger m = 0; m < 5; m++) {
        for (NSInteger b = 0; b < 7; b++) {
            [_urlKeyCaches[m][b] removeAllObjects];
        }
    }
    @synchronized (self.hotCache) {
        [self.hotCache removeAllObjects];
        [self.hotTicks removeAllObjects];
    }
}

- (void)clearAllCaches {
    [self clearMemoryCache];
    [self.session.configuration.URLCache removeAllCachedResponses];
}

@end
