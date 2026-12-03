#import "BNDanmakuView.h"
#import <QuartzCore/QuartzCore.h>
#import "BNTheme.h"
#import "BNCore.h"
#import "BNBiliClient.h"
#import "BNTrace.h"
#import "bili_core.h"

@interface BNMarkLabel : UILabel
@property (nonatomic, assign) long long itemID;
@property (nonatomic, copy) NSString *itemText;
@property (nonatomic, assign) CGFloat itemFontSize;
@property (nonatomic, assign) NSInteger itemColorValue;
@property (nonatomic, assign) CGSize itemSize;
@property (nonatomic, assign) NSInteger seenGeneration;
@property (nonatomic, assign) CGFloat itemStrokeWidth;
@property (nonatomic, assign) BOOL usesLightStroke;
@property (nonatomic, strong) UIColor *strokeColor;
@end

@implementation BNMarkLabel

- (void)drawTextInRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    NSString *text = self.text;
    UIFont *font = self.font;
    if (!ctx || !text.length || !font) {
        [super drawTextInRect:rect];
        return;
    }

    CGRect drawRect = CGRectInset(rect, 3.0, 2.0);
    if (CGRectGetWidth(drawRect) <= 1.0 || CGRectGetHeight(drawRect) <= 1.0) {
        drawRect = rect;
    }
    CGRect textRect = [super textRectForBounds:drawRect limitedToNumberOfLines:1];
    // Vertically center the measured single-line box inside drawRect while preserving left padding.
    CGPoint origin = CGPointMake(CGRectGetMinX(drawRect),
                                 floor(CGRectGetMinY(drawRect) + (CGRectGetHeight(drawRect) - CGRectGetHeight(textRect)) * 0.5));

    UIColor *fillColor = self.textColor ?: [UIColor whiteColor];
    UIColor *strokeCol = self.strokeColor ?: [UIColor colorWithWhite:0.0 alpha:0.90];
    CGFloat lineWidth = MAX(1.6, self.itemStrokeWidth * 2.0);
    CGFloat strokePercent = (font.pointSize > 0.5) ? ((lineWidth / font.pointSize) * 100.0) : 10.0;

    // Pass 1: Bilibili-style round outer contour (+ soft drop shadow when using dark stroke).
    CGContextSaveGState(ctx);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    if (!self.usesLightStroke) {
        CGContextSetShadowWithColor(ctx, CGSizeMake(0.0, 1.0), 1.5,
                                    [UIColor colorWithWhite:0.0 alpha:0.42].CGColor);
    }
    NSDictionary *strokeAttrs = @{
        NSFontAttributeName: font,
        NSStrokeColorAttributeName: strokeCol,
        NSStrokeWidthAttributeName: @(strokePercent),
    };
    [text drawAtPoint:origin withAttributes:strokeAttrs];
    CGContextRestoreGState(ctx);

    // Pass 2: crisp inner fill covering the inward half of the stroke.
    NSDictionary *fillAttrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: fillColor,
    };
    [text drawAtPoint:origin withAttributes:fillAttrs];
}

@end

@interface BNDanmakuView ()
@property (nonatomic, assign) BiliDanmakuHandle *handle;
@property (nonatomic, strong) NSMutableArray<BNMarkLabel *> *labels;
@property (nonatomic, strong, nullable) CADisplayLink *displayLink;
@property (nonatomic, strong) NSMutableDictionary *settings;
@property (nonatomic, assign) NSInteger generation;
@property (nonatomic, assign) NSInteger segmentCount;
@property (nonatomic, assign) long long currentCid;
@property (nonatomic, assign) long long currentAid;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *requestedSegments;
@property (nonatomic, assign) NSInteger lastCheckedSegment;
@property (nonatomic, assign) BOOL loadingSegments;
@property (nonatomic, assign) BOOL stopped;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, UIFont *> *fontCache;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, UIColor *> *colorCache;
@property (nonatomic, assign) NSInteger frameGeneration;
@property (nonatomic, assign) BOOL displayCadenceAdjusted;
@property (nonatomic, assign) NSInteger perfFrames;
@property (nonatomic, assign) NSInteger perfLongFrames;
@property (nonatomic, assign) CFTimeInterval perfStart;
@property (nonatomic, assign) CFTimeInterval perfLastTimestamp;
@property (nonatomic, assign) double perfTotalTickMs;
@property (nonatomic, assign) double perfMaxTickMs;
@end

