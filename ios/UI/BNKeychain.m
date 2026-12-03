#import "BNKeychain.h"
#import <Security/Security.h>

@implementation BNKeychain

+ (NSMutableDictionary *)baseQueryForService:(NSString *)service account:(NSString *)account {
    NSMutableDictionary *query = [NSMutableDictionary dictionary];
    query[(__bridge id)kSecClass] = (__bridge id)kSecClassGenericPassword;
    query[(__bridge id)kSecAttrService] = service;
    query[(__bridge id)kSecAttrAccount] = account;
    return query;
}

+ (NSError *)errorWithStatus:(OSStatus)status action:(NSString *)action {
    NSString *message = [NSString stringWithFormat:@"无法%@登录信息（%d）", action, (int)status];
    return [NSError errorWithDomain:NSOSStatusErrorDomain
                               code:status
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

+ (NSData *)dataForService:(NSString *)service account:(NSString *)account error:(NSError **)error {
    NSMutableDictionary *query = [self baseQueryForService:service account:account];
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status == errSecItemNotFound) return nil;
    if (status != errSecSuccess) {
        if (error) *error = [self errorWithStatus:status action:@"读取"];
        return nil;
    }
    if (!result) return nil;
    NSData *data = [NSData dataWithData:(__bridge NSData *)result];
    CFRelease(result);
    return data;
}

+ (BOOL)saveData:(NSData *)data service:(NSString *)service account:(NSString *)account error:(NSError **)error {
    NSMutableDictionary *query = [self baseQueryForService:service account:account];
    SecItemDelete((__bridge CFDictionaryRef)query);
    query[(__bridge id)kSecValueData] = data;
    query[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    OSStatus status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
    if (status != errSecSuccess) {
        if (error) *error = [self errorWithStatus:status action:@"保存"];
        return NO;
    }
    return YES;
}

+ (BOOL)deleteService:(NSString *)service account:(NSString *)account error:(NSError **)error {
    NSMutableDictionary *query = [self baseQueryForService:service account:account];
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)query);
    if (status == errSecSuccess || status == errSecItemNotFound) return YES;
    if (error) *error = [self errorWithStatus:status action:@"清除"];
    return NO;
}

@end
