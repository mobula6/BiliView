#import "BNSubtitleView.h"
#import "BNTheme.h"
#import <stdlib.h>

typedef struct {
    int64_t fromMs;
    int64_t toMs;
} BNSubtitleTiming;

@interface BNSubtitleView ()

@property (nonatomic, strong) UIView *capsuleView;
@property (nonatomic, strong) UILabel *textLabel;
@property (nonatomic, strong) NSLayoutConstraint *bottomConstraint;
@property (nonatomic, strong) NSLayoutConstraint *maxWidthConstraint;
@property (nonatomic, copy) NSArray<NSString *> *cueContents;
@property (nonatomic, copy) NSString *lastDisplayedText;
@property (nonatomic, assign) BOOL fullscreen;
@property (nonatomic, assign) BOOL showingCapsule;

@end

@implementation BNSubtitleView {
    BNSubtitleTiming *_timings;
    NSUInteger _cueCount;
    int64_t _maxCueDurationMs;
    int64_t _cachedWindowStartMs;
    int64_t _cachedWindowEndMs;
    BOOL _hasCachedWindow;
    NSUInteger _scanHint;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.clipsToBounds = YES;
        _subtitleEnabled = YES;
        _cachedWindowStartMs = 0;
        _cachedWindowEndMs = -1;
        [self buildViews];
        [self applyTheme];
    }
    return self;
}

- (void)dealloc {
    if (_timings != NULL) {
        free(_timings);
        _timings = NULL;
    }
}

- (void)buildViews {
    _capsuleView = [[UIView alloc] initWithFrame:CGRectZero];
    _capsuleView.translatesAutoresizingMaskIntoConstraints = NO;
    _capsuleView.hidden = YES;
    _capsuleView.alpha = 0.0;
    _capsuleView.layer.masksToBounds = YES;
    [self addSubview:_capsuleView];

    _textLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _textLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _textLabel.numberOfLines = 0;
    _textLabel.textAlignment = NSTextAlignmentCenter;
    _textLabel.lineBreakMode = NSLineBreakByWordWrapping;
    [_capsuleView addSubview:_textLabel];

    _bottomConstraint = [_capsuleView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-18.0];
    _maxWidthConstraint = [_capsuleView.widthAnchor constraintLessThanOrEqualToConstant:520.0];

    [NSLayoutConstraint activateConstraints:@[
        [_capsuleView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_capsuleView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:24.0],
        [_capsuleView.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-24.0],
        _maxWidthConstraint,
        _bottomConstraint,

        [_textLabel.topAnchor constraintEqualToAnchor:_capsuleView.topAnchor constant:6.0],
        [_textLabel.bottomAnchor constraintEqualToAnchor:_capsuleView.bottomAnchor constant:-6.0],
        [_textLabel.leadingAnchor constraintEqualToAnchor:_capsuleView.leadingAnchor constant:12.0],
        [_textLabel.trailingAnchor constraintEqualToAnchor:_capsuleView.trailingAnchor constant:-12.0],
    ]];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    _capsuleView.backgroundColor = [theme color:BNColorRoleMediaScrim];
    _capsuleView.layer.cornerRadius = [theme radius:BNRadiusBadge];
    _textLabel.textColor = [theme color:BNColorRoleOnMedia];
    _textLabel.font = [theme font:(_fullscreen ? BNTextRoleSectionTitle : BNTextRoleBody)];
}

- (void)setFullscreen:(BOOL)fullscreen {
    if (_fullscreen == fullscreen) return;
    _fullscreen = fullscreen;
    _maxWidthConstraint.constant = fullscreen ? 680.0 : 520.0;
    _textLabel.font = [[BNTheme sharedTheme] font:(fullscreen ? BNTextRoleSectionTitle : BNTextRoleBody)];
}

- (void)setBottomInset:(CGFloat)bottomInset animated:(BOOL)animated {
    CGFloat target = -MAX(12.0, bottomInset);
    if (fabs(_bottomConstraint.constant - target) < 0.5) return;
    _bottomConstraint.constant = target;
    if (animated) {
        [UIView animateWithDuration:BNMotionFade
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
                             [self layoutIfNeeded];
                         }
                         completion:nil];
    } else {
        [self setNeedsLayout];
    }
}

- (void)setSubtitleEnabled:(BOOL)subtitleEnabled {
    if (_subtitleEnabled == subtitleEnabled) return;
    _subtitleEnabled = subtitleEnabled;
    _hasCachedWindow = NO;
    if (!subtitleEnabled) {
        [self applyDisplayedText:@""];
    }
}