@implementation BNDanmakuView

static NSString * const BNDanmakuSettingsKey = @"BNDanmakuSettings";

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.clipsToBounds = YES;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    _labels = [NSMutableArray array];
    _requestedSegments = [NSMutableSet set];
    _settings = [NSMutableDictionary dictionary];
    _fontCache = [NSMutableDictionary dictionary];
    _colorCache = [NSMutableDictionary dictionary];
    _handle = bili_danmaku_create();
    [self loadSavedSettings];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(appDidEnterBackground:)
                                                 name:UIApplicationDidEnterBackgroundNotification
                                               object:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self stop];
    if (_handle) {
        bili_danmaku_destroy(_handle);
        _handle = NULL;
    }
}

#pragma mark - Settings

- (NSDictionary *)defaultSettings {
    return @{@"enabled": @YES, @"opacity": @88, @"font_scale": @100, @"area": @50, @"density": @1, @"speed": @100};
}

- (void)loadSavedSettings {
    NSDictionary *saved = [[NSUserDefaults standardUserDefaults] dictionaryForKey:BNDanmakuSettingsKey];
    NSDictionary *initial = [saved isKindOfClass:NSDictionary.class] ? saved : [self defaultSettings];
    [self applySettings:initial];
}

- (void)applySettings:(NSDictionary *)settings {
    NSMutableDictionary *clean = [NSMutableDictionary dictionary];
    clean[@"enabled"] = @([settings[@"enabled"] boolValue]);
    clean[@"opacity"] = @(MAX(20, MIN(100, [settings[@"opacity"] integerValue] ?: 88)));
    clean[@"font_scale"] = @(MAX(80, MIN(140, [settings[@"font_scale"] integerValue] ?: 100)));
    clean[@"area"] = @([self validArea:[settings[@"area"] integerValue]]);
    clean[@"density"] = @(MAX(0, MIN(2, [settings[@"density"] integerValue])));
    clean[@"speed"] = @(MAX(75, MIN(150, [settings[@"speed"] integerValue] ?: 100)));
    self.settings = clean;
    self.enabled = [clean[@"enabled"] boolValue];
    NSData *data = [NSJSONSerialization dataWithJSONObject:clean options:0 error:nil];
    NSString *json = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"{\"enabled\":true}";
    char *snapshot = self.handle ? bili_danmaku_configure(self.handle, json.UTF8String) : NULL;
    NSDictionary *normalized = nil;
    if (snapshot) {
        id object = BNCoreTakeJSON(snapshot, nil);
        if ([object isKindOfClass:NSDictionary.class]) normalized = object;
    }
    if (normalized) {
        for (NSString *key in @[@"enabled", @"opacity", @"font_scale", @"area", @"density", @"speed"]) {
            if (normalized[key]) clean[key] = normalized[key];
        }
    }
    [[NSUserDefaults standardUserDefaults] setObject:clean.copy forKey:BNDanmakuSettingsKey];
    [self applyEnabledState];
}

- (NSInteger)validArea:(NSInteger)area {
    NSArray<NSNumber *> *allowed = @[@25, @50, @75, @100];
    NSInteger best = 50;
    NSInteger distance = NSIntegerMax;
    for (NSNumber *candidate in allowed) {
        NSInteger delta = labs((long)(candidate.integerValue - area));
        if (delta < distance) {
            distance = delta;
            best = candidate.integerValue;
        }
    }
    return best;
}

- (NSDictionary *)settingsSnapshot {
    return [self.settings copy] ?: [self defaultSettings];
}

