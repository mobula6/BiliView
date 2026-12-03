#import "BNTrace.h"
#import <stdarg.h>
#import <stdio.h>
#import "bili_core.h"
#import "BNAutomation.h"
#import "BNLogManager.h"

#ifndef BN_AUTOMATION
#define BN_AUTOMATION 0
#endif

#if BN_AUTOMATION
#import <mach/mach.h>
#import <string.h>
#endif

void BNTraceMemorySnapshot(NSString *tag) {
#if BN_AUTOMATION
    mach_task_basic_info_data_t info;
    memset(&info, 0, sizeof(info));
    mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &count) == KERN_SUCCESS) {
        BNTrace(@"telemetry mem tag=%@ rss_mb=%.2f", tag ?: @"sample", (double)info.resident_size / (1024.0 * 1024.0));
    } else {
        BNTrace(@"telemetry mem tag=%@ rss_mb=-1.00", tag ?: @"sample");
    }
#else
    (void)tag;
#endif
}

void BNStartupReset(void) {
    bili_startup_reset();
}

void BNStartupMark(NSString *name) {
    if (!name.length) return;
    if (bili_startup_mark(name.UTF8String) > 0) {
        BNTrace(@"startup %@", name);
    }
#if BN_AUTOMATION
    if (BNAutomationFlag(@"BN_TELEMETRY")) {
        BNTraceMemorySnapshot(name);
        static dispatch_once_t telemetryOnce;
        dispatch_once(&telemetryOnce, ^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                BNTraceMemorySnapshot(@"idle_2s");
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                BNTraceMemorySnapshot(@"steady_6s");
            });
        });
    }
#endif
}

NSString *BNStartupSnapshot(void) {
    const char *text = bili_startup_snapshot();
    if (!text) return @"{}";
    NSString *value = [NSString stringWithUTF8String:text];
    bili_string_free((char *)text);
    return value.length ? value : @"{}";
}

void BNTrace(NSString *format, ...) {
    if (!format.length) return;
    BOOL logEnabled = [BNLogManager sharedManager].isEnabled;
#if BN_AUTOMATION
    static dispatch_queue_t queue;
    static NSString *path;
    static BOOL automationTraceEnabled;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        automationTraceEnabled = BNAutomationEnabled() && (BNAutomationValue(@"BN_TRACE") != nil || BNAutomationValue(@"BN_HEARTBEAT") != nil || BNAutomationValue(@"BN_PLAYER_DIAG") != nil || BNAutomationValue(@"BN_TELEMETRY") != nil);
        queue = dispatch_queue_create("com.dsh.bilinative.trace", DISPATCH_QUEUE_SERIAL);
        path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"bili_trace.log"];
    });
#else
    BOOL automationTraceEnabled = NO;
#endif
    if (!logEnabled && !automationTraceEnabled) return;

    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    if (!message.length) return;

    if (logEnabled) {
        [[BNLogManager sharedManager] appendLine:message];
    }

#if BN_AUTOMATION
    if (automationTraceEnabled) {
        NSString *line = [NSString stringWithFormat:@"%.3f %@\n", [[NSDate date] timeIntervalSince1970], message];
        dispatch_async(queue, ^{
            FILE *file = fopen(path.UTF8String, "a");
            if (!file) return;
            fputs(line.UTF8String, file);
            fclose(file);
        });
    }
#endif
}
