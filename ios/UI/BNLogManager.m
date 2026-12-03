#import "BNLogManager.h"
#import <UIKit/UIKit.h>
#import <mach/mach.h>
#import <stdatomic.h>
#import <stdarg.h>
#import <stdio.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <time.h>
#import "BNCore.h"
#import "BNNetworkMonitor.h"
#import "BNTheme.h"
#import "BNThemeScheduler.h"
#import "bili_core.h"

NSNotificationName const BNDiagnosticsLogDidChangeNotification = @"BNDiagnosticsLogDidChangeNotification";

static NSString * const BNDiagnosticsLogEnabledKey = @"BNDiagnosticsLogEnabled";
static NSString * const BNDiagnosticsPrimaryFileName = @"bili_diagnostics.log";
static NSString * const BNDiagnosticsPrevFileName = @"bili_diagnostics.prev.log";
static NSString * const BNDiagnosticsCrashFileName = @"bili_diagnostics_crash.log";

static const NSUInteger BNDiagnosticsRingCapacity = 800;
static const NSUInteger BNDiagnosticsPrevTailLimit = 150;
static const unsigned long long BNDiagnosticsMaxFileBytes = 512ULL * 1024ULL;

static BNLogManager *gBNCrashLogManager = nil;
static NSUncaughtExceptionHandler *gBNPreviousExceptionHandler = NULL;
static char gBNCrashLogPath[1024] = {0};

static NSString *BNSanitizeDiagnosticLine(NSString * _Nullable line) {
    if (!line.length) return @"";
    const char *utf8 = line.UTF8String;
    if (!utf8) return @"";
    char *sanitized = bili_sanitize_diagnostic_line(utf8);
    if (!sanitized) return @"";
    NSString *result = [NSString stringWithUTF8String:sanitized];
    bili_string_free(sanitized);
    return result ?: @"";
}

static NSString *BNNormalizeSingleLine(NSString *line) {
    if (!line.length) return @"";
    NSString *clean = [line stringByReplacingOccurrencesOfString:@"\r\n" withString:@" "];
    clean = [clean stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    clean = [clean stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
    return clean;
}

static NSString *BNHardwareMachineModel(void) {
    size_t size = 0;
    if (sysctlbyname("hw.machine", NULL, &size, NULL, 0) != 0 || size == 0) {
        return @"unknown";
    }
    char *buffer = malloc(size);
    if (!buffer) return @"unknown";
    NSString *model = @"unknown";
    if (sysctlbyname("hw.machine", buffer, &size, NULL, 0) == 0 && buffer[0] != '\0') {
        NSString *decoded = [NSString stringWithUTF8String:buffer];
        if (decoded.length) model = decoded;
    }
    free(buffer);
    return model;
}

static double BNCurrentRSSMegabytes(void) {
    struct mach_task_basic_info info;
    mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
    kern_return_t kr = task_info(mach_task_self(),
                                 MACH_TASK_BASIC_INFO,
                                 (task_info_t)&info,
                                 &count);
    if (kr != KERN_SUCCESS) return -1.0;
    return (double)info.resident_size / (1024.0 * 1024.0);
}

static unsigned long long BNFileByteSize(NSString *path) {
    if (!path.length) return 0;
    struct stat st;
    if (stat(path.fileSystemRepresentation, &st) == 0 && st.st_size > 0) {
        return (unsigned long long)st.st_size;
    }
    return 0;
}

static NSArray<NSString *> *BNReadSanitizedLinesFromFile(NSString *path, NSUInteger tailLimit) {
    if (!path.length) return @[];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data.length) return @[];
    NSString *raw = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!raw) {
        raw = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    }
    if (!raw.length) return @[];
    NSArray<NSString *> *split = [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableArray<NSString *> *nonEmpty = [NSMutableArray arrayWithCapacity:split.count];
    for (NSString *entry in split) {
        if (entry.length > 0) {
            [nonEmpty addObject:entry];
        }
    }
    if (tailLimit > 0 && nonEmpty.count > tailLimit) {
        NSRange tailRange = NSMakeRange(nonEmpty.count - tailLimit, tailLimit);
        split = [nonEmpty subarrayWithRange:tailRange];
    } else {
        split = nonEmpty;
    }
    NSMutableArray<NSString *> *sanitizedLines = [NSMutableArray arrayWithCapacity:split.count];
    for (NSString *entry in split) {
        NSString *clean = BNSanitizeDiagnosticLine(entry);
        if (clean.length) {
            [sanitizedLines addObject:clean];
        }
    }
    return sanitizedLines;
}

static void BNDiagnosticUncaughtExceptionHandler(NSException *exception) {
    if (exception && gBNCrashLogManager && gBNCrashLogManager.isEnabled && gBNCrashLogPath[0] != '\0') {
        FILE *file = fopen(gBNCrashLogPath, "w");
        if (file) {
            time_t now = time(NULL);
            struct tm localTm;
            localtime_r(&now, &localTm);
            char ts[32] = {0};
            strftime(ts, sizeof(ts), "%Y-%m-%d %H:%M:%S", &localTm);
            NSString *header = [NSString stringWithFormat:@"crash_time=%s exception=%@ reason=%@",
                                ts,
                                exception.name ?: @"unknown",
                                BNNormalizeSingleLine(exception.reason ?: @"")];
            NSString *cleanHeader = BNSanitizeDiagnosticLine(header);
            if (cleanHeader.length) {
                fputs(cleanHeader.UTF8String, file);
                fputc('\n', file);
            }
            NSArray<NSString *> *symbols = exception.callStackSymbols;
            NSUInteger count = MIN((NSUInteger)12, symbols.count);
            for (NSUInteger i = 0; i < count; i++) {
                NSString *frame = [NSString stringWithFormat:@"  #%02lu %@", (unsigned long)i, symbols[i]];
                NSString *cleanFrame = BNSanitizeDiagnosticLine(frame);
                if (cleanFrame.length) {
                    fputs(cleanFrame.UTF8String, file);
                    fputc('\n', file);
                }
            }
            fflush(file);
            fclose(file);
        }
    }
    if (gBNPreviousExceptionHandler && gBNPreviousExceptionHandler != BNDiagnosticUncaughtExceptionHandler) {
        gBNPreviousExceptionHandler(exception);
    }
}

@interface BNLogManager () {
    atomic_bool _enabledAtomic;
    atomic_bool _pendingNotify;
}
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, copy, readwrite) NSString *logDirectoryPath;
@property (nonatomic, strong) NSMutableArray<NSString *> *ringBuffer;
@property (nonatomic, strong) NSDateFormatter *lineTimeFormatter;
@property (nonatomic, assign) unsigned long long currentFileBytes;
@property (nonatomic, assign) BOOL sessionSeeded;
@end

