#import "BNHedgedFetcher.h"
#import "BNTrace.h"

static NSString * const BNFetchUserAgent =
    @"Mozilla/5.0 (iPad; CPU OS 10_3_3 like Mac OS X) AppleWebKit/603.3.8 "
    @"(KHTML, like Gecko) Mobile/14G60";

@interface BNHedgedFetchOperation : NSObject <BNHedgedFetchTask>
@property (nonatomic, strong) NSArray<NSString *> *urls;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, assign) long long rangeStart;
@property (nonatomic, assign) long long end;
@property (nonatomic, assign) NSTimeInterval timeout;
@property (nonatomic, assign) NSTimeInterval hedgeDelay;
@property (nonatomic, copy) BNHedgedFetchCompletion completion;
@property (nonatomic, strong) NSMutableArray<NSURLSessionDataTask *> *tasks;
@property (nonatomic, strong) NSMutableArray<NSString *> *failed;
@property (nonatomic, assign) NSInteger nextIndex;
@property (nonatomic, assign) NSInteger active;
@property (nonatomic, assign) BOOL finished;
@property (nonatomic, assign) NSTimeInterval beganAt;
@property (nonatomic, strong) BNHedgedFetchOperation *selfRetain;
@end

@implementation BNHedgedFetchOperation

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _tasks = [NSMutableArray array];
    _failed = [NSMutableArray array];
    _nextIndex = 0;
    _beganAt = [[NSDate date] timeIntervalSince1970];
    return self;
}

- (void)start {
    @synchronized (self) {
        if (self.finished) return;
        // NSURLSession retains the tasks, not this operation. Keep the operation
        // alive until a winner, cancel, or all candidates fail.
        self.selfRetain = self;
        [self startNextLocked];
    }
}

- (void)cancel {
    NSArray<NSURLSessionDataTask *> *tasksToCancel = nil;
    @synchronized (self) {
        if (self.finished) return;
        self.finished = YES;
        tasksToCancel = self.tasks.copy;
        [self.tasks removeAllObjects];
        self.completion = nil;
        self.selfRetain = nil;
    }
    for (NSURLSessionDataTask *task in tasksToCancel) {
        [task cancel];
    }
}

- (void)startNextLocked {
    if (self.finished) return;
    while (self.nextIndex < (NSInteger)self.urls.count) {
        NSString *urlString = self.urls[self.nextIndex++];
        NSURL *url = [NSURL URLWithString:urlString];
        if (!url) {
            [self.failed addObject:urlString ?: @""];
            continue;
        }
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
        request.timeoutInterval = self.timeout;
        [request setValue:BNFetchUserAgent forHTTPHeaderField:@"User-Agent"];
        [request setValue:@"https://www.bilibili.com/" forHTTPHeaderField:@"Referer"];
        [request setValue:@"https://www.bilibili.com" forHTTPHeaderField:@"Origin"];
        [request setValue:@"*/*" forHTTPHeaderField:@"Accept"];
        [request setValue:[NSString stringWithFormat:@"bytes=%lld-%lld", self.rangeStart, self.end] forHTTPHeaderField:@"Range"];
        self.active += 1;
        __weak typeof(self) weakSelf = self;
        NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
                ? ((NSHTTPURLResponse *)response).statusCode : 0;
            NSData *wanted = nil;
            if (!error && (status == 200 || status == 206)) {
                if (status == 200 && self.rangeStart > 0) {
                    if ((long long)data.length > self.end) {
                        wanted = [data subdataWithRange:NSMakeRange((NSUInteger)self.rangeStart, (NSUInteger)(self.end - self.rangeStart + 1))];
                    }
                } else {
                    wanted = data;
                }
            }
            BOOL shouldFinishSuccess = NO;
            BOOL shouldFinishError = NO;
            NSTimeInterval ttfb = 0;
            @synchronized (self) {
                if (self.finished) return;
                self.active -= 1;
                if (wanted.length) {
                    ttfb = [[NSDate date] timeIntervalSince1970] - self.beganAt;
                    shouldFinishSuccess = YES;
                } else {
                    [self.failed addObject:urlString];
                    if (self.active <= 0) {
                        if (self.nextIndex < (NSInteger)self.urls.count) {
                            [self startNextLocked];
                        } else {
                            shouldFinishError = YES;
                        }
                    }
                }
            }
            if (shouldFinishSuccess) {
                [self finishWithData:wanted winner:urlString error:nil ttfb:ttfb];
            } else if (shouldFinishError) {
                [self finishWithData:nil winner:nil error:error ?: [self timeoutError] ttfb:0];
            }
        }];
        task.priority = NSURLSessionTaskPriorityHigh;
        [self.tasks addObject:task];
        [task resume];
        if (self.hedgeDelay > 0 && self.nextIndex < (NSInteger)self.urls.count) {
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(self.hedgeDelay * NSEC_PER_SEC)),
                           dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                @synchronized (self) {
                    if (self.finished || self.active >= 3) return;
                    // A slow first candidate gets one backup in parallel; the backup
                    // itself can hedge to the third candidate on the same cadence.
                    [self startNextLocked];
                }
            });
        }
        return;
    }
    if (self.active <= 0) {
        [self finishLockedWithData:nil winner:nil error:[self timeoutError] ttfb:0];
    }
}

