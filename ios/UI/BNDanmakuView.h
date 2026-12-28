#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Reusable danmaku surface. Rust owns the protobuf timeline, lane choice and
/// density; this view owns text drawing and a small pool of reusable labels.
/// It never creates one view per comment and never runs above 30 fps.
@interface BNDanmakuView : UIView

@property (nonatomic, copy, nullable) double (^timeProvider)(void);
@property (nonatomic, copy, nullable) BOOL (^playingProvider)(void);
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, assign) BOOL fullscreen;

/// Starts loading the real segment list for this cid. Calling again cancels
/// the previous generation.
- (void)resetWithCid:(long long)cid aid:(long long)aid duration:(NSTimeInterval)duration;
- (void)start;
- (void)pause;
- (void)seekToTime:(NSTimeInterval)seconds;
- (void)layoutDidChange;
- (void)stop;

/// Settings panel uses these. Values are normalized by Rust.
- (void)applySettings:(NSDictionary *)settings;
- (NSDictionary *)settingsSnapshot;
- (void)setDanmakuEnabled:(BOOL)enabled;

@end

NS_ASSUME_NONNULL_END