@implementation BNLogManager

+ (instancetype)sharedManager {
    static BNLogManager *manager;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[BNLogManager alloc] init];
    });
    return manager;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    id saved = [defaults objectForKey:BNDiagnosticsLogEnabledKey];
    BOOL initialEnabled = (saved != nil) ? [defaults boolForKey:BNDiagnosticsLogEnabledKey] : YES;
    atomic_init(&_enabledAtomic, initialEnabled);
    atomic_init(&_pendingNotify, false);

    dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
    _queue = dispatch_queue_create("com.dsh.bilinative.diagnostics", attr);
    _ringBuffer = [NSMutableArray arrayWithCapacity:BNDiagnosticsRingCapacity];

    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    NSString *base = caches.length ? caches : NSTemporaryDirectory();
    _logDirectoryPath = [base stringByAppendingPathComponent:@"BiliNativeRS"];

    _lineTimeFormatter = [NSDateFormatter new];
    _lineTimeFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    _lineTimeFormatter.dateFormat = @"HH:mm:ss.SSS";

    return self;
}

- (BOOL)isEnabled {
    return atomic_load(&_enabledAtomic);
}

- (void)setEnabled:(BOOL)enabled {
    BOOL previous = atomic_exchange(&_enabledAtomic, enabled);
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:BNDiagnosticsLogEnabledKey];
    if (previous != enabled) {
        [self postChangeNotificationCoalesced:NO];
    }
}

- (NSString *)primaryLogPath {
    return [self.logDirectoryPath stringByAppendingPathComponent:BNDiagnosticsPrimaryFileName];
}

- (NSString *)prevLogPath {
    return [self.logDirectoryPath stringByAppendingPathComponent:BNDiagnosticsPrevFileName];
}

- (NSString *)crashLogPath {
    return [self.logDirectoryPath stringByAppendingPathComponent:BNDiagnosticsCrashFileName];
}

