#import "BNPlayerView.h"
#import <AVFoundation/AVFoundation.h>
#import <AVFoundation/AVAudioSession.h>
#import <CoreMedia/CoreMedia.h>
#import <MediaToolbox/MediaToolbox.h>
#import <Accelerate/Accelerate.h>
#import <ImageIO/ImageIO.h>
#import <stdatomic.h>
#import "BNTheme.h"
#import "BNComponents.h"
#import "BNImageLoader.h"
#import "BNCore.h"
#import "BNBiliClient.h"
#import "BNHLSServer.h"
#import "bili_core.h"
#import "BNAutomation.h"
#import "BNTrace.h"
#import "BNDanmakuView.h"
#import "BNSubtitleView.h"
#import <MediaPlayer/MediaPlayer.h>

static void *BNPlayerItemStatusContext = &BNPlayerItemStatusContext;
static void *BNPlayerLayerReadyContext = &BNPlayerLayerReadyContext;
static void *BNPlayerTimeControlContext = &BNPlayerTimeControlContext;
static void *BNPlayerBufferEmptyContext = &BNPlayerBufferEmptyContext;
static void *BNPlayerKeepUpContext = &BNPlayerKeepUpContext;
static void *BNPlayerLoadedRangesContext = &BNPlayerLoadedRangesContext;
static void *BNPlayerPendingItemStatusContext = &BNPlayerPendingItemStatusContext;
static NSString * const BNURLAssetHTTPHeaderFieldsKey = @"AVURLAssetHTTPHeaderFieldsKey";
static NSString * const BNPreferredQualityKey = @"BNPreferredQuality";
static NSString * const BNSubtitleEnabledKey = @"BNSubtitleEnabled";
static NSString * const BNSubtitlePreferredLanKey = @"BNSubtitlePreferredLan";
static NSString * const BNVolumeBalanceModeKey = @"BNVolumeBalanceMode";
static NSString * const BNVolumeBalanceModeDidChangeNotification = @"BNVolumeBalanceModeDidChangeNotification";
static NSString * const BNBackgroundPlaybackEnabledKey = @"BNBackgroundPlaybackEnabled";
static NSString * const BNBackgroundPlaybackDidChangeNotification = @"BNBackgroundPlaybackDidChangeNotification";

typedef NS_ENUM(NSInteger, BNVolumeBalanceMode) {
    BNVolumeBalanceModeOff = 0,
    BNVolumeBalanceModeStandard = 1,
    BNVolumeBalanceModeHighDynamic = 2,
};

static BNVolumeBalanceMode BNLoadVolumeBalanceMode(void) {
    NSString *raw = [[NSUserDefaults standardUserDefaults] stringForKey:BNVolumeBalanceModeKey];
    if ([raw isEqualToString:@"off"]) return BNVolumeBalanceModeOff;
    if ([raw isEqualToString:@"standard"]) return BNVolumeBalanceModeStandard;
    return BNVolumeBalanceModeHighDynamic;
}

static NSString *BNVolumeBalanceModeKeyString(BNVolumeBalanceMode mode) {
    switch (mode) {
        case BNVolumeBalanceModeOff: return @"off";
        case BNVolumeBalanceModeStandard: return @"standard";
        case BNVolumeBalanceModeHighDynamic: return @"high_dynamic";
    }
}

static NSString *BNVolumeBalanceModeTitle(BNVolumeBalanceMode mode) {
    switch (mode) {
        case BNVolumeBalanceModeOff: return @"关闭";
        case BNVolumeBalanceModeStandard: return @"标准";
        case BNVolumeBalanceModeHighDynamic: return @"高动态";
    }
}

#pragma mark - Audio Loudness & High-Dynamic Normalization

@interface BNAudioLoudnessProcessor : NSObject {
@public
    BOOL _loudnessValid;
    double _measuredI;
    double _targetGainDB;
    float _agcGain;
    float _currentGain;
    float _envRms;
    double _sampleRate;
    BOOL _canProcess;
    _Atomic int _modeAtomic;
    _Atomic float _preGainLinearAtomic;
    _Atomic int _tapPreparedAtomic;
    _Atomic int _tapProcessedAtomic;
    _Atomic uint64_t _bufferCountAtomic;
    _Atomic uint64_t _startOfStreamCountAtomic;
}
- (instancetype)initWithLoudness:(nullable NSDictionary *)loudness mode:(BNVolumeBalanceMode)mode;
- (void)setMode:(BNVolumeBalanceMode)mode;
- (BNVolumeBalanceMode)mode;
- (double)targetGainDBForMode:(BNVolumeBalanceMode)mode;
- (nullable AVAudioMix *)buildAudioMixForTrack:(AVAssetTrack *)track pitchAlgorithm:(NSString *)pitchAlgorithm;
- (BOOL)tapPrepared;
- (BOOL)tapProcessed;
- (uint64_t)bufferCount;
- (uint64_t)startOfStreamCount;
@end

static void BNTapInit(MTAudioProcessingTapRef tap, void *clientInfo, void **tapStorageOut) {
    *tapStorageOut = (void *)CFBridgingRetain((__bridge BNAudioLoudnessProcessor *)clientInfo);
}

static void BNTapFinalize(MTAudioProcessingTapRef tap) {
    void *storage = MTAudioProcessingTapGetStorage(tap);
    if (storage != NULL) {
        CFBridgingRelease(storage);
    }
}

static void BNTapPrepare(MTAudioProcessingTapRef tap, CMItemCount maxFrames, const AudioStreamBasicDescription *processingFormat) {
    (void)maxFrames;
    BNAudioLoudnessProcessor *proc = (__bridge BNAudioLoudnessProcessor *)MTAudioProcessingTapGetStorage(tap);
    if (!proc || !processingFormat) return;
    BOOL isPCM = processingFormat->mFormatID == kAudioFormatLinearPCM;
    BOOL isFloat32 = (processingFormat->mFormatFlags & kAudioFormatFlagIsFloat) != 0
        && processingFormat->mBitsPerChannel == 32;
    proc->_sampleRate = processingFormat->mSampleRate > 0 ? processingFormat->mSampleRate : 44100.0;
    proc->_canProcess = (isPCM && isFloat32);
    atomic_store_explicit(&proc->_tapPreparedAtomic, 1, memory_order_release);
}

static void BNTapUnprepare(MTAudioProcessingTapRef tap) {
    (void)tap;
}

static void BNTapProcess(MTAudioProcessingTapRef tap,
                         CMItemCount numberFrames,
                         MTAudioProcessingTapFlags flags,
                         AudioBufferList *bufferListInOut,
                         CMItemCount *numberFramesOut,
                         MTAudioProcessingTapFlags *flagsOut) {
    (void)flags;
    BNAudioLoudnessProcessor *proc = (__bridge BNAudioLoudnessProcessor *)MTAudioProcessingTapGetStorage(tap);
    CMItemCount frames = 0;
    MTAudioProcessingTapFlags sourceFlags = 0;
    OSStatus status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut, &sourceFlags, NULL, &frames);
    if (numberFramesOut) *numberFramesOut = frames;
    if (flagsOut) *flagsOut = sourceFlags;
    if (!proc) return;
    atomic_store_explicit(&proc->_tapProcessedAtomic, 1, memory_order_release);
    atomic_fetch_add_explicit(&proc->_bufferCountAtomic, 1, memory_order_relaxed);
    if (status != noErr || frames <= 0 || !proc->_canProcess) return;

    int mode = atomic_load_explicit(&proc->_modeAtomic, memory_order_acquire);
    float baseGain = atomic_load_explicit(&proc->_preGainLinearAtomic, memory_order_acquire);
    if (mode == BNVolumeBalanceModeOff) {
        proc->_envRms = 0.0f;
        proc->_agcGain = 1.0f;
        proc->_currentGain = 1.0f;
        return;
    }

    if (sourceFlags & kMTAudioProcessingTapFlag_StartOfStream) {
        atomic_fetch_add_explicit(&proc->_startOfStreamCountAtomic, 1, memory_order_relaxed);
        proc->_envRms = 0.0f;
        proc->_agcGain = 1.0f;
        if (proc->_currentGain <= 0.1f) {
            proc->_currentGain = baseGain;
        }
    }

    double sumSq = 0.0;
    uint64_t totalSamples = 0;
    float maxPeak = 0.0f;
    UInt32 numBufs = bufferListInOut->mNumberBuffers;
    for (UInt32 b = 0; b < numBufs; b++) {
        AudioBuffer ab = bufferListInOut->mBuffers[b];
        if (!ab.mData || ab.mDataByteSize == 0) continue;
        UInt32 channels = ab.mNumberChannels > 0 ? ab.mNumberChannels : 1;
        UInt64 maxBufSamples = (UInt64)(ab.mDataByteSize / sizeof(float));
        UInt64 reqSamples = (UInt64)frames * (UInt64)channels;
        vDSP_Length samples = (vDSP_Length)(reqSamples < maxBufSamples ? reqSamples : maxBufSamples);
        if (samples == 0) continue;
        const float *ptr = (const float *)ab.mData;
        float bufSq = 0.0f;
        float bufPeak = 0.0f;
        vDSP_svesq(ptr, 1, &bufSq, samples);
        vDSP_maxmgv(ptr, 1, &bufPeak, samples);
        sumSq += (double)bufSq;
        totalSamples += samples;
        if (bufPeak > maxPeak) maxPeak = bufPeak;
    }
    if (totalSamples == 0) return;

    BOOL isStandard = (mode == BNVolumeBalanceModeStandard);
    float rawRms = sqrtf((float)(sumSq / (double)totalSamples));
    float preRms = rawRms * baseGain;
    float dt = (float)frames / (float)(proc->_sampleRate > 0 ? proc->_sampleRate : 44100.0);
    if (dt < 0.001f) dt = 0.02f;

    float envAttackTau = isStandard ? 0.18f : 0.35f;
    float envReleaseTau = isStandard ? 1.15f : 2.60f;
    float targetRms = isStandard ? 0.188f : 0.141f; // -14.5 dBFS Standard vs -17.0 dBFS High Dynamic
    float minAgc = isStandard ? (proc->_loudnessValid ? 0.631f : 0.355f) : (proc->_loudnessValid ? 0.750f : 0.447f);
    float maxAgc = isStandard ? (proc->_loudnessValid ? 1.585f : 2.818f) : (proc->_loudnessValid ? 1.334f : 2.113f);
    float agcDownTau = isStandard ? 0.90f : 1.60f;
    float agcUpTau = isStandard ? 2.10f : 3.80f;

    if (rawRms > 0.0035f) {
        float envCoeff = preRms > proc->_envRms ? (1.0f - expf(-dt / envAttackTau)) : (1.0f - expf(-dt / envReleaseTau));
        proc->_envRms = proc->_envRms > 0.0f ? (proc->_envRms + envCoeff * (preRms - proc->_envRms)) : preRms;
        float desiredAgc = targetRms / (proc->_envRms > 0.025f ? proc->_envRms : 0.025f);
        if (desiredAgc < minAgc) desiredAgc = minAgc;
        if (desiredAgc > maxAgc) desiredAgc = maxAgc;
        float agcTau = desiredAgc < proc->_agcGain ? agcDownTau : agcUpTau;
        float agcCoeff = 1.0f - expf(-dt / agcTau);
        proc->_agcGain += agcCoeff * (desiredAgc - proc->_agcGain);
    }

    float levelAfterAgc = proc->_envRms * proc->_agcGain;
    float compLinear = 1.0f;
    float compThreshLin = isStandard ? 0.224f : 0.316f; // -13 dBFS vs -10 dBFS
    float compThreshDB = isStandard ? -13.0f : -10.0f;
    float compSlope = isStandard ? 0.55f : 0.36f;
    float compMaxRed = isStandard ? 7.5f : 4.5f;
    if (levelAfterAgc > compThreshLin) {
        float db = 20.0f * log10f(levelAfterAgc);
        float excess = db - compThreshDB;
        if (excess > 0.0f) {
            float reductionDB = excess * compSlope;
            if (reductionDB > compMaxRed) reductionDB = compMaxRed;
            compLinear = powf(10.0f, -reductionDB / 20.0f);
        }
    }

    float targetGain = baseGain * proc->_agcGain * compLinear;
    if (targetGain > 2.82f) targetGain = 2.82f;
    if (targetGain < 0.22f) targetGain = 0.22f;

    float ceiling = isStandard ? 0.891f : 0.912f;
    if (maxPeak > 1e-5f && maxPeak * targetGain > ceiling) {
        float capped = ceiling / maxPeak;
        if (capped < targetGain) targetGain = capped;
    }

    float startGain = proc->_currentGain;
    float endGain = startGain + (1.0f - expf(-dt / 0.045f)) * (targetGain - startGain);
    if (maxPeak > 1e-5f && maxPeak * endGain > 0.94f) {
        float safeEnd = 0.94f / maxPeak;
        if (safeEnd < endGain) endGain = safeEnd;
    }
    proc->_currentGain = endGain;

    BOOL flatUnity = fabsf(endGain - 1.0f) < 1e-3f && fabsf(endGain - startGain) < 1e-4f;
    if (flatUnity) return;

    BOOL constantGain = fabsf(endGain - startGain) < 1e-4f;
    for (UInt32 b = 0; b < numBufs; b++) {
        AudioBuffer ab = bufferListInOut->mBuffers[b];
        if (!ab.mData || ab.mDataByteSize == 0) continue;
        UInt32 channels = ab.mNumberChannels > 0 ? ab.mNumberChannels : 1;
        UInt64 maxBufSamples = (UInt64)(ab.mDataByteSize / sizeof(float));
        UInt64 reqSamples = (UInt64)frames * (UInt64)channels;
        vDSP_Length samples = (vDSP_Length)(reqSamples < maxBufSamples ? reqSamples : maxBufSamples);
        if (samples == 0) continue;
        float *ptr = (float *)ab.mData;
        if (constantGain) {
            vDSP_vsmul(ptr, 1, &endGain, ptr, 1, samples);
        } else {
            float g = startGain;
            float step = (endGain - startGain) / (float)samples;
            vDSP_vrampmul(ptr, 1, &g, &step, ptr, 1, samples);
        }
    }
}

@implementation BNAudioLoudnessProcessor

- (instancetype)initWithLoudness:(nullable NSDictionary *)loudness mode:(BNVolumeBalanceMode)mode {
    self = [super init];
    if (self) {
        _sampleRate = 44100.0;
        _agcGain = 1.0f;
        _canProcess = NO;
        atomic_init(&_tapPreparedAtomic, 0);
        atomic_init(&_tapProcessedAtomic, 0);
        atomic_init(&_bufferCountAtomic, 0);
        atomic_init(&_startOfStreamCountAtomic, 0);
        atomic_init(&_modeAtomic, (int)mode);
        if ([loudness isKindOfClass:NSDictionary.class] && [loudness[@"valid"] boolValue]) {
            _loudnessValid = YES;
            _measuredI = [loudness[@"measured_i"] doubleValue];
        } else {
            _loudnessValid = NO;
            _measuredI = 0.0;
        }
        double gdb = [self targetGainDBForMode:mode];
        _targetGainDB = gdb;
        float lin = powf(10.0f, (float)gdb / 20.0f);
        atomic_init(&_preGainLinearAtomic, lin);
        _currentGain = lin;
    }
    return self;
}

- (double)targetGainDBForMode:(BNVolumeBalanceMode)mode {
    if (mode == BNVolumeBalanceModeOff || !_loudnessValid) return 0.0;
    double targetLUFS = (mode == BNVolumeBalanceModeStandard) ? -14.5 : -16.0;
    double maxBoost = (mode == BNVolumeBalanceModeStandard) ? 9.5 : 8.0;
    double gdb = targetLUFS - _measuredI;
    if (!isfinite(gdb)) return 0.0;
    return MAX(-12.0, MIN(maxBoost, gdb));
}

- (void)setMode:(BNVolumeBalanceMode)mode {
    double gdb = [self targetGainDBForMode:mode];
    _targetGainDB = gdb;
    float lin = powf(10.0f, (float)gdb / 20.0f);
    atomic_store_explicit(&_preGainLinearAtomic, lin, memory_order_release);
    atomic_store_explicit(&_modeAtomic, (int)mode, memory_order_release);
}

- (BNVolumeBalanceMode)mode {
    return (BNVolumeBalanceMode)atomic_load_explicit(&_modeAtomic, memory_order_acquire);
}

- (nullable AVAudioMix *)buildAudioMixForTrack:(AVAssetTrack *)track pitchAlgorithm:(NSString *)pitchAlgorithm {
    if (!track) return nil;
    MTAudioProcessingTapCallbacks callbacks;
    callbacks.version = kMTAudioProcessingTapCallbacksVersion_0;
    callbacks.clientInfo = (__bridge void *)self;
    callbacks.init = BNTapInit;
    callbacks.finalize = BNTapFinalize;
    callbacks.prepare = BNTapPrepare;
    callbacks.unprepare = BNTapUnprepare;
    callbacks.process = BNTapProcess;

    MTAudioProcessingTapRef tap = NULL;
    OSStatus err = MTAudioProcessingTapCreate(kCFAllocatorDefault,
                                              &callbacks,
                                              kMTAudioProcessingTapCreationFlag_PreEffects,
                                              &tap);
    if (err != noErr || tap == NULL) {
        return nil;
    }
    AVMutableAudioMixInputParameters *params = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
    params.audioTimePitchAlgorithm = pitchAlgorithm.length ? pitchAlgorithm : AVAudioTimePitchAlgorithmLowQualityZeroLatency;
    params.audioTapProcessor = tap;
    CFRelease(tap);

    AVMutableAudioMix *audioMix = [AVMutableAudioMix audioMix];
    audioMix.inputParameters = @[params];
    return audioMix;
}

- (BOOL)tapPrepared {
    return atomic_load_explicit(&_tapPreparedAtomic, memory_order_acquire) != 0;
}

- (BOOL)tapProcessed {
    return atomic_load_explicit(&_tapProcessedAtomic, memory_order_acquire) != 0;
}

- (uint64_t)bufferCount {
    return atomic_load_explicit(&_bufferCountAtomic, memory_order_relaxed);
}

- (uint64_t)startOfStreamCount {
    return atomic_load_explicit(&_startOfStreamCountAtomic, memory_order_relaxed);
}

@end

#pragma mark - Animated Layer-Backed Views

@interface BNPlayerSurfaceView : UIView
- (AVPlayerLayer *)playerLayer;
@end

@implementation BNPlayerSurfaceView
+ (Class)layerClass {
    return [AVPlayerLayer class];
}
- (AVPlayerLayer *)playerLayer {
    return (AVPlayerLayer *)self.layer;
}
@end

@interface BNGradientView : UIView
- (CAGradientLayer *)gradientLayer;
@end

@implementation BNGradientView
+ (Class)layerClass {
    return [CAGradientLayer class];
}
- (CAGradientLayer *)gradientLayer {
    return (CAGradientLayer *)self.layer;
}
@end

#pragma mark - Scrubber

@interface BNScrubber : UISlider
@property (nonatomic, assign) double bufferedFraction;
@property (nonatomic, strong) CALayer *unloadedTrackLayer;
@property (nonatomic, strong) CALayer *bufferedTrackLayer;
@end

@implementation BNScrubber

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _unloadedTrackLayer = [CALayer layer];
    _unloadedTrackLayer.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    [self.layer insertSublayer:_unloadedTrackLayer atIndex:0];

    _bufferedTrackLayer = [CALayer layer];
    _bufferedTrackLayer.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.52].CGColor;
    [self.layer insertSublayer:_bufferedTrackLayer above:_unloadedTrackLayer];
    return self;
}

- (CGRect)trackRectForBounds:(CGRect)bounds {
    return CGRectMake(0, (CGRectGetHeight(bounds) - 3) / 2.0, CGRectGetWidth(bounds), 3);
}

- (void)setBufferedFraction:(double)bufferedFraction {
    double clamped = MAX(0.0, MIN(1.0, bufferedFraction));
    if (fabs(_bufferedFraction - clamped) < 0.001) return;
    _bufferedFraction = clamped;
    [self updateBufferedLayerFrames];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self updateBufferedLayerFrames];
}

- (void)updateBufferedLayerFrames {
    CGRect track = [self trackRectForBounds:self.bounds];
    if (CGRectGetWidth(track) <= 0.0 || CGRectGetHeight(track) <= 0.0) return;
    CGFloat radius = CGRectGetHeight(track) * 0.5;
    CGFloat bufW = CGRectGetWidth(track) * (CGFloat)self.bufferedFraction;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (self.unloadedTrackLayer.superlayer == self.layer) {
        [self.layer insertSublayer:self.unloadedTrackLayer atIndex:0];
    }
    if (self.bufferedTrackLayer.superlayer == self.layer) {
        [self.layer insertSublayer:self.bufferedTrackLayer above:self.unloadedTrackLayer];
    }
    self.unloadedTrackLayer.frame = track;
    self.unloadedTrackLayer.cornerRadius = radius;
    self.bufferedTrackLayer.frame = CGRectMake(CGRectGetMinX(track),
                                               CGRectGetMinY(track),
                                               MAX(0.0, MIN(CGRectGetWidth(track), bufW)),
                                               CGRectGetHeight(track));
    self.bufferedTrackLayer.cornerRadius = radius;
    [CATransaction commit];
}

@end

@interface BNPanelRowButton : UIButton
@end
@implementation BNPanelRowButton
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -4, -4), point);
}
@end

@interface BNGlassMenuRowButton : UIButton
@property (nonatomic, assign) BOOL glassSelected;
@end
@implementation BNGlassMenuRowButton
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    BNTheme *theme = [BNTheme sharedTheme];
    if (self.glassSelected) {
        self.backgroundColor = [theme color:BNColorRolePlayerMenuSelectedBg];
    } else if (highlighted) {
        self.backgroundColor = [[theme color:BNColorRolePlayerMenuText] colorWithAlphaComponent:0.12];
    } else {
        self.backgroundColor = UIColor.clearColor;
    }
}
@end

@interface BNPartRowCell : UITableViewCell
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UILabel *rowTitleLabel;
@property (nonatomic, strong) UIImageView *checkImageView;
- (void)configureWithTitle:(NSString *)title selected:(BOOL)selected;
@end

@implementation BNPartRowCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;

    _cardView = [UIView new];
    _cardView.translatesAutoresizingMaskIntoConstraints = NO;
    _cardView.layer.masksToBounds = YES;
    [self.contentView addSubview:_cardView];

    _rowTitleLabel = [UILabel new];
    _rowTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _rowTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _rowTitleLabel.numberOfLines = 1;
    [_cardView addSubview:_rowTitleLabel];

    _checkImageView = [UIImageView new];
    _checkImageView.translatesAutoresizingMaskIntoConstraints = NO;
    _checkImageView.contentMode = UIViewContentModeScaleAspectFit;
    [_cardView addSubview:_checkImageView];

    [NSLayoutConstraint activateConstraints:@[
        [_cardView.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:1],
        [_cardView.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-1],
        [_cardView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor],
        [_cardView.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor],

        [_rowTitleLabel.leadingAnchor constraintEqualToAnchor:_cardView.leadingAnchor constant:12],
        [_rowTitleLabel.trailingAnchor constraintEqualToAnchor:_checkImageView.leadingAnchor constant:-8],
        [_rowTitleLabel.centerYAnchor constraintEqualToAnchor:_cardView.centerYAnchor],

        [_checkImageView.trailingAnchor constraintEqualToAnchor:_cardView.trailingAnchor constant:-12],
        [_checkImageView.centerYAnchor constraintEqualToAnchor:_cardView.centerYAnchor],
        [_checkImageView.widthAnchor constraintEqualToConstant:16],
        [_checkImageView.heightAnchor constraintEqualToConstant:16],
    ]];
    return self;
}

- (void)configureWithTitle:(NSString *)title selected:(BOOL)selected {
    BNTheme *theme = [BNTheme sharedTheme];
    self.cardView.layer.cornerRadius = [theme radius:BNRadiusControl];
    self.cardView.backgroundColor = selected ? [theme color:BNColorRoleAccentSoft] : UIColor.clearColor;
    self.rowTitleLabel.font = [theme font:BNTextRoleMeta];
    self.rowTitleLabel.textColor = [theme color:(selected ? BNColorRoleAccentText : BNColorRoleTextPrimary)];
    self.rowTitleLabel.text = title;
    self.checkImageView.image = [theme iconNamed:@"check" size:16 filled:NO];
    self.checkImageView.tintColor = [theme color:BNColorRoleAccentText];
    self.checkImageView.hidden = !selected;
}

@end

#pragma mark - Player

typedef NS_ENUM(NSInteger, BNPlayerGestureState) {
    BNPlayerGestureStateIdle = 0,
    BNPlayerGestureStatePanning,
    BNPlayerGestureStateHolding,
    BNPlayerGestureStatePinching,
};

@interface BNPlayerView () <UIGestureRecognizerDelegate, UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) AVPlayer *player;
@property (nonatomic, strong) BNPlayerSurfaceView *surfaceView;
@property (nonatomic, strong) AVPlayerLayer *playerLayer;
@property (nonatomic, strong, nullable) AVPlayerItem *item;
@property (nonatomic, assign) BiliPlayerHandle *playerHandle;

@property (nonatomic, strong) UIImageView *posterImageView;
@property (nonatomic, strong) BNGradientView *topGradientView;
@property (nonatomic, strong) CAGradientLayer *topGradient;
@property (nonatomic, strong) BNGradientView *bottomGradientView;
@property (nonatomic, strong) CAGradientLayer *bottomGradient;
@property (nonatomic, strong) UIView *controlsView;
@property (nonatomic, strong) UIButton *topBackButton;
@property (nonatomic, strong) UILabel *topTitleLabel;
@property (nonatomic, strong) UIButton *playPauseButton;
@property (nonatomic, strong) UIButton *moreButton;
@property (nonatomic, strong) UIView *moreButtonPill;
@property (nonatomic, strong) NSLayoutConstraint *moreButtonTrailingConstraint;
@property (nonatomic, strong) UIView *statusPillView;
@property (nonatomic, strong) UILabel *statusTimeLabel;
@property (nonatomic, strong) UIView *statusBatteryRow;
@property (nonatomic, strong) UIView *statusBatteryOutline;
@property (nonatomic, strong) UIView *statusBatteryFill;
@property (nonatomic, strong) NSLayoutConstraint *statusBatteryFillWidthConstraint;
@property (nonatomic, strong) UILabel *statusBatteryLabel;
@property (nonatomic, strong) UILabel *statusBatteryFillLabel;
@property (nonatomic, strong) UIView *statusBatteryNub;
@property (nonatomic, strong, nullable) NSTimer *statusMinuteTimer;
@property (nonatomic, strong) UIView *bottomBar;
@property (nonatomic, strong) UIView *bottomProgressRow;
@property (nonatomic, strong) UIView *bottomActionRow;
@property (nonatomic, strong) UIStackView *bottomLeftStack;
@property (nonatomic, strong) UIStackView *bottomRightStack;
@property (nonatomic, strong) UILabel *currentTimeLabel;
@property (nonatomic, strong) UILabel *durationLabel;
@property (nonatomic, strong) BNScrubber *scrubber;
@property (nonatomic, strong) UIButton *qualityButton;
@property (nonatomic, strong) UIButton *fullscreenButton;
@property (nonatomic, strong) UIButton *fullscreenRightButton;
@property (nonatomic, strong) UIButton *commentButton;
@property (nonatomic, strong) UIView *loadingView;
@property (nonatomic, strong) UIActivityIndicatorView *loadingSpinner;
@property (nonatomic, strong) UIView *bufferView;
@property (nonatomic, strong) UIActivityIndicatorView *bufferSpinner;
@property (nonatomic, strong) UIView *errorPanel;
@property (nonatomic, strong) UILabel *errorTitleLabel;
@property (nonatomic, strong) UILabel *errorMessageLabel;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, strong) UIButton *loginButton;
@property (nonatomic, strong) UIView *switchStatusView;
@property (nonatomic, strong) UIActivityIndicatorView *switchSpinner;
@property (nonatomic, strong) UILabel *switchStatusLabel;
@property (nonatomic, strong) UIControl *qualityScrim;
@property (nonatomic, strong) UIView *qualityPanel;
@property (nonatomic, strong) UIView *qualityPanelBackdropView;
@property (nonatomic, strong) UIVisualEffectView *qualityPanelBlurView;
@property (nonatomic, strong) UIView *qualityPanelTintView;
@property (nonatomic, strong) UIView *qualityPanelBorderView;
@property (nonatomic, strong) UIView *qualityPanelContentView;
@property (nonatomic, strong) NSLayoutConstraint *qualityPanelTrailingConstraint;
@property (nonatomic, strong) UIScrollView *qualityScroll;
@property (nonatomic, strong) NSLayoutConstraint *qualityHeightConstraint;
@property (nonatomic, strong) UIStackView *qualityStack;
@property (nonatomic, assign) CGFloat qualityContentHeight;
@property (nonatomic, strong) UIView *speedPanel;
@property (nonatomic, strong) UIView *speedPanelBackdropView;
@property (nonatomic, strong) UIVisualEffectView *speedPanelBlurView;
@property (nonatomic, strong) UIView *speedPanelTintView;
@property (nonatomic, strong) UIView *speedPanelBorderView;
@property (nonatomic, strong) UIView *speedPanelContentView;
@property (nonatomic, strong) NSLayoutConstraint *speedPanelTrailingConstraint;
@property (nonatomic, strong) UIScrollView *speedScroll;
@property (nonatomic, strong) NSLayoutConstraint *speedHeightConstraint;
@property (nonatomic, strong) UIStackView *speedStack;
@property (nonatomic, assign) CGFloat speedContentHeight;
@property (nonatomic, strong) UIView *partsPanel;
@property (nonatomic, strong) UITableView *partsTableView;
@property (nonatomic, strong) NSLayoutConstraint *partsHeightConstraint;
@property (nonatomic, strong) UIStackView *partsOuterStack;
@property (nonatomic, strong) NSLayoutConstraint *bottomBarLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *bottomBarTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *bottomBarBottomConstraint;
@property (nonatomic, strong) NSLayoutConstraint *bottomBarHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *scrubberLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *scrubberTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *playPauseWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *fullscreenRightWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *commentWidthConstraint;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *fullscreenFloatingConstraints;
@property (nonatomic, strong) NSLayoutConstraint *fullscreenFloatingTrailingConstraint;
@property (nonatomic, assign) BOOL compactBottomBar;
@property (nonatomic, assign) BOOL hasAppliedBottomBarLayout;
@property (nonatomic, assign) BOOL appliedFullscreenControlsLayout;
@property (nonatomic, strong) UIView *morePanel;
@property (nonatomic, strong) UIView *morePanelBackdropView;
@property (nonatomic, strong) UIVisualEffectView *morePanelBlurView;
@property (nonatomic, strong) UIView *morePanelTintView;
@property (nonatomic, strong) UIView *morePanelBorderView;
@property (nonatomic, strong) UIView *morePanelContentView;
@property (nonatomic, assign) NSInteger morePanelBlurStyleApplied;
@property (nonatomic, strong) NSLayoutConstraint *morePanelTrailingConstraint;
@property (nonatomic, assign) NSUInteger panelAnimationGeneration;
@property (nonatomic, strong) UIView *moreHeaderView;
@property (nonatomic, strong) UILabel *moreHeaderTitleLabel;
@property (nonatomic, strong) UIButton *moreCloseButton;
@property (nonatomic, strong) UIView *moreHeaderDivider;
@property (nonatomic, strong) UIScrollView *moreScrollView;
@property (nonatomic, strong) UIStackView *moreStack;
@property (nonatomic, strong) UIImageView *bgPlaybackIconView;
@property (nonatomic, strong) UILabel *bgPlaybackTitleLabel;
@property (nonatomic, strong) UILabel *bgPlaybackSubtitleLabel;
@property (nonatomic, strong) UISwitch *bgPlaybackSwitch;
@property (nonatomic, strong) UIButton *moreMediaInfoButton;
@property (nonatomic, strong) UILabel *moreMediaInfoLabel;
@property (nonatomic, strong) UIImageView *moreMediaInfoChevron;
@property (nonatomic, strong) UIButton *moreResetDanmakuButton;
@property (nonatomic, strong) NSMutableArray<UIView *> *moreCardViews;
@property (nonatomic, strong) NSMutableArray<UIView *> *moreDividerViews;
@property (nonatomic, strong) NSMutableArray<UILabel *> *moreSectionTitleLabels;
@property (nonatomic, strong) NSMutableArray<UILabel *> *moreRowTitleLabels;
@property (nonatomic, strong) UISwitch *danmakuSwitch;
@property (nonatomic, strong) UISlider *danmakuOpacitySlider;
@property (nonatomic, strong) UILabel *danmakuOpacityValue;
@property (nonatomic, strong) UISegmentedControl *danmakuFontControl;
@property (nonatomic, strong) UISegmentedControl *danmakuSpeedControl;
@property (nonatomic, strong) UISegmentedControl *danmakuAreaControl;
@property (nonatomic, strong) UISegmentedControl *danmakuDensityControl;
@property (nonatomic, assign) NSInteger visiblePanel;
@property (nonatomic, assign) BOOL panelsBuilt;
@property (nonatomic, assign) BOOL systemVolumeInitialized;
@property (nonatomic, strong) BNDanmakuView *danmakuView;
@property (nonatomic, strong) BNSubtitleView *subtitleView;
@property (nonatomic, strong) UIView *miniProgressTrack;
@property (nonatomic, strong) UIView *miniProgressFill;
@property (nonatomic, assign) double miniProgressFraction;
@property (nonatomic, strong) UIButton *speedButton;
@property (nonatomic, strong) UIButton *partButton;
@property (nonatomic, strong) UIButton *danmakuButton;
@property (nonatomic, strong) UIButton *danmakuSettingsButton;
@property (nonatomic, strong) UIButton *subtitleButton;
@property (nonatomic, strong, nullable) UIView *moreDanmakuSectionView;
@property (nonatomic, strong, nullable) UIView *airplayContainerView;
@property (nonatomic, strong, nullable) NSLayoutConstraint *airplayCollapsedHeightConstraint;
@property (nonatomic, strong, nullable) MPVolumeView *airplayRouteView;
@property (nonatomic, strong, nullable) UILabel *airplayTitleLabel;
@property (nonatomic, strong, nullable) UILabel *airplaySubtitleLabel;
@property (nonatomic, strong) UISegmentedControl *audioSegmented;
@property (nonatomic, strong) UILabel *audioStatusLabel;
@property (nonatomic, assign) BNVolumeBalanceMode volumeBalanceMode;
@property (nonatomic, assign) BOOL audioTapSkipped;
@property (nonatomic, strong) UIView *subtitlePanel;
@property (nonatomic, strong) UIStackView *subtitleOuterStack;
@property (nonatomic, strong) UIScrollView *subtitleScroll;
@property (nonatomic, strong) NSLayoutConstraint *subtitleHeightConstraint;
@property (nonatomic, strong) UIStackView *subtitleStack;
@property (nonatomic, copy) NSArray<NSDictionary *> *subtitleTracks;
@property (nonatomic, assign) BOOL subtitleNeedLogin;
@property (nonatomic, assign) BOOL subtitleLoading;
@property (nonatomic, assign) BOOL subtitleEnabled;
@property (nonatomic, copy) NSString *activeSubtitleId;
@property (nonatomic, copy) NSString *activeSubtitleURL;
@property (nonatomic, assign) NSInteger subtitleGeneration;
@property (nonatomic, strong) NSCache<NSString *, NSArray<NSDictionary *> *> *subtitleCache;
@property (nonatomic, copy, nullable) NSDictionary *currentLoudness;
@property (nonatomic, copy, nullable) NSDictionary *pendingLoudness;
@property (nonatomic, copy, nullable) NSDictionary *currentStreamStats;
@property (nonatomic, copy, nullable) NSDictionary *pendingStreamStats;
@property (nonatomic, strong, nullable) BNAudioLoudnessProcessor *audioProcessor;
@property (nonatomic, strong, nullable) BNAudioLoudnessProcessor *pendingAudioProcessor;
@property (nonatomic, assign) BOOL loudnessAppliedOnItem;
@property (nonatomic, assign) NSInteger loudnessFallbackGeneration;
@property (nonatomic, assign) long long lastDisplayedSecond;
@property (nonatomic, copy) NSArray<NSString *> *videoshotImages;
@property (nonatomic, copy) NSArray<NSNumber *> *videoshotIndex;
@property (nonatomic, assign) NSInteger videoshotCols;
@property (nonatomic, assign) NSInteger videoshotRows;
@property (nonatomic, assign) NSInteger videoshotGeneration;
@property (nonatomic, assign) NSInteger lastPreviewFrameIndex;
@property (nonatomic, assign) BOOL seekPreviewActive;
@property (nonatomic, assign) BOOL seekFromScrubber;
@property (nonatomic, assign) NSTimeInterval scrubStartSeconds;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *videoshotSpriteCache;
@property (nonatomic, strong) NSMutableSet<NSString *> *videoshotFetchingURLs;
@property (nonatomic, copy) NSArray<NSDictionary *> *parts;
@property (nonatomic, assign) NSInteger currentPart;
@property (nonatomic, assign) double desiredSpeed;
@property (nonatomic, assign) long long danmakuCid;
@property (nonatomic, strong) BNHLSProxyServer *hlsServer;
@property (nonatomic, strong) BNHLSProxyServer *pendingServer;
@property (nonatomic, strong) BNHLSProxyServer *oldServer;
@property (nonatomic, strong, nullable) AVPlayerItem *pendingItem;
@property (nonatomic, strong, nullable) AVPlayerItem *oldItem;
@property (nonatomic, strong, nullable) NSDictionary *pendingSelection;
@property (nonatomic, assign) BOOL observingPending;
@property (nonatomic, assign) BOOL pendingItemReady;
@property (nonatomic, assign) BOOL switchInProgress;
@property (nonatomic, assign) BOOL switchApplying;
@property (nonatomic, assign) BOOL switchPlaybackStarted;
@property (nonatomic, assign) BOOL switchWasPlaying;
@property (nonatomic, assign) NSTimeInterval switchTime;
@property (nonatomic, assign) NSInteger switchTargetQN;
@property (nonatomic, assign) long long switchTargetCid;
@property (nonatomic, assign) BOOL switchPartMode;
@property (nonatomic, assign) NSInteger switchGeneration;
@property (nonatomic, assign) NSInteger currentQuality;
@property (nonatomic, assign) BOOL errorNeedsLogin;
@property (nonatomic, copy) NSString *currentQualityLabel;
@property (nonatomic, copy) NSArray<NSNumber *> *availableQualities;

@property (nonatomic, assign) BOOL itemReady;
@property (nonatomic, assign) BOOL layerReady;
@property (nonatomic, assign) BOOL firstFrameRendered;
@property (nonatomic, assign) BOOL playRequested;
@property (nonatomic, assign) BOOL controlsVisible;
@property (nonatomic, assign) BOOL controlsWereVisibleBeforePanSeek;
@property (nonatomic, assign) BOOL panSeekBarOnlyActive;
@property (nonatomic, assign) BOOL scrubbing;
@property (nonatomic, assign) BOOL seekInProgress;
@property (nonatomic, assign) NSInteger seekGeneration;
@property (nonatomic, assign) NSInteger bufferRevealToken;
@property (nonatomic, assign) NSTimeInterval lastAdvancingMediaSeconds;
@property (nonatomic, assign) BOOL wasPlayingBeforeScrub;
@property (nonatomic, assign) BOOL fullscreen;
@property (nonatomic, assign) BOOL tearingDown;
@property (nonatomic, assign) BOOL observingItem;
@property (nonatomic, assign) BOOL phaseLoggedPlaying;
@property (nonatomic, assign) BOOL autotestRan;
@property (nonatomic, assign) BOOL stage7AutotestRan;
#if BN_AUTOMATION
@property (nonatomic, assign) BOOL rightEdgeGuardTested;
@property (nonatomic, assign) BOOL seekSpinnerQARan;
#endif
@property (nonatomic, assign) NSInteger loadGeneration;
@property (nonatomic, assign) NSInteger requestedLoadQuality;
@property (nonatomic, assign) BOOL attemptedPlayURLFallback;
@property (nonatomic, assign) BOOL lastPlayURLHadDashField;
@property (nonatomic, assign) NSInteger autoHideGeneration;

@property (nonatomic, assign) NSTimeInterval durationSeconds;
@property (nonatomic, assign) NSTimeInterval loadStartedAt;
@property (nonatomic, strong) id timeObserver;

@property (nonatomic, strong) UIView *gestureSideView;
@property (nonatomic, strong) UIView *gestureSideTrack;
@property (nonatomic, strong) UIView *gestureSideFill;
@property (nonatomic, assign) CGFloat gestureSideProgress;
@property (nonatomic, strong) BNGradientView *seekScrimView;
@property (nonatomic, strong) UIView *seekHUD;
@property (nonatomic, strong) UIView *seekPreviewContainer;
@property (nonatomic, strong) UIImageView *seekPreviewImageView;
@property (nonatomic, strong) UILabel *seekTimeLabel;
@property (nonatomic, assign) NSUInteger seekFeedbackToken;
@property (nonatomic, strong) UIPanGestureRecognizer *panGesture;
@property (nonatomic, strong) UITapGestureRecognizer *singleTapGesture;
@property (nonatomic, strong) UITapGestureRecognizer *doubleTapGesture;
@property (nonatomic, strong) UITapGestureRecognizer *twoFingerDoubleTapGesture;
@property (nonatomic, strong) UILongPressGestureRecognizer *longPressGesture;
@property (nonatomic, assign) BNPlayerGestureState gestureState;
@property (nonatomic, assign) BOOL longPressActive;
@property (nonatomic, assign) BOOL longPressOpenedMediaInfo;
@property (nonatomic, assign) BOOL mediaInfoActive;
@property (nonatomic, assign) BOOL longPressWasPlaying;
@property (nonatomic, assign) double longPressSavedSpeed;
@property (nonatomic, assign) BOOL applyingTemporaryRate;
@property (nonatomic, assign) CFTimeInterval tempRateGraceUntil;
@property (nonatomic, assign) NSInteger nowPlayingDeferToken;
@property (nonatomic, assign) NSInteger tempRateWindowKind;
@property (nonatomic, assign) NSInteger tempRateWindowToken;
@property (nonatomic, assign) NSInteger tempRatePressStatusChanges;
@property (nonatomic, assign) NSInteger tempRateReleaseStatusChanges;
@property (nonatomic, assign) NSUInteger tempRatePressHlsReqsBefore;
@property (nonatomic, assign) NSUInteger tempRateReleaseHlsReqsBefore;
@property (nonatomic, assign) CFTimeInterval tempRateLastPressCallMs;
@property (nonatomic, assign) CFTimeInterval tempRateLastReleaseCallMs;
@property (nonatomic, strong, nullable) CADisplayLink *tempRateDisplayLink;
@property (nonatomic, assign) CFTimeInterval tempRatePhaseStartedWall;
@property (nonatomic, assign) CFTimeInterval tempRateSampleLastWall;
@property (nonatomic, assign) double tempRateSampleLastMediaMs;
@property (nonatomic, assign) double tempRateSampleLastTbMediaMs;
@property (nonatomic, assign) CFTimeInterval tempRateFreezeStartWall;
@property (nonatomic, assign) CFTimeInterval tempRateTbFreezeStartWall;
@property (nonatomic, assign) double tempRateMaxGapMs;
@property (nonatomic, assign) double tempRateTbMaxGapMs;
@property (nonatomic, assign) double tempRateStallWallMs;
@property (nonatomic, assign) double tempRateFrameMaxMs;
@property (nonatomic, assign) double tempRateExpectedMinScale;
@property (nonatomic, assign) double tempRateTargetRate;
@property (nonatomic, assign) double tempRateReadyMs;
@property (nonatomic, assign) float tempRateLastObservedTbRate;
@property (nonatomic, assign) float tempRateLastObservedTbEffRate;
@property (nonatomic, assign) NSInteger tempRateTbChanges;
@property (nonatomic, strong, nullable) NSMutableArray<NSString *> *tempRateTickTrace;
@property (nonatomic, assign) BOOL bench2xRan;
@property (nonatomic, strong) UIView *longPressHUD;
@property (nonatomic, strong) UIView *longPressChevronContainer;
@property (nonatomic, strong) NSArray<CAShapeLayer *> *longPressChevronLayers;
@property (nonatomic, strong) UILabel *longPressLabel;
@property (nonatomic, strong) UIView *mediaInfoView;
@property (nonatomic, strong) UILabel *mediaInfoTitleLabel;
@property (nonatomic, strong) UIButton *mediaInfoCloseButton;
@property (nonatomic, strong) UIView *mediaInfoDivider;
@property (nonatomic, strong) UILabel *mediaInfoTextLabel;
@property (nonatomic, strong) UIPanGestureRecognizer *mediaInfoPanGesture;
@property (nonatomic, strong) NSLayoutConstraint *mediaInfoCenterXConstraint;
@property (nonatomic, strong) NSLayoutConstraint *mediaInfoCenterYConstraint;
@property (nonatomic, assign) CGPoint mediaInfoDragStartOffset;
@property (nonatomic, assign) NSInteger mediaInfoRefreshGeneration;
@property (nonatomic, assign) NSInteger panAxis;
@property (nonatomic, assign) BOOL panLeft;
@property (nonatomic, assign) BOOL panSeeking;
@property (nonatomic, assign) BOOL panWasPlaying;
@property (nonatomic, assign) CGFloat panStartY;
@property (nonatomic, assign) CGFloat panStartX;
@property (nonatomic, assign) CGFloat panSeekOriginX;
@property (nonatomic, assign) CGFloat panStartValue;
@property (nonatomic, assign) CGFloat panStartSeconds;
@property (nonatomic, assign) CGFloat panTargetSeconds;
@property (nonatomic, strong) MPVolumeView *volumeView;
@property (nonatomic, strong) UISlider *volumeSlider;
@property (nonatomic, assign) CGFloat systemVolume;
@property (nonatomic, assign) BOOL gestureFeedbackHold;

@property (nonatomic, strong) UIButton *resumeButton;
@property (nonatomic, assign) BOOL ended;
@property (nonatomic, assign) NSInteger resumeHintGeneration;
@property (nonatomic, assign) NSTimeInterval lastProgressWrite;
@property (nonatomic, assign) NSTimeInterval lastHeartbeat;
@property (nonatomic, assign) BOOL heartbeatInFlight;
@property (nonatomic, copy, nullable) NSString *mediaTitle;
@property (nonatomic, copy, nullable) NSString *mediaArtist;
@property (nonatomic, assign) BOOL interruptedWhilePlaying;
@property (nonatomic, assign) BOOL detachedForBackground;
@property (nonatomic, assign) BOOL remoteCommandsRegistered;
@property (nonatomic, assign) BOOL nowPlayingOwned;
@property (nonatomic, strong, nullable) NSTimer *stallWatchdogTimer;
@property (nonatomic, assign) double stallLastMediaSeconds;
@property (nonatomic, assign) CFTimeInterval stallFreezeStartWall;
@property (nonatomic, assign) NSInteger stallRecoveryAttempts;
@property (nonatomic, assign) NSInteger longPressTransitionToken;
@property (nonatomic, assign) float longPressTargetRate;
@property (nonatomic, strong, nullable) CADisplayLink *volumeEnvelopeDisplayLink;
@property (nonatomic, assign) CFTimeInterval volumeEnvelopeStartWall;
@property (nonatomic, assign) CFTimeInterval volumeEnvelopeDuration;
@property (nonatomic, assign) float volumeEnvelopeFrom;
@property (nonatomic, assign) float volumeEnvelopeTo;
@property (nonatomic, assign) double lastLoggedBufferFraction;
@end

static NSString *BNSpeedMenuTitle(double speed) {
    if (fabs(speed - 0.5) < 0.001) return @"0.5x";
    if (fabs(speed - 0.75) < 0.001) return @"0.75x";
    if (fabs(speed - 1.25) < 0.001) return @"1.25x";
    if (fabs(speed - 1.5) < 0.001) return @"1.5x";
    if (fabs(speed - 2.0) < 0.001) return @"2.0x";
    return @"1.0x";
}

static void BNPlayerSetStackHidden(UIView *view, BOOL hidden) {
    if (view && view.hidden != hidden) {
        view.hidden = hidden;
    }
}

@implementation BNPlayerView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = UIColor.blackColor;
    self.clipsToBounds = YES;
    self.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface];

    _playerHandle = bili_player_create();
    _lastDisplayedSecond = -1;
    _lastAdvancingMediaSeconds = -1.0;
    _lastPreviewFrameIndex = NSNotFound;
    _morePanelBlurStyleApplied = -1;
    _volumeBalanceMode = BNLoadVolumeBalanceMode();
    _subtitleCache = [[NSCache alloc] init];
    _subtitleCache.countLimit = 16;
    _videoshotSpriteCache = [[NSCache alloc] init];
    _videoshotSpriteCache.countLimit = 8;
    _videoshotFetchingURLs = [NSMutableSet set];
    NSNumber *savedSubEnabled = [[NSUserDefaults standardUserDefaults] objectForKey:BNSubtitleEnabledKey];
    _subtitleEnabled = savedSubEnabled ? [savedSubEnabled boolValue] : YES;
    _player = [AVPlayer new];
    _player.actionAtItemEnd = AVPlayerActionAtItemEndPause;
    _player.automaticallyWaitsToMinimizeStalling = NO;
    [self applySilentAutomationGuardIfNeeded];

    _surfaceView = [[BNPlayerSurfaceView alloc] initWithFrame:self.bounds];
    _surfaceView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _surfaceView.backgroundColor = UIColor.blackColor;
    [self addSubview:_surfaceView];
    _playerLayer = _surfaceView.playerLayer;
    _playerLayer.player = _player;
    _playerLayer.videoGravity = AVLayerVideoGravityResizeAspect;
    _playerLayer.backgroundColor = UIColor.blackColor.CGColor;

    _topGradientView = [[BNGradientView alloc] initWithFrame:CGRectZero];
    _topGradientView.userInteractionEnabled = NO;
    _topGradientView.alpha = 0;
    _topGradient = _topGradientView.gradientLayer;
    _topGradient.colors = @[
        (id)[UIColor colorWithWhite:0 alpha:0.56].CGColor,
        (id)[UIColor colorWithWhite:0 alpha:0].CGColor,
    ];
    _topGradient.locations = @[@0.0, @1.0];

    _bottomGradientView = [[BNGradientView alloc] initWithFrame:CGRectZero];
    _bottomGradientView.userInteractionEnabled = NO;
    _bottomGradientView.alpha = 0;
    _bottomGradient = _bottomGradientView.gradientLayer;
    _bottomGradient.colors = @[
        (id)[UIColor colorWithWhite:0 alpha:0].CGColor,
        (id)[UIColor colorWithWhite:0 alpha:0.84].CGColor,
    ];
    _bottomGradient.locations = @[@0.0, @1.0];

    [self buildPosterAndOverlays];
    _miniProgressTrack = [UIView new];
    _miniProgressTrack.userInteractionEnabled = NO;
    _miniProgressTrack.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.22];
    _miniProgressFill = [UIView new];
    _miniProgressFill.userInteractionEnabled = NO;
    _miniProgressFill.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleAccent];
    [_miniProgressTrack addSubview:_miniProgressFill];
    [self insertSubview:_miniProgressTrack belowSubview:_bottomGradientView];
    [self buildControls];
    [self buildSwitchStatusUI];
    [self buildGestureFeedback];
    [self restorePlaybackSpeed];
    [self applyDanmakuAutomationSettings];
    _systemVolume = 0.5;

    [_player addObserver:self forKeyPath:@"timeControlStatus" options:NSKeyValueObservingOptionNew context:BNPlayerTimeControlContext];
    [_playerLayer addObserver:self forKeyPath:@"readyForDisplay" options:NSKeyValueObservingOptionNew context:BNPlayerLayerReadyContext];

    _singleTapGesture = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(playerTapped:)];
    _singleTapGesture.delegate = self;
    [self addGestureRecognizer:_singleTapGesture];
    _doubleTapGesture = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(playerDoubleTapped:)];
    _doubleTapGesture.numberOfTapsRequired = 2;
    _doubleTapGesture.delegate = self;
    [self addGestureRecognizer:_doubleTapGesture];
    [_singleTapGesture requireGestureRecognizerToFail:_doubleTapGesture];
    _panGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(playerPanned:)];
    _panGesture.maximumNumberOfTouches = 1;
    _panGesture.delegate = self;
    [self addGestureRecognizer:_panGesture];

    _twoFingerDoubleTapGesture = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(playerTwoFingerDoubleTapped:)];
    _twoFingerDoubleTapGesture.numberOfTouchesRequired = 2;
    _twoFingerDoubleTapGesture.numberOfTapsRequired = 2;
    _twoFingerDoubleTapGesture.delegate = self;
    [self addGestureRecognizer:_twoFingerDoubleTapGesture];
    [_singleTapGesture requireGestureRecognizerToFail:_twoFingerDoubleTapGesture];

    _longPressGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(playerLongPressed:)];
    _longPressGesture.minimumPressDuration = 0.30;
    _longPressGesture.allowableMovement = 10;
    _longPressGesture.delegate = self;
    [self addGestureRecognizer:_longPressGesture];

    __weak typeof(self) weakSelf = self;
    _timeObserver = [_player addPeriodicTimeObserverForInterval:CMTimeMake(1, 10) queue:dispatch_get_main_queue() usingBlock:^(CMTime time) {
        [weakSelf timeDidAdvance:time];
    }];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(appDidEnterBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(appWillEnterForeground:) name:UIApplicationWillEnterForegroundNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(appDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(audioSessionInterrupted:) name:AVAudioSessionInterruptionNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(audioSessionRouteChanged:) name:AVAudioSessionRouteChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(volumeBalanceDidChangeNotification:) name:BNVolumeBalanceModeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(backgroundPlaybackDidChangeNotification:) name:BNBackgroundPlaybackDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reduceTransparencyChanged:) name:UIAccessibilityReduceTransparencyStatusDidChangeNotification object:nil];
    [self startStatusMonitoring];
    [self applyTheme];
    [self registerRemoteCommands];
    return self;
}

- (void)dealloc {
    [self teardown];
}

#pragma mark - Build views

- (void)buildPosterAndOverlays {
    _posterImageView = [UIImageView new];
    _posterImageView.translatesAutoresizingMaskIntoConstraints = NO;
    _posterImageView.contentMode = UIViewContentModeScaleAspectFill;
    _posterImageView.clipsToBounds = YES;
    _posterImageView.backgroundColor = UIColor.blackColor;
    [self addSubview:_posterImageView];

    _danmakuView = [[BNDanmakuView alloc] initWithFrame:CGRectZero];
    _danmakuView.userInteractionEnabled = NO;
    __weak typeof(self) weakDanmakuSelf = self;
    _danmakuView.timeProvider = ^double {
        __strong typeof(weakDanmakuSelf) self = weakDanmakuSelf;
        if (!self || !self.player) return 0;
        NSTimeInterval time = CMTimeGetSeconds([self.player currentTime]);
        return isfinite(time) && time > 0 ? time : 0;
    };
    _danmakuView.playingProvider = ^BOOL {
        __strong typeof(weakDanmakuSelf) self = weakDanmakuSelf;
        if (!self || !self.playerHandle) return NO;
        NSInteger phase = bili_player_phase(self.playerHandle);
        return self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying
            || phase == BiliPlayerPhasePlaying
            || phase == BiliPlayerPhaseBuffering;
    };
    [self addSubview:_danmakuView];

    _subtitleView = [[BNSubtitleView alloc] initWithFrame:CGRectZero];
    _subtitleView.translatesAutoresizingMaskIntoConstraints = NO;
    _subtitleView.subtitleEnabled = _subtitleEnabled;
    [self addSubview:_subtitleView];
    [self addSubview:_topGradientView];
    [self addSubview:_bottomGradientView];

    _loadingView = [UIView new];
    _loadingView.translatesAutoresizingMaskIntoConstraints = NO;
    _loadingView.userInteractionEnabled = NO;
    [self addSubview:_loadingView];
    _loadingSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _loadingSpinner.translatesAutoresizingMaskIntoConstraints = NO;
    [_loadingView addSubview:_loadingSpinner];
    UILabel *loadingLabel = [UILabel new];
    loadingLabel.translatesAutoresizingMaskIntoConstraints = NO;
    loadingLabel.text = @"正在准备视频";
    loadingLabel.font = [[BNTheme sharedTheme] font:BNTextRoleMeta];
    loadingLabel.textColor = [UIColor colorWithWhite:1 alpha:0.78];
    [_loadingView addSubview:loadingLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_loadingSpinner.centerXAnchor constraintEqualToAnchor:_loadingView.centerXAnchor],
        [_loadingSpinner.centerYAnchor constraintEqualToAnchor:_loadingView.centerYAnchor constant:-12],
        [loadingLabel.topAnchor constraintEqualToAnchor:_loadingSpinner.bottomAnchor constant:10],
        [loadingLabel.centerXAnchor constraintEqualToAnchor:_loadingView.centerXAnchor],
    ]];

    _bufferView = [UIView new];
    _bufferView.translatesAutoresizingMaskIntoConstraints = NO;
    _bufferView.userInteractionEnabled = NO;
    _bufferView.backgroundColor = [UIColor colorWithWhite:0 alpha:0.42];
    _bufferView.hidden = YES;
    [self addSubview:_bufferView];
    _bufferSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _bufferSpinner.translatesAutoresizingMaskIntoConstraints = NO;
    [_bufferView addSubview:_bufferSpinner];

    _errorPanel = [UIView new];
    _errorPanel.translatesAutoresizingMaskIntoConstraints = NO;
    _errorPanel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.58];
    _errorPanel.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
    _errorPanel.hidden = YES;
    [self addSubview:_errorPanel];
    _errorTitleLabel = [UILabel new];
    _errorTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _errorTitleLabel.text = @"视频暂时无法播放";
    _errorTitleLabel.textAlignment = NSTextAlignmentCenter;
    _errorTitleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleSectionTitle];
    _errorTitleLabel.textColor = UIColor.whiteColor;
    [_errorPanel addSubview:_errorTitleLabel];
    _errorMessageLabel = [UILabel new];
    _errorMessageLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _errorMessageLabel.textAlignment = NSTextAlignmentCenter;
    _errorMessageLabel.numberOfLines = 3;
    _errorMessageLabel.font = [[BNTheme sharedTheme] font:BNTextRoleMeta];
    _errorMessageLabel.textColor = [UIColor colorWithWhite:1 alpha:0.78];
    [_errorPanel addSubview:_errorMessageLabel];
    _retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _retryButton.translatesAutoresizingMaskIntoConstraints = NO;
    _retryButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    [_retryButton setTitle:@"重试" forState:UIControlStateNormal];
    [_retryButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _retryButton.backgroundColor = [UIColor colorWithWhite:1 alpha:0.16];
    _retryButton.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
    [_retryButton addTarget:self action:@selector(retryTapped) forControlEvents:UIControlEventTouchUpInside];
    [_errorPanel addSubview:_retryButton];

    _controlsView = [UIView new];
    _controlsView.translatesAutoresizingMaskIntoConstraints = NO;
    _controlsView.alpha = 0;
    _controlsView.userInteractionEnabled = NO;
    [self addSubview:_controlsView];

    [NSLayoutConstraint activateConstraints:@[
        [_posterImageView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_posterImageView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_posterImageView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_posterImageView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],

        [_loadingView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_loadingView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_loadingView.widthAnchor constraintEqualToConstant:180],
        [_loadingView.heightAnchor constraintEqualToConstant:70],

        [_bufferView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_bufferView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_bufferView.widthAnchor constraintEqualToConstant:44],
        [_bufferView.heightAnchor constraintEqualToConstant:44],
        [_bufferSpinner.centerXAnchor constraintEqualToAnchor:_bufferView.centerXAnchor],
        [_bufferSpinner.centerYAnchor constraintEqualToAnchor:_bufferView.centerYAnchor],

        [_errorPanel.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_errorPanel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_errorPanel.widthAnchor constraintLessThanOrEqualToConstant:360],
        [_errorPanel.widthAnchor constraintGreaterThanOrEqualToConstant:280],
        [_errorPanel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:20],
        [_errorPanel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-20],

        [_errorTitleLabel.topAnchor constraintEqualToAnchor:_errorPanel.topAnchor constant:20],
        [_errorTitleLabel.leadingAnchor constraintEqualToAnchor:_errorPanel.leadingAnchor constant:20],
        [_errorTitleLabel.trailingAnchor constraintEqualToAnchor:_errorPanel.trailingAnchor constant:-20],

        [_errorMessageLabel.topAnchor constraintEqualToAnchor:_errorTitleLabel.bottomAnchor constant:8],
        [_errorMessageLabel.leadingAnchor constraintEqualToAnchor:_errorPanel.leadingAnchor constant:20],
        [_errorMessageLabel.trailingAnchor constraintEqualToAnchor:_errorPanel.trailingAnchor constant:-20],

        [_retryButton.topAnchor constraintEqualToAnchor:_errorMessageLabel.bottomAnchor constant:16],
        [_retryButton.centerXAnchor constraintEqualToAnchor:_errorPanel.centerXAnchor],
        [_retryButton.widthAnchor constraintGreaterThanOrEqualToConstant:88],
        [_retryButton.heightAnchor constraintGreaterThanOrEqualToConstant:44],
        [_retryButton.bottomAnchor constraintEqualToAnchor:_errorPanel.bottomAnchor constant:-20],

        [_controlsView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_controlsView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_controlsView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_controlsView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],

        [_subtitleView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_subtitleView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_subtitleView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_subtitleView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
    ]];
}

- (void)applyPlayerControlTextShadow:(UIButton *)button {
    if (!button || !button.titleLabel) return;
    button.titleLabel.layer.shadowColor = UIColor.blackColor.CGColor;
    button.titleLabel.layer.shadowOpacity = 0.40f;
    button.titleLabel.layer.shadowRadius = 1.5f;
    button.titleLabel.layer.shadowOffset = CGSizeMake(0.0, 1.0);
}

- (void)backButtonTapped {
    if (self.backHandler) {
        self.backHandler();
    }
}

- (void)buildControls {
    BNTheme *theme = [BNTheme sharedTheme];

    _topBackButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _topBackButton.translatesAutoresizingMaskIntoConstraints = NO;
    _topBackButton.tintColor = [theme color:BNColorRoleOnMedia];
    _topBackButton.accessibilityLabel = @"返回";
    [_topBackButton setImage:[theme iconNamed:@"chevron-left" size:22 filled:NO] forState:UIControlStateNormal];
    _topBackButton.imageView.layer.shadowColor = UIColor.blackColor.CGColor;
    _topBackButton.imageView.layer.shadowOpacity = 0.42f;
    _topBackButton.imageView.layer.shadowRadius = 2.0f;
    _topBackButton.imageView.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    [_topBackButton addTarget:self action:@selector(backButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [_controlsView addSubview:_topBackButton];

    _topTitleLabel = [UILabel new];
    _topTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _topTitleLabel.font = [theme font:BNTextRolePlayerTitle];
    _topTitleLabel.textColor = [theme color:BNColorRoleOnMedia];
    _topTitleLabel.numberOfLines = 1;
    _topTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _topTitleLabel.shadowColor = [UIColor colorWithWhite:0 alpha:0.42];
    _topTitleLabel.shadowOffset = CGSizeMake(0, 1);
    _topTitleLabel.text = self.mediaTitle ?: @"";
    [_topTitleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_topTitleLabel setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_controlsView addSubview:_topTitleLabel];

    _moreButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _moreButton.translatesAutoresizingMaskIntoConstraints = NO;
    _moreButton.tintColor = [theme color:BNColorRoleOnMedia];
    _moreButton.accessibilityLabel = @"更多设置";
    [_moreButton setImage:[theme iconNamed:@"dots" size:20 filled:NO] forState:UIControlStateNormal];
    [_moreButton addTarget:self action:@selector(moreTapped:) forControlEvents:UIControlEventTouchUpInside];

    _moreButtonPill = [UIView new];
    _moreButtonPill.translatesAutoresizingMaskIntoConstraints = NO;
    _moreButtonPill.userInteractionEnabled = NO;
    _moreButtonPill.backgroundColor = [UIColor colorWithWhite:0 alpha:0.34];
    _moreButtonPill.layer.cornerRadius = [theme radius:BNRadiusPanel];
    _moreButtonPill.layer.zPosition = -1;
    [_moreButton insertSubview:_moreButtonPill belowSubview:_moreButton.imageView];
    [_controlsView addSubview:_moreButton];

    _statusPillView = [UIView new];
    _statusPillView.translatesAutoresizingMaskIntoConstraints = NO;
    _statusPillView.userInteractionEnabled = NO;
    _statusPillView.backgroundColor = [UIColor colorWithWhite:0 alpha:0.34];
    _statusPillView.layer.cornerRadius = [theme radius:BNRadiusPanel];
    _statusPillView.clipsToBounds = YES;
    [_controlsView addSubview:_statusPillView];

    _statusTimeLabel = [UILabel new];
    _statusTimeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _statusTimeLabel.font = [theme monospacedFont:BNTextRoleMicro];
    _statusTimeLabel.textColor = UIColor.whiteColor;
    _statusTimeLabel.textAlignment = NSTextAlignmentCenter;
    [_statusPillView addSubview:_statusTimeLabel];

    _statusBatteryRow = [UIView new];
    _statusBatteryRow.translatesAutoresizingMaskIntoConstraints = NO;
    [_statusPillView addSubview:_statusBatteryRow];

    _statusBatteryOutline = [UIView new];
    _statusBatteryOutline.translatesAutoresizingMaskIntoConstraints = NO;
    _statusBatteryOutline.layer.cornerRadius = [theme radius:BNRadiusMicro];
    _statusBatteryOutline.layer.borderWidth = 1.0;
    _statusBatteryOutline.clipsToBounds = YES;
    [_statusBatteryRow addSubview:_statusBatteryOutline];

    _statusBatteryFill = [UIView new];
    _statusBatteryFill.translatesAutoresizingMaskIntoConstraints = NO;
    _statusBatteryFill.layer.cornerRadius = [theme radius:BNRadiusMicro] * 0.6;
    _statusBatteryFill.clipsToBounds = YES;
    [_statusBatteryOutline addSubview:_statusBatteryFill];

    _statusBatteryLabel = [UILabel new];
    _statusBatteryLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _statusBatteryLabel.font = [theme monospacedFont:BNTextRoleBadge];
    _statusBatteryLabel.textAlignment = NSTextAlignmentCenter;
    [_statusBatteryOutline addSubview:_statusBatteryLabel];

    _statusBatteryFillLabel = [UILabel new];
    _statusBatteryFillLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _statusBatteryFillLabel.font = [theme monospacedFont:BNTextRoleBadge];
    _statusBatteryFillLabel.textAlignment = NSTextAlignmentCenter;
    [_statusBatteryFill addSubview:_statusBatteryFillLabel];

    _statusBatteryNub = [UIView new];
    _statusBatteryNub.translatesAutoresizingMaskIntoConstraints = NO;
    _statusBatteryNub.layer.cornerRadius = [theme radius:BNRadiusMicro] * 0.25;
    [_statusBatteryRow addSubview:_statusBatteryNub];

    [_statusBatteryOutline insertSubview:_statusBatteryLabel belowSubview:_statusBatteryFill];
    _statusBatteryFillWidthConstraint = [_statusBatteryFill.widthAnchor constraintEqualToConstant:0];

    _bottomBar = [UIView new];
    _bottomBar.translatesAutoresizingMaskIntoConstraints = NO;
    [_controlsView addSubview:_bottomBar];

    _bottomProgressRow = [UIView new];
    _bottomProgressRow.translatesAutoresizingMaskIntoConstraints = NO;
    [_bottomBar addSubview:_bottomProgressRow];

    _bottomActionRow = [UIView new];
    _bottomActionRow.translatesAutoresizingMaskIntoConstraints = NO;
    [_bottomBar addSubview:_bottomActionRow];

    _currentTimeLabel = [self timeLabel];
    _durationLabel = [self timeLabel];
    _currentTimeLabel.text = @"00:00";
    _durationLabel.text = @"00:00";
    _durationLabel.textColor = [[theme color:BNColorRoleOnMedia] colorWithAlphaComponent:0.84];
    [_currentTimeLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_currentTimeLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_durationLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_durationLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    _scrubber = [BNScrubber new];
    _scrubber.translatesAutoresizingMaskIntoConstraints = NO;
    _scrubber.minimumValue = 0;
    _scrubber.maximumValue = 1;
    _scrubber.value = 0;
    _scrubber.minimumTrackTintColor = [theme color:BNColorRoleAccent];
    _scrubber.maximumTrackTintColor = UIColor.clearColor;
    [_scrubber setMaximumTrackImage:[self transparentTrackImage] forState:UIControlStateNormal];
    [_scrubber setThumbImage:[self scrubberThumb] forState:UIControlStateNormal];
    [_scrubber addTarget:self action:@selector(scrubBegan) forControlEvents:UIControlEventTouchDown];
    [_scrubber addTarget:self action:@selector(scrubChanged) forControlEvents:UIControlEventValueChanged];
    [_scrubber addTarget:self action:@selector(scrubEnded) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [_bottomProgressRow addSubview:_currentTimeLabel];
    [_bottomProgressRow addSubview:_scrubber];
    [_bottomProgressRow addSubview:_durationLabel];

    _bottomLeftStack = [[UIStackView alloc] init];
    _bottomLeftStack.translatesAutoresizingMaskIntoConstraints = NO;
    _bottomLeftStack.axis = UILayoutConstraintAxisHorizontal;
    _bottomLeftStack.alignment = UIStackViewAlignmentCenter;
    _bottomLeftStack.spacing = 8;
    [_bottomActionRow addSubview:_bottomLeftStack];

    _bottomRightStack = [[UIStackView alloc] init];
    _bottomRightStack.translatesAutoresizingMaskIntoConstraints = NO;
    _bottomRightStack.axis = UILayoutConstraintAxisHorizontal;
    _bottomRightStack.alignment = UIStackViewAlignmentCenter;
    _bottomRightStack.spacing = 10;
    [_bottomActionRow addSubview:_bottomRightStack];

    _playPauseButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _playPauseButton.translatesAutoresizingMaskIntoConstraints = NO;
    _playPauseButton.tintColor = [theme color:BNColorRoleOnMedia];
    _playPauseButton.contentEdgeInsets = UIEdgeInsetsMake(0, 2, 0, 4);
    _playPauseButton.imageView.layer.shadowColor = UIColor.blackColor.CGColor;
    _playPauseButton.imageView.layer.shadowOpacity = 0.36f;
    _playPauseButton.imageView.layer.shadowRadius = 1.5f;
    _playPauseButton.imageView.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    [_playPauseButton addTarget:self action:@selector(togglePlayback) forControlEvents:UIControlEventTouchUpInside];

    _danmakuButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _danmakuButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_danmakuButton setTitle:@"弹幕" forState:UIControlStateNormal];
    _danmakuButton.titleLabel.font = [theme font:BNTextRolePlayerControl];
    [_danmakuButton setTitleColor:[theme color:BNColorRoleOnMedia] forState:UIControlStateNormal];
    _danmakuButton.contentEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 8);
    _danmakuButton.imageEdgeInsets = UIEdgeInsetsMake(0, -2, 0, 2);
    _danmakuButton.titleEdgeInsets = UIEdgeInsetsMake(0, 2, 0, -2);
    [_danmakuButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_danmakuButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    _danmakuButton.accessibilityLabel = @"弹幕开关";
    [_danmakuButton addTarget:self action:@selector(toggleDanmakuQuick:) forControlEvents:UIControlEventTouchUpInside];
    [self applyPlayerControlTextShadow:_danmakuButton];

    _danmakuSettingsButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _danmakuSettingsButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_danmakuSettingsButton setImage:[theme iconNamed:@"sliders" size:20 filled:NO] forState:UIControlStateNormal];
    _danmakuSettingsButton.tintColor = [UIColor colorWithWhite:1.0 alpha:0.90];
    _danmakuSettingsButton.accessibilityLabel = @"弹幕设置";
    [_danmakuSettingsButton addTarget:self action:@selector(danmakuSettingsShortcutTapped:) forControlEvents:UIControlEventTouchUpInside];

    _partButton = [self utilityButtonWithTitle:@"P1" width:40];
    _partButton.hidden = YES;
    _partButton.accessibilityLabel = @"选集";
    [_partButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_partButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_partButton addTarget:self action:@selector(partsTapped) forControlEvents:UIControlEventTouchUpInside];
    [self applyPlayerControlTextShadow:_partButton];

    _subtitleButton = [self utilityButtonWithTitle:@"字幕" width:40];
    _subtitleButton.accessibilityLabel = @"字幕设置";
    [_subtitleButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_subtitleButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_subtitleButton addTarget:self action:@selector(subtitleTapped) forControlEvents:UIControlEventTouchUpInside];
    [self applyPlayerControlTextShadow:_subtitleButton];

    _speedButton = [self utilityButtonWithTitle:@"倍速" width:44];
    _speedButton.accessibilityLabel = @"播放速度";
    [_speedButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_speedButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_speedButton addTarget:self action:@selector(speedTapped) forControlEvents:UIControlEventTouchUpInside];
    [self applyPlayerControlTextShadow:_speedButton];

    _qualityButton = [self utilityButtonWithTitle:@"" width:48];
    _qualityButton.backgroundColor = UIColor.clearColor;
    _qualityButton.hidden = YES;
    _qualityButton.accessibilityLabel = @"选择画质";
    [_qualityButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_qualityButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_qualityButton addTarget:self action:@selector(qualityTapped) forControlEvents:UIControlEventTouchUpInside];
    [self applyPlayerControlTextShadow:_qualityButton];

    _fullscreenRightButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _fullscreenRightButton.translatesAutoresizingMaskIntoConstraints = NO;
    _fullscreenRightButton.tintColor = [theme color:BNColorRoleOnMedia];
    _fullscreenRightButton.accessibilityLabel = @"全屏";
    [_fullscreenRightButton setImage:[theme iconNamed:@"fullscreen" size:20 filled:NO] forState:UIControlStateNormal];
    [_fullscreenRightButton addTarget:self action:@selector(fullscreenTapped) forControlEvents:UIControlEventTouchUpInside];

    _commentButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _commentButton.translatesAutoresizingMaskIntoConstraints = NO;
    _commentButton.tintColor = [theme color:BNColorRoleOnMedia];
    _commentButton.accessibilityLabel = @"评论";
    _commentButton.hidden = YES;
    [_commentButton setImage:[theme iconNamed:@"comment" size:20 filled:NO] forState:UIControlStateNormal];
    [_commentButton addTarget:self action:@selector(commentTapped) forControlEvents:UIControlEventTouchUpInside];

    _fullscreenButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _fullscreenButton.translatesAutoresizingMaskIntoConstraints = NO;
    _fullscreenButton.tintColor = [theme color:BNColorRoleOnMedia];
    _fullscreenButton.accessibilityLabel = @"退出全屏";
    _fullscreenButton.hidden = YES;
    [_fullscreenButton addTarget:self action:@selector(fullscreenTapped) forControlEvents:UIControlEventTouchUpInside];
    [_controlsView addSubview:_fullscreenButton];

    [_bottomLeftStack addArrangedSubview:_playPauseButton];
    [_bottomLeftStack addArrangedSubview:_danmakuButton];
    [_bottomLeftStack addArrangedSubview:_danmakuSettingsButton];

    [_bottomRightStack addArrangedSubview:_partButton];
    [_bottomRightStack addArrangedSubview:_subtitleButton];
    [_bottomRightStack addArrangedSubview:_speedButton];
    [_bottomRightStack addArrangedSubview:_qualityButton];
    [_bottomRightStack addArrangedSubview:_fullscreenRightButton];
    [_bottomRightStack addArrangedSubview:_commentButton];

    _bottomBarLeadingConstraint = [_bottomBar.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14];
    _bottomBarTrailingConstraint = [_bottomBar.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14];
    _bottomBarBottomConstraint = [_bottomBar.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-6];
    _bottomBarHeightConstraint = [_bottomBar.heightAnchor constraintEqualToConstant:70];
    _moreButtonTrailingConstraint = [_moreButton.trailingAnchor constraintEqualToAnchor:_controlsView.trailingAnchor constant:-8];
    _scrubberLeadingConstraint = [_scrubber.leadingAnchor constraintEqualToAnchor:_currentTimeLabel.trailingAnchor constant:8];
    _scrubberTrailingConstraint = [_scrubber.trailingAnchor constraintEqualToAnchor:_durationLabel.leadingAnchor constant:-8];
    _playPauseWidthConstraint = [_playPauseButton.widthAnchor constraintEqualToConstant:36];
    _fullscreenRightWidthConstraint = [_fullscreenRightButton.widthAnchor constraintEqualToConstant:36];
    _commentWidthConstraint = [_commentButton.widthAnchor constraintEqualToConstant:38];

    _fullscreenFloatingTrailingConstraint = [_fullscreenButton.trailingAnchor constraintEqualToAnchor:_controlsView.trailingAnchor constant:-16];
    _fullscreenFloatingConstraints = @[
        _fullscreenFloatingTrailingConstraint,
        [_fullscreenButton.centerYAnchor constraintEqualToAnchor:_controlsView.centerYAnchor],
        [_fullscreenButton.widthAnchor constraintEqualToConstant:44],
        [_fullscreenButton.heightAnchor constraintEqualToConstant:44],
    ];

    [NSLayoutConstraint activateConstraints:@[
        [_topBackButton.topAnchor constraintEqualToAnchor:_controlsView.topAnchor constant:8],
        [_topBackButton.leadingAnchor constraintEqualToAnchor:_controlsView.leadingAnchor constant:8],
        [_topBackButton.widthAnchor constraintEqualToConstant:44],
        [_topBackButton.heightAnchor constraintEqualToConstant:44],

        [_topTitleLabel.leadingAnchor constraintEqualToAnchor:_topBackButton.trailingAnchor constant:2],
        [_topTitleLabel.centerYAnchor constraintEqualToAnchor:_topBackButton.centerYAnchor],
        [_topTitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_statusPillView.leadingAnchor constant:-10],

        [_moreButton.topAnchor constraintEqualToAnchor:_controlsView.topAnchor constant:8],
        _moreButtonTrailingConstraint,
        [_moreButton.widthAnchor constraintEqualToConstant:44],
        [_moreButton.heightAnchor constraintEqualToConstant:44],

        [_moreButtonPill.centerXAnchor constraintEqualToAnchor:_moreButton.centerXAnchor],
        [_moreButtonPill.centerYAnchor constraintEqualToAnchor:_moreButton.centerYAnchor],
        [_moreButtonPill.widthAnchor constraintEqualToConstant:36],
        [_moreButtonPill.heightAnchor constraintEqualToConstant:36],

        [_statusPillView.centerYAnchor constraintEqualToAnchor:_moreButton.centerYAnchor],
        [_statusPillView.trailingAnchor constraintEqualToAnchor:_moreButton.leadingAnchor constant:-8],
        [_statusPillView.heightAnchor constraintEqualToConstant:28],

        [_statusTimeLabel.leadingAnchor constraintEqualToAnchor:_statusPillView.leadingAnchor constant:10],
        [_statusTimeLabel.centerYAnchor constraintEqualToAnchor:_statusPillView.centerYAnchor],

        [_statusBatteryRow.leadingAnchor constraintEqualToAnchor:_statusTimeLabel.trailingAnchor constant:7],
        [_statusBatteryRow.trailingAnchor constraintEqualToAnchor:_statusPillView.trailingAnchor constant:-10],
        [_statusBatteryRow.centerYAnchor constraintEqualToAnchor:_statusPillView.centerYAnchor],
        [_statusBatteryRow.heightAnchor constraintEqualToConstant:14],

        [_statusBatteryOutline.leadingAnchor constraintEqualToAnchor:_statusBatteryRow.leadingAnchor],
        [_statusBatteryOutline.centerYAnchor constraintEqualToAnchor:_statusBatteryRow.centerYAnchor],
        [_statusBatteryOutline.widthAnchor constraintEqualToConstant:32],
        [_statusBatteryOutline.heightAnchor constraintEqualToConstant:14],

        [_statusBatteryFill.leadingAnchor constraintEqualToAnchor:_statusBatteryOutline.leadingAnchor constant:1.5],
        [_statusBatteryFill.topAnchor constraintEqualToAnchor:_statusBatteryOutline.topAnchor constant:1.5],
        [_statusBatteryFill.bottomAnchor constraintEqualToAnchor:_statusBatteryOutline.bottomAnchor constant:-1.5],
        _statusBatteryFillWidthConstraint,

        [_statusBatteryLabel.centerXAnchor constraintEqualToAnchor:_statusBatteryOutline.centerXAnchor],
        [_statusBatteryLabel.centerYAnchor constraintEqualToAnchor:_statusBatteryOutline.centerYAnchor],
        [_statusBatteryFillLabel.centerXAnchor constraintEqualToAnchor:_statusBatteryLabel.centerXAnchor],
        [_statusBatteryFillLabel.centerYAnchor constraintEqualToAnchor:_statusBatteryLabel.centerYAnchor],

        [_statusBatteryNub.leadingAnchor constraintEqualToAnchor:_statusBatteryOutline.trailingAnchor constant:1],
        [_statusBatteryNub.trailingAnchor constraintEqualToAnchor:_statusBatteryRow.trailingAnchor],
        [_statusBatteryNub.centerYAnchor constraintEqualToAnchor:_statusBatteryOutline.centerYAnchor],
        [_statusBatteryNub.widthAnchor constraintEqualToConstant:2],
        [_statusBatteryNub.heightAnchor constraintEqualToConstant:5],

        _bottomBarLeadingConstraint,
        _bottomBarTrailingConstraint,
        _bottomBarBottomConstraint,
        _bottomBarHeightConstraint,

        [_bottomProgressRow.topAnchor constraintEqualToAnchor:_bottomBar.topAnchor],
        [_bottomProgressRow.leadingAnchor constraintEqualToAnchor:_bottomBar.leadingAnchor],
        [_bottomProgressRow.trailingAnchor constraintEqualToAnchor:_bottomBar.trailingAnchor],
        [_bottomProgressRow.heightAnchor constraintEqualToConstant:28],

        [_currentTimeLabel.leadingAnchor constraintEqualToAnchor:_bottomProgressRow.leadingAnchor],
        [_currentTimeLabel.centerYAnchor constraintEqualToAnchor:_bottomProgressRow.centerYAnchor],

        _scrubberLeadingConstraint,
        _scrubberTrailingConstraint,
        [_scrubber.centerYAnchor constraintEqualToAnchor:_bottomProgressRow.centerYAnchor],
        [_scrubber.heightAnchor constraintEqualToConstant:28],

        [_durationLabel.trailingAnchor constraintEqualToAnchor:_bottomProgressRow.trailingAnchor],
        [_durationLabel.centerYAnchor constraintEqualToAnchor:_bottomProgressRow.centerYAnchor],

        [_bottomActionRow.topAnchor constraintEqualToAnchor:_bottomProgressRow.bottomAnchor constant:2],
        [_bottomActionRow.leadingAnchor constraintEqualToAnchor:_bottomBar.leadingAnchor],
        [_bottomActionRow.trailingAnchor constraintEqualToAnchor:_bottomBar.trailingAnchor],
        [_bottomActionRow.bottomAnchor constraintEqualToAnchor:_bottomBar.bottomAnchor],

        [_bottomLeftStack.leadingAnchor constraintEqualToAnchor:_bottomActionRow.leadingAnchor],
        [_bottomLeftStack.centerYAnchor constraintEqualToAnchor:_bottomActionRow.centerYAnchor],
        [_bottomLeftStack.heightAnchor constraintEqualToConstant:40],

        [_bottomRightStack.trailingAnchor constraintEqualToAnchor:_bottomActionRow.trailingAnchor],
        [_bottomRightStack.centerYAnchor constraintEqualToAnchor:_bottomActionRow.centerYAnchor],
        [_bottomRightStack.heightAnchor constraintEqualToConstant:40],
        [_bottomRightStack.leadingAnchor constraintGreaterThanOrEqualToAnchor:_bottomLeftStack.trailingAnchor constant:6],

        _playPauseWidthConstraint,
        [_playPauseButton.heightAnchor constraintEqualToConstant:40],
        [_danmakuButton.heightAnchor constraintEqualToConstant:40],
        [_danmakuSettingsButton.widthAnchor constraintEqualToConstant:32],
        [_danmakuSettingsButton.heightAnchor constraintEqualToConstant:40],

        [_partButton.heightAnchor constraintEqualToConstant:40],
        [_subtitleButton.heightAnchor constraintEqualToConstant:40],
        [_speedButton.heightAnchor constraintEqualToConstant:40],
        [_qualityButton.heightAnchor constraintEqualToConstant:40],
        _fullscreenRightWidthConstraint,
        [_fullscreenRightButton.heightAnchor constraintEqualToConstant:40],
        _commentWidthConstraint,
        [_commentButton.heightAnchor constraintEqualToConstant:40],
    ]];
    [self updateBottomBarLayoutForCompact:NO];
    _resumeButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _resumeButton.translatesAutoresizingMaskIntoConstraints = NO;
    _resumeButton.hidden = YES;
    _resumeButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleMicro];
    _resumeButton.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    _resumeButton.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
    _resumeButton.backgroundColor = [[[BNTheme sharedTheme] color:BNColorRoleOverlay] colorWithAlphaComponent:0.92];
    [_resumeButton setTitleColor:[[BNTheme sharedTheme] color:BNColorRoleOnMedia] forState:UIControlStateNormal];
    [_resumeButton addTarget:self action:@selector(resumeHintTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_resumeButton];
    [NSLayoutConstraint activateConstraints:@[
        [_resumeButton.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14],
        [_resumeButton.bottomAnchor constraintEqualToAnchor:_bottomBar.topAnchor constant:-10],
        [_resumeButton.heightAnchor constraintEqualToConstant:32],
    ]];
    [self updatePlayPauseImage];
    [self updateFullscreenImage];
}

- (UILabel *)timeLabel {
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = [[BNTheme sharedTheme] monospacedFont:BNTextRoleMeta];
    label.textColor = UIColor.whiteColor;
    label.textAlignment = NSTextAlignmentCenter;
    return label;
}

- (UIImage *)scrubberThumb {
    CGSize size = CGSizeMake(14, 14);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(context, UIColor.whiteColor.CGColor);
    CGContextFillEllipseInRect(context, CGRectMake(0, 0, size.width, size.height));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (UIImage *)transparentTrackImage {
    CGSize size = CGSizeMake(4, 3);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image resizableImageWithCapInsets:UIEdgeInsetsMake(0, 1, 0, 1)];
}

- (CGFloat)subtitleBottomInsetForControlsVisible:(BOOL)controlsVisible fullscreen:(BOOL)fullscreen {
    if (controlsVisible) return self.compactBottomBar ? 82.0 : 88.0;
    return fullscreen ? 20.0 : 14.0;
}

- (void)syncPartButtonConstraints {
    BOOL showParts = self.parts.count > 1;
    BNPlayerSetStackHidden(self.partButton, !showParts);
}

- (void)syncControlsLayoutForCompact:(BOOL)compact fullscreen:(BOOL)fullscreen {
    if (self.hasAppliedBottomBarLayout
        && compact == self.compactBottomBar
        && fullscreen == self.appliedFullscreenControlsLayout) {
        return;
    }
    self.hasAppliedBottomBarLayout = YES;
    self.compactBottomBar = compact;
    self.appliedFullscreenControlsLayout = fullscreen;

    [NSLayoutConstraint deactivateConstraints:self.fullscreenFloatingConstraints];
    if (fullscreen) {
        [NSLayoutConstraint activateConstraints:self.fullscreenFloatingConstraints];
    }
    BNPlayerSetStackHidden(self.fullscreenButton, !fullscreen);
    BNPlayerSetStackHidden(self.commentButton, !fullscreen);
    BNPlayerSetStackHidden(self.fullscreenRightButton, fullscreen);
    BNPlayerSetStackHidden(self.danmakuSettingsButton, compact);

    BNTheme *theme = [BNTheme sharedTheme];
    UIFont *ctrlFont = [theme font:(compact ? BNTextRolePlayerControlCompact : BNTextRolePlayerControl)];
    for (UIButton *btn in @[self.danmakuButton, self.partButton, self.subtitleButton, self.speedButton, self.qualityButton]) {
        btn.titleLabel.font = ctrlFont;
    }
    UIEdgeInsets btnInsets = compact ? UIEdgeInsetsMake(0, 4, 0, 4) : UIEdgeInsetsMake(0, 6, 0, 6);
    self.partButton.contentEdgeInsets = btnInsets;
    self.subtitleButton.contentEdgeInsets = btnInsets;
    self.speedButton.contentEdgeInsets = btnInsets;
    self.qualityButton.contentEdgeInsets = btnInsets;
    self.danmakuButton.contentEdgeInsets = compact ? UIEdgeInsetsMake(0, 4, 0, 6) : UIEdgeInsetsMake(0, 6, 0, 8);

    self.bottomLeftStack.spacing = compact ? 4.0 : 8.0;
    self.bottomRightStack.spacing = compact ? 6.0 : 12.0;
    self.scrubberLeadingConstraint.constant = compact ? 6.0 : 8.0;
    self.scrubberTrailingConstraint.constant = compact ? -6.0 : -8.0;
    self.playPauseWidthConstraint.constant = compact ? 30.0 : 36.0;
    self.fullscreenRightWidthConstraint.constant = compact ? 32.0 : 36.0;
    self.commentWidthConstraint.constant = compact ? 34.0 : 38.0;

    CGFloat effectiveRight = fullscreen ? self.fullscreenControlsRightInset : 0.0;
    self.bottomBarLeadingConstraint.constant = compact ? 10.0 : (fullscreen ? 16.0 : 14.0);
    self.bottomBarTrailingConstraint.constant = -(compact ? 10.0 : (fullscreen ? 16.0 : 14.0)) - effectiveRight;
    self.bottomBarBottomConstraint.constant = compact ? -4.0 : -6.0;
    self.bottomBarHeightConstraint.constant = 70.0;
    self.fullscreenFloatingTrailingConstraint.constant = -16.0 - effectiveRight;
    self.moreButtonTrailingConstraint.constant = -8.0 - effectiveRight;
    self.morePanelTrailingConstraint.constant = -10.0 - effectiveRight;
    self.qualityPanelTrailingConstraint.constant = -8.0 - effectiveRight;
    self.speedPanelTrailingConstraint.constant = -8.0 - effectiveRight;

    [self syncPartButtonConstraints];
    [self.subtitleView setBottomInset:[self subtitleBottomInsetForControlsVisible:self.controlsVisible fullscreen:fullscreen]
                             animated:NO];
    if (CGRectGetWidth(self.bounds) > 0) {
        [self.controlsView layoutIfNeeded];
    }
    [self updateFullscreenButtonAppearance];
}

- (void)setFullscreenControlsRightInset:(CGFloat)fullscreenControlsRightInset {
    CGFloat clamped = MAX(0.0, fullscreenControlsRightInset);
    if (fabs(_fullscreenControlsRightInset - clamped) < 0.5) return;
    _fullscreenControlsRightInset = clamped;
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat effectiveRight = self.fullscreen ? clamped : 0.0;
    BOOL compact = (width > 0) ? ((width - effectiveRight) < 480.0) : self.compactBottomBar;
    self.hasAppliedBottomBarLayout = NO;
    [self syncControlsLayoutForCompact:compact fullscreen:self.fullscreen];
#if BN_AUTOMATION
    if (self.fullscreen && clamped > 0 && [BNAutomationValue(@"BN_FULLSCREEN_COMMENTS") isEqualToString:@"1"] && self.errorPanel.hidden) {
        [self showControls:YES animated:NO];
    }
#endif
}

- (void)updateFullscreenButtonAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    if (self.fullscreen) {
        self.fullscreenButton.backgroundColor = [theme color:BNColorRoleOverlay];
        self.fullscreenButton.layer.cornerRadius = CGRectGetHeight(self.fullscreenButton.bounds) * 0.5;
    } else {
        CGFloat zeroRadius = 0.0;
        self.fullscreenButton.backgroundColor = UIColor.clearColor;
        self.fullscreenButton.layer.cornerRadius = zeroRadius;
    }
    self.fullscreenButton.tintColor = UIColor.whiteColor;
}

- (void)updateBottomBarLayoutForCompact:(BOOL)compact {
    [self syncControlsLayoutForCompact:compact fullscreen:self.fullscreen];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    if (width > 0) {
        CGFloat effectiveRight = self.fullscreen ? self.fullscreenControlsRightInset : 0.0;
        [self syncControlsLayoutForCompact:((width - effectiveRight) < 480.0) fullscreen:self.fullscreen];
    }
    _topGradientView.frame = CGRectMake(0, 0, CGRectGetWidth(self.bounds), 76);
    _bottomGradientView.frame = CGRectMake(0, MAX(0, CGRectGetHeight(self.bounds) - 136), CGRectGetWidth(self.bounds), 136);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _bufferView.layer.cornerRadius = CGRectGetHeight(_bufferView.bounds) / 2.0;
    _moreButtonPill.layer.cornerRadius = CGRectGetHeight(_moreButtonPill.bounds) * 0.5;
    _statusPillView.layer.cornerRadius = _statusPillView.bounds.size.height * 0.5;
    _switchStatusView.layer.cornerRadius = CGRectGetHeight(_switchStatusView.bounds) / 2.0;
    _resumeButton.layer.cornerRadius = CGRectGetHeight(_resumeButton.bounds) / 2.0;
    if (self.fullscreen) {
        _fullscreenButton.layer.cornerRadius = CGRectGetHeight(_fullscreenButton.bounds) * 0.5;
    }
    [CATransaction commit];
    CGSize size = self.bounds.size;
    CGFloat danmakuTop = self.fullscreen ? 0.0 : 48.0;
    CGRect targetDanmakuFrame = CGRectMake(0.0, danmakuTop, size.width, MAX(0.0, size.height - danmakuTop));
    if (!CGRectEqualToRect(_danmakuView.frame, targetDanmakuFrame)) {
        _danmakuView.frame = targetDanmakuFrame;
        [_danmakuView layoutDidChange];
    }
    CGFloat miniHeight = 2.0;
    _miniProgressTrack.frame = CGRectMake(0.0, MAX(0.0, size.height - miniHeight), size.width, miniHeight);
    _miniProgressFill.frame = CGRectMake(0.0, 0.0, size.width * MAX(0.0, MIN(1.0, self.miniProgressFraction)), miniHeight);
    [self updateMiniProgressVisibilityAnimated:NO];
    if (self.panelsBuilt) {
        CGFloat panelRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
        for (UIView *glassPanel in @[self.morePanel, self.qualityPanel, self.speedPanel]) {
            glassPanel.layer.shadowPath = (!glassPanel.hidden && !CGRectIsEmpty(glassPanel.bounds))
                ? [UIBezierPath bezierPathWithRoundedRect:glassPanel.bounds cornerRadius:panelRadius].CGPath
                : NULL;
        }
    }
    [self updatePanelScrollHeights];
    [self layoutGestureFeedback];
    [self clampMediaInfoOffset];
}

- (void)layoutGestureFeedback {
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);
    if (width <= 0 || height <= 0) return;

    CGFloat barWidth = 6.0;
    CGFloat barHeight = self.fullscreen ? 132.0 : MIN(104.0, MAX(68.0, height - 116.0));
    CGFloat edgeInset = self.fullscreen ? 84.0 : 28.0;
    CGFloat x = self.panLeft ? edgeInset : (width - edgeInset - barWidth);
    CGFloat y = floor((height - barHeight) * 0.5);
    _gestureSideView.frame = CGRectMake(x, y, barWidth, barHeight);
    _gestureSideTrack.frame = _gestureSideView.bounds;
    CGFloat pillRadius = barWidth * 0.5;
    _gestureSideTrack.layer.cornerRadius = pillRadius;
    _gestureSideFill.layer.cornerRadius = pillRadius;
    _gestureSideView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_gestureSideView.bounds cornerRadius:pillRadius].CGPath;
    CGFloat fillH = round(barHeight * MAX(0.0, MIN(1.0, self.gestureSideProgress)));
    _gestureSideFill.frame = CGRectMake(0.0, barHeight - fillH, barWidth, fillH);

    _seekScrimView.frame = self.bounds;

    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat targetW = self.fullscreen ? 224.0 : 176.0;
    CGFloat maxImgH = self.fullscreen ? MAX(68.0, height - 156.0) : MAX(60.0, height - 124.0);
    CGFloat timeGap = self.fullscreen ? 12.0 : 8.0;
    CGFloat timeH = self.fullscreen ? 28.0 : 24.0;
    CGFloat bottomReserve = self.fullscreen ? 52.0 : 44.0;

    CGFloat imgW = MIN(targetW, MAX(112.0, width - (self.fullscreen ? 48.0 : 32.0)));
    CGFloat imgH = round(imgW * 9.0 / 16.0);
    if (imgH > maxImgH) {
        imgH = maxImgH;
        imgW = round(imgH * 16.0 / 9.0);
    }

    CGFloat thumbRadius = [theme radius:BNRadiusControl];
    BOOL showThumb = (self.seekPreviewActive &&
                      self.seekPreviewImageView.image != nil &&
                      !self.seekPreviewImageView.hidden);
    if (showThumb) {
        CGFloat hudW = MAX(imgW, 180.0);
        CGFloat hudH = imgH + timeGap + timeH;
        CGFloat hudX = floor((width - hudW) * 0.5);
        CGFloat hudY = MAX(16.0, floor((height - bottomReserve - hudH) * 0.48));
        _seekHUD.frame = CGRectMake(hudX, hudY, hudW, hudH);
        _seekPreviewContainer.hidden = NO;
        _seekPreviewContainer.frame = CGRectMake(floor((hudW - imgW) * 0.5), 0.0, imgW, imgH);
        _seekPreviewImageView.frame = _seekPreviewContainer.bounds;
        _seekPreviewImageView.layer.cornerRadius = thumbRadius;
        _seekPreviewContainer.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_seekPreviewContainer.bounds cornerRadius:thumbRadius].CGPath;
        _seekTimeLabel.frame = CGRectMake(0.0, imgH + timeGap, hudW, timeH);
    } else {
        CGFloat hudW = MIN(MAX(160.0, width - 32.0), 220.0);
        CGFloat hudH = timeH;
        CGFloat hudX = floor((width - hudW) * 0.5);
        CGFloat hudY = MAX(16.0, floor((height - bottomReserve - hudH) * 0.48));
        _seekHUD.frame = CGRectMake(hudX, hudY, hudW, hudH);
        _seekPreviewContainer.hidden = YES;
        _seekPreviewContainer.layer.shadowPath = NULL;
        _seekTimeLabel.frame = _seekHUD.bounds;
    }

    CGFloat longWidth = 92.0;
    CGFloat longHeight = 30.0;
    _longPressHUD.frame = CGRectMake(floor((width - longWidth) * 0.5), 14.0, longWidth, longHeight);
    _longPressHUD.layer.cornerRadius = floor(longHeight * 0.5);
    _longPressChevronContainer.frame = CGRectMake(12.0, floor((longHeight - 10.0) * 0.5), 22.0, 10.0);
    _longPressLabel.frame = CGRectMake(38.0, 0.0, longWidth - 48.0, longHeight);
}

- (CGFloat)restCornerRadius {
    CGFloat zeroRadius = 0.0;
    return (self.fullscreen || self.edgeToEdge) ? zeroRadius : [[BNTheme sharedTheme] radius:BNRadiusSurface];
}

- (void)setEdgeToEdge:(BOOL)edgeToEdge {
    if (_edgeToEdge == edgeToEdge) return;
    _edgeToEdge = edgeToEdge;
    self.layer.cornerRadius = [self restCornerRadius];
}

- (void)applyTheme {
    self.backgroundColor = UIColor.blackColor;
    BNTheme *theme = [BNTheme sharedTheme];
    self.layer.cornerRadius = [self restCornerRadius];
    self.scrubber.minimumTrackTintColor = [theme color:BNColorRoleAccent];
    self.scrubber.maximumTrackTintColor = UIColor.clearColor;
    [self.scrubber setMaximumTrackImage:[self transparentTrackImage] forState:UIControlStateNormal];
    self.miniProgressFill.backgroundColor = [theme color:BNColorRoleAccent];
    [self.danmakuSettingsButton setImage:[theme iconNamed:@"sliders" size:20 filled:NO] forState:UIControlStateNormal];
    self.danmakuSettingsButton.tintColor = [UIColor colorWithWhite:1.0 alpha:0.90];
    self.qualityButton.backgroundColor = UIColor.clearColor;
    [self.qualityButton setTitleColor:[theme color:BNColorRoleOnMedia] forState:UIControlStateNormal];
    self.topBackButton.tintColor = [theme color:BNColorRoleOnMedia];
    self.topTitleLabel.textColor = [theme color:BNColorRoleOnMedia];
    self.playPauseButton.tintColor = [theme color:BNColorRoleOnMedia];
    self.moreButton.tintColor = [theme color:BNColorRoleOnMedia];
    self.statusTimeLabel.textColor = [theme color:BNColorRoleOnMedia];
    [self updateStatusTimeAndBattery];
    if (self.panelsBuilt) {
        for (UIView *panel in @[self.partsPanel, self.subtitlePanel]) {
            panel.backgroundColor = [theme color:BNColorRoleBackgroundElevated];
            panel.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
            panel.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
        }
        [self applyThemeToGlassMenus];
        [self applyThemeToMorePanel];
    }
    self.switchStatusView.backgroundColor = [theme color:BNColorRoleMediaScrim];
    self.switchStatusLabel.textColor = [theme color:BNColorRoleOnMedia];
    [self updateFullscreenButtonAppearance];
    self.gestureSideView.backgroundColor = UIColor.clearColor;
    self.gestureSideFill.backgroundColor = [theme color:BNColorRoleOnMedia];
    self.seekScrimView.gradientLayer.colors = @[
        (id)[UIColor colorWithWhite:0.0 alpha:0.20].CGColor,
        (id)[UIColor colorWithWhite:0.0 alpha:0.38].CGColor,
        (id)[UIColor colorWithWhite:0.0 alpha:0.58].CGColor,
    ];
    self.seekHUD.backgroundColor = UIColor.clearColor;
    self.seekPreviewImageView.layer.cornerRadius = [theme radius:BNRadiusControl];
    self.seekPreviewImageView.layer.borderColor = [[[theme color:BNColorRoleOnMedia] colorWithAlphaComponent:0.90] CGColor];
    self.longPressHUD.backgroundColor = [[theme color:BNColorRoleOverlay] colorWithAlphaComponent:0.78];
    UIColor *onMedia = [theme color:BNColorRoleOnMedia];
    self.longPressLabel.textColor = onMedia;
    for (CAShapeLayer *chevron in self.longPressChevronLayers) {
        chevron.fillColor = onMedia.CGColor;
    }
    self.mediaInfoView.backgroundColor = [[theme color:BNColorRoleOverlay] colorWithAlphaComponent:0.92];
    self.mediaInfoTitleLabel.textColor = [theme color:BNColorRoleOnMedia];
    self.mediaInfoTextLabel.textColor = [theme color:BNColorRoleOnMedia];
    self.resumeButton.backgroundColor = [[theme color:BNColorRoleOverlay] colorWithAlphaComponent:0.92];
    [self.resumeButton setTitleColor:[theme color:BNColorRoleOnMedia] forState:UIControlStateNormal];
    [self.partButton setTitleColor:[theme color:BNColorRoleOnMedia] forState:UIControlStateNormal];
    [self.subtitleView applyTheme];
    [self updateQualityButton];
    [self updatePlayPauseImage];
    [self updateFullscreenImage];
    [self updateUtilityButtons];
}

#pragma mark - Loading / play URL

- (void)setPosterURL:(NSString *)url {
    if (!url.length || self.firstFrameRendered) return;
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    UIImage *cached = [loader cachedImageAtURL:url targetWidth:240]
        ?: [loader cachedImageAtURL:url targetWidth:520]
        ?: [loader cachedImageAtURL:url targetWidth:900];
    if (cached) {
        self.posterImageView.image = cached;
    }
    __weak typeof(self) weakSelf = self;
    [loader loadImageAtURL:url targetWidth:900 completion:^(UIImage *image) {
        if (image && !weakSelf.firstFrameRendered) weakSelf.posterImageView.image = image;
    }];
}

- (void)beginLoading {
    NSInteger saved = [[NSUserDefaults standardUserDefaults] integerForKey:BNPreferredQualityKey];
    [self beginLoadingWithQuality:(saved >= 64 ? saved : 64)];
}

- (void)beginLoadingWithQuality:(NSInteger)quality {
    [self cancelLoadWatchdog];
    [self stopAllServers];
    [self stopCurrentItem];
    [self configureAudioSessionForMoviePlayback];
    if (self.playerHandle) {
        bili_player_begin_load(self.playerHandle, (int32_t)quality);
    }
    self.loadGeneration += 1;
    self.requestedLoadQuality = quality;
    self.attemptedPlayURLFallback = NO;
    self.lastPlayURLHadDashField = NO;
    self.itemReady = NO;
    self.layerReady = self.playerLayer.isReadyForDisplay;
    self.firstFrameRendered = NO;
    self.lastDisplayedSecond = -1;
    self.lastPreviewFrameIndex = NSNotFound;
    self.seekPreviewActive = NO;
    self.seekFromScrubber = NO;
    self.currentLoudness = nil;
    self.pendingLoudness = nil;
    self.currentStreamStats = nil;
    self.pendingStreamStats = nil;
    self.audioProcessor = nil;
    self.pendingAudioProcessor = nil;
    self.loudnessAppliedOnItem = NO;
    self.audioTapSkipped = NO;
    self.loudnessFallbackGeneration += 1;
    [self setEffectivePlayerVolume:1.0f];
    self.subtitleGeneration += 1;
    self.subtitleTracks = @[];
    self.subtitleNeedLogin = NO;
    self.subtitleLoading = YES;
    self.activeSubtitleId = @"";
    self.activeSubtitleURL = @"";
    [self.subtitleView clear];
    self.videoshotGeneration += 1;
    self.videoshotImages = @[];
    self.videoshotIndex = @[];
    self.videoshotCols = 10;
    self.videoshotRows = 10;
    [self.videoshotFetchingURLs removeAllObjects];
    self.seekFeedbackToken += 1;
    self.seekScrimView.hidden = YES;
    self.seekScrimView.alpha = 0;
    self.seekHUD.hidden = YES;
    self.seekHUD.alpha = 0;
    self.seekPreviewContainer.hidden = YES;
    self.seekPreviewImageView.image = nil;
    self.seekPreviewImageView.hidden = YES;
    self.seekTimeLabel.attributedText = nil;
    self.mediaInfoActive = NO;
    self.longPressOpenedMediaInfo = NO;
    self.mediaInfoRefreshGeneration += 1;
    self.mediaInfoView.hidden = YES;
    self.mediaInfoView.alpha = 0;
    [self updateUtilityButtons];
    self.playRequested = NO;
    self.phaseLoggedPlaying = NO;
    self.durationSeconds = 0;
    self.loadStartedAt = [[NSDate date] timeIntervalSince1970];
    self.posterImageView.hidden = NO;
    self.loadingView.hidden = NO;
    self.errorPanel.hidden = YES;
    self.bufferView.hidden = YES;
    self.topGradientView.alpha = 0;
    self.bottomGradientView.alpha = 0;
    self.controlsView.alpha = 0;
    self.controlsView.userInteractionEnabled = NO;
    self.controlsVisible = NO;
    if (self.controlsVisibilityChangedHandler) self.controlsVisibilityChangedHandler(NO, NO);
    self.scrubber.value = 0;
    self.scrubber.bufferedFraction = 0.0;
    self.lastLoggedBufferFraction = -1.0;
    self.stallLastMediaSeconds = -1.0;
    self.stallFreezeStartWall = 0.0;
    self.stallRecoveryAttempts = 0;
    [self cancelPendingBufferingStart];
    self.lastAdvancingMediaSeconds = -1.0;
    self.scrubber.enabled = NO;
    self.currentTimeLabel.text = @"00:00";
    self.durationLabel.text = @"00:00";
    self.currentQuality = 0;
    self.currentQualityLabel = @"";
    self.availableQualities = @[];
    [self updateQualityButton];
    [self hideAllPanelsAnimated:NO];
    [self hideSwitchStatus];
    [self.loadingSpinner startAnimating];
    [self scheduleLoadWatchdog];
    BNTrace(@"player begin_load qn=%ld", (long)quality);
}

- (BOOL)retryAlternatePlayURLWithDASH:(BOOL)useDASH quality:(NSInteger)quality {
    if (self.attemptedPlayURLFallback || self.tearingDown || !self.currentBvid.length || self.currentCid <= 0) {
        return NO;
    }
    self.attemptedPlayURLFallback = YES;
    NSInteger generation = self.loadGeneration;
    NSInteger targetQN = useDASH ? MAX(quality, 64) : 64;
    if (self.playerHandle) {
        bili_player_begin_load(self.playerHandle, (int32_t)targetQN);
    }
    BNTrace(@"player fallback_playurl use_dash=%d qn=%ld bvid=%@ cid=%lld",
            useDASH ? 1 : 0, (long)targetQN, self.currentBvid, self.currentCid);
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchPlayURLForBvid:self.currentBvid
                                                 cid:self.currentCid
                                             quality:targetQN
                                             useDASH:useDASH
                                          completion:^(NSString *body, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown || generation != self.loadGeneration) return;
        if (error || !body.length) {
            NSInteger code = error.code == NSURLErrorTimedOut ? BiliPlayerErrorTimeout : BiliPlayerErrorNetwork;
            [self failWithMessage:(error.localizedDescription ?: [self messageForError:code]) errorCode:code];
            return;
        }
        [self loadPlayURLJSON:body];
    }];
    return YES;
}

- (void)loadPlayURLJSON:(NSString *)json {
    if (!json.length || !self.playerHandle) {
        [self failWithMessage:@"视频地址获取失败，请重试" errorCode:BiliPlayerErrorNetwork];
        return;
    }
    BOOL hasDashField = [json rangeOfString:@"\"dash\"\\s*:" options:NSRegularExpressionSearch].location != NSNotFound;
    self.lastPlayURLHadDashField = hasDashField;
    int result = bili_player_load_playurl(self.playerHandle, json.UTF8String);
    NSDictionary *snapshot = [self playerSnapshot];
    if (result != 0) {
        NSInteger code = [snapshot[@"error"] integerValue];
        if (code == BiliPlayerErrorUnsupported && !self.attemptedPlayURLFallback) {
            if ([self retryAlternatePlayURLWithDASH:!hasDashField quality:self.requestedLoadQuality]) {
                return;
            }
        }
        [self presentError:[self messageForError:code] code:code];
        return;
    }
    NSDictionary *selection = [snapshot[@"selection"] isKindOfClass:NSDictionary.class] ? snapshot[@"selection"] : nil;
    if (!selection) {
        [self failWithMessage:@"视频地址无效" errorCode:BiliPlayerErrorUnavailable];
        return;
    }
    BNStartupMark(@"dash_parsed");
    if ([selection[@"media_type"] isEqualToString:@"dash"]) {
        [self loadDASHIndexesForSelection:selection];
    } else {
        [self attachProgressiveSelection:selection];
    }
}

- (void)applySilentAutomationGuardIfNeeded {
#if BN_AUTOMATION
    if ([BNAutomationValue(@"BN_MUTE_AUDIO") isEqualToString:@"1"]) {
        _player.muted = YES;
        _player.volume = 0.0f;
        BNTrace(@"player silent_guard muted=1 vol=%.2f", _player.volume);
    }
#endif
}

- (void)setEffectivePlayerVolume:(float)volume {
#if BN_AUTOMATION
    if ([BNAutomationValue(@"BN_MUTE_AUDIO") isEqualToString:@"1"]) {
        self.player.muted = YES;
        self.player.volume = 0.0f;
        return;
    }
#endif
    self.player.volume = volume;
}

- (void)configureAudioSessionForMoviePlayback {
#if BN_AUTOMATION
    BOOL bench2x = [BNAutomationValue(@"BN_AUTOTEST_2X_BENCH") isEqualToString:@"1"];
    if ([BNAutomationValue(@"BN_MUTE_AUDIO") isEqualToString:@"1"]) {
        [self applySilentAutomationGuardIfNeeded];
        if (!bench2x) {
            return;
        }
    }
#endif
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayback error:nil];
    if (![session.mode isEqualToString:AVAudioSessionModeDefault]) {
        [session setMode:AVAudioSessionModeDefault error:nil];
    }
    [session setPreferredIOBufferDuration:0.0058 error:nil];
    [session setActive:YES error:nil];
#if BN_AUTOMATION
    [self applySilentAutomationGuardIfNeeded];
#endif
}

- (float)fallbackVolumeForProcessor:(nullable BNAudioLoudnessProcessor *)processor mode:(BNVolumeBalanceMode)mode {
    if (!processor || mode == BNVolumeBalanceModeOff || !processor->_loudnessValid) return 1.0f;
    double gdb = [processor targetGainDBForMode:mode];
    if (gdb >= -0.5) return 1.0f;
    float floorVol = (mode == BNVolumeBalanceModeHighDynamic) ? 0.40f : 0.35f;
    float vol = powf(10.0f, (float)gdb / 20.0f);
    return MAX(floorVol, MIN(1.0f, vol));
}

- (void)applyCurrentVolumeBalanceMode {
    BNVolumeBalanceMode mode = BNLoadVolumeBalanceMode();
    self.volumeBalanceMode = mode;
    if (self.audioProcessor) {
        [self.audioProcessor setMode:mode];
    }
    if (mode == BNVolumeBalanceModeOff) {
        self.loudnessFallbackGeneration += 1;
        if (self.item) self.item.audioMix = nil;
        [self setEffectivePlayerVolume:1.0f];
    } else if (self.item) {
        if (self.audioTapSkipped) {
            self.item.audioMix = nil;
            [self setEffectivePlayerVolume:[self fallbackVolumeForProcessor:self.audioProcessor mode:mode]];
        } else if (!self.item.audioMix && self.item.status == AVPlayerItemStatusReadyToPlay) {
            self.loudnessAppliedOnItem = NO;
            [self configureAudioLoudnessForItem:self.item processor:self.audioProcessor];
        }
    }
    [self refreshAudioPanel];
    [self updateUtilityButtons];
    [self refreshMediaInfoContentIfVisible];
    BNTrace(@"player audio_mode=%@ tap_skipped=%d vol=%.2f",
            BNVolumeBalanceModeKeyString(mode), self.audioTapSkipped ? 1 : 0, self.player.volume);
}

- (void)volumeBalanceDidChangeNotification:(NSNotification *)note {
    (void)note;
    if (self.tearingDown) return;
    BNVolumeBalanceMode latest = BNLoadVolumeBalanceMode();
    if (latest == self.volumeBalanceMode) return;
    [self applyCurrentVolumeBalanceMode];
}

- (void)configureAudioLoudnessForItem:(nullable AVPlayerItem *)item
                            processor:(nullable BNAudioLoudnessProcessor *)processor {
    if (!item || item != self.item || !processor || self.loudnessAppliedOnItem || self.tearingDown) return;
    BNVolumeBalanceMode mode = self.volumeBalanceMode;
    [processor setMode:mode];
    if (mode == BNVolumeBalanceModeOff) {
        self.loudnessAppliedOnItem = YES;
        self.audioTapSkipped = NO;
        item.audioMix = nil;
        [self setEffectivePlayerVolume:1.0f];
        BNTrace(@"player audio_loudness mode=off");
        return;
    }
    AVAssetTrack *audioTrack = nil;
    for (AVPlayerItemTrack *itemTrack in item.tracks) {
        AVAssetTrack *candidate = itemTrack.assetTrack;
        if ([candidate.mediaType isEqualToString:AVMediaTypeAudio]) {
            audioTrack = candidate;
            break;
        }
    }
    if (!audioTrack && [item.asset statusOfValueForKey:@"tracks" error:nil] == AVKeyValueStatusLoaded) {
        audioTrack = [item.asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
    }
    if (!audioTrack && item.status != AVPlayerItemStatusReadyToPlay) return;
    if (!audioTrack && self.currentStreamStats[@"has_audio"] && ![self.currentStreamStats[@"has_audio"] boolValue]) {
        self.loudnessAppliedOnItem = YES;
        self.audioTapSkipped = NO;
        item.audioMix = nil;
        [self setEffectivePlayerVolume:1.0f];
        BNTrace(@"player audio_loudness silent_track=1");
        return;
    }
    self.loudnessAppliedOnItem = YES;

    AVAudioMix *mix = audioTrack ? [processor buildAudioMixForTrack:audioTrack pitchAlgorithm:AVAudioTimePitchAlgorithmLowQualityZeroLatency] : nil;
    if (mix) {
        item.audioMix = mix;
        [self setEffectivePlayerVolume:1.0f];
    } else {
        self.audioTapSkipped = YES;
        [self setEffectivePlayerVolume:[self fallbackVolumeForProcessor:processor mode:mode]];
    }

    self.loudnessFallbackGeneration += 1;
    NSInteger gen = self.loudnessFallbackGeneration;
    BOOL tapAttached = (mix != nil);
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown || gen != self.loudnessFallbackGeneration || item != self.item) return;
        BOOL prepared = [processor tapPrepared];
        BOOL processed = [processor tapProcessed];
        if (tapAttached && !processed) {
            self.audioTapSkipped = YES;
            item.audioMix = nil;
            [self setEffectivePlayerVolume:[self fallbackVolumeForProcessor:processor mode:self.volumeBalanceMode]];
        }
        [self refreshAudioPanel];
        BNTrace(@"player audio_loudness mode=%@ valid=%d measured_i=%.2f gain_db=%.2f tap_attached=%d tap_prepared=%d tap_process=%d buffers=%llu player_vol=%.2f",
                BNVolumeBalanceModeKeyString(self.volumeBalanceMode),
                processor->_loudnessValid ? 1 : 0,
                processor->_measuredI,
                [processor targetGainDBForMode:self.volumeBalanceMode],
                tapAttached ? 1 : 0,
                prepared ? 1 : 0,
                processed ? 1 : 0,
                (unsigned long long)[processor bufferCount],
                self.player.volume);
    });
}

- (void)fetchDASHTrackIndexAndInit:(NSDictionary *)track
                        completion:(void (^)(NSData * _Nullable indexData, NSData * _Nullable initData, NSError * _Nullable error))completion {
    NSString *primary = [track[@"url"] isKindOfClass:NSString.class] ? track[@"url"] : @"";
    NSArray *backups = [track[@"backup_urls"] isKindOfClass:NSArray.class] ? track[@"backup_urls"] : @[];
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    if (primary.length) [candidates addObject:primary];
    for (id item in backups) {
        if ([item isKindOfClass:NSString.class] && [item length]) [candidates addObject:item];
    }
    long long initStart = [track[@"init_start"] longLongValue];
    long long initEnd = [track[@"init_end"] longLongValue];
    long long indexStart = [track[@"index_start"] longLongValue];
    long long indexEnd = [track[@"index_end"] longLongValue];

    // Coalesce contiguous 0..initEnd and initEnd+1..indexEnd into one Range RTT when compact.
    BOOL coalesce = (initStart == 0 && initEnd >= 0 && indexStart == initEnd + 1
                     && indexEnd >= indexStart && indexEnd < 131072);
    long long fetchStart = coalesce ? 0 : indexStart;
    long long fetchEnd = indexEnd;
    [[BNBiliClient sharedClient] fetchRangeFromURLs:candidates start:fetchStart end:fetchEnd completion:^(NSData *data, NSError *error) {
        if (error || !data.length) {
            if (completion) completion(nil, nil, error);
            return;
        }
        if (coalesce) {
            NSUInteger initLen = (NSUInteger)(initEnd + 1);
            NSUInteger idxOffset = (NSUInteger)indexStart;
            NSUInteger idxLen = (NSUInteger)(indexEnd - indexStart + 1);
            if (data.length >= idxOffset + idxLen) {
                NSData *initData = [data subdataWithRange:NSMakeRange(0, initLen)];
                NSData *indexData = [data subdataWithRange:NSMakeRange(idxOffset, idxLen)];
                if (completion) completion(indexData, initData, nil);
                return;
            }
            [[BNBiliClient sharedClient] fetchRangeFromURLs:candidates start:indexStart end:indexEnd completion:^(NSData *fallbackData, NSError *fallbackError) {
                if (completion) completion(fallbackData, nil, fallbackError);
            }];
            return;
        }
        if (completion) completion(data, nil, nil);
    }];
}

- (void)loadDASHIndexesForSelection:(NSDictionary *)selection {
    NSDictionary *dash = selection[@"dash"];
    NSDictionary *video = [dash isKindOfClass:NSDictionary.class] ? dash[@"video"] : nil;
    NSDictionary *audio = ([dash isKindOfClass:NSDictionary.class] && [dash[@"audio"] isKindOfClass:NSDictionary.class]) ? dash[@"audio"] : nil;
    if (![video isKindOfClass:NSDictionary.class]) {
        [self failWithMessage:@"视频资源不完整，请重试" errorCode:BiliPlayerErrorUnavailable];
        return;
    }
    BOOL hasAudio = ([audio[@"url"] isKindOfClass:NSString.class] && [audio[@"url"] length] > 0);
    NSInteger generation = self.loadGeneration;
    BNStartupMark(@"index_request");
    __block NSData *videoIndex = nil;
    __block NSData *audioIndex = nil;
    __block NSData *videoInit = nil;
    __block NSData *audioInit = nil;
    __block NSError *videoFailure = nil;
    __block NSError *audioFailure = nil;
    __block NSInteger remaining = hasAudio ? 2 : 1;
    __weak typeof(self) weakSelf = self;
    void (^finishIndex)(void) = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.loadGeneration) return;
        if (videoFailure || !videoIndex.length) {
            [self failWithMessage:@"视频索引读取失败，请重试" errorCode:BiliPlayerErrorNetwork];
            return;
        }
        if (hasAudio && (audioFailure || !audioIndex.length)) {
            [self failWithMessage:@"音频索引读取失败，请重试" errorCode:BiliPlayerErrorNetwork];
            return;
        }
        BNStartupMark(@"index_ready");
        const uint8_t *audioBytes = (hasAudio && audioIndex.length) ? (const uint8_t *)audioIndex.bytes : NULL;
        int32_t audioLen = (hasAudio && audioIndex.length) ? (int32_t)audioIndex.length : 0;
        int result = bili_player_set_dash_index(self.playerHandle,
                                                (const uint8_t *)videoIndex.bytes, (int32_t)videoIndex.length,
                                                audioBytes, audioLen);
        if (result != 0) {
            NSDictionary *snapshot = [self playerSnapshot];
            NSInteger code = [snapshot[@"error"] integerValue];
            [self presentError:[self messageForError:code] code:code];
            return;
        }
        char *rawSnapshot = bili_player_snapshot(self.playerHandle);
        NSData *capturedVideoIndex = videoIndex;
        NSData *capturedAudioIndex = audioIndex;
        NSData *capturedVideoInit = videoInit;
        NSData *capturedAudioInit = audioInit;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            CFTimeInterval prepStart = CACurrentMediaTime();
            NSError *snapError = nil;
            id snapshotObj = rawSnapshot ? BNCoreTakeJSON(rawSnapshot, &snapError) : nil;
            NSDictionary *snapshot = [snapshotObj isKindOfClass:NSDictionary.class] ? snapshotObj : @{};
            NSDictionary *ready = [snapshot[@"selection"] isKindOfClass:NSDictionary.class] ? snapshot[@"selection"] : nil;
            BNHLSAsset *hlsAsset = ready ? [BNHLSAsset assetFromSelection:ready] : nil;
            BNHLSProxyServer *preparedServer = nil;
            if (hlsAsset) {
                preparedServer = [BNHLSProxyServer new];
                [preparedServer preparePlaylistsForAsset:hlsAsset];
            }
            double prepMs = (CACurrentMediaTime() - prepStart) * 1000.0;
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || self.tearingDown || generation != self.loadGeneration) return;
                BNTrace(@"player dash_prep_ms=%.1f video_segs=%lu audio_segs=%lu",
                        prepMs,
                        (unsigned long)hlsAsset.videoSegments.count,
                        (unsigned long)hlsAsset.audioSegments.count);
                BNTrace(@"player dash_index video_bytes=%lu audio_bytes=%lu has_audio=%d seeded_init=%lu+%lu video_segments=%lu audio_segments=%lu",
                        (unsigned long)capturedVideoIndex.length, (unsigned long)capturedAudioIndex.length, hasAudio ? 1 : 0,
                        (unsigned long)capturedVideoInit.length, (unsigned long)capturedAudioInit.length,
                        (unsigned long)hlsAsset.videoSegments.count,
                        (unsigned long)hlsAsset.audioSegments.count);
                [self attachDASHSelection:ready
                                    asset:hlsAsset
                           preparedServer:preparedServer
                            videoInitData:capturedVideoInit
                            audioInitData:capturedAudioInit];
            });
        });
    };
    [self fetchDASHTrackIndexAndInit:video completion:^(NSData *indexData, NSData *initData, NSError *error) {
        BNTrace(@"player index video bytes=%lu init=%lu error=%@",
                (unsigned long)indexData.length, (unsigned long)initData.length, error.localizedDescription ?: @"");
        videoIndex = indexData;
        videoInit = initData;
        videoFailure = error;
        remaining -= 1;
        if (remaining == 0) finishIndex();
    }];
    if (hasAudio) {
        [self fetchDASHTrackIndexAndInit:audio completion:^(NSData *indexData, NSData *initData, NSError *error) {
            BNTrace(@"player index audio bytes=%lu init=%lu error=%@",
                    (unsigned long)indexData.length, (unsigned long)initData.length, error.localizedDescription ?: @"");
            audioIndex = indexData;
            audioInit = initData;
            audioFailure = error;
            remaining -= 1;
            if (remaining == 0) finishIndex();
        }];
    }
}

- (void)attachProgressiveSelection:(NSDictionary *)selection {
    NSArray *segments = [selection[@"segments"] isKindOfClass:NSArray.class] ? selection[@"segments"] : @[];
    NSString *fmt = [selection[@"format"] isKindOfClass:NSString.class] ? [selection[@"format"] lowercaseString] : @"";
    BOOL isFLV = [fmt containsString:@"flv"];
    if (segments.count != 1 || isFLV) {
        if (!self.attemptedPlayURLFallback
            && [self retryAlternatePlayURLWithDASH:!self.lastPlayURLHadDashField
                                           quality:(self.lastPlayURLHadDashField ? 64 : MAX(self.requestedLoadQuality, 64))]) {
            return;
        }
        // Do not silently truncate a multi-segment progressive or raw FLV response.
        [self failWithMessage:(segments.count != 1 ? @"该视频包含多个分段，当前版本暂不支持" : @"当前视频格式暂不支持")
                    errorCode:BiliPlayerErrorUnsupported];
        return;
    }
    NSDictionary *segment = segments.firstObject;
    NSString *urlString = [segment[@"url"] isKindOfClass:NSString.class] ? segment[@"url"] : @"";
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        [self failWithMessage:@"视频地址无效" errorCode:BiliPlayerErrorUnavailable];
        return;
    }
    [self updateSelectionMetadata:selection];
    BNTrace(@"player load media=progressive quality=%ld label=%@ duration_ms=%.0f segments=1 host=%@",
          (long)self.currentQuality, self.currentQualityLabel,
          self.durationSeconds * 1000.0, url.host);
    NSDictionary *headers = @{
        @"Referer": @"https://www.bilibili.com/",
        @"Origin": @"https://www.bilibili.com",
        @"User-Agent": @"Mozilla/5.0 (iPad; CPU OS 10_3_3 like Mac OS X) AppleWebKit/603.3.8 (KHTML, like Gecko) Mobile/14G60",
        @"Accept": @"video/mp4,video/*;q=0.9,*/*;q=0.8",
    };
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:@{BNURLAssetHTTPHeaderFieldsKey: headers}];
    [self installItem:[AVPlayerItem playerItemWithAsset:asset]];
}

- (void)attachDASHSelection:(NSDictionary *)selection
              videoInitData:(nullable NSData *)videoInitData
              audioInitData:(nullable NSData *)audioInitData {
    BNHLSAsset *asset = selection ? [BNHLSAsset assetFromSelection:selection] : nil;
    [self attachDASHSelection:selection asset:asset preparedServer:nil videoInitData:videoInitData audioInitData:audioInitData];
}

- (void)attachDASHSelection:(nullable NSDictionary *)selection
                      asset:(nullable BNHLSAsset *)asset
             preparedServer:(nullable BNHLSProxyServer *)preparedServer
              videoInitData:(nullable NSData *)videoInitData
              audioInitData:(nullable NSData *)audioInitData {
    if (!asset) {
        [self failWithMessage:@"视频资源不完整，请重试" errorCode:BiliPlayerErrorUnavailable];
        return;
    }
    BNHLSProxyServer *server = preparedServer ?: [BNHLSProxyServer new];
    NSError *error = nil;
    if (![server startWithAsset:asset session:[BNBiliClient sharedClient].cdnSession error:&error]) {
        [self failWithMessage:error.localizedDescription ?: @"视频流启动失败" errorCode:BiliPlayerErrorMedia];
        return;
    }
    if (videoInitData.length || audioInitData.length) {
        [server seedVideoInitData:videoInitData audioInitData:audioInitData];
    }
    self.hlsServer = server;
    BNStartupMark(@"hls_start");
    [self updateSelectionMetadata:selection];
    if ([BNAutomationValue(@"BN_QUALITY_PANEL_EARLY") isEqualToString:@"1"]) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf showQualityPanel];
        });
    }
    BNTrace(@"player load media=dash quality=%ld label=%@ duration_ms=%.0f segments=%lu+%lu codec=%@ fps=%@ size=%ldx%ld bandwidth=%lld audio=%@ source_bytes=%llu host=127.0.0.1",
          (long)self.currentQuality, self.currentQualityLabel, self.durationSeconds * 1000.0,
          (unsigned long)asset.videoSegments.count, (unsigned long)asset.audioSegments.count,
          asset.videoCodec, asset.frameRate ?: @"", (long)asset.width, (long)asset.height,
          asset.bandwidth, asset.audioCodec, asset.sourceBytes);
    NSURL *url = [NSURL URLWithString:server.masterURLString];
    AVURLAsset *avAsset = [AVURLAsset URLAssetWithURL:url options:nil];
    [self installItem:[AVPlayerItem playerItemWithAsset:avAsset]];
}

- (NSDictionary *)streamStatsFromSelection:(NSDictionary *)selection {
    NSString *mediaType = [selection[@"media_type"] isKindOfClass:NSString.class] ? selection[@"media_type"] : @"";
    NSDictionary *dash = [selection[@"dash"] isKindOfClass:NSDictionary.class] ? selection[@"dash"] : nil;
    NSDictionary *video = [dash[@"video"] isKindOfClass:NSDictionary.class] ? dash[@"video"] : nil;
    NSDictionary *audio = [dash[@"audio"] isKindOfClass:NSDictionary.class] ? dash[@"audio"] : nil;
    NSString *videoURL = [video[@"url"] isKindOfClass:NSString.class] ? video[@"url"] : @"";
    long long segSize = 0;
    if (!videoURL.length) {
        NSArray *segs = [selection[@"segments"] isKindOfClass:NSArray.class] ? selection[@"segments"] : @[];
        if (segs.count && [segs.firstObject isKindOfClass:NSDictionary.class]) {
            NSDictionary *seg = segs.firstObject;
            videoURL = [seg[@"url"] isKindOfClass:NSString.class] ? seg[@"url"] : @"";
            segSize = [seg[@"size"] longLongValue];
        }
    }
    NSString *host = videoURL.length ? ([NSURL URLWithString:videoURL].host ?: @"") : @"";
    long long videoBW = [video[@"bandwidth"] longLongValue];
    double durationSec = [selection[@"duration_ms"] doubleValue] / 1000.0;
    if (videoBW <= 0 && segSize > 0 && durationSec > 0) {
        videoBW = (long long)((double)segSize * 8.0 / durationSec);
    }
    return @{
        @"media_type": mediaType,
        @"width": @([video[@"width"] integerValue]),
        @"height": @([video[@"height"] integerValue]),
        @"frame_rate": [video[@"frame_rate"] isKindOfClass:NSString.class] ? video[@"frame_rate"] : @"",
        @"video_codec": [video[@"codec"] isKindOfClass:NSString.class] ? video[@"codec"] : @"",
        @"video_codecid": @([video[@"codecid"] integerValue]),
        @"video_bandwidth": @(videoBW),
        @"has_audio": @(![mediaType isEqualToString:@"dash"] || audio != nil),
        @"audio_codec": [audio[@"codec"] isKindOfClass:NSString.class] ? audio[@"codec"] : @"",
        @"audio_bandwidth": @([audio[@"bandwidth"] longLongValue]),
        @"cdn_host": host,
    };
}

- (void)updateSelectionMetadata:(NSDictionary *)selection {
    self.durationSeconds = [selection[@"duration_ms"] doubleValue] / 1000.0;
    self.currentQuality = [selection[@"quality"] integerValue];
    self.currentQualityLabel = [selection[@"quality_label"] isKindOfClass:NSString.class] ? selection[@"quality_label"] : @"";
    self.currentLoudness = [selection[@"loudness"] isKindOfClass:NSDictionary.class] ? selection[@"loudness"] : nil;
    self.currentStreamStats = [self streamStatsFromSelection:selection];
    NSArray *accept = [selection[@"accept_quality"] isKindOfClass:NSArray.class] ? selection[@"accept_quality"] : @[];
    NSMutableSet *values = [NSMutableSet set];
    NSSet *modernKnown = [NSSet setWithArray:@[@64, @74, @80, @112, @116, @120]];
    for (id value in accept) {
        NSInteger qn = [value integerValue];
        if ([modernKnown containsObject:@(qn)]) {
            [values addObject:@(qn)];
        } else if ((qn == 16 || qn == 32) && qn == self.currentQuality) {
            [values addObject:@(qn)];
        }
    }
    if (self.currentQuality > 0) [values addObject:@(self.currentQuality)];
    // Never leave both 112 and 116 split in the UI if server/fallback listed both.
    if ([values containsObject:@116] && [values containsObject:@112]) {
        [values removeObject:(self.currentQuality == 112 ? @116 : @112)];
    }
    self.availableQualities = [values.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        return [b compare:a];
    }];
    BNTrace(@"player qualities=%@ current=%ld label=%@", [self.availableQualities componentsJoinedByString:@","],
            (long)self.currentQuality, self.currentQualityLabel ?: @"");
    self.durationLabel.text = BNFormatDuration((long long)self.durationSeconds);
    self.scrubber.enabled = YES;
    [self updateQualityButton];
    [self reloadDanmakuIfNeeded];
}

- (void)reloadDanmakuIfNeeded {
    if (!self.danmakuView || self.currentCid <= 0 || self.durationSeconds <= 0) return;
    if (self.danmakuCid == self.currentCid) return;
    self.danmakuCid = self.currentCid;
    [self.danmakuView resetWithCid:self.currentCid aid:self.currentAid duration:self.durationSeconds];
    NSInteger phase = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
    if (phase == BiliPlayerPhasePlaying || phase == BiliPlayerPhaseBuffering) {
        [self.danmakuView start];
    }
}

- (void)installItem:(AVPlayerItem *)item {
    item.audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmLowQualityZeroLatency;
    item.preferredForwardBufferDuration = 24.0;
    item.preferredPeakBitRate = 0;
    self.item = item;
    self.itemReady = (item.status == AVPlayerItemStatusReadyToPlay);
    self.firstFrameRendered = NO;
    self.posterImageView.hidden = NO;
    self.loadingView.hidden = NO;
    self.errorPanel.hidden = YES;
    self.loudnessAppliedOnItem = NO;
    self.audioTapSkipped = NO;
    self.audioProcessor = [[BNAudioLoudnessProcessor alloc] initWithLoudness:self.currentLoudness mode:self.volumeBalanceMode];
    [self.loadingSpinner startAnimating];
    [self observeItem:item];
    [self.player replaceCurrentItemWithPlayerItem:item];
    self.playRequested = YES;
    [self attemptStartPlayback];
}

- (void)attemptStartPlayback {
    if (self.tearingDown || self.firstFrameRendered || self.switchApplying || !self.errorPanel.hidden || !self.item) return;
    if (self.playerHandle && bili_player_phase(self.playerHandle) == BiliPlayerPhaseFailed) return;
    if (!self.itemReady || !self.playerLayer.isReadyForDisplay) return;
    self.firstFrameRendered = YES;
    self.loadingView.hidden = YES;
    self.posterImageView.hidden = YES;
    self.scrubber.enabled = YES;
    [self configureAudioLoudnessForItem:self.item processor:self.audioProcessor];
    NSTimeInterval elapsed = [[NSDate date] timeIntervalSince1970] - self.loadStartedAt;
    unsigned long long streamed = self.hlsServer ? self.hlsServer.bytesSent : 0;
    unsigned long long sourceBytes = self.hlsServer ? self.hlsServer.sourceBytes : 0;
    NSInteger quality = self.currentQuality;
    NSString *qualityLabel = self.currentQualityLabel ?: @"";
    NSTimeInterval duration = self.durationSeconds;
    [self cancelLoadWatchdog];
    // Commit the first-frame UI before any AVPlayer call that can wait on the
    // network. The visible frame must never sit under the loading overlay just
    // because playback startup is slow.
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown || !self.firstFrameRendered || !self.errorPanel.hidden || !self.item) return;
        if (self.playerHandle && bili_player_phase(self.playerHandle) == BiliPlayerPhaseFailed) return;
        [self showControls:YES animated:YES];
        [self runAutotestIfNeeded];
        [self runStage7AutotestIfNeeded];
        [self runStage8AutotestIfNeeded];
#if BN_AUTOMATION
        [self runSeekSpinnerQATestIfNeeded];
#endif
        BNStartupMark(@"first_frame");
        NSString *startupJSON = BNStartupSnapshot();
        BNTrace(@"player startup %@", startupJSON);
        long long clickToFrame = -1;
        NSData *startupData = [startupJSON dataUsingEncoding:NSUTF8StringEncoding];
        id startupObject = startupData ? [NSJSONSerialization JSONObjectWithData:startupData options:0 error:nil] : nil;
        if ([startupObject isKindOfClass:NSDictionary.class]) clickToFrame = [startupObject[@"total_ms"] longLongValue];
        BNTrace(@"player first_frame click_to_frame_ms=%lld load_to_frame_ms=%.0f quality=%@ item_duration=%.2f stream_bytes=%llu source_bytes=%llu",
              clickToFrame,
              elapsed * 1000.0, qualityLabel, duration, streamed, sourceBytes);
        if ([BNAutomationAction(@"BN_QUALITY_PANEL") isEqualToString:@"1"]) {
            NSTimeInterval qDelay = BNAutomationFlag(@"BN_PLAYER_FULLSCREEN") ? 2.6 : 0.85;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(qDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf qualityTapped];
            });
        }
#if BN_AUTOMATION
        if ([BNAutomationAction(@"BN_SPEED_PANEL") isEqualToString:@"1"]) {
            NSTimeInterval sDelay = BNAutomationFlag(@"BN_PLAYER_FULLSCREEN") ? 2.6 : 0.85;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(sDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) inner = weakSelf;
                if (inner && inner.visiblePanel != 2) [inner speedTapped];
            });
        }
        if ([BNAutomationAction(@"BN_OPEN_PLAYER_MORE") isEqualToString:@"1"]) {
            NSTimeInterval moreDelay = BNAutomationFlag(@"BN_PLAYER_FULLSCREEN") ? 2.6 : 0.85;
            BOOL testDismiss = BNAutomationFlag(@"BN_QA_PANEL_DISMISS");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(moreDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) inner = weakSelf;
                if (inner && inner.visiblePanel != 7) [inner showMorePanel];
                if (inner && testDismiss) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) mid = weakSelf;
                        if (!mid || mid.tearingDown) return;
                        BNTrace(@"player more_panel_open_qa hidden=%d blur_nil=%d visible=%ld frame=%@",
                                mid.morePanel.hidden ? 1 : 0,
                                mid.morePanelBlurView.effect == nil ? 1 : 0,
                                (long)mid.visiblePanel,
                                NSStringFromCGRect(mid.morePanel.frame));
                        [mid hideAllPanels];
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            __strong typeof(weakSelf) done = weakSelf;
                            if (!done || done.tearingDown) return;
                            BNTrace(@"player more_panel_dismiss_qa hidden=%d alpha=%.2f blur_nil=%d visible=%ld",
                                    done.morePanel.hidden ? 1 : 0,
                                    done.morePanel.alpha,
                                    done.morePanelBlurView.effect == nil ? 1 : 0,
                                    (long)done.visiblePanel);
                        });
                    });
                }
            });
        }
        if ([BNAutomationAction(@"BN_TEST_MEDIA_INFO_CLOSE") isEqualToString:@"1"]) {
            NSTimeInterval mediaInfoDelay = BNAutomationFlag(@"BN_PLAYER_FULLSCREEN") ? 2.4 : 0.9;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(mediaInfoDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) inner = weakSelf;
                if (!inner || inner.tearingDown) return;
                [inner setChromeHiddenForFullscreenTransition:YES animated:NO];
                [inner setChromeHiddenForFullscreenTransition:NO animated:NO];
                [inner showMediaInfoOverlay];
                [inner layoutIfNeeded];
                CGPoint closeCenterInSelf = [inner convertPoint:inner.mediaInfoCloseButton.center fromView:inner.mediaInfoView];
                UIView *hitView = [inner hitTest:closeCenterInSelf withEvent:nil];
                BOOL hitOk = inner.mediaInfoView.userInteractionEnabled && (hitView == inner.mediaInfoCloseButton);
                [inner.mediaInfoCloseButton sendActionsForControlEvents:UIControlEventTouchUpInside];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) after = weakSelf;
                    if (!after || after.tearingDown) return;
                    BNTrace(@"player media_info_close_test hit=%d closed=%d",
                            hitOk ? 1 : 0, after.mediaInfoView.hidden ? 1 : 0);
                });
            });
        }
#endif
        NSString *switchQuality = BNAutomationAction(@"BN_SWITCH_QN");
        if (switchQuality.length) {
            NSInteger qn = switchQuality.integerValue;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) inner = weakSelf;
                if (inner.qualitySelectionHandler) inner.qualitySelectionHandler(qn);
            });
        }
        if (self.startPositionSeconds > 1.0 && self.startPositionSeconds < self.durationSeconds - 3.0) {
            NSTimeInterval target = self.startPositionSeconds;
            self.startPositionSeconds = 0;
            [self seekToSeconds:target resume:YES];
            BNTrace(@"player resume_start target_ms=%.0f", target * 1000.0);
        } else {
            self.startPositionSeconds = 0;
            if (self.playRequested) [self playAtDesiredRate];
            [self showResumeHintIfNeeded];
        }
#if BN_AUTOMATION
        if ([BNAutomationAction(@"BN_PLAYER_FULLSCREEN") isEqualToString:@"1"] ||
            (BNAutomationFlag(@"BN_QA_RIGHT_EDGE_GUARD") && !self.rightEdgeGuardTested)) {
#else
        if ([BNAutomationAction(@"BN_PLAYER_FULLSCREEN") isEqualToString:@"1"]) {
#endif
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) inner = weakSelf;
                if (!inner || inner.tearingDown) return;
                if (!inner.fullscreen && inner.fullscreenHandler) {
                    inner.fullscreenHandler(YES);
                }
#if BN_AUTOMATION
                if (BNAutomationFlag(@"BN_QA_RIGHT_EDGE_GUARD") && !inner.rightEdgeGuardTested) {
                    inner.rightEdgeGuardTested = YES;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) fs = weakSelf;
                        if (!fs || fs.tearingDown) return;
                        [fs showControls:YES animated:NO];
                        [fs layoutIfNeeded];
                        CGFloat width = CGRectGetWidth(fs.bounds);
                        CGRect pillRect = (fs.statusPillView && CGRectGetWidth(fs.statusPillView.bounds) > 1.0)
                            ? [fs convertRect:fs.statusPillView.bounds fromView:fs.statusPillView]
                            : CGRectZero;
                        CGFloat guardMinX = [fs fullscreenRightNoRewindMinX];
                        BOOL blockEdge = [fs shouldBlockFullscreenRightLeftwardSeekAtStartX:(width - 8.0) dx:-40.0 dy:4.0];
                        BOOL blockUnderPill = [fs shouldBlockFullscreenRightLeftwardSeekAtStartX:(guardMinX + 6.0) dx:-30.0 dy:0.0];
                        BOOL blockRightward = [fs shouldBlockFullscreenRightLeftwardSeekAtStartX:(guardMinX + 6.0) dx:30.0 dy:0.0];
                        BOOL blockVol = [fs shouldBlockFullscreenRightLeftwardSeekAtStartX:(guardMinX + 10.0) dx:-4.0 dy:-35.0];
                        BOOL blockMidRewind = [fs shouldBlockFullscreenRightLeftwardSeekAtStartX:(width * 0.5) dx:-40.0 dy:0.0];
                        BOOL allPass = (fs.fullscreen && width > 500.0 && guardMinX > width * 0.68 &&
                                        blockEdge && blockUnderPill && !blockRightward && !blockVol && !blockMidRewind);
                        BNTrace(@"player right_no_rewind_guard width=%.0f pill_min_x=%.1f guard_min_x=%.1f block_edge=%d block_under_pill=%d allow_rightward=%d allow_vol=%d allow_mid_rewind=%d ALL_PASS=%d",
                                width,
                                CGRectGetMinX(pillRect),
                                guardMinX,
                                blockEdge ? 1 : 0,
                                blockUnderPill ? 1 : 0,
                                (!blockRightward) ? 1 : 0,
                                (!blockVol) ? 1 : 0,
                                (!blockMidRewind) ? 1 : 0,
                                allPass ? 1 : 0);
                    });
                }
#endif
            });
        }
        if (self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
            [self markPlayingFromSystem];
        }
        [self reloadSubtitlesIfNeeded];
        [self reloadVideoshotIfNeeded];
        BNTrace(@"player first_frame ready quality=%ld label=%@", (long)quality, qualityLabel);
    });
}

- (BOOL)isInTempRateWindow {
    return (self.longPressActive || self.tempRateWindowKind != 0 || CACurrentMediaTime() < self.tempRateGraceUntil);
}

- (void)scheduleDeferredNowPlayingInfo {
    if (self.tearingDown) return;
    NSInteger token = ++self.nowPlayingDeferToken;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown || token != self.nowPlayingDeferToken) return;
        [self updateNowPlayingInfo];
    });
}

- (void)applyLivePlaybackRate:(float)rate {
    if (!self.player || self.tearingDown) return;
    if (self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
        self.player.rate = rate;
    } else {
        [self.player playImmediatelyAtRate:rate];
    }
    if ([self isInTempRateWindow]) {
        [self scheduleDeferredNowPlayingInfo];
    } else {
        [self updateNowPlayingInfo];
    }
}

- (void)playAtDesiredRate {
    if (!self.player || self.tearingDown) return;
    self.ended = NO;
    double speed = self.desiredSpeed > 0 ? self.desiredSpeed : 1.0;
    [self applyLivePlaybackRate:(float)speed];
}

- (void)applyTemporaryPlaybackRate:(float)targetRate {
    if (!self.player || self.tearingDown) return;
    self.tempRateGraceUntil = CACurrentMediaTime() + 0.35;
    self.applyingTemporaryRate = YES;
    if (self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
        self.player.rate = targetRate;
    } else {
        [self.player playImmediatelyAtRate:targetRate];
    }
    self.applyingTemporaryRate = NO;
    [self scheduleDeferredNowPlayingInfo];
}

- (void)updateBufferedProgress {
    if (self.tearingDown || !self.item || self.durationSeconds <= 0.0) {
        self.scrubber.bufferedFraction = 0.0;
        return;
    }
    NSTimeInterval nowSec = CMTimeGetSeconds([self.player currentTime]);
    if (!isfinite(nowSec) || nowSec < 0.0) nowSec = 0.0;
    double maxEnd = 0.0;
    for (NSValue *val in self.item.loadedTimeRanges) {
        CMTimeRange range = val.CMTimeRangeValue;
        double start = CMTimeGetSeconds(range.start);
        double dur = CMTimeGetSeconds(range.duration);
        if (!isfinite(start) || !isfinite(dur) || dur <= 0.0) continue;
        double end = start + dur;
        if (start <= nowSec + 0.5 && end > maxEnd) {
            maxEnd = end;
        }
    }
    if (maxEnd <= 0.0) {
        maxEnd = nowSec;
    }
    double frac = MAX(0.0, MIN(1.0, maxEnd / self.durationSeconds));
    self.scrubber.bufferedFraction = frac;
    if (fabs(frac - self.lastLoggedBufferFraction) >= 0.02 ||
        (frac > 0.01 && self.lastLoggedBufferFraction < 0.0)) {
        self.lastLoggedBufferFraction = frac;
        BNTrace(@"player buffer_bar frac=%.3f buf_sec=%.1f dur=%.1f",
                frac, maxEnd, self.durationSeconds);
    }
}

- (void)startStallWatchdog {
    [self stopStallWatchdog];
    if (self.tearingDown) return;
    self.stallLastMediaSeconds = -1.0;
    self.stallFreezeStartWall = 0.0;
    self.stallRecoveryAttempts = 0;
    [self cancelPendingBufferingStart];
    self.lastAdvancingMediaSeconds = -1.0;
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.50 repeats:YES block:^(NSTimer *t) {
        (void)t;
        __strong typeof(weakSelf) self = weakSelf;
        [self stallWatchdogTick:t];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.stallWatchdogTimer = timer;
}

- (void)stopStallWatchdog {
    if (self.stallWatchdogTimer) {
        [self.stallWatchdogTimer invalidate];
        self.stallWatchdogTimer = nil;
    }
    self.stallFreezeStartWall = 0.0;
    self.stallRecoveryAttempts = 0;
}

- (void)stallWatchdogTick:(NSTimer *)timer {
    (void)timer;
    if (self.tearingDown || !self.item || !self.playerHandle) return;
    if (!self.firstFrameRendered || self.scrubbing || self.panSeeking || self.seekInProgress || self.switchApplying || self.ended) {
        self.stallFreezeStartWall = 0.0;
        self.stallRecoveryAttempts = 0;
        return;
    }
    if ([self isInTempRateWindow]) {
        double cur = CMTimeGetSeconds([self.player currentTime]);
        if (isfinite(cur) && cur >= 0.0) self.stallLastMediaSeconds = cur;
        self.stallFreezeStartWall = 0.0;
        self.stallRecoveryAttempts = 0;
        return;
    }
    NSInteger phase = bili_player_phase(self.playerHandle);
    BOOL wantPlaying = self.playRequested && (phase == BiliPlayerPhasePlaying || phase == BiliPlayerPhaseBuffering);
    if (!wantPlaying) {
        self.stallFreezeStartWall = 0.0;
        self.stallRecoveryAttempts = 0;
        return;
    }
    double curSec = CMTimeGetSeconds([self.player currentTime]);
    if (!isfinite(curSec) || curSec < 0.0) return;
    if (self.stallLastMediaSeconds < 0.0) {
        self.stallLastMediaSeconds = curSec;
        self.stallFreezeStartWall = 0.0;
        self.stallRecoveryAttempts = 0;
        return;
    }
    if (fabs(curSec - self.stallLastMediaSeconds) >= 0.05) {
        self.stallLastMediaSeconds = curSec;
        self.stallFreezeStartWall = 0.0;
        self.stallRecoveryAttempts = 0;
        if (phase == BiliPlayerPhaseBuffering && self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
            [self cancelPendingBufferingStart];
            bili_player_event(self.playerHandle, BiliPlayerEventBufferEnd, 0);
            [self applyPhase];
        }
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    if (self.stallFreezeStartWall <= 0.0) {
        self.stallFreezeStartWall = now;
        return;
    }
    NSTimeInterval stalledSec = now - self.stallFreezeStartWall;
    if (stalledSec >= 1.2 && phase == BiliPlayerPhasePlaying && !self.longPressActive) {
        [self cancelPendingBufferingStart];
        bili_player_event(self.playerHandle, BiliPlayerEventBufferStart, 0);
        [self applyPhase];
    }
    NSTimeInterval nextRecoveryAt = 2.0 + (NSTimeInterval)self.stallRecoveryAttempts * 2.5;
    if (stalledSec >= nextRecoveryAt && self.stallRecoveryAttempts < 3) {
        double bufSec = [self currentForwardBufferSeconds];
        NSInteger attempt = self.stallRecoveryAttempts + 1;
        self.stallRecoveryAttempts = attempt;
        BNTrace(@"player watchdog_recover cur=%.2f buf=%.2f attempt=%ld",
                curSec, bufSec, (long)attempt);
        float targetRate = (float)(self.desiredSpeed > 0.0 ? self.desiredSpeed : 1.0);
        if (attempt == 1) {
            [self.player playImmediatelyAtRate:targetRate];
        } else if (bufSec >= 0.3 && self.durationSeconds > curSec + 0.15) {
            NSTimeInterval nudgeTarget = MIN(self.durationSeconds - 0.10, curSec + 0.01);
            CMTime targetTime = CMTimeMakeWithSeconds(nudgeTarget, NSEC_PER_SEC);
            CMTime tol = CMTimeMakeWithSeconds(0.10, NSEC_PER_SEC);
            __weak typeof(self) weakSelf = self;
            [self.player seekToTime:targetTime toleranceBefore:tol toleranceAfter:tol completionHandler:^(BOOL finished) {
                (void)finished;
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || self.tearingDown || !self.playRequested || self.scrubbing || self.ended) return;
                [self playAtDesiredRate];
            }];
        } else {
            [self.player playImmediatelyAtRate:targetRate];
        }
    }
}

- (float)nominalPlayerVolume {
#if BN_AUTOMATION
    if ([BNAutomationValue(@"BN_MUTE_AUDIO") isEqualToString:@"1"]) {
        return 0.0f;
    }
#endif
    if (self.audioTapSkipped && self.volumeBalanceMode != BNVolumeBalanceModeOff) {
        return [self fallbackVolumeForProcessor:self.audioProcessor mode:self.volumeBalanceMode];
    }
    return 1.0f;
}

- (void)stopVolumeEnvelope {
    if (self.volumeEnvelopeDisplayLink) {
        [self.volumeEnvelopeDisplayLink invalidate];
        self.volumeEnvelopeDisplayLink = nil;
    }
}

- (void)startVolumeEnvelopeFrom:(float)fromVol to:(float)toVol duration:(NSTimeInterval)duration {
    [self stopVolumeEnvelope];
#if BN_AUTOMATION
    if ([BNAutomationValue(@"BN_MUTE_AUDIO") isEqualToString:@"1"]) {
        [self applySilentAutomationGuardIfNeeded];
        return;
    }
#endif
    if (self.tearingDown || !self.player) return;
    if (duration <= 0.01) {
        [self setEffectivePlayerVolume:toVol];
        return;
    }
    self.volumeEnvelopeFrom = fromVol;
    self.volumeEnvelopeTo = toVol;
    self.volumeEnvelopeDuration = duration;
    self.volumeEnvelopeStartWall = CACurrentMediaTime();
    [self setEffectivePlayerVolume:fromVol];
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(volumeEnvelopeTick:)];
    link.preferredFramesPerSecond = 60;
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.volumeEnvelopeDisplayLink = link;
}

- (void)volumeEnvelopeTick:(CADisplayLink *)link {
    (void)link;
    if (self.tearingDown || !self.player) {
        [self stopVolumeEnvelope];
        return;
    }
    CFTimeInterval elapsed = CACurrentMediaTime() - self.volumeEnvelopeStartWall;
    double t = (self.volumeEnvelopeDuration > 0.0) ? MAX(0.0, MIN(1.0, elapsed / self.volumeEnvelopeDuration)) : 1.0;
    double eased = t * t * (3.0 - 2.0 * t);
    float vol = self.volumeEnvelopeFrom + (self.volumeEnvelopeTo - self.volumeEnvelopeFrom) * (float)eased;
    [self setEffectivePlayerVolume:vol];
    if (t >= 1.0) {
        [self stopVolumeEnvelope];
    }
}

#pragma mark - Status Pill

- (void)startStatusMonitoring {
    [UIDevice currentDevice].batteryMonitoringEnabled = YES;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(updateStatusTimeAndBattery) name:UIDeviceBatteryLevelDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(updateStatusTimeAndBattery) name:UIDeviceBatteryStateDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(significantTimeChanged:) name:UIApplicationSignificantTimeChangeNotification object:nil];
    [self updateStatusTimeAndBattery];
    [self scheduleStatusMinuteTimer];
}

- (void)significantTimeChanged:(NSNotification *)note {
    (void)note;
    if (self.tearingDown) return;
    [self updateStatusTimeAndBattery];
    [self scheduleStatusMinuteTimer];
}

- (void)scheduleStatusMinuteTimer {
    [self.statusMinuteTimer invalidate];
    self.statusMinuteTimer = nil;
    if (self.tearingDown) return;
    NSCalendar *calendar = [NSCalendar currentCalendar];
    NSInteger sec = [calendar component:NSCalendarUnitSecond fromDate:[NSDate date]];
    NSTimeInterval delay = MAX(1.0, (NSTimeInterval)(60 - sec) + 0.05);
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *t) {
        (void)t;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown) return;
        [self updateStatusTimeAndBattery];
        [self scheduleStatusMinuteTimer];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.statusMinuteTimer = timer;
}

- (void)updateStatusTimeAndBattery {
    if (self.tearingDown || !self.statusTimeLabel) return;
    static NSDateFormatter *timeFormatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        timeFormatter = [NSDateFormatter new];
        timeFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        timeFormatter.dateFormat = @"HH:mm";
    });
    @synchronized (timeFormatter) {
        self.statusTimeLabel.text = [timeFormatter stringFromDate:[NSDate date]];
    }

    UIDevice *device = [UIDevice currentDevice];
    float level = device.batteryLevel;
    UIDeviceBatteryState state = device.batteryState;
    BOOL charging = (state == UIDeviceBatteryStateCharging || state == UIDeviceBatteryStateFull);
    BNTheme *theme = [BNTheme sharedTheme];

    if (level < 0) {
        self.statusBatteryLabel.text = @"--";
        self.statusBatteryFillLabel.text = @"--";
        self.statusBatteryFillWidthConstraint.constant = 0.0;
        self.statusBatteryFill.backgroundColor = UIColor.clearColor;
        self.statusBatteryLabel.textColor = [UIColor colorWithWhite:1 alpha:0.62];
        self.statusBatteryOutline.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
        self.statusBatteryOutline.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.55].CGColor;
        self.statusBatteryNub.backgroundColor = [UIColor colorWithWhite:1 alpha:0.55];
        self.statusBatteryRow.accessibilityLabel = @"电量未知";
        return;
    }

    NSInteger pct = (NSInteger)llroundf(MAX(0.0f, MIN(1.0f, level)) * 100.0f);
    NSString *pctText = [NSString stringWithFormat:@"%ld", (long)pct];
    self.statusBatteryLabel.text = pctText;
    self.statusBatteryFillLabel.text = pctText;
    CGFloat fillWidth = (pct <= 0) ? 0.0 : MAX(2.0, round(29.0 * MAX(0.0f, MIN(1.0f, level))));
    self.statusBatteryFillWidthConstraint.constant = fillWidth;

    BOOL coloredFill = charging || (pct <= 20);
    UIColor *fillColor = charging
        ? [theme color:BNColorRoleSuccess]
        : (pct <= 20 ? [theme color:BNColorRoleDanger] : UIColor.whiteColor);
    UIColor *borderColor = charging
        ? [[theme color:BNColorRoleSuccess] colorWithAlphaComponent:0.90]
        : (pct <= 20
            ? [[theme color:BNColorRoleDanger] colorWithAlphaComponent:0.90]
            : [UIColor colorWithWhite:1 alpha:0.68]);

    self.statusBatteryOutline.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
    self.statusBatteryOutline.layer.borderColor = borderColor.CGColor;
    self.statusBatteryNub.backgroundColor = borderColor;
    self.statusBatteryFill.backgroundColor = fillColor;
    self.statusBatteryLabel.textColor = UIColor.whiteColor;
    if (coloredFill) {
        self.statusBatteryFillLabel.textColor = theme.isDark
            ? [theme color:BNColorRoleBackground]
            : [theme color:BNColorRoleOnAccent];
    } else {
        self.statusBatteryFillLabel.textColor = UIColor.blackColor;
    }
    self.statusBatteryRow.accessibilityLabel = [NSString stringWithFormat:@"电量 %ld%%%@", (long)pct, charging ? @"，充电中" : @""];
}

- (void)cancelPendingBufferingStart {
    self.bufferRevealToken += 1;
}

- (BOOL)canCommitBufferingStart {
    if (self.tearingDown || !self.playerHandle || !self.item || !self.errorPanel.hidden || self.ended) {
        return NO;
    }
    if (!self.firstFrameRendered || !self.playRequested) return NO;
    if (self.scrubbing || self.panSeeking || self.longPressActive || self.switchApplying) return NO;
    if (bili_player_phase(self.playerHandle) != BiliPlayerPhasePlaying) return NO;
    if (self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) return NO;
    return YES;
}

- (void)scheduleBufferingStartWithDelay:(NSTimeInterval)delay {
    if (self.tearingDown || !self.playerHandle) return;
    if (![self canCommitBufferingStart]) return;
    NSInteger token = ++self.bufferRevealToken;
    NSTimeInterval safeDelay = MAX(0.0, delay);
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(safeDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || token != self.bufferRevealToken) return;
        if (![self canCommitBufferingStart]) return;
        bili_player_event(self.playerHandle, BiliPlayerEventBufferStart, 0);
        [self applyPhase];
    });
}

- (void)markPlayingFromSystem {
    if (!self.playerHandle) return;
    [self cancelPendingBufferingStart];
    NSInteger phase = bili_player_phase(self.playerHandle);
    if (phase == BiliPlayerPhaseReady || phase == BiliPlayerPhasePaused || phase == BiliPlayerPhaseEnded) {
        bili_player_event(self.playerHandle, BiliPlayerEventPlay, 0);
    } else if (phase == BiliPlayerPhaseBuffering) {
        bili_player_event(self.playerHandle, BiliPlayerEventBufferEnd, 0);
    }
    [self applyPhase];
}

- (void)applyPhase {
    NSInteger phase = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
    BOOL playing = phase == BiliPlayerPhasePlaying;
    BOOL paused = phase == BiliPlayerPhasePaused;
    BOOL buffering = phase == BiliPlayerPhaseBuffering;
    BOOL ended = phase == BiliPlayerPhaseEnded;
    BOOL failed = phase == BiliPlayerPhaseFailed;

    BOOL showBuffering = buffering && self.firstFrameRendered && !self.switchApplying && self.errorPanel.hidden
        && !self.longPressActive && !self.scrubbing && !self.panSeeking;
    self.bufferView.hidden = !showBuffering;
    if (showBuffering) [self.bufferSpinner startAnimating]; else [self.bufferSpinner stopAnimating];
    if (failed) {
        self.loadingView.hidden = YES;
        self.controlsView.alpha = 0;
        self.controlsView.userInteractionEnabled = NO;
        self.controlsVisible = NO;
        if (self.controlsVisibilityChangedHandler) self.controlsVisibilityChangedHandler(NO, NO);
    } else if (!self.firstFrameRendered) {
        self.loadingView.hidden = NO;
    } else {
        self.loadingView.hidden = YES;
        if (playing || buffering) {
            if (self.controlsVisible && !self.longPressActive) [self scheduleAutoHide];
        } else if (paused || ended) {
            [self cancelAutoHide];
        }
    }
    if (!self.detachedForBackground && (self.longPressActive || playing || buffering)) {
        [self.danmakuView start];
    } else if (paused || ended || failed || self.detachedForBackground) {
        [self.danmakuView pause];
    }
    if (self.controlsVisible || failed) [self updatePlayPauseImage];
    if (self.controlsVisible) [self updateFullscreenImage];
    [self refreshMediaInfoContentIfVisible];
    if ([self isInTempRateWindow]) {
        [self scheduleDeferredNowPlayingInfo];
    } else {
        [self updateNowPlayingInfo];
    }
    if (playing && !self.phaseLoggedPlaying) {
        self.phaseLoggedPlaying = YES;
        BNTrace(@"player state=playing quality=%@", self.currentQualityLabel ?: @"");
    }
}

- (void)presentError:(NSString *)message code:(NSInteger)code {
    if (self.switchApplying) {
        [self switchDidFail:message.length ? message : [self messageForError:code]];
        return;
    }
    [self cancelLoadWatchdog];
    [self cancelPendingBufferingStart];
    self.loadGeneration += 1;
    self.mediaInfoActive = NO;
    self.longPressOpenedMediaInfo = NO;
    [self hideMediaInfoOverlay];
    [self stopAllServers];
    [self stopCurrentItem];
    [self.danmakuView pause];
    [self.loadingSpinner stopAnimating];
    self.errorNeedsLogin = (code == BiliPlayerErrorForbidden);
    self.retryButton.hidden = NO;
    [self.retryButton setTitle:(self.errorNeedsLogin ? @"重新登录" : @"重试") forState:UIControlStateNormal];
    self.errorMessageLabel.text = message.length ? message : [self messageForError:code];
    self.errorPanel.hidden = NO;
    self.loadingView.hidden = YES;
    self.bufferView.hidden = YES;
    self.topGradientView.alpha = 0;
    self.bottomGradientView.alpha = 0;
    self.controlsView.alpha = 0;
    self.controlsView.userInteractionEnabled = NO;
    self.controlsVisible = NO;
    if (self.controlsVisibilityChangedHandler) self.controlsVisibilityChangedHandler(NO, NO);
    self.scrubber.enabled = NO;
    [self updateMiniProgressVisibilityAnimated:NO];
    BNTrace(@"player failed code=%ld", (long)code);
}

- (void)failWithMessage:(NSString *)message errorCode:(NSInteger)errorCode {
    if (self.playerHandle) {
        bili_player_event(self.playerHandle, BiliPlayerEventFailed, (int32_t)errorCode);
    }
    [self presentError:message code:errorCode];
}

- (NSString *)messageForError:(NSInteger)code {
    switch (code) {
        case BiliPlayerErrorNetwork: return @"网络不可用，请稍后重试";
        case BiliPlayerErrorTimeout: return @"连接超时，请稍后重试";
        case BiliPlayerErrorForbidden: return @"该视频暂时无法播放";
        case BiliPlayerErrorNotFound: return @"视频不存在或已失效";
        case BiliPlayerErrorUnavailable: return @"当前没有可播放的视频";
        case BiliPlayerErrorUnsupported: return @"当前视频格式暂不支持";
        case BiliPlayerErrorMedia: return @"视频播放失败，请重试";
        default: return @"视频暂时无法播放";
    }
}

- (NSDictionary *)playerSnapshot {
    if (!self.playerHandle) return @{};
    char *text = bili_player_snapshot(self.playerHandle);
    NSError *error = nil;
    id object = BNCoreTakeJSON(text, &error);
    return [object isKindOfClass:NSDictionary.class] ? object : @{};
}

- (UIButton *)utilityButtonWithTitle:(NSString *)title width:(CGFloat)width {
    (void)width;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRolePlayerControl];
    [button setTitleColor:[[BNTheme sharedTheme] color:BNColorRoleOnMedia] forState:UIControlStateNormal];
    button.contentEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 6);
    return button;
}

- (UIView *)newPanelWithWidth:(CGFloat)width anchorView:(nullable UIView *)anchor {
    BNTheme *theme = [BNTheme sharedTheme];
    UIView *panel = [UIView new];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    panel.backgroundColor = [theme color:BNColorRoleBackgroundElevated];
    panel.layer.cornerRadius = [theme radius:BNRadiusSurface];
    panel.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    panel.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
    panel.layer.shadowColor = UIColor.blackColor.CGColor;
    panel.layer.shadowOpacity = 0.28;
    panel.layer.shadowRadius = 18;
    panel.layer.shadowOffset = CGSizeMake(0, 8);
    panel.hidden = YES;
    [self addSubview:panel];
    NSMutableArray<NSLayoutConstraint *> *constraints = [NSMutableArray arrayWithObjects:
        [panel.bottomAnchor constraintEqualToAnchor:self.bottomBar.topAnchor constant:-10],
        [panel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:10],
        [panel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-10],
        [panel.widthAnchor constraintEqualToConstant:width],
        nil];
    if (anchor) {
        NSLayoutConstraint *center = [panel.centerXAnchor constraintEqualToAnchor:anchor.centerXAnchor];
        center.priority = 750;
        [constraints addObject:center];
    } else {
        [constraints addObject:[panel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12]];
    }
    [NSLayoutConstraint activateConstraints:constraints];
    return panel;
}

- (UIStackView *)addStackToPanel:(UIView *)panel {
    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 2;
    [panel addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:panel.topAnchor constant:8],
        [stack.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:8],
        [stack.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-8],
        [stack.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor constant:-8],
    ]];
    return stack;
}

- (UIView *)panelTitleRow:(NSString *)title detail:(NSString *)detail {
    UIView *row = [UIView new];
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = title;
    label.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    label.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextSecondary];
    [row addSubview:label];
    UILabel *detailLabel = nil;
    if (detail.length) {
        detailLabel = [UILabel new];
        detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
        detailLabel.text = detail;
        detailLabel.textAlignment = NSTextAlignmentRight;
        detailLabel.font = [[BNTheme sharedTheme] font:BNTextRoleMicro];
        detailLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextTertiary];
        [row addSubview:detailLabel];
    }
    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:32],
        [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:10],
        [label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
    ]];
    if (detailLabel) {
        [NSLayoutConstraint activateConstraints:@[
            [detailLabel.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-10],
            [detailLabel.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [detailLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:label.trailingAnchor constant:8],
        ]];
    }
    return row;
}

- (UIButton *)choiceRowTitle:(NSString *)title tag:(NSInteger)tag selected:(BOOL)selected {
    BNTheme *theme = [BNTheme sharedTheme];
    UIButton *row = [BNPanelRowButton buttonWithType:UIButtonTypeCustom];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.tag = tag;
    row.backgroundColor = selected ? [theme color:BNColorRoleAccentSoft] : UIColor.clearColor;
    row.layer.cornerRadius = [theme radius:BNRadiusControl];
    row.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    row.titleLabel.font = [theme font:BNTextRoleBody];
    [row setTitle:title forState:UIControlStateNormal];
    [row setTitleColor:selected ? [theme color:BNColorRoleAccentText]
                              : [theme color:BNColorRoleTextPrimary]
               forState:UIControlStateNormal];
    row.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 34);
    UIImageView *check = [[UIImageView alloc] initWithImage:[theme iconNamed:@"check" size:16 filled:NO]];
    check.translatesAutoresizingMaskIntoConstraints = NO;
    check.tintColor = [theme color:BNColorRoleAccentText];
    check.hidden = !selected;
    [row addSubview:check];
    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:34],
        [check.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-12],
        [check.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [check.widthAnchor constraintEqualToConstant:16],
        [check.heightAnchor constraintEqualToConstant:16],
    ]];
    return row;
}

- (void)buildGlassPopupPanelAnchoredToButton:(UIButton *)anchorButton
                                    panelOut:(UIView * __strong *)panelOut
                                 backdropOut:(UIView * __strong *)backdropOut
                                     blurOut:(UIVisualEffectView * __strong *)blurOut
                                     tintOut:(UIView * __strong *)tintOut
                                   borderOut:(UIView * __strong *)borderOut
                                  contentOut:(UIView * __strong *)contentOut
                            trailingClampOut:(NSLayoutConstraint * __strong *)trailingClampOut
                                   scrollOut:(UIScrollView * __strong *)scrollOut
                                    stackOut:(UIStackView * __strong *)stackOut
                                   heightOut:(NSLayoutConstraint * __strong *)heightOut {
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat radius = [theme radius:BNRadiusSurface];

    UIView *panel = [UIView new];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    panel.backgroundColor = UIColor.clearColor;
    panel.layer.cornerRadius = radius;
    panel.layer.shadowColor = UIColor.blackColor.CGColor;
    panel.layer.shadowOpacity = 0.0f;
    panel.layer.shadowRadius = 16.0;
    panel.layer.shadowOffset = CGSizeMake(0.0, 6.0);
    panel.hidden = YES;
    [self addSubview:panel];

    UIView *backdrop = [UIView new];
    backdrop.translatesAutoresizingMaskIntoConstraints = NO;
    backdrop.userInteractionEnabled = NO;
    backdrop.clipsToBounds = YES;
    backdrop.layer.cornerRadius = radius;
    [panel addSubview:backdrop];

    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:nil];
    blur.translatesAutoresizingMaskIntoConstraints = NO;
    blur.userInteractionEnabled = NO;
    [backdrop addSubview:blur];

    UIView *tint = [UIView new];
    tint.translatesAutoresizingMaskIntoConstraints = NO;
    tint.userInteractionEnabled = NO;
    tint.alpha = 0.0;
    [backdrop addSubview:tint];

    UIView *border = [UIView new];
    border.translatesAutoresizingMaskIntoConstraints = NO;
    border.userInteractionEnabled = NO;
    border.backgroundColor = UIColor.clearColor;
    border.layer.cornerRadius = radius;
    border.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    border.alpha = 0.0;
    [backdrop addSubview:border];

    UIView *content = [UIView new];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    content.clipsToBounds = YES;
    content.layer.cornerRadius = radius;
    content.alpha = 0.0;
    [panel addSubview:content];

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.showsVerticalScrollIndicator = YES;
    scroll.alwaysBounceVertical = NO;
    scroll.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    [content addSubview:scroll];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 0.0;
    [scroll addSubview:stack];

    CGFloat effectiveRight = self.fullscreen ? self.fullscreenControlsRightInset : 0.0;
    NSLayoutConstraint *centerX = [panel.centerXAnchor constraintEqualToAnchor:anchorButton.centerXAnchor];
    centerX.priority = 750;
    NSLayoutConstraint *trailingClamp = [panel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:(-8.0 - effectiveRight)];
    NSLayoutConstraint *heightConstraint = [scroll.heightAnchor constraintEqualToConstant:44.0];

    [NSLayoutConstraint activateConstraints:@[
        [panel.widthAnchor constraintEqualToConstant:136.0],
        [panel.bottomAnchor constraintEqualToAnchor:self.bottomBar.topAnchor constant:-8.0],
        centerX,
        [panel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:8.0],
        trailingClamp,

        [backdrop.topAnchor constraintEqualToAnchor:panel.topAnchor],
        [backdrop.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor],

        [blur.topAnchor constraintEqualToAnchor:backdrop.topAnchor],
        [blur.leadingAnchor constraintEqualToAnchor:backdrop.leadingAnchor],
        [blur.trailingAnchor constraintEqualToAnchor:backdrop.trailingAnchor],
        [blur.bottomAnchor constraintEqualToAnchor:backdrop.bottomAnchor],

        [tint.topAnchor constraintEqualToAnchor:backdrop.topAnchor],
        [tint.leadingAnchor constraintEqualToAnchor:backdrop.leadingAnchor],
        [tint.trailingAnchor constraintEqualToAnchor:backdrop.trailingAnchor],
        [tint.bottomAnchor constraintEqualToAnchor:backdrop.bottomAnchor],

        [border.topAnchor constraintEqualToAnchor:backdrop.topAnchor],
        [border.leadingAnchor constraintEqualToAnchor:backdrop.leadingAnchor],
        [border.trailingAnchor constraintEqualToAnchor:backdrop.trailingAnchor],
        [border.bottomAnchor constraintEqualToAnchor:backdrop.bottomAnchor],

        [content.topAnchor constraintEqualToAnchor:panel.topAnchor],
        [content.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],
        [content.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor],

        [scroll.topAnchor constraintEqualToAnchor:content.topAnchor constant:BNSpace8],
        [scroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:BNSpace8],
        [scroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-BNSpace8],
        [scroll.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-BNSpace8],
        heightConstraint,

        [stack.topAnchor constraintEqualToAnchor:scroll.topAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor],
        [stack.widthAnchor constraintEqualToAnchor:scroll.widthAnchor],
    ]];

    *panelOut = panel;
    *backdropOut = backdrop;
    *blurOut = blur;
    *tintOut = tint;
    *borderOut = border;
    *contentOut = content;
    *trailingClampOut = trailingClamp;
    *scrollOut = scroll;
    *stackOut = stack;
    *heightOut = heightConstraint;
}

- (UIButton *)glassChoiceRowWithTitle:(NSString *)title
                                  tag:(NSInteger)tag
                             selected:(BOOL)selected
                                muted:(BOOL)muted
                               target:(SEL)action {
    BNTheme *theme = [BNTheme sharedTheme];
    BNGlassMenuRowButton *row = [BNGlassMenuRowButton buttonWithType:UIButtonTypeCustom];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.tag = tag;
    row.glassSelected = selected;
    row.clipsToBounds = YES;
    row.layer.cornerRadius = [theme radius:BNRadiusControl];
    row.backgroundColor = selected ? [theme color:BNColorRolePlayerMenuSelectedBg] : UIColor.clearColor;
    row.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    row.contentEdgeInsets = UIEdgeInsetsMake(0, BNSpace8, 0, BNSpace8);
    row.titleLabel.font = [theme font:BNTextRolePlayerMenu];
    row.titleLabel.textAlignment = NSTextAlignmentCenter;
    row.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    row.titleLabel.adjustsFontSizeToFitWidth = YES;
    row.titleLabel.minimumScaleFactor = 0.85;
    UIColor *textColor = selected
        ? [theme color:BNColorRolePlayerMenuSelectedText]
        : (muted ? [theme color:BNColorRolePlayerMenuMutedText] : [theme color:BNColorRolePlayerMenuText]);
    [row setTitle:title forState:UIControlStateNormal];
    [row setTitleColor:textColor forState:UIControlStateNormal];
    [row addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [row.heightAnchor constraintEqualToConstant:44.0].active = YES;
    return row;
}

- (void)buildPlayerPanels {
    [self buildGlassPopupPanelAnchoredToButton:self.speedButton
                                      panelOut:&_speedPanel
                                   backdropOut:&_speedPanelBackdropView
                                       blurOut:&_speedPanelBlurView
                                       tintOut:&_speedPanelTintView
                                     borderOut:&_speedPanelBorderView
                                    contentOut:&_speedPanelContentView
                              trailingClampOut:&_speedPanelTrailingConstraint
                                     scrollOut:&_speedScroll
                                      stackOut:&_speedStack
                                     heightOut:&_speedHeightConstraint];
    _partsPanel = [self newPanelWithWidth:296 anchorView:self.partButton];
    _partsOuterStack = [self addStackToPanel:_partsPanel];
    _partsTableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _partsTableView.translatesAutoresizingMaskIntoConstraints = NO;
    _partsTableView.backgroundColor = UIColor.clearColor;
    _partsTableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _partsTableView.rowHeight = 36.0;
    _partsTableView.showsVerticalScrollIndicator = YES;
    _partsTableView.alwaysBounceVertical = NO;
    _partsTableView.dataSource = self;
    _partsTableView.delegate = self;
    _partsTableView.tableFooterView = [UIView new];
    [_partsTableView registerClass:BNPartRowCell.class forCellReuseIdentifier:@"BNPartRowCell"];
    [_partsOuterStack addArrangedSubview:_partsTableView];
    _partsHeightConstraint = [_partsTableView.heightAnchor constraintEqualToConstant:0];
    _partsHeightConstraint.active = YES;

    _subtitlePanel = [self newPanelWithWidth:286 anchorView:self.subtitleButton];
    _subtitleOuterStack = [self addStackToPanel:_subtitlePanel];
    _subtitleScroll = [UIScrollView new];
    _subtitleScroll.translatesAutoresizingMaskIntoConstraints = NO;
    _subtitleScroll.showsVerticalScrollIndicator = YES;
    _subtitleScroll.alwaysBounceVertical = NO;
    [_subtitleOuterStack addArrangedSubview:_subtitleScroll];
    _subtitleStack = [[UIStackView alloc] init];
    _subtitleStack.translatesAutoresizingMaskIntoConstraints = NO;
    _subtitleStack.axis = UILayoutConstraintAxisVertical;
    _subtitleStack.alignment = UIStackViewAlignmentFill;
    _subtitleStack.spacing = 2;
    [_subtitleScroll addSubview:_subtitleStack];
    [NSLayoutConstraint activateConstraints:@[
        [_subtitleStack.topAnchor constraintEqualToAnchor:_subtitleScroll.topAnchor],
        [_subtitleStack.leadingAnchor constraintEqualToAnchor:_subtitleScroll.leadingAnchor],
        [_subtitleStack.trailingAnchor constraintEqualToAnchor:_subtitleScroll.trailingAnchor],
        [_subtitleStack.bottomAnchor constraintEqualToAnchor:_subtitleScroll.bottomAnchor],
        [_subtitleStack.widthAnchor constraintEqualToAnchor:_subtitleScroll.widthAnchor],
    ]];
    _subtitleHeightConstraint = [_subtitleScroll.heightAnchor constraintEqualToConstant:0];
    _subtitleHeightConstraint.active = YES;

    [self buildMorePanel];
    [self updateUtilityButtons];
}

- (UIView *)moreCardContainer {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL reduceTransparency = UIAccessibilityIsReduceTransparencyEnabled();
    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = reduceTransparency
        ? [theme color:BNColorRoleSurface]
        : [[theme color:BNColorRoleSurface] colorWithAlphaComponent:theme.isDark ? 0.44 : 0.56];
    card.layer.cornerRadius = [theme radius:BNRadiusSurface];
    card.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    card.layer.borderColor = [[theme color:BNColorRoleDockGlassBorder] CGColor];
    card.clipsToBounds = YES;
    [self.moreCardViews addObject:card];
    return card;
}

- (UIView *)moreSectionBlockWithTitle:(NSString *)title
                         actionButton:(nullable UIButton *)actionButton
                                 card:(UIView *)card {
    BNTheme *theme = [BNTheme sharedTheme];
    UIView *block = [UIView new];
    block.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *titleLabel = [UILabel new];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.text = title;
    titleLabel.font = [theme font:BNTextRoleButton];
    titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    [self.moreSectionTitleLabels addObject:titleLabel];
    [block addSubview:titleLabel];
    [block addSubview:card];

    NSMutableArray<NSLayoutConstraint *> *constraints = [NSMutableArray arrayWithObjects:
        [titleLabel.topAnchor constraintEqualToAnchor:block.topAnchor constant:2],
        [titleLabel.leadingAnchor constraintEqualToAnchor:block.leadingAnchor constant:4],
        [card.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:6],
        [card.leadingAnchor constraintEqualToAnchor:block.leadingAnchor],
        [card.trailingAnchor constraintEqualToAnchor:block.trailingAnchor],
        [card.bottomAnchor constraintEqualToAnchor:block.bottomAnchor],
        nil];
    if (actionButton) {
        [block addSubview:actionButton];
        [constraints addObjectsFromArray:@[
            [actionButton.trailingAnchor constraintEqualToAnchor:block.trailingAnchor constant:-4],
            [actionButton.centerYAnchor constraintEqualToAnchor:titleLabel.centerYAnchor],
            [actionButton.heightAnchor constraintEqualToConstant:28],
            [titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:actionButton.leadingAnchor constant:-8],
        ]];
    } else {
        [constraints addObject:[titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:block.trailingAnchor constant:-4]];
    }
    [NSLayoutConstraint activateConstraints:constraints];
    return block;
}

- (void)buildMorePanel {
    BNTheme *theme = [BNTheme sharedTheme];
    _moreCardViews = [NSMutableArray array];
    _moreDividerViews = [NSMutableArray array];
    _moreSectionTitleLabels = [NSMutableArray array];
    _moreRowTitleLabels = [NSMutableArray array];

    _morePanel = [UIView new];
    _morePanel.translatesAutoresizingMaskIntoConstraints = NO;
    _morePanel.backgroundColor = UIColor.clearColor;
    _morePanel.layer.cornerRadius = [theme radius:BNRadiusSurface];
    _morePanel.layer.shadowColor = UIColor.blackColor.CGColor;
    _morePanel.layer.shadowOpacity = 0.0f;
    _morePanel.layer.shadowRadius = 18;
    _morePanel.layer.shadowOffset = CGSizeMake(0, 8);
    _morePanel.hidden = YES;
    [self addSubview:_morePanel];

    _morePanelBackdropView = [UIView new];
    _morePanelBackdropView.translatesAutoresizingMaskIntoConstraints = NO;
    _morePanelBackdropView.userInteractionEnabled = NO;
    _morePanelBackdropView.clipsToBounds = YES;
    _morePanelBackdropView.layer.cornerRadius = [theme radius:BNRadiusSurface];
    [_morePanel insertSubview:_morePanelBackdropView atIndex:0];

    _morePanelBlurView = [[UIVisualEffectView alloc] initWithEffect:nil];
    _morePanelBlurView.translatesAutoresizingMaskIntoConstraints = NO;
    _morePanelBlurView.userInteractionEnabled = NO;
    [_morePanelBackdropView addSubview:_morePanelBlurView];

    _morePanelTintView = [UIView new];
    _morePanelTintView.translatesAutoresizingMaskIntoConstraints = NO;
    _morePanelTintView.userInteractionEnabled = NO;
    _morePanelTintView.alpha = 0.0;
    [_morePanelBackdropView addSubview:_morePanelTintView];
    _morePanelBlurStyleApplied = -1;

    _morePanelBorderView = [UIView new];
    _morePanelBorderView.translatesAutoresizingMaskIntoConstraints = NO;
    _morePanelBorderView.userInteractionEnabled = NO;
    _morePanelBorderView.backgroundColor = UIColor.clearColor;
    _morePanelBorderView.layer.cornerRadius = [theme radius:BNRadiusSurface];
    _morePanelBorderView.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    _morePanelBorderView.alpha = 0.0;
    [_morePanelBackdropView addSubview:_morePanelBorderView];

    _morePanelContentView = [UIView new];
    _morePanelContentView.translatesAutoresizingMaskIntoConstraints = NO;
    _morePanelContentView.clipsToBounds = YES;
    _morePanelContentView.layer.cornerRadius = [theme radius:BNRadiusSurface];
    _morePanelContentView.alpha = 0.0;
    [_morePanel addSubview:_morePanelContentView];

    CGFloat effectiveRight = self.fullscreen ? self.fullscreenControlsRightInset : 0.0;
    _morePanelTrailingConstraint = [_morePanel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:(-10.0 - effectiveRight)];
    NSLayoutConstraint *preferredWidth = [_morePanel.widthAnchor constraintEqualToConstant:316];
    preferredWidth.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [_morePanel.topAnchor constraintEqualToAnchor:self.topAnchor constant:10],
        [_morePanel.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-10],
        _morePanelTrailingConstraint,
        preferredWidth,
        [_morePanel.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-20],
        [_morePanel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:10],

        [_morePanelBackdropView.topAnchor constraintEqualToAnchor:_morePanel.topAnchor],
        [_morePanelBackdropView.leadingAnchor constraintEqualToAnchor:_morePanel.leadingAnchor],
        [_morePanelBackdropView.trailingAnchor constraintEqualToAnchor:_morePanel.trailingAnchor],
        [_morePanelBackdropView.bottomAnchor constraintEqualToAnchor:_morePanel.bottomAnchor],

        [_morePanelBlurView.topAnchor constraintEqualToAnchor:_morePanelBackdropView.topAnchor],
        [_morePanelBlurView.leadingAnchor constraintEqualToAnchor:_morePanelBackdropView.leadingAnchor],
        [_morePanelBlurView.trailingAnchor constraintEqualToAnchor:_morePanelBackdropView.trailingAnchor],
        [_morePanelBlurView.bottomAnchor constraintEqualToAnchor:_morePanelBackdropView.bottomAnchor],

        [_morePanelTintView.topAnchor constraintEqualToAnchor:_morePanelBackdropView.topAnchor],
        [_morePanelTintView.leadingAnchor constraintEqualToAnchor:_morePanelBackdropView.leadingAnchor],
        [_morePanelTintView.trailingAnchor constraintEqualToAnchor:_morePanelBackdropView.trailingAnchor],
        [_morePanelTintView.bottomAnchor constraintEqualToAnchor:_morePanelBackdropView.bottomAnchor],

        [_morePanelBorderView.topAnchor constraintEqualToAnchor:_morePanelBackdropView.topAnchor],
        [_morePanelBorderView.leadingAnchor constraintEqualToAnchor:_morePanelBackdropView.leadingAnchor],
        [_morePanelBorderView.trailingAnchor constraintEqualToAnchor:_morePanelBackdropView.trailingAnchor],
        [_morePanelBorderView.bottomAnchor constraintEqualToAnchor:_morePanelBackdropView.bottomAnchor],

        [_morePanelContentView.topAnchor constraintEqualToAnchor:_morePanel.topAnchor],
        [_morePanelContentView.leadingAnchor constraintEqualToAnchor:_morePanel.leadingAnchor],
        [_morePanelContentView.trailingAnchor constraintEqualToAnchor:_morePanel.trailingAnchor],
        [_morePanelContentView.bottomAnchor constraintEqualToAnchor:_morePanel.bottomAnchor],
    ]];

    _moreHeaderView = [UIView new];
    _moreHeaderView.translatesAutoresizingMaskIntoConstraints = NO;
    [_morePanelContentView addSubview:_moreHeaderView];

    _moreHeaderTitleLabel = [UILabel new];
    _moreHeaderTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _moreHeaderTitleLabel.text = @"更多设置";
    _moreHeaderTitleLabel.font = [theme font:BNTextRoleButton];
    _moreHeaderTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    [_moreHeaderView addSubview:_moreHeaderTitleLabel];

    _moreCloseButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _moreCloseButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_moreCloseButton setImage:[theme iconNamed:@"close" size:16 filled:NO] forState:UIControlStateNormal];
    _moreCloseButton.tintColor = [theme color:BNColorRoleTextSecondary];
    _moreCloseButton.accessibilityLabel = @"关闭更多设置";
    [_moreCloseButton addTarget:self action:@selector(hideAllPanels) forControlEvents:UIControlEventTouchUpInside];
    [_moreHeaderView addSubview:_moreCloseButton];

    _moreHeaderDivider = [UIView new];
    _moreHeaderDivider.translatesAutoresizingMaskIntoConstraints = NO;
    _moreHeaderDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    [_morePanelContentView addSubview:_moreHeaderDivider];

    _moreScrollView = [UIScrollView new];
    _moreScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _moreScrollView.showsVerticalScrollIndicator = YES;
    _moreScrollView.alwaysBounceVertical = NO;
    [_morePanelContentView addSubview:_moreScrollView];

    _moreStack = [[UIStackView alloc] init];
    _moreStack.translatesAutoresizingMaskIntoConstraints = NO;
    _moreStack.axis = UILayoutConstraintAxisVertical;
    _moreStack.alignment = UIStackViewAlignmentFill;
    _moreStack.spacing = 12;
    [_moreScrollView addSubview:_moreStack];

    [NSLayoutConstraint activateConstraints:@[
        [_moreHeaderView.topAnchor constraintEqualToAnchor:_morePanelContentView.topAnchor],
        [_moreHeaderView.leadingAnchor constraintEqualToAnchor:_morePanelContentView.leadingAnchor],
        [_moreHeaderView.trailingAnchor constraintEqualToAnchor:_morePanelContentView.trailingAnchor],
        [_moreHeaderView.heightAnchor constraintEqualToConstant:40],

        [_moreHeaderTitleLabel.leadingAnchor constraintEqualToAnchor:_moreHeaderView.leadingAnchor constant:14],
        [_moreHeaderTitleLabel.centerYAnchor constraintEqualToAnchor:_moreHeaderView.centerYAnchor],
        [_moreHeaderTitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_moreCloseButton.leadingAnchor constant:-4],

        [_moreCloseButton.trailingAnchor constraintEqualToAnchor:_moreHeaderView.trailingAnchor constant:-2],
        [_moreCloseButton.centerYAnchor constraintEqualToAnchor:_moreHeaderView.centerYAnchor],
        [_moreCloseButton.widthAnchor constraintEqualToConstant:44],
        [_moreCloseButton.heightAnchor constraintEqualToConstant:44],

        [_moreHeaderDivider.topAnchor constraintEqualToAnchor:_moreHeaderView.bottomAnchor],
        [_moreHeaderDivider.leadingAnchor constraintEqualToAnchor:_morePanelContentView.leadingAnchor],
        [_moreHeaderDivider.trailingAnchor constraintEqualToAnchor:_morePanelContentView.trailingAnchor],
        [_moreHeaderDivider.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],

        [_moreScrollView.topAnchor constraintEqualToAnchor:_moreHeaderDivider.bottomAnchor],
        [_moreScrollView.leadingAnchor constraintEqualToAnchor:_morePanelContentView.leadingAnchor],
        [_moreScrollView.trailingAnchor constraintEqualToAnchor:_morePanelContentView.trailingAnchor],
        [_moreScrollView.bottomAnchor constraintEqualToAnchor:_morePanelContentView.bottomAnchor],

        [_moreStack.topAnchor constraintEqualToAnchor:_moreScrollView.topAnchor constant:10],
        [_moreStack.leadingAnchor constraintEqualToAnchor:_moreScrollView.leadingAnchor constant:10],
        [_moreStack.trailingAnchor constraintEqualToAnchor:_moreScrollView.trailingAnchor constant:-10],
        [_moreStack.bottomAnchor constraintEqualToAnchor:_moreScrollView.bottomAnchor constant:-12],
        [_moreStack.widthAnchor constraintEqualToAnchor:_moreScrollView.widthAnchor constant:-20],
    ]];

    [self setupMorePanelSections];
}

- (void)setupMorePanelSections {
    BNTheme *theme = [BNTheme sharedTheme];

    // Section 1: Background playback + media info
    UIView *bgCard = [self moreCardContainer];
    UIView *bgRow = [UIView new];
    bgRow.translatesAutoresizingMaskIntoConstraints = NO;
    [bgCard addSubview:bgRow];

    _bgPlaybackIconView = [[UIImageView alloc] initWithImage:[theme iconNamed:@"headphones" size:18 filled:NO]];
    _bgPlaybackIconView.translatesAutoresizingMaskIntoConstraints = NO;
    _bgPlaybackIconView.contentMode = UIViewContentModeScaleAspectFit;
    _bgPlaybackIconView.tintColor = [theme color:BNColorRoleTextSecondary];
    [bgRow addSubview:_bgPlaybackIconView];

    _bgPlaybackTitleLabel = [UILabel new];
    _bgPlaybackTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _bgPlaybackTitleLabel.text = @"后台播放（听视频）";
    _bgPlaybackTitleLabel.font = [theme font:BNTextRoleButton];
    _bgPlaybackTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    [bgRow addSubview:_bgPlaybackTitleLabel];

    _bgPlaybackSubtitleLabel = [UILabel new];
    _bgPlaybackSubtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _bgPlaybackSubtitleLabel.font = [theme font:BNTextRoleMicro];
    _bgPlaybackSubtitleLabel.textColor = [theme color:BNColorRoleTextSecondary];
    _bgPlaybackSubtitleLabel.numberOfLines = 2;
    [bgRow addSubview:_bgPlaybackSubtitleLabel];

    _bgPlaybackSwitch = [[UISwitch alloc] initWithFrame:CGRectZero];
    _bgPlaybackSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    _bgPlaybackSwitch.onTintColor = [theme color:BNColorRoleAccent];
    [_bgPlaybackSwitch addTarget:self action:@selector(bgPlaybackSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    [bgRow addSubview:_bgPlaybackSwitch];

    UIView *bgDivider = [UIView new];
    bgDivider.translatesAutoresizingMaskIntoConstraints = NO;
    bgDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    [self.moreDividerViews addObject:bgDivider];
    [bgCard addSubview:bgDivider];

    _moreMediaInfoButton = [BNPanelRowButton buttonWithType:UIButtonTypeCustom];
    _moreMediaInfoButton.translatesAutoresizingMaskIntoConstraints = NO;
    _moreMediaInfoButton.accessibilityLabel = @"视频统计信息";
    [_moreMediaInfoButton addTarget:self action:@selector(moreMediaInfoTapped:) forControlEvents:UIControlEventTouchUpInside];
    [bgCard addSubview:_moreMediaInfoButton];

    _moreMediaInfoLabel = [UILabel new];
    _moreMediaInfoLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _moreMediaInfoLabel.text = @"视频统计信息";
    _moreMediaInfoLabel.font = [theme font:BNTextRoleMeta];
    _moreMediaInfoLabel.textColor = [theme color:BNColorRoleTextPrimary];
    _moreMediaInfoLabel.userInteractionEnabled = NO;
    [_moreMediaInfoButton addSubview:_moreMediaInfoLabel];

    _moreMediaInfoChevron = [[UIImageView alloc] initWithImage:[theme iconNamed:@"chevron-right" size:16 filled:NO]];
    _moreMediaInfoChevron.translatesAutoresizingMaskIntoConstraints = NO;
    _moreMediaInfoChevron.contentMode = UIViewContentModeScaleAspectFit;
    _moreMediaInfoChevron.tintColor = [theme color:BNColorRoleTextTertiary];
    _moreMediaInfoChevron.userInteractionEnabled = NO;
    [_moreMediaInfoButton addSubview:_moreMediaInfoChevron];

    _airplayContainerView = [UIView new];
    _airplayContainerView.translatesAutoresizingMaskIntoConstraints = NO;
    _airplayContainerView.clipsToBounds = YES;
    [bgCard addSubview:_airplayContainerView];

    UIView *airplayDivider = [UIView new];
    airplayDivider.translatesAutoresizingMaskIntoConstraints = NO;
    airplayDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    [self.moreDividerViews addObject:airplayDivider];
    [_airplayContainerView addSubview:airplayDivider];

    UIView *airplayRow = [UIView new];
    airplayRow.translatesAutoresizingMaskIntoConstraints = NO;
    [_airplayContainerView addSubview:airplayRow];

    _airplayTitleLabel = [UILabel new];
    _airplayTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _airplayTitleLabel.text = @"隔空播放 (AirPlay)";
    _airplayTitleLabel.font = [theme font:BNTextRoleMeta];
    _airplayTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    [airplayRow addSubview:_airplayTitleLabel];

    _airplaySubtitleLabel = [UILabel new];
    _airplaySubtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _airplaySubtitleLabel.text = @"选择音频或投屏输出设备";
    _airplaySubtitleLabel.font = [theme font:BNTextRoleMicro];
    _airplaySubtitleLabel.textColor = [theme color:BNColorRoleTextSecondary];
    [airplayRow addSubview:_airplaySubtitleLabel];

    _airplayRouteView = [[MPVolumeView alloc] initWithFrame:CGRectZero];
    _airplayRouteView.translatesAutoresizingMaskIntoConstraints = NO;
    _airplayRouteView.showsVolumeSlider = NO;
    _airplayRouteView.showsRouteButton = YES;
    _airplayRouteView.tintColor = [theme color:BNColorRoleAccent];
    [airplayRow addSubview:_airplayRouteView];

    _airplayCollapsedHeightConstraint = [_airplayContainerView.heightAnchor constraintEqualToConstant:0.0];
    NSLayoutConstraint *airplayRowBottom = [airplayRow.bottomAnchor constraintEqualToAnchor:_airplayContainerView.bottomAnchor];
    airplayRowBottom.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *airplayRowMinHeight = [airplayRow.heightAnchor constraintGreaterThanOrEqualToConstant:48];
    airplayRowMinHeight.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        [bgRow.topAnchor constraintEqualToAnchor:bgCard.topAnchor],
        [bgRow.leadingAnchor constraintEqualToAnchor:bgCard.leadingAnchor],
        [bgRow.trailingAnchor constraintEqualToAnchor:bgCard.trailingAnchor],
        [bgRow.heightAnchor constraintGreaterThanOrEqualToConstant:56],

        [_bgPlaybackIconView.leadingAnchor constraintEqualToAnchor:bgRow.leadingAnchor constant:12],
        [_bgPlaybackIconView.centerYAnchor constraintEqualToAnchor:bgRow.centerYAnchor],
        [_bgPlaybackIconView.widthAnchor constraintEqualToConstant:18],
        [_bgPlaybackIconView.heightAnchor constraintEqualToConstant:18],

        [_bgPlaybackSwitch.trailingAnchor constraintEqualToAnchor:bgRow.trailingAnchor constant:-12],
        [_bgPlaybackSwitch.centerYAnchor constraintEqualToAnchor:bgRow.centerYAnchor],

        [_bgPlaybackTitleLabel.topAnchor constraintEqualToAnchor:bgRow.topAnchor constant:10],
        [_bgPlaybackTitleLabel.leadingAnchor constraintEqualToAnchor:_bgPlaybackIconView.trailingAnchor constant:10],
        [_bgPlaybackTitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_bgPlaybackSwitch.leadingAnchor constant:-10],

        [_bgPlaybackSubtitleLabel.topAnchor constraintEqualToAnchor:_bgPlaybackTitleLabel.bottomAnchor constant:2],
        [_bgPlaybackSubtitleLabel.leadingAnchor constraintEqualToAnchor:_bgPlaybackTitleLabel.leadingAnchor],
        [_bgPlaybackSubtitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_bgPlaybackSwitch.leadingAnchor constant:-10],
        [_bgPlaybackSubtitleLabel.bottomAnchor constraintEqualToAnchor:bgRow.bottomAnchor constant:-10],

        [bgDivider.topAnchor constraintEqualToAnchor:bgRow.bottomAnchor],
        [bgDivider.leadingAnchor constraintEqualToAnchor:bgCard.leadingAnchor constant:12],
        [bgDivider.trailingAnchor constraintEqualToAnchor:bgCard.trailingAnchor constant:-12],
        [bgDivider.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],

        [_moreMediaInfoButton.topAnchor constraintEqualToAnchor:bgDivider.bottomAnchor],
        [_moreMediaInfoButton.leadingAnchor constraintEqualToAnchor:bgCard.leadingAnchor],
        [_moreMediaInfoButton.trailingAnchor constraintEqualToAnchor:bgCard.trailingAnchor],
        [_moreMediaInfoButton.heightAnchor constraintEqualToConstant:40],

        [_moreMediaInfoLabel.leadingAnchor constraintEqualToAnchor:_moreMediaInfoButton.leadingAnchor constant:12],
        [_moreMediaInfoLabel.centerYAnchor constraintEqualToAnchor:_moreMediaInfoButton.centerYAnchor],
        [_moreMediaInfoLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_moreMediaInfoChevron.leadingAnchor constant:-8],

        [_moreMediaInfoChevron.trailingAnchor constraintEqualToAnchor:_moreMediaInfoButton.trailingAnchor constant:-12],
        [_moreMediaInfoChevron.centerYAnchor constraintEqualToAnchor:_moreMediaInfoButton.centerYAnchor],
        [_moreMediaInfoChevron.widthAnchor constraintEqualToConstant:14],
        [_moreMediaInfoChevron.heightAnchor constraintEqualToConstant:14],

        [_airplayContainerView.topAnchor constraintEqualToAnchor:_moreMediaInfoButton.bottomAnchor],
        [_airplayContainerView.leadingAnchor constraintEqualToAnchor:bgCard.leadingAnchor],
        [_airplayContainerView.trailingAnchor constraintEqualToAnchor:bgCard.trailingAnchor],
        [_airplayContainerView.bottomAnchor constraintEqualToAnchor:bgCard.bottomAnchor],

        [airplayDivider.topAnchor constraintEqualToAnchor:_airplayContainerView.topAnchor],
        [airplayDivider.leadingAnchor constraintEqualToAnchor:_airplayContainerView.leadingAnchor constant:12],
        [airplayDivider.trailingAnchor constraintEqualToAnchor:_airplayContainerView.trailingAnchor constant:-12],
        [airplayDivider.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],

        [airplayRow.topAnchor constraintEqualToAnchor:airplayDivider.bottomAnchor],
        [airplayRow.leadingAnchor constraintEqualToAnchor:_airplayContainerView.leadingAnchor],
        [airplayRow.trailingAnchor constraintEqualToAnchor:_airplayContainerView.trailingAnchor],
        airplayRowBottom,
        airplayRowMinHeight,

        [_airplayTitleLabel.topAnchor constraintEqualToAnchor:airplayRow.topAnchor constant:8],
        [_airplayTitleLabel.leadingAnchor constraintEqualToAnchor:airplayRow.leadingAnchor constant:12],
        [_airplayTitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_airplayRouteView.leadingAnchor constant:-8],

        [_airplaySubtitleLabel.topAnchor constraintEqualToAnchor:_airplayTitleLabel.bottomAnchor constant:2],
        [_airplaySubtitleLabel.leadingAnchor constraintEqualToAnchor:_airplayTitleLabel.leadingAnchor],
        [_airplaySubtitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_airplayRouteView.leadingAnchor constant:-8],
        [_airplaySubtitleLabel.bottomAnchor constraintEqualToAnchor:airplayRow.bottomAnchor constant:-8],

        [_airplayRouteView.trailingAnchor constraintEqualToAnchor:airplayRow.trailingAnchor constant:-10],
        [_airplayRouteView.centerYAnchor constraintEqualToAnchor:airplayRow.centerYAnchor],
        [_airplayRouteView.widthAnchor constraintEqualToConstant:36],
        [_airplayRouteView.heightAnchor constraintEqualToConstant:32],
    ]];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(airplayRoutesAvailableChanged:)
                                                 name:MPVolumeViewWirelessRoutesAvailableDidChangeNotification
                                               object:_airplayRouteView];
    [self syncAirPlayRowVisibility];
    [_moreStack addArrangedSubview:bgCard];

    // Section 2: Audio loudness normalization
    UIView *audioCard = [self moreCardContainer];
    _audioSegmented = [self danmakuSegmentedControlWithItems:@[@"标准", @"高动态", @"关闭"]];
    [_audioSegmented addTarget:self action:@selector(audioModeChanged:) forControlEvents:UIControlEventValueChanged];
    [audioCard addSubview:_audioSegmented];

    _audioStatusLabel = [UILabel new];
    _audioStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _audioStatusLabel.font = [theme font:BNTextRoleMicro];
    _audioStatusLabel.textColor = [theme color:BNColorRoleTextSecondary];
    _audioStatusLabel.numberOfLines = 2;
    [audioCard addSubview:_audioStatusLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_audioSegmented.topAnchor constraintEqualToAnchor:audioCard.topAnchor constant:10],
        [_audioSegmented.leadingAnchor constraintEqualToAnchor:audioCard.leadingAnchor constant:10],
        [_audioSegmented.trailingAnchor constraintEqualToAnchor:audioCard.trailingAnchor constant:-10],
        [_audioSegmented.heightAnchor constraintEqualToConstant:28],

        [_audioStatusLabel.topAnchor constraintEqualToAnchor:_audioSegmented.bottomAnchor constant:8],
        [_audioStatusLabel.leadingAnchor constraintEqualToAnchor:audioCard.leadingAnchor constant:10],
        [_audioStatusLabel.trailingAnchor constraintEqualToAnchor:audioCard.trailingAnchor constant:-10],
        [_audioStatusLabel.bottomAnchor constraintEqualToAnchor:audioCard.bottomAnchor constant:-10],
    ]];
    [_moreStack addArrangedSubview:[self moreSectionBlockWithTitle:@"音效 · 音量均衡"
                                                      actionButton:nil
                                                              card:audioCard]];

    // Section 3: Danmaku settings
    _moreResetDanmakuButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _moreResetDanmakuButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_moreResetDanmakuButton setTitle:@"恢复默认" forState:UIControlStateNormal];
    _moreResetDanmakuButton.titleLabel.font = [theme font:BNTextRoleMicro];
    [_moreResetDanmakuButton setTitleColor:[theme color:BNColorRoleTextTertiary] forState:UIControlStateNormal];
    [_moreResetDanmakuButton addTarget:self action:@selector(resetDanmakuSettings) forControlEvents:UIControlEventTouchUpInside];

    UIView *danmakuCard = [self moreCardContainer];
    UIStackView *danmakuStack = [[UIStackView alloc] init];
    danmakuStack.translatesAutoresizingMaskIntoConstraints = NO;
    danmakuStack.axis = UILayoutConstraintAxisVertical;
    danmakuStack.alignment = UIStackViewAlignmentFill;
    danmakuStack.spacing = 2;
    [danmakuCard addSubview:danmakuStack];
    [NSLayoutConstraint activateConstraints:@[
        [danmakuStack.topAnchor constraintEqualToAnchor:danmakuCard.topAnchor constant:6],
        [danmakuStack.leadingAnchor constraintEqualToAnchor:danmakuCard.leadingAnchor constant:2],
        [danmakuStack.trailingAnchor constraintEqualToAnchor:danmakuCard.trailingAnchor constant:-2],
        [danmakuStack.bottomAnchor constraintEqualToAnchor:danmakuCard.bottomAnchor constant:-6],
    ]];

    UIView *toggleRow = [UIView new];
    UILabel *toggleLabel = [UILabel new];
    toggleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    toggleLabel.text = @"弹幕开关";
    toggleLabel.font = [theme font:BNTextRoleMeta];
    toggleLabel.textColor = [theme color:BNColorRoleTextSecondary];
    [self.moreRowTitleLabels addObject:toggleLabel];
    [toggleRow addSubview:toggleLabel];
    _danmakuSwitch = [[UISwitch alloc] initWithFrame:CGRectZero];
    _danmakuSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    _danmakuSwitch.onTintColor = [theme color:BNColorRoleAccent];
    [_danmakuSwitch addTarget:self action:@selector(danmakuSettingsChanged) forControlEvents:UIControlEventValueChanged];
    [toggleRow addSubview:_danmakuSwitch];
    [NSLayoutConstraint activateConstraints:@[
        [toggleRow.heightAnchor constraintEqualToConstant:36],
        [toggleLabel.leadingAnchor constraintEqualToAnchor:toggleRow.leadingAnchor constant:10],
        [toggleLabel.centerYAnchor constraintEqualToAnchor:toggleRow.centerYAnchor],
        [_danmakuSwitch.trailingAnchor constraintEqualToAnchor:toggleRow.trailingAnchor constant:-10],
        [_danmakuSwitch.centerYAnchor constraintEqualToAnchor:toggleRow.centerYAnchor],
    ]];
    [danmakuStack addArrangedSubview:toggleRow];

    _danmakuAreaControl = [self danmakuSegmentedControlWithItems:@[@"1/4", @"1/2", @"3/4", @"全屏"]];
    [danmakuStack addArrangedSubview:[self danmakuRowWithTitle:@"显示区域" control:_danmakuAreaControl]];

    UIView *opacityRow = [UIView new];
    UILabel *opacityLabel = [UILabel new];
    opacityLabel.translatesAutoresizingMaskIntoConstraints = NO;
    opacityLabel.text = @"透明度";
    opacityLabel.font = [theme font:BNTextRoleMeta];
    opacityLabel.textColor = [theme color:BNColorRoleTextSecondary];
    [self.moreRowTitleLabels addObject:opacityLabel];
    [opacityRow addSubview:opacityLabel];
    _danmakuOpacitySlider = [UISlider new];
    _danmakuOpacitySlider.translatesAutoresizingMaskIntoConstraints = NO;
    _danmakuOpacitySlider.minimumValue = 0.2;
    _danmakuOpacitySlider.maximumValue = 1.0;
    _danmakuOpacitySlider.minimumTrackTintColor = [theme color:BNColorRoleAccent];
    [_danmakuOpacitySlider addTarget:self action:@selector(danmakuSettingsChanged) forControlEvents:UIControlEventValueChanged];
    [opacityRow addSubview:_danmakuOpacitySlider];
    _danmakuOpacityValue = [UILabel new];
    _danmakuOpacityValue.translatesAutoresizingMaskIntoConstraints = NO;
    _danmakuOpacityValue.textAlignment = NSTextAlignmentRight;
    _danmakuOpacityValue.font = [theme monospacedFont:BNTextRoleMicro];
    _danmakuOpacityValue.textColor = [theme color:BNColorRoleTextSecondary];
    [opacityRow addSubview:_danmakuOpacityValue];
    [NSLayoutConstraint activateConstraints:@[
        [opacityRow.heightAnchor constraintEqualToConstant:34],
        [opacityLabel.leadingAnchor constraintEqualToAnchor:opacityRow.leadingAnchor constant:10],
        [opacityLabel.centerYAnchor constraintEqualToAnchor:opacityRow.centerYAnchor],
        [opacityLabel.widthAnchor constraintEqualToConstant:58],
        [_danmakuOpacityValue.trailingAnchor constraintEqualToAnchor:opacityRow.trailingAnchor constant:-10],
        [_danmakuOpacityValue.centerYAnchor constraintEqualToAnchor:opacityRow.centerYAnchor],
        [_danmakuOpacityValue.widthAnchor constraintEqualToConstant:38],
        [_danmakuOpacitySlider.leadingAnchor constraintEqualToAnchor:opacityLabel.trailingAnchor constant:6],
        [_danmakuOpacitySlider.trailingAnchor constraintEqualToAnchor:_danmakuOpacityValue.leadingAnchor constant:-6],
        [_danmakuOpacitySlider.centerYAnchor constraintEqualToAnchor:opacityRow.centerYAnchor],
    ]];
    [danmakuStack addArrangedSubview:opacityRow];

    _danmakuFontControl = [self danmakuSegmentedControlWithItems:@[@"小", @"标准", @"大"]];
    [danmakuStack addArrangedSubview:[self danmakuRowWithTitle:@"字号" control:_danmakuFontControl]];

    _danmakuSpeedControl = [self danmakuSegmentedControlWithItems:@[@"慢", @"1.0×", @"1.25×", @"快"]];
    [danmakuStack addArrangedSubview:[self danmakuRowWithTitle:@"速度" control:_danmakuSpeedControl]];

    _danmakuDensityControl = [self danmakuSegmentedControlWithItems:@[@"少", @"标准", @"多"]];
    [danmakuStack addArrangedSubview:[self danmakuRowWithTitle:@"密度" control:_danmakuDensityControl]];

    _moreDanmakuSectionView = [self moreSectionBlockWithTitle:@"弹幕设置"
                                                 actionButton:_moreResetDanmakuButton
                                                         card:danmakuCard];
    [_moreStack addArrangedSubview:_moreDanmakuSectionView];
    [self refreshMorePanel];
}

- (nullable UIBlurEffect *)desiredBlurEffectForPanel:(UIView *)panel {
    if (UIAccessibilityIsReduceTransparencyEnabled()) return nil;
    if (panel == self.morePanel) {
        return [UIBlurEffect effectWithStyle:[BNTheme sharedTheme].isDark ? UIBlurEffectStyleDark : UIBlurEffectStyleLight];
    }
    if (panel == self.qualityPanel || panel == self.speedPanel) {
        return [UIBlurEffect effectWithStyle:UIBlurEffectStyleDark];
    }
    return nil;
}

- (void)reduceTransparencyChanged:(NSNotification *)note {
    (void)note;
    [self applyThemeToGlassMenus];
    [self applyThemeToMorePanel];
}

- (void)applyThemeToGlassMenus {
    if (!self.panelsBuilt) return;
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL reduceTransparency = UIAccessibilityIsReduceTransparencyEnabled();
    UIColor *tintColor = reduceTransparency
        ? [theme color:BNColorRolePlayerMenuScrimOpaque]
        : [theme color:BNColorRolePlayerMenuScrim];
    UIColor *borderColor = [theme color:BNColorRolePlayerMenuBorder];
    for (UIView *panel in @[self.qualityPanel, self.speedPanel]) {
        UIVisualEffectView *blur = (panel == self.qualityPanel) ? self.qualityPanelBlurView : self.speedPanelBlurView;
        UIView *tintView = (panel == self.qualityPanel) ? self.qualityPanelTintView : self.speedPanelTintView;
        UIView *borderView = (panel == self.qualityPanel) ? self.qualityPanelBorderView : self.speedPanelBorderView;
        if (tintView) tintView.backgroundColor = tintColor;
        if (borderView) borderView.layer.borderColor = borderColor.CGColor;
        if (blur) {
            blur.hidden = reduceTransparency;
            if (!panel.hidden && ((panel == self.qualityPanel && self.visiblePanel == 1) || (panel == self.speedPanel && self.visiblePanel == 2))) {
                blur.effect = [self desiredBlurEffectForPanel:panel];
            } else {
                blur.effect = nil;
            }
        }
    }
    if (self.visiblePanel == 1) {
        [self rebuildQualityRows];
    } else if (self.visiblePanel == 2) {
        [self rebuildSpeedRows];
    }
}

- (void)applyThemeToMorePanel {
    if (!self.panelsBuilt) return;
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL reduceTransparency = UIAccessibilityIsReduceTransparencyEnabled();
    NSInteger targetStyle = reduceTransparency ? -2 : (theme.isDark ? 1 : 0);
    self.morePanelBlurStyleApplied = targetStyle;
    if (self.morePanelBlurView) {
        self.morePanelBlurView.hidden = reduceTransparency;
        if (!self.morePanel.hidden && self.visiblePanel == 7) {
            self.morePanelBlurView.effect = [self desiredBlurEffectForPanel:self.morePanel];
        } else {
            self.morePanelBlurView.effect = nil;
        }
    }
    if (self.morePanelBorderView) {
        self.morePanelBorderView.layer.borderColor = [[theme color:BNColorRoleDockGlassBorder] CGColor];
    }
    if (self.morePanelTintView) {
        self.morePanelTintView.backgroundColor = reduceTransparency
            ? [theme color:BNColorRoleBackgroundElevated]
            : [theme color:BNColorRoleDockGlassTint];
    }
    self.moreHeaderTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.moreCloseButton.tintColor = [theme color:BNColorRoleTextSecondary];
    UIColor *softSeparator = [[theme color:BNColorRoleSeparator] colorWithAlphaComponent:theme.isDark ? 0.65 : 0.72];
    self.moreHeaderDivider.backgroundColor = softSeparator;
    UIColor *cardFill = reduceTransparency
        ? [theme color:BNColorRoleSurface]
        : [[theme color:BNColorRoleSurface] colorWithAlphaComponent:theme.isDark ? 0.44 : 0.56];
    for (UIView *card in self.moreCardViews) {
        card.backgroundColor = cardFill;
        card.layer.borderColor = [[theme color:BNColorRoleDockGlassBorder] CGColor];
    }
    for (UIView *divider in self.moreDividerViews) {
        divider.backgroundColor = softSeparator;
    }
    for (UILabel *label in self.moreSectionTitleLabels) {
        label.textColor = [theme color:BNColorRoleTextPrimary];
    }
    for (UILabel *label in self.moreRowTitleLabels) {
        label.textColor = [theme color:BNColorRoleTextSecondary];
    }
    self.bgPlaybackTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.bgPlaybackSwitch.onTintColor = [theme color:BNColorRoleAccent];
    self.moreMediaInfoLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.moreMediaInfoChevron.tintColor = [theme color:BNColorRoleTextTertiary];
    self.airplayTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.airplaySubtitleLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.airplayRouteView.tintColor = [theme color:BNColorRoleAccent];
    [self.moreResetDanmakuButton setTitleColor:[theme color:BNColorRoleTextTertiary] forState:UIControlStateNormal];

    NSDictionary *normalText = @{
        NSForegroundColorAttributeName: [theme color:BNColorRoleTextSecondary],
        NSFontAttributeName: [theme font:BNTextRoleMicro],
    };
    NSDictionary *selectedText = @{
        NSForegroundColorAttributeName: [theme color:BNColorRoleOnAccent],
        NSFontAttributeName: [theme font:BNTextRoleMicro],
    };
    for (UISegmentedControl *seg in @[self.audioSegmented, self.danmakuAreaControl, self.danmakuFontControl, self.danmakuSpeedControl, self.danmakuDensityControl]) {
        seg.tintColor = [theme color:BNColorRoleAccent];
        [seg setTitleTextAttributes:normalText forState:UIControlStateNormal];
        [seg setTitleTextAttributes:selectedText forState:UIControlStateSelected];
    }
    self.audioStatusLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.danmakuSwitch.onTintColor = [theme color:BNColorRoleAccent];
    self.danmakuOpacitySlider.minimumTrackTintColor = [theme color:BNColorRoleAccent];
    self.danmakuOpacityValue.textColor = [theme color:BNColorRoleTextSecondary];
    [self refreshBackgroundPlaybackSection];
}

- (void)airplayRoutesAvailableChanged:(NSNotification *)note {
    (void)note;
    [self syncAirPlayRowVisibility];
}

- (void)syncAirPlayRowVisibility {
    if (!self.airplayContainerView || !self.airplayRouteView) return;
    BOOL available = self.airplayRouteView.wirelessRoutesAvailable;
    self.airplayContainerView.hidden = !available;
    self.airplayCollapsedHeightConstraint.active = !available;
}

- (void)refreshMorePanel {
    if (!self.panelsBuilt) return;
    [self syncAirPlayRowVisibility];
    [self refreshBackgroundPlaybackSection];
    [self refreshAudioPanel];
    [self refreshDanmakuPanel];
}

- (void)refreshBackgroundPlaybackSection {
    if (!self.panelsBuilt || !self.bgPlaybackSwitch) return;
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL globalOn = [[NSUserDefaults standardUserDefaults] boolForKey:BNBackgroundPlaybackEnabledKey];
    BOOL effectiveOn = [self effectiveBackgroundPlaybackEnabled];
    if (self.bgPlaybackSwitch.isOn != effectiveOn) {
        [self.bgPlaybackSwitch setOn:effectiveOn animated:NO];
    }
    NSString *subtitle = @"返回桌面自动暂停播放";
    if (self.backgroundPlaybackOverride > 0) {
        subtitle = @"本视频已开启 · 返回桌面继续播放";
    } else if (self.backgroundPlaybackOverride < 0) {
        subtitle = @"本视频已关闭 · 返回桌面暂停播放";
    } else if (globalOn) {
        subtitle = @"已开启（跟随全局设置）";
    }
    self.bgPlaybackSubtitleLabel.text = subtitle;
    self.bgPlaybackSubtitleLabel.textColor = effectiveOn
        ? [theme color:BNColorRoleAccentText]
        : [theme color:BNColorRoleTextSecondary];
    self.bgPlaybackIconView.tintColor = effectiveOn
        ? [theme color:BNColorRoleAccent]
        : [theme color:BNColorRoleTextSecondary];
}

- (void)bgPlaybackSwitchChanged:(UISwitch *)sender {
    BOOL on = sender.isOn;
    self.backgroundPlaybackOverride = on ? 1 : -1;
    [self refreshBackgroundPlaybackSection];
    BNShowToast(on ? @"已开启本视频后台播放" : @"已关闭本视频后台播放", NO);
    BNTrace(@"player bg_override=%ld effective=%d",
            (long)self.backgroundPlaybackOverride,
            [self effectiveBackgroundPlaybackEnabled] ? 1 : 0);
}

- (void)moreMediaInfoTapped:(id)sender {
    (void)sender;
    [self hideAllPanels];
    [self showMediaInfoOverlay];
}

- (void)refreshAudioPanel {
    if (!_audioSegmented) return;
    NSInteger segIdx = 1;
    if (self.volumeBalanceMode == BNVolumeBalanceModeStandard) segIdx = 0;
    else if (self.volumeBalanceMode == BNVolumeBalanceModeHighDynamic) segIdx = 1;
    else segIdx = 2;
    if (_audioSegmented.selectedSegmentIndex != segIdx) {
        _audioSegmented.selectedSegmentIndex = segIdx;
    }
    if (self.currentStreamStats && self.currentStreamStats[@"has_audio"] && ![self.currentStreamStats[@"has_audio"] boolValue]) {
        _audioStatusLabel.text = @"当前视频无音轨，以静音视频模式播放。";
    } else if (self.volumeBalanceMode == BNVolumeBalanceModeOff) {
        _audioStatusLabel.text = @"已关闭音量均衡，保留视频原始输出电平。";
    } else if (self.audioProcessor && self.audioProcessor->_loudnessValid) {
        double gdb = [self.audioProcessor targetGainDBForMode:self.volumeBalanceMode];
        NSString *engine = (self.audioProcessor.tapProcessed) ? @"实时DSP" : (self.audioTapSkipped ? @"响度衰减" : @"待激活");
        _audioStatusLabel.text = [NSString stringWithFormat:@"%@模式 · 原始 %.1f LUFS · 补偿 %+.1f dB (%@)",
                                  BNVolumeBalanceModeTitle(self.volumeBalanceMode),
                                  self.audioProcessor->_measuredI,
                                  gdb,
                                  engine];
    } else {
        NSString *desc = (self.volumeBalanceMode == BNVolumeBalanceModeStandard)
            ? @"标准模式 · 统一响度，自动压缩过高音量"
            : @"高动态模式 · 统一基准同时保留大动态范围";
        _audioStatusLabel.text = desc;
    }
}

- (void)audioModeChanged:(UISegmentedControl *)sender {
    BNVolumeBalanceMode mode = BNVolumeBalanceModeHighDynamic;
    if (sender.selectedSegmentIndex == 0) mode = BNVolumeBalanceModeStandard;
    else if (sender.selectedSegmentIndex == 2) mode = BNVolumeBalanceModeOff;
    [[NSUserDefaults standardUserDefaults] setObject:BNVolumeBalanceModeKeyString(mode) forKey:BNVolumeBalanceModeKey];
    [self applyCurrentVolumeBalanceMode];
    [[NSNotificationCenter defaultCenter] postNotificationName:BNVolumeBalanceModeDidChangeNotification
                                                        object:self
                                                      userInfo:@{@"mode": BNVolumeBalanceModeKeyString(mode)}];
}

- (UISegmentedControl *)danmakuSegmentedControlWithItems:(NSArray<NSString *> *)items {
    BNTheme *theme = [BNTheme sharedTheme];
    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:items];
    seg.translatesAutoresizingMaskIntoConstraints = NO;
    seg.tintColor = [theme color:BNColorRoleAccent];
    NSDictionary *normalText = @{
        NSForegroundColorAttributeName: [theme color:BNColorRoleTextSecondary],
        NSFontAttributeName: [theme font:BNTextRoleMicro],
    };
    NSDictionary *selectedText = @{
        NSForegroundColorAttributeName: [theme color:BNColorRoleOnAccent],
        NSFontAttributeName: [theme font:BNTextRoleMicro],
    };
    [seg setTitleTextAttributes:normalText forState:UIControlStateNormal];
    [seg setTitleTextAttributes:selectedText forState:UIControlStateSelected];
    [seg addTarget:self action:@selector(danmakuSettingsChanged) forControlEvents:UIControlEventValueChanged];
    return seg;
}

- (UIView *)danmakuRowWithTitle:(NSString *)title control:(UIView *)control {
    UIView *row = [UIView new];
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = title;
    label.font = [[BNTheme sharedTheme] font:BNTextRoleMeta];
    label.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextSecondary];
    [self.moreRowTitleLabels addObject:label];
    [row addSubview:label];
    [row addSubview:control];
    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:34],
        [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:10],
        [label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [label.widthAnchor constraintEqualToConstant:58],
        [control.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:6],
        [control.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-10],
        [control.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [control.heightAnchor constraintEqualToConstant:26],
    ]];
    return row;
}

- (UIView *)panelGap:(CGFloat)height {
    UIView *gap = [UIView new];
    [gap.heightAnchor constraintEqualToConstant:height].active = YES;
    return gap;
}

- (void)resetDanmakuSettings {
    [self.danmakuView applySettings:@{@"enabled": @YES, @"opacity": @88, @"font_scale": @100, @"area": @50, @"density": @1, @"speed": @100}];
    [self refreshDanmakuPanel];
}

- (void)refreshDanmakuPanel {
    if (!self.panelsBuilt) return;
    NSDictionary *settings = [self.danmakuView settingsSnapshot];
    BOOL enabled = [settings[@"enabled"] boolValue];
    _danmakuSwitch.on = enabled;
    _danmakuOpacitySlider.value = MAX(0.2, MIN(1.0, [settings[@"opacity"] integerValue] / 100.0));
    _danmakuOpacityValue.text = [NSString stringWithFormat:@"%ld%%", (long)[settings[@"opacity"] integerValue]];
    NSInteger fontScale = [settings[@"font_scale"] integerValue];
    _danmakuFontControl.selectedSegmentIndex = fontScale <= 92 ? 0 : (fontScale >= 112 ? 2 : 1);
    NSInteger speed = [settings[@"speed"] integerValue] ?: 100;
    _danmakuSpeedControl.selectedSegmentIndex = speed <= 85 ? 0 : (speed <= 112 ? 1 : (speed <= 135 ? 2 : 3));
    NSInteger area = [settings[@"area"] integerValue];
    _danmakuAreaControl.selectedSegmentIndex = area <= 25 ? 0 : (area <= 50 ? 1 : (area <= 75 ? 2 : 3));
    NSInteger density = [settings[@"density"] integerValue];
    _danmakuDensityControl.selectedSegmentIndex = MAX(0, MIN(2, density));
    [self updateUtilityButtons];
}

- (void)danmakuSettingsChanged {
    NSMutableDictionary *settings = [[self.danmakuView settingsSnapshot] mutableCopy];
    settings[@"enabled"] = @(_danmakuSwitch.isOn);
    settings[@"opacity"] = @((NSInteger)lroundf(_danmakuOpacitySlider.value * 100.0));
    NSInteger area = 75;
    if (_danmakuAreaControl.selectedSegmentIndex == 0) area = 25;
    else if (_danmakuAreaControl.selectedSegmentIndex == 1) area = 50;
    else if (_danmakuAreaControl.selectedSegmentIndex == 3) area = 100;
    settings[@"area"] = @(area);
    NSArray<NSNumber *> *fontScales = @[@85, @100, @120];
    settings[@"font_scale"] = fontScales[MAX(0, MIN(2, _danmakuFontControl.selectedSegmentIndex))];
    NSArray<NSNumber *> *speeds = @[@75, @100, @125, @150];
    settings[@"speed"] = speeds[MAX(0, MIN(3, _danmakuSpeedControl.selectedSegmentIndex))];
    settings[@"density"] = @(_danmakuDensityControl.selectedSegmentIndex);
    [self.danmakuView applySettings:settings];
    [self refreshDanmakuPanel];
    BNTrace(@"danmaku settings enabled=%d opacity=%ld area=%ld density=%ld",
            _danmakuSwitch.isOn, (long)[settings[@"opacity"] integerValue],
            (long)area, (long)_danmakuDensityControl.selectedSegmentIndex);
}

- (void)buildGestureFeedback {
    _gestureSideView = [UIView new];
    _gestureSideView.backgroundColor = UIColor.clearColor;
    _gestureSideView.clipsToBounds = NO;
    _gestureSideView.userInteractionEnabled = NO;
    _gestureSideView.layer.shadowColor = UIColor.blackColor.CGColor;
    _gestureSideView.layer.shadowOpacity = 0.30;
    _gestureSideView.layer.shadowRadius = 4.0;
    _gestureSideView.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    _gestureSideView.alpha = 0;
    _gestureSideView.hidden = YES;
    [self addSubview:_gestureSideView];

    _gestureSideTrack = [UIView new];
    _gestureSideTrack.backgroundColor = [UIColor colorWithWhite:1 alpha:0.28];
    _gestureSideTrack.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusMicro];
    _gestureSideTrack.clipsToBounds = YES;
    [_gestureSideView addSubview:_gestureSideTrack];
    _gestureSideFill = [UIView new];
    _gestureSideFill.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleOnMedia];
    _gestureSideFill.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusMicro];
    [_gestureSideTrack addSubview:_gestureSideFill];

    _seekScrimView = [[BNGradientView alloc] initWithFrame:CGRectZero];
    _seekScrimView.userInteractionEnabled = NO;
    _seekScrimView.alpha = 0;
    _seekScrimView.hidden = YES;
    _seekScrimView.gradientLayer.locations = @[@0.0, @0.55, @1.0];
    _seekScrimView.gradientLayer.colors = @[
        (id)[UIColor colorWithWhite:0.0 alpha:0.20].CGColor,
        (id)[UIColor colorWithWhite:0.0 alpha:0.38].CGColor,
        (id)[UIColor colorWithWhite:0.0 alpha:0.58].CGColor,
    ];
    if (_controlsView && _controlsView.superview == self) {
        [self insertSubview:_seekScrimView belowSubview:_controlsView];
    } else {
        [self addSubview:_seekScrimView];
    }

    _seekHUD = [UIView new];
    _seekHUD.backgroundColor = UIColor.clearColor;
    _seekHUD.clipsToBounds = NO;
    _seekHUD.layer.shadowOpacity = 0;
    _seekHUD.userInteractionEnabled = NO;
    _seekHUD.alpha = 0;
    _seekHUD.hidden = YES;
    [self addSubview:_seekHUD];

    _seekPreviewContainer = [UIView new];
    _seekPreviewContainer.backgroundColor = UIColor.clearColor;
    _seekPreviewContainer.clipsToBounds = NO;
    _seekPreviewContainer.userInteractionEnabled = NO;
    _seekPreviewContainer.layer.shadowColor = UIColor.blackColor.CGColor;
    _seekPreviewContainer.layer.shadowOpacity = 0.38;
    _seekPreviewContainer.layer.shadowRadius = 10.0;
    _seekPreviewContainer.layer.shadowOffset = CGSizeMake(0.0, 4.0);
    _seekPreviewContainer.hidden = YES;
    [_seekHUD addSubview:_seekPreviewContainer];

    _seekPreviewImageView = [UIImageView new];
    _seekPreviewImageView.contentMode = UIViewContentModeScaleAspectFill;
    _seekPreviewImageView.clipsToBounds = YES;
    _seekPreviewImageView.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
    _seekPreviewImageView.layer.borderWidth = 1.5;
    _seekPreviewImageView.layer.borderColor = [[[[BNTheme sharedTheme] color:BNColorRoleOnMedia] colorWithAlphaComponent:0.90] CGColor];
    _seekPreviewImageView.backgroundColor = UIColor.clearColor;
    [_seekPreviewContainer addSubview:_seekPreviewImageView];

    _seekTimeLabel = [UILabel new];
    _seekTimeLabel.textAlignment = NSTextAlignmentCenter;
    _seekTimeLabel.numberOfLines = 1;
    _seekTimeLabel.backgroundColor = UIColor.clearColor;
    _seekTimeLabel.userInteractionEnabled = NO;
    _seekTimeLabel.layer.shadowColor = UIColor.blackColor.CGColor;
    _seekTimeLabel.layer.shadowOpacity = 0.55;
    _seekTimeLabel.layer.shadowRadius = 4.0;
    _seekTimeLabel.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    [_seekHUD addSubview:_seekTimeLabel];

    _longPressHUD = [UIView new];
    _longPressHUD.backgroundColor = [[[BNTheme sharedTheme] color:BNColorRoleOverlay] colorWithAlphaComponent:0.78];
    _longPressHUD.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
    _longPressHUD.userInteractionEnabled = NO;
    _longPressHUD.alpha = 0;
    _longPressHUD.hidden = YES;
    [self addSubview:_longPressHUD];

    _longPressChevronContainer = [UIView new];
    _longPressChevronContainer.userInteractionEnabled = NO;
    [_longPressHUD addSubview:_longPressChevronContainer];
    NSMutableArray<CAShapeLayer *> *chevrons = [NSMutableArray arrayWithCapacity:3];
    UIColor *onMedia = [[BNTheme sharedTheme] color:BNColorRoleOnMedia];
    for (NSInteger i = 0; i < 3; i++) {
        CGFloat ox = i * 8.0;
        UIBezierPath *tri = [UIBezierPath bezierPath];
        [tri moveToPoint:CGPointMake(ox + 0.5, 1.0)];
        [tri addLineToPoint:CGPointMake(ox + 5.8, 5.0)];
        [tri addLineToPoint:CGPointMake(ox + 0.5, 9.0)];
        [tri closePath];
        CAShapeLayer *layer = [CAShapeLayer layer];
        layer.path = tri.CGPath;
        layer.fillColor = onMedia.CGColor;
        layer.opacity = 0.25f;
        [_longPressChevronContainer.layer addSublayer:layer];
        [chevrons addObject:layer];
    }
    _longPressChevronLayers = [chevrons copy];

    _longPressLabel = [UILabel new];
    _longPressLabel.text = @"倍速中";
    _longPressLabel.textAlignment = NSTextAlignmentLeft;
    _longPressLabel.font = [[BNTheme sharedTheme] font:BNTextRoleMicro];
    _longPressLabel.textColor = onMedia;
    [_longPressHUD addSubview:_longPressLabel];

    _mediaInfoView = [UIView new];
    _mediaInfoView.translatesAutoresizingMaskIntoConstraints = NO;
    _mediaInfoView.backgroundColor = [[[BNTheme sharedTheme] color:BNColorRoleOverlay] colorWithAlphaComponent:0.92];
    _mediaInfoView.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
    _mediaInfoView.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    _mediaInfoView.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.14].CGColor;
    _mediaInfoView.userInteractionEnabled = YES;
    _mediaInfoView.alpha = 0;
    _mediaInfoView.hidden = YES;
    [self addSubview:_mediaInfoView];

    _mediaInfoTitleLabel = [UILabel new];
    _mediaInfoTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _mediaInfoTitleLabel.text = @"视频统计信息";
    _mediaInfoTitleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    _mediaInfoTitleLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleOnMedia];
    [_mediaInfoView addSubview:_mediaInfoTitleLabel];

    _mediaInfoCloseButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _mediaInfoCloseButton.translatesAutoresizingMaskIntoConstraints = NO;
    UIImage *closeIcon = [[BNTheme sharedTheme] iconNamed:@"close" size:16 filled:NO];
    [_mediaInfoCloseButton setImage:closeIcon forState:UIControlStateNormal];
    _mediaInfoCloseButton.tintColor = [UIColor colorWithWhite:1 alpha:0.86];
    _mediaInfoCloseButton.accessibilityLabel = @"关闭媒体信息";
    [_mediaInfoCloseButton addTarget:self action:@selector(mediaInfoCloseTapped) forControlEvents:UIControlEventTouchUpInside];
    [_mediaInfoView addSubview:_mediaInfoCloseButton];

    _mediaInfoDivider = [UIView new];
    _mediaInfoDivider.translatesAutoresizingMaskIntoConstraints = NO;
    _mediaInfoDivider.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
    [_mediaInfoView addSubview:_mediaInfoDivider];

    _mediaInfoTextLabel = [UILabel new];
    _mediaInfoTextLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _mediaInfoTextLabel.numberOfLines = 0;
    _mediaInfoTextLabel.font = [[BNTheme sharedTheme] monospacedFont:BNTextRoleMicro];
    _mediaInfoTextLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleOnMedia];
    _mediaInfoTextLabel.lineBreakMode = NSLineBreakByWordWrapping;
    [_mediaInfoView addSubview:_mediaInfoTextLabel];

    _mediaInfoCenterXConstraint = [_mediaInfoView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor];
    _mediaInfoCenterYConstraint = [_mediaInfoView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor];
    NSLayoutConstraint *minWidth = [_mediaInfoView.widthAnchor constraintGreaterThanOrEqualToConstant:296];
    minWidth.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        _mediaInfoCenterXConstraint,
        _mediaInfoCenterYConstraint,
        [_mediaInfoView.widthAnchor constraintLessThanOrEqualToConstant:392],
        minWidth,
        [_mediaInfoView.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-16],

        [_mediaInfoCloseButton.topAnchor constraintEqualToAnchor:_mediaInfoView.topAnchor constant:2],
        [_mediaInfoCloseButton.trailingAnchor constraintEqualToAnchor:_mediaInfoView.trailingAnchor constant:-2],
        [_mediaInfoCloseButton.widthAnchor constraintEqualToConstant:44],
        [_mediaInfoCloseButton.heightAnchor constraintEqualToConstant:44],

        [_mediaInfoTitleLabel.centerYAnchor constraintEqualToAnchor:_mediaInfoCloseButton.centerYAnchor],
        [_mediaInfoTitleLabel.leadingAnchor constraintEqualToAnchor:_mediaInfoView.leadingAnchor constant:14],
        [_mediaInfoTitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_mediaInfoCloseButton.leadingAnchor constant:-4],

        [_mediaInfoDivider.topAnchor constraintEqualToAnchor:_mediaInfoCloseButton.bottomAnchor],
        [_mediaInfoDivider.leadingAnchor constraintEqualToAnchor:_mediaInfoView.leadingAnchor constant:14],
        [_mediaInfoDivider.trailingAnchor constraintEqualToAnchor:_mediaInfoView.trailingAnchor constant:-14],
        [_mediaInfoDivider.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],

        [_mediaInfoTextLabel.topAnchor constraintEqualToAnchor:_mediaInfoDivider.bottomAnchor constant:8],
        [_mediaInfoTextLabel.leadingAnchor constraintEqualToAnchor:_mediaInfoView.leadingAnchor constant:14],
        [_mediaInfoTextLabel.trailingAnchor constraintEqualToAnchor:_mediaInfoView.trailingAnchor constant:-14],
        [_mediaInfoTextLabel.bottomAnchor constraintEqualToAnchor:_mediaInfoView.bottomAnchor constant:-12],
    ]];

    _mediaInfoPanGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(mediaInfoPanned:)];
    _mediaInfoPanGesture.maximumNumberOfTouches = 1;
    _mediaInfoPanGesture.cancelsTouchesInView = NO;
    _mediaInfoPanGesture.delegate = self;
    [_mediaInfoView addGestureRecognizer:_mediaInfoPanGesture];
}

- (void)ensureSystemVolumeReady {
    if (self.systemVolumeInitialized || self.tearingDown) return;
    self.systemVolumeInitialized = YES;
    [self setupSystemVolume];
}

- (void)setupSystemVolume {
    _volumeView = [[MPVolumeView alloc] initWithFrame:CGRectMake(0, 0, 120, 40)];
    _volumeView.showsRouteButton = NO;
    _volumeView.userInteractionEnabled = NO;
    _volumeView.alpha = 0.01;
    [self addSubview:_volumeView];
    [_volumeView setNeedsLayout];
    [_volumeView layoutIfNeeded];
    [self findVolumeSlider];
    _systemVolume = _volumeSlider ? _volumeSlider.value : [AVAudioSession sharedInstance].outputVolume;
    BNTrace(@"player volume_slider=%d initial=%.2f", _volumeSlider != nil, _systemVolume);
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self findVolumeSlider];
        BNTrace(@"player volume_slider_late=%d slider=%.2f", self.volumeSlider != nil,
                self.volumeSlider ? self.volumeSlider.value : -1.0);
    });
}

- (void)findVolumeSlider {
    if (!self.systemVolumeInitialized || !_volumeView || _volumeSlider) return;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithArray:_volumeView.subviews];
    NSMutableString *classes = [NSMutableString string];
    while (queue.count) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (classes.length < 240) [classes appendFormat:@"%@,", NSStringFromClass(view.class)];
        if ([view isKindOfClass:UISlider.class]) {
            _volumeSlider = (UISlider *)view;
            break;
        }
        [queue addObjectsFromArray:view.subviews];
    }
    BNTrace(@"player volume_classes=%@", classes);
    if (_volumeSlider) {
        _systemVolume = _volumeSlider.value;
        BNTrace(@"player volume_value=%.2f", _systemVolume);
    }
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window && self.systemVolumeInitialized && _volumeView) {
        [_volumeView setNeedsLayout];
        [_volumeView layoutIfNeeded];
        [self findVolumeSlider];
    }
}

- (void)restorePlaybackSpeed {
    double saved = [[NSUserDefaults standardUserDefaults] doubleForKey:@"BNPlaybackSpeed"];
    if (saved <= 0) saved = 1.0;
    NSArray *allowed = @[@0.5, @0.75, @1.0, @1.25, @1.5, @2.0];
    BOOL valid = NO;
    for (NSNumber *value in allowed) if (fabs(value.doubleValue - saved) < 0.001) valid = YES;
    self.desiredSpeed = valid ? saved : 1.0;
    if (self.playerHandle) bili_player_set_speed(self.playerHandle, self.desiredSpeed);
    [self updateUtilityButtons];
}

- (void)applyDanmakuAutomationSettings {
    if (!BNAutomationEnabled()) return;
    NSMutableDictionary *settings = [[self.danmakuView settingsSnapshot] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *area = BNAutomationValue(@"BN_DANMAKU_AREA");
    NSString *density = BNAutomationValue(@"BN_DANMAKU_DENSITY");
    NSString *opacity = BNAutomationValue(@"BN_DANMAKU_OPACITY");
    NSString *font = BNAutomationValue(@"BN_DANMAKU_FONT");
    NSString *enabled = BNAutomationValue(@"BN_DANMAKU_ENABLED");
    if (area.length) settings[@"area"] = @(area.integerValue);
    if (density.length) settings[@"density"] = @(density.integerValue);
    if (opacity.length) settings[@"opacity"] = @(opacity.integerValue);
    if (font.length) settings[@"font_scale"] = @(font.integerValue);
    if (enabled.length) settings[@"enabled"] = @([enabled boolValue]);
    [self.danmakuView applySettings:settings];
}

- (void)updateUtilityButtons {
    BNTheme *theme = [BNTheme sharedTheme];
    if (self.speedButton) {
        BOOL isNormalSpeed = fabs(self.desiredSpeed - 1.0) < 0.001;
        NSString *speedText = isNormalSpeed ? @"倍速" : BNSpeedMenuTitle(self.desiredSpeed);
        [self.speedButton setTitle:speedText forState:UIControlStateNormal];
        [self.speedButton setTitleColor:(isNormalSpeed ? [theme color:BNColorRoleOnMedia] : [theme color:BNColorRoleAccent])
                               forState:UIControlStateNormal];
        self.speedButton.accessibilityLabel = [NSString stringWithFormat:@"播放速度 %@", BNSpeedMenuTitle(self.desiredSpeed)];
    }
    if (self.partButton) {
        [self syncPartButtonConstraints];
        NSInteger page = 1;
        if (self.currentPart >= 0 && self.currentPart < (NSInteger)self.parts.count) {
            page = [self.parts[self.currentPart][@"page"] integerValue];
        }
        [self.partButton setTitle:[NSString stringWithFormat:@"P%ld", (long)MAX(1, page)] forState:UIControlStateNormal];
        self.partButton.accessibilityLabel = [NSString stringWithFormat:@"选集，当前第 %ld 集，共 %lu 集", (long)page, (unsigned long)self.parts.count];
    }
    if (self.danmakuButton) {
        BOOL on = self.danmakuView.enabled;
        NSString *iconName = on ? @"player-danmaku-on" : @"player-danmaku-off";
        [self.danmakuButton setImage:[theme iconNamed:iconName size:20 filled:NO] forState:UIControlStateNormal];
        self.danmakuButton.tintColor = on ? [theme color:BNColorRoleAccent] : [UIColor colorWithWhite:1.0 alpha:0.62];
        [self.danmakuButton setTitleColor:(on ? [theme color:BNColorRoleOnMedia] : [UIColor colorWithWhite:1.0 alpha:0.62])
                                 forState:UIControlStateNormal];
        self.danmakuButton.accessibilityLabel = on ? @"关闭弹幕" : @"开启弹幕";
    }
    if (self.subtitleButton) {
        BOOL active = self.subtitleEnabled && self.activeSubtitleURL.length > 0;
        [self.subtitleButton setTitleColor:(active ? [theme color:BNColorRoleAccent] : [theme color:BNColorRoleOnMedia])
                                  forState:UIControlStateNormal];
        self.subtitleButton.accessibilityLabel = active ? @"字幕设置，已开启" : @"字幕设置";
    }
}

#pragma mark - Quality UI

- (void)buildSwitchStatusUI {
    _switchStatusView = [UIView new];
    _switchStatusView.translatesAutoresizingMaskIntoConstraints = NO;
    _switchStatusView.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleMediaScrim];
    _switchStatusView.hidden = YES;
    [self addSubview:_switchStatusView];
    _switchSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _switchSpinner.translatesAutoresizingMaskIntoConstraints = NO;
    _switchSpinner.hidesWhenStopped = YES;
    [_switchStatusView addSubview:_switchSpinner];
    _switchStatusLabel = [UILabel new];
    _switchStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _switchStatusLabel.font = [[BNTheme sharedTheme] font:BNTextRoleMeta];
    _switchStatusLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleOnMedia];
    [_switchStatusView addSubview:_switchStatusLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_switchStatusView.topAnchor constraintEqualToAnchor:self.topAnchor constant:12],
        [_switchStatusView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_switchStatusView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:8],
        [_switchStatusView.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-8],
        [_switchStatusView.heightAnchor constraintEqualToConstant:30],
        [_switchSpinner.leadingAnchor constraintEqualToAnchor:_switchStatusView.leadingAnchor constant:10],
        [_switchSpinner.centerYAnchor constraintEqualToAnchor:_switchStatusView.centerYAnchor],
        [_switchSpinner.widthAnchor constraintEqualToConstant:16],
        [_switchSpinner.heightAnchor constraintEqualToConstant:16],
        [_switchStatusLabel.leadingAnchor constraintEqualToAnchor:_switchSpinner.trailingAnchor constant:8],
        [_switchStatusLabel.trailingAnchor constraintEqualToAnchor:_switchStatusView.trailingAnchor constant:-12],
        [_switchStatusLabel.centerYAnchor constraintEqualToAnchor:_switchStatusView.centerYAnchor],
    ]];
}

- (void)ensurePlayerPanelsBuilt {
    if (self.panelsBuilt || self.tearingDown) return;
    self.panelsBuilt = YES;
    [self buildQualityUI];
    [self buildPlayerPanels];
    [self applyTheme];
    [self updateUtilityButtons];
    [self updatePanelScrollHeights];
    if (self.switchStatusView) [self bringSubviewToFront:self.switchStatusView];
    if (self.gestureSideView) [self bringSubviewToFront:self.gestureSideView];
    if (self.seekHUD) [self bringSubviewToFront:self.seekHUD];
    if (self.longPressHUD) [self bringSubviewToFront:self.longPressHUD];
    if (self.mediaInfoView) [self bringSubviewToFront:self.mediaInfoView];
}

- (void)prepareInteractiveAccessories {
    if (self.tearingDown) return;
    [self ensureSystemVolumeReady];
    [self ensurePlayerPanelsBuilt];
}

- (void)buildQualityUI {
    _qualityScrim = [UIControl new];
    _qualityScrim.translatesAutoresizingMaskIntoConstraints = NO;
    _qualityScrim.backgroundColor = UIColor.clearColor;
    _qualityScrim.hidden = YES;
    [_qualityScrim addTarget:self action:@selector(hideAllPanels) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_qualityScrim];

    [self buildGlassPopupPanelAnchoredToButton:self.qualityButton
                                      panelOut:&_qualityPanel
                                   backdropOut:&_qualityPanelBackdropView
                                       blurOut:&_qualityPanelBlurView
                                       tintOut:&_qualityPanelTintView
                                     borderOut:&_qualityPanelBorderView
                                    contentOut:&_qualityPanelContentView
                              trailingClampOut:&_qualityPanelTrailingConstraint
                                     scrollOut:&_qualityScroll
                                      stackOut:&_qualityStack
                                     heightOut:&_qualityHeightConstraint];

    [NSLayoutConstraint activateConstraints:@[
        [_qualityScrim.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_qualityScrim.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_qualityScrim.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_qualityScrim.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
    ]];
}

- (void)updateQualityButton {
    if (!self.currentQualityLabel.length) {
        BNPlayerSetStackHidden(self.qualityButton, YES);
        return;
    }
    BNPlayerSetStackHidden(self.qualityButton, NO);
    [self.qualityButton setTitle:self.currentQualityLabel forState:UIControlStateNormal];
    [self.qualityButton setImage:nil forState:UIControlStateNormal];
    self.qualityButton.backgroundColor = UIColor.clearColor;
    [self.qualityButton setTitleColor:[[BNTheme sharedTheme] color:BNColorRoleOnMedia] forState:UIControlStateNormal];
    self.qualityButton.accessibilityLabel = [NSString stringWithFormat:@"当前画质 %@，点按切换", self.currentQualityLabel];
}

- (void)qualityTapped {
    if (!self.firstFrameRendered || !self.errorPanel.hidden) return;
    [self showQualityPanel];
}

- (void)showQualityPanel {
    if (self.visiblePanel == 1) {
        [self hideAllPanels];
        return;
    }
    [self ensurePlayerPanelsBuilt];
    [self rebuildQualityRows];
    [self presentPanel:self.qualityPanel identifier:1];
}

- (void)hideQualityPanel {
    [self hideAllPanels];
}

- (BOOL)isGlassPanel:(UIView *)panel {
    return panel && (panel == self.morePanel || panel == self.qualityPanel || panel == self.speedPanel);
}

- (void)glassComponentsForPanel:(UIView *)panel
                        blurOut:(UIVisualEffectView * __autoreleasing *)blurOut
                        tintOut:(UIView * __autoreleasing *)tintOut
                      borderOut:(UIView * __autoreleasing *)borderOut
                     contentOut:(UIView * __autoreleasing *)contentOut {
    if (panel == self.morePanel) {
        *blurOut = self.morePanelBlurView;
        *tintOut = self.morePanelTintView;
        *borderOut = self.morePanelBorderView;
        *contentOut = self.morePanelContentView;
    } else if (panel == self.qualityPanel) {
        *blurOut = self.qualityPanelBlurView;
        *tintOut = self.qualityPanelTintView;
        *borderOut = self.qualityPanelBorderView;
        *contentOut = self.qualityPanelContentView;
    } else if (panel == self.speedPanel) {
        *blurOut = self.speedPanelBlurView;
        *tintOut = self.speedPanelTintView;
        *borderOut = self.speedPanelBorderView;
        *contentOut = self.speedPanelContentView;
    } else {
        *blurOut = nil;
        *tintOut = nil;
        *borderOut = nil;
        *contentOut = nil;
    }
}

- (void)animateShadowOpacityForLayer:(CALayer *)layer
                                from:(float)fromValue
                                  to:(float)toValue
                            duration:(NSTimeInterval)duration
                  timingFunctionName:(NSString *)timingName {
    if (!layer) return;
    [layer removeAnimationForKey:@"shadowOpacity"];
    CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"shadowOpacity"];
    anim.fromValue = @(fromValue);
    anim.toValue = @(toValue);
    anim.duration = duration;
    anim.timingFunction = [CAMediaTimingFunction functionWithName:timingName ?: kCAMediaTimingFunctionEaseOut];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.shadowOpacity = toValue;
    [CATransaction commit];
    [layer addAnimation:anim forKey:@"shadowOpacity"];
}

- (void)hideAllPanels {
    [self hideAllPanelsAnimated:YES];
}

- (void)hideAllPanelsAnimated:(BOOL)animated {
    if (!self.panelsBuilt) {
        self.visiblePanel = 0;
        return;
    }
    NSArray<UIView *> *allPanels = @[self.qualityPanel, self.speedPanel, self.partsPanel, self.subtitlePanel, self.morePanel];
    BOOL anyVisible = NO;
    for (UIView *p in allPanels) {
        if (!p.hidden) {
            anyVisible = YES;
            break;
        }
    }
    if (self.visiblePanel == 0 && !anyVisible) {
        self.qualityScrim.hidden = YES;
        return;
    }
    NSUInteger gen = ++self.panelAnimationGeneration;
    self.visiblePanel = 0;
    self.qualityScrim.hidden = YES;

    NSInteger phase = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
    if (phase == BiliPlayerPhasePlaying || phase == BiliPlayerPhaseBuffering) [self scheduleAutoHide];

    BOOL shouldAnimate = animated && ![BNTheme sharedTheme].reduceMotion;
    for (UIView *panel in allPanels) {
        if (!panel || panel.hidden) continue;
        if (!shouldAnimate) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [panel.layer removeAllAnimations];
            panel.hidden = YES;
            panel.transform = CGAffineTransformIdentity;
            if ([self isGlassPanel:panel]) {
                UIVisualEffectView *blur = nil;
                UIView *tint = nil;
                UIView *border = nil;
                UIView *content = nil;
                [self glassComponentsForPanel:panel blurOut:&blur tintOut:&tint borderOut:&border contentOut:&content];
                [blur.layer removeAllAnimations];
                [tint.layer removeAllAnimations];
                [border.layer removeAllAnimations];
                [content.layer removeAllAnimations];
                panel.alpha = 1.0;
                panel.layer.shadowOpacity = 0.0f;
                panel.layer.shadowPath = NULL;
                blur.effect = nil;
                tint.alpha = 0.0;
                border.alpha = 0.0;
                content.alpha = 0.0;
            } else {
                panel.alpha = 1.0;
            }
            [CATransaction commit];
            continue;
        }

        if ([self isGlassPanel:panel]) {
            UIVisualEffectView *blur = nil;
            UIView *tint = nil;
            UIView *border = nil;
            UIView *content = nil;
            [self glassComponentsForPanel:panel blurOut:&blur tintOut:&tint borderOut:&border contentOut:&content];
            CGAffineTransform dismissTransform = (panel == self.morePanel)
                ? CGAffineTransformConcat(CGAffineTransformMakeScale(0.90, 0.90), CGAffineTransformMakeTranslation(14.0, -10.0))
                : CGAffineTransformConcat(CGAffineTransformMakeScale(0.92, 0.92), CGAffineTransformMakeTranslation(0.0, 10.0));
            CALayer *presLayer = (CALayer *)panel.layer.presentationLayer;
            float fromShadow = presLayer ? presLayer.shadowOpacity : panel.layer.shadowOpacity;
            [self animateShadowOpacityForLayer:panel.layer
                                           from:fromShadow
                                             to:0.0f
                                       duration:0.20
                             timingFunctionName:kCAMediaTimingFunctionEaseIn];
            __weak typeof(self) weakSelf = self;
            [UIView animateWithDuration:0.20
                                  delay:0
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                             animations:^{
                blur.effect = nil;
                tint.alpha = 0.0;
                border.alpha = 0.0;
                content.alpha = 0.0;
                panel.transform = dismissTransform;
            } completion:^(BOOL finished) {
                (void)finished;
                __strong typeof(weakSelf) inner = weakSelf;
                if (!inner || inner.panelAnimationGeneration != gen) return;
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                panel.hidden = YES;
                panel.transform = CGAffineTransformIdentity;
                panel.alpha = 1.0;
                panel.layer.shadowOpacity = 0.0f;
                panel.layer.shadowPath = NULL;
                [CATransaction commit];
            }];
        } else {
            CGAffineTransform dismissTransform = CGAffineTransformConcat(CGAffineTransformMakeScale(0.95, 0.95),
                                                                         CGAffineTransformMakeTranslation(0.0, 6.0));
            __weak typeof(self) weakSelf = self;
            [UIView animateWithDuration:BNMotionRelease
                                  delay:0
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                             animations:^{
                panel.alpha = 0.0;
                panel.transform = dismissTransform;
            } completion:^(BOOL finished) {
                (void)finished;
                __strong typeof(weakSelf) inner = weakSelf;
                if (!inner || inner.panelAnimationGeneration != gen) return;
                panel.hidden = YES;
                panel.transform = CGAffineTransformIdentity;
                panel.alpha = 1.0;
            }];
        }
    }
}

- (void)presentPanel:(UIView *)panel identifier:(NSInteger)identifier {
    [self ensurePlayerPanelsBuilt];
    [self hideAllPanelsAnimated:NO];
    self.panelAnimationGeneration += 1;
    [self showControls:YES animated:NO];
    [self cancelAutoHide];
    self.visiblePanel = identifier;
    self.qualityScrim.hidden = NO;
    panel.hidden = NO;
    [self bringSubviewToFront:self.qualityScrim];
    [self bringSubviewToFront:panel];
    if (self.switchStatusView) [self bringSubviewToFront:self.switchStatusView];
    [self bringSubviewToFront:self.longPressHUD];
    [self bringSubviewToFront:self.mediaInfoView];
    [self bringSubviewToFront:self.gestureSideView];
    [self bringSubviewToFront:self.seekHUD];

    BNTheme *theme = [BNTheme sharedTheme];
    BOOL reduceMotion = theme.reduceMotion;

    if ([self isGlassPanel:panel]) {
        UIVisualEffectView *blur = nil;
        UIView *tint = nil;
        UIView *border = nil;
        UIView *content = nil;
        [self glassComponentsForPanel:panel blurOut:&blur tintOut:&tint borderOut:&border contentOut:&content];
        BOOL reduceTransparency = UIAccessibilityIsReduceTransparencyEnabled();
        UIBlurEffect *targetBlur = [self desiredBlurEffectForPanel:panel];
        float targetShadow = (panel == self.morePanel) ? 0.28f : 0.30f;

        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [panel.layer removeAllAnimations];
        [blur.layer removeAllAnimations];
        [tint.layer removeAllAnimations];
        [border.layer removeAllAnimations];
        [content.layer removeAllAnimations];
        panel.alpha = 1.0;
        panel.transform = CGAffineTransformIdentity;
        [self layoutIfNeeded];
        [panel layoutIfNeeded];
        panel.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:panel.bounds
                                                            cornerRadius:[theme radius:BNRadiusSurface]].CGPath;
        blur.hidden = reduceTransparency;
        if (reduceMotion) {
            blur.effect = targetBlur;
            tint.alpha = 1.0;
            border.alpha = 1.0;
            content.alpha = 1.0;
            panel.layer.shadowOpacity = targetShadow;
            [CATransaction commit];
            return;
        }
        CGAffineTransform startTransform = (panel == self.morePanel)
            ? CGAffineTransformConcat(CGAffineTransformMakeScale(0.92, 0.92), CGAffineTransformMakeTranslation(14.0, -10.0))
            : CGAffineTransformConcat(CGAffineTransformMakeScale(0.94, 0.94), CGAffineTransformMakeTranslation(0.0, 8.0));
        blur.effect = nil;
        tint.alpha = 0.0;
        border.alpha = 0.0;
        content.alpha = 0.0;
        panel.layer.shadowOpacity = 0.0f;
        panel.transform = startTransform;
        [CATransaction commit];

        NSTimeInterval duration = (panel == self.morePanel) ? 0.24 : 0.20;
        [self animateShadowOpacityForLayer:panel.layer
                                       from:0.0f
                                         to:targetShadow
                                   duration:duration
                         timingFunctionName:kCAMediaTimingFunctionEaseOut];
        [UIView animateWithDuration:duration
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            if (!reduceTransparency) {
                blur.effect = targetBlur;
            }
            tint.alpha = 1.0;
            border.alpha = 1.0;
            content.alpha = 1.0;
            panel.transform = CGAffineTransformIdentity;
        } completion:nil];
        return;
    }

    if (reduceMotion) {
        panel.alpha = 1;
        panel.transform = CGAffineTransformIdentity;
    } else {
        panel.alpha = 0;
        panel.transform = CGAffineTransformMakeTranslation(0, 4);
        [UIView animateWithDuration:BNMotionFade delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            panel.alpha = 1;
            panel.transform = CGAffineTransformIdentity;
        } completion:nil];
    }
}

- (void)speedTapped {
    if (self.visiblePanel == 2) {
        [self hideAllPanels];
        return;
    }
    [self ensurePlayerPanelsBuilt];
    [self rebuildSpeedRows];
    [self presentPanel:self.speedPanel identifier:2];
}

- (void)partsTapped {
    if (self.visiblePanel == 3) {
        [self hideAllPanels];
        return;
    }
    [self ensurePlayerPanelsBuilt];
    [self rebuildPartsRows];
    [self presentPanel:self.partsPanel identifier:3];
}

- (void)toggleDanmakuQuick:(id)sender {
    (void)sender;
    if (!self.errorPanel.hidden || self.tearingDown) return;
    BOOL enabled = !self.danmakuView.enabled;
    [self.danmakuView setDanmakuEnabled:enabled];
    [self updateUtilityButtons];
    if (self.panelsBuilt) {
        [self refreshDanmakuPanel];
    }
    [self cancelAutoHide];
    NSInteger phase = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
    if (phase == BiliPlayerPhasePlaying || phase == BiliPlayerPhaseBuffering) {
        [self scheduleAutoHide];
    }
    BNTrace(@"danmaku quick_toggle enabled=%d", enabled ? 1 : 0);
}

- (void)subtitleTapped {
    if (self.visiblePanel == 5) {
        [self hideAllPanels];
        return;
    }
    [self ensurePlayerPanelsBuilt];
    [self rebuildSubtitleRows];
    [self presentPanel:self.subtitlePanel identifier:5];
}

- (void)danmakuSettingsShortcutTapped:(id)sender {
    (void)sender;
    if (!self.errorPanel.hidden || self.tearingDown) return;
    if (self.visiblePanel == 7) {
        [self hideAllPanels];
        return;
    }
    [self showMorePanel];
    if (self.moreDanmakuSectionView && self.moreScrollView) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || !self.moreDanmakuSectionView || !self.moreScrollView) return;
            [self.morePanel layoutIfNeeded];
            CGFloat maxOffset = MAX(0.0, self.moreScrollView.contentSize.height - CGRectGetHeight(self.moreScrollView.bounds));
            CGFloat targetY = MIN(maxOffset, MAX(0.0, CGRectGetMinY(self.moreDanmakuSectionView.frame) - 8.0));
            [self.moreScrollView setContentOffset:CGPointMake(0.0, targetY) animated:NO];
        });
    }
}

- (void)moreTapped:(id)sender {
    (void)sender;
    [self showMorePanel];
}

- (void)showMorePanel {
    if (!self.errorPanel.hidden || self.tearingDown) return;
    if (self.visiblePanel == 7) {
        [self hideAllPanels];
        return;
    }
    [self ensurePlayerPanelsBuilt];
    [self refreshMorePanel];
    [self presentPanel:self.morePanel identifier:7];
    BOOL globalBg = [[NSUserDefaults standardUserDefaults] boolForKey:BNBackgroundPlaybackEnabledKey];
    BNTrace(@"player more_panel_open bg_eff=%d bg_global=%d bg_override=%ld audio=%@ danmaku=%d",
            [self effectiveBackgroundPlaybackEnabled] ? 1 : 0,
            globalBg ? 1 : 0,
            (long)self.backgroundPlaybackOverride,
            BNVolumeBalanceModeKeyString(self.volumeBalanceMode),
            self.danmakuView.enabled ? 1 : 0);
}

#pragma mark - Subtitles

- (void)reloadSubtitlesIfNeeded {
    if (self.tearingDown || self.currentCid <= 0 || (!self.currentBvid.length && self.currentAid <= 0)) {
        self.subtitleLoading = NO;
        return;
    }
    NSInteger generation = ++self.subtitleGeneration;
    long long targetCid = self.currentCid;
    self.subtitleLoading = YES;
    if (self.visiblePanel == 5) [self rebuildSubtitleRows];
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchPlayerSubtitlesForBvid:self.currentBvid ?: @""
                                                         aid:self.currentAid
                                                         cid:targetCid
                                                  completion:^(NSDictionary *result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown || generation != self.subtitleGeneration || targetCid != self.currentCid) return;
        self.subtitleLoading = NO;
        if (error || ![result isKindOfClass:NSDictionary.class]) {
            BNTrace(@"player subtitle_meta error=%@", error.localizedDescription ?: @"");
            if (self.visiblePanel == 5) [self rebuildSubtitleRows];
            [self updateUtilityButtons];
            return;
        }
        BOOL needLogin = [result[@"need_login"] boolValue];
        NSArray *tracks = [result[@"tracks"] isKindOfClass:NSArray.class] ? result[@"tracks"] : @[];
        self.subtitleNeedLogin = needLogin;
        self.subtitleTracks = tracks;
        NSDictionary *chosen = nil;
        if (self.subtitleEnabled && tracks.count > 0) {
            NSString *prefLan = [[NSUserDefaults standardUserDefaults] stringForKey:BNSubtitlePreferredLanKey] ?: @"";
            if (prefLan.length) {
                for (NSDictionary *t in tracks) {
                    if ([t[@"lan"] isKindOfClass:NSString.class] && [t[@"lan"] isEqualToString:prefLan]) {
                        chosen = t;
                        break;
                    }
                }
            }
            if (!chosen) chosen = tracks.firstObject;
        }
        if (chosen) {
            [self applySubtitleTrackSelection:chosen persist:NO];
        } else {
            self.activeSubtitleId = @"";
            self.activeSubtitleURL = @"";
            self.subtitleView.subtitleEnabled = self.subtitleEnabled;
            [self.subtitleView clear];
            [self updateUtilityButtons];
        }
        BNTrace(@"player subtitle_meta cid=%lld tracks=%lu need_login=%d active=%@",
                targetCid, (unsigned long)tracks.count, needLogin ? 1 : 0, self.activeSubtitleId ?: @"");
        if (self.visiblePanel == 5) [self rebuildSubtitleRows];
    }];
}

- (void)applySubtitleTrackSelection:(nullable NSDictionary *)track persist:(BOOL)persist {
    if (!track) {
        self.subtitleEnabled = NO;
        self.activeSubtitleId = @"";
        self.activeSubtitleURL = @"";
        self.subtitleView.subtitleEnabled = NO;
        [self.subtitleView clear];
        if (persist) {
            [[NSUserDefaults standardUserDefaults] setBool:NO forKey:BNSubtitleEnabledKey];
        }
        [self updateUtilityButtons];
        BNTrace(@"player subtitle_off");
        return;
    }
    self.subtitleEnabled = YES;
    self.subtitleView.subtitleEnabled = YES;
    NSString *trackId = [track[@"id"] isKindOfClass:NSString.class] ? track[@"id"] : @"";
    NSString *url = [track[@"url"] isKindOfClass:NSString.class] ? track[@"url"] : @"";
    NSString *lan = [track[@"lan"] isKindOfClass:NSString.class] ? track[@"lan"] : @"";
    if (persist) {
        [[NSUserDefaults standardUserDefaults] setBool:YES forKey:BNSubtitleEnabledKey];
        if (lan.length) {
            [[NSUserDefaults standardUserDefaults] setObject:lan forKey:BNSubtitlePreferredLanKey];
        }
    }
    self.activeSubtitleId = trackId;
    self.activeSubtitleURL = url;
    [self updateUtilityButtons];
    if (!url.length) {
        [self.subtitleView clear];
        return;
    }
    NSArray<NSDictionary *> *cached = [self.subtitleCache objectForKey:url];
    if (cached) {
        [self.subtitleView setCues:cached];
        [self.subtitleView updateTimeSeconds:CMTimeGetSeconds([self.player currentTime])];
        BNTrace(@"player subtitle_cues cached=1 lan=%@ cues=%lu", lan, (unsigned long)cached.count);
        return;
    }
    NSInteger generation = ++self.subtitleGeneration;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchSubtitleBCCAtURL:url completion:^(NSArray<NSDictionary *> *cues, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown || generation != self.subtitleGeneration || ![self.activeSubtitleURL isEqualToString:url]) return;
        if (cues.count) {
            [self.subtitleCache setObject:cues forKey:url];
            [self.subtitleView setCues:cues];
            [self.subtitleView updateTimeSeconds:CMTimeGetSeconds([self.player currentTime])];
            BNTrace(@"player subtitle_cues cached=0 lan=%@ cues=%lu", lan, (unsigned long)cues.count);
        } else {
            [self.subtitleView clear];
            BNTrace(@"player subtitle_cues error=%@", error.localizedDescription ?: @"empty");
        }
        [self updateUtilityButtons];
    }];
}

- (UIButton *)badgedRowWithBadge:(NSString *)badgeText
                            title:(NSString *)title
                              tag:(NSInteger)tag
                         selected:(BOOL)selected
                           target:(SEL)action {
    BNTheme *theme = [BNTheme sharedTheme];
    UIButton *row = [BNPanelRowButton buttonWithType:UIButtonTypeCustom];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.tag = tag;
    row.backgroundColor = selected ? [theme color:BNColorRoleAccentSoft] : UIColor.clearColor;
    row.layer.cornerRadius = [theme radius:BNRadiusControl];
    [row addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];

    UILabel *badge = [UILabel new];
    badge.translatesAutoresizingMaskIntoConstraints = NO;
    badge.text = badgeText;
    badge.textAlignment = NSTextAlignmentCenter;
    badge.font = [theme monospacedFont:BNTextRoleBadge];
    badge.textColor = selected ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextSecondary];
    badge.layer.cornerRadius = [theme radius:BNRadiusMicro];
    badge.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    badge.layer.borderColor = [(selected ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleSeparator]) CGColor];
    badge.userInteractionEnabled = NO;
    [row addSubview:badge];

    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = title;
    label.font = [theme font:BNTextRoleBody];
    label.textColor = selected ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextPrimary];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.userInteractionEnabled = NO;
    [row addSubview:label];

    UIImageView *check = [UIImageView new];
    check.translatesAutoresizingMaskIntoConstraints = NO;
    check.image = [theme iconNamed:@"check" size:16 filled:NO];
    check.tintColor = [theme color:BNColorRoleAccentText];
    check.hidden = !selected;
    [row addSubview:check];
    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:34],
        [badge.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:10],
        [badge.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [badge.widthAnchor constraintEqualToConstant:44],
        [badge.heightAnchor constraintEqualToConstant:20],
        [label.leadingAnchor constraintEqualToAnchor:badge.trailingAnchor constant:10],
        [label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:check.leadingAnchor constant:-6],
        [check.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-10],
        [check.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [check.widthAnchor constraintEqualToConstant:16],
        [check.heightAnchor constraintEqualToConstant:16],
    ]];
    return row;
}

- (void)rebuildSubtitleRows {
    if (!self.panelsBuilt) return;
    for (UIView *view in self.subtitleStack.arrangedSubviews) {
        [self.subtitleStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    for (UIView *view in self.subtitleOuterStack.arrangedSubviews) {
        [self.subtitleOuterStack removeArrangedSubview:view];
    }
    NSString *detail = @"无字幕";
    if (self.subtitleLoading) {
        detail = @"加载中";
    } else if (self.subtitleTracks.count > 0) {
        detail = [NSString stringWithFormat:@"%lu 轨", (unsigned long)self.subtitleTracks.count];
    } else if (self.subtitleNeedLogin && !self.loggedIn) {
        detail = @"需登录";
    }
    [self.subtitleOuterStack addArrangedSubview:[self panelTitleRow:@"字幕" detail:detail]];
    [self.subtitleOuterStack addArrangedSubview:self.subtitleScroll];

    BOOL offSelected = !self.subtitleEnabled || !self.activeSubtitleURL.length;
    UIButton *offRow = [self choiceRowTitle:@"关闭字幕" tag:-1 selected:offSelected];
    [offRow addTarget:self action:@selector(subtitleRowTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self.subtitleStack addArrangedSubview:offRow];

    BNTheme *theme = [BNTheme sharedTheme];
    if (self.subtitleTracks.count == 0) {
        if (self.subtitleNeedLogin && !self.loggedIn) {
            UIButton *loginRow = [BNPanelRowButton buttonWithType:UIButtonTypeCustom];
            loginRow.translatesAutoresizingMaskIntoConstraints = NO;
            loginRow.layer.cornerRadius = [theme radius:BNRadiusControl];
            loginRow.backgroundColor = [theme color:BNColorRoleAccentSoft];
            loginRow.titleLabel.font = [theme font:BNTextRoleBody];
            [loginRow setTitle:@"登录后查看官方 / AI 字幕" forState:UIControlStateNormal];
            [loginRow setTitleColor:[theme color:BNColorRoleAccentText] forState:UIControlStateNormal];
            [loginRow addTarget:self action:@selector(subtitleLoginTapped) forControlEvents:UIControlEventTouchUpInside];
            [loginRow.heightAnchor constraintEqualToConstant:36].active = YES;
            [self.subtitleStack addArrangedSubview:loginRow];
        } else {
            UILabel *hint = [UILabel new];
            hint.translatesAutoresizingMaskIntoConstraints = NO;
            hint.text = self.subtitleLoading ? @"正在获取字幕轨道…" : @"该视频暂无可用字幕";
            hint.font = [theme font:BNTextRoleMeta];
            hint.textColor = [theme color:BNColorRoleTextSecondary];
            hint.textAlignment = NSTextAlignmentCenter;
            [hint.heightAnchor constraintEqualToConstant:32].active = YES;
            [self.subtitleStack addArrangedSubview:hint];
        }
    } else {
        for (NSInteger i = 0; i < (NSInteger)self.subtitleTracks.count; i++) {
            NSDictionary *track = self.subtitleTracks[i];
            BOOL isAI = [track[@"is_ai"] boolValue];
            NSString *badgeText = isAI ? @"AI" : @"官方";
            NSString *lanDoc = [track[@"lan_doc"] isKindOfClass:NSString.class] ? track[@"lan_doc"] : @"";
            NSString *author = [track[@"author"] isKindOfClass:NSString.class] ? track[@"author"] : @"";
            NSString *title = (!isAI && author.length)
                ? [NSString stringWithFormat:@"%@ · %@", lanDoc, author]
                : (lanDoc.length ? lanDoc : @"字幕");
            NSString *trackURL = [track[@"url"] isKindOfClass:NSString.class] ? track[@"url"] : @"";
            BOOL selected = self.subtitleEnabled && trackURL.length && [trackURL isEqualToString:self.activeSubtitleURL];
            UIButton *row = [self badgedRowWithBadge:badgeText
                                               title:title
                                                 tag:i
                                            selected:selected
                                              target:@selector(subtitleRowTapped:)];
            [self.subtitleStack addArrangedSubview:row];
        }
    }
    [self updatePanelScrollHeights];
}

- (void)subtitleRowTapped:(UIButton *)sender {
    NSInteger index = sender.tag;
    [self hideAllPanels];
    if (index < 0 || index >= (NSInteger)self.subtitleTracks.count) {
        [self applySubtitleTrackSelection:nil persist:YES];
        return;
    }
    NSDictionary *track = self.subtitleTracks[index];
    [self applySubtitleTrackSelection:track persist:YES];
}

- (void)subtitleLoginTapped {
    [self hideAllPanels];
    if (self.loginHandler) self.loginHandler();
}

#pragma mark - Videoshot

- (void)reloadVideoshotIfNeeded {
    if (self.tearingDown || self.currentCid <= 0 || (!self.currentBvid.length && self.currentAid <= 0)) return;
    NSInteger generation = ++self.videoshotGeneration;
    long long targetCid = self.currentCid;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchVideoshotForBvid:self.currentBvid ?: @""
                                                   aid:self.currentAid
                                                   cid:targetCid
                                            completion:^(NSDictionary *result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown || generation != self.videoshotGeneration || targetCid != self.currentCid) return;
        if (error || ![result isKindOfClass:NSDictionary.class]) {
            BNTrace(@"player videoshot error=%@", error.localizedDescription ?: @"");
            return;
        }
        NSArray *rawImages = [result[@"images"] isKindOfClass:NSArray.class] ? result[@"images"] : @[];
        NSMutableArray<NSString *> *images = [NSMutableArray arrayWithCapacity:rawImages.count];
        for (id item in rawImages) {
            if ([item isKindOfClass:NSString.class] && [item length] > 0) [images addObject:item];
        }
        NSArray *rawIndex = [result[@"index"] isKindOfClass:NSArray.class] ? result[@"index"] : @[];
        NSMutableArray<NSNumber *> *index = [NSMutableArray arrayWithCapacity:rawIndex.count];
        for (id item in rawIndex) {
            if ([item respondsToSelector:@selector(longLongValue)]) [index addObject:@([item longLongValue])];
        }
        NSInteger cols = MAX(1, [result[@"img_x_len"] integerValue]);
        NSInteger rows = MAX(1, [result[@"img_y_len"] integerValue]);
        self.videoshotImages = images;
        self.videoshotIndex = index;
        self.videoshotCols = cols;
        self.videoshotRows = rows;
        self.lastPreviewFrameIndex = NSNotFound;

        NSString *pvdata = [result[@"pvdata"] isKindOfClass:NSString.class] ? result[@"pvdata"] : @"";
        if (images.count > 0 && index.count == 0 && pvdata.length > 0) {
            [self loadVideoshotPvdataAtURL:pvdata generation:generation cid:targetCid];
        } else if (images.count > 0 && index.count > 0) {
            [self loadVideoshotSpriteAtURL:images.firstObject generation:generation priority:NSURLSessionTaskPriorityLow];
        }
        BNTrace(@"player videoshot cid=%lld sheets=%lu index=%lu grid=%ldx%ld",
                targetCid, (unsigned long)images.count, (unsigned long)index.count, (long)cols, (long)rows);
    }];
}

- (void)loadVideoshotPvdataAtURL:(NSString *)urlString generation:(NSInteger)generation cid:(long long)targetCid {
    NSURL *url = [NSURL URLWithString:urlString];
    NSURLSession *session = [BNBiliClient sharedClient].cdnSession;
    if (!url || !session) return;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReturnCacheDataElseLoad timeoutInterval:10.0];
    [request setValue:@"https://www.bilibili.com/" forHTTPHeaderField:@"Referer"];
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        (void)response;
        if (error || data.length < 2) return;
        const uint8_t *bytes = (const uint8_t *)data.bytes;
        NSUInteger count = data.length / 2;
        NSMutableArray<NSNumber *> *parsed = [NSMutableArray arrayWithCapacity:count];
        for (NSUInteger i = 0; i < count; i++) {
            uint16_t val = (uint16_t)(((uint16_t)bytes[i * 2] << 8) | bytes[i * 2 + 1]);
            [parsed addObject:@((long long)val)];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.tearingDown || generation != self.videoshotGeneration || targetCid != self.currentCid) return;
            self.videoshotIndex = parsed;
            if (self.videoshotImages.count > 0) {
                [self loadVideoshotSpriteAtURL:self.videoshotImages.firstObject generation:generation priority:NSURLSessionTaskPriorityLow];
            }
        });
    }];
    task.priority = NSURLSessionTaskPriorityLow;
    [task resume];
}

- (void)loadVideoshotSpriteAtURL:(NSString *)urlString generation:(NSInteger)generation priority:(float)priority {
    if (!urlString.length || [self.videoshotSpriteCache objectForKey:urlString]) return;
    if ([self.videoshotFetchingURLs containsObject:urlString]) return;
    NSURL *url = [NSURL URLWithString:urlString];
    NSURLSession *session = [BNBiliClient sharedClient].cdnSession;
    if (!url || !session) return;
    [self.videoshotFetchingURLs addObject:urlString];

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReturnCacheDataElseLoad timeoutInterval:12.0];
    [request setValue:@"https://www.bilibili.com/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"image/jpeg,image/png,image/*;q=0.8,*/*;q=0.5" forHTTPHeaderField:@"Accept"];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        (void)response;
        UIImage *decoded = nil;
        if (!error && data.length > 0) {
            CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
            if (src) {
                NSDictionary *opts = @{
                    (__bridge id)kCGImageSourceShouldCache: @YES,
                    (__bridge id)kCGImageSourceShouldCacheImmediately: @YES,
                };
                CGImageRef cg = CGImageSourceCreateImageAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
                if (cg) {
                    decoded = [UIImage imageWithCGImage:cg scale:1.0 orientation:UIImageOrientationUp];
                    CGImageRelease(cg);
                }
                CFRelease(src);
            }
            if (!decoded) {
                decoded = [UIImage imageWithData:data];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [self.videoshotFetchingURLs removeObject:urlString];
            if (self.tearingDown || generation != self.videoshotGeneration || !decoded) return;
            [self.videoshotSpriteCache setObject:decoded forKey:urlString];
            if ((self.panSeeking || self.scrubbing || (!self.seekHUD.hidden && self.seekPreviewActive)) && !self.tearingDown) {
                NSTimeInterval target = self.seekFromScrubber
                    ? (self.scrubber.value * self.durationSeconds)
                    : self.panTargetSeconds;
                BOOL hasMeta = NO;
                UIImage *frameImg = [self previewImageForTimeSeconds:target hasMetadata:&hasMeta];
                if (hasMeta && frameImg) {
                    [self updateSeekTimeLabelForTarget:target];
                    self.seekPreviewImageView.image = frameImg;
                    self.seekPreviewImageView.hidden = NO;
                    self.seekPreviewContainer.hidden = NO;
                    self.seekPreviewActive = YES;
                    self.seekScrimView.hidden = NO;
                    self.seekScrimView.alpha = 1.0;
                    self.seekHUD.hidden = NO;
                    self.seekHUD.alpha = 1.0;
                    if (self.controlsView && self.seekScrimView.superview == self) {
                        [self insertSubview:self.seekScrimView belowSubview:self.controlsView];
                    }
                    [self layoutGestureFeedback];
                    [self bringSubviewToFront:self.seekHUD];
                }
            }
        });
    }];
    task.priority = priority;
    [task resume];
}

- (nullable UIImage *)previewImageForTimeSeconds:(NSTimeInterval)seconds hasMetadata:(BOOL *)outHasMeta {
    if (outHasMeta) *outHasMeta = NO;
    if (self.videoshotImages.count == 0 || self.videoshotIndex.count == 0) return nil;
    if (outHasMeta) *outHasMeta = YES;

    NSInteger count = (NSInteger)self.videoshotIndex.count;
    NSInteger lo = 0;
    NSInteger hi = count;
    while (lo < hi) {
        NSInteger mid = lo + (hi - lo) / 2;
        if (self.videoshotIndex[mid].doubleValue <= seconds + 0.05) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    NSInteger frameIdx = MAX(0, MIN(count - 1, lo - 1));
    NSInteger cols = MAX(1, self.videoshotCols);
    NSInteger rows = MAX(1, self.videoshotRows);
    NSInteger perSheet = cols * rows;
    NSInteger sheetIdx = MIN((NSInteger)self.videoshotImages.count - 1, frameIdx / perSheet);
    NSInteger localIdx = frameIdx % perSheet;
    NSInteger col = localIdx % cols;
    NSInteger row = localIdx / cols;

    NSString *sheetURL = self.videoshotImages[sheetIdx];
    UIImage *sheet = [self.videoshotSpriteCache objectForKey:sheetURL];
    if (!sheet) {
        [self loadVideoshotSpriteAtURL:sheetURL generation:self.videoshotGeneration priority:NSURLSessionTaskPriorityHigh];
        return nil;
    }
    if (frameIdx == self.lastPreviewFrameIndex && self.seekPreviewImageView.image) {
        return self.seekPreviewImageView.image;
    }
    CGImageRef cg = sheet.CGImage;
    if (!cg) return nil;
    CGFloat tileW = (CGFloat)CGImageGetWidth(cg) / (CGFloat)cols;
    CGFloat tileH = (CGFloat)CGImageGetHeight(cg) / (CGFloat)rows;
    if (tileW < 2.0 || tileH < 2.0) return nil;
    CGRect cropRect = CGRectMake(floor(col * tileW), floor(row * tileH), floor(tileW), floor(tileH));
    CGImageRef sub = CGImageCreateWithImageInRect(cg, cropRect);
    if (!sub) return nil;
    UIImage *cropped = [UIImage imageWithCGImage:sub scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(sub);
    self.lastPreviewFrameIndex = frameIdx;
    return cropped;
}

#pragma mark - Media Info Overlay

- (NSString *)formatBitrate:(long long)bps {
    if (bps <= 0) return @"未知";
    if (bps >= 1000000) return [NSString stringWithFormat:@"%.2f Mbps", (double)bps / 1000000.0];
    return [NSString stringWithFormat:@"%.0f kbps", (double)bps / 1000.0];
}

- (double)currentForwardBufferSeconds {
    if (!self.item || !self.player) return 0.0;
    NSTimeInterval nowSec = CMTimeGetSeconds([self.player currentTime]);
    if (!isfinite(nowSec) || nowSec < 0) nowSec = 0.0;
    double maxEnd = nowSec;
    for (NSValue *val in self.item.loadedTimeRanges) {
        CMTimeRange range = val.CMTimeRangeValue;
        double start = CMTimeGetSeconds(range.start);
        double dur = CMTimeGetSeconds(range.duration);
        if (isfinite(start) && isfinite(dur) && start <= nowSec + 0.5 && start + dur > maxEnd) {
            maxEnd = start + dur;
        }
    }
    return MAX(0.0, maxEnd - nowSec);
}

- (NSAttributedString *)buildMediaInfoAttributedText {
    NSDictionary *stats = self.currentStreamStats ?: @{};
    NSInteger w = [stats[@"width"] integerValue];
    NSInteger h = [stats[@"height"] integerValue];
    NSString *fps = [stats[@"frame_rate"] isKindOfClass:NSString.class] ? stats[@"frame_rate"] : @"";
    if ((w <= 0 || h <= 0 || !fps.length) && self.item) {
        AVAssetTrack *vTrack = nil;
        for (AVPlayerItemTrack *it in self.item.tracks) {
            if ([it.assetTrack.mediaType isEqualToString:AVMediaTypeVideo]) { vTrack = it.assetTrack; break; }
        }
        if (!vTrack && self.item.asset && [self.item.asset statusOfValueForKey:@"tracks" error:nil] == AVKeyValueStatusLoaded) {
            vTrack = [self.item.asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
        }
        if (vTrack) {
            if (w <= 0 || h <= 0) {
                CGSize sz = vTrack.naturalSize;
                if (sz.width > 0 && sz.height > 0) { w = (NSInteger)llround(sz.width); h = (NSInteger)llround(sz.height); }
            }
            if (!fps.length && vTrack.nominalFrameRate > 0) {
                fps = [NSString stringWithFormat:@"%.1f", vTrack.nominalFrameRate];
            }
        }
    }
    NSString *resText = (w > 0 && h > 0)
        ? [NSString stringWithFormat:@"%ld×%ld @ %@ fps", (long)w, (long)h, fps.length ? fps : @"--"]
        : [NSString stringWithFormat:@"%@ (%ld)", self.currentQualityLabel ?: @"默认", (long)self.currentQuality];

    NSString *vCodec = [stats[@"video_codec"] isKindOfClass:NSString.class] ? stats[@"video_codec"] : @"";
    NSInteger vCodecId = [stats[@"video_codecid"] integerValue];
    NSString *vCodecLabel = vCodecId == 12 ? @"HEVC" : (vCodecId == 7 || [vCodec hasPrefix:@"avc1"] ? @"AVC/H.264" : @"Video");
    NSString *vBitrate = [self formatBitrate:[stats[@"video_bandwidth"] longLongValue]];
    NSString *videoText = vCodec.length
        ? [NSString stringWithFormat:@"%@ (%@) · %@", vCodec, vCodecLabel, vBitrate]
        : [NSString stringWithFormat:@"%@ · %@", vCodecLabel, vBitrate];

    BOOL hasAudioTrack = stats[@"has_audio"] ? [stats[@"has_audio"] boolValue] : YES;
    NSString *aCodec = [stats[@"audio_codec"] isKindOfClass:NSString.class] ? stats[@"audio_codec"] : @"";
    NSString *aBitrate = [self formatBitrate:[stats[@"audio_bandwidth"] longLongValue]];
    NSString *audioText = !hasAudioTrack
        ? @"无音轨 (纯视频流)"
        : (aCodec.length
           ? [NSString stringWithFormat:@"%@ (AAC) · %@", aCodec, aBitrate]
           : @"随流内嵌 AAC");

    NSString *mediaType = [stats[@"media_type"] isKindOfClass:NSString.class] ? stats[@"media_type"] : @"";
    NSString *proto = [mediaType isEqualToString:@"dash"] ? @"DASH / 本地 HLS Range" : @"Progressive MP4";
    NSString *cdnHost = [stats[@"cdn_host"] isKindOfClass:NSString.class] ? stats[@"cdn_host"] : @"";
    double bufSec = [self currentForwardBufferSeconds];
    NSString *netText = [NSString stringWithFormat:@"%@ · 缓冲 %.1fs\nCDN: %@",
                         proto, bufSec, cdnHost.length ? cdnHost : @"--"];

    NSString *loudText = [NSString stringWithFormat:@"%@模式", BNVolumeBalanceModeTitle(self.volumeBalanceMode)];
    if (self.volumeBalanceMode != BNVolumeBalanceModeOff && self.audioProcessor) {
        if (self.audioProcessor->_loudnessValid) {
            double gdb = [self.audioProcessor targetGainDBForMode:self.volumeBalanceMode];
            NSString *path = self.audioProcessor.tapProcessed ? @"Tap DSP" : (self.audioTapSkipped ? @"音量补偿" : @"待激活");
            loudText = [NSString stringWithFormat:@"%@ · 测量 %.1f LUFS · %+.1f dB (%@)",
                        BNVolumeBalanceModeTitle(self.volumeBalanceMode),
                        self.audioProcessor->_measuredI, gdb, path];
        } else {
            loudText = [NSString stringWithFormat:@"%@ · 动态自适应", BNVolumeBalanceModeTitle(self.volumeBalanceMode)];
        }
    }

    BOOL isPlaying = self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying;
    NSString *playState = isPlaying
        ? [NSString stringWithFormat:@"播放中 (%.2g×)", self.player.rate]
        : @"已暂停";

    NSString *body = [NSString stringWithFormat:
                      @"视频编号: %@ · CID %lld · %@\n"
                      @"画质分辨率: %@ (%@)\n"
                      @"视频编码: %@\n"
                      @"音频编码: %@\n"
                      @"传输缓冲: %@\n"
                      @"音量均衡: %@",
                      self.currentBvid.length ? self.currentBvid : @"--", self.currentCid, playState,
                      resText, self.currentQualityLabel ?: @"",
                      videoText,
                      audioText,
                      netText,
                      loudText];
    NSMutableParagraphStyle *para = [NSMutableParagraphStyle new];
    para.lineSpacing = 4.0;
    return [[NSAttributedString alloc] initWithString:body attributes:@{
        NSFontAttributeName: [[BNTheme sharedTheme] monospacedFont:BNTextRoleMicro],
        NSForegroundColorAttributeName: [[BNTheme sharedTheme] color:BNColorRoleOnMedia],
        NSParagraphStyleAttributeName: para,
    }];
}

- (void)clampMediaInfoOffset {
    if (!self.mediaInfoActive || self.mediaInfoView.hidden) return;
    CGSize containerSize = self.bounds.size;
    CGSize cardSize = self.mediaInfoView.bounds.size;
    if (containerSize.width <= 0 || containerSize.height <= 0 || cardSize.width <= 0 || cardSize.height <= 0) return;
    CGFloat margin = 8.0;
    CGFloat maxOffsetX = MAX(0.0, (containerSize.width - cardSize.width) * 0.5 - margin);
    CGFloat maxOffsetY = MAX(0.0, (containerSize.height - cardSize.height) * 0.5 - margin);
    self.mediaInfoCenterXConstraint.constant = MAX(-maxOffsetX, MIN(maxOffsetX, self.mediaInfoCenterXConstraint.constant));
    self.mediaInfoCenterYConstraint.constant = MAX(-maxOffsetY, MIN(maxOffsetY, self.mediaInfoCenterYConstraint.constant));
}

- (void)refreshMediaInfoContentIfVisible {
    if (!self.mediaInfoActive || self.mediaInfoView.hidden || self.tearingDown) return;
    self.mediaInfoTitleLabel.text = [NSString stringWithFormat:@"视频统计信息 · %@", self.currentQualityLabel ?: @"媒体信息"];
    self.mediaInfoTextLabel.attributedText = [self buildMediaInfoAttributedText];
}

- (void)scheduleMediaInfoRefresh {
    NSInteger generation = ++self.mediaInfoRefreshGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown || !self.mediaInfoActive || self.mediaInfoView.hidden) return;
        if (generation != self.mediaInfoRefreshGeneration) return;
        [self refreshMediaInfoContentIfVisible];
        [self scheduleMediaInfoRefresh];
    });
}

- (void)showMediaInfoOverlay {
    BOOL wasHidden = self.mediaInfoView.hidden;
    if (wasHidden) {
        self.mediaInfoCenterXConstraint.constant = 0;
        self.mediaInfoCenterYConstraint.constant = 0;
    }
    self.mediaInfoActive = YES;
    self.mediaInfoView.hidden = NO;
    self.mediaInfoView.userInteractionEnabled = YES;
    self.mediaInfoCloseButton.userInteractionEnabled = YES;
    [self.mediaInfoView bringSubviewToFront:self.mediaInfoCloseButton];
    [self refreshMediaInfoContentIfVisible];
    [self bringSubviewToFront:self.mediaInfoView];
    [self layoutIfNeeded];
    [self clampMediaInfoOffset];
    [self scheduleMediaInfoRefresh];
    if ([BNTheme sharedTheme].reduceMotion) {
        self.mediaInfoView.alpha = 1;
    } else {
        [UIView animateWithDuration:BNMotionFade
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                         animations:^{
                             self.mediaInfoView.alpha = 1;
                         }
                         completion:nil];
    }
}

- (void)hideMediaInfoOverlay {
    self.mediaInfoActive = NO;
    self.mediaInfoView.userInteractionEnabled = NO;
    self.mediaInfoRefreshGeneration += 1;
    if (self.mediaInfoView.hidden) {
        self.mediaInfoView.alpha = 0;
        return;
    }
    if ([BNTheme sharedTheme].reduceMotion) {
        self.mediaInfoView.hidden = YES;
        self.mediaInfoView.alpha = 0;
        return;
    }
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:BNMotionFade
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                     animations:^{
                         self.mediaInfoView.alpha = 0;
                     }
                     completion:^(BOOL finished) {
                         (void)finished;
                         __strong typeof(weakSelf) self = weakSelf;
                         if (self && !self.mediaInfoActive) self.mediaInfoView.hidden = YES;
                     }];
}

- (void)mediaInfoCloseTapped {
    if (!self.mediaInfoActive && self.mediaInfoView.hidden) return;
    self.mediaInfoActive = NO;
    self.longPressOpenedMediaInfo = NO;
    [self hideMediaInfoOverlay];
    BNTrace(@"gesture media_info closed");
}

- (void)mediaInfoPanned:(UIPanGestureRecognizer *)gesture {
    if (!self.mediaInfoActive || self.mediaInfoView.hidden || self.tearingDown) return;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.mediaInfoDragStartOffset = CGPointMake(self.mediaInfoCenterXConstraint.constant,
                                                    self.mediaInfoCenterYConstraint.constant);
        [self bringSubviewToFront:self.mediaInfoView];
    } else if (gesture.state == UIGestureRecognizerStateChanged) {
        CGPoint t = [gesture translationInView:self];
        self.mediaInfoCenterXConstraint.constant = self.mediaInfoDragStartOffset.x + t.x;
        self.mediaInfoCenterYConstraint.constant = self.mediaInfoDragStartOffset.y + t.y;
        [self clampMediaInfoOffset];
        [self layoutIfNeeded];
    } else if (gesture.state == UIGestureRecognizerStateEnded
               || gesture.state == UIGestureRecognizerStateCancelled) {
        [self clampMediaInfoOffset];
        BNTrace(@"gesture media_info drag x=%.1f y=%.1f",
                self.mediaInfoCenterXConstraint.constant,
                self.mediaInfoCenterYConstraint.constant);
    }
}

- (void)rebuildSpeedRows {
    if (!self.panelsBuilt) return;
    for (UIView *view in self.speedStack.arrangedSubviews) {
        [self.speedStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    NSArray<NSNumber *> *rates = @[@2.0, @1.5, @1.25, @1.0, @0.75, @0.5];
    for (NSNumber *rate in rates) {
        NSInteger tag = (NSInteger)lround(rate.doubleValue * 100.0);
        BOOL selected = fabs(rate.doubleValue - self.desiredSpeed) < 0.001;
        UIButton *row = [self glassChoiceRowWithTitle:BNSpeedMenuTitle(rate.doubleValue)
                                                tag:tag
                                           selected:selected
                                              muted:NO
                                             target:@selector(speedRowTapped:)];
        [self.speedStack addArrangedSubview:row];
    }
    self.speedContentHeight = rates.count * 44.0;
    [self updatePanelScrollHeights];
}

- (void)speedRowTapped:(UIButton *)sender {
    double speed = sender.tag / 100.0;
    [self hideAllPanels];
    [self setPlaybackSpeed:speed];
}

- (void)rebuildPartsRows {
    if (!self.panelsBuilt) return;
    for (UIView *view in self.partsOuterStack.arrangedSubviews) {
        [self.partsOuterStack removeArrangedSubview:view];
        if (view != self.partsTableView) [view removeFromSuperview];
    }
    NSString *detail = [NSString stringWithFormat:@"共 %lu P", (unsigned long)self.parts.count];
    [self.partsOuterStack addArrangedSubview:[self panelTitleRow:@"选集" detail:detail]];
    [self.partsOuterStack addArrangedSubview:self.partsTableView];
    self.partsHeightConstraint.constant = MIN(200.0, MAX(80.0, self.parts.count * 36.0));
    [self.partsTableView reloadData];
    NSInteger activeIndex = NSNotFound;
    for (NSInteger idx = 0; idx < (NSInteger)self.parts.count; idx++) {
        if ([self.parts[idx][@"cid"] longLongValue] == self.currentCid) {
            activeIndex = idx;
            break;
        }
    }
    if (activeIndex != NSNotFound) {
        NSIndexPath *activePath = [NSIndexPath indexPathForRow:activeIndex inSection:0];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (activeIndex < (NSInteger)self.parts.count) {
                [self.partsTableView scrollToRowAtIndexPath:activePath
                                           atScrollPosition:UITableViewScrollPositionMiddle
                                                   animated:NO];
            }
        });
    }
}

#pragma mark - Parts Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return (NSInteger)self.parts.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BNPartRowCell *cell = [tableView dequeueReusableCellWithIdentifier:@"BNPartRowCell" forIndexPath:indexPath];
    NSDictionary *part = self.parts[indexPath.row];
    long long cid = [part[@"cid"] longLongValue];
    NSInteger page = [part[@"page"] integerValue];
    NSString *title = [part[@"title"] isKindOfClass:NSString.class] ? part[@"title"] : @"";
    NSString *rowTitle = [NSString stringWithFormat:@"P%ld   %@", (long)MAX(1, page), title];
    [cell configureWithTitle:rowTitle selected:(cid == self.currentCid)];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)self.parts.count) return;
    long long cid = [self.parts[indexPath.row][@"cid"] longLongValue];
    if (cid == self.currentCid) {
        [self hideAllPanels];
        return;
    }
    [self hideAllPanels];
    if (![self beginPartSwitchToCid:cid]) {
        BNShowToast(@"当前状态不能切换分P", YES);
    }
}

- (void)partRowTapped:(UIButton *)sender {
    long long cid = (long long)sender.tag;
    if (cid == self.currentCid) {
        [self hideAllPanels];
        return;
    }
    [self hideAllPanels];
    if (![self beginPartSwitchToCid:cid]) {
        BNShowToast(@"当前状态不能切换分P", YES);
    }
}


- (NSString *)qualityNameForQN:(NSInteger)qn {
    switch (qn) {
        case 16: return @"360P";
        case 32: return @"480P";
        case 64: return @"720P";
        case 74: return @"720P60";
        case 80: return @"1080P";
        case 112: return @"1080P+";
        case 116: return @"1080P60";
        case 120: return @"4K";
        case 125: return @"HDR";
        case 126: return @"杜比视界";
        case 127: return @"8K";
        default: return @"";
    }
}

- (NSString *)qualityMenuTitleForQN:(NSInteger)qn {
    switch (qn) {
        case 16: return @"360P 流畅";
        case 32: return @"480P 清晰";
        case 64: return @"720P 高清";
        case 74: return @"720P 60帧";
        case 80: return @"1080P 高清";
        case 112: return @"1080P 高码率";
        case 116: return @"1080P 60帧";
        case 120: return @"4K 超清";
        case 125: return @"HDR 真彩";
        case 126: return @"杜比视界";
        case 127: return @"8K 超高清";
        default: return [self qualityNameForQN:qn];
    }
}

- (void)updatePanelScrollHeights {
    if (!self.panelsBuilt) return;
    CGFloat playerHeight = CGRectGetHeight(self.bounds);
    CGFloat maxScroll = playerHeight > 140.0 ? MAX(110.0, playerHeight - 134.0) : 220.0;
    CGFloat bottomReserve = self.bottomBarHeightConstraint.constant + (self.compactBottomBar ? 4.0 : 6.0) + 8.0;
    CGFloat topReserve = 56.0;
    CGFloat internalPadding = BNSpace8 * 2.0;
    CGFloat maxGlassScroll = (playerHeight > 160.0)
        ? MAX(44.0, playerHeight - bottomReserve - topReserve - internalPadding)
        : 180.0;
    if (self.qualityHeightConstraint) {
        self.qualityHeightConstraint.constant = MIN(maxGlassScroll, MAX(44.0, self.qualityContentHeight));
    }
    if (self.speedHeightConstraint) {
        self.speedHeightConstraint.constant = MIN(maxGlassScroll, MAX(44.0, self.speedContentHeight));
    }
    if (self.partsHeightConstraint && self.parts.count > 0) {
        CGFloat partsIdeal = MAX(80.0, self.parts.count * 36.0);
        self.partsHeightConstraint.constant = MIN(MIN(240.0, maxScroll), partsIdeal);
    }
    if (self.subtitleHeightConstraint) {
        NSInteger rows = 1 + MAX(1, (NSInteger)self.subtitleTracks.count);
        CGFloat subtitleIdeal = rows * 34.0 + MAX(0, rows - 1) * 2.0 + 4.0;
        self.subtitleHeightConstraint.constant = MIN(MIN(240.0, maxScroll), subtitleIdeal);
    }
}

- (void)rebuildQualityRows {
    if (!self.panelsBuilt) return;
    for (UIView *view in self.qualityStack.arrangedSubviews) {
        [self.qualityStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }

    NSMutableArray<NSNumber *> *qualities = [self.availableQualities mutableCopy] ?: [NSMutableArray array];
    if (self.currentQuality > 0 && ![qualities containsObject:@(self.currentQuality)]) {
        [qualities addObject:@(self.currentQuality)];
        [qualities sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
            return [b compare:a];
        }];
    }
    if (!qualities.count && self.currentQuality > 0) [qualities addObject:@(self.currentQuality)];

    NSInteger count = 0;
    for (NSNumber *number in qualities) {
        NSInteger qn = number.integerValue;
        NSString *name = [self qualityMenuTitleForQN:qn];
        if (!name.length) continue;
        count += 1;
        BOOL selected = (qn == self.currentQuality);
        BOOL locked = qn > 64 && !self.loggedIn;
        UIButton *row = [self glassChoiceRowWithTitle:name
                                                tag:qn
                                           selected:selected
                                              muted:locked
                                             target:@selector(qualityRowTapped:)];
        row.accessibilityLabel = locked ? [NSString stringWithFormat:@"%@，需要登录", name] : name;
        [self.qualityStack addArrangedSubview:row];
    }
    self.qualityContentHeight = MAX(1, count) * 44.0;
    [self updatePanelScrollHeights];
}

- (void)qualityRowTapped:(UIButton *)sender {
    NSInteger qn = sender.tag;
    [self hideQualityPanel];
    if (qn == self.currentQuality) return;
    if (self.qualitySelectionHandler) self.qualitySelectionHandler(qn);
}

- (void)configureWithBvid:(NSString *)bvid
                      aid:(long long)aid
                      cid:(long long)cid
                    parts:(NSArray<NSDictionary *> *)parts {
    NSString *nextBvid = bvid ?: @"";
    if (![self.currentBvid isEqualToString:nextBvid]) {
        self.backgroundPlaybackOverride = 0;
    }
    self.currentBvid = nextBvid;
    self.currentAid = aid;
    self.currentCid = cid;
    self.parts = parts ?: @[];
    self.currentPart = 0;
    for (NSInteger index = 0; index < (NSInteger)self.parts.count; index++) {
        if ([self.parts[index][@"cid"] longLongValue] == cid) {
            self.currentPart = index;
            break;
        }
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"parts": self.parts} options:0 error:nil];
    if (data && self.playerHandle) {
        NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        int result = bili_player_set_parts(self.playerHandle, cid, json.UTF8String);
        if (result != 0) BNTrace(@"player parts_rejected error=%@", BNCoreLastError());
    }
    self.danmakuCid = 0;
    [self updateUtilityButtons];
    [self refreshMorePanel];
    BNTrace(@"player context bvid=%@ aid=%lld cid=%lld parts=%lu current=%ld",
            self.currentBvid, aid, cid, (unsigned long)self.parts.count, (long)self.currentPart);
}

- (void)setPlaybackSpeed:(double)speed {
    if (!self.playerHandle) return;
    if (bili_player_set_speed(self.playerHandle, speed) != 0) return;
    self.desiredSpeed = speed;
    [[NSUserDefaults standardUserDefaults] setDouble:speed forKey:@"BNPlaybackSpeed"];
    [self updateUtilityButtons];
    NSInteger phase = bili_player_phase(self.playerHandle);
    if ((phase == BiliPlayerPhasePlaying || phase == BiliPlayerPhaseBuffering)
        && self.player.rate > 0) {
        [self playAtDesiredRate];
    }
    BNTrace(@"player speed=%.2f phase=%ld rate=%.2f", speed, (long)phase, self.player.rate);
}

- (double)playbackSpeed {
    return self.desiredSpeed;
}

- (BOOL)beginPartSwitchToCid:(long long)cid {
    if (!self.playerHandle || !self.firstFrameRendered || self.switchInProgress) return NO;
    [self endLongPressRestoringPlayback:YES reason:@"part_switch"];
    if (bili_player_begin_part_switch(self.playerHandle, cid) != 0) {
        BNTrace(@"player part_rejected cid=%lld error=%@", cid, BNCoreLastError());
        return NO;
    }
    [self saveProgressNow];
    self.switchPartMode = YES;
    self.switchTargetCid = cid;
    self.switchInProgress = YES;
    self.switchApplying = NO;
    self.switchWasPlaying = self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying;
    self.switchTime = [self localProgressForCid:cid];
    self.switchGeneration += 1;
    NSInteger generation = self.switchGeneration;
    NSString *partTitle = @"下一集";
    for (NSDictionary *part in self.parts) {
        if ([part[@"cid"] longLongValue] == cid) {
            partTitle = [NSString stringWithFormat:@"P%@", part[@"page"] ?: @""];
            break;
        }
    }
    [self showSwitchStatus:[NSString stringWithFormat:@"正在切换至 %@", partTitle]];
    BNTrace(@"player part_switch_begin cid=%lld was_playing=%d", cid, self.switchWasPlaying);
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(22.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.switchGeneration || !self.switchInProgress) return;
        [self switchDidFail:@"分P切换超时，已保留原分P"];
    });
    if (self.partSelectionHandler) self.partSelectionHandler(cid);
    return YES;
}

- (void)loadPartSwitchPlayURLJSON:(NSString *)json {
    if (!self.switchInProgress) return;
    self.switchPartMode = YES;
    [self loadQualitySwitchPlayURLJSON:json];
}

#pragma mark - Quality switch

- (BOOL)beginQualitySwitch:(NSInteger)targetQuality {
    if (!self.playerHandle || !self.firstFrameRendered || self.switchInProgress) return NO;
    [self endLongPressRestoringPlayback:YES reason:@"quality_switch"];
    if (bili_player_begin_switch(self.playerHandle, (int32_t)targetQuality) != 0) return NO;
    self.switchInProgress = YES;
    self.switchApplying = NO;
    self.switchPartMode = NO;
    self.switchTargetCid = 0;
    self.switchTargetQN = targetQuality;
    self.switchTime = CMTimeGetSeconds([self.player currentTime]);
    if (!isfinite(self.switchTime) || self.switchTime < 0) self.switchTime = 0;
    NSInteger phase = bili_player_phase(self.playerHandle);
    self.switchWasPlaying = (self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying)
        || phase == BiliPlayerPhasePlaying || phase == BiliPlayerPhaseBuffering;
    self.switchGeneration += 1;
    NSInteger generation = self.switchGeneration;
    [self showSwitchStatus:[NSString stringWithFormat:@"正在切换至 %@", [self qualityNameForQN:targetQuality]]];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(22.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.switchGeneration || !self.switchInProgress) return;
        [self switchDidFail:@"切换超时，已保留原画质"];
    });
    BNTrace(@"player switch_begin target=%ld current_ms=%.0f", (long)targetQuality, self.switchTime * 1000.0);
    return YES;
}

- (void)loadQualitySwitchPlayURLJSON:(NSString *)json {
    BNTrace(@"switch_load_json in_progress=%d bytes=%lu", self.switchInProgress, (unsigned long)json.length);
    if (!self.switchInProgress || !self.playerHandle) return;
    if (!json.length) {
        [self switchDidFail:@"目标画质获取失败"];
        return;
    }
    int result = bili_player_load_switch_playurl(self.playerHandle, json.UTF8String);
    NSDictionary *snapshot = [self playerSnapshot];
    if (result != 0) {
        [self switchDidFail:snapshot[@"switch_error"] ?: @"目标画质不可用"];
        return;
    }
    NSDictionary *selection = [snapshot[@"switch_selection"] isKindOfClass:NSDictionary.class] ? snapshot[@"switch_selection"] : nil;
    if (!selection) {
        [self switchDidFail:@"目标画质资源为空"];
        return;
    }
    BNTrace(@"switch_selection media=%@ quality=%ld", selection[@"media_type"], (long)[selection[@"quality"] integerValue]);
    if ([selection[@"media_type"] isEqualToString:@"dash"]) {
        [self loadSwitchDASHIndexesForSelection:selection];
    } else {
        [self prepareSwitchItemForSelection:selection];
    }
}

- (void)loadSwitchDASHIndexesForSelection:(NSDictionary *)selection {
    BNTrace(@"switch_index_begin");
    NSDictionary *dash = selection[@"dash"];
    NSDictionary *video = [dash isKindOfClass:NSDictionary.class] ? dash[@"video"] : nil;
    NSDictionary *audio = ([dash isKindOfClass:NSDictionary.class] && [dash[@"audio"] isKindOfClass:NSDictionary.class]) ? dash[@"audio"] : nil;
    if (![video isKindOfClass:NSDictionary.class]) {
        [self switchDidFail:@"目标画质资源不完整"];
        return;
    }
    BOOL hasAudio = ([audio[@"url"] isKindOfClass:NSString.class] && [audio[@"url"] length] > 0);
    NSInteger generation = self.switchGeneration;
    __block NSData *videoData = nil;
    __block NSData *audioData = nil;
    __block NSData *videoInit = nil;
    __block NSData *audioInit = nil;
    __block NSError *videoError = nil;
    __block NSError *audioError = nil;
    __block NSInteger remaining = hasAudio ? 2 : 1;
    __weak typeof(self) weakSelf = self;
    void (^finishSwitchIndex)(void) = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.switchGeneration || !self.switchInProgress) return;
        if (videoError || !videoData.length) {
            [self switchDidFail:@"目标视频索引读取失败"];
            return;
        }
        if (hasAudio && (audioError || !audioData.length)) {
            [self switchDidFail:@"目标音频索引读取失败"];
            return;
        }
        const uint8_t *audioBytes = (hasAudio && audioData.length) ? (const uint8_t *)audioData.bytes : NULL;
        int32_t audioLen = (hasAudio && audioData.length) ? (int32_t)audioData.length : 0;
        int result = bili_player_set_switch_dash_index(self.playerHandle,
                                                       (const uint8_t *)videoData.bytes, (int32_t)videoData.length,
                                                       audioBytes, audioLen);
        if (result != 0) {
            NSDictionary *snapshot = [self playerSnapshot];
            [self switchDidFail:snapshot[@"switch_error"] ?: @"目标画质索引无效"];
            return;
        }
        char *rawSnapshot = bili_player_snapshot(self.playerHandle);
        NSData *capturedVideoInit = videoInit;
        NSData *capturedAudioInit = audioInit;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            CFTimeInterval prepStart = CACurrentMediaTime();
            NSError *snapError = nil;
            id snapshotObj = rawSnapshot ? BNCoreTakeJSON(rawSnapshot, &snapError) : nil;
            NSDictionary *snapshot = [snapshotObj isKindOfClass:NSDictionary.class] ? snapshotObj : @{};
            NSDictionary *ready = [snapshot[@"switch_selection"] isKindOfClass:NSDictionary.class] ? snapshot[@"switch_selection"] : nil;
            BNHLSAsset *hlsAsset = ready ? [BNHLSAsset assetFromSelection:ready] : nil;
            BNHLSProxyServer *preparedServer = nil;
            if (hlsAsset) {
                preparedServer = [BNHLSProxyServer new];
                [preparedServer preparePlaylistsForAsset:hlsAsset];
            }
            double prepMs = (CACurrentMediaTime() - prepStart) * 1000.0;
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || self.tearingDown || generation != self.switchGeneration || !self.switchInProgress) return;
                BNTrace(@"switch dash_prep_ms=%.1f has_audio=%d seeded_init=%lu+%lu segs=%lu+%lu",
                        prepMs, hasAudio ? 1 : 0, (unsigned long)capturedVideoInit.length, (unsigned long)capturedAudioInit.length,
                        (unsigned long)hlsAsset.videoSegments.count, (unsigned long)hlsAsset.audioSegments.count);
                [self prepareSwitchItemForSelection:ready
                                   preparedHLSAsset:hlsAsset
                                     preparedServer:preparedServer
                                      videoInitData:capturedVideoInit
                                      audioInitData:capturedAudioInit];
            });
        });
    };
    [self fetchDASHTrackIndexAndInit:video completion:^(NSData *indexData, NSData *initData, NSError *error) {
        videoData = indexData;
        videoInit = initData;
        videoError = error;
        remaining -= 1;
        if (remaining == 0) finishSwitchIndex();
    }];
    if (hasAudio) {
        [self fetchDASHTrackIndexAndInit:audio completion:^(NSData *indexData, NSData *initData, NSError *error) {
            audioData = indexData;
            audioInit = initData;
            audioError = error;
            remaining -= 1;
            if (remaining == 0) finishSwitchIndex();
        }];
    }
}

- (void)prepareSwitchItemForSelection:(NSDictionary *)selection {
    [self prepareSwitchItemForSelection:selection preparedHLSAsset:nil preparedServer:nil videoInitData:nil audioInitData:nil];
}

- (void)prepareSwitchItemForSelection:(nullable NSDictionary *)selection
                      preparedHLSAsset:(nullable BNHLSAsset *)preparedHLSAsset
                        preparedServer:(nullable BNHLSProxyServer *)preparedServer
                         videoInitData:(nullable NSData *)videoInitData
                         audioInitData:(nullable NSData *)audioInitData {
    if ([BNAutomationAction(@"BN_SWITCH_FAIL") isEqualToString:@"1"]) {
        [self switchDidFail:@"画质切换失败，已保留原画质"];
        return;
    }
    if (!selection || !self.switchInProgress) {
        [self switchDidFail:@"目标画质资源为空"];
        return;
    }
    AVURLAsset *asset = nil;
    if ([selection[@"media_type"] isEqualToString:@"dash"]) {
        BNHLSAsset *hlsAsset = preparedHLSAsset ?: [BNHLSAsset assetFromSelection:selection];
        if (!hlsAsset) {
            [self switchDidFail:@"目标画质资源不完整"];
            return;
        }
        BNHLSProxyServer *server = preparedServer ?: [BNHLSProxyServer new];
        NSError *error = nil;
        if (![server startWithAsset:hlsAsset session:[BNBiliClient sharedClient].cdnSession error:&error]) {
            [self switchDidFail:error.localizedDescription ?: @"目标视频流启动失败"];
            return;
        }
        if (videoInitData.length || audioInitData.length) {
            [server seedVideoInitData:videoInitData audioInitData:audioInitData];
        }
        self.pendingServer = server;
        asset = [AVURLAsset URLAssetWithURL:[NSURL URLWithString:server.masterURLString] options:nil];
        BNTrace(@"switch_prepare media=dash quality=%ld segments=%lu+%lu",
                (long)[selection[@"quality"] integerValue],
                (unsigned long)hlsAsset.videoSegments.count, (unsigned long)hlsAsset.audioSegments.count);
    } else {
        NSArray *segments = [selection[@"segments"] isKindOfClass:NSArray.class] ? selection[@"segments"] : @[];
        if (segments.count != 1) {
            [self switchDidFail:@"目标视频格式暂不支持"];
            return;
        }
        NSURL *url = [NSURL URLWithString:segments.firstObject[@"url"]];
        if (!url) {
            [self switchDidFail:@"目标视频地址无效"];
            return;
        }
        NSDictionary *headers = @{
            @"Referer": @"https://www.bilibili.com/",
            @"Origin": @"https://www.bilibili.com",
            @"User-Agent": @"Mozilla/5.0 (iPad; CPU OS 10_3_3 like Mac OS X) AppleWebKit/603.3.8 (KHTML, like Gecko) Mobile/14G60",
        };
        asset = [AVURLAsset URLAssetWithURL:url options:@{BNURLAssetHTTPHeaderFieldsKey: headers}];
        BNTrace(@"switch_prepare media=progressive quality=%ld",
                (long)[selection[@"quality"] integerValue]);
    }
    self.pendingSelection = selection;
    self.pendingLoudness = [selection[@"loudness"] isKindOfClass:NSDictionary.class] ? selection[@"loudness"] : nil;
    self.pendingStreamStats = [self streamStatsFromSelection:selection];
    self.pendingAudioProcessor = [[BNAudioLoudnessProcessor alloc] initWithLoudness:self.pendingLoudness mode:self.volumeBalanceMode];
    NSInteger generation = self.switchGeneration;
    __weak typeof(self) weakSelf = self;
    [asset loadValuesAsynchronouslyForKeys:@[@"playable"] completionHandler:^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || generation != self.switchGeneration || !self.switchInProgress) return;
            NSError *error = nil;
            AVKeyValueStatus status = [asset statusOfValueForKey:@"playable" error:&error];
            if (status != AVKeyValueStatusLoaded || !asset.isPlayable) {
                [self switchDidFail:@"目标画质无法播放"];
                return;
            }
            AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];
            item.audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmLowQualityZeroLatency;
            item.preferredForwardBufferDuration = 24.0;
            item.preferredPeakBitRate = 0;
            self.pendingItem = item;
            self.pendingItemReady = YES;
            BNTrace(@"switch_asset_ready quality=%ld", (long)[selection[@"quality"] integerValue]);
            [self applyPreparedSwitch];
        });
    }];
}

- (void)observePendingItem:(AVPlayerItem *)item {
    [self removePendingObserver];
    [item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:BNPlayerPendingItemStatusContext];
    self.observingPending = YES;
    self.pendingItemReady = (item.status == AVPlayerItemStatusReadyToPlay);
    if (self.pendingItemReady) [self applyPreparedSwitch];
}

- (void)removePendingObserver {
    if (!self.observingPending || !self.pendingItem) return;
    @try {
        [self.pendingItem removeObserver:self forKeyPath:@"status" context:BNPlayerPendingItemStatusContext];
    } @catch (__unused NSException *exception) {
    }
    self.observingPending = NO;
}

- (void)startSwitchedPlayback {
    if (!self.switchApplying || !self.item || self.switchPlaybackStarted) return;
    self.switchPlaybackStarted = YES;
    CMTime target = CMTimeMakeWithSeconds(self.switchTime, NSEC_PER_SEC);
    CMTime tolerance = CMTimeMakeWithSeconds(0.45, NSEC_PER_SEC);
    BNTrace(@"switch_item_ready seek_ms=%.0f", self.switchTime * 1000.0);
    __weak typeof(self) weakSelf = self;
    [self.player seekToTime:target toleranceBefore:tolerance toleranceAfter:tolerance completionHandler:^(BOOL finished) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.switchApplying) return;
        BNTrace(@"switch_seek_done finished=%d", finished);
        if (self.switchWasPlaying) {
            [self playAtDesiredRate];
        } else {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (self && self.switchApplying) [self completeSwitch];
            });
        }
    }];
    if (self.switchWasPlaying) [self playAtDesiredRate];
}

- (void)applyPreparedSwitch {
    if (!self.switchInProgress || !self.pendingItem) return;
    self.switchApplying = YES;
    self.switchPlaybackStarted = NO;
    self.oldItem = self.item;
    self.oldServer = self.hlsServer;
    self.hlsServer = nil;
    [self removeItemObservers];
    self.item = self.pendingItem;
    self.pendingItem = nil;
    self.pendingItemReady = NO;
    self.observingPending = NO;
    self.hlsServer = self.pendingServer;
    self.pendingServer = nil;
    self.currentLoudness = self.pendingLoudness;
    self.pendingLoudness = nil;
    self.currentStreamStats = self.pendingStreamStats;
    self.pendingStreamStats = nil;
    self.audioProcessor = self.pendingAudioProcessor;
    self.pendingAudioProcessor = nil;
    self.loudnessAppliedOnItem = NO;
    self.audioTapSkipped = NO;
    self.loudnessFallbackGeneration += 1;
    [self setEffectivePlayerVolume:1.0f];
    self.lastDisplayedSecond = -1;
    if (self.switchPartMode) {
        self.subtitleGeneration += 1;
        self.subtitleTracks = @[];
        self.subtitleNeedLogin = NO;
        self.subtitleLoading = YES;
        self.activeSubtitleId = @"";
        self.activeSubtitleURL = @"";
        [self.subtitleView clear];
        self.videoshotGeneration += 1;
        self.videoshotImages = @[];
        self.videoshotIndex = @[];
        self.lastPreviewFrameIndex = NSNotFound;
        self.seekFeedbackToken += 1;
        self.seekScrimView.hidden = YES;
        self.seekScrimView.alpha = 0;
        self.seekHUD.hidden = YES;
        self.seekHUD.alpha = 0;
        self.seekPreviewContainer.hidden = YES;
        self.seekPreviewImageView.image = nil;
        self.seekPreviewImageView.hidden = YES;
        self.seekTimeLabel.attributedText = nil;
        [self updateUtilityButtons];
    }
    self.firstFrameRendered = NO;
    self.layerReady = NO;
    [self cancelPendingBufferingStart];
    self.lastAdvancingMediaSeconds = -1.0;
    self.loadingView.hidden = NO;
    self.posterImageView.hidden = NO;
    [self.loadingSpinner startAnimating];
    [self observeItem:self.item];
    [self.player replaceCurrentItemWithPlayerItem:self.item];
    self.itemReady = (self.item.status == AVPlayerItemStatusReadyToPlay);
    if (self.itemReady) {
        [self configureAudioLoudnessForItem:self.item processor:self.audioProcessor];
        [self startSwitchedPlayback];
    }
    self.switchGeneration += 1;
    NSInteger generation = self.switchGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.switchGeneration || !self.switchApplying) return;
        [self switchDidFail:@"目标画质没有正常输出"];
    });
    BNTrace(@"player switch_apply target=%ld seek_ms=%.0f", (long)self.switchTargetQN, self.switchTime * 1000.0);
}

- (void)completeSwitch {
    if (!self.switchApplying || !self.playerHandle) return;
    int result = bili_player_apply_switch(self.playerHandle);
    if (result != 0) {
        [self switchDidFail:@"目标画质未能生效"];
        return;
    }
    NSDictionary *snapshot = [self playerSnapshot];
    NSDictionary *selection = [snapshot[@"selection"] isKindOfClass:NSDictionary.class] ? snapshot[@"selection"] : nil;
    BOOL partSwitch = self.switchPartMode;
    long long switchedCid = self.switchTargetCid;
    NSInteger requestedQN = self.switchTargetQN;
    if (selection) [self updateSelectionMetadata:selection];
    if (!partSwitch && requestedQN >= 120 && self.currentQuality < 120) {
        BNShowToast(@"该 4K 片源编码超出硬件解码范围，已回退到 1080P 档", YES);
    }
    if (!partSwitch && requestedQN >= 64 && self.currentQuality >= 64) {
        NSInteger persistQN = (requestedQN == 112 || requestedQN == 116) ? 116 : requestedQN;
        [[NSUserDefaults standardUserDefaults] setInteger:persistQN forKey:BNPreferredQualityKey];
    }
    if (partSwitch) {
        self.currentCid = switchedCid;
        self.currentPart = 0;
        for (NSInteger index = 0; index < (NSInteger)self.parts.count; index++) {
            if ([self.parts[index][@"cid"] longLongValue] == switchedCid) {
                self.currentPart = index;
                break;
            }
        }
        self.danmakuCid = 0;
        [self reloadDanmakuIfNeeded];
        [self reloadSubtitlesIfNeeded];
        [self reloadVideoshotIfNeeded];
        [self updateUtilityButtons];
        [self saveProgressNow];
        if (self.partChangeHandler) self.partChangeHandler(switchedCid, self.durationSeconds);
    }
    self.switchApplying = NO;
    self.switchInProgress = NO;
    self.switchPartMode = NO;
    self.switchTargetCid = 0;
    self.pendingSelection = nil;
    [self cancelLoadWatchdog];
    self.firstFrameRendered = YES;
    self.loadingView.hidden = YES;
    self.posterImageView.hidden = YES;
    [self.loadingSpinner stopAnimating];
    [self hideSwitchStatus];
    [self.oldServer stop];
    self.oldServer = nil;
    self.oldItem = nil;
    [self applyPhase];
    [self refreshMediaInfoContentIfVisible];
    BNTrace(@"player switch_done quality=%ld label=%@ current_ms=%.0f",
          (long)self.currentQuality, self.currentQualityLabel, CMTimeGetSeconds([self.player currentTime]) * 1000.0);
}

- (void)switchDidFail:(NSString *)reason {
    if (!self.switchInProgress && !self.switchApplying) return;
    self.switchGeneration += 1;
    [self removePendingObserver];
    [self.pendingServer stop];
    self.pendingServer = nil;
    self.pendingItem = nil;
    self.pendingSelection = nil;
    self.pendingLoudness = nil;
    self.pendingStreamStats = nil;
    self.pendingAudioProcessor = nil;
    BOOL rolledBackItem = NO;
    if (self.switchApplying && self.oldItem) {
        rolledBackItem = YES;
        BNHLSProxyServer *failedServer = self.hlsServer;
        [self removeItemObservers];
        if (self.item) self.item.audioMix = nil;
        self.item = self.oldItem;
        self.oldItem = nil;
        self.hlsServer = self.oldServer;
        self.oldServer = nil;
        [failedServer stop];
        self.loudnessAppliedOnItem = NO;
        self.audioTapSkipped = NO;
        self.audioProcessor = [[BNAudioLoudnessProcessor alloc] initWithLoudness:self.currentLoudness mode:self.volumeBalanceMode];
        [self configureAudioLoudnessForItem:self.item processor:self.audioProcessor];
        self.switchApplying = NO;
        self.firstFrameRendered = YES;
        self.loadingView.hidden = YES;
        self.posterImageView.hidden = YES;
        [self.loadingSpinner stopAnimating];
        [self observeItem:self.item];
        [self.player replaceCurrentItemWithPlayerItem:self.item];
        CMTime target = CMTimeMakeWithSeconds(self.switchTime, NSEC_PER_SEC);
        [self.player seekToTime:target toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) {}];
        if (self.switchWasPlaying) [self playAtDesiredRate];
    }
    BOOL wasPart = self.switchPartMode;
    self.switchInProgress = NO;
    self.switchApplying = NO;
    self.switchPartMode = NO;
    self.switchTargetCid = 0;
    if (self.playerHandle) bili_player_cancel_switch(self.playerHandle);
    if (wasPart && rolledBackItem) {
        [self reloadSubtitlesIfNeeded];
        [self reloadVideoshotIfNeeded];
    }
    [self hideSwitchStatus];
    BNTrace(@"player switch_failed part=%d reason=%@", wasPart, reason);
    BNShowToast(reason.length ? reason : @"画质切换失败，已保留原画质", YES);
}

- (void)cancelQualitySwitch {
    if (self.switchInProgress) [self switchDidFail:@"已取消画质切换"];
}

- (void)cancelPartSwitchWithMessage:(NSString *)message {
    if (self.switchInProgress) [self switchDidFail:message.length ? message : @"分P切换失败，已保留原分P"];
}

- (void)showSwitchStatus:(NSString *)text {
    self.switchStatusLabel.text = text;
    self.switchStatusView.hidden = NO;
    [self.switchSpinner startAnimating];
    [self bringSubviewToFront:self.switchStatusView];
}

- (void)hideSwitchStatus {
    self.switchStatusView.hidden = YES;
    [self.switchSpinner stopAnimating];
}

- (void)stopAllServers {
    [self.oldServer stop];
    self.oldServer = nil;
    [self.pendingServer stop];
    self.pendingServer = nil;
    [self.hlsServer stop];
    self.hlsServer = nil;
}

#pragma mark - Playback

- (void)togglePlayback {
    if (!self.playerHandle || !self.firstFrameRendered) return;
    NSInteger phase = bili_player_phase(self.playerHandle);
    if (phase == BiliPlayerPhaseFailed) {
        [self retryTapped];
        return;
    }
    if (phase == BiliPlayerPhasePlaying || phase == BiliPlayerPhaseBuffering) {
        self.playRequested = NO;
        [self cancelPendingBufferingStart];
        bili_player_event(self.playerHandle, BiliPlayerEventPause, 0);
        [self.player pause];
        [self saveProgressNow];
        [self reportHeartbeatWithCompleted:NO];
        [self showControls:YES animated:YES];
        [self cancelAutoHide];
    } else if (phase == BiliPlayerPhaseEnded) {
        NSTimeInterval current = CMTimeGetSeconds([self.player currentTime]);
        [self hideResumeHint];
        [self cancelPendingBufferingStart];
        self.playRequested = YES;
        bili_player_event(self.playerHandle, BiliPlayerEventPlay, 0);
        if (!isfinite(current) || current >= self.durationSeconds - 0.5) {
            [self seekToSeconds:0 resume:YES];
        } else {
            [self playAtDesiredRate];
        }
        [self showControls:YES animated:YES];
    } else if (phase == BiliPlayerPhasePaused || phase == BiliPlayerPhaseReady) {
        self.playRequested = YES;
        [self hideResumeHint];
        [self cancelPendingBufferingStart];
        bili_player_event(self.playerHandle, BiliPlayerEventPlay, 0);
        [self playAtDesiredRate];
        [self showControls:YES animated:YES];
    }
    [self updatePlayPauseImage];
    [self applyPhase];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (self.tearingDown) return;
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        });
        return;
    }
    if (context == BNPlayerPendingItemStatusContext) {
        AVPlayerItem *item = object;
        if (item != self.pendingItem) return;
        if (item.status == AVPlayerItemStatusReadyToPlay) {
            self.pendingItemReady = YES;
            [self logTrackSummaryForItem:item];
            [self applyPreparedSwitch];
        } else if (item.status == AVPlayerItemStatusFailed) {
            [self switchDidFail:@"目标画质无法播放"];
        }
        return;
    }
    if (context == BNPlayerItemStatusContext) {
        AVPlayerItem *item = object;
        if (item.status == AVPlayerItemStatusReadyToPlay) {
            self.itemReady = YES;
            [self logTrackSummaryForItem:item];
            [self configureAudioLoudnessForItem:item processor:self.audioProcessor];
            if (self.durationSeconds <= 0) {
                NSTimeInterval duration = CMTimeGetSeconds(item.duration);
                if (isfinite(duration) && duration > 0) {
                    self.durationSeconds = duration;
                    self.durationLabel.text = BNFormatDuration((long long)duration);
                }
            }
            if (!self.switchApplying) BNStartupMark(@"asset_ready");
            if (self.switchApplying) {
                [self startSwitchedPlayback];
            } else {
                [self attemptStartPlayback];
            }
        } else if (item.status == AVPlayerItemStatusFailed) {
            NSError *itemError = item.error;
            BNTrace(@"player item_failed domain=%@ code=%ld message=%@",
                    itemError.domain ?: @"", (long)itemError.code, itemError.localizedDescription ?: @"");
            AVPlayerItemErrorLog *log = item.errorLog;
            for (AVPlayerItemErrorLogEvent *event in log.events) {
                BNTrace(@"player item_error_log status=%ld domain=%@ comment=%@",
                        (long)event.errorStatusCode, event.errorDomain ?: @"", event.errorComment ?: @"");
            }
            NSInteger code = itemError.code == NSURLErrorTimedOut ? BiliPlayerErrorTimeout : BiliPlayerErrorMedia;
            [self failWithMessage:[self messageForError:code] errorCode:code];
        }
    } else if (context == BNPlayerLayerReadyContext) {
        BOOL ready = [change[NSKeyValueChangeNewKey] boolValue];
        self.layerReady = ready;
        if (ready) {
            BNStartupMark(@"layer_ready");
            [self attemptStartPlayback];
        }
    } else if (context == BNPlayerTimeControlContext) {
        AVPlayerTimeControlStatus status = [change[NSKeyValueChangeNewKey] integerValue];
        NSInteger phase = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
        if (!self.item || !self.errorPanel.hidden || phase == BiliPlayerPhaseFailed) return;
        if (self.tempRateWindowKind == 1) {
            self.tempRatePressStatusChanges += 1;
        } else if (self.tempRateWindowKind == 2) {
            self.tempRateReleaseStatusChanges += 1;
        }
        if (self.applyingTemporaryRate) return;
        BOOL withinRateGrace = (CACurrentMediaTime() < self.tempRateGraceUntil);
        if (withinRateGrace) {
            if (status == AVPlayerTimeControlStatusPlaying) [self markPlayingFromSystem];
            return;
        }
        if (self.longPressActive) {
            if (!self.longPressOpenedMediaInfo && self.longPressWasPlaying && status == AVPlayerTimeControlStatusPlaying) {
                float targetRate = (self.longPressTargetRate > 0.1f) ? self.longPressTargetRate : 2.0f;
                if (fabsf(self.player.rate - targetRate) > 0.01f) {
                    [self applyLivePlaybackRate:targetRate];
                }
            }
            return;
        }
        if (status == AVPlayerTimeControlStatusPlaying) {
            [self cancelPendingBufferingStart];
            double normalSpeed = (self.desiredSpeed > 0 ? self.desiredSpeed : 1.0);
            if (fabs(self.player.rate - normalSpeed) > 0.005) {
                [self applyLivePlaybackRate:(float)normalSpeed];
            }
            [self markPlayingFromSystem];
        } else if (status == AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate
                   && phase == BiliPlayerPhasePlaying
                   && self.playRequested
                   && self.firstFrameRendered
                   && !self.scrubbing
                   && !self.panSeeking
                   && !self.switchApplying) {
            [self scheduleBufferingStartWithDelay:0.18];
        } else if (status == AVPlayerTimeControlStatusPaused) {
            [self cancelPendingBufferingStart];
        }
    } else if (context == BNPlayerBufferEmptyContext || context == BNPlayerKeepUpContext) {
        if (!self.firstFrameRendered || !self.playerHandle || self.longPressActive || self.switchApplying || CACurrentMediaTime() < self.tempRateGraceUntil) return;
        NSInteger phase = bili_player_phase(self.playerHandle);
        BOOL empty = self.item.playbackBufferEmpty;
        BOOL keepUp = self.item.playbackLikelyToKeepUp;
        if (self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
            [self cancelPendingBufferingStart];
            if (phase == BiliPlayerPhaseBuffering && keepUp && !empty) {
                bili_player_event(self.playerHandle, BiliPlayerEventBufferEnd, 0);
                [self applyPhase];
            }
        } else if (empty && phase == BiliPlayerPhasePlaying && self.playRequested && !self.scrubbing && !self.panSeeking) {
            [self scheduleBufferingStartWithDelay:0.18];
        } else if (keepUp && !empty && phase == BiliPlayerPhaseBuffering) {
            [self cancelPendingBufferingStart];
            bili_player_event(self.playerHandle, BiliPlayerEventBufferEnd, 0);
            [self applyPhase];
        }
    } else if (context == BNPlayerLoadedRangesContext) {
        [self updateBufferedProgress];
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}

- (void)logTrackSummaryForItem:(AVPlayerItem *)item {
    NSUInteger videoCount = 0;
    NSUInteger audioCount = 0;
    CGSize size = CGSizeZero;
    float frameRate = 0.0f;
    if ([item.asset statusOfValueForKey:@"tracks" error:nil] == AVKeyValueStatusLoaded) {
        NSArray<AVAssetTrack *> *videoTracks = [item.asset tracksWithMediaType:AVMediaTypeVideo];
        NSArray<AVAssetTrack *> *audioTracks = [item.asset tracksWithMediaType:AVMediaTypeAudio];
        videoCount = videoTracks.count;
        audioCount = audioTracks.count;
        AVAssetTrack *videoTrack = videoTracks.firstObject;
        size = videoTrack.naturalSize;
        frameRate = videoTrack.nominalFrameRate;
    } else {
        for (AVPlayerItemTrack *itemTrack in item.tracks) {
            AVAssetTrack *track = itemTrack.assetTrack;
            if ([track.mediaType isEqualToString:AVMediaTypeVideo]) {
                if (videoCount == 0) {
                    size = track.naturalSize;
                    frameRate = track.nominalFrameRate;
                }
                videoCount += 1;
            } else if ([track.mediaType isEqualToString:AVMediaTypeAudio]) {
                audioCount += 1;
            }
        }
    }
    BNTrace(@"player tracks video=%lu audio=%lu size=%.0fx%.0f nominal_fps=%.2f",
            (unsigned long)videoCount, (unsigned long)audioCount, size.width, size.height, frameRate);
}

- (void)seekToSeconds:(NSTimeInterval)seconds resume:(BOOL)resume {
    if (self.durationSeconds <= 0) return;
    NSTimeInterval clamped = MAX(0, MIN(seconds, self.durationSeconds - 0.05));
    CMTime target = CMTimeMakeWithSeconds(clamped, NSEC_PER_SEC);
    CMTime tolerance = CMTimeMakeWithSeconds(0.45, NSEC_PER_SEC);
    [self cancelPendingBufferingStart];
    self.lastAdvancingMediaSeconds = -1.0;
    self.seekInProgress = YES;
    self.seekGeneration += 1;
    NSInteger generation = self.seekGeneration;
    self.playRequested = resume;
    if (!resume && self.playerHandle) {
        NSInteger phase = bili_player_phase(self.playerHandle);
        if (phase == BiliPlayerPhaseBuffering || phase == BiliPlayerPhasePlaying) {
            [self.player pause];
            bili_player_event(self.playerHandle, BiliPlayerEventPause, 0);
            [self applyPhase];
        }
    }
    BNTrace(@"player seek_begin target_ms=%.0f", clamped * 1000.0);
    [self hideResumeHint];
    if (self.danmakuCid > 0) [self.danmakuView seekToTime:clamped];
    [self.subtitleView updateTimeSeconds:clamped];
    [self updateTimeLabelsWithSeconds:clamped];
    BNTrace(@"player seek_label label=%@", self.currentTimeLabel.text);
    __weak typeof(self) weakSelf = self;
    [self.player seekToTime:target toleranceBefore:tolerance toleranceAfter:tolerance completionHandler:^(BOOL finished) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown || generation != self.seekGeneration) return;
        self.seekInProgress = NO;
        [self cancelPendingBufferingStart];
        if (!finished) {
            BNTrace(@"player seek cancelled");
            if (!resume && self.playerHandle && bili_player_phase(self.playerHandle) == BiliPlayerPhaseBuffering) {
                bili_player_event(self.playerHandle, BiliPlayerEventPause, 0);
                [self applyPhase];
            }
            return;
        }
        [self updateTimeLabelsWithSeconds:clamped];
        [self updateBufferedProgress];
        [self.subtitleView updateTimeSeconds:clamped];
        if (resume) {
            [self playAtDesiredRate];
            NSInteger phase = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
            if (self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying
                || (self.player.rate > 0.01f && self.player.timeControlStatus != AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate)) {
                if (phase == BiliPlayerPhaseBuffering || phase == BiliPlayerPhasePaused || phase == BiliPlayerPhaseReady || phase == BiliPlayerPhaseEnded) {
                    [self markPlayingFromSystem];
                }
            } else if (self.player.timeControlStatus == AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate
                       && phase == BiliPlayerPhasePlaying) {
                [self scheduleBufferingStartWithDelay:0.18];
            }
        } else if (self.playerHandle) {
            NSInteger phase = bili_player_phase(self.playerHandle);
            if (phase == BiliPlayerPhaseBuffering || phase == BiliPlayerPhasePlaying) {
                [self.player pause];
                bili_player_event(self.playerHandle, BiliPlayerEventPause, 0);
            }
            [self applyPhase];
        }
        NSTimeInterval actual = CMTimeGetSeconds([self.player currentTime]);
        self.lastAdvancingMediaSeconds = (isfinite(actual) && actual >= 0.0) ? actual : -1.0;
        [self updateNowPlayingInfo];
        BNTrace(@"player seek_done target_ms=%.0f resume=%d", clamped * 1000.0, resume);
    }];
    BNTrace(@"player seek_call_returned");
    if (resume) [self playAtDesiredRate];
    BNTrace(@"player seek_play_returned");
    if ([BNAutomationValue(@"BN_PLAYER_DIAG") length]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            AVPlayerItemErrorLog *errorLog = self.item.errorLog;
            NSString *errorSummary = @"none";
            if (errorLog.events.count) {
                AVPlayerItemErrorLogEvent *event = errorLog.events.lastObject;
                errorSummary = [NSString stringWithFormat:@"status=%ld domain=%@ comment=%@",
                                (long)event.errorStatusCode, event.errorDomain, event.errorComment];
            }
            BNTrace(@"seek diag current=%.2f seekInProgress=%d loaded=%@ error=%@",
                  CMTimeGetSeconds([self.player currentTime]), self.seekInProgress,
                  self.item.loadedTimeRanges, errorSummary);
        });
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.seekGeneration || !self.seekInProgress) return;
        self.seekInProgress = NO;
        self.seekGeneration += 1;
        if (!resume && self.playerHandle && bili_player_phase(self.playerHandle) == BiliPlayerPhaseBuffering) {
            bili_player_event(self.playerHandle, BiliPlayerEventPause, 0);
            [self applyPhase];
        }
        NSTimeInterval actual = CMTimeGetSeconds([self.player currentTime]);
        if (isfinite(actual) && actual >= 0) [self updateTimeLabelsWithSeconds:actual];
        BNTrace(@"player seek timeout current_ms=%.0f", actual * 1000.0);
    });
    BNTrace(@"player seek target_ms=%.0f", clamped * 1000.0);
}

- (void)timeDidAdvance:(CMTime)time {
    if (self.tearingDown) return;
    NSTimeInterval seconds = CMTimeGetSeconds(time);
    if (!isfinite(seconds) || seconds < 0) return;
    if (self.switchApplying) {
        if (seconds >= self.switchTime + 0.15) [self completeSwitch];
        return;
    }
    if (self.scrubbing || self.panSeeking || !self.firstFrameRendered) return;
    if (self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
        if (self.lastAdvancingMediaSeconds >= 0.0) {
            NSTimeInterval delta = fabs(seconds - self.lastAdvancingMediaSeconds);
            if (delta >= 0.015 && (!self.seekInProgress || delta <= 1.5)) {
                [self cancelPendingBufferingStart];
                if (self.playerHandle && bili_player_phase(self.playerHandle) == BiliPlayerPhaseBuffering) {
                    [self markPlayingFromSystem];
                }
            }
        }
    }
    self.lastAdvancingMediaSeconds = seconds;
    if (self.seekInProgress) return;
    self.stallLastMediaSeconds = seconds;
    self.stallFreezeStartWall = 0.0;
    self.stallRecoveryAttempts = 0;
    [self.subtitleView updateTimeSeconds:seconds];
    if (self.longPressActive) {
        if (self.controlsVisible) {
            [self updateTimeLabelsWithSeconds:seconds];
            [self updateBufferedProgress];
        }
        return;
    }
    if (self.controlsVisible) {
        [self updateTimeLabelsWithSeconds:seconds];
        [self updateBufferedProgress];
    } else if (!self.fullscreen) {
        [self updateMiniProgressFractionWithSeconds:seconds];
    }
    [self maybeSaveProgressAtTime:seconds];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - self.lastHeartbeat >= 15.0
        && self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
        [self reportHeartbeatWithCompleted:NO];
    }
}

- (void)updateMiniProgressFractionWithSeconds:(NSTimeInterval)seconds {
    double frac = (self.durationSeconds > 0.0) ? MAX(0.0, MIN(1.0, seconds / self.durationSeconds)) : 0.0;
    if (fabs(self.miniProgressFraction - frac) < 0.0005 && _miniProgressFill) return;
    self.miniProgressFraction = frac;
    CGFloat w = CGRectGetWidth(_miniProgressTrack.bounds);
    CGFloat h = CGRectGetHeight(_miniProgressTrack.bounds);
    if (w > 0.0) {
        _miniProgressFill.frame = CGRectMake(0.0, 0.0, w * frac, h);
    }
}

- (void)updateMiniProgressVisibilityAnimated:(BOOL)animated {
    if (!_miniProgressTrack) return;
    BOOL shouldShow = !self.fullscreen && !self.controlsVisible && !self.panSeekBarOnlyActive && self.errorPanel.hidden;
    CGFloat targetAlpha = shouldShow ? 1.0 : 0.0;
    if (fabs(_miniProgressTrack.alpha - targetAlpha) < 0.01) return;
    if (!animated || [BNTheme sharedTheme].reduceMotion) {
        _miniProgressTrack.alpha = targetAlpha;
    } else {
        [UIView animateWithDuration:BNMotionFade
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            self.miniProgressTrack.alpha = targetAlpha;
        } completion:nil];
    }
}

- (void)updateTimeLabelsWithSeconds:(NSTimeInterval)seconds {
    long long rounded = (long long)MAX(0, seconds);
    if (rounded != self.lastDisplayedSecond) {
        self.lastDisplayedSecond = rounded;
        self.currentTimeLabel.text = rounded > 0 ? BNFormatDuration(rounded) : @"00:00";
    }
    if (self.durationSeconds > 0) {
        self.scrubber.value = MAX(0, MIN(1, seconds / self.durationSeconds));
    }
    [self updateMiniProgressFractionWithSeconds:seconds];
}

#pragma mark - Scrubbing

- (void)scrubBegan {
    if (!self.firstFrameRendered) return;
    self.scrubbing = YES;
    [self cancelPendingBufferingStart];
    if (!self.bufferView.hidden) [self applyPhase];
    self.wasPlayingBeforeScrub = self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying;
    NSTimeInterval cur = CMTimeGetSeconds([self.player currentTime]);
    self.scrubStartSeconds = (isfinite(cur) && cur >= 0) ? cur : (self.scrubber.value * self.durationSeconds);
    self.seekFromScrubber = YES;
    [self cancelAutoHide];
    [self showControls:YES animated:NO];
    if (self.durationSeconds > 0) {
        NSTimeInterval target = self.scrubber.value * self.durationSeconds;
        [self showSeekFeedbackTo:target from:self.scrubStartSeconds];
    }
}

- (void)scrubChanged {
    if (!self.scrubbing || self.durationSeconds <= 0) return;
    NSTimeInterval seconds = self.scrubber.value * self.durationSeconds;
    long long rounded = (long long)MAX(0, seconds);
    self.lastDisplayedSecond = rounded;
    self.currentTimeLabel.text = BNFormatDuration(rounded);
    [self updateMiniProgressFractionWithSeconds:seconds];
    [self showSeekFeedbackTo:seconds from:self.scrubStartSeconds];
}

- (void)scrubEnded {
    if (!self.scrubbing) return;
    self.scrubbing = NO;
    NSTimeInterval seconds = self.scrubber.value * self.durationSeconds;
    [self seekToSeconds:seconds resume:self.wasPlayingBeforeScrub];
    [self hideSeekFeedbackAfterDelay];
    if (self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) [self scheduleAutoHide];
    else [self showControls:YES animated:YES];
}

- (NSString *)progressKeyForCid:(long long)cid {
    if (!self.currentBvid.length || cid <= 0) return @"";
    return [NSString stringWithFormat:@"%@|%lld", self.currentBvid, cid];
}

- (NSTimeInterval)localProgressForCid:(long long)cid {
    NSString *key = [self progressKeyForCid:cid];
    if (!key.length) return 0;
    NSDictionary *store = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"BNCidProgress"];
    NSDictionary *entry = [store[key] isKindOfClass:NSDictionary.class] ? store[key] : nil;
    if (!entry) return 0;
    double position = [entry[@"p"] doubleValue];
    double duration = [entry[@"d"] doubleValue];
    if (position < 5 || duration <= 0 || position >= duration - 8) return 0;
    return position;
}

- (void)saveProgressNow {
    if (!self.currentBvid.length || self.currentCid <= 0 || self.durationSeconds <= 0) return;
    double position = self.ended ? self.durationSeconds : CMTimeGetSeconds([self.player currentTime]);
    if (!isfinite(position) || position < 0) return;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *store = [[defaults dictionaryForKey:@"BNCidProgress"] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *key = [self progressKeyForCid:self.currentCid];
    if (!key.length) return;
    store[key] = @{@"p": @(position), @"d": @(self.durationSeconds), @"t": @([[NSDate date] timeIntervalSince1970])};
    if (store.count > 80) {
        NSArray *keys = [store keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"t"] compare:b[@"t"]];
        }];
        for (NSUInteger index = 0; index < keys.count - 80; index++) {
            [store removeObjectForKey:keys[index]];
        }
    }
    [defaults setObject:store.copy forKey:@"BNCidProgress"];
    self.lastProgressWrite = [[NSDate date] timeIntervalSince1970];
}

- (void)maybeSaveProgressAtTime:(NSTimeInterval)seconds {
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - self.lastProgressWrite < 5.0) return;
    [self saveProgressNow];
}

- (void)showResumeHintIfNeeded {
    if (!self.resumeButton || self.startPositionSeconds > 1.0) return;
    NSTimeInterval position = [self localProgressForCid:self.currentCid];
    if (position < 20.0 || self.durationSeconds <= 0) return;
    [self.resumeButton setTitle:[NSString stringWithFormat:@"继续 %@", BNFormatDuration((long long)position)]
                       forState:UIControlStateNormal];
    self.resumeButton.hidden = NO;
    self.resumeButton.alpha = 0;
    if ([BNTheme sharedTheme].reduceMotion) {
        self.resumeButton.alpha = 1;
    } else {
        [UIView animateWithDuration:BNMotionFade delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            self.resumeButton.alpha = 1;
        } completion:nil];
    }
    NSInteger generation = ++self.resumeHintGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.resumeHintGeneration) return;
        [self hideResumeHint];
    });
    BNTrace(@"player resume_hint position_ms=%.0f cid=%lld", position * 1000.0, self.currentCid);
    if (BNAutomationFlag(@"BN_RESUME_HINT_TAP")) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self) [self resumeHintTapped];
        });
    }
}

- (void)hideResumeHint {
    self.resumeHintGeneration += 1;
    if (!self.resumeButton || self.resumeButton.hidden) return;
    if ([BNTheme sharedTheme].reduceMotion) {
        self.resumeButton.hidden = YES;
    } else {
        [UIView animateWithDuration:BNMotionFade animations:^{
            self.resumeButton.alpha = 0;
        } completion:^(BOOL finished) {
            self.resumeButton.hidden = YES;
        }];
    }
}

- (void)resumeHintTapped {
    NSTimeInterval position = [self localProgressForCid:self.currentCid];
    [self hideResumeHint];
    if (position > 0) {
        [self seekToSeconds:position resume:YES];
        BNTrace(@"player resume_hint_tap position_ms=%.0f", position * 1000.0);
    }
}

- (void)reportHeartbeatWithCompleted:(BOOL)completed {
    if (!self.loggedIn || !self.currentBvid.length || self.currentCid <= 0 || self.durationSeconds <= 0) return;
    if (self.heartbeatInFlight) return;
    self.heartbeatInFlight = YES;
    double position = completed ? self.durationSeconds : CMTimeGetSeconds([self.player currentTime]);
    if (!isfinite(position) || position < 0) position = 0;
    NSInteger played = (NSInteger)position;
    NSInteger duration = (NSInteger)self.durationSeconds;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] reportPlaybackForBvid:self.currentBvid
                                                   aid:self.currentAid
                                                   cid:self.currentCid
                                            playedTime:played
                                              duration:duration
                                             completed:completed
                                            completion:^(BOOL success, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.heartbeatInFlight = NO;
        self.lastHeartbeat = [[NSDate date] timeIntervalSince1970];
        BNTrace(@"heartbeat completed=%d played=%ld duration=%ld success=%d error=%@",
                completed, (long)played, (long)duration, success, error.localizedDescription ?: @"");
    }];
}

#pragma mark - Item notifications

- (void)itemDidPlayToEnd:(NSNotification *)note {
    if (note.object != self.item) return;
    if (!self.playerHandle) return;
    [self cancelPendingBufferingStart];
    self.playRequested = NO;
    if (bili_player_phase(self.playerHandle) == BiliPlayerPhaseBuffering) {
        bili_player_event(self.playerHandle, BiliPlayerEventBufferEnd, 0);
    }
    bili_player_event(self.playerHandle, BiliPlayerEventEnded, 0);
    self.ended = YES;
    self.scrubber.value = 1;
    self.currentTimeLabel.text = BNFormatDuration((long long)self.durationSeconds);
    [self showControls:YES animated:YES];
    [self cancelAutoHide];
    [self saveProgressNow];
    [self reportHeartbeatWithCompleted:YES];
    [self.danmakuView pause];
    [self updatePlayPauseImage];
    [self applyPhase];
    [self updateNowPlayingInfo];
    BNTrace(@"player state=ended");
}

- (void)itemFailedToEnd:(NSNotification *)note {
    if (note.object != self.item) return;
    NSError *error = note.userInfo[AVPlayerItemFailedToPlayToEndTimeErrorKey];
    BNTrace(@"player item_failed_to_end domain=%@ code=%ld message=%@",
            error.domain ?: @"", (long)error.code, error.localizedDescription ?: @"");
    NSInteger code = error.code == NSURLErrorTimedOut ? BiliPlayerErrorTimeout : BiliPlayerErrorMedia;
    [self failWithMessage:[self messageForError:code] errorCode:code];
}

- (void)itemStalled:(NSNotification *)note {
    if (note.object != self.item || !self.playerHandle) return;
    if (bili_player_phase(self.playerHandle) == BiliPlayerPhasePlaying
        && self.playRequested
        && self.firstFrameRendered
        && !self.scrubbing
        && !self.panSeeking
        && !self.longPressActive
        && !self.switchApplying
        && self.player.timeControlStatus != AVPlayerTimeControlStatusPlaying) {
        [self scheduleBufferingStartWithDelay:0.18];
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown || !self.playRequested || self.scrubbing || self.ended || [self isInTempRateWindow]) return;
        if ([self currentForwardBufferSeconds] >= 1.0 && self.player.rate < 0.1f) {
            BNTrace(@"player stalled_auto_resume buf=%.2f", [self currentForwardBufferSeconds]);
            [self playAtDesiredRate];
        }
    });
}

- (BOOL)isPlaying {
    if (self.tearingDown) return NO;
    if (self.playerHandle && bili_player_phase(self.playerHandle) == BiliPlayerPhasePlaying) {
        return YES;
    }
    return self.player.rate > 0.01f;
}

- (BOOL)isActivelyPlaying {
    if (self.tearingDown || !self.playRequested) return NO;
    NSInteger phase = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
    return self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying
        || phase == BiliPlayerPhasePlaying
        || phase == BiliPlayerPhaseBuffering
        || self.player.rate > 0.01f;
}

- (BOOL)hasPlaybackError {
    return self.errorPanel != nil && !self.errorPanel.hidden;
}

- (void)setMediaTitle:(NSString *)title artist:(nullable NSString *)artist {
    self.mediaTitle = title ?: @"";
    self.mediaArtist = artist;
    self.topTitleLabel.text = self.mediaTitle;
    [self updateNowPlayingInfo];
}

- (void)togglePlayPauseFromKeyboard {
    [self togglePlayback];
}

- (void)seekByDeltaSeconds:(NSTimeInterval)delta {
    if (!self.firstFrameRendered || self.tearingDown || self.durationSeconds <= 0) return;
    NSTimeInterval current = CMTimeGetSeconds([self.player currentTime]);
    if (!isfinite(current) || current < 0) current = 0;
    NSTimeInterval target = MAX(0, MIN(self.durationSeconds - 0.15, current + delta));
    BOOL wasPlaying = [self isPlaying];
    self.seekFromScrubber = NO;
    self.panTargetSeconds = target;
    self.controlsWereVisibleBeforePanSeek = self.controlsVisible;
    if (!self.controlsVisible) {
        [self setPanSeekBarOnlyVisible:YES animated:YES];
    }
    [self showSeekFeedbackTo:target from:current];
    [self seekToSeconds:target resume:wasPlaying];
    [self hideSeekFeedbackAfterDelay];
}

- (void)pausePlayback {
    if (self.tearingDown) return;
    [self endLongPressRestoringPlayback:NO reason:@"pause_playback"];
    [self cancelPendingBufferingStart];
    self.playRequested = NO;
    [self.player pause];
    [self.danmakuView pause];
    if (!self.playerHandle) return;
    NSInteger phase = bili_player_phase(self.playerHandle);
    if (phase == BiliPlayerPhasePlaying || phase == BiliPlayerPhaseBuffering) {
        bili_player_event(self.playerHandle, BiliPlayerEventPause, 0);
        [self saveProgressNow];
        [self reportHeartbeatWithCompleted:NO];
        [self showControls:YES animated:NO];
        [self cancelAutoHide];
        [self updatePlayPauseImage];
        [self applyPhase];
    }
    [self updateNowPlayingInfo];
    BNTrace(@"player pause_playback phase=%d rate=%.2f play_req=%d",
            bili_player_phase(self.playerHandle), self.player.rate, self.playRequested ? 1 : 0);
}

- (void)resumePlayback {
    if (self.tearingDown || !self.player || !self.item || !self.errorPanel.hidden) return;
    if (self.playerHandle) {
        NSInteger phase = bili_player_phase(self.playerHandle);
        if (phase == BiliPlayerPhaseFailed || phase == BiliPlayerPhaseEnded) {
            return;
        }
    }
    [self hideResumeHint];
    [self cancelPendingBufferingStart];
    [self setPlayRequested:YES];
    if (self.playerHandle) {
        NSInteger phase = bili_player_phase(self.playerHandle);
        if (phase == BiliPlayerPhasePaused || phase == BiliPlayerPhaseReady) {
            bili_player_event(self.playerHandle, BiliPlayerEventPlay, 0);
        }
    }
    if (self.firstFrameRendered) {
        [self playAtDesiredRate];
        [self updatePlayPauseImage];
        [self applyPhase];
        [self updateNowPlayingInfo];
    } else {
        [self attemptStartPlayback];
    }
    BNTrace(@"player resume_playback phase=%d rate=%.2f play_req=%d",
            self.playerHandle ? bili_player_phase(self.playerHandle) : -1,
            self.player.rate,
            self.playRequested ? 1 : 0);
}

- (BOOL)effectiveBackgroundPlaybackEnabled {
    if (self.backgroundPlaybackOverride > 0) return YES;
    if (self.backgroundPlaybackOverride < 0) return NO;
    return [[NSUserDefaults standardUserDefaults] boolForKey:BNBackgroundPlaybackEnabledKey];
}

- (void)backgroundPlaybackDidChangeNotification:(NSNotification *)note {
    (void)note;
    if (self.tearingDown) return;
    [self refreshMorePanel];
}

- (void)appDidEnterBackground:(NSNotification *)note {
    (void)note;
    if (self.tearingDown) return;
    [self.statusMinuteTimer invalidate];
    self.statusMinuteTimer = nil;
    if (self.longPressActive) {
        [self endLongPressRestoringPlayback:YES reason:@"background"];
    }
    [self saveProgressNow];
    [self reportHeartbeatWithCompleted:NO];
    [self.danmakuView pause];
    BOOL allowBackground = [self effectiveBackgroundPlaybackEnabled];
    if (allowBackground) {
        if (self.firstFrameRendered && self.player.rate > 0.05f) {
            [self playAtDesiredRate];
        }
        if (self.firstFrameRendered && self.playerLayer && self.playerLayer.player != nil) {
            // Detach layer in background so AVPlayer continues audio playback uninterrupted.
            self.playerLayer.player = nil;
            self.detachedForBackground = YES;
        }
        [self updateNowPlayingInfo];
    } else {
        self.detachedForBackground = NO;
        if ([self isPlaying] || self.playRequested) {
            [self pausePlayback];
        }
        [self updateNowPlayingInfo];
    }
    BNTrace(@"player background allow=%d global=%d override=%ld",
            allowBackground ? 1 : 0,
            [[NSUserDefaults standardUserDefaults] boolForKey:BNBackgroundPlaybackEnabledKey] ? 1 : 0,
            (long)self.backgroundPlaybackOverride);
}

- (void)restorePlayerLayerFromBackgroundIfNeeded {
    if (self.tearingDown || !self.detachedForBackground) return;
    self.detachedForBackground = NO;
    if (self.playerLayer && self.player) {
        self.playerLayer.player = self.player;
    }
    if (self.danmakuCid > 0 && self.firstFrameRendered) {
        NSTimeInterval current = CMTimeGetSeconds([self.player currentTime]);
        if (isfinite(current) && current >= 0) {
            [self.danmakuView seekToTime:current];
        }
    }
    [self applyPhase];
}

- (void)appWillEnterForeground:(NSNotification *)note {
    (void)note;
    if (self.tearingDown) return;
    [self updateStatusTimeAndBattery];
    [self scheduleStatusMinuteTimer];
    [self restorePlayerLayerFromBackgroundIfNeeded];
}

- (void)appDidBecomeActive:(NSNotification *)note {
    (void)note;
    [self restorePlayerLayerFromBackgroundIfNeeded];
}

- (void)audioSessionInterrupted:(NSNotification *)note {
    NSNumber *typeNum = note.userInfo[AVAudioSessionInterruptionTypeKey];
    if (!typeNum) return;
    AVAudioSessionInterruptionType type = (AVAudioSessionInterruptionType)typeNum.unsignedIntegerValue;
    NSNumber *optsNum = note.userInfo[AVAudioSessionInterruptionOptionKey];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.tearingDown || !self.player || !self.item) return;
        if (type == AVAudioSessionInterruptionTypeBegan) {
            BOOL wasPlaying = [self isPlaying];
            self.interruptedWhilePlaying = wasPlaying;
            if (wasPlaying) {
                [self pausePlayback];
            }
        } else if (type == AVAudioSessionInterruptionTypeEnded) {
            AVAudioSessionInterruptionOptions options = (AVAudioSessionInterruptionOptions)optsNum.unsignedIntegerValue;
            BOOL shouldResume = (options & AVAudioSessionInterruptionOptionShouldResume) != 0;
            BOOL wasPlaying = self.interruptedWhilePlaying;
            self.interruptedWhilePlaying = NO;
            if (shouldResume && wasPlaying && self.firstFrameRendered && self.errorPanel.hidden) {
                [[AVAudioSession sharedInstance] setActive:YES error:nil];
                self.playRequested = YES;
                [self playAtDesiredRate];
                [self markPlayingFromSystem];
            }
        }
    });
}

- (void)audioSessionRouteChanged:(NSNotification *)note {
    NSNumber *reasonNum = note.userInfo[AVAudioSessionRouteChangeReasonKey];
    if (!reasonNum) return;
    AVAudioSessionRouteChangeReason reason = (AVAudioSessionRouteChangeReason)reasonNum.unsignedIntegerValue;
    if (reason != AVAudioSessionRouteChangeReasonOldDeviceUnavailable) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.tearingDown || !self.player) return;
        self.interruptedWhilePlaying = NO;
        if ([self isPlaying]) {
            [self pausePlayback];
        }
    });
}

- (void)updateNowPlayingInfo {
    if (self.tearingDown || !self.remoteCommandsRegistered || !self.firstFrameRendered || !self.item) return;
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    if (self.mediaTitle.length) info[MPMediaItemPropertyTitle] = self.mediaTitle;
    if (self.mediaArtist.length) info[MPMediaItemPropertyArtist] = self.mediaArtist;
    if (self.durationSeconds > 0) info[MPMediaItemPropertyPlaybackDuration] = @(self.durationSeconds);
    double elapsed = self.player ? CMTimeGetSeconds([self.player currentTime]) : 0;
    if (!isfinite(elapsed) || elapsed < 0) elapsed = 0;
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(elapsed);
    info[MPNowPlayingInfoPropertyPlaybackRate] = @(self.player ? self.player.rate : 0.0f);
    info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = @(self.desiredSpeed > 0 ? self.desiredSpeed : 1.0);
    [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = info;
    self.nowPlayingOwned = YES;
}

- (void)activateRemoteControls {
    if (self.tearingDown) return;
    [self registerRemoteCommands];
    [self updateNowPlayingInfo];
}

- (void)deactivateRemoteControls {
    [self unregisterRemoteCommands];
}

- (void)registerRemoteCommands {
    if (self.remoteCommandsRegistered || self.tearingDown) return;
    self.remoteCommandsRegistered = YES;
    MPRemoteCommandCenter *center = [MPRemoteCommandCenter sharedCommandCenter];
    center.playCommand.enabled = YES;
    center.pauseCommand.enabled = YES;
    center.togglePlayPauseCommand.enabled = YES;
    center.changePlaybackPositionCommand.enabled = YES;
    [center.playCommand addTarget:self action:@selector(handleRemotePlayCommand:)];
    [center.pauseCommand addTarget:self action:@selector(handleRemotePauseCommand:)];
    [center.togglePlayPauseCommand addTarget:self action:@selector(handleRemoteTogglePlayPauseCommand:)];
    [center.changePlaybackPositionCommand addTarget:self action:@selector(handleRemoteChangePositionCommand:)];
}

- (void)unregisterRemoteCommands {
    if (!self.remoteCommandsRegistered) return;
    self.remoteCommandsRegistered = NO;
    MPRemoteCommandCenter *center = [MPRemoteCommandCenter sharedCommandCenter];
    [center.playCommand removeTarget:self];
    [center.pauseCommand removeTarget:self];
    [center.togglePlayPauseCommand removeTarget:self];
    [center.changePlaybackPositionCommand removeTarget:self];
    if (self.nowPlayingOwned) {
        self.nowPlayingOwned = NO;
        [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = nil;
    }
}

- (MPRemoteCommandHandlerStatus)handleRemotePlayCommand:(MPRemoteCommandEvent *)event {
    (void)event;
    if (self.tearingDown || !self.firstFrameRendered || !self.item) {
        return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem;
    }
    if (![self isPlaying]) {
        [[AVAudioSession sharedInstance] setActive:YES error:nil];
        self.playRequested = YES;
        [self playAtDesiredRate];
        [self markPlayingFromSystem];
    }
    return MPRemoteCommandHandlerStatusSuccess;
}

- (MPRemoteCommandHandlerStatus)handleRemotePauseCommand:(MPRemoteCommandEvent *)event {
    (void)event;
    if (self.tearingDown || !self.item) {
        return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem;
    }
    [self pausePlayback];
    return MPRemoteCommandHandlerStatusSuccess;
}

- (MPRemoteCommandHandlerStatus)handleRemoteTogglePlayPauseCommand:(MPRemoteCommandEvent *)event {
    (void)event;
    if (self.tearingDown || !self.firstFrameRendered || !self.item) {
        return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem;
    }
    [self togglePlayback];
    return MPRemoteCommandHandlerStatusSuccess;
}

- (MPRemoteCommandHandlerStatus)handleRemoteChangePositionCommand:(MPChangePlaybackPositionCommandEvent *)event {
    if (self.tearingDown || !self.firstFrameRendered || !self.item || self.durationSeconds <= 0) {
        return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem;
    }
    double target = event.positionTime;
    if (!isfinite(target) || target < 0) target = 0;
    BOOL wasPlaying = [self isPlaying];
    [self seekToSeconds:target resume:wasPlaying];
    return MPRemoteCommandHandlerStatusSuccess;
}
#pragma mark - Controls

- (void)playerTapped:(UIGestureRecognizer *)gesture {
    if (self.visiblePanel != 0) {
        [self hideAllPanels];
        return;
    }
    if (self.errorPanel.hidden == NO || self.tearingDown || self.longPressActive || self.gestureState != BNPlayerGestureStateIdle) return;
    // Visibility is a direct toggle in every playback state. Auto-hide is only
    // a fallback while playing; a paused player must still hide on tap.
    if (self.controlsVisible) {
        [self hideControlsAnimated:YES];
    } else {
        [self showControls:YES animated:YES];
    }
    BNTrace(@"gesture tap controls_visible=%d phase=%d", self.controlsVisible,
            self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle);
}

- (void)playerDoubleTapped:(UIGestureRecognizer *)gesture {
    if (self.visiblePanel != 0) {
        [self hideAllPanels];
        return;
    }
    if (self.errorPanel.hidden == NO || self.tearingDown || self.longPressActive) return;
    [self togglePlayback];
    BNTrace(@"gesture double_tap phase=%d", self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle);
}

- (void)playerTwoFingerDoubleTapped:(UIGestureRecognizer *)gesture {
    if (self.visiblePanel != 0) [self hideAllPanels];
    if (self.errorPanel.hidden == NO || self.tearingDown) return;
    BOOL enabled = !self.danmakuView.enabled;
    [self.danmakuView setDanmakuEnabled:enabled];
    [self refreshDanmakuPanel];
    [self updateUtilityButtons];
    BNTrace(@"gesture two_finger_double_tap danmaku=%d", enabled);
}

- (void)toggleDanmakuFromGesture {
    [self playerTwoFingerDoubleTapped:nil];
}

- (void)playerLongPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        [self beginTemporary2x];
    } else if (gesture.state == UIGestureRecognizerStateEnded
               || gesture.state == UIGestureRecognizerStateCancelled
               || gesture.state == UIGestureRecognizerStateFailed) {
        [self endLongPressRestoringPlayback:YES reason:@"gesture"];
    }
}

- (BOOL)canHandlePinchFullscreen {
    BOOL panActive = (self.gestureState == BNPlayerGestureStatePanning && self.panAxis != 0);
    return self.firstFrameRendered
        && self.errorPanel.hidden
        && !self.tearingDown
        && self.visiblePanel == 0
        && !self.longPressActive
        && !panActive
        && !self.switchInProgress;
}

- (void)prepareForPinchFullscreenTransition {
    if (self.longPressActive) [self endLongPressRestoringPlayback:YES reason:@"pinch"];
    if (self.gestureState == BNPlayerGestureStatePanning && self.panAxis == 0) {
        self.panGesture.enabled = NO;
        self.panGesture.enabled = YES;
        self.gestureState = BNPlayerGestureStateIdle;
    }
    [self hideAllPanels];
    [self hideGestureFeedback];
    [self cancelAutoHide];
}

- (void)stopTempRateSampler {
    if (self.tempRateDisplayLink) {
        [self.tempRateDisplayLink invalidate];
        self.tempRateDisplayLink = nil;
    }
}

- (void)resetTempRateMetricsForTargetRate:(double)targetRate {
    CFTimeInterval now = CACurrentMediaTime();
    self.tempRatePhaseStartedWall = now;
    self.tempRateMaxGapMs = 0;
    self.tempRateTbMaxGapMs = 0;
    self.tempRateStallWallMs = 0;
    self.tempRateFrameMaxMs = 0;
    self.tempRateTargetRate = targetRate;
    self.tempRateExpectedMinScale = targetRate * 0.40;
    self.tempRateReadyMs = -1.0;
    self.tempRateTbChanges = 0;
    self.tempRateFreezeStartWall = 0;
    self.tempRateTbFreezeStartWall = 0;
    self.tempRateSampleLastWall = now;
    double mediaSec = CMTimeGetSeconds([self.player currentTime]);
    self.tempRateSampleLastMediaMs = (isfinite(mediaSec) && mediaSec >= 0) ? mediaSec * 1000.0 : -1.0;
    CMTimebaseRef tb = self.item ? self.item.timebase : NULL;
    double tbSec = tb ? CMTimeGetSeconds(CMTimebaseGetTime(tb)) : -1.0;
    self.tempRateSampleLastTbMediaMs = (isfinite(tbSec) && tbSec >= 0) ? tbSec * 1000.0 : -1.0;
    self.tempRateLastObservedTbRate = tb ? (float)CMTimebaseGetRate(tb) : -1.0f;
    self.tempRateLastObservedTbEffRate = tb ? (float)CMTimebaseGetEffectiveRate(tb) : -1.0f;
    self.tempRateTickTrace = [NSMutableArray array];
}

- (void)startTempRateSamplerWithTargetRate:(double)targetRate {
    [self stopTempRateSampler];
    [self resetTempRateMetricsForTargetRate:targetRate];
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tempRateDisplayLinkTick:)];
    link.preferredFramesPerSecond = 60;
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.tempRateDisplayLink = link;
}

- (void)tempRateDisplayLinkTick:(CADisplayLink *)link {
    (void)link;
    if (self.tearingDown) {
        [self stopTempRateSampler];
        return;
    }
    CFTimeInterval nowWall = CACurrentMediaTime();
    double dWallMs = (nowWall - self.tempRateSampleLastWall) * 1000.0;
    if (dWallMs > self.tempRateFrameMaxMs) self.tempRateFrameMaxMs = dWallMs;

    double sec = CMTimeGetSeconds([self.player currentTime]);
    double curMediaMs = (isfinite(sec) && sec >= 0) ? sec * 1000.0 : -1.0;
    if (self.tempRateSampleLastMediaMs >= 0 && curMediaMs >= 0) {
        if (fabs(curMediaMs - self.tempRateSampleLastMediaMs) < 0.5) {
            if (self.tempRateFreezeStartWall <= 0) {
                self.tempRateFreezeStartWall = self.tempRateSampleLastWall;
            }
            double gapMs = (nowWall - self.tempRateFreezeStartWall) * 1000.0;
            if (gapMs > self.tempRateMaxGapMs) self.tempRateMaxGapMs = gapMs;
        } else {
            self.tempRateFreezeStartWall = 0;
        }
    }

    CMTimebaseRef tb = self.item ? self.item.timebase : NULL;
    double tbSec = tb ? CMTimeGetSeconds(CMTimebaseGetTime(tb)) : -1.0;
    double curTbMs = (isfinite(tbSec) && tbSec >= 0) ? tbSec * 1000.0 : -1.0;
    double dTbMs = 0.0;
    if (self.tempRateSampleLastTbMediaMs >= 0 && curTbMs >= 0) {
        dTbMs = curTbMs - self.tempRateSampleLastTbMediaMs;
        if (fabs(dTbMs) < 0.5) {
            if (self.tempRateTbFreezeStartWall <= 0) {
                self.tempRateTbFreezeStartWall = self.tempRateSampleLastWall;
            }
            double tbGapMs = (nowWall - self.tempRateTbFreezeStartWall) * 1000.0;
            if (tbGapMs > self.tempRateTbMaxGapMs) self.tempRateTbMaxGapMs = tbGapMs;
        } else {
            self.tempRateTbFreezeStartWall = 0;
        }
        if (dWallMs > 1.0 && (dTbMs / dWallMs) < self.tempRateExpectedMinScale) {
            self.tempRateStallWallMs += dWallMs;
        }
    }

    if (tb) {
        float tbRate = (float)CMTimebaseGetRate(tb);
        float tbEff = (float)CMTimebaseGetEffectiveRate(tb);
        if (self.tempRateTickTrace && self.tempRateTickTrace.count < 16) {
            double elapsedMs = (nowWall - self.tempRatePhaseStartedWall) * 1000.0;
            [self.tempRateTickTrace addObject:[NSString stringWithFormat:@"%.0f:%.1f/%.1f(r=%.2f,e=%.2f,s=%ld)",
                                               elapsedMs, dWallMs, dTbMs, tbRate, tbEff, (long)self.player.timeControlStatus]];
        }
        if (fabsf(tbRate - self.tempRateLastObservedTbRate) > 0.0005f
            || fabsf(tbEff - self.tempRateLastObservedTbEffRate) > 0.0005f) {
            self.tempRateTbChanges += 1;
            self.tempRateLastObservedTbRate = tbRate;
            self.tempRateLastObservedTbEffRate = tbEff;
        }
        if (self.tempRateReadyMs < 0.0) {
            BOOL ready = (self.tempRateTargetRate >= 1.1)
                ? (tbEff >= self.tempRateTargetRate - 0.1)
                : (tbEff > 0.5f && tbEff <= 1.05f);
            if (ready) {
                self.tempRateReadyMs = (nowWall - self.tempRatePhaseStartedWall) * 1000.0;
            }
        }
    }

    self.tempRateSampleLastWall = nowWall;
    self.tempRateSampleLastMediaMs = curMediaMs;
    self.tempRateSampleLastTbMediaMs = curTbMs;
}

- (void)scheduleTempRateDiagnosticWindow:(NSInteger)windowKind {
    if (!BNAutomationEnabled()) return;
    self.tempRateWindowKind = windowKind;
    NSInteger token = ++self.tempRateWindowToken;
    BOOL runLocalSampler = BNAutomationEnabled() && !self.bench2xRan;
    if (runLocalSampler) {
        double target = (windowKind == 1) ? 2.0 : (self.desiredSpeed > 0 ? self.desiredSpeed : 1.0);
        [self startTempRateSamplerWithTargetRate:target];
    }
    NSTimeInterval windowDelay = (windowKind == 1) ? 0.55 : 0.35;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(windowDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown || token != self.tempRateWindowToken) return;
        if (runLocalSampler) {
            [self stopTempRateSampler];
            NSUInteger reqsAfter = self.hlsServer ? self.hlsServer.requestCount : 0;
            NSUInteger reqsBefore = (windowKind == 1) ? self.tempRatePressHlsReqsBefore : self.tempRateReleaseHlsReqsBefore;
            NSUInteger hlsReqsDelta = reqsAfter >= reqsBefore ? (reqsAfter - reqsBefore) : 0;
            if (windowKind == 1) {
                BNTrace(@"player 2x_press press_call_ms=%.2f press_cmtime_gap_ms=%.1f press_tb_gap_ms=%.1f press_stall_ms=%.1f press_ready_ms=%.1f press_tb_changes=%ld press_dl_max_ms=%.1f press_status_changes=%ld hls_reqs=%lu mode_2x=lead_1step_envelope",
                        self.tempRateLastPressCallMs, self.tempRateMaxGapMs, self.tempRateTbMaxGapMs,
                        self.tempRateStallWallMs, self.tempRateReadyMs, (long)self.tempRateTbChanges,
                        self.tempRateFrameMaxMs, (long)self.tempRatePressStatusChanges,
                        (unsigned long)hlsReqsDelta);
            } else if (windowKind == 2) {
                BNTrace(@"player 2x_release release_call_ms=%.2f release_cmtime_gap_ms=%.1f release_tb_gap_ms=%.1f release_stall_ms=%.1f release_ready_ms=%.1f release_tb_changes=%ld release_dl_max_ms=%.1f release_status_changes=%ld hls_reqs=%lu",
                        self.tempRateLastReleaseCallMs, self.tempRateMaxGapMs, self.tempRateTbMaxGapMs,
                        self.tempRateStallWallMs, self.tempRateReadyMs, (long)self.tempRateTbChanges,
                        self.tempRateFrameMaxMs, (long)self.tempRateReleaseStatusChanges,
                        (unsigned long)hlsReqsDelta);
            }
        }
        if (!self.bench2xRan) self.tempRateWindowKind = 0;
    });
}

- (BOOL)beginTemporary2x {
    if (!self.firstFrameRendered || self.errorPanel.hidden == NO || self.tearingDown) return NO;
    if (self.visiblePanel != 0 || self.switchInProgress || self.longPressActive) return NO;
    self.longPressActive = YES;
    [self cancelPendingBufferingStart];
    if (!self.bufferView.hidden) [self applyPhase];
    self.gestureState = BNPlayerGestureStateHolding;
    NSInteger phase = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
    BOOL wasPlaying = (self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying)
        || (phase == BiliPlayerPhasePlaying || phase == BiliPlayerPhaseBuffering);
    self.longPressWasPlaying = wasPlaying;
    [self cancelAutoHide];

    if (!wasPlaying) {
        // Paused long-press opens a pinned draggable Media Info overlay without starting playback.
        self.longPressOpenedMediaInfo = YES;
        [self showMediaInfoOverlay];
        BNTrace(@"gesture long_press begin mode=media_info pinned=1 was_playing=0 rate=%.2f controls_visible=%d",
                self.player.rate, self.controlsVisible ? 1 : 0);
        return YES;
    }

    self.longPressOpenedMediaInfo = NO;
    self.longPressSavedSpeed = (self.desiredSpeed > 0 ? self.desiredSpeed : 1.0);
    float baseRate = (float)self.longPressSavedSpeed;
    float target2x = MAX(2.0f, baseRate);
    NSInteger transitionToken = ++self.longPressTransitionToken;
    self.longPressTargetRate = baseRate;
    self.tempRatePressStatusChanges = 0;
    self.tempRateWindowKind = 1;
    self.tempRatePressHlsReqsBefore = self.hlsServer ? self.hlsServer.requestCount : 0;
    self.tempRateLastPressCallMs = 0.0;

    if (phase != BiliPlayerPhasePlaying) {
        [self.danmakuView start];
    }
    if (self.controlsVisible) {
        [self showControls:NO animated:YES];
    }
    // Show HUD immediately at initial rate with soft volume envelope so 2x never hard-cuts.
    [self showLongPressHUD];
    [self scheduleTempRateDiagnosticWindow:1];

    if (baseRate >= 1.99f) {
        self.longPressTargetRate = target2x;
        CFTimeInterval t0 = CACurrentMediaTime();
        [self applyTemporaryPlaybackRate:target2x];
        self.tempRateLastPressCallMs = (CACurrentMediaTime() - t0) * 1000.0;
    } else {
        float baseVol = [self nominalPlayerVolume];
        [self startVolumeEnvelopeFrom:baseVol to:baseVol * 0.55f duration:0.10];
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.11 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.tearingDown || !self.longPressActive || self.longPressTransitionToken != transitionToken) return;
            self.longPressTargetRate = target2x;
            CFTimeInterval st0 = CACurrentMediaTime();
            [self applyTemporaryPlaybackRate:target2x];
            self.tempRateLastPressCallMs = (CACurrentMediaTime() - st0) * 1000.0;
            [self startVolumeEnvelopeFrom:baseVol * 0.55f to:baseVol duration:0.15];
        });
    }

    BNTrace(@"gesture long_press begin mode=2x_lead 2x_mode=lead_1step_envelope was_playing=1 saved_speed=%.2f rate=%.2f controls_visible=%d",
            self.longPressSavedSpeed, self.player.rate, self.controlsVisible ? 1 : 0);
    return YES;
}

- (void)endLongPressRestoringPlayback:(BOOL)restore reason:(NSString *)reason {
    if (!self.longPressActive) return;
    self.longPressTransitionToken += 1;
    [self stopVolumeEnvelope];
    BOOL openedMediaInfo = self.longPressOpenedMediaInfo;
    if (openedMediaInfo) {
        self.longPressActive = NO;
        self.longPressOpenedMediaInfo = NO;
        self.gestureState = BNPlayerGestureStateIdle;
        // Keep the pinned Media Info floating window visible until the user taps close.
        [self refreshMediaInfoContentIfVisible];
        BNTrace(@"gesture long_press end mode=media_info pinned=%d reason=%@ rate=%.2f controls_visible=%d",
                self.mediaInfoActive ? 1 : 0, reason ?: @"", self.player.rate, self.controlsVisible ? 1 : 0);
        return;
    }
    [self hideLongPressHUD];
    [self setEffectivePlayerVolume:[self nominalPlayerVolume]];
    double releaseCallMs = 0.0;
    if (restore) {
        if (self.longPressWasPlaying) {
            self.tempRateReleaseStatusChanges = 0;
            self.tempRateWindowKind = 2;
            self.tempRateReleaseHlsReqsBefore = self.hlsServer ? self.hlsServer.requestCount : 0;
            CFTimeInterval t0 = CACurrentMediaTime();
            self.ended = NO;
            float targetSpeed = (float)(self.desiredSpeed > 0 ? self.desiredSpeed : 1.0);
            self.longPressTargetRate = targetSpeed;
            [self applyTemporaryPlaybackRate:targetSpeed];
            releaseCallMs = (CACurrentMediaTime() - t0) * 1000.0;
            self.tempRateLastReleaseCallMs = releaseCallMs;
            self.longPressActive = NO;
            self.longPressOpenedMediaInfo = NO;
            self.gestureState = BNPlayerGestureStateIdle;
            if (self.controlsVisible) [self scheduleAutoHide];
            [self scheduleTempRateDiagnosticWindow:2];
            if (self.playerHandle && bili_player_phase(self.playerHandle) == BiliPlayerPhaseBuffering && self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
                [self markPlayingFromSystem];
            } else {
                [self applyPhase];
            }
        } else {
            self.longPressTargetRate = 0.0f;
            self.longPressActive = NO;
            self.longPressOpenedMediaInfo = NO;
            self.gestureState = BNPlayerGestureStateIdle;
            [self.player pause];
            [self.danmakuView pause];
            if (self.controlsVisible) [self updatePlayPauseImage];
            [self applyPhase];
        }
    } else {
        self.longPressTargetRate = 0.0f;
        self.longPressActive = NO;
        self.longPressOpenedMediaInfo = NO;
        self.gestureState = BNPlayerGestureStateIdle;
    }
    BNTrace(@"gesture long_press end mode=2x reason=%@ was_playing=%d restored_rate=%.2f state=%d controls_visible=%d release_call_ms=%.2f release_status_changes=%ld",
            reason ?: @"", self.longPressWasPlaying, self.player.rate,
            self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying ? 1 : 0,
            self.controlsVisible ? 1 : 0,
            releaseCallMs, (long)self.tempRateReleaseStatusChanges);
}

- (void)startLongPressChevronAnimations {
    BOOL reduceMotion = [BNTheme sharedTheme].reduceMotion;
    CFTimeInterval now = CACurrentMediaTime();
    static const float kStaticOpacities[3] = { 0.45f, 0.75f, 1.0f };
    [self.longPressChevronLayers enumerateObjectsUsingBlock:^(CAShapeLayer *layer, NSUInteger idx, BOOL *stop) {
        (void)stop;
        [layer removeAnimationForKey:@"bn_chevron_pulse"];
        if (reduceMotion) {
            layer.opacity = kStaticOpacities[idx < 3 ? idx : 2];
            return;
        }
        layer.opacity = 0.25f;
        CAKeyframeAnimation *anim = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        anim.values = @[ @0.25, @1.0, @0.25 ];
        anim.keyTimes = @[ @0.0, @0.45, @1.0 ];
        anim.duration = 0.72;
        anim.beginTime = now + (CFTimeInterval)idx * 0.16;
        anim.repeatCount = HUGE_VALF;
        anim.removedOnCompletion = NO;
        [layer addAnimation:anim forKey:@"bn_chevron_pulse"];
    }];
}

- (void)stopLongPressChevronAnimations {
    for (CAShapeLayer *layer in self.longPressChevronLayers) {
        [layer removeAnimationForKey:@"bn_chevron_pulse"];
        layer.opacity = 0.45f;
    }
}

- (void)showLongPressHUD {
    self.longPressHUD.hidden = NO;
    [self startLongPressChevronAnimations];
    if ([BNTheme sharedTheme].reduceMotion) {
        self.longPressHUD.transform = CGAffineTransformIdentity;
        self.longPressHUD.alpha = 1;
    } else {
        self.longPressHUD.alpha = 0.0;
        self.longPressHUD.transform = CGAffineTransformMakeScale(0.94, 0.94);
        [UIView animateWithDuration:0.14
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                         animations:^{
                             self.longPressHUD.alpha = 1;
                             self.longPressHUD.transform = CGAffineTransformIdentity;
                         }
                         completion:nil];
    }
}

- (void)hideLongPressHUD {
    if (self.longPressHUD.hidden) {
        [self stopLongPressChevronAnimations];
        self.longPressHUD.transform = CGAffineTransformIdentity;
        return;
    }
    if ([BNTheme sharedTheme].reduceMotion) {
        [self stopLongPressChevronAnimations];
        self.longPressHUD.hidden = YES;
        self.longPressHUD.alpha = 0;
        self.longPressHUD.transform = CGAffineTransformIdentity;
        return;
    }
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:BNMotionFade
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                     animations:^{
                         self.longPressHUD.alpha = 0;
                     }
                     completion:^(BOOL finished) {
                         (void)finished;
                         __strong typeof(weakSelf) self = weakSelf;
                         if (self && !self.longPressActive) {
                             [self stopLongPressChevronAnimations];
                             self.longPressHUD.transform = CGAffineTransformIdentity;
                             self.longPressHUD.hidden = YES;
                         }
                     }];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *view = touch.view;
    if (!view) return NO;
    if (self.tearingDown) return NO;
    if (gestureRecognizer == self.mediaInfoPanGesture) {
        return self.mediaInfoActive && !self.mediaInfoView.hidden
            && ![view isDescendantOfView:self.mediaInfoCloseButton];
    }
    if (self.visiblePanel != 0) return NO;
    if (self.errorPanel.hidden == NO) return NO;
    // The transparent controls container covers the whole video. Only actual
    // controls must block the player tap; otherwise a visible bar would make
    // it impossible to tap the video again and hide it.
    if ([view isDescendantOfView:self.bottomBar]) return NO;
    if ([view isDescendantOfView:self.topBackButton]) return NO;
    if ([view isDescendantOfView:self.fullscreenButton]) return NO;
    if ([view isDescendantOfView:self.fullscreenRightButton]) return NO;
    if ([view isDescendantOfView:self.commentButton]) return NO;
    if ([view isDescendantOfView:self.moreButton]) return NO;
    if ([view isDescendantOfView:self.errorPanel]) return NO;
    if ([view isDescendantOfView:self.resumeButton]) return NO;
    if ([view isDescendantOfView:self.qualityScrim]) return NO;
    if ([view isDescendantOfView:self.qualityPanel] || [view isDescendantOfView:self.speedPanel]
        || [view isDescendantOfView:self.partsPanel] || [view isDescendantOfView:self.subtitlePanel]
        || (self.morePanel && [view isDescendantOfView:self.morePanel])) return NO;
    if ([view isDescendantOfView:self.volumeView]) return NO;
    if ([view isDescendantOfView:self.longPressHUD]) return NO;
    if ([view isDescendantOfView:self.mediaInfoView] || [view isDescendantOfView:self.mediaInfoCloseButton]) return NO;
    return YES;
}

- (CGFloat)fullscreenRightNoRewindMinX {
    CGFloat width = CGRectGetWidth(self.bounds);
    if (width <= 1.0) return CGFLOAT_MAX;
    CGFloat fallbackMinX = width - 180.0;
    if (self.statusPillView && CGRectGetWidth(self.statusPillView.bounds) > 1.0) {
        CGRect pillRect = [self convertRect:self.statusPillView.bounds fromView:self.statusPillView];
        if (CGRectGetMinX(pillRect) > width * 0.5 && CGRectGetMinX(pillRect) < width) {
            CGFloat pillAligned = CGRectGetMinX(pillRect) - 8.0;
            return MAX(width * 0.68, MIN(pillAligned, width - 140.0));
        }
    }
    return MAX(width * 0.68, fallbackMinX);
}

- (BOOL)shouldBlockFullscreenRightLeftwardSeekAtStartX:(CGFloat)startX dx:(CGFloat)dx dy:(CGFloat)dy {
    if (!self.fullscreen) return NO;
    CGFloat guardMinX = [self fullscreenRightNoRewindMinX];
    if (startX < guardMinX) return NO;
    return (dx < 0.0 && fabs(dx) > fabs(dy) * 0.85);
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (self.errorPanel.hidden == NO || self.tearingDown) return NO;
    if (gestureRecognizer == self.mediaInfoPanGesture) {
        return self.mediaInfoActive && !self.mediaInfoView.hidden;
    }
    if (self.visiblePanel != 0 || self.longPressActive) return NO;
    if (gestureRecognizer == self.panGesture) {
        if (!(self.gestureState == BNPlayerGestureStateIdle && self.firstFrameRendered)) return NO;
        if (self.fullscreen) {
            CGPoint loc = [self.panGesture locationInView:self];
            CGPoint trans = [self.panGesture translationInView:self];
            CGPoint vel = [self.panGesture velocityInView:self];
            CGFloat startX = loc.x - trans.x;
            if (([self shouldBlockFullscreenRightLeftwardSeekAtStartX:startX dx:trans.x dy:trans.y] && fabs(trans.x) > 1.0) ||
                ([self shouldBlockFullscreenRightLeftwardSeekAtStartX:startX dx:vel.x dy:vel.y] && fabs(vel.x) > 20.0)) {
                return NO;
            }
        }
        return YES;
    }
    if (gestureRecognizer == self.longPressGesture) {
        return self.gestureState == BNPlayerGestureStateIdle
            && self.firstFrameRendered && !self.switchInProgress;
    }
    if (gestureRecognizer == self.twoFingerDoubleTapGesture) {
        return self.gestureState == BNPlayerGestureStateIdle && self.firstFrameRendered;
    }
    if (gestureRecognizer == self.singleTapGesture || gestureRecognizer == self.doubleTapGesture) {
        return self.gestureState == BNPlayerGestureStateIdle;
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

- (void)playerPanned:(UIPanGestureRecognizer *)gesture {
    if (!self.firstFrameRendered || self.durationSeconds <= 0 || self.longPressActive) return;
    if (gesture.numberOfTouches > 1 && self.panAxis == 0 && self.gestureState == BNPlayerGestureStatePanning) {
        self.panSeeking = NO;
        self.gestureState = BNPlayerGestureStateIdle;
        [self hideGestureFeedback];
        gesture.enabled = NO;
        gesture.enabled = YES;
        return;
    }
    CGPoint location = [gesture locationInView:self];
    CGPoint translation = [gesture translationInView:self];
    if (gesture.state == UIGestureRecognizerStateBegan) {
        if (self.gestureState != BNPlayerGestureStateIdle) return;
        self.gestureState = BNPlayerGestureStatePanning;
        self.panAxis = 0;
        CGRect videoRect = self.playerLayer.videoRect;
        CGFloat midpoint = CGRectGetWidth(videoRect) > 1 ? CGRectGetMidX(videoRect) : CGRectGetMidX(self.bounds);
        self.panLeft = location.x < midpoint;
        self.panStartX = location.x;
        self.panStartY = location.y;
        self.panSeekOriginX = 0;
        self.panSeeking = NO;
        self.panWasPlaying = self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying;
        self.panStartSeconds = CMTimeGetSeconds([self.player currentTime]);
        if (!isfinite(self.panStartSeconds) || self.panStartSeconds < 0) self.panStartSeconds = 0;
        if (!self.panLeft) [self ensureSystemVolumeReady];
        self.panStartValue = self.panLeft ? [UIScreen mainScreen].brightness
                                          : (self.volumeSlider ? self.volumeSlider.value : self.systemVolume);
        [self cancelAutoHide];
        return;
    }
    if (gesture.state == UIGestureRecognizerStateChanged) {
        if (self.gestureState != BNPlayerGestureStatePanning) return;
        if (self.panAxis == 0) {
            if (fabs(translation.x) < 12 && fabs(translation.y) < 12) return;
            self.panAxis = fabs(translation.x) > fabs(translation.y) * 1.15 ? 1 : 2;
            if (self.panAxis == 1) {
                if ([self shouldBlockFullscreenRightLeftwardSeekAtStartX:self.panStartX dx:translation.x dy:translation.y]) {
                    self.panSeeking = NO;
                    self.panAxis = 0;
                    self.gestureState = BNPlayerGestureStateIdle;
                    [self hideGestureFeedback];
                    gesture.enabled = NO;
                    gesture.enabled = YES;
                    return;
                }
                self.panSeekOriginX = translation.x;
                [self cancelPendingBufferingStart];
                if (!self.bufferView.hidden) {
                    self.bufferView.hidden = YES;
                    [self.bufferSpinner stopAnimating];
                }
                self.controlsWereVisibleBeforePanSeek = self.controlsVisible;
                if (!self.controlsVisible) {
                    [self setPanSeekBarOnlyVisible:YES animated:YES];
                }
            }
            [self hideResumeHint];
        }
        if (self.panAxis == 1) {
            CGFloat dx = translation.x - self.panSeekOriginX;
            CGFloat absDx = fabs(dx);
            CGFloat sign = dx >= 0 ? 1.0 : -1.0;
            CGFloat durScale = 1.0;
            if (self.durationSeconds < 120.0) {
                durScale = MAX(0.35, self.durationSeconds / 120.0);
            } else if (self.durationSeconds > 1800.0) {
                durScale = MIN(1.35, 1.0 + (self.durationSeconds - 1800.0) / 7200.0);
            }
            CGFloat deltaSec = sign * (0.045 * absDx + 0.00018 * absDx * absDx) * durScale;
            CGFloat target = MAX(0, MIN(self.durationSeconds - 0.15, self.panStartSeconds + deltaSec));
            self.panTargetSeconds = target;
            self.panSeeking = YES;
            self.seekFromScrubber = NO;
            [self showSeekFeedbackTo:target from:self.panStartSeconds];
        } else {
            CGFloat delta = -translation.y / MAX(1.0, CGRectGetHeight(self.bounds) * 0.68);
            CGFloat value = MAX(0, MIN(1, self.panStartValue + delta));
            if (self.panLeft) {
                [UIScreen mainScreen].brightness = value;
            } else {
                [self setSystemVolume:value];
            }
            [self showSideFeedbackLeft:self.panLeft value:value];
        }
        return;
    }
    if (gesture.state == UIGestureRecognizerStateEnded) {
        if (self.panAxis == 1 && self.panSeeking) {
            NSTimeInterval target = self.panTargetSeconds;
            [self seekToSeconds:target resume:self.panWasPlaying];
            BNTrace(@"gesture seek target_ms=%.0f resume=%d", target * 1000.0, self.panWasPlaying);
            [self hideSeekFeedbackAfterDelay];
            if (self.controlsWereVisibleBeforePanSeek && self.panWasPlaying) {
                [self scheduleAutoHide];
            }
        } else if (self.panAxis == 2) {
            BNTrace(@"gesture %@ value=%.2f", self.panLeft ? @"brightness" : @"volume",
                    self.panLeft ? [UIScreen mainScreen].brightness : self.systemVolume);
            [self hideSideFeedbackAfterDelay];
        } else {
            [self hideGestureFeedback];
        }
        self.panAxis = 0;
        self.panSeeking = NO;
        self.gestureState = BNPlayerGestureStateIdle;
        [self applyPhase];
    } else if (gesture.state == UIGestureRecognizerStateCancelled
               || gesture.state == UIGestureRecognizerStateFailed) {
        if (self.panAxis == 1 && self.panSeeking) {
            NSTimeInterval cur = CMTimeGetSeconds([self.player currentTime]);
            if (isfinite(cur) && cur >= 0) [self updateTimeLabelsWithSeconds:cur];
        }
        [self hideGestureFeedback];
        self.panAxis = 0;
        self.panSeeking = NO;
        self.gestureState = BNPlayerGestureStateIdle;
        [self applyPhase];
    }
}

- (void)setSystemVolume:(CGFloat)value {
    [self ensureSystemVolumeReady];
    CGFloat clamped = MAX(0, MIN(1, value));
    _systemVolume = clamped;
    if (self.volumeSlider) {
        self.volumeSlider.value = clamped;
        [self.volumeSlider sendActionsForControlEvents:UIControlEventValueChanged];
    }
    BNTrace(@"player volume_set requested=%.2f slider=%d", clamped, self.volumeSlider != nil);
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        BNTrace(@"player volume_after requested=%.2f slider=%.2f output=%.2f", clamped,
                self.volumeSlider ? self.volumeSlider.value : -1.0,
                [AVAudioSession sharedInstance].outputVolume);
    });
}

- (void)showSideFeedbackLeft:(BOOL)left value:(CGFloat)value {
    self.panLeft = left;
    self.gestureSideProgress = MAX(0.0, MIN(1.0, value));
    self.gestureSideView.hidden = NO;
    self.gestureSideView.alpha = 1.0;
    [self layoutGestureFeedback];
    [self bringSubviewToFront:self.gestureSideView];
}

- (void)updateSeekTimeLabelForTarget:(CGFloat)target {
    BNTheme *theme = [BNTheme sharedTheme];
    UIFont *font = self.fullscreen
        ? [theme monospacedFont:BNTextRoleStatistic]
        : [theme monospacedFont:BNTextRoleSectionTitle];
    NSString *curStr = BNFormatDuration((long long)MAX(0, target));
    NSString *durStr = BNFormatDuration((long long)MAX(0, self.durationSeconds));
    NSString *fullStr = [NSString stringWithFormat:@"%@ / %@", curStr, durStr];
    UIColor *bright = [theme color:BNColorRoleOnMedia];
    UIColor *muted = [bright colorWithAlphaComponent:0.68];
    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:fullStr attributes:@{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: muted,
    }];
    [attr addAttribute:NSForegroundColorAttributeName value:bright range:NSMakeRange(0, curStr.length)];
    self.seekTimeLabel.attributedText = attr;
}

- (void)showSeekFeedbackTo:(CGFloat)target from:(CGFloat)start {
    (void)start;
    self.seekFeedbackToken += 1;
    if (self.durationSeconds > 0) {
        self.scrubber.value = MAX(0.0, MIN(1.0, target / self.durationSeconds));
        long long rounded = (long long)MAX(0, target);
        self.lastDisplayedSecond = rounded;
        self.currentTimeLabel.text = BNFormatDuration(rounded);
    }
    [self updateSeekTimeLabelForTarget:target];
    BOOL hasMeta = NO;
    UIImage *thumb = [self previewImageForTimeSeconds:target hasMetadata:&hasMeta];
    self.seekPreviewActive = (hasMeta && thumb != nil);
    self.seekPreviewImageView.image = self.seekPreviewActive ? thumb : nil;
    self.seekPreviewImageView.hidden = !self.seekPreviewActive;
    self.seekPreviewContainer.hidden = !self.seekPreviewActive;
    [self.seekScrimView.layer removeAllAnimations];
    [self.seekHUD.layer removeAllAnimations];
    self.seekScrimView.hidden = NO;
    self.seekScrimView.alpha = 1.0;
    self.seekHUD.hidden = NO;
    self.seekHUD.alpha = 1.0;
    if (self.controlsView && self.seekScrimView.superview == self) {
        [self insertSubview:self.seekScrimView belowSubview:self.controlsView];
    }
    [self layoutGestureFeedback];
    [self bringSubviewToFront:self.seekHUD];
}

- (void)hideSeekFeedbackAfterDelay {
    if (self.gestureFeedbackHold) return;
    NSInteger generation = ++self.resumeHintGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.resumeHintGeneration) return;
        if (!self.seekHUD.hidden) {
            [self fadeOutFeedback:self.seekHUD];
        } else {
            self.seekScrimView.hidden = YES;
            self.seekScrimView.alpha = 0;
            self.seekFromScrubber = NO;
            self.seekPreviewActive = NO;
        }
        if (self.panSeekBarOnlyActive && !self.controlsVisible) {
            [self setPanSeekBarOnlyVisible:NO animated:YES];
        }
    });
}

- (void)hideSideFeedbackAfterDelay {
    if (self.gestureFeedbackHold) return;
    NSInteger generation = ++self.resumeHintGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.resumeHintGeneration) return;
        [self fadeOutFeedback:self.gestureSideView];
    });
}

- (void)fadeOutFeedback:(UIView *)view {
    if (view == self.seekHUD) {
        NSUInteger token = self.seekFeedbackToken;
        if ([BNTheme sharedTheme].reduceMotion) {
            view.hidden = YES;
            view.alpha = 0;
            self.seekScrimView.hidden = YES;
            self.seekScrimView.alpha = 0;
            self.seekFromScrubber = NO;
            self.seekPreviewActive = NO;
            return;
        }
        [UIView animateWithDuration:BNMotionFade animations:^{
            view.alpha = 0;
            self.seekScrimView.alpha = 0;
        } completion:^(BOOL finished) {
            (void)finished;
            if (token != self.seekFeedbackToken) return;
            view.hidden = YES;
            self.seekScrimView.hidden = YES;
            self.seekFromScrubber = NO;
            self.seekPreviewActive = NO;
        }];
        return;
    }
    if ([BNTheme sharedTheme].reduceMotion) {
        view.hidden = YES;
        view.alpha = 0;
        return;
    }
    [UIView animateWithDuration:BNMotionFade animations:^{
        view.alpha = 0;
    } completion:^(BOOL finished) {
        (void)finished;
        view.hidden = YES;
    }];
}

- (void)hideGestureFeedback {
    self.seekFeedbackToken += 1;
    self.seekScrimView.hidden = YES;
    self.seekScrimView.alpha = 0;
    self.seekHUD.hidden = YES;
    self.seekHUD.alpha = 0;
    self.seekPreviewContainer.hidden = YES;
    self.seekPreviewImageView.image = nil;
    self.seekPreviewImageView.hidden = YES;
    self.seekTimeLabel.attributedText = nil;
    self.seekFromScrubber = NO;
    self.seekPreviewActive = NO;
    self.gestureSideView.hidden = YES;
    self.gestureSideView.alpha = 0;
    [self setPanSeekBarOnlyVisible:NO animated:NO];
}

- (void)restoreNonBottomChromeAlphas {
    self.topBackButton.alpha = 1.0;
    self.topTitleLabel.alpha = 1.0;
    self.moreButton.alpha = 1.0;
    self.statusPillView.alpha = 1.0;
    self.fullscreenButton.alpha = 1.0;
    self.bottomActionRow.alpha = 1.0;
}

- (void)setPanSeekBarOnlyVisible:(BOOL)visible animated:(BOOL)animated {
    if (visible) {
        if (self.controlsVisible) return;
        self.panSeekBarOnlyActive = YES;
        self.controlsView.userInteractionEnabled = NO;
        self.topBackButton.alpha = 0.0;
        self.topTitleLabel.alpha = 0.0;
        self.moreButton.alpha = 0.0;
        self.statusPillView.alpha = 0.0;
        self.bottomActionRow.alpha = 0.0;
        self.fullscreenButton.alpha = 0.0;
        [self updateBufferedProgress];
        void (^showBar)(void) = ^{
            self.controlsView.alpha = 1.0;
            self.bottomGradientView.alpha = 1.0;
            self.topGradientView.alpha = 0.0;
            self.miniProgressTrack.alpha = 0.0;
        };
        if (animated && ![BNTheme sharedTheme].reduceMotion) {
            [UIView animateWithDuration:BNMotionFade
                                  delay:0
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                             animations:showBar
                             completion:nil];
        } else {
            showBar();
        }
        return;
    }
    if (!self.panSeekBarOnlyActive) return;
    self.panSeekBarOnlyActive = NO;
    if (self.controlsVisible) {
        [self restoreNonBottomChromeAlphas];
        return;
    }
    void (^hideBar)(void) = ^{
        self.controlsView.alpha = 0.0;
        self.bottomGradientView.alpha = 0.0;
        [self updateMiniProgressVisibilityAnimated:NO];
    };
    void (^finishHide)(BOOL) = ^(BOOL finished) {
        (void)finished;
        if (!self.controlsVisible && !self.panSeekBarOnlyActive) {
            [self restoreNonBottomChromeAlphas];
        }
    };
    if (animated && ![BNTheme sharedTheme].reduceMotion) {
        [UIView animateWithDuration:BNMotionRelease
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                         animations:hideBar
                         completion:finishHide];
    } else {
        hideBar();
        finishHide(YES);
    }
}

- (void)showControls:(BOOL)show animated:(BOOL)animated {
    if (!show) {
        [self hideControlsAnimated:animated];
        return;
    }
    if (self.errorPanel.hidden == NO) return;
    self.controlsVisible = YES;
    self.panSeekBarOnlyActive = NO;
    self.controlsView.userInteractionEnabled = YES;
    if (self.controlsVisibilityChangedHandler) self.controlsVisibilityChangedHandler(YES, animated);
    [self updateStatusTimeAndBattery];
    if (self.firstFrameRendered && !self.scrubbing && !self.panSeeking) {
        NSTimeInterval current = CMTimeGetSeconds([self.player currentTime]);
        if (isfinite(current) && current >= 0) [self updateTimeLabelsWithSeconds:current];
    }
    [self updatePlayPauseImage];
    [self updateFullscreenImage];
    [self.subtitleView setBottomInset:[self subtitleBottomInsetForControlsVisible:YES fullscreen:self.fullscreen] animated:animated];
    [self updateMiniProgressVisibilityAnimated:animated];
    if ([BNTheme sharedTheme].reduceMotion || !animated) {
        [self restoreNonBottomChromeAlphas];
        self.topGradientView.alpha = 1;
        self.bottomGradientView.alpha = 1;
        self.controlsView.alpha = 1;
    } else {
        [UIView animateWithDuration:BNMotionFade
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            [self restoreNonBottomChromeAlphas];
            self.topGradientView.alpha = 1;
            self.bottomGradientView.alpha = 1;
            self.controlsView.alpha = 1;
        } completion:nil];
    }
    NSInteger phase = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
    if (phase == BiliPlayerPhasePlaying || phase == BiliPlayerPhaseBuffering) [self scheduleAutoHide];
}

- (void)hideControlsAnimated:(BOOL)animated {
    self.controlsVisible = NO;
    self.panSeekBarOnlyActive = NO;
    self.controlsView.userInteractionEnabled = NO;
    if (self.controlsVisibilityChangedHandler) self.controlsVisibilityChangedHandler(NO, animated);
    [self cancelAutoHide];
    [self.subtitleView setBottomInset:[self subtitleBottomInsetForControlsVisible:NO fullscreen:self.fullscreen] animated:animated];
    [self updateMiniProgressVisibilityAnimated:animated];
    if ([BNTheme sharedTheme].reduceMotion || !animated) {
        self.topGradientView.alpha = 0;
        self.bottomGradientView.alpha = 0;
        self.controlsView.alpha = 0;
        [self restoreNonBottomChromeAlphas];
    } else {
        [UIView animateWithDuration:BNMotionRelease
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            self.topGradientView.alpha = 0;
            self.bottomGradientView.alpha = 0;
            self.controlsView.alpha = 0;
        } completion:^(BOOL finished) {
            (void)finished;
            if (!self.controlsVisible && !self.panSeekBarOnlyActive) {
                [self restoreNonBottomChromeAlphas];
            }
        }];
    }
}

- (void)runAutotestIfNeeded {
    if (self.autotestRan) return;
    NSString *mode = BNAutomationAction(@"BN_PLAYER_AUTOTEST");
    if (!mode.length) return;
    self.autotestRan = YES;
    __weak typeof(self) weakSelf = self;
    BOOL seekOnly = [mode isEqualToString:@"seek"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown) return;
        if (!seekOnly) {
            [self togglePlayback];
            BNTrace(@"autotest pause phase=%d current_ms=%.0f",
                  bili_player_phase(self.playerHandle), CMTimeGetSeconds([self.player currentTime]) * 1000.0);
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((seekOnly ? 0.0 : 1.0) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.tearingDown) return;
            self.scrubbing = YES;
            self.wasPlayingBeforeScrub = YES;
            self.scrubber.value = 0.5;
            [self scrubChanged];
            [self scrubEnded];
            BNTrace(@"autotest seek target_fraction=0.50 phase=%d rate=%.2f label=%@",
                  bili_player_phase(self.playerHandle), self.player.rate, self.currentTimeLabel.text);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || self.tearingDown) return;
                BNTrace(@"autotest after_seek phase=%d rate=%.2f current_ms=%.0f label=%@ done=%d",
                      bili_player_phase(self.playerHandle), self.player.rate,
                      CMTimeGetSeconds([self.player currentTime]) * 1000.0, self.currentTimeLabel.text, !self.seekInProgress);
            });
        });
    });
}

- (void)runStage7AutotestIfNeeded {
    if (self.stage7AutotestRan) return;
    NSString *panel = BNAutomationAction(@"BN_PLAYER_PANEL");
    NSString *speed = BNAutomationAction(@"BN_PLAYER_SPEED");
    NSString *part = BNAutomationAction(@"BN_PLAYER_PART");
    NSString *danmaku = BNAutomationAction(@"BN_PLAYER_DANMAKU");
    NSString *seek = BNAutomationAction(@"BN_PLAYER_SEEK");
    NSString *gesture = BNAutomationAction(@"BN_PLAYER_GESTURE");
    NSString *pause = BNAutomationAction(@"BN_PLAYER_PAUSE");
    if (!panel.length && !speed.length && !part.length && !danmaku.length
        && !seek.length && !gesture.length && !pause.length) return;
    self.stage7AutotestRan = YES;
    self.gestureFeedbackHold = BNAutomationFlag(@"BN_PLAYER_GESTURE_HOLD");
    __weak typeof(self) weakSelf = self;
    BOOL waitForFullscreen = BNAutomationFlag(@"BN_PLAYER_FULLSCREEN");
    NSTimeInterval delay = waitForFullscreen ? 3.0 : 1.2;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown) return;
        if (speed.length) [self setPlaybackSpeed:speed.doubleValue];
        if (danmaku.length) [self.danmakuView setDanmakuEnabled:![danmaku isEqualToString:@"off"]];
        if (seek.length) [self seekToSeconds:seek.doubleValue resume:YES];
        if (pause.length) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (self) [self togglePlayback];
            });
        }
        if (part.length) {
            NSInteger page = part.integerValue;
            for (NSDictionary *entry in self.parts) {
                if ([entry[@"page"] integerValue] == page) {
                    [self beginPartSwitchToCid:[entry[@"cid"] longLongValue]];
                    break;
                }
            }
        }
        if (panel.length) {
            if ([panel isEqualToString:@"quality"]) [self showQualityPanel];
            else if ([panel isEqualToString:@"speed"]) [self speedTapped];
            else if ([panel isEqualToString:@"parts"]) [self partsTapped];
            else if ([panel isEqualToString:@"more"]
                     || [panel isEqualToString:@"danmaku"]
                     || [panel isEqualToString:@"audio"]) {
                if (self.visiblePanel != 7) [self showMorePanel];
            }
        }
        if (gesture.length) {
            if ([gesture isEqualToString:@"seek"]) {
                NSTimeInterval current = CMTimeGetSeconds([self.player currentTime]);
                if (!isfinite(current) || current < 0) current = 0;
                NSTimeInterval target = self.durationSeconds > 0 ? MIN(self.durationSeconds - 0.15, current + 30.0) : (current + 30.0);
                self.panSeeking = YES;
                self.panTargetSeconds = target;
                self.seekFromScrubber = NO;
                self.controlsWereVisibleBeforePanSeek = self.controlsVisible;
                if (!self.controlsVisible) {
                    [self setPanSeekBarOnlyVisible:YES animated:NO];
                }
                [self showSeekFeedbackTo:target from:current];
                BNTrace(@"player seek_qa target=%.1f scrubber=%.3f label=%@ hud_hidden=%d hud_frame=%@ has_img=%d bar_only=%d scrim_hidden=%d time_text=%@ time_frame=%@ img_frame=%@",
                        target,
                        self.scrubber.value,
                        self.currentTimeLabel.text ?: @"",
                        self.seekHUD.hidden ? 1 : 0,
                        NSStringFromCGRect(self.seekHUD.frame),
                        self.seekPreviewImageView.image != nil ? 1 : 0,
                        self.panSeekBarOnlyActive ? 1 : 0,
                        self.seekScrimView.hidden ? 1 : 0,
                        self.seekTimeLabel.text ?: @"",
                        NSStringFromCGRect(self.seekTimeLabel.frame),
                        NSStringFromCGRect(self.seekPreviewContainer.frame));
                if (!self.gestureFeedbackHold) [self hideSeekFeedbackAfterDelay];
            } else if ([gesture isEqualToString:@"brightness"]) {
                [self showControls:YES animated:NO];
                CGFloat value = 0.68;
                [UIScreen mainScreen].brightness = value;
                self.panLeft = YES;
                [self showSideFeedbackLeft:YES value:value];
                BNTrace(@"player side_slider_qa left=1 bar=%@ exit=%@ overlap=%d",
                        NSStringFromCGRect(self.gestureSideView.frame),
                        NSStringFromCGRect(self.fullscreenButton.frame),
                        CGRectIntersectsRect(self.gestureSideView.frame, self.fullscreenButton.frame) ? 1 : 0);
                if (!self.gestureFeedbackHold) [self hideSideFeedbackAfterDelay];
            } else if ([gesture isEqualToString:@"volume"]) {
                [self showControls:YES animated:NO];
                NSString *level = BNAutomationValue(@"BN_PLAYER_VOLUME");
                CGFloat value = level.length ? MAX(0, MIN(1, level.doubleValue)) : 0.55;
                [self setSystemVolume:value];
                self.panLeft = NO;
                [self showSideFeedbackLeft:NO value:value];
                BNTrace(@"player side_slider_qa left=0 bar=%@ exit=%@ overlap=%d",
                        NSStringFromCGRect(self.gestureSideView.frame),
                        NSStringFromCGRect(self.fullscreenButton.frame),
                        CGRectIntersectsRect(self.gestureSideView.frame, self.fullscreenButton.frame) ? 1 : 0);
                if (!self.gestureFeedbackHold) [self hideSideFeedbackAfterDelay];
            }
        }
    });
}

- (void)runStage8AutotestIfNeeded {
    NSString *tap = BNAutomationAction(@"BN_PLAYER_TAP");
    NSString *twoFinger = BNAutomationAction(@"BN_PLAYER_TWO_FINGER_DANMAKU");
    NSString *hold = BNAutomationAction(@"BN_PLAYER_HOLD");
    NSString *pinch = BNAutomationAction(@"BN_PLAYER_PINCH");
    NSString *bench2x = BNAutomationAction(@"BN_AUTOTEST_2X_BENCH");
    if (!tap.length && !twoFinger.length && !hold.length && !pinch.length && !bench2x.length) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown) return;
        if ([tap isEqualToString:@"show"]) {
            [self showControls:YES animated:YES];
        } else if ([tap isEqualToString:@"hide"]) {
            [self hideControlsAnimated:YES];
        } else if ([tap isEqualToString:@"pause_hide"]) {
            [self togglePlayback];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (self) [self playerTapped:nil];
            });
        } else if (tap.length) {
            [self playerTapped:nil];
        }
        if (twoFinger.length) {
            [self playerTwoFingerDoubleTapped:nil];
        }
        if (hold.length) {
            if ([hold isEqualToString:@"paused"]) {
                [self togglePlayback];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self) return;
                    [self beginTemporary2x];
                    BNTrace(@"gesture hold_from_pause phase=%d rate=%.2f media_info=%d",
                            self.playerHandle ? bili_player_phase(self.playerHandle) : -1,
                            self.player.rate, self.mediaInfoActive ? 1 : 0);
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (self) [self endLongPressRestoringPlayback:YES reason:@"autotest"];
                    });
                });
            } else {
                [self beginTemporary2x];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (self) [self endLongPressRestoringPlayback:YES reason:@"autotest"];
                });
            }
        }
        if (pinch.length) {
            if (!self.interactiveFullscreenHandler) return;
            // Enter halfway, pause for a screenshot, then complete and exit.
            self.interactiveFullscreenHandler(BNFullscreenGesturePhaseBegan, YES, 0, NO);
            self.interactiveFullscreenHandler(BNFullscreenGesturePhaseChanged, YES, 0.55, NO);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                self.interactiveFullscreenHandler(BNFullscreenGesturePhaseEnded, YES, 0.85, YES);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self) return;
                    self.interactiveFullscreenHandler(BNFullscreenGesturePhaseBegan, NO, 0, NO);
                    self.interactiveFullscreenHandler(BNFullscreenGesturePhaseChanged, NO, 0.55, NO);
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (self) self.interactiveFullscreenHandler(BNFullscreenGesturePhaseEnded, NO, 0.85, YES);
                    });
                });
            });
        }
        if ([bench2x isEqualToString:@"1"] && !self.bench2xRan) {
            self.bench2xRan = YES;
            [self startTempRateSamplerWithTargetRate:2.0];
            uint64_t sosBefore = self.audioProcessor ? [self.audioProcessor startOfStreamCount] : 0;
            uint64_t bufBefore = self.audioProcessor ? [self.audioProcessor bufferCount] : 0;
            NSUInteger hlsBefore = self.hlsServer ? self.hlsServer.requestCount : 0;
            float warmStartRate = self.player.rate;
            CMTimebaseRef tbStart = self.item ? self.item.timebase : NULL;
            float warmEffRate = tbStart ? (float)CMTimebaseGetEffectiveRate(tbStart) : warmStartRate;
            NSString *mode2x = @"lead_1step_envelope";
            [self beginTemporary2x];
            __block double pressGap = 0, pressTbGap = 0, pressStall = 0, pressReady = -1, pressDlMax = 0;
            __block NSInteger pressTbChanges = 0;
            __block uint64_t pressSos = 0, pressBuf = 0;
            __block NSUInteger pressHlsDelta = 0;
            __block NSString *pressTrace = @"";
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || self.tearingDown) return;
                pressGap = self.tempRateMaxGapMs;
                pressTbGap = self.tempRateTbMaxGapMs;
                pressStall = self.tempRateStallWallMs;
                pressReady = self.tempRateReadyMs;
                pressTbChanges = self.tempRateTbChanges;
                pressDlMax = self.tempRateFrameMaxMs;
                pressTrace = [self.tempRateTickTrace componentsJoinedByString:@" "] ?: @"";
                uint64_t sosMid1 = self.audioProcessor ? [self.audioProcessor startOfStreamCount] : 0;
                uint64_t bufMid1 = self.audioProcessor ? [self.audioProcessor bufferCount] : 0;
                NSUInteger hlsMid1 = self.hlsServer ? self.hlsServer.requestCount : 0;
                pressSos = sosMid1 - sosBefore;
                pressBuf = bufMid1 - bufBefore;
                pressHlsDelta = hlsMid1 >= hlsBefore ? (hlsMid1 - hlsBefore) : 0;
                [self resetTempRateMetricsForTargetRate:2.0];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self || self.tearingDown) return;
                    double steadyGap = self.tempRateMaxGapMs;
                    double steadyTbGap = self.tempRateTbMaxGapMs;
                    double steadyStall = self.tempRateStallWallMs;
                    double steadyDlMax = self.tempRateFrameMaxMs;
                    NSInteger steadyTbChanges = self.tempRateTbChanges;
                    uint64_t sosMid2 = self.audioProcessor ? [self.audioProcessor startOfStreamCount] : 0;
                    uint64_t bufMid2 = self.audioProcessor ? [self.audioProcessor bufferCount] : 0;
                    NSUInteger hlsMid2 = self.hlsServer ? self.hlsServer.requestCount : 0;
                    [self resetTempRateMetricsForTargetRate:(self.desiredSpeed > 0 ? self.desiredSpeed : 1.0)];
                    [self endLongPressRestoringPlayback:YES reason:@"bench"];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (!self || self.tearingDown) return;
                        double releaseGap = self.tempRateMaxGapMs;
                        double releaseTbGap = self.tempRateTbMaxGapMs;
                        double releaseStall = self.tempRateStallWallMs;
                        double releaseReady = self.tempRateReadyMs;
                        double releaseDlMax = self.tempRateFrameMaxMs;
                        NSInteger releaseTbChanges = self.tempRateTbChanges;
                        NSString *releaseTrace = [self.tempRateTickTrace componentsJoinedByString:@" "] ?: @"";
                        [self stopTempRateSampler];
                        self.tempRateWindowKind = 0;
                        uint64_t sosAfter = self.audioProcessor ? [self.audioProcessor startOfStreamCount] : 0;
                        uint64_t bufAfter = self.audioProcessor ? [self.audioProcessor bufferCount] : 0;
                        NSUInteger hlsAfter = self.hlsServer ? self.hlsServer.requestCount : 0;
                        uint64_t relSos = sosAfter - sosMid2;
                        uint64_t relBuf = bufAfter - bufMid2;
                        NSUInteger relHlsDelta = hlsAfter >= hlsMid2 ? (hlsAfter - hlsMid2) : 0;
                        NSString *mediaKind = [self.currentStreamStats[@"media_type"] isKindOfClass:NSString.class] ? self.currentStreamStats[@"media_type"] : @"?";
                        NSString *summary = [NSString stringWithFormat:
                            @"media=%@ method=single_low_iobuf 2x_mode=%@ pitch=%@ io_buf=%.4f hls_reqs=%lu/%lu wait=%d warm=%.4f pre_eff=%.4f press_call_ms=%.2f press_cmtime_gap_ms=%.1f press_tb_gap_ms=%.1f press_stall_ms=%.1f press_ready_ms=%.1f press_tb_changes=%ld press_dl_max_ms=%.1f press_status_changes=%ld press_buf=%llu press_sos=%llu steady_gap_ms=%.1f steady_tb_gap_ms=%.1f steady_stall_ms=%.1f steady_tb_changes=%ld steady_dl_max_ms=%.1f release_call_ms=%.2f release_cmtime_gap_ms=%.1f release_tb_gap_ms=%.1f release_stall_ms=%.1f release_ready_ms=%.1f release_tb_changes=%ld release_dl_max_ms=%.1f release_status_changes=%ld release_buf=%llu release_sos=%llu audio_mix=%d tap_sos_delta=%llu mode=%@",
                            mediaKind, mode2x, AVAudioTimePitchAlgorithmLowQualityZeroLatency,
                            [AVAudioSession sharedInstance].IOBufferDuration,
                            (unsigned long)pressHlsDelta, (unsigned long)relHlsDelta,
                            self.player.automaticallyWaitsToMinimizeStalling ? 1 : 0,
                            warmStartRate, warmEffRate,
                            self.tempRateLastPressCallMs, pressGap, pressTbGap, pressStall, pressReady, (long)pressTbChanges, pressDlMax, (long)self.tempRatePressStatusChanges, (unsigned long long)pressBuf, (unsigned long long)pressSos,
                            steadyGap, steadyTbGap, steadyStall, (long)steadyTbChanges, steadyDlMax,
                            self.tempRateLastReleaseCallMs, releaseGap, releaseTbGap, releaseStall, releaseReady, (long)releaseTbChanges, releaseDlMax, (long)self.tempRateReleaseStatusChanges, (unsigned long long)relBuf, (unsigned long long)relSos,
                            self.item.audioMix != nil ? 1 : 0, (unsigned long long)(sosAfter - sosBefore),
                            BNVolumeBalanceModeKeyString(self.volumeBalanceMode)];
                        BNTrace(@"player 2x_bench %@", summary);
                        BNTrace(@"player 2x_trace press=[%@] release=[%@]", pressTrace, releaseTrace);
                        (void)pressTrace;
                        (void)releaseTrace;
                    });
                });
            });
        }
    });
}

#if BN_AUTOMATION
- (void)runSeekSpinnerQATestIfNeeded {
    if (self.seekSpinnerQARan) return;
    if (!BNAutomationFlag(@"BN_QA_SEEK_SPINNER_TEST")) return;
    self.seekSpinnerQARan = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown) return;
        [self waitForSeekQAReadyWithDeadline:(CACurrentMediaTime() + 3.0)];
    });
}

- (void)waitForSeekQAReadyWithDeadline:(CFTimeInterval)deadline {
    if (self.tearingDown) return;
    BOOL ready = self.firstFrameRendered
        && self.durationSeconds > 5.0
        && !self.seekInProgress
        && self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying;
    if (!ready && CACurrentMediaTime() < deadline) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self) [self waitForSeekQAReadyWithDeadline:deadline];
        });
        return;
    }
    [self executeSeekSpinnerQAStep1];
}

- (void)executeSeekSpinnerQAStep1 {
    if (self.tearingDown) return;
    if (self.durationSeconds <= 5.0 || !self.playerHandle) {
        BNTrace(@"seek_spinner_qa single_linger_ms=-1 rapid_residual=1 paused_residual=1 pass=0");
        return;
    }
    BOOL initialSpinnerHidden = self.bufferView.hidden;
    NSTimeInterval cur1 = CMTimeGetSeconds([self.player currentTime]);
    if (!isfinite(cur1) || cur1 < 0.0) cur1 = 0.0;
    NSTimeInterval forwardDelta = (self.durationSeconds > 40.0) ? 30.0 : MAX(5.0, self.durationSeconds * 0.25);
    NSTimeInterval target1 = MIN(self.durationSeconds - 2.0, cur1 + forwardDelta);
    if (target1 <= cur1 + 1.0) target1 = MAX(1.0, self.durationSeconds * 0.45);
    [self seekToSeconds:target1 resume:YES];

    CFTimeInterval seekStartWall = CACurrentMediaTime();
    __block CFTimeInterval resumeWall = 0.0;
    __block NSTimeInterval resumeMediaAnchor = -1.0;
    __block CFTimeInterval lastVisibleAfterResumeWall = 0.0;
    __block BOOL sawVisibleAfterResume = NO;
    __weak typeof(self) weakSelf = self;
    NSTimer *pollTimer = [NSTimer timerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *timer) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown) {
            [timer invalidate];
            return;
        }
        CFTimeInterval now = CACurrentMediaTime();
        NSTimeInterval curNow = CMTimeGetSeconds([self.player currentTime]);
        if (resumeWall <= 0.0) {
            if (!self.seekInProgress
                && self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying
                && isfinite(curNow) && curNow >= 0.0
                && (fabs(curNow - cur1) >= 0.5 || fabs(curNow - target1) <= 1.0)) {
                if (resumeMediaAnchor < 0.0) {
                    resumeMediaAnchor = curNow;
                } else if (fabs(curNow - resumeMediaAnchor) >= 0.02) {
                    resumeWall = now;
                    if (!self.bufferView.hidden) {
                        sawVisibleAfterResume = YES;
                        lastVisibleAfterResumeWall = now;
                    }
                }
            }
        } else {
            if (!self.bufferView.hidden) {
                sawVisibleAfterResume = YES;
                lastVisibleAfterResumeWall = now;
            }
        }
        BOOL doneWindow = (resumeWall > 0.0 && (now - resumeWall) >= 1.50);
        BOOL timedOut = ((now - seekStartWall) >= 7.0);
        if (doneWindow || timedOut) {
            [timer invalidate];
            BOOL singleDidResume = (resumeWall > 0.0);
            double singleLingerMs = 9999.0;
            if (singleDidResume) {
                if (!self.bufferView.hidden) {
                    singleLingerMs = (now - resumeWall) * 1000.0;
                } else if (sawVisibleAfterResume) {
                    singleLingerMs = (lastVisibleAfterResumeWall - resumeWall) * 1000.0;
                } else {
                    singleLingerMs = 0.0;
                }
            }
            [self executeSeekSpinnerQAStep2WithInitialHidden:initialSpinnerHidden
                                            singleDidResume:singleDidResume
                                             singleLingerMs:singleLingerMs];
        }
    }];
    [[NSRunLoop mainRunLoop] addTimer:pollTimer forMode:NSRunLoopCommonModes];
}

- (void)executeSeekSpinnerQAStep2WithInitialHidden:(BOOL)initialSpinnerHidden
                                   singleDidResume:(BOOL)singleDidResume
                                    singleLingerMs:(double)singleLingerMs {
    if (self.tearingDown) return;
    NSTimeInterval dur = self.durationSeconds;
    NSTimeInterval base2 = CMTimeGetSeconds([self.player currentTime]);
    if (!isfinite(base2) || base2 < 0.0) base2 = 0.0;
    NSTimeInterval s1 = MAX(1.0, MIN(dur - 2.0, base2 + 15.0));
    NSTimeInterval s2 = MAX(1.0, MIN(dur - 2.0, base2 + 30.0));
    NSTimeInterval s3 = MAX(1.0, MIN(dur - 2.0, base2 + 10.0));
    if (s2 <= s1 + 1.0 && dur > 35.0) {
        base2 = 5.0;
        s1 = 20.0;
        s2 = 35.0;
        s3 = 15.0;
    }

    __block int rapidFlashes = 0;
    [self seekToSeconds:s1 resume:YES];
    if (!self.bufferView.hidden) rapidFlashes += 1;

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown) return;
        if (!self.bufferView.hidden) rapidFlashes += 1;
        [self seekToSeconds:s2 resume:YES];
        if (!self.bufferView.hidden) rapidFlashes += 1;

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.tearingDown) return;
            if (!self.bufferView.hidden) rapidFlashes += 1;
            [self seekToSeconds:s3 resume:YES];
            if (!self.bufferView.hidden) rapidFlashes += 1;

            CFTimeInterval thirdSeekWall = CACurrentMediaTime();
            __block CFTimeInterval settledStartWall = 0.0;
            NSTimer *settleTimer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || self.tearingDown) {
                    [timer invalidate];
                    return;
                }
                CFTimeInterval now = CACurrentMediaTime();
                if (!self.seekInProgress && self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
                    if (settledStartWall <= 0.0) settledStartWall = now;
                }
                BOOL settled = (settledStartWall > 0.0 && (now - settledStartWall) >= 1.20);
                BOOL timedOut = ((now - thirdSeekWall) >= 5.5);
                if (settled || timedOut) {
                    [timer invalidate];
                    NSInteger phase = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
                    int rapidResidual = (self.bufferView.hidden && !self.bufferSpinner.isAnimating && phase == BiliPlayerPhasePlaying) ? 0 : 1;
                    [self executeSeekSpinnerQAStep3WithInitialHidden:initialSpinnerHidden
                                                     singleDidResume:singleDidResume
                                                      singleLingerMs:singleLingerMs
                                                       rapidResidual:rapidResidual
                                                        rapidFlashes:rapidFlashes];
                }
            }];
            [[NSRunLoop mainRunLoop] addTimer:settleTimer forMode:NSRunLoopCommonModes];
        });
    });
}

- (void)executeSeekSpinnerQAStep3WithInitialHidden:(BOOL)initialSpinnerHidden
                                   singleDidResume:(BOOL)singleDidResume
                                    singleLingerMs:(double)singleLingerMs
                                     rapidResidual:(int)rapidResidual
                                      rapidFlashes:(int)rapidFlashes {
    if (self.tearingDown) return;
    [self pausePlayback];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tearingDown) return;
        NSTimeInterval dur = self.durationSeconds;
        NSTimeInterval base3 = CMTimeGetSeconds([self.player currentTime]);
        if (!isfinite(base3) || base3 < 0.0) base3 = 10.0;
        NSTimeInterval target3 = (base3 + 20.0 < dur - 2.0) ? (base3 + 20.0) : MAX(1.0, base3 - 20.0);
        __block int pausedFlashes = 0;
        [self seekToSeconds:target3 resume:NO];
        if (!self.bufferView.hidden) pausedFlashes += 1;

        CFTimeInterval pausedSeekWall = CACurrentMediaTime();
        NSTimer *pausedTimer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.tearingDown) {
                [timer invalidate];
                return;
            }
            if (!self.bufferView.hidden) pausedFlashes += 1;
            CFTimeInterval now = CACurrentMediaTime();
            BOOL done = (!self.seekInProgress && (now - pausedSeekWall) >= 1.0);
            BOOL timedOut = ((now - pausedSeekWall) >= 4.0);
            if (done || timedOut) {
                [timer invalidate];
                NSInteger phase = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
                int pausedResidual = (self.bufferView.hidden && !self.bufferSpinner.isAnimating && self.player.rate < 0.01f && phase == BiliPlayerPhasePaused) ? 0 : 1;
                BOOL pass = (initialSpinnerHidden && singleDidResume && singleLingerMs <= 250.0 && rapidResidual == 0 && pausedResidual == 0);
                BNTrace(@"seek_spinner_qa single_linger_ms=%.0f rapid_residual=%d paused_residual=%d pass=%d",
                        singleLingerMs, rapidResidual, pausedResidual, pass ? 1 : 0);
                BNTrace(@"seek_spinner_qa_detail initial_hidden=%d single_resumed=%d rapid_flashes=%d paused_flashes=%d final_phase=%ld rate=%.2f",
                        initialSpinnerHidden ? 1 : 0, singleDidResume ? 1 : 0, rapidFlashes, pausedFlashes, (long)phase, self.player.rate);
            }
        }];
        [[NSRunLoop mainRunLoop] addTimer:pausedTimer forMode:NSRunLoopCommonModes];
    });
}
#endif

- (void)scheduleAutoHide {
    if (self.visiblePanel != 0 || (self.panelsBuilt && !self.qualityPanel.hidden)) return;
    if ([BNAutomationValue(@"BN_PLAYER_CONTROLS_SHOW") length]
        || [BNAutomationValue(@"BN_FULLSCREEN_COMMENTS") isEqualToString:@"1"]) return;
    [self cancelAutoHide];
    if (!self.controlsVisible) return;
    NSInteger phase = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
    if (phase != BiliPlayerPhasePlaying && phase != BiliPlayerPhaseBuffering) return;
    self.autoHideGeneration += 1;
    NSInteger generation = self.autoHideGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.autoHideGeneration || self.scrubbing) return;
        NSInteger current = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
        if (current == BiliPlayerPhasePlaying || current == BiliPlayerPhaseBuffering) {
            [self hideControlsAnimated:YES];
        }
    });
}

- (void)cancelAutoHide {
    self.autoHideGeneration += 1;
}

- (void)updatePlayPauseImage {
    NSInteger phase = self.playerHandle ? bili_player_phase(self.playerHandle) : BiliPlayerPhaseIdle;
    BOOL playing = (phase == BiliPlayerPhasePlaying || phase == BiliPlayerPhaseBuffering);
    UIImage *image = [[BNTheme sharedTheme] iconNamed:(playing ? @"pause" : @"play") size:22 filled:YES];
    [self.playPauseButton setImage:image forState:UIControlStateNormal];
    self.playPauseButton.tintColor = [[BNTheme sharedTheme] color:BNColorRoleOnMedia];
    self.playPauseButton.accessibilityLabel = playing ? @"暂停" : @"播放";
}

- (void)updateFullscreenImage {
    NSString *icon = self.fullscreen ? @"exit-fullscreen" : @"fullscreen";
    UIImage *image = [[BNTheme sharedTheme] iconNamed:icon size:20 filled:NO];
    [self.fullscreenButton setImage:image forState:UIControlStateNormal];
    self.fullscreenButton.accessibilityLabel = self.fullscreen ? @"退出全屏" : @"全屏";
    if (self.fullscreenRightButton) {
        UIImage *enterImage = [[BNTheme sharedTheme] iconNamed:@"fullscreen" size:20 filled:NO];
        [self.fullscreenRightButton setImage:enterImage forState:UIControlStateNormal];
        self.fullscreenRightButton.tintColor = [[BNTheme sharedTheme] color:BNColorRoleOnMedia];
        self.fullscreenRightButton.accessibilityLabel = @"全屏";
    }
}

- (void)fullscreenTapped {
    if (self.fullscreenHandler) self.fullscreenHandler(!self.fullscreen);
}

- (void)commentTapped {
    if (self.fullscreenCommentHandler) self.fullscreenCommentHandler();
}

- (void)retryTapped {
    if (self.errorNeedsLogin && self.loginHandler) {
        self.loginHandler();
        return;
    }
    if (self.retryHandler) self.retryHandler();
}

- (void)setFullscreen:(BOOL)fullscreen {
    _fullscreen = fullscreen;
    if (!fullscreen) _fullscreenControlsRightInset = 0.0;
    self.layer.cornerRadius = [self restCornerRadius];
    if (fullscreen) [self hideResumeHint];
    [self hideAllPanelsAnimated:NO];
    [self hideGestureFeedback];
    self.danmakuView.fullscreen = fullscreen;
    [self.danmakuView layoutDidChange];
    [self setNeedsLayout];
    [self updateMiniProgressVisibilityAnimated:NO];
    [self.subtitleView setFullscreen:fullscreen];
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat effectiveRight = fullscreen ? self.fullscreenControlsRightInset : 0.0;
    BOOL compact = (width > 0) ? ((width - effectiveRight) < 480.0) : self.compactBottomBar;
    [self syncControlsLayoutForCompact:compact fullscreen:fullscreen];
    [self layoutGestureFeedback];
    [self clampMediaInfoOffset];
    [self updateFullscreenImage];
}

- (void)setChromeHiddenForFullscreenTransition:(BOOL)hidden animated:(BOOL)animated {
    if (self.tearingDown) return;
    if (hidden) {
        [self hideAllPanelsAnimated:NO];
        [self cancelAutoHide];
        self.controlsView.userInteractionEnabled = NO;
        self.mediaInfoView.userInteractionEnabled = NO;
    }
    void (^apply)(void) = ^{
        if (hidden) {
            self.controlsView.alpha = 0;
            self.topGradientView.alpha = 0;
            self.bottomGradientView.alpha = 0;
            self.miniProgressTrack.alpha = 0;
            self.danmakuView.alpha = 0;
            self.subtitleView.alpha = 0;
            self.mediaInfoView.alpha = 0;
            self.loadingView.alpha = 0;
            self.bufferView.alpha = 0;
        } else {
            self.panSeekBarOnlyActive = NO;
            [self restoreNonBottomChromeAlphas];
            BOOL showControls = self.controlsVisible && self.errorPanel.hidden;
            self.controlsView.alpha = showControls ? 1.0 : 0.0;
            self.controlsView.userInteractionEnabled = showControls;
            self.topGradientView.alpha = showControls ? 1.0 : 0.0;
            self.bottomGradientView.alpha = showControls ? 1.0 : 0.0;
            [self updateMiniProgressVisibilityAnimated:NO];
            self.danmakuView.alpha = 1.0;
            self.subtitleView.alpha = 1.0;
            BOOL showMediaInfo = self.mediaInfoActive && !self.mediaInfoView.hidden;
            self.mediaInfoView.alpha = showMediaInfo ? 1.0 : 0.0;
            self.mediaInfoView.userInteractionEnabled = showMediaInfo;
            self.loadingView.alpha = 1.0;
            self.bufferView.alpha = 1.0;
        }
    };
    if (!animated || [BNTheme sharedTheme].reduceMotion) {
        apply();
    } else {
        [UIView animateWithDuration:BNMotionFade
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                         animations:apply
                         completion:nil];
    }
}

#pragma mark - Watchdog / teardown

- (void)scheduleLoadWatchdog {
    [self cancelLoadWatchdog];
    [self cancelPendingBufferingStart];
    self.loadGeneration += 1;
    NSInteger generation = self.loadGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(18.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.loadGeneration || self.firstFrameRendered || self.tearingDown) return;
        [self failWithMessage:@"视频加载超时，请重试" errorCode:BiliPlayerErrorTimeout];
    });
}

- (void)cancelLoadWatchdog {
    self.loadGeneration += 1;
}

- (void)observeItem:(AVPlayerItem *)item {
    [self removeItemObservers];
    [item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:BNPlayerItemStatusContext];
    [item addObserver:self forKeyPath:@"playbackBufferEmpty" options:NSKeyValueObservingOptionNew context:BNPlayerBufferEmptyContext];
    [item addObserver:self forKeyPath:@"playbackLikelyToKeepUp" options:NSKeyValueObservingOptionNew context:BNPlayerKeepUpContext];
    [item addObserver:self forKeyPath:@"loadedTimeRanges" options:NSKeyValueObservingOptionNew context:BNPlayerLoadedRangesContext];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(itemDidPlayToEnd:) name:AVPlayerItemDidPlayToEndTimeNotification object:item];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(itemFailedToEnd:) name:AVPlayerItemFailedToPlayToEndTimeNotification object:item];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(itemStalled:) name:AVPlayerItemPlaybackStalledNotification object:item];
    self.observingItem = YES;
    [self startStallWatchdog];
}

- (void)removeItemObservers {
    [self stopStallWatchdog];
    if (!self.observingItem || !self.item) return;
    @try {
        [self.item removeObserver:self forKeyPath:@"status" context:BNPlayerItemStatusContext];
    } @catch (__unused NSException *exception) {
    }
    @try {
        [self.item removeObserver:self forKeyPath:@"playbackBufferEmpty" context:BNPlayerBufferEmptyContext];
    } @catch (__unused NSException *exception) {
    }
    @try {
        [self.item removeObserver:self forKeyPath:@"playbackLikelyToKeepUp" context:BNPlayerKeepUpContext];
    } @catch (__unused NSException *exception) {
    }
    @try {
        [self.item removeObserver:self forKeyPath:@"loadedTimeRanges" context:BNPlayerLoadedRangesContext];
    } @catch (__unused NSException *exception) {
    }
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:self.item];
    [center removeObserver:self name:AVPlayerItemFailedToPlayToEndTimeNotification object:self.item];
    [center removeObserver:self name:AVPlayerItemPlaybackStalledNotification object:self.item];
    self.observingItem = NO;
}

- (void)stopCurrentItem {
    self.tempRateGraceUntil = 0;
    self.longPressTransitionToken += 1;
    self.longPressTargetRate = 0.0f;
    [self stopVolumeEnvelope];
    [self stopStallWatchdog];
    [self cancelPendingBufferingStart];
    self.lastAdvancingMediaSeconds = -1.0;
    [self.player pause];
    [self removePendingObserver];
    if (self.pendingItem) self.pendingItem.audioMix = nil;
    self.pendingItem = nil;
    self.pendingItemReady = NO;
    self.switchInProgress = NO;
    self.switchApplying = NO;
    [self hideSwitchStatus];
    [self removeItemObservers];
    if (self.item) self.item.audioMix = nil;
    [self.player replaceCurrentItemWithPlayerItem:nil];
    self.item = nil;
    self.itemReady = NO;
    self.firstFrameRendered = NO;
    self.playRequested = NO;
    self.loudnessAppliedOnItem = NO;
    self.audioTapSkipped = NO;
    self.loudnessFallbackGeneration += 1;
    self.audioProcessor = nil;
    self.pendingAudioProcessor = nil;
    self.scrubber.bufferedFraction = 0.0;
    self.lastLoggedBufferFraction = -1.0;
    self.scrubber.enabled = NO;
    [self updateMiniProgressFractionWithSeconds:0.0];
    self.bufferView.hidden = YES;
    [self.bufferSpinner stopAnimating];
}

- (void)teardown {
    if (self.tearingDown) return;
    CFTimeInterval teardownStart = CACurrentMediaTime();
    self.tearingDown = YES;
    [self deactivateRemoteControls];
    self.interruptedWhilePlaying = NO;
    self.detachedForBackground = NO;
    self.mediaInfoActive = NO;
    self.longPressOpenedMediaInfo = NO;
    self.mediaInfoRefreshGeneration += 1;
    self.subtitleGeneration += 1;
    self.videoshotGeneration += 1;
    [self.videoshotFetchingURLs removeAllObjects];
    [self.statusMinuteTimer invalidate];
    self.statusMinuteTimer = nil;
    [self stopVolumeEnvelope];
    [self stopStallWatchdog];
    [self stopTempRateSampler];
    [self endLongPressRestoringPlayback:NO reason:@"teardown"];
    [self stopLongPressChevronAnimations];
    [self cancelAutoHide];
    [self cancelLoadWatchdog];
    [self saveProgressNow];
    [self reportHeartbeatWithCompleted:NO];
    [self.danmakuView stop];
    [self.subtitleView clear];
    [self stopAllServers];
    [self stopCurrentItem];
    if (self.timeObserver) {
        [self.player removeTimeObserver:self.timeObserver];
        self.timeObserver = nil;
    }
    if (self.player) {
        @try {
            [self.player removeObserver:self forKeyPath:@"timeControlStatus" context:BNPlayerTimeControlContext];
        } @catch (__unused NSException *exception) {
        }
    }
    if (self.playerLayer) {
        @try {
            [self.playerLayer removeObserver:self forKeyPath:@"readyForDisplay" context:BNPlayerLayerReadyContext];
        } @catch (__unused NSException *exception) {
        }
        self.playerLayer.player = nil;
    }
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.player = nil;
    self.playerLayer = nil;
    if (self.playerHandle) {
        bili_player_destroy(self.playerHandle);
        self.playerHandle = NULL;
    }
    BNTrace(@"player teardown_ms=%.1f", (CACurrentMediaTime() - teardownStart) * 1000.0);
    BNTrace(@"player teardown");
}


@end