- (void)setCues:(nullable NSArray<NSDictionary *> *)cues {
    if (_timings != NULL) {
        free(_timings);
        _timings = NULL;
    }
    _cueCount = 0;
    _maxCueDurationMs = 0;
    _hasCachedWindow = NO;
    _scanHint = 0;

    if (![cues isKindOfClass:NSArray.class] || cues.count == 0) {
        self.cueContents = @[];
        [self applyDisplayedText:@""];
        return;
    }

    NSUInteger capacity = cues.count;
    BNSubtitleTiming *buf = (BNSubtitleTiming *)calloc(capacity, sizeof(BNSubtitleTiming));
    NSMutableArray<NSString *> *texts = [NSMutableArray arrayWithCapacity:capacity];
    NSUInteger count = 0;
    int64_t maxDur = 0;

    for (id item in cues) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *dict = (NSDictionary *)item;
        id rawContent = [dict[@"text"] isKindOfClass:NSString.class] ? dict[@"text"] : dict[@"content"];
        NSString *content = [rawContent isKindOfClass:NSString.class] ? rawContent : @"";
        if (content.length == 0) continue;
        int64_t fromMs = [dict[@"from_ms"] longLongValue];
        int64_t toMs = [dict[@"to_ms"] longLongValue];
        if (toMs <= fromMs) continue;
        buf[count].fromMs = fromMs;
        buf[count].toMs = toMs;
        int64_t dur = toMs - fromMs;
        if (dur > maxDur) maxDur = dur;
        [texts addObject:content];
        count += 1;
    }

    if (count == 0) {
        free(buf);
        self.cueContents = @[];
        [self applyDisplayedText:@""];
        return;
    }

    _timings = buf;
    _cueCount = count;
    _maxCueDurationMs = maxDur;
    self.cueContents = texts;
    [self applyDisplayedText:@""];
}

- (void)clear {
    [self setCues:nil];
}

- (void)updateTimeSeconds:(NSTimeInterval)seconds {
    if (!_subtitleEnabled || _cueCount == 0 || _timings == NULL || !isfinite(seconds)) {
        if (_showingCapsule) [self applyDisplayedText:@""];
        return;
    }

    int64_t timeMs = (int64_t)llround(MAX(0.0, seconds) * 1000.0);
    if (_hasCachedWindow && timeMs >= _cachedWindowStartMs && timeMs < _cachedWindowEndMs) {
        return;
    }

    NSUInteger firstAfter = [self lowerBoundFromMs:MAX((int64_t)0, timeMs - _maxCueDurationMs)];
    int64_t windowStart = timeMs;
    int64_t windowEnd = INT64_MAX;
    NSMutableArray<NSString *> *activeLines = nil;

    for (NSUInteger i = firstAfter; i < _cueCount; i++) {
        BNSubtitleTiming t = _timings[i];
        if (t.fromMs > timeMs) {
            if (t.fromMs < windowEnd) windowEnd = t.fromMs;
            break;
        }
        if (t.toMs > timeMs) {
            if (!activeLines) activeLines = [NSMutableArray arrayWithCapacity:2];
            NSString *line = self.cueContents[i];
            if (line.length > 0) [activeLines addObject:line];
            if (t.toMs < windowEnd) windowEnd = t.toMs;
            _scanHint = i;
        }
    }

    if (windowEnd <= timeMs) {
        windowEnd = timeMs + 50;
    }
    _cachedWindowStartMs = windowStart;
    _cachedWindowEndMs = windowEnd;
    _hasCachedWindow = YES;

    NSString *composed = activeLines.count > 0 ? [activeLines componentsJoinedByString:@"\n"] : @"";
    [self applyDisplayedText:composed];
}

- (NSUInteger)lowerBoundFromMs:(int64_t)targetFromMs {
    if (_cueCount == 0) return 0;
    if (_scanHint < _cueCount && _timings[_scanHint].fromMs <= targetFromMs) {
        // Sequential hint often avoids full binary search on monotonic playback.
        NSUInteger probe = _scanHint;
        if (probe + 1 >= _cueCount || _timings[probe + 1].fromMs > targetFromMs) {
            return probe;
        }
    }
    NSUInteger lo = 0;
    NSUInteger hi = _cueCount;
    while (lo < hi) {
        NSUInteger mid = lo + (hi - lo) / 2;
        if (_timings[mid].fromMs < targetFromMs) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo;
}

- (void)applyDisplayedText:(NSString *)text {
    NSString *nextText = text ?: @"";
    BOOL shouldShow = nextText.length > 0;
    if (shouldShow == _showingCapsule && [self.lastDisplayedText isEqualToString:nextText]) {
        return;
    }
    self.lastDisplayedText = nextText;
    _showingCapsule = shouldShow;
    if (shouldShow) {
        _textLabel.text = nextText;
        _capsuleView.hidden = NO;
        _capsuleView.alpha = 1.0;
    } else {
        _textLabel.text = nil;
        _capsuleView.alpha = 0.0;
        _capsuleView.hidden = YES;
    }
}

@end
