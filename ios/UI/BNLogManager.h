#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const BNDiagnosticsLogDidChangeNotification;

/// Local rotating diagnostic log recorder and sanitized system/crash report builder.
/// Every stored and exported line passes through Rust `bili_sanitize_diagnostic_line`.
@interface BNLogManager : NSObject

@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly) NSUInteger entryCount;
@property (nonatomic, readonly, copy) NSString *logDirectoryPath;

+ (instancetype)sharedManager;

- (void)startSession;
- (void)appendLine:(NSString *)line;
- (void)appendEvent:(NSString *)tag format:(NSString *)format, ... NS_FORMAT_FUNCTION(2, 3);
- (NSString *)formattedDiagnosticReport;
- (nullable NSURL *)writeExportFileReturningError:(NSError **)error;
- (void)clearLogs;

@end

NS_ASSUME_NONNULL_END