- (void)ensureDirectoryExistsOnQueue {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:self.logDirectoryPath]) {
        [fm createDirectoryAtPath:self.logDirectoryPath
      withIntermediateDirectories:YES
                       attributes:nil
                            error:nil];
    }
}

- (void)rotatePrimaryLogIfOversizedOnQueue {
    NSString *primary = [self primaryLogPath];
    unsigned long long bytes = BNFileByteSize(primary);
    self.currentFileBytes = bytes;
    if (bytes <= BNDiagnosticsMaxFileBytes) {
        return;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *prev = [self prevLogPath];
    [fm removeItemAtPath:prev error:nil];
    [fm moveItemAtPath:primary toPath:prev error:nil];
    self.currentFileBytes = 0;
}

- (void)seedRingBufferFromDiskIfNeededOnQueue {
    if (self.sessionSeeded) return;
    self.sessionSeeded = YES;
    NSString *primary = [self primaryLogPath];
    NSArray<NSString *> *lines = BNReadSanitizedLinesFromFile(primary, BNDiagnosticsRingCapacity);
    if (lines.count) {
        [self.ringBuffer removeAllObjects];
        [self.ringBuffer addObjectsFromArray:lines];
    }
    self.currentFileBytes = BNFileByteSize(primary);
}

- (void)appendSanitizedInternalOnQueue:(NSString *)rawLine timestamp:(NSDate *)timestamp notify:(BOOL)notify {
    if (!rawLine.length) return;
    [self ensureDirectoryExistsOnQueue];
    [self seedRingBufferFromDiskIfNeededOnQueue];
    if (self.currentFileBytes >= BNDiagnosticsMaxFileBytes) {
        [self rotatePrimaryLogIfOversizedOnQueue];
    }

    NSString *timePrefix = [self.lineTimeFormatter stringFromDate:timestamp ?: [NSDate date]];
    NSString *combined = [NSString stringWithFormat:@"%@ %@", timePrefix ?: @"00:00:00.000", BNNormalizeSingleLine(rawLine)];
    NSString *sanitized = BNSanitizeDiagnosticLine(combined);
    if (!sanitized.length) return;

    [self.ringBuffer addObject:sanitized];
    if (self.ringBuffer.count > BNDiagnosticsRingCapacity) {
        [self.ringBuffer removeObjectsInRange:NSMakeRange(0, self.ringBuffer.count - BNDiagnosticsRingCapacity)];
    }

    NSString *primary = [self primaryLogPath];
    const char *utf8 = sanitized.UTF8String;
    if (utf8) {
        FILE *file = fopen(primary.fileSystemRepresentation, "a");
        if (file) {
            size_t len = strlen(utf8);
            if (len > 0) {
                fwrite(utf8, 1, len, file);
                fputc('\n', file);
                self.currentFileBytes += (unsigned long long)(len + 1);
            }
            fclose(file);
        }
    }
    if (notify) {
        [self postChangeNotificationCoalesced:YES];
    }
}

- (void)postChangeNotificationCoalesced:(BOOL)coalesce {
    if (!coalesce) {
        atomic_store(&_pendingNotify, false);
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:BNDiagnosticsLogDidChangeNotification object:self];
        });
        return;
    }
    bool expected = false;
    if (!atomic_compare_exchange_strong(&_pendingNotify, &expected, true)) {
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        atomic_store(&self->_pendingNotify, false);
        [[NSNotificationCenter defaultCenter] postNotificationName:BNDiagnosticsLogDidChangeNotification object:self];
    });
}

- (NSUInteger)entryCount {
    __block NSUInteger count = 0;
    dispatch_sync(self.queue, ^{
        [self seedRingBufferFromDiskIfNeededOnQueue];
        count = self.ringBuffer.count;
    });
    return count;
}