- (void)setEnabled:(BOOL)enabled {
    _enabled = enabled;
    if (!self.handle) return;
    NSString *json = [NSString stringWithFormat:@"{\"enabled\":%@}", enabled ? @"true" : @"false"];
    char *snapshot = bili_danmaku_configure(self.handle, json.UTF8String);
    if (snapshot) {
        id object = BNCoreTakeJSON(snapshot, nil);
        if ([object isKindOfClass:NSDictionary.class]) {
            NSMutableDictionary *clean = [self.settings mutableCopy] ?: [NSMutableDictionary dictionary];
            clean[@"enabled"] = object[@"enabled"] ?: @(enabled);
            self.settings = clean;
            [[NSUserDefaults standardUserDefaults] setObject:clean.copy forKey:BNDanmakuSettingsKey];
        }
    }
    [self applyEnabledState];
}

- (void)setDanmakuEnabled:(BOOL)enabled {
    self.enabled = enabled;
    [self pause];
    [self clearLabels];
    [self tickOnce];
    if (enabled && [self isPlaying]) [self start];
}

- (void)applyEnabledState {
    if (!self.enabled) {
        [self pause];
        [self clearLabels];
        self.hidden = YES;
    } else {
        self.hidden = NO;
        if ([self isPlaying]) [self start];
    }
}

#pragma mark - Data

- (void)resetWithCid:(long long)cid aid:(long long)aid duration:(NSTimeInterval)duration {
    self.generation += 1;
    NSInteger generation = self.generation;
    (void)generation;
    [self pause];
    [self clearLabels];
    [self.requestedSegments removeAllObjects];
    self.lastCheckedSegment = 0;
    self.loadingSegments = NO;
    self.currentCid = cid;
    self.currentAid = aid;
    if (!self.handle) return;
    bili_danmaku_reset(self.handle, cid);
    self.segmentCount = (NSInteger)MAX(1.0, ceil(MAX(duration, 1.0) / 360.0));
    self.segmentCount = MIN(self.segmentCount, 40);
    if (cid <= 0 || aid <= 0) return;
    BNTrace(@"danmaku reset cid=%lld aid=%lld segments=%ld duration=%.0f",
            cid, aid, (long)self.segmentCount, duration);
    [self ensureSegmentsLoadedForTime:[self currentTime]];
}

- (void)ensureSegmentsLoadedForTime:(NSTimeInterval)seconds {
    if (self.stopped || !self.handle || self.segmentCount <= 0 || self.currentCid <= 0 || self.currentAid <= 0) {
        return;
    }
    NSInteger seg = (NSInteger)floor(MAX(0.0, seconds) / 360.0) + 1;
    seg = MAX(1, MIN(self.segmentCount, seg));
    self.lastCheckedSegment = seg;
    [self requestSegmentIfNeeded:seg];
    if (seg + 1 <= self.segmentCount) {
        [self requestSegmentIfNeeded:seg + 1];
    }
}

- (void)requestSegmentIfNeeded:(NSInteger)index {
    if (index < 1 || index > self.segmentCount || self.stopped) return;
    NSNumber *key = @(index);
    if ([self.requestedSegments containsObject:key]) return;
    [self.requestedSegments addObject:key];
    [self loadSegment:index generation:self.generation cid:self.currentCid aid:self.currentAid];
}

- (void)loadSegment:(NSInteger)index generation:(NSInteger)generation cid:(long long)cid aid:(long long)aid {
    if (self.stopped || generation != self.generation || index > self.segmentCount) return;
    self.loadingSegments = YES;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchDanmakuSegmentForCid:cid aid:aid segment:index completion:^(NSData *data, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.stopped || generation != self.generation) return;
        if (error) {
            BNTrace(@"danmaku segment=%ld error=%@", (long)index, error.localizedDescription ?: @"");
            self.loadingSegments = NO;
            return;
        }
        if (data.length && self.handle) {
            char *snapshot = bili_danmaku_ingest(self.handle, (int32_t)index,
                                                 (const uint8_t *)data.bytes, (int32_t)data.length);
            NSDictionary *state = nil;
            if (snapshot) {
                id object = BNCoreTakeJSON(snapshot, nil);
                if ([object isKindOfClass:NSDictionary.class]) state = object;
            }
            BNTrace(@"danmaku segment=%ld bytes=%lu count=%@",
                    (long)index, (unsigned long)data.length, state[@"count"] ?: @"?");
        }
        self.loadingSegments = NO;
    }];
}

