#import "BNAutomation.h"
#import "BNTrace.h"
#import <UIKit/UIKit.h>

#ifndef BN_AUTOMATION
#define BN_AUTOMATION 0
#endif

BOOL BNAutomationEnabled(void) {
    static BOOL enabled;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        enabled = BN_AUTOMATION != 0;
    });
    return enabled;
}

NSString *BNAutomationValue(NSString *key) {
    if (!key.length || !BNAutomationEnabled()) return nil;
    NSString *value = [NSProcessInfo processInfo].environment[key];
    return value.length ? value : nil;
}

NSString *BNAutomationAction(NSString *key) {
    if (!key.length || !BNAutomationEnabled()) return nil;
    static NSMutableSet<NSString *> *consumed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ consumed = [NSMutableSet set]; });
    @synchronized (consumed) {
        if ([consumed containsObject:key]) return nil;
        NSString *value = [NSProcessInfo processInfo].environment[key];
        if (!value.length) return nil;
        [consumed addObject:key];
        BNTrace(@"automation_action %@", key);
        return value;
    }
}

BOOL BNAutomationFlag(NSString *key) {
    return [BNAutomationValue(key) isEqualToString:@"1"];
}


void BNScheduleWindowSnapshot(NSTimeInterval delay, NSString *path) {
    if (!BNAutomationEnabled() || !path.length) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0.2, delay) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIWindow *window = [UIApplication sharedApplication].keyWindow;
        if (!window) return;
        UIGraphicsBeginImageContextWithOptions(window.bounds.size, NO, window.screen.scale);
        [window drawViewHierarchyInRect:window.bounds afterScreenUpdates:YES];
        UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        NSData *data = image ? UIImagePNGRepresentation(image) : nil;
        BOOL written = data ? [data writeToFile:path atomically:YES] : NO;
        BNTrace(@"snapshot written=%d size=%@ path=%@", written ? 1 : 0,
                NSStringFromCGSize(image.size), path);
    });
}