- (void)startSession {
    static dispatch_once_t handlerOnce;
    dispatch_once(&handlerOnce, ^{
        gBNCrashLogManager = self;
        NSString *crashPath = [self crashLogPath];
        const char *fsPath = crashPath.fileSystemRepresentation;
        if (fsPath) {
            snprintf(gBNCrashLogPath, sizeof(gBNCrashLogPath), "%s", fsPath);
        }
        NSUncaughtExceptionHandler *previous = NSGetUncaughtExceptionHandler();
        if (previous != BNDiagnosticUncaughtExceptionHandler) {
            gBNPreviousExceptionHandler = previous;
        }
        NSSetUncaughtExceptionHandler(BNDiagnosticUncaughtExceptionHandler);
    });

    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    NSString *appVersion = info[@"CFBundleShortVersionString"] ?: @"0.0.0";
    NSString *buildVersion = info[@"CFBundleVersion"] ?: @"1";
    NSString *coreVersion = BNCoreVersion();
    NSString *machine = BNHardwareMachineModel();
    NSString *iosVersion = [UIDevice currentDevice].systemVersion ?: @"10.3.3";
    NSDate *now = [NSDate date];

    dispatch_async(self.queue, ^{
        [self ensureDirectoryExistsOnQueue];
        [self rotatePrimaryLogIfOversizedOnQueue];
        [self seedRingBufferFromDiskIfNeededOnQueue];
        if (self.isEnabled) {
            NSString *bootLine = [NSString stringWithFormat:@"session_start app=%@(%@) core=%@ device=%@ ios=%@",
                                  appVersion,
                                  buildVersion,
                                  coreVersion.length ? coreVersion : @"unknown",
                                  machine,
                                  iosVersion];
            [self appendSanitizedInternalOnQueue:bootLine timestamp:now notify:YES];
        }
    });
}

- (void)appendLine:(NSString *)line {
    if (!self.isEnabled || !line.length) return;
    NSString *copied = [line copy];
    NSDate *now = [NSDate date];
    dispatch_async(self.queue, ^{
        if (!self.isEnabled) return;
        [self appendSanitizedInternalOnQueue:copied timestamp:now notify:YES];
    });
}

- (void)appendEvent:(NSString *)tag format:(NSString *)format, ... {
    if (!self.isEnabled || !format.length) return;
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    if (!message.length) return;
    NSString *full = tag.length ? [NSString stringWithFormat:@"[%@] %@", tag, message] : message;
    [self appendLine:full];
}

