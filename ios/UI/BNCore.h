#import <Foundation/Foundation.h>
#import "bili_core.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * _Nonnull BNCoreVersion(void);
FOUNDATION_EXPORT NSString * _Nonnull BNCoreLastError(void);

/// Takes ownership of a Rust string. Null is safe.
FOUNDATION_EXPORT NSString * _Nullable BNCoreTakeString(char * _Nullable owned);
/// Takes ownership of a Rust JSON string and returns a Foundation object.
FOUNDATION_EXPORT id _Nullable BNCoreTakeJSON(char * _Nullable owned, NSError **error);

NS_ASSUME_NONNULL_END
