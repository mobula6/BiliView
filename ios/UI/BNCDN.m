#import "BNCDN.h"
#import "BNCore.h"
#import "bili_core.h"

NSArray<NSString *> *BNOrderCDNURLs(NSArray<NSString *> *urls) {
    if (!urls.count) return @[];
    NSData *data = [NSJSONSerialization dataWithJSONObject:urls options:0 error:nil];
    if (!data) return urls;
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!json.length) return urls;
    char *owned = bili_cdn_order(json.UTF8String);
    NSError *error = nil;
    id result = BNCoreTakeJSON(owned, &error);
    if (![result isKindOfClass:NSArray.class]) return urls;
    NSMutableArray *ordered = [NSMutableArray array];
    for (id value in result) {
        if ([value isKindOfClass:NSString.class] && [urls containsObject:value]) [ordered addObject:value];
    }
    for (NSString *url in urls) {
        if (![ordered containsObject:url]) [ordered addObject:url];
    }
    return ordered;
}

void BNNoteCDNResult(NSString *url, BOOL success, NSTimeInterval ttfb) {
    if (!url.length) return;
    bili_cdn_note(url.UTF8String, success ? 1 : 0, (int32_t)MAX(0, MIN(ttfb * 1000.0, 60000)));
}

NSString *BNCDNSnapshot(void) {
    return BNCoreTakeString(bili_cdn_snapshot()) ?: @"[]";
}