- (NSString *)formattedDiagnosticReport {
    __block NSString *appVersion = @"0.0.0";
    __block NSString *buildVersion = @"1";
    __block NSString *coreVersion = @"";
    __block NSString *iosVersion = @"";
    __block CGRect screenBounds = CGRectZero;
    __block CGFloat screenScale = 2.0;
    __block BOOL isDark = YES;
    __block NSString *scheduleTitle = @"";
    __block BOOL networkReachable = YES;

    void (^captureRuntimeState)(void) = ^{
        NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
        appVersion = info[@"CFBundleShortVersionString"] ?: @"0.0.0";
        buildVersion = info[@"CFBundleVersion"] ?: @"1";
        coreVersion = BNCoreVersion();
        iosVersion = [UIDevice currentDevice].systemVersion ?: @"";
        UIScreen *screen = [UIScreen mainScreen];
        screenBounds = screen.bounds;
        screenScale = screen.scale;
        isDark = [BNTheme sharedTheme].isDark;
        scheduleTitle = [[BNThemeScheduler sharedScheduler] currentSummaryTitle] ?: @"";
        networkReachable = [BNNetworkMonitor sharedMonitor].isReachable;
    };

    if ([NSThread isMainThread]) {
        captureRuntimeState();
    } else {
        dispatch_sync(dispatch_get_main_queue(), captureRuntimeState);
    }

    NSString *machine = BNHardwareMachineModel();
    double rssMB = BNCurrentRSSMegabytes();
    BOOL loggingEnabled = self.isEnabled;

    __block NSArray<NSString *> *crashLines = @[];
    __block NSArray<NSString *> *prevTailLines = @[];
    __block NSArray<NSString *> *sessionLines = @[];

    dispatch_sync(self.queue, ^{
        [self seedRingBufferFromDiskIfNeededOnQueue];
        crashLines = BNReadSanitizedLinesFromFile([self crashLogPath], 0);
        prevTailLines = BNReadSanitizedLinesFromFile([self prevLogPath], BNDiagnosticsPrevTailLimit);
        sessionLines = [self.ringBuffer copy];
    });

    NSDateFormatter *reportFormatter = [NSDateFormatter new];
    reportFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    reportFormatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    NSString *generatedAt = [reportFormatter stringFromDate:[NSDate date]];

    NSMutableArray<NSString *> *rawLines = [NSMutableArray array];
    [rawLines addObject:@"=== BiliView 诊断报告 ==="];
    [rawLines addObject:[NSString stringWithFormat:@"生成时间: %@", generatedAt ?: @""]];
    [rawLines addObject:[NSString stringWithFormat:@"应用版本: %@ (%@)", appVersion, buildVersion]];
    [rawLines addObject:[NSString stringWithFormat:@"Rust 核心: %@", coreVersion.length ? coreVersion : @"unknown"]];
    [rawLines addObject:[NSString stringWithFormat:@"设备型号: %@", machine]];
    [rawLines addObject:[NSString stringWithFormat:@"系统版本: iOS %@", iosVersion]];
    [rawLines addObject:[NSString stringWithFormat:@"屏幕参数: %.0fx%.0f @%.0fx",
                         CGRectGetWidth(screenBounds),
                         CGRectGetHeight(screenBounds),
                         screenScale]];
    NSString *themeState = isDark ? @"深色" : @"浅色";
    if (scheduleTitle.length) {
        [rawLines addObject:[NSString stringWithFormat:@"外观主题: %@ · 自动切换: %@", themeState, scheduleTitle]];
    } else {
        [rawLines addObject:[NSString stringWithFormat:@"外观主题: %@", themeState]];
    }
    [rawLines addObject:[NSString stringWithFormat:@"网络状态: %@", networkReachable ? @"可用" : @"不可用"]];
    if (rssMB >= 0.0) {
        [rawLines addObject:[NSString stringWithFormat:@"内存占用: %.1f MB (RSS)", rssMB]];
    } else {
        [rawLines addObject:@"内存占用: 未知"];
    }
    [rawLines addObject:[NSString stringWithFormat:@"日志记录: %@ (当前缓存 %lu 条)",
                         loggingEnabled ? @"开启" : @"已关闭",
                         (unsigned long)sessionLines.count]];

    if (crashLines.count > 0) {
        [rawLines addObject:@""];
        [rawLines addObject:@"--- 上次异常崩溃记录 (bili_diagnostics_crash.log) ---"];
        [rawLines addObjectsFromArray:crashLines];
    }

    if (prevTailLines.count > 0) {
        [rawLines addObject:@""];
        [rawLines addObject:[NSString stringWithFormat:@"--- 轮转日志尾部 (bili_diagnostics.prev.log, 最近 %lu 条) ---",
                             (unsigned long)prevTailLines.count]];
        [rawLines addObjectsFromArray:prevTailLines];
    }

    [rawLines addObject:@""];
    [rawLines addObject:[NSString stringWithFormat:@"--- 当前会话日志 (共 %lu 条) ---", (unsigned long)sessionLines.count]];
    if (sessionLines.count > 0) {
        [rawLines addObjectsFromArray:sessionLines];
    } else {
        [rawLines addObject:@"(暂无日志记录)"];
    }

    NSMutableArray<NSString *> *sanitizedReport = [NSMutableArray arrayWithCapacity:rawLines.count];
    for (NSString *entry in rawLines) {
        if (entry.length == 0) {
            [sanitizedReport addObject:@""];
        } else {
            [sanitizedReport addObject:BNSanitizeDiagnosticLine(entry)];
        }
    }
    return [sanitizedReport componentsJoinedByString:@"\n"];
}

- (nullable NSURL *)writeExportFileReturningError:(NSError **)error {
    NSString *report = [self formattedDiagnosticReport];
    NSDateFormatter *fmt = [NSDateFormatter new];
    fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    fmt.dateFormat = @"yyyyMMdd_HHmmss";
    NSString *stamp = [fmt stringFromDate:[NSDate date]] ?: @"export";
    NSString *filename = [NSString stringWithFormat:@"BiliView_diag_%@.txt", stamp];
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:filename];
    BOOL ok = [report writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:error];
    return ok ? [NSURL fileURLWithPath:path] : nil;
}

- (void)clearLogs {
    dispatch_sync(self.queue, ^{
        [self.ringBuffer removeAllObjects];
        self.currentFileBytes = 0;
        self.sessionSeeded = YES;
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm removeItemAtPath:[self primaryLogPath] error:nil];
        [fm removeItemAtPath:[self prevLogPath] error:nil];
        [fm removeItemAtPath:[self crashLogPath] error:nil];
    });
    [self postChangeNotificationCoalesced:NO];
}

@end
