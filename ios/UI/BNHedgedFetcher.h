#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^BNHedgedFetchCompletion)(NSData * _Nullable data,
                                        NSString * _Nullable winner,
                                        NSTimeInterval ttfb,
                                        NSArray<NSString *> *failedURLs,
                                        NSError * _Nullable error);

@protocol BNHedgedFetchTask <NSObject>
- (void)cancel;
@end

/// Small Range transport with optional hedging. The first URL starts at once;
/// when `hedgeDelay` is positive, the next valid candidate starts after that
/// delay while the first is still pending. The first complete response wins and
/// the rest are cancelled. This is not a CDN proxy and never reads a whole file.
@interface BNHedgedFetcher : NSObject

+ (nullable id<BNHedgedFetchTask>)fetchURLs:(NSArray<NSString *> *)urls
                                      start:(long long)start
                                        end:(long long)end
                                    timeout:(NSTimeInterval)timeout
                                 hedgeDelay:(NSTimeInterval)hedgeDelay
                                    session:(NSURLSession *)session
                                 completion:(BNHedgedFetchCompletion)completion;

@end

NS_ASSUME_NONNULL_END
