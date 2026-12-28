#import "BNCore.h"

NSString *BNCoreVersion(void) {
    const char *version = bili_core_version();
    return version ? [NSString stringWithUTF8String:version] : @"";
}

NSString *BNCoreLastError(void) {
    const char *message = bili_last_error();
    if (!message) return @"核心处理失败";
    NSString *text = [NSString stringWithUTF8String:message];
    return text.length ? text : @"核心处理失败";
}

NSString *BNCoreTakeString(char *owned) {
    if (!owned) return nil;
    NSString *value = [NSString stringWithUTF8String:owned];
    bili_string_free(owned);
    return value;
}

id BNCoreTakeJSON(char *owned, NSError **error) {
    NSString *text = BNCoreTakeString(owned);
    if (!text) {
        if (error) {
            *error = [NSError errorWithDomain:@"BiliNativeRS.Core"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: BNCoreLastError()}];
        }
        return nil;
    }
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (!object && error && !*error) {
        *error = [NSError errorWithDomain:@"BiliNativeRS.Core"
                                     code:2
                                 userInfo:@{NSLocalizedDescriptionKey: @"数据格式异常"}];
    }
    return object;
}
