#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Bounded memory cache + URL coalescing + concurrent background ImageIO decode.
/// Bilibili's image CDN accepts a resize/format suffix, so cards download
/// right-sized thumbnails and iOS 10-incompatible .webp URLs transcode cleanly.
@interface BNImageLoader : NSObject

+ (instancetype)sharedLoader;

- (nullable id)loadImageAtURL:(NSString *)url
                  targetWidth:(CGFloat)targetWidth
                   completion:(void (^)(UIImage * _Nullable image))completion;
- (nullable UIImage *)cachedImageAtURL:(NSString *)url
                           targetWidth:(CGFloat)targetWidth;
- (nullable UIImage *)cachedAvatarAtURL:(NSString *)url
                            targetWidth:(CGFloat)targetWidth;
- (nullable UIImage *)cachedAspectImageAtURL:(NSString *)url
                                 targetWidth:(CGFloat)targetWidth;
/// Square avatars must not be 16:9 cropped or stripped of alpha channels.
- (nullable id)loadAvatarAtURL:(NSString *)url
                   targetWidth:(CGFloat)targetWidth
                    completion:(void (^)(UIImage * _Nullable image))completion;
/// Dynamic images keep natural aspect ratio without forced 16:9 crop.
- (nullable id)loadAspectImageAtURL:(NSString *)url
                        targetWidth:(CGFloat)targetWidth
                         completion:(void (^)(UIImage * _Nullable image))completion;
/// Low-priority A10X background prefetchers; return nil when invalid, cached, in-flight,
/// or over the concurrent prefetch budget, otherwise a token cancellable via cancelImageLoad:.
- (nullable id)prefetchImageAtURL:(NSString *)url targetWidth:(CGFloat)targetWidth;
- (nullable id)prefetchAspectImageAtURL:(NSString *)url targetWidth:(CGFloat)targetWidth;
/// Emoji PNGs/GIFs keep their transparent pixels and convert .webp via CDN.
- (nullable id)loadEmojiAtURL:(NSString *)url
                   completion:(void (^)(UIImage * _Nullable image))completion;
- (nullable UIImage *)cachedEmojiAtURL:(NSString *)url;
/// Full-resolution image (up to 2048px, preserves natural aspect & converts .webp).
- (nullable id)loadFullImageAtURL:(NSString *)url
                       completion:(void (^)(UIImage * _Nullable image))completion;

/// Cancels a specific waiter and aborts its underlying network task if no other
/// waiters share the same URL.
- (void)cancelImageLoad:(nullable id)token;

/// Used by the settings page; does not delete the HTTP disk cache.
- (void)clearMemoryCache;
- (void)clearAllCaches;

@end

NS_ASSUME_NONNULL_END