#pragma mark - Playback clock

- (BOOL)isPlaying {
    return self.playingProvider ? self.playingProvider() : YES;
}

- (double)currentTime {
    return self.timeProvider ? self.timeProvider() : 0;
}

- (void)start {
    if (!self.enabled || self.stopped || self.displayLink || ![self isPlaying]) return;
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    if ([link respondsToSelector:@selector(setPreferredFramesPerSecond:)]) {
        link.preferredFramesPerSecond = 120;
    } else {
        link.frameInterval = 1;
    }
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.displayLink = link;
    self.displayCadenceAdjusted = NO;
    self.perfStart = 0;
    self.perfFrames = 0;
    self.perfLongFrames = 0;
    self.perfTotalTickMs = 0;
    self.perfMaxTickMs = 0;
    self.perfLastTimestamp = 0;
}

- (void)adjustDisplayCadenceIfNeeded {
    if (self.displayCadenceAdjusted || !self.displayLink) return;
    CFTimeInterval duration = self.displayLink.duration;
    if (duration <= 0) return;
    self.displayCadenceAdjusted = YES;
    NSInteger preferred = [self.displayLink respondsToSelector:@selector(preferredFramesPerSecond)]
        ? self.displayLink.preferredFramesPerSecond
        : 0;
    BNTrace(@"danmaku display duration_ms=%.2f target=%ld preferred=%ld",
            duration * 1000.0,
            (long)(preferred > 0 ? preferred : 60),
            (long)preferred);
}

- (void)pause {
    [self.displayLink invalidate];
    self.displayLink = nil;
}

- (void)stop {
    self.stopped = YES;
    [self pause];
    [self clearLabels];
}

- (void)seekToTime:(NSTimeInterval)seconds {
    if (!self.handle) return;
    bili_danmaku_seek(self.handle, (int64_t)(MAX(0, seconds) * 1000.0));
    [self ensureSegmentsLoadedForTime:seconds];
    [self clearLabels];
    [self tickOnce];
    if (self.enabled && [self isPlaying]) [self start];
}

- (void)layoutDidChange {
    [self clearLabels];
    if (self.handle) {
        bili_danmaku_seek(self.handle, (int64_t)(MAX(0, [self currentTime]) * 1000.0));
    }
    [self tickOnce];
}

- (void)tick {
    [self adjustDisplayCadenceIfNeeded];
    [self tickOnce];
}

