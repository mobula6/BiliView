#import "BNNetworkMonitor.h"
#import <SystemConfiguration/SystemConfiguration.h>
#import <netinet/in.h>
#import "BNTrace.h"

NSNotificationName const BNNetworkReachabilityDidChangeNotification = @"BNNetworkReachabilityDidChangeNotification";

static BOOL BNFlagsIndicateReachable(SCNetworkReachabilityFlags flags) {
    BOOL isReachable = (flags & kSCNetworkReachabilityFlagsReachable) != 0;
    BOOL needsConnection = (flags & kSCNetworkReachabilityFlagsConnectionRequired) != 0;
    BOOL canConnectAutomatically = ((flags & kSCNetworkReachabilityFlagsConnectionOnDemand) != 0
                                    || (flags & kSCNetworkReachabilityFlagsConnectionOnTraffic) != 0);
    BOOL canConnectWithoutUserInteraction = canConnectAutomatically
        && ((flags & kSCNetworkReachabilityFlagsInterventionRequired) == 0);
    return isReachable && (!needsConnection || canConnectWithoutUserInteraction);
}

@interface BNNetworkMonitor ()
@property (nonatomic, assign, readwrite, getter=isReachable) BOOL reachable;
@property (nonatomic, assign) SCNetworkReachabilityRef reachabilityRef;
@property (nonatomic, strong) dispatch_queue_t monitorQueue;
@property (nonatomic, assign) BOOL started;
- (void)handleFlags:(SCNetworkReachabilityFlags)flags notify:(BOOL)notify;
@end

static void BNReachabilityCallback(SCNetworkReachabilityRef target,
                                   SCNetworkReachabilityFlags flags,
                                   void *info) {
    (void)target;
    BNNetworkMonitor *monitor = (__bridge BNNetworkMonitor *)info;
    [monitor handleFlags:flags notify:YES];
}

@implementation BNNetworkMonitor

+ (instancetype)sharedMonitor {
    static BNNetworkMonitor *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[BNNetworkMonitor alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _reachable = YES;
    _monitorQueue = dispatch_queue_create("com.dsh.bilinative.reachability", DISPATCH_QUEUE_SERIAL);
    struct sockaddr_in zeroAddress;
    memset(&zeroAddress, 0, sizeof(zeroAddress));
    zeroAddress.sin_len = (uint8_t)sizeof(zeroAddress);
    zeroAddress.sin_family = AF_INET;
    _reachabilityRef = SCNetworkReachabilityCreateWithAddress(kCFAllocatorDefault, (const struct sockaddr *)&zeroAddress);
    if (_reachabilityRef) {
        SCNetworkReachabilityFlags flags = 0;
        if (SCNetworkReachabilityGetFlags(_reachabilityRef, &flags)) {
            _reachable = BNFlagsIndicateReachable(flags);
        }
    }
    return self;
}

- (void)dealloc {
    if (_reachabilityRef) {
        SCNetworkReachabilitySetCallback(_reachabilityRef, NULL, NULL);
        SCNetworkReachabilitySetDispatchQueue(_reachabilityRef, NULL);
        CFRelease(_reachabilityRef);
        _reachabilityRef = NULL;
    }
}

- (void)startMonitoring {
    @synchronized (self) {
        if (self.started || !self.reachabilityRef) return;
        self.started = YES;
        SCNetworkReachabilityFlags flags = 0;
        if (SCNetworkReachabilityGetFlags(self.reachabilityRef, &flags)) {
            self.reachable = BNFlagsIndicateReachable(flags);
        }
        SCNetworkReachabilityContext context = {0, (__bridge void *)self, NULL, NULL, NULL};
        if (SCNetworkReachabilitySetCallback(self.reachabilityRef, BNReachabilityCallback, &context)) {
            SCNetworkReachabilitySetDispatchQueue(self.reachabilityRef, self.monitorQueue);
        }
        BNTrace(@"network monitor started reachable=%d", self.reachable ? 1 : 0);
    }
}

- (void)handleFlags:(SCNetworkReachabilityFlags)flags notify:(BOOL)notify {
    BOOL next = BNFlagsIndicateReachable(flags);
    BOOL changed = NO;
    @synchronized (self) {
        if (self.reachable != next) {
            self.reachable = next;
            changed = YES;
        }
    }
    if (!changed || !notify) return;
    BNTrace(@"network reachability changed reachable=%d flags=0x%x", next ? 1 : 0, (unsigned int)flags);
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:BNNetworkReachabilityDidChangeNotification object:self];
    });
}

@end
