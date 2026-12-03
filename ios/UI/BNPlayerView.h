#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// The detail controller owns the actual page layout. The player reports a
/// pinch as a continuous, cancellable transition; it never moves itself out of
/// its parent or creates another AVPlayer.
typedef NS_ENUM(NSInteger, BNFullscreenGesturePhase) {
    BNFullscreenGesturePhaseBegan = 0,
    BNFullscreenGesturePhaseChanged,
    BNFullscreenGesturePhaseEnded,
    BNFullscreenGesturePhaseCancelled,
};

/// Reusable AVPlayer surface + controls. It owns the AVPlayer/AVPlayerLayer and
/// talks to the Rust player state machine; the detail controller only positions
/// it, supplies playurl responses, handles login and owns the detail page.
@interface BNPlayerView : UIView

@property (nonatomic, copy, nullable) void (^fullscreenHandler)(BOOL wantsFullscreen);
@property (nonatomic, copy, nullable) void (^fullscreenCommentHandler)(void);
@property (nonatomic, copy, nullable) void (^backHandler)(void);
@property (nonatomic, copy, nullable) void (^controlsVisibilityChangedHandler)(BOOL visible, BOOL animated);
/// Called during a two-finger pinch. `progress` is 0...1 for the current
/// target; `complete` is only meaningful for Ended. The block drives frame and
/// alpha on the same layout pass, so the video tracks the fingers 1:1.
@property (nonatomic, copy, nullable) void (^interactiveFullscreenHandler)(BNFullscreenGesturePhase phase, BOOL targetFullscreen, CGFloat progress, BOOL complete);
@property (nonatomic, copy, nullable) void (^retryHandler)(void);
@property (nonatomic, copy, nullable) void (^loginHandler)(void);
/// Called when the user picks a quality. The detail controller fetches the new
/// playurl and calls the switch methods below.
@property (nonatomic, copy, nullable) void (^qualitySelectionHandler)(NSInteger targetQuality);
@property (nonatomic, assign) BOOL loggedIn;
@property (nonatomic, copy, nullable) void (^partSelectionHandler)(long long cid);
@property (nonatomic, copy, nullable) void (^partChangeHandler)(long long cid, NSTimeInterval duration);
@property (nonatomic, assign) long long currentAid;
@property (nonatomic, assign) long long currentCid;
@property (nonatomic, readonly) NSInteger currentQuality;
@property (nonatomic, copy) NSString *currentBvid;
/// History resume position. It is consumed by the first successful playback
/// start; quality switches do not replay it.
@property (nonatomic, assign) NSTimeInterval startPositionSeconds;
@property (nonatomic, assign) BOOL edgeToEdge;
@property (nonatomic, assign) CGFloat fullscreenControlsRightInset;
/// Per-video background playback override: 0 = follow global setting,
/// 1 = forced ON for current video, -1 = forced OFF for current video.
@property (nonatomic, assign) NSInteger backgroundPlaybackOverride;
@property (nonatomic, readonly) BOOL canHandlePinchFullscreen;
@property (nonatomic, readonly) BOOL hasPlaybackError;
@property (nonatomic, readonly) BOOL controlsVisible;

- (void)setPosterURL:(NSString *)url;
/// Supplies the real episode list to Rust and to the compact parts panel.
- (void)configureWithBvid:(NSString *)bvid
                      aid:(long long)aid
                      cid:(long long)cid
                    parts:(NSArray<NSDictionary *> *)parts;
- (void)beginLoading;
- (void)beginLoadingWithQuality:(NSInteger)quality;
- (void)loadPlayURLJSON:(NSString *)json;
- (void)failWithMessage:(NSString *)message errorCode:(NSInteger)errorCode;
- (void)setFullscreen:(BOOL)fullscreen;
- (void)prepareInteractiveAccessories;
- (void)prepareForPinchFullscreenTransition;
- (void)setChromeHiddenForFullscreenTransition:(BOOL)hidden animated:(BOOL)animated;
- (BOOL)isPlaying;
- (BOOL)isActivelyPlaying;
- (void)pausePlayback;
- (void)resumePlayback;
- (BOOL)effectiveBackgroundPlaybackEnabled;
- (void)seekByDeltaSeconds:(NSTimeInterval)delta;
- (void)togglePlayPauseFromKeyboard;
- (void)setMediaTitle:(NSString *)title artist:(nullable NSString *)artist;
- (void)activateRemoteControls;
- (void)deactivateRemoteControls;
- (void)teardown;

/// Quality switching. The old item keeps playing until the target playurl and
/// (for DASH) both indexes are parsed. Applying waits for the new item to be
/// ready, preserves time and paused/playing intent, and falls back on failure.
- (BOOL)beginQualitySwitch:(NSInteger)targetQuality;
- (void)loadQualitySwitchPlayURLJSON:(NSString *)json;
- (void)cancelQualitySwitch;
- (void)cancelPartSwitchWithMessage:(NSString *)message;

/// Episode switching shares the prepared media pipeline. The detail controller
/// only fetches the target playurl; the player never pushes a second page or
/// rebuilds AVPlayer.
- (BOOL)beginPartSwitchToCid:(long long)cid;
- (void)loadPartSwitchPlayURLJSON:(NSString *)json;

/// Playback speed is stored by Rust and applied to AVPlayer.rate. The UI never
/// shows a rate that the player is not using.
- (void)setPlaybackSpeed:(double)speed;
- (double)playbackSpeed;

@end

NS_ASSUME_NONNULL_END