- (void)tickOnce {
    if (!self.handle || !self.enabled || self.stopped) {
        [self clearLabels];
        return;
    }
    CFTimeInterval tickStart = CACurrentMediaTime();
    double time = [self currentTime];
    if (!isfinite(time) || time < 0) return;
    if (self.segmentCount > 0 && self.currentCid > 0 && self.currentAid > 0) {
        NSInteger seg = (NSInteger)floor(MAX(0.0, time) / 360.0) + 1;
        seg = MAX(1, MIN(self.segmentCount, seg));
        if (seg != self.lastCheckedSegment) {
            [self ensureSegmentsLoadedForTime:time];
        }
    }
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);
    if (width < 4 || height < 4) return;
    CGFloat baseFont = self.fullscreen ? 21.0 : 15.0;
    char *text = bili_danmaku_tick(self.handle, (int64_t)(time * 1000.0),
                                   width, height, baseFont);
    if (!text) return;
    id object = BNCoreTakeJSON(text, nil);
    NSArray *items = [object isKindOfClass:NSDictionary.class] ? object[@"items"] : nil;
    if (![items isKindOfClass:NSArray.class]) items = @[];
    if (items.count == 0) {
        BOOL hasVisibleLabels = NO;
        for (BNMarkLabel *label in self.labels) {
            if (!label.hidden) {
                hasVisibleLabels = YES;
                break;
            }
        }
        if (!hasVisibleLabels) {
            [self recordPerformanceWithVisible:0 start:tickStart];
            return;
        }
    }
    self.frameGeneration += 1;
    NSInteger generation = self.frameGeneration;
    CGFloat opacity = MAX(0.2, MIN(1.0, [self.settings[@"opacity"] integerValue] / 100.0));
    for (NSDictionary *item in items) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        long long itemID = [item[@"id"] longLongValue];
        BNMarkLabel *label = [self labelForItemID:itemID];
        if (!label) break;
        label.itemID = itemID;
        label.seenGeneration = generation;
        if (label.hidden) label.hidden = NO;
        NSString *itemText = [item[@"t"] isKindOfClass:NSString.class] ? item[@"t"] : @"";
        if (![label.itemText isEqualToString:itemText]) {
            label.itemText = itemText;
            label.text = itemText;
        }
        CGFloat fontSize = [item[@"fs"] doubleValue];
        BOOL needsRedraw = NO;
        if (fabs(label.itemFontSize - fontSize) > 0.05) {
            label.itemFontSize = fontSize;
            label.font = [self fontForSize:fontSize];
            needsRedraw = YES;
        }
        NSInteger colorValue = [item[@"c"] integerValue];
        if (label.itemColorValue != colorValue) {
            label.itemColorValue = colorValue;
            label.textColor = [self colorForValue:colorValue];
            needsRedraw = YES;
        }
        CGFloat baseStroke = self.fullscreen ? 1.25 : 1.0;
        CGFloat fontScale = MAX(0.85, MIN(1.30, fontSize / 20.0));
        CGFloat strokeWidth = baseStroke * fontScale;
        CGFloat r = ((colorValue >> 16) & 255) / 255.0;
        CGFloat g = ((colorValue >> 8) & 255) / 255.0;
        CGFloat b = (colorValue & 255) / 255.0;
        CGFloat luminance = 0.299 * r + 0.587 * g + 0.114 * b;
        BOOL useLightStroke = (luminance < 0.22);
        if (fabs(label.itemStrokeWidth - strokeWidth) > 0.02 || label.usesLightStroke != useLightStroke) {
            label.itemStrokeWidth = strokeWidth;
            label.usesLightStroke = useLightStroke;
            label.strokeColor = useLightStroke
                ? [UIColor colorWithWhite:1.0 alpha:0.90]
                : [UIColor colorWithWhite:0.0 alpha:0.90];
            needsRedraw = YES;
        }
        if (needsRedraw) {
            [label setNeedsDisplay];
        }
        if (fabs(label.alpha - opacity) > 0.01) label.alpha = opacity;
        CGFloat x = [item[@"x"] doubleValue];
        CGFloat y = [item[@"y"] doubleValue];
        CGSize size = CGSizeMake([item[@"w"] doubleValue] + 12.0, [item[@"h"] doubleValue] + 4.0);
        if (!CGSizeEqualToSize(label.itemSize, size)) {
            label.itemSize = size;
            label.bounds = CGRectMake(0, 0, size.width, size.height);
        }
        CGPoint center = CGPointMake(x + size.width / 2.0, y + size.height / 2.0);
        if (!CGPointEqualToPoint(label.center, center)) label.center = center;
    }
    for (BNMarkLabel *label in self.labels) {
        if (!label.hidden && label.seenGeneration != generation) {
            label.hidden = YES;
            label.itemID = 0;
        }
    }
    [self recordPerformanceWithVisible:items.count start:tickStart];
}