- (void)finishWithData:(NSData *)data winner:(NSString *)winner error:(NSError *)error ttfb:(NSTimeInterval)ttfb {
    BNHedgedFetchCompletion completion = nil;
    NSArray<NSString *> *failedCopy = nil;
    NSArray<NSURLSessionDataTask *> *tasksToCancel = nil;
    @synchronized (self) {
        if (self.finished) return;
        self.finished = YES;
        tasksToCancel = self.tasks.copy;
        [self.tasks removeAllObjects];
        completion = self.completion;
        self.completion = nil;
        failedCopy = self.failed.copy;
        self.selfRetain = nil;
    }
    for (NSURLSessionDataTask *task in tasksToCancel) {
        [task cancel];
    }
    if (completion) completion(data, winner, ttfb, failedCopy, error);
}

- (void)finishLockedWithData:(NSData *)data winner:(NSString *)winner error:(NSError *)error ttfb:(NSTimeInterval)ttfb {
    if (self.finished) return;
    self.finished = YES;
    NSArray<NSURLSessionDataTask *> *tasksToCancel = self.tasks.copy;
    [self.tasks removeAllObjects];
    BNHedgedFetchCompletion completion = self.completion;
    self.completion = nil;
    NSArray<NSString *> *failedCopy = self.failed.copy;
    self.selfRetain = nil;
    for (NSURLSessionDataTask *task in tasksToCancel) {
        [task cancel];
    }
    if (completion) completion(data, winner, ttfb, failedCopy, error);
}

- (NSError *)timeoutError {
    return [NSError errorWithDomain:@"BiliNativeRS.Range"
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey: @"视频资源读取失败，请重试"}];
}
@end

@implementation BNHedgedFetcher

+ (id<BNHedgedFetchTask>)fetchURLs:(NSArray<NSString *> *)urls
                             start:(long long)start
                               end:(long long)end
                           timeout:(NSTimeInterval)timeout
                        hedgeDelay:(NSTimeInterval)hedgeDelay
                           session:(NSURLSession *)session
                        completion:(BNHedgedFetchCompletion)completion {
    if (!urls.count || start < 0 || end < start || !session) {
        if (completion) completion(nil, nil, 0, urls ?: @[], [NSError errorWithDomain:@"BiliNativeRS.Range" code:2
                                                                             userInfo:@{NSLocalizedDescriptionKey: @"视频资源无效"}]);
        return nil;
    }
    BNHedgedFetchOperation *operation = [BNHedgedFetchOperation new];
    operation.urls = urls;
    operation.session = session;
    operation.rangeStart = start;
    operation.end = end;
    operation.timeout = timeout;
    operation.hedgeDelay = hedgeDelay;
    operation.completion = completion;
    [operation start];
    return operation;
}

@end
