#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const BNNetworkReachabilityDidChangeNotification;

@interface BNNetworkMonitor : NSObject
@property (nonatomic, readonly, getter=isReachable) BOOL reachable;
+ (instancetype)sharedMonitor;
- (void)startMonitoring;
@end

NS_ASSUME_NONNULL_END
