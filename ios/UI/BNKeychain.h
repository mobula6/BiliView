#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Thin Security.framework wrapper. Only BNAccountSession knows what the blob
/// means; no credential ever goes to NSUserDefaults or a log.
@interface BNKeychain : NSObject

+ (nullable NSData *)dataForService:(NSString *)service account:(NSString *)account error:(NSError **)error;
+ (BOOL)saveData:(NSData *)data service:(NSString *)service account:(NSString *)account error:(NSError **)error;
+ (BOOL)deleteService:(NSString *)service account:(NSString *)account error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