- (BNMarkLabel *)labelForItemID:(long long)itemID {
    for (BNMarkLabel *label in self.labels) {
        if (!label.hidden && label.itemID == itemID) return label;
    }
    for (BNMarkLabel *label in self.labels) {
        if (label.hidden) return label;
    }
    if (self.labels.count >= 96) return nil;
    BNMarkLabel *label = [BNMarkLabel new];
    label.backgroundColor = UIColor.clearColor;
    label.numberOfLines = 1;
    label.lineBreakMode = NSLineBreakByClipping;
    label.textAlignment = NSTextAlignmentLeft;
    label.shadowColor = nil;
    label.shadowOffset = CGSizeZero;
    label.isAccessibilityElement = NO;
    [self addSubview:label];
    [self.labels addObject:label];
    return label;
}

- (UIFont *)fontForSize:(CGFloat)size {
    NSNumber *key = @(round(size * 10.0) / 10.0);
    UIFont *font = self.fontCache[key];
    if (!font) {
        font = [[BNTheme sharedTheme] danmakuFontOfSize:key.doubleValue];
        self.fontCache[key] = font;
    }
    return font;
}

- (UIColor *)colorForValue:(NSInteger)value {
    NSNumber *key = @(value);
    UIColor *color = self.colorCache[key];
    if (!color) {
        CGFloat red = ((value >> 16) & 0xFF) / 255.0;
        CGFloat green = ((value >> 8) & 0xFF) / 255.0;
        CGFloat blue = (value & 0xFF) / 255.0;
        color = [UIColor colorWithRed:red green:green blue:blue alpha:1.0];
        self.colorCache[key] = color;
    }
    return color;
}

- (void)recordPerformanceWithVisible:(NSInteger)visible start:(CFTimeInterval)start {
    CFTimeInterval now = CACurrentMediaTime();
    double tickMs = (now - start) * 1000.0;
    self.perfFrames += 1;
    self.perfTotalTickMs += tickMs;
    self.perfMaxTickMs = MAX(self.perfMaxTickMs, tickMs);
    if (self.perfStart <= 0) self.perfStart = now;
    CADisplayLink *link = self.displayLink;
    NSInteger preferred = (link && [link respondsToSelector:@selector(preferredFramesPerSecond)])
        ? link.preferredFramesPerSecond
        : 0;
    CFTimeInterval expected = (preferred > 0)
        ? (1.0 / (double)preferred)
        : (link && link.duration > 0 ? link.duration * MAX(1, link.frameInterval) : 0.0);
    if (link) {
        if (self.perfLastTimestamp > 0 && expected > 0) {
            CFTimeInterval interval = link.timestamp - self.perfLastTimestamp;
            if (interval > expected * 1.6) self.perfLongFrames += 1;
        }
        self.perfLastTimestamp = link.timestamp;
    }
    if (self.perfFrames < 120) return;
    CFTimeInterval elapsed = MAX(0.001, now - self.perfStart);
    double avg = self.perfTotalTickMs / self.perfFrames;
    double panelFps = (expected > 0.0) ? (1.0 / expected) : 0.0;
    BNTrace(@"danmaku perf fps=%.1f panel_fps=%.1f avg_tick_ms=%.2f max_tick_ms=%.2f long_frames=%ld visible=%ld labels=%lu",
            self.perfFrames / elapsed, panelFps, avg, self.perfMaxTickMs,
            (long)self.perfLongFrames, (long)visible, (unsigned long)self.labels.count);
    self.perfStart = 0;
    self.perfFrames = 0;
    self.perfLongFrames = 0;
    self.perfTotalTickMs = 0;
    self.perfMaxTickMs = 0;
    self.perfLastTimestamp = 0;
}

- (void)clearLabels {
    for (BNMarkLabel *label in self.labels) {
        label.hidden = YES;
        label.itemID = 0;
        label.seenGeneration = 0;
    }
}

- (void)appDidEnterBackground:(NSNotification *)note {
    [self pause];
}

@end
