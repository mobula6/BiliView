#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Thin bridge to Rust's process-local CDN health table. It only reorders URLs
/// Bilibili already returned and records host-level outcomes; no URL is
/// rewritten or synthesized here.
FOUNDATION_EXPORT NSArray<NSString *> *BNOrderCDNURLs(NSArray<NSString *> *urls);
FOUNDATION_EXPORT void BNNoteCDNResult(NSString *url, BOOL success, NSTimeInterval ttfb);
FOUNDATION_EXPORT NSString *BNCDNSnapshot(void);

NS_ASSUME_NONNULL_END
