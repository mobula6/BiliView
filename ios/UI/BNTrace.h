#import <Foundation/Foundation.h>
FOUNDATION_EXPORT void BNTrace(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
FOUNDATION_EXPORT void BNTraceMemorySnapshot(NSString *tag);
FOUNDATION_EXPORT void BNStartupReset(void);
FOUNDATION_EXPORT void BNStartupMark(NSString *name);
FOUNDATION_EXPORT NSString *BNStartupSnapshot(void);
