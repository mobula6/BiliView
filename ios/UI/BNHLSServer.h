#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Converts one Rust DASH selection into a localhost HLS VOD. The server only
/// proxies byte ranges that Rust selected; it never downloads the whole file.
@interface BNHLSAsset : NSObject
@property (nonatomic, copy) NSString *videoURL;
@property (nonatomic, copy) NSArray<NSString *> *videoBackupURLs;
@property (nonatomic, assign) BOOL hasAudio;
@property (nonatomic, copy, nullable) NSString *audioURL;
@property (nonatomic, copy) NSArray<NSString *> *audioBackupURLs;
@property (nonatomic, assign) long long videoInitStart;
@property (nonatomic, assign) long long videoInitEnd;
@property (nonatomic, assign) long long audioInitStart;
@property (nonatomic, assign) long long audioInitEnd;
@property (nonatomic, copy) NSArray<NSDictionary *> *videoSegments;
@property (nonatomic, copy) NSArray<NSDictionary *> *audioSegments;
@property (nonatomic, copy) NSString *videoCodec;
@property (nonatomic, copy) NSString *audioCodec;
@property (nonatomic, assign) NSInteger width;
@property (nonatomic, assign) NSInteger height;
@property (nonatomic, copy) NSString *frameRate;
@property (nonatomic, assign) long long bandwidth;
@property (nonatomic, assign) unsigned long long sourceBytes;
+ (nullable instancetype)assetFromSelection:(NSDictionary *)selection;
@end

@interface BNHLSProxyServer : NSObject

/// Prepares manifest/playlist data for `asset`; safe to call off the main thread before `startWithAsset:`.
- (void)preparePlaylistsForAsset:(BNHLSAsset *)asset;
/// Starts listening on 127.0.0.1 with an ephemeral port.
- (BOOL)startWithAsset:(BNHLSAsset *)asset error:(NSError **)error;
- (BOOL)startWithAsset:(BNHLSAsset *)asset
               session:(nullable NSURLSession *)session
                 error:(NSError **)error;
- (void)seedVideoInitData:(nullable NSData *)videoInit audioInitData:(nullable NSData *)audioInit;
- (void)stop;
@property (nonatomic, copy, readonly, nullable) NSString *masterURLString;
@property (nonatomic, readonly) unsigned long long bytesSent;
@property (nonatomic, readonly) unsigned long long sourceBytes;
@property (nonatomic, readonly) NSUInteger requestCount;

@end

NS_ASSUME_NONNULL_END
