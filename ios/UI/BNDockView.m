#import "BNDockView.h"
#import "BNTheme.h"
#import "BNComponents.h"
#import "BNAutomation.h"
#import "BNTrace.h"

NSNotificationName const BNDockExpansionDidChangeNotification = @"BNDockExpansionDidChangeNotification";
NSNotificationName const BNDockPositionDidChangeNotification = @"BNDockPositionDidChangeNotification";
NSNotificationName const BNDockCapsuleDidChangeNotification = @"BNDockCapsuleDidChangeNotification";
NSNotificationName const BNDockEdgeHiddenDidChangeNotification = @"BNDockEdgeHiddenDidChangeNotification";
NSString * const BNDockPositionDefaultsKey = @"BNDockPosition";
NSString * const BNDockAlignmentDefaultsKey = @"BNDockAlignment";
NSString * const BNDockCapsuleDefaultsKey = @"BNDockCapsuleMode";
NSString * const BNDockEdgeHiddenDefaultsKey = @"BNDockEdgeHidden";

static BOOL BNDockModeIsHorizontal(BNDockLayoutMode mode) {
    return mode == BNDockLayoutModeTopFloating || mode == BNDockLayoutModeBottomFloating;
}

static inline void BNSetStackSubviewHidden(UIView * _Nullable view, BOOL hidden) {
    if (view && view.hidden != hidden) {
        view.hidden = hidden;
    }
}

static NSString *BNDockPositionKeyString(BNDockPosition position) {
    switch (position) {
        case BNDockPositionRight: return @"right";
        case BNDockPositionTop: return @"top";
        case BNDockPositionBottom: return @"bottom";
        case BNDockPositionLeft:
        default: return @"left";
    }
}

static BNDockPosition BNDockPositionFromString(NSString *raw) {
    NSString *lower = [raw.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([lower isEqualToString:@"right"]) return BNDockPositionRight;
    if ([lower isEqualToString:@"top"]) return BNDockPositionTop;
    if ([lower isEqualToString:@"bottom"]) return BNDockPositionBottom;
    return BNDockPositionLeft;
}

static NSString *BNDockAlignmentKeyString(BNDockAlignment alignment) {
    switch (alignment) {
        case BNDockAlignmentStart: return @"start";
        case BNDockAlignmentEnd: return @"end";
        case BNDockAlignmentCenter:
        default: return @"center";
    }
}

static BNDockAlignment BNDockAlignmentFromString(NSString *raw) {
    NSString *lower = [raw.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([lower isEqualToString:@"start"] || [lower isEqualToString:@"top"] || [lower isEqualToString:@"left"]) {
        return BNDockAlignmentStart;
    }
    if ([lower isEqualToString:@"end"] || [lower isEqualToString:@"bottom"] || [lower isEqualToString:@"right"]) {
        return BNDockAlignmentEnd;
    }
    return BNDockAlignmentCenter;
}

static BOOL BNDockPositionRuntimeOverrideActive = NO;
static BNDockPosition BNDockPositionRuntimeOverrideValue = BNDockPositionLeft;
static BOOL BNDockAlignmentRuntimeOverrideActive = NO;
static BNDockAlignment BNDockAlignmentRuntimeOverrideValue = BNDockAlignmentCenter;
static BOOL BNDockCapsuleRuntimeOverrideActive = NO;
static BOOL BNDockCapsuleRuntimeOverrideValue = NO;
static BOOL BNDockEdgeHiddenRuntimeOverrideActive = NO;
static BOOL BNDockEdgeHiddenRuntimeOverrideValue = NO;

BNDockPosition BNCurrentDockPosition(void) {
    if (BNDockPositionRuntimeOverrideActive) {
        return BNDockPositionRuntimeOverrideValue;
    }
    NSString *env = BNAutomationValue(@"BN_DOCK_POS");
    if (env.length) return BNDockPositionFromString(env);
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:BNDockPositionDefaultsKey];
    return BNDockPositionFromString(saved ?: @"");
}

BNDockAlignment BNCurrentDockAlignment(void) {
    if (BNDockAlignmentRuntimeOverrideActive) {
        return BNDockAlignmentRuntimeOverrideValue;
    }
    NSString *env = BNAutomationValue(@"BN_DOCK_ALIGN");
    if (env.length) return BNDockAlignmentFromString(env);
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:BNDockAlignmentDefaultsKey];
    return BNDockAlignmentFromString(saved ?: @"");
}

BOOL BNCurrentDockCapsuleMode(void) {
    if (BNDockCapsuleRuntimeOverrideActive) {
        return BNDockCapsuleRuntimeOverrideValue;
    }
    NSString *env = BNAutomationValue(@"BN_DOCK_CAPSULE");
    if (env.length) return [env isEqualToString:@"1"];
    return [[NSUserDefaults standardUserDefaults] boolForKey:BNDockCapsuleDefaultsKey];
}

BOOL BNCurrentDockEdgeHidden(void) {
    if (BNDockEdgeHiddenRuntimeOverrideActive) {
        return BNDockEdgeHiddenRuntimeOverrideValue;
    }
    NSString *env = BNAutomationValue(@"BN_DOCK_EDGE_HIDDEN");
    if (env.length) return [env isEqualToString:@"1"];
    return [[NSUserDefaults standardUserDefaults] boolForKey:BNDockEdgeHiddenDefaultsKey];
}

void BNSetDockPosition(BNDockPosition position) {
    if (BNAutomationValue(@"BN_DOCK_POS").length) {
        BNDockPositionRuntimeOverrideActive = YES;
        BNDockPositionRuntimeOverrideValue = position;
    } else {
        [[NSUserDefaults standardUserDefaults] setObject:BNDockPositionKeyString(position)
                                                  forKey:BNDockPositionDefaultsKey];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:BNDockPositionDidChangeNotification object:nil];
}

void BNSetDockPositionAndAlignment(BNDockPosition position, BNDockAlignment alignment) {
    if (BNAutomationValue(@"BN_DOCK_POS").length) {
        BNDockPositionRuntimeOverrideActive = YES;
        BNDockPositionRuntimeOverrideValue = position;
    } else {
        [[NSUserDefaults standardUserDefaults] setObject:BNDockPositionKeyString(position) forKey:BNDockPositionDefaultsKey];
    }
    if (BNAutomationValue(@"BN_DOCK_ALIGN").length) {
        BNDockAlignmentRuntimeOverrideActive = YES;
        BNDockAlignmentRuntimeOverrideValue = alignment;
    } else {
        [[NSUserDefaults standardUserDefaults] setObject:BNDockAlignmentKeyString(alignment) forKey:BNDockAlignmentDefaultsKey];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:BNDockPositionDidChangeNotification object:nil];
}

void BNSetDockCapsuleMode(BOOL capsule) {
    if (BNAutomationValue(@"BN_DOCK_CAPSULE").length) {
        BNDockCapsuleRuntimeOverrideActive = YES;
        BNDockCapsuleRuntimeOverrideValue = capsule;
    } else {
        [[NSUserDefaults standardUserDefaults] setBool:capsule forKey:BNDockCapsuleDefaultsKey];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:BNDockCapsuleDidChangeNotification object:nil];
}

void BNSetDockEdgeHidden(BOOL edgeHidden) {
    if (BNAutomationValue(@"BN_DOCK_EDGE_HIDDEN").length) {
        BNDockEdgeHiddenRuntimeOverrideActive = YES;
        BNDockEdgeHiddenRuntimeOverrideValue = edgeHidden;
    } else {
        [[NSUserDefaults standardUserDefaults] setBool:edgeHidden forKey:BNDockEdgeHiddenDefaultsKey];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:BNDockEdgeHiddenDidChangeNotification object:nil];
}

NSString *BNDockPositionTitle(BNDockPosition position) {
    switch (position) {
        case BNDockPositionRight: return @"右侧";
        case BNDockPositionTop: return @"顶部";
        case BNDockPositionBottom: return @"底部";
        case BNDockPositionLeft:
        default: return @"左侧";
    }
}

NSString *BNDockAlignmentTitle(BNDockPosition position, BNDockAlignment alignment) {
    BOOL horizontal = (position == BNDockPositionTop || position == BNDockPositionBottom);
    switch (alignment) {
        case BNDockAlignmentStart: return horizontal ? @"偏左" : @"偏上";
        case BNDockAlignmentEnd: return horizontal ? @"偏右" : @"偏下";
        case BNDockAlignmentCenter:
        default: return horizontal ? @"中间" : @"偏中";
    }
}

#pragma mark - Dock item

@interface BNDockItemView : UIControl
@property (nonatomic, copy) NSString *section;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *icon;
@property (nonatomic, assign, getter=isCompact) BOOL compact;
- (instancetype)initWithSection:(NSString *)section title:(NSString *)title icon:(NSString *)icon;
- (void)applyTheme;
- (void)finalizeCompactState;
@end

@interface BNDockItemView ()
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) NSLayoutConstraint *iconTopConstraint;
@property (nonatomic, strong) NSLayoutConstraint *iconCenterYConstraint;
@property (nonatomic, strong) NSLayoutConstraint *titleLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *titleTrailingConstraint;
@property (nonatomic, assign) NSInteger appliedSelectedState;
@property (nonatomic, assign) NSInteger appliedDarkState;
@property (nonatomic, assign) NSInteger appliedCompact;
@property (nonatomic, assign) NSUInteger titleVisibilityToken;
@end

@implementation BNDockItemView

- (instancetype)initWithSection:(NSString *)section title:(NSString *)title icon:(NSString *)icon {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    _section = section.copy;
    _title = title.copy;
    _icon = icon.copy;
    _appliedSelectedState = -1;
    _appliedDarkState = -1;
    _appliedCompact = -1;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.accessibilityLabel = title;
    self.clipsToBounds = YES;

    _iconView = [UIImageView new];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    _iconView.userInteractionEnabled = NO;
    [self addSubview:_iconView];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleDockLabel];
    _titleLabel.text = title;
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.adjustsFontSizeToFitWidth = YES;
    _titleLabel.minimumScaleFactor = 0.85;
    _titleLabel.userInteractionEnabled = NO;
    [self addSubview:_titleLabel];

    _titleLeadingConstraint = [_titleLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:BNSpace2];
    _titleLeadingConstraint.priority = UILayoutPriorityRequired - 2;
    _titleTrailingConstraint = [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-BNSpace2];
    _titleTrailingConstraint.priority = UILayoutPriorityRequired - 2;

    [NSLayoutConstraint activateConstraints:@[
        [_iconView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_iconView.widthAnchor constraintEqualToConstant:BNIconSizeLarge],
        [_iconView.heightAnchor constraintEqualToConstant:BNIconSizeLarge],
        (_iconTopConstraint = [_iconView.topAnchor constraintEqualToAnchor:self.topAnchor constant:BNSpace8]),

        [_titleLabel.topAnchor constraintEqualToAnchor:_iconView.bottomAnchor constant:BNSpace2],
        [_titleLabel.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        _titleLeadingConstraint,
        _titleTrailingConstraint,
        [_titleLabel.heightAnchor constraintEqualToConstant:14],
    ]];
    _iconCenterYConstraint = [_iconView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor];
    [self addTarget:self action:@selector(pressed) forControlEvents:UIControlEventTouchDown];
    [self addTarget:self action:@selector(released) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    [self applyTheme];
    return self;
}

- (void)setSelected:(BOOL)selected {
    [super setSelected:selected];
    [self updateSelectionAppearance];
}

- (void)setCompact:(BOOL)compact {
    NSInteger flag = compact ? 1 : 0;
    if (_compact == compact && self.appliedCompact == flag) return;
    _compact = compact;
    self.appliedCompact = flag;
    NSUInteger token = ++self.titleVisibilityToken;
    NSTimeInterval inheritedDuration = [UIView inheritedAnimationDuration];
    if (inheritedDuration > 0.0) {
        if (compact) {
            if (!self.titleLabel.hidden) {
                self.titleLabel.alpha = 0.0;
                __weak typeof(self) weakSelf = self;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((inheritedDuration + 0.04) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self || self.titleVisibilityToken != token || !self.compact) return;
                    self.titleLabel.hidden = YES;
                });
            }
        } else {
            if (self.titleLabel.hidden) {
                [UIView performWithoutAnimation:^{
                    self.titleLabel.alpha = 0.0;
                    self.titleLabel.hidden = NO;
                }];
            }
            self.titleLabel.alpha = 1.0;
        }
    } else {
        self.titleLabel.hidden = compact;
        self.titleLabel.alpha = compact ? 0.0 : 1.0;
    }
    if (compact) {
        self.iconTopConstraint.active = NO;
        self.iconCenterYConstraint.active = YES;
    } else {
        self.iconCenterYConstraint.active = NO;
        self.iconTopConstraint.constant = 6;
        self.iconTopConstraint.active = YES;
    }
    [self setNeedsLayout];
    [self updateSelectionAppearance];
}

- (void)finalizeCompactState {
    self.titleVisibilityToken++;
    self.titleLabel.hidden = self.compact;
    self.titleLabel.alpha = self.compact ? 0.0 : 1.0;
}

- (void)updateSelectionAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL active = self.selected;
    NSInteger selectedFlag = active ? 1 : 0;
    NSInteger darkFlag = theme.isDark ? 1 : 0;
    if (self.appliedSelectedState == selectedFlag &&
        self.appliedDarkState == darkFlag &&
        self.iconView.image != nil) {
        return;
    }
    BOOL selectionOrImageChanged = (self.appliedSelectedState != selectedFlag || self.iconView.image == nil);
    self.appliedSelectedState = selectedFlag;
    self.appliedDarkState = darkFlag;
    if (selectionOrImageChanged) {
        self.iconView.image = [theme iconNamed:self.icon size:22 filled:active];
        self.accessibilityTraits = active ? (UIAccessibilityTraitButton | UIAccessibilityTraitSelected) : UIAccessibilityTraitButton;
    }
    self.iconView.tintColor = active ? [theme color:BNColorRoleAccent] : [theme color:BNColorRoleTextSecondary];
    self.titleLabel.textColor = active ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextSecondary];
}

- (void)applyTheme {
    self.appliedDarkState = -1;
    [self updateSelectionAppearance];
}

- (void)applyScrubHighlighted:(BOOL)highlighted scale:(CGFloat)scale {
    BNTheme *theme = [BNTheme sharedTheme];
    self.appliedSelectedState = -1;
    self.iconView.transform = CGAffineTransformMakeScale(scale, scale);
    self.iconView.image = [theme iconNamed:self.icon size:22 filled:highlighted];
    self.iconView.tintColor = highlighted ? [theme color:BNColorRoleAccent] : [theme color:BNColorRoleTextSecondary];
}

- (void)pressed {
    if ([BNTheme sharedTheme].reduceMotion) return;
    [UIView animateWithDuration:BNMotionPress delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.iconView.transform = CGAffineTransformMakeScale(0.9, 0.9);
        self.alpha = 0.78;
    } completion:nil];
}

- (void)released {
    [UIView animateWithDuration:BNMotionRelease delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.iconView.transform = CGAffineTransformIdentity;
        self.alpha = 1;
    } completion:nil];
}

@end

#pragma mark - Dock

@interface BNLiquidLensSheenView : UIView
@property (nonatomic, readonly) CAGradientLayer *gradientLayer;
@end

@implementation BNLiquidLensSheenView

+ (Class)layerClass {
    return [CAGradientLayer class];
}

- (CAGradientLayer *)gradientLayer {
    return (CAGradientLayer *)self.layer;
}

@end

#if BN_AUTOMATION
static BOOL BNLayerTreeHasAnimations(CALayer * _Nullable layer) {
    if (!layer) return NO;
    if (layer.animationKeys.count > 0) return YES;
    for (CALayer *sublayer in layer.sublayers) {
        if (BNLayerTreeHasAnimations(sublayer)) return YES;
    }
    return NO;
}
#endif

@interface BNDockView (ChromeContainerHost)
- (void)chromeContainerDidLayoutSubviews;
@end

@interface BNDockChromeContainerView : UIView
@property (nonatomic, weak, nullable) BNDockView *ownerDock;
@end

@implementation BNDockChromeContainerView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.clipsToBounds = YES;
    self.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusDock];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.clipsToBounds = YES;
    [self.ownerDock chromeContainerDidLayoutSubviews];
}

@end

@interface BNDockView () <UIGestureRecognizerDelegate>
@property (nonatomic, assign, readwrite, getter=isScrubbing) BOOL scrubbing;
@property (nonatomic, strong) BNDockChromeContainerView *chromeContainer;
@property (nonatomic, strong, nullable) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIView *tintOverlayView;
@property (nonatomic, copy, nullable) NSArray<NSLayoutConstraint *> *tintOverlayConstraints;
@property (nonatomic, strong) UIView *liquidLensView;
@property (nonatomic, strong) BNLiquidLensSheenView *liquidLensSheenView;
@property (nonatomic, copy, nullable) NSString *lastLoggedDockMetricsKey;
@property (nonatomic, strong) UIView *statusSlot;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UIView *batteryRow;
@property (nonatomic, strong) UIView *batteryOutline;
@property (nonatomic, strong) UIView *batteryNub;
@property (nonatomic, strong) UIView *batteryFill;
@property (nonatomic, strong) NSLayoutConstraint *batteryFillWidth;
@property (nonatomic, strong) UILabel *batteryLabel;
@property (nonatomic, strong) UILabel *batteryFillLabel;
@property (nonatomic, strong) UIView *topDividerSlot;
@property (nonatomic, strong) UIView *statusDivider;
@property (nonatomic, strong, nullable) NSTimer *minuteTimer;
@property (nonatomic, assign) NSInteger lastBatteryPct;
@property (nonatomic, assign) BOOL lastBatteryCharging;
@property (nonatomic, assign) BOOL hasBatterySample;
#if BN_AUTOMATION
@property (nonatomic, assign) double qaLastApplyThemeMs;
@property (nonatomic, assign) double qaLastChromeMs;
@property (nonatomic, assign) double qaLastStatusMs;
@property (nonatomic, assign) double qaLastItemsMs;
#endif

@property (nonatomic, strong) UIView *capsuleGripSlot;
@property (nonatomic, strong) UIView *capsuleGripBar;
@property (nonatomic, strong) UIView *edgePeekBar;
@property (nonatomic, strong) NSLayoutConstraint *edgePeekLeftPin;
@property (nonatomic, strong) NSLayoutConstraint *edgePeekRightPin;
@property (nonatomic, strong) NSArray<BNDockItemView *> *items;
@property (nonatomic, strong) UIView *dividerSlot;
@property (nonatomic, strong) UIView *divider;
@property (nonatomic, strong) UIView *themeWrapper;
@property (nonatomic, strong) BNIconButton *themeButton;
@property (nonatomic, strong) UIStackView *stack;
@property (nonatomic, strong) UIView *selectionIndicator;
@property (nonatomic, strong, nullable) BNDockItemView *indicatorItem;
@property (nonatomic, strong, nullable) NSArray<NSLayoutConstraint *> *indicatorConstraints;
@property (nonatomic, strong, nullable) NSLayoutConstraint *indicatorLeading;
@property (nonatomic, strong, nullable) NSLayoutConstraint *indicatorTrailing;
@property (nonatomic, strong, nullable) NSLayoutConstraint *indicatorTop;
@property (nonatomic, strong, nullable) NSLayoutConstraint *indicatorBottom;
@property (nonatomic, assign) BOOL indicatorIsCapsule;

@property (nonatomic, assign) NSUInteger capsuleTransitionToken;
@property (nonatomic, assign) BOOL inCapsuleCollapseSequence;
@property (nonatomic, copy, nullable) NSString *lastTappedSection;
@property (nonatomic, assign) CFTimeInterval lastTapTimestamp;
@property (nonatomic, assign) BOOL lastTapWasAlreadySelected;
@property (nonatomic, copy, nullable) NSArray<UIView *> *pendingHideViews;
@property (nonatomic, copy, nullable) NSArray<NSLayoutConstraint *> *temporaryCollapseConstraints;

@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *verticalModeConstraints;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *capsuleModeConstraints;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *horizontalCapsuleModeConstraints;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *horizontalModeConstraints;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *bottomWideExtrasConstraints;
@property (nonatomic, strong) NSLayoutConstraint *bottomStackLeading;
@property (nonatomic, strong) NSLayoutConstraint *bottomStackTrailing;
@property (nonatomic, strong) NSLayoutConstraint *bottomThemeWidth;

@property (nonatomic, assign) BOOL hasAppliedLayoutMode;
@property (nonatomic, assign, readwrite) NSInteger appliedBottomDensity; // -1 unset, 0 compact (<500), 1 wide (>=500)
@property (nonatomic, assign) NSInteger appliedBlurDark;
@property (nonatomic, assign) BOOL reduceTransparencyEnabled;
@property (nonatomic, assign) BOOL hasPlacedIndicator;
@property (nonatomic, assign) CGSize lastShadowBoundsSize;
@property (nonatomic, assign) CGFloat lastShadowCornerRadius;
@property (nonatomic, strong) UILongPressGestureRecognizer *dragLongPress;
@property (nonatomic, strong) UILongPressGestureRecognizer *edgeQuickScrubLongPress;
@property (nonatomic, strong) UISwipeGestureRecognizer *swipeDownGesture;
@property (nonatomic, strong) UISwipeGestureRecognizer *swipeUpGesture;
@property (nonatomic, strong) UISwipeGestureRecognizer *swipeLeftGesture;
@property (nonatomic, strong) UISwipeGestureRecognizer *swipeRightGesture;
@property (nonatomic, strong) UITapGestureRecognizer *edgePeekTapGesture;
@property (nonatomic, assign) BOOL scrubRestoresCapsule;
@property (nonatomic, assign) BOOL scrubRestoresExpanded;
@property (nonatomic, assign) CGFloat lastScrubFingerY;
@property (nonatomic, assign) CGFloat lastScrubLensCenterY;
@property (nonatomic, assign) BOOL scrubVisualActive;
@property (nonatomic, weak, nullable) UIView *hoveredScrubTarget;
@property (nonatomic, assign) NSUInteger scrubSessionToken;
- (BOOL)allowsDragLongPressForTouchView:(nullable UIView *)touchView;
- (void)syncDeferredBlurEffect;
@end

@implementation BNDockView

- (instancetype)initWithSections:(NSArray<NSDictionary<NSString *, NSString *> *> *)sections {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _expanded = YES;
    _layoutMode = BNDockLayoutModeLeftRail;
    _selectedSection = @"home";
    _appliedBottomDensity = -1;
    _appliedBlurDark = -1;
    _reduceTransparencyEnabled = UIAccessibilityIsReduceTransparencyEnabled();

    BNTheme *theme = [BNTheme sharedTheme];
    self.backgroundColor = UIColor.clearColor;
    self.clipsToBounds = NO;
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowOpacity = 0.10;
    self.layer.shadowRadius = 10;
    self.layer.shadowOffset = CGSizeMake(0, 5);

    _chromeContainer = [BNDockChromeContainerView new];
    _chromeContainer.translatesAutoresizingMaskIntoConstraints = NO;
    _chromeContainer.ownerDock = self;
    _chromeContainer.backgroundColor = UIColor.clearColor;
    _chromeContainer.clipsToBounds = YES;
    _chromeContainer.layer.cornerRadius = [self effectiveDockCornerRadiusForSize:CGSizeMake(60.0, 400.0)];
    _chromeContainer.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    [self addSubview:_chromeContainer];

    _tintOverlayView = [UIView new];
    _tintOverlayView.translatesAutoresizingMaskIntoConstraints = NO;
    _tintOverlayView.userInteractionEnabled = NO;

    _liquidLensView = [UIView new];
    _liquidLensView.userInteractionEnabled = NO;
    _liquidLensView.hidden = YES;
    _liquidLensView.clipsToBounds = NO;
    _liquidLensView.layer.cornerRadius = [theme radius:BNRadiusSurface];
    _liquidLensView.layer.borderWidth = 1.0;
    _liquidLensView.layer.shadowColor = UIColor.blackColor.CGColor;
    _liquidLensView.layer.shadowOpacity = 0.16;
    _liquidLensView.layer.shadowRadius = 8.0;
    _liquidLensView.layer.shadowOffset = CGSizeMake(0.0, 3.0);

    _liquidLensSheenView = [BNLiquidLensSheenView new];
    _liquidLensSheenView.userInteractionEnabled = NO;
    _liquidLensSheenView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _liquidLensSheenView.clipsToBounds = YES;
    _liquidLensSheenView.layer.cornerRadius = [theme radius:BNRadiusSurface];
    _liquidLensSheenView.layer.masksToBounds = YES;
    _liquidLensSheenView.gradientLayer.startPoint = CGPointMake(0.5, 0.0);
    _liquidLensSheenView.gradientLayer.endPoint = CGPointMake(0.5, 1.0);
    [_liquidLensView addSubview:_liquidLensSheenView];
    [_chromeContainer addSubview:_liquidLensView];

    _selectionIndicator = [UIView new];
    _selectionIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    _selectionIndicator.userInteractionEnabled = NO;
    _selectionIndicator.hidden = YES;
    _selectionIndicator.layer.cornerRadius = [theme radius:BNRadiusSurface];
    [_chromeContainer addSubview:_selectionIndicator];

    _stack = [[UIStackView alloc] initWithFrame:CGRectZero];
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    _stack.clipsToBounds = YES;
    _stack.axis = UILayoutConstraintAxisVertical;
    _stack.alignment = UIStackViewAlignmentFill;
    _stack.distribution = UIStackViewDistributionFill;
    _stack.spacing = 2;
    [_chromeContainer addSubview:_stack];

    _capsuleGripSlot = [UIView new];
    _capsuleGripSlot.translatesAutoresizingMaskIntoConstraints = NO;
    _capsuleGripSlot.userInteractionEnabled = NO;
    _capsuleGripSlot.clipsToBounds = YES;
    _capsuleGripSlot.hidden = YES;

    _capsuleGripBar = [UIView new];
    _capsuleGripBar.translatesAutoresizingMaskIntoConstraints = NO;
    _capsuleGripBar.userInteractionEnabled = NO;
    _capsuleGripBar.layer.cornerRadius = [theme radius:BNRadiusMicro];
    [_capsuleGripSlot addSubview:_capsuleGripBar];
    [_stack addArrangedSubview:_capsuleGripSlot];

    _edgePeekBar = [UIView new];
    _edgePeekBar.translatesAutoresizingMaskIntoConstraints = NO;
    _edgePeekBar.userInteractionEnabled = NO;
    _edgePeekBar.layer.cornerRadius = [theme radius:BNRadiusMicro];
    _edgePeekBar.hidden = YES;
    [_chromeContainer addSubview:_edgePeekBar];

    _statusSlot = [self buildStatusWidget];
    [_stack addArrangedSubview:_statusSlot];

    _topDividerSlot = [UIView new];
    _topDividerSlot.translatesAutoresizingMaskIntoConstraints = NO;
    _topDividerSlot.userInteractionEnabled = NO;
    _topDividerSlot.clipsToBounds = YES;
    _statusDivider = [UIView new];
    _statusDivider.translatesAutoresizingMaskIntoConstraints = NO;
    [_topDividerSlot addSubview:_statusDivider];
    [_stack addArrangedSubview:_topDividerSlot];

    NSMutableArray<BNDockItemView *> *items = [NSMutableArray array];
    for (NSDictionary<NSString *, NSString *> *spec in sections) {
        BNDockItemView *item = [[BNDockItemView alloc] initWithSection:spec[@"id"] title:spec[@"title"] icon:spec[@"icon"]];
        [item addTarget:self action:@selector(itemTapped:) forControlEvents:UIControlEventTouchUpInside];
        [items addObject:item];
        [_stack addArrangedSubview:item];
    }
    _items = items.copy;

    _dividerSlot = [UIView new];
    _dividerSlot.translatesAutoresizingMaskIntoConstraints = NO;
    _dividerSlot.userInteractionEnabled = NO;
    _dividerSlot.clipsToBounds = YES;
    _divider = [UIView new];
    _divider.translatesAutoresizingMaskIntoConstraints = NO;
    [_dividerSlot addSubview:_divider];
    [_stack addArrangedSubview:_dividerSlot];

    _themeButton = [[BNIconButton alloc] initWithIcon:@"moon" size:BNIconSizeRegular];
    [_themeButton addTarget:self action:@selector(themeTapped) forControlEvents:UIControlEventTouchUpInside];
    _themeButton.accessibilityLabel = @"切换深浅主题";
    _themeWrapper = [self wrapperForButton:_themeButton];
    _themeWrapper.clipsToBounds = YES;
    [_stack addArrangedSubview:_themeWrapper];

    _edgePeekLeftPin = [_edgePeekBar.leadingAnchor constraintEqualToAnchor:_chromeContainer.leadingAnchor constant:6.0];
    _edgePeekRightPin = [_edgePeekBar.trailingAnchor constraintEqualToAnchor:_chromeContainer.trailingAnchor constant:-6.0];

    CGFloat hairline = 1.0 / [UIScreen mainScreen].scale;
    [NSLayoutConstraint activateConstraints:@[
        [_chromeContainer.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_chromeContainer.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_chromeContainer.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_chromeContainer.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],

        [_statusDivider.centerXAnchor constraintEqualToAnchor:_topDividerSlot.centerXAnchor],
        [_statusDivider.centerYAnchor constraintEqualToAnchor:_topDividerSlot.centerYAnchor],
        [_divider.centerXAnchor constraintEqualToAnchor:_dividerSlot.centerXAnchor],
        [_divider.centerYAnchor constraintEqualToAnchor:_dividerSlot.centerYAnchor],
        [_capsuleGripBar.centerXAnchor constraintEqualToAnchor:_capsuleGripSlot.centerXAnchor],
        [_capsuleGripBar.centerYAnchor constraintEqualToAnchor:_capsuleGripSlot.centerYAnchor],

        [_edgePeekBar.centerYAnchor constraintEqualToAnchor:_chromeContainer.centerYAnchor],
        [_edgePeekBar.widthAnchor constraintEqualToConstant:BNSpace4],
        [_edgePeekBar.heightAnchor constraintEqualToConstant:36.0],
    ]];

    NSLayoutConstraint * (^stackPri)(NSLayoutConstraint *) = ^NSLayoutConstraint *(NSLayoutConstraint *c) {
        c.priority = UILayoutPriorityRequired - 1;
        return c;
    };

    NSMutableArray<NSLayoutConstraint *> *vertical = [NSMutableArray arrayWithArray:@[
        [_stack.topAnchor constraintEqualToAnchor:_chromeContainer.topAnchor constant:10],
        [_stack.leadingAnchor constraintEqualToAnchor:_chromeContainer.leadingAnchor constant:BNSpace4],
        [_stack.trailingAnchor constraintEqualToAnchor:_chromeContainer.trailingAnchor constant:-BNSpace4],
        [_stack.bottomAnchor constraintEqualToAnchor:_chromeContainer.bottomAnchor constant:-10],

        stackPri([_statusSlot.heightAnchor constraintEqualToConstant:40]),
        stackPri([_topDividerSlot.heightAnchor constraintEqualToConstant:9]),
        [_statusDivider.widthAnchor constraintEqualToConstant:BNSpace24],
        [_statusDivider.heightAnchor constraintEqualToConstant:1],

        stackPri([_dividerSlot.heightAnchor constraintEqualToConstant:13]),
        [_divider.widthAnchor constraintEqualToConstant:BNSpace24],
        [_divider.heightAnchor constraintEqualToConstant:1],

        stackPri([_themeWrapper.heightAnchor constraintEqualToConstant:BNTouchTargetMin]),
    ]];
    for (BNDockItemView *item in _items) {
        [vertical addObject:stackPri([item.heightAnchor constraintEqualToConstant:52])];
    }
    _verticalModeConstraints = vertical.copy;

    NSMutableArray<NSLayoutConstraint *> *capsule = [NSMutableArray arrayWithArray:@[
        [_stack.topAnchor constraintEqualToAnchor:_chromeContainer.topAnchor constant:BNSpace8],
        [_stack.leadingAnchor constraintEqualToAnchor:_chromeContainer.leadingAnchor constant:BNSpace4],
        [_stack.trailingAnchor constraintEqualToAnchor:_chromeContainer.trailingAnchor constant:-BNSpace4],
        [_stack.bottomAnchor constraintEqualToAnchor:_chromeContainer.bottomAnchor constant:-BNSpace8],
        stackPri([_capsuleGripSlot.heightAnchor constraintEqualToConstant:BNSpace16]),
        [_capsuleGripBar.widthAnchor constraintEqualToConstant:BNSpace20],
        [_capsuleGripBar.heightAnchor constraintEqualToConstant:3],
    ]];
    for (BNDockItemView *item in _items) {
        if (![item.section isEqualToString:@"me"]) {
            [capsule addObject:stackPri([item.heightAnchor constraintEqualToConstant:BNTouchTargetMin])];
        }
    }
    _capsuleModeConstraints = capsule.copy;

    NSMutableArray<NSLayoutConstraint *> *hCapsule = [NSMutableArray arrayWithArray:@[
        [_stack.topAnchor constraintEqualToAnchor:_chromeContainer.topAnchor constant:5],
        [_stack.bottomAnchor constraintEqualToAnchor:_chromeContainer.bottomAnchor constant:-5],
        [_stack.leadingAnchor constraintEqualToAnchor:_chromeContainer.leadingAnchor constant:5],
        [_stack.trailingAnchor constraintEqualToAnchor:_chromeContainer.trailingAnchor constant:-5],
    ]];
    BNDockItemView *firstCapsuleItem = nil;
    for (BNDockItemView *item in _items) {
        if ([item.section isEqualToString:@"me"]) continue;
        if (!firstCapsuleItem) {
            firstCapsuleItem = item;
        } else {
            [hCapsule addObject:stackPri([item.widthAnchor constraintEqualToAnchor:firstCapsuleItem.widthAnchor])];
        }
    }
    _horizontalCapsuleModeConstraints = hCapsule.copy;

    _bottomStackLeading = [_stack.leadingAnchor constraintEqualToAnchor:_chromeContainer.leadingAnchor constant:10];
    _bottomStackTrailing = [_stack.trailingAnchor constraintEqualToAnchor:_chromeContainer.trailingAnchor constant:-10];
    _bottomThemeWidth = stackPri([_themeWrapper.widthAnchor constraintEqualToConstant:46]);
    NSMutableArray<NSLayoutConstraint *> *horizontal = [NSMutableArray arrayWithArray:@[
        [_stack.topAnchor constraintEqualToAnchor:_chromeContainer.topAnchor constant:BNSpace4],
        [_stack.bottomAnchor constraintEqualToAnchor:_chromeContainer.bottomAnchor constant:-BNSpace4],
        _bottomStackLeading,
        _bottomStackTrailing,
        _bottomThemeWidth,

        [_statusDivider.widthAnchor constraintEqualToConstant:hairline],
        [_statusDivider.heightAnchor constraintEqualToConstant:BNSpace24],
        [_divider.widthAnchor constraintEqualToConstant:hairline],
        [_divider.heightAnchor constraintEqualToConstant:BNSpace24],
    ]];
    if (_items.count > 1) {
        BNDockItemView *first = _items.firstObject;
        for (NSUInteger i = 1; i < _items.count; i++) {
            [horizontal addObject:stackPri([_items[i].widthAnchor constraintEqualToAnchor:first.widthAnchor])];
        }
    }
    _horizontalModeConstraints = horizontal.copy;

    _bottomWideExtrasConstraints = @[
        stackPri([_statusSlot.widthAnchor constraintEqualToConstant:62]),
        stackPri([_topDividerSlot.widthAnchor constraintEqualToConstant:9]),
        stackPri([_dividerSlot.widthAnchor constraintEqualToConstant:9]),
    ];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleReduceTransparencyChanged)
                                                 name:UIAccessibilityReduceTransparencyStatusDidChangeNotification
                                               object:nil];

    // Pre-warm both theme toggle icons so Toggle #1 never pays vector rasterization + bundle lookup cost.
    [[BNTheme sharedTheme] iconNamed:@"sun" size:BNIconSizeRegular filled:NO];
    [[BNTheme sharedTheme] iconNamed:@"moon" size:BNIconSizeRegular filled:NO];

    [self setLayoutMode:BNDockLayoutModeLeftRail];
    [self startStatusMonitoring];
    [self applyTheme];
    [self updateStatusTimeAndBattery];

    _dragLongPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleDragLongPress:)];
    _dragLongPress.minimumPressDuration = 0.28;
    _dragLongPress.allowableMovement = 14.0;
    _dragLongPress.delaysTouchesBegan = NO;
    _dragLongPress.cancelsTouchesInView = YES;
    _dragLongPress.delegate = self;
    [self addGestureRecognizer:_dragLongPress];

    _swipeDownGesture = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(handleCapsuleSwipe:)];
    _swipeDownGesture.direction = UISwipeGestureRecognizerDirectionDown;
    _swipeDownGesture.delaysTouchesBegan = NO;
    _swipeDownGesture.delaysTouchesEnded = NO;
    _swipeDownGesture.cancelsTouchesInView = YES;
    _swipeDownGesture.delegate = self;
    [self addGestureRecognizer:_swipeDownGesture];

    _swipeUpGesture = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(handleCapsuleSwipe:)];
    _swipeUpGesture.direction = UISwipeGestureRecognizerDirectionUp;
    _swipeUpGesture.delaysTouchesBegan = NO;
    _swipeUpGesture.delaysTouchesEnded = NO;
    _swipeUpGesture.cancelsTouchesInView = YES;
    _swipeUpGesture.delegate = self;
    [self addGestureRecognizer:_swipeUpGesture];

    _swipeLeftGesture = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(handleCapsuleSwipe:)];
    _swipeLeftGesture.direction = UISwipeGestureRecognizerDirectionLeft;
    _swipeLeftGesture.delaysTouchesBegan = NO;
    _swipeLeftGesture.delaysTouchesEnded = NO;
    _swipeLeftGesture.cancelsTouchesInView = YES;
    _swipeLeftGesture.delegate = self;
    [self addGestureRecognizer:_swipeLeftGesture];

    _swipeRightGesture = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(handleCapsuleSwipe:)];
    _swipeRightGesture.direction = UISwipeGestureRecognizerDirectionRight;
    _swipeRightGesture.delaysTouchesBegan = NO;
    _swipeRightGesture.delaysTouchesEnded = NO;
    _swipeRightGesture.cancelsTouchesInView = YES;
    _swipeRightGesture.delegate = self;
    [self addGestureRecognizer:_swipeRightGesture];

    _edgePeekTapGesture = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleEdgePeekTap:)];
    _edgePeekTapGesture.delegate = self;
    [self addGestureRecognizer:_edgePeekTapGesture];

    _edgeQuickScrubLongPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleEdgeQuickScrub:)];
    _edgeQuickScrubLongPress.minimumPressDuration = 0.22;
    _edgeQuickScrubLongPress.allowableMovement = 14.0;
    _edgeQuickScrubLongPress.cancelsTouchesInView = YES;
    _edgeQuickScrubLongPress.delegate = self;
    [self addGestureRecognizer:_edgeQuickScrubLongPress];

    [_edgePeekTapGesture requireGestureRecognizerToFail:_edgeQuickScrubLongPress];
    return self;
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(syncDeferredBlurEffect) object:nil];
    [self.minuteTimer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UIView *)buildStatusWidget {
    UIView *slot = [UIView new];
    slot.translatesAutoresizingMaskIntoConstraints = NO;
    slot.userInteractionEnabled = NO;
    slot.clipsToBounds = YES;

    UIView *content = [UIView new];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [slot addSubview:content];

    BNTheme *theme = [BNTheme sharedTheme];
    _timeLabel = [UILabel new];
    _timeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _timeLabel.font = [theme monospacedFont:BNTextRoleCommentName];
    _timeLabel.textAlignment = NSTextAlignmentCenter;
    [content addSubview:_timeLabel];

    _batteryRow = [UIView new];
    _batteryRow.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:_batteryRow];

    _batteryOutline = [UIView new];
    _batteryOutline.translatesAutoresizingMaskIntoConstraints = NO;
    _batteryOutline.layer.cornerRadius = [theme radius:BNRadiusMicro];
    _batteryOutline.layer.borderWidth = 1.0;
    _batteryOutline.clipsToBounds = YES;
    [_batteryRow addSubview:_batteryOutline];

    _batteryFill = [UIView new];
    _batteryFill.translatesAutoresizingMaskIntoConstraints = NO;
    _batteryFill.layer.cornerRadius = [theme radius:BNRadiusMicro] * 0.6;
    _batteryFill.clipsToBounds = YES;
    [_batteryOutline addSubview:_batteryFill];

    _batteryLabel = [UILabel new];
    _batteryLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _batteryLabel.font = [theme monospacedFont:BNTextRoleBadge];
    _batteryLabel.textAlignment = NSTextAlignmentCenter;
    [_batteryOutline addSubview:_batteryLabel];

    _batteryFillLabel = [UILabel new];
    _batteryFillLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _batteryFillLabel.font = [theme monospacedFont:BNTextRoleBadge];
    _batteryFillLabel.textAlignment = NSTextAlignmentCenter;
    [_batteryFill addSubview:_batteryFillLabel];

    _batteryNub = [UIView new];
    _batteryNub.translatesAutoresizingMaskIntoConstraints = NO;
    _batteryNub.layer.cornerRadius = [theme radius:BNRadiusMicro] * 0.25;
    [_batteryRow addSubview:_batteryNub];

    // Keep the unfilled base label behind the clipped fill bar so the filled half renders inverse-colored digits.
    [_batteryOutline insertSubview:_batteryLabel belowSubview:_batteryFill];

    _batteryFillWidth = [_batteryFill.widthAnchor constraintEqualToConstant:0];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:slot.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:slot.trailingAnchor],
        [content.centerYAnchor constraintEqualToAnchor:slot.centerYAnchor],
        [content.heightAnchor constraintEqualToConstant:38],

        [_timeLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:1],
        [_timeLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [_timeLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [_timeLabel.heightAnchor constraintEqualToConstant:17],

        [_batteryRow.topAnchor constraintEqualToAnchor:_timeLabel.bottomAnchor constant:3],
        [_batteryRow.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [_batteryRow.heightAnchor constraintEqualToConstant:16],

        [_batteryOutline.leadingAnchor constraintEqualToAnchor:_batteryRow.leadingAnchor],
        [_batteryOutline.centerYAnchor constraintEqualToAnchor:_batteryRow.centerYAnchor],
        [_batteryOutline.widthAnchor constraintEqualToConstant:36],
        [_batteryOutline.heightAnchor constraintEqualToConstant:16],

        [_batteryFill.leadingAnchor constraintEqualToAnchor:_batteryOutline.leadingAnchor constant:1.5],
        [_batteryFill.topAnchor constraintEqualToAnchor:_batteryOutline.topAnchor constant:1.5],
        [_batteryFill.bottomAnchor constraintEqualToAnchor:_batteryOutline.bottomAnchor constant:-1.5],
        _batteryFillWidth,

        [_batteryLabel.centerXAnchor constraintEqualToAnchor:_batteryOutline.centerXAnchor],
        [_batteryLabel.centerYAnchor constraintEqualToAnchor:_batteryOutline.centerYAnchor],
        [_batteryFillLabel.centerXAnchor constraintEqualToAnchor:_batteryLabel.centerXAnchor],
        [_batteryFillLabel.centerYAnchor constraintEqualToAnchor:_batteryLabel.centerYAnchor],

        [_batteryNub.leadingAnchor constraintEqualToAnchor:_batteryOutline.trailingAnchor constant:1],
        [_batteryNub.trailingAnchor constraintEqualToAnchor:_batteryRow.trailingAnchor],
        [_batteryNub.centerYAnchor constraintEqualToAnchor:_batteryOutline.centerYAnchor],
        [_batteryNub.widthAnchor constraintEqualToConstant:2],
        [_batteryNub.heightAnchor constraintEqualToConstant:6],
    ]];
    return slot;
}

- (void)startStatusMonitoring {
    UIDevice *device = [UIDevice currentDevice];
    device.batteryMonitoringEnabled = YES;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(updateStatusTimeAndBattery) name:UIDeviceBatteryLevelDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(updateStatusTimeAndBattery) name:UIDeviceBatteryStateDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(significantTimeChanged:) name:UIApplicationSignificantTimeChangeNotification object:nil];
    [nc addObserver:self selector:@selector(appWillEnterForeground:) name:UIApplicationWillEnterForegroundNotification object:nil];
    [nc addObserver:self selector:@selector(appDidEnterBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [self scheduleNextMinuteTimer];
}

- (void)significantTimeChanged:(NSNotification *)note {
    [self updateStatusTimeAndBattery];
    [self scheduleNextMinuteTimer];
}

- (void)appWillEnterForeground:(NSNotification *)note {
    [self updateStatusTimeAndBattery];
    [self scheduleNextMinuteTimer];
}

- (void)appDidEnterBackground:(NSNotification *)note {
    [self.minuteTimer invalidate];
    self.minuteTimer = nil;
}

- (void)scheduleNextMinuteTimer {
    [self.minuteTimer invalidate];
    self.minuteTimer = nil;
    NSCalendar *calendar = [NSCalendar currentCalendar];
    NSInteger sec = [calendar component:NSCalendarUnitSecond fromDate:[NSDate date]];
    NSTimeInterval delay = MAX(1.0, (NSTimeInterval)(60 - sec) + 0.05);
    __weak typeof(self) weakSelf = self;
    self.minuteTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self updateStatusTimeAndBattery];
        [self scheduleNextMinuteTimer];
    }];
}

- (void)applyStatusThemeColors {
    BNTheme *theme = [BNTheme sharedTheme];
    if (!self.hasBatterySample || self.lastBatteryPct < 0) {
        self.batteryFill.backgroundColor = [theme color:BNColorRoleTextTertiary];
        self.batteryLabel.textColor = [theme color:BNColorRoleTextTertiary];
        self.batteryOutline.backgroundColor = [[theme color:BNColorRoleTextTertiary] colorWithAlphaComponent:(theme.isDark ? 0.22 : 0.16)];
        self.batteryOutline.layer.borderColor = [[[theme color:BNColorRoleTextTertiary] colorWithAlphaComponent:0.6] CGColor];
        self.batteryNub.backgroundColor = [[theme color:BNColorRoleTextTertiary] colorWithAlphaComponent:0.6];
        return;
    }
    NSInteger pct = self.lastBatteryPct;
    BOOL charging = self.lastBatteryCharging;
    UIColor *fillColor = charging
        ? [theme color:BNColorRoleSuccess]
        : (pct <= 20 ? [theme color:BNColorRoleDanger] : [theme color:BNColorRoleTextPrimary]);
    UIColor *borderColor = charging
        ? [[theme color:BNColorRoleSuccess] colorWithAlphaComponent:0.85]
        : (pct <= 20
            ? [[theme color:BNColorRoleDanger] colorWithAlphaComponent:0.85]
            : [[theme color:BNColorRoleTextSecondary] colorWithAlphaComponent:(theme.isDark ? 0.55 : 0.45)]);
    self.batteryOutline.backgroundColor = [[theme color:BNColorRoleTextTertiary] colorWithAlphaComponent:(theme.isDark ? 0.22 : 0.16)];
    self.batteryOutline.layer.borderColor = borderColor.CGColor;
    self.batteryNub.backgroundColor = borderColor;
    self.batteryFill.backgroundColor = fillColor;
    self.batteryLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.batteryFillLabel.textColor = theme.isDark
        ? [theme color:BNColorRoleBackground]
        : [theme color:BNColorRoleOnAccent];
}

- (void)updateStatusTimeAndBattery {
    static NSDateFormatter *timeFormatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        timeFormatter = [NSDateFormatter new];
        timeFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        timeFormatter.dateFormat = @"HH:mm";
    });
    @synchronized (timeFormatter) {
        self.timeLabel.text = [timeFormatter stringFromDate:[NSDate date]];
    }

    UIDevice *device = [UIDevice currentDevice];
    float level = device.batteryLevel;
    UIDeviceBatteryState state = device.batteryState;
    BOOL charging = (state == UIDeviceBatteryStateCharging || state == UIDeviceBatteryStateFull);

    self.hasBatterySample = YES;
    if (level < 0) {
        self.lastBatteryPct = -1;
        self.lastBatteryCharging = NO;
        self.batteryLabel.text = @"--";
        self.batteryFillLabel.text = @"--";
        if (fabs(self.batteryFillWidth.constant - 0.0) > 0.5) {
            self.batteryFillWidth.constant = 0;
        }
        [self applyStatusThemeColors];
        return;
    }

    NSInteger pct = (NSInteger)llroundf(MAX(0.0f, MIN(1.0f, level)) * 100.0f);
    self.lastBatteryPct = pct;
    self.lastBatteryCharging = charging;
    NSString *pctText = [NSString stringWithFormat:@"%ld", (long)pct];
    self.batteryLabel.text = pctText;
    self.batteryFillLabel.text = pctText;
    CGFloat fillWidth = (pct <= 0) ? 0.0 : MAX(2.0, round(33.0 * MAX(0.0f, MIN(1.0f, level))));
    if (fabs(self.batteryFillWidth.constant - fillWidth) > 0.5) {
        self.batteryFillWidth.constant = fillWidth;
    }
    [self applyStatusThemeColors];
    self.batteryRow.accessibilityLabel = [NSString stringWithFormat:@"电量 %ld%%%@", (long)pct, charging ? @"，充电中" : @""];
}

- (UIView *)wrapperForButton:(UIView *)button {
    UIView *wrapper = [UIView new];
    wrapper.translatesAutoresizingMaskIntoConstraints = NO;
    [wrapper addSubview:button];
    [NSLayoutConstraint activateConstraints:@[
        [button.centerXAnchor constraintEqualToAnchor:wrapper.centerXAnchor],
        [button.centerYAnchor constraintEqualToAnchor:wrapper.centerYAnchor],
    ]];
    return wrapper;
}

- (void)setLayoutMode:(BNDockLayoutMode)layoutMode {
    if (_layoutMode == layoutMode && self.hasAppliedLayoutMode) return;
    _layoutMode = layoutMode;
    self.hasAppliedLayoutMode = YES;
    [self applyDockArrangementForCurrentState];
}

- (void)applyLayoutMode:(BNDockLayoutMode)layoutMode capsuleModeForAnimation:(BOOL)capsuleMode {
    BOOL modeChanged = (_layoutMode != layoutMode);
    BOOL capsuleChanged = (_capsuleMode != capsuleMode);
    if (!modeChanged && !capsuleChanged && self.hasAppliedLayoutMode) return;
    _layoutMode = layoutMode;
    _capsuleMode = capsuleMode;
    self.hasAppliedLayoutMode = YES;
    [self applyDockArrangementForCurrentState];
}

- (void)setCapsuleMode:(BOOL)capsuleMode {
    [self setCapsuleMode:capsuleMode animated:NO];
}

- (void)setCapsuleMode:(BOOL)capsuleMode animated:(BOOL)animated {
    if (_capsuleMode == capsuleMode && self.hasAppliedLayoutMode) return;
    BOOL shouldAnimate = (animated && ![BNTheme sharedTheme].reduceMotion && self.window != nil);
    if (shouldAnimate) {
        self.animatingLayoutTransition = YES;
        [self prepareCapsuleTransitionTo:capsuleMode];
        _capsuleMode = capsuleMode;
        self.hasAppliedLayoutMode = YES;
        NSUInteger token = self.capsuleTransitionToken;
        NSTimeInterval duration = BNAutomationFlag(@"BN_DOCK_SLOW") ? 1.6 : 0.26;
        [UIView animateWithDuration:duration
                              delay:0
             usingSpringWithDamping:1.0
              initialSpringVelocity:0.0
                            options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            [self applyDockArrangementForCurrentState];
            [self layoutIfNeeded];
        } completion:^(BOOL finished) {
            (void)finished;
            if (self.capsuleTransitionToken == token) {
                [self finishCapsuleTransition];
            }
        }];
    } else {
        [UIView performWithoutAnimation:^{
            self.animatingLayoutTransition = NO;
            self.inCapsuleCollapseSequence = NO;
            self.pendingHideViews = nil;
            [self clearTemporaryCapsuleConstraints];
            _capsuleMode = capsuleMode;
            self.hasAppliedLayoutMode = YES;
            [self applyDockArrangementForCurrentState];
            [self placeIndicatorOnSelectedItemAnimated:NO force:YES layoutNow:NO];
        }];
    }
}

- (void)applyCapsuleStateForAnimation:(BOOL)capsuleMode {
    if (_capsuleMode == capsuleMode && self.hasAppliedLayoutMode) return;
    _capsuleMode = capsuleMode;
    self.hasAppliedLayoutMode = YES;
    [self applyDockArrangementForCurrentState];
}

- (void)syncChromeBackdropAfterSizeTransition {
    [UIView performWithoutAnimation:^{
        BOOL inActiveTransition = (self.animatingLayoutTransition || self.dragging || self.scrubbing);
        if (!inActiveTransition) {
            [self.chromeContainer.layer removeAllAnimations];
            [self.selectionIndicator.layer removeAllAnimations];
            [self.layer removeAnimationForKey:@"shadowPath"];
        }
        self.chromeContainer.clipsToBounds = YES;
        if (BNDockModeIsHorizontal(self.layoutMode) && !self.capsuleMode) {
            self.appliedBottomDensity = -1;
            [self updateHorizontalDensityForWidth:[self horizontalDensityContainerWidth]];
        } else if (!BNDockModeIsHorizontal(self.layoutMode) && !self.capsuleMode) {
            BNSetStackSubviewHidden(self.statusSlot, NO);
            BNSetStackSubviewHidden(self.topDividerSlot, NO);
            BNSetStackSubviewHidden(self.dividerSlot, NO);
            self.statusSlot.alpha = 1.0;
            self.topDividerSlot.alpha = 1.0;
            self.dividerSlot.alpha = 1.0;
        }
        [self.chromeContainer setNeedsLayout];
        [self.chromeContainer layoutIfNeeded];
        if (!inActiveTransition && CGRectGetWidth(self.bounds) > 0 && CGRectGetHeight(self.bounds) > 0) {
            CGFloat dockRadius = [self effectiveDockCornerRadiusForSize:self.bounds.size];
            self.chromeContainer.layer.cornerRadius = dockRadius;
            if (self.blurView) {
                self.blurView.layer.cornerRadius = dockRadius;
            }
            [self updateShadowPathForBounds:self.bounds cornerRadius:dockRadius matchingBoundsAnimation:nil];
        }
        [self updateSelectionIndicatorCornerRadius];
    }];
}

- (NSArray<UIView *> *)viewsHiddenInCapsule:(BOOL)capsule isHorizontal:(BOOL)isHorizontal {
    NSMutableArray<UIView *> *hiddenViews = [NSMutableArray array];
    BOOL showGrip = (capsule && !isHorizontal);
    if (!showGrip && self.capsuleGripSlot) {
        [hiddenViews addObject:self.capsuleGripSlot];
    }
    BOOL compactHorizontal = (isHorizontal && !capsule && [self horizontalDensityContainerWidth] < 500.0);
    if (capsule) {
        for (BNDockItemView *item in self.items) {
            if ([item.section isEqualToString:@"me"]) {
                [hiddenViews addObject:item];
                break;
            }
        }
        if (self.themeWrapper) {
            [hiddenViews addObject:self.themeWrapper];
        }
    }
    if (capsule || compactHorizontal) {
        if (self.statusSlot) [hiddenViews addObject:self.statusSlot];
        if (self.topDividerSlot) [hiddenViews addObject:self.topDividerSlot];
        if (self.dividerSlot) [hiddenViews addObject:self.dividerSlot];
    }
    return hiddenViews.copy;
}

- (NSArray<UIView *> *)capsuleToggleableViews {
    NSMutableArray<UIView *> *views = [NSMutableArray array];
    if (self.capsuleGripSlot) [views addObject:self.capsuleGripSlot];
    if (self.statusSlot) [views addObject:self.statusSlot];
    if (self.topDividerSlot) [views addObject:self.topDividerSlot];
    if (self.dividerSlot) [views addObject:self.dividerSlot];
    for (BNDockItemView *item in self.items) {
        if ([item.section isEqualToString:@"me"]) {
            [views addObject:item];
            break;
        }
    }
    if (self.themeWrapper) [views addObject:self.themeWrapper];
    return views.copy;
}

- (void)clearTemporaryCapsuleConstraints {
    if (self.temporaryCollapseConstraints.count) {
        [NSLayoutConstraint deactivateConstraints:self.temporaryCollapseConstraints];
        self.temporaryCollapseConstraints = nil;
    }
}

- (void)prepareCapsuleTransitionTo:(BOOL)capsuleMode {
    (void)capsuleMode;
    [UIView performWithoutAnimation:^{
        self.capsuleTransitionToken++;
        self.inCapsuleCollapseSequence = YES;
        [self clearTemporaryCapsuleConstraints];
        self.pendingHideViews = nil;
    }];
}

- (void)finishCapsuleTransition {
    self.animatingLayoutTransition = NO;
    for (BNDockItemView *item in self.items) {
        [item finalizeCompactState];
    }
    if (!self.inCapsuleCollapseSequence) return;
    self.inCapsuleCollapseSequence = NO;
    self.pendingHideViews = nil;
    [self clearTemporaryCapsuleConstraints];
}

- (void)setEdgeHidden:(BOOL)edgeHidden {
    [self setEdgeHidden:edgeHidden animated:NO];
}

- (void)setEdgeHidden:(BOOL)edgeHidden animated:(BOOL)animated {
    if (_edgeHidden == edgeHidden && self.hasAppliedLayoutMode) {
        [self updateEdgeHiddenAppearance];
        return;
    }
    _edgeHidden = edgeHidden;
    if (animated && ![BNTheme sharedTheme].reduceMotion && self.window != nil) {
        [UIView animateWithDuration:0.24 delay:0 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
            [self updateEdgeHiddenAppearance];
        } completion:nil];
    } else {
        [self updateEdgeHiddenAppearance];
    }
}

- (void)updateEdgeHiddenAppearance {
    BOOL effectiveHidden = (self.edgeHidden && !BNDockModeIsHorizontal(self.layoutMode) && !self.scrubbing);
    self.stack.alpha = effectiveHidden ? 0.0 : 1.0;
    self.stack.userInteractionEnabled = (!effectiveHidden && !self.scrubbing);
    BOOL hidingTarget = (!self.indicatorItem || self.indicatorItem.hidden || [self.pendingHideViews containsObject:self.indicatorItem]);
    self.selectionIndicator.alpha = (self.scrubbing || effectiveHidden || hidingTarget) ? 0.0 : 1.0;
    self.edgePeekBar.hidden = !effectiveHidden;
    self.edgePeekBar.alpha = effectiveHidden ? 1.0 : 0.0;
    BOOL rightRail = (self.layoutMode == BNDockLayoutModeRightRail);
    self.edgePeekLeftPin.active = rightRail;
    self.edgePeekRightPin.active = !rightRail;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.edgeHidden && !BNDockModeIsHorizontal(self.layoutMode)) {
        UIEdgeInsets pad = (self.layoutMode == BNDockLayoutModeRightRail)
            ? UIEdgeInsetsMake(-8.0, -24.0, -8.0, 0.0)
            : UIEdgeInsetsMake(-8.0, 0.0, -8.0, -24.0);
        return CGRectContainsPoint(UIEdgeInsetsInsetRect(self.bounds, pad), point);
    }
    return [super pointInside:point withEvent:event];
}

- (CGFloat)effectiveDockCornerRadiusForSize:(CGSize)size {
    CGFloat dockRadius = [[BNTheme sharedTheme] radius:BNRadiusDock];
    CGFloat minDim = MIN(size.width, size.height);
    if (minDim <= 0.0 || minDim >= (dockRadius * 2.0 + 1.0)) {
        return dockRadius;
    }
    CGFloat safeMax = floor(minDim * 0.5) - 1.0;
    return MAX(0.0, MIN(dockRadius, safeMax));
}

- (CGFloat)horizontalDensityContainerWidth {
    if (self.preferredDensityContainerWidth > 0.0) {
        return self.preferredDensityContainerWidth;
    }
    CGFloat containerWidth = self.superview ? CGRectGetWidth(self.superview.bounds) : 0.0;
    if (containerWidth <= 0.0) {
        containerWidth = CGRectGetWidth([UIScreen mainScreen].bounds);
    }
    return containerWidth;
}

- (void)applyHorizontalDensityWide:(BOOL)wide updateVisibility:(BOOL)updateVisibility {
    self.appliedBottomDensity = wide ? 1 : 0;
    if (wide) {
        [NSLayoutConstraint activateConstraints:self.bottomWideExtrasConstraints];
        self.bottomThemeWidth.constant = 46.0;
        self.bottomStackLeading.constant = 10.0;
        self.bottomStackTrailing.constant = -10.0;
    } else {
        [NSLayoutConstraint deactivateConstraints:self.bottomWideExtrasConstraints];
        self.bottomThemeWidth.constant = 42.0;
        self.bottomStackLeading.constant = 12.0;
        self.bottomStackTrailing.constant = -12.0;
    }
    if (updateVisibility) {
        BNSetStackSubviewHidden(self.statusSlot, !wide);
        BNSetStackSubviewHidden(self.topDividerSlot, !wide);
        BNSetStackSubviewHidden(self.dividerSlot, !wide);
        CGFloat alpha = wide ? 1.0 : 0.0;
        self.statusSlot.alpha = alpha;
        self.topDividerSlot.alpha = alpha;
        self.dividerSlot.alpha = alpha;
    }
}

- (void)applyDockArrangementForCurrentState {
    BOOL horizontal = BNDockModeIsHorizontal(self.layoutMode);
    BOOL effectiveCapsule = self.capsuleMode;
    BOOL smoothTransition = (self.animatingLayoutTransition && self.inCapsuleCollapseSequence);
    self.appliedBottomDensity = -1;
    self.stack.axis = horizontal ? UILayoutConstraintAxisHorizontal : UILayoutConstraintAxisVertical;

    if (!smoothTransition) {
        self.inCapsuleCollapseSequence = NO;
        self.pendingHideViews = nil;
    }
    [self clearTemporaryCapsuleConstraints];

    [NSLayoutConstraint deactivateConstraints:self.verticalModeConstraints];
    [NSLayoutConstraint deactivateConstraints:self.capsuleModeConstraints];
    [NSLayoutConstraint deactivateConstraints:self.horizontalCapsuleModeConstraints];
    [NSLayoutConstraint deactivateConstraints:self.bottomWideExtrasConstraints];
    [NSLayoutConstraint deactivateConstraints:self.horizontalModeConstraints];

    if (horizontal && effectiveCapsule) {
        [NSLayoutConstraint activateConstraints:self.horizontalCapsuleModeConstraints];
    } else if (horizontal) {
        [NSLayoutConstraint activateConstraints:self.horizontalModeConstraints];
    } else if (effectiveCapsule) {
        [NSLayoutConstraint activateConstraints:self.capsuleModeConstraints];
    } else {
        [NSLayoutConstraint activateConstraints:self.verticalModeConstraints];
    }

    if (smoothTransition) {
        NSArray<UIView *> *hiddenInTarget = [self viewsHiddenInCapsule:effectiveCapsule isHorizontal:horizontal];
        NSSet<UIView *> *hiddenSet = [NSSet setWithArray:hiddenInTarget];
        CGSize stackSize = self.stack.bounds.size;
        for (UIView *view in [self capsuleToggleableViews]) {
            if ([hiddenSet containsObject:view]) {
                // Hide outgoing views immediately at transition start so UIStackView collapses
                // their space and spacing smoothly while fading quickly before border clipping.
                BNSetStackSubviewHidden(view, YES);
                if ([BNTheme sharedTheme].reduceMotion || !self.window) {
                    view.alpha = 0.0;
                } else {
                    NSTimeInterval fastFade = BNAutomationFlag(@"BN_DOCK_SLOW") ? 0.25 : 0.08;
                    [UIView animateWithDuration:fastFade
                                          delay:0.0
                                        options:UIViewAnimationOptionOverrideInheritedDuration |
                                                UIViewAnimationOptionOverrideInheritedCurve |
                                                UIViewAnimationOptionCurveEaseOut |
                                                UIViewAnimationOptionBeginFromCurrentState
                                     animations:^{
                        view.alpha = 0.0;
                    } completion:nil];
                }
            } else if (view.hidden) {
                [UIView performWithoutAnimation:^{
                    if (CGRectIsEmpty(view.frame)) {
                        BOOL leadingEnd = (view == self.capsuleGripSlot || view == self.statusSlot || view == self.topDividerSlot);
                        if (horizontal) {
                            CGFloat x = leadingEnd ? 0.0 : stackSize.width;
                            view.frame = CGRectMake(x, 0.0, 0.0, stackSize.height);
                        } else {
                            CGFloat y = leadingEnd ? 0.0 : stackSize.height;
                            view.frame = CGRectMake(0.0, y, stackSize.width, 0.0);
                        }
                    }
                    view.alpha = 0.0;
                    BNSetStackSubviewHidden(view, NO);
                }];
                view.alpha = 1.0;
            } else {
                BNSetStackSubviewHidden(view, NO);
                view.alpha = 1.0;
            }
        }
        self.pendingHideViews = nil;

        if (horizontal && !effectiveCapsule) {
            CGFloat cw = [self horizontalDensityContainerWidth];
            BOOL wide = (cw <= 0.0 || cw >= 500.0);
            [self applyHorizontalDensityWide:wide updateVisibility:NO];
        }
    } else {
        BOOL showGrip = (effectiveCapsule && !horizontal);
        BNSetStackSubviewHidden(self.capsuleGripSlot, !showGrip);
        self.capsuleGripSlot.alpha = showGrip ? 1.0 : 0.0;
        for (BNDockItemView *item in self.items) {
            BOOL isMe = [item.section isEqualToString:@"me"];
            BOOL hideItem = (effectiveCapsule && isMe);
            BNSetStackSubviewHidden(item, hideItem);
            item.alpha = hideItem ? 0.0 : 1.0;
        }
        BNSetStackSubviewHidden(self.themeWrapper, effectiveCapsule);
        self.themeWrapper.alpha = effectiveCapsule ? 0.0 : 1.0;

        if (horizontal && effectiveCapsule) {
            BNSetStackSubviewHidden(self.statusSlot, YES);
            BNSetStackSubviewHidden(self.topDividerSlot, YES);
            BNSetStackSubviewHidden(self.dividerSlot, YES);
        } else if (horizontal) {
            [self updateHorizontalDensityForWidth:[self horizontalDensityContainerWidth]];
        } else if (effectiveCapsule) {
            BNSetStackSubviewHidden(self.statusSlot, YES);
            BNSetStackSubviewHidden(self.topDividerSlot, YES);
            BNSetStackSubviewHidden(self.dividerSlot, YES);
        } else {
            BNSetStackSubviewHidden(self.statusSlot, NO);
            BNSetStackSubviewHidden(self.topDividerSlot, NO);
            BNSetStackSubviewHidden(self.dividerSlot, NO);
        }

        self.statusSlot.alpha = self.statusSlot.hidden ? 0.0 : 1.0;
        self.topDividerSlot.alpha = self.topDividerSlot.hidden ? 0.0 : 1.0;
        self.dividerSlot.alpha = self.dividerSlot.hidden ? 0.0 : 1.0;
    }

    [self updateChromeForCurrentMode];
    [self updateEdgeHiddenAppearance];
    BOOL compactItems = effectiveCapsule || (!horizontal && !self.expanded);
    for (BNDockItemView *item in self.items) {
        [item setCompact:compactItems];
    }
    self.lastShadowBoundsSize = CGSizeZero;
    self.lastShadowCornerRadius = 0.0;
    [self placeIndicatorOnSelectedItemAnimated:NO force:YES layoutNow:NO];
    [self setNeedsLayout];
}

- (void)updateHorizontalDensityForWidth:(CGFloat)containerWidth {
    if (!BNDockModeIsHorizontal(self.layoutMode) || self.capsuleMode) return;
    BOOL wide = (containerWidth <= 0.0 || containerWidth >= 500.0);
    NSInteger nextDensity = wide ? 1 : 0;
    if (self.appliedBottomDensity == nextDensity) return;
    [self applyHorizontalDensityWide:wide updateVisibility:YES];
}

- (void)pinTintOverlayToSuperview:(UIView *)container {
    if (!container) return;
    if (self.tintOverlayView.superview != container) {
        if (self.tintOverlayConstraints.count) {
            [NSLayoutConstraint deactivateConstraints:self.tintOverlayConstraints];
            self.tintOverlayConstraints = nil;
        }
        [self.tintOverlayView removeFromSuperview];
        if (container == self.chromeContainer) {
            [container insertSubview:self.tintOverlayView atIndex:0];
        } else {
            [container addSubview:self.tintOverlayView];
        }
    }
    if (!self.tintOverlayConstraints.count) {
        self.tintOverlayConstraints = @[
            [self.tintOverlayView.topAnchor constraintEqualToAnchor:container.topAnchor],
            [self.tintOverlayView.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
            [self.tintOverlayView.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
            [self.tintOverlayView.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
        ];
        [NSLayoutConstraint activateConstraints:self.tintOverlayConstraints];
    }
}

- (void)handleReduceTransparencyChanged {
    self.reduceTransparencyEnabled = UIAccessibilityIsReduceTransparencyEnabled();
    [self updateChromeForCurrentMode];
}

- (void)applyLiquidLensTheme {
    if (!self.liquidLensView) return;
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat lensRadius = [theme radius:BNRadiusSurface];
    self.liquidLensView.layer.cornerRadius = lensRadius;
    self.liquidLensView.backgroundColor = [theme color:BNColorRoleDockLiquidLensFill];
    self.liquidLensView.layer.borderColor = [[theme color:BNColorRoleDockLiquidLensBorder] CGColor];
    self.liquidLensSheenView.layer.cornerRadius = lensRadius;
    self.liquidLensSheenView.gradientLayer.colors = @[
        (id)[[UIColor colorWithWhite:1.0 alpha:(theme.isDark ? 0.22 : 0.48)] CGColor],
        (id)[[UIColor colorWithWhite:1.0 alpha:0.02] CGColor],
    ];
}

- (void)updateChromeForCurrentMode {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL reduceTransparency = self.reduceTransparencyEnabled;
    BOOL bypassBlur = NO;
#if BN_AUTOMATION
    bypassBlur = BNAutomationFlag(@"BN_PERF_NO_DOCK_BLUR");
#endif
    if (self.backgroundColor != UIColor.clearColor) {
        self.backgroundColor = UIColor.clearColor;
    }
    if (!self.chromeContainer.clipsToBounds) {
        self.chromeContainer.clipsToBounds = YES;
    }
    CGFloat dockRadius = [self effectiveDockCornerRadiusForSize:self.bounds.size];
    if (!self.animatingLayoutTransition) {
        if (fabs(self.chromeContainer.layer.cornerRadius - dockRadius) > 0.01) {
            self.chromeContainer.layer.cornerRadius = dockRadius;
        }
        if (self.blurView && fabs(self.blurView.layer.cornerRadius - dockRadius) > 0.01) {
            self.blurView.layer.cornerRadius = dockRadius;
        }
    }
    float wantShadowOpacity = self.dragging ? (theme.isDark ? 0.24f : 0.14f) : (theme.isDark ? 0.22f : 0.10f);
    CGFloat wantShadowRadius = self.dragging ? 12.0 : 10.0;
    CGSize wantShadowOffset = self.dragging ? CGSizeMake(0, 6) : CGSizeMake(0, 5);
    CGFloat wantBorderWidth = self.dragging ? 1.5 : (1.0 / [UIScreen mainScreen].scale);
    CGColorRef wantBorderColor = self.dragging
        ? [[[theme color:BNColorRoleAccent] colorWithAlphaComponent:0.75] CGColor]
        : [[theme color:BNColorRoleDockGlassBorder] CGColor];
    if (fabsf(self.layer.shadowOpacity - wantShadowOpacity) > 0.005f) {
        self.layer.shadowOpacity = wantShadowOpacity;
    }
    if (fabs(self.layer.shadowRadius - wantShadowRadius) > 0.01) {
        self.layer.shadowRadius = wantShadowRadius;
    }
    if (!CGSizeEqualToSize(self.layer.shadowOffset, wantShadowOffset)) {
        self.layer.shadowOffset = wantShadowOffset;
    }
    if (fabs(self.chromeContainer.layer.borderWidth - wantBorderWidth) > 0.01) {
        self.chromeContainer.layer.borderWidth = wantBorderWidth;
    }
    if (!CGColorEqualToColor(self.chromeContainer.layer.borderColor, wantBorderColor)) {
        self.chromeContainer.layer.borderColor = wantBorderColor;
    }

    if (reduceTransparency || bypassBlur) {
        [self tearDownLiveBlur];
        [self pinTintOverlayToSuperview:self.chromeContainer];
        self.tintOverlayView.hidden = NO;
        self.tintOverlayView.backgroundColor = [theme color:BNColorRoleBackgroundElevated];
    } else {
        if (!self.blurView) {
            UIBlurEffect *blur = [UIBlurEffect effectWithStyle:theme.isDark ? UIBlurEffectStyleDark : UIBlurEffectStyleLight];
            _blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
            _blurView.translatesAutoresizingMaskIntoConstraints = NO;
            _blurView.userInteractionEnabled = NO;
            _blurView.clipsToBounds = YES;
            _blurView.layer.cornerRadius = dockRadius;
            [self insertSubview:_blurView belowSubview:self.chromeContainer];
            [NSLayoutConstraint activateConstraints:@[
                [_blurView.topAnchor constraintEqualToAnchor:self.topAnchor],
                [_blurView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
                [_blurView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
                [_blurView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            ]];
        }
        [self pinTintOverlayToSuperview:self.blurView.contentView];
        if (self.blurView.hidden) {
            self.blurView.hidden = NO;
        }
        NSInteger darkFlag = theme.isDark ? 1 : 0;
        if (self.window == nil || self.appliedBlurDark == -1) {
            [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(syncDeferredBlurEffect) object:nil];
            if (self.appliedBlurDark != darkFlag) {
                self.appliedBlurDark = darkFlag;
                [UIView performWithoutAnimation:^{
                    self.blurView.effect = [UIBlurEffect effectWithStyle:theme.isDark ? UIBlurEffectStyleDark : UIBlurEffectStyleLight];
                }];
            }
            if (self.tintOverlayView.hidden) self.tintOverlayView.hidden = NO;
            self.tintOverlayView.backgroundColor = [theme color:BNColorRoleDockGlassTint];
        } else if (self.appliedBlurDark != darkFlag) {
            [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(syncDeferredBlurEffect) object:nil];
            // Keep CABackdropLayer intact during rapid theme flips / scrolling;
            // approximate target glass immediately on tintOverlayView and swap UIBlurEffect after idle.
            if (self.tintOverlayView.hidden) self.tintOverlayView.hidden = NO;
            self.tintOverlayView.backgroundColor = [[theme color:BNColorRoleDockGlassTint] colorWithAlphaComponent:0.86];
            [self performSelector:@selector(syncDeferredBlurEffect)
                       withObject:nil
                       afterDelay:0.55
                          inModes:@[NSDefaultRunLoopMode]];
        } else {
            [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(syncDeferredBlurEffect) object:nil];
            if (self.tintOverlayView.hidden) self.tintOverlayView.hidden = NO;
            self.tintOverlayView.backgroundColor = [theme color:BNColorRoleDockGlassTint];
        }
    }

    if (self.liquidLensView && !self.liquidLensView.hidden) {
        [self applyLiquidLensTheme];
    }
}

- (void)syncDeferredBlurEffect {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(syncDeferredBlurEffect) object:nil];
    if (!self.blurView || self.blurView.hidden) return;
    BNTheme *theme = [BNTheme sharedTheme];
    NSInteger darkFlag = theme.isDark ? 1 : 0;
    if (self.appliedBlurDark != darkFlag) {
        self.appliedBlurDark = darkFlag;
        [UIView performWithoutAnimation:^{
            self.blurView.effect = [UIBlurEffect effectWithStyle:theme.isDark ? UIBlurEffectStyleDark : UIBlurEffectStyleLight];
        }];
    }
    self.tintOverlayView.backgroundColor = [theme color:BNColorRoleDockGlassTint];
}

- (void)tearDownLiveBlur {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(syncDeferredBlurEffect) object:nil];
    if (!self.blurView) return;
    if (self.tintOverlayView.superview == self.blurView.contentView) {
        if (self.tintOverlayConstraints.count) {
            [NSLayoutConstraint deactivateConstraints:self.tintOverlayConstraints];
            self.tintOverlayConstraints = nil;
        }
        [self.tintOverlayView removeFromSuperview];
    }
    self.blurView.effect = nil;
    [self.blurView removeFromSuperview];
    self.blurView = nil;
    self.appliedBlurDark = -1;
}

- (void)refreshStaticGlassBackdrop {
}

- (void)animateLayer:(CALayer *)layer
      cornerRadiusTo:(CGFloat)targetRadius
   matchingAnimation:(nullable CAAnimation *)boundsAnim {
    if (!layer) return;
    CALayer *presRadiusLayer = (CALayer *)layer.presentationLayer;
    CGFloat currentPresRadius = (presRadiusLayer != nil) ? presRadiusLayer.cornerRadius : layer.cornerRadius;
    if (fabs(layer.cornerRadius - targetRadius) <= 0.01 &&
        fabs(currentPresRadius - targetRadius) <= 0.01 &&
        [layer animationForKey:@"cornerRadius"] == nil) {
        return;
    }
    if (boundsAnim && ![BNTheme sharedTheme].reduceMotion) {
        CAAnimation *existing = [layer animationForKey:@"cornerRadius"];
        if ([existing isKindOfClass:CABasicAnimation.class]) {
            id toObj = ((CABasicAnimation *)existing).toValue;
            if ([toObj isKindOfClass:NSNumber.class] &&
                fabs([(NSNumber *)toObj doubleValue] - targetRadius) <= 0.01) {
                if (fabs(layer.cornerRadius - targetRadius) > 0.01) {
                    layer.cornerRadius = targetRadius;
                }
                return;
            }
        }
        CALayer *pres = (CALayer *)layer.presentationLayer;
        CGFloat fromRadius = (pres != nil) ? pres.cornerRadius : layer.cornerRadius;
        if (fabs(fromRadius - targetRadius) > 0.01 || existing != nil) {
            if ([boundsAnim isKindOfClass:CASpringAnimation.class]) {
                CASpringAnimation *src = (CASpringAnimation *)boundsAnim;
                CASpringAnimation *anim = [CASpringAnimation animationWithKeyPath:@"cornerRadius"];
                anim.fromValue = @(fromRadius);
                anim.toValue = @(targetRadius);
                anim.mass = src.mass;
                anim.stiffness = src.stiffness;
                anim.damping = src.damping;
                anim.initialVelocity = src.initialVelocity;
                anim.duration = src.duration;
                anim.timingFunction = src.timingFunction;
                anim.fillMode = src.fillMode;
                [layer addAnimation:anim forKey:@"cornerRadius"];
            } else {
                CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"cornerRadius"];
                anim.fromValue = @(fromRadius);
                anim.toValue = @(targetRadius);
                anim.duration = boundsAnim.duration;
                anim.timingFunction = boundsAnim.timingFunction;
                anim.fillMode = boundsAnim.fillMode;
                [layer addAnimation:anim forKey:@"cornerRadius"];
            }
        }
    } else {
        [layer removeAnimationForKey:@"cornerRadius"];
    }
    if (fabs(layer.cornerRadius - targetRadius) > 0.01) {
        layer.cornerRadius = targetRadius;
    }
}

- (void)chromeContainerDidLayoutSubviews {
    [self updateSelectionIndicatorCornerRadius];
}

- (void)updateSelectionIndicatorCornerRadius {
    CGFloat targetRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
    if (self.capsuleMode && !self.edgeHidden) {
        CGFloat minSide = MIN(CGRectGetWidth(self.selectionIndicator.bounds),
                              CGRectGetHeight(self.selectionIndicator.bounds));
        if (minSide > 0.0) {
            targetRadius = floor(minSide / 2.0);
        }
    }
    CAAnimation *indBoundsAnim = [self.selectionIndicator.layer animationForKey:@"bounds.size"]
                              ?: [self.selectionIndicator.layer animationForKey:@"bounds"]
                              ?: [self.chromeContainer.layer animationForKey:@"bounds.size"]
                              ?: [self.chromeContainer.layer animationForKey:@"bounds"];
    [self animateLayer:self.selectionIndicator.layer cornerRadiusTo:targetRadius matchingAnimation:indBoundsAnim];
}

- (void)updateShadowPathForBounds:(CGRect)bounds
                     cornerRadius:(CGFloat)dockRadius
          matchingBoundsAnimation:(nullable CAAnimation *)boundsAnim {
    if (CGRectGetWidth(bounds) <= 0.0 || CGRectGetHeight(bounds) <= 0.0) return;
    if (CGSizeEqualToSize(bounds.size, self.lastShadowBoundsSize) &&
        fabs(self.lastShadowCornerRadius - dockRadius) <= 0.01 &&
        self.layer.shadowPath != NULL) {
        return;
    }
    self.lastShadowBoundsSize = bounds.size;
    self.lastShadowCornerRadius = dockRadius;
    CGPathRef nextPath = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:dockRadius].CGPath;
    if (boundsAnim) {
        CGPathRef fromPath = ((CALayer *)self.layer.presentationLayer).shadowPath ?: self.layer.shadowPath;
        if (!fromPath) fromPath = nextPath;
        if ([boundsAnim isKindOfClass:CASpringAnimation.class]) {
            CASpringAnimation *src = (CASpringAnimation *)boundsAnim;
            CASpringAnimation *pathAnim = [CASpringAnimation animationWithKeyPath:@"shadowPath"];
            pathAnim.fromValue = (__bridge id)fromPath;
            pathAnim.toValue = (__bridge id)nextPath;
            pathAnim.mass = src.mass;
            pathAnim.stiffness = src.stiffness;
            pathAnim.damping = src.damping;
            pathAnim.initialVelocity = src.initialVelocity;
            pathAnim.duration = src.duration;
            pathAnim.timingFunction = src.timingFunction;
            pathAnim.fillMode = src.fillMode;
            [self.layer addAnimation:pathAnim forKey:@"shadowPath"];
        } else {
            CABasicAnimation *pathAnim = [CABasicAnimation animationWithKeyPath:@"shadowPath"];
            pathAnim.fromValue = (__bridge id)fromPath;
            pathAnim.toValue = (__bridge id)nextPath;
            pathAnim.duration = boundsAnim.duration;
            pathAnim.timingFunction = boundsAnim.timingFunction;
            [self.layer addAnimation:pathAnim forKey:@"shadowPath"];
        }
    } else {
        [self.layer removeAnimationForKey:@"shadowPath"];
    }
    self.layer.shadowPath = nextPath;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    BOOL horizontal = BNDockModeIsHorizontal(self.layoutMode);
    if (horizontal && !self.capsuleMode) {
        [self updateHorizontalDensityForWidth:[self horizontalDensityContainerWidth]];
    }
    CGFloat dockRadius = [self effectiveDockCornerRadiusForSize:self.bounds.size];
    CAAnimation *boundsAnim = [self.layer animationForKey:@"bounds.size"] ?: [self.layer animationForKey:@"bounds"];
    CAAnimation *chromeBoundsAnim = [self.chromeContainer.layer animationForKey:@"bounds.size"]
                               ?: [self.chromeContainer.layer animationForKey:@"bounds"]
                               ?: boundsAnim;
    if (CGRectGetWidth(self.bounds) > 0 && CGRectGetHeight(self.bounds) > 0) {
        [self animateLayer:self.chromeContainer.layer cornerRadiusTo:dockRadius matchingAnimation:chromeBoundsAnim];
        if (self.blurView) {
            [self animateLayer:self.blurView.layer cornerRadiusTo:dockRadius matchingAnimation:chromeBoundsAnim];
        }
    }
    [self updateShadowPathForBounds:self.bounds cornerRadius:dockRadius matchingBoundsAnimation:boundsAnim];
    BOOL compactItems = self.capsuleMode || (!horizontal && !self.expanded);
    for (BNDockItemView *item in self.items) {
        [item setCompact:compactItems];
    }
    [self updateSelectionAppearance];
    [self placeIndicatorOnSelectedItemAnimated:NO force:NO];
    [self.chromeContainer layoutIfNeeded];
    [self updateSelectionIndicatorCornerRadius];
    [self updateEdgeHiddenAppearance];
    if (self.scrubbing && !self.liquidLensView.hidden) {
        self.liquidLensSheenView.frame = self.liquidLensView.bounds;
    }
#if BN_AUTOMATION
    if (!self.animatingLayoutTransition && self.items.count == 5 && !self.selectionIndicator.hidden && CGRectGetWidth(self.selectionIndicator.frame) > 0) {
        BOOL capsuleDragAnyItem = [self allowsDragLongPressForTouchView:self.items.firstObject];
        CGFloat titlePt = self.items.firstObject ? self.items.firstObject.titleLabel.font.pointSize : 0.0;
        CGFloat timePt = self.timeLabel.font.pointSize;
        CGFloat batPt = self.batteryLabel.font.pointSize;
        NSString *mKey = [NSString stringWithFormat:@"%ld_%.0f_%.0f_%.0f_%.0f_%.0f_%.0f_%@_%d_%d_%d_%d_%.0f_%.1f_%d_%.1f_%.1f_%.1f",
                          (long)self.layoutMode,
                          CGRectGetMinX(self.frame),
                          CGRectGetMinY(self.frame),
                          CGRectGetWidth(self.bounds),
                          CGRectGetHeight(self.bounds),
                          CGRectGetHeight(self.items[4].bounds),
                          CGRectGetWidth(self.selectionIndicator.frame),
                          self.selectedSection,
                          self.expanded ? 1 : 0,
                          self.capsuleMode ? 1 : 0,
                          self.edgeHidden ? 1 : 0,
                          self.statusSlot.hidden ? 1 : 0,
                          CGRectGetWidth(self.statusSlot.bounds),
                          dockRadius,
                          capsuleDragAnyItem ? 1 : 0,
                          titlePt, timePt, batPt];
        if (![self.lastLoggedDockMetricsKey isEqualToString:mKey]) {
            self.lastLoggedDockMetricsKey = mKey;
            BNTrace(@"dock metrics origin=%.0f,%.0f size=%.0fx%.0f expanded=%d capsule=%d edge_hidden=%d items=%.0f,%.0f,%.0f,%.0f,%.0f selected=%@ ind=%.0fx%.0f live_blur=%d status_hidden=%d status_w=%.0f corner=%.1f capsule_drag_any_item=%d title_pt=%.1f time_pt=%.1f bat_pt=%.1f",
                    CGRectGetMinX(self.frame),
                    CGRectGetMinY(self.frame),
                    CGRectGetWidth(self.bounds),
                    CGRectGetHeight(self.bounds),
                    self.expanded ? 1 : 0,
                    self.capsuleMode ? 1 : 0,
                    self.edgeHidden ? 1 : 0,
                    CGRectGetHeight(self.items[0].bounds),
                    CGRectGetHeight(self.items[1].bounds),
                    CGRectGetHeight(self.items[2].bounds),
                    CGRectGetHeight(self.items[3].bounds),
                    CGRectGetHeight(self.items[4].bounds),
                    self.selectedSection,
                    CGRectGetWidth(self.selectionIndicator.frame),
                    CGRectGetHeight(self.selectionIndicator.frame),
                    (self.blurView != nil && !self.blurView.hidden) ? 1 : 0,
                    self.statusSlot.hidden ? 1 : 0,
                    CGRectGetWidth(self.statusSlot.bounds),
                    dockRadius,
                    capsuleDragAnyItem ? 1 : 0,
                    titlePt, timePt, batPt);
        }
    }
#endif
}

- (void)setExpanded:(BOOL)expanded {
    [self setExpanded:expanded animated:NO];
}

- (void)setExpanded:(BOOL)expanded animated:(BOOL)animated {
    if (_expanded == expanded) return;
    _expanded = expanded;
    BOOL horizontal = BNDockModeIsHorizontal(self.layoutMode);
    BOOL compactItems = self.capsuleMode || (!horizontal && !expanded);
    void (^updates)(void) = ^{
        for (BNDockItemView *item in self.items) {
            [item setCompact:compactItems];
            [item.superview layoutIfNeeded];
        }
        [self layoutIfNeeded];
    };
    if (animated && ![BNTheme sharedTheme].reduceMotion) {
        NSTimeInterval duration = BNAutomationFlag(@"BN_DOCK_SLOW") ? 1.6 : 0.26;
        [UIView animateWithDuration:duration
                              delay:0
             usingSpringWithDamping:1.0
              initialSpringVelocity:0.0
                            options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:updates
                         completion:nil];
    } else {
        [UIView performWithoutAnimation:^{
            updates();
        }];
    }
}

- (void)setSelectedSection:(NSString *)selectedSection {
    NSString *next = selectedSection.copy ?: @"home";
    BOOL changed = ![next isEqualToString:_selectedSection];
    _selectedSection = next;
    [self updateSelectionAppearance];
    [self placeIndicatorOnSelectedItemAnimated:changed force:changed];
}

- (void)updateSelectionAppearance {
    if (self.scrubbing) {
        [self applyScrubTargetsAppearance];
        return;
    }
    for (BNDockItemView *item in self.items) {
        item.selected = [item.section isEqualToString:self.selectedSection];
    }
}

- (BNDockItemView *)selectedItem {
    for (BNDockItemView *item in self.items) {
        if ([item.section isEqualToString:self.selectedSection]) return item;
    }
    return nil;
}

- (void)placeIndicatorOnSelectedItemAnimated:(BOOL)animated force:(BOOL)force {
    [self placeIndicatorOnSelectedItemAnimated:animated force:force layoutNow:YES];
}

- (void)placeIndicatorOnSelectedItemAnimated:(BOOL)animated force:(BOOL)force layoutNow:(BOOL)layoutNow {
    BNDockItemView *target = [self selectedItem];
    if (!target || target.hidden) {
        self.selectionIndicator.hidden = YES;
        self.indicatorItem = nil;
        return;
    }
    BOOL capsulePill = (self.capsuleMode && !self.edgeHidden);
    if (!force &&
        target == self.indicatorItem &&
        self.indicatorConstraints.count == 4 &&
        self.indicatorIsCapsule == capsulePill) {
        return;
    }
    CGFloat hInset = capsulePill ? 0.0 : 3.0;
    CGFloat vInset = capsulePill ? 0.0 : 1.0;
    if (target == self.indicatorItem &&
        self.indicatorConstraints.count == 4 &&
        self.indicatorLeading && self.indicatorTrailing &&
        self.indicatorTop && self.indicatorBottom) {
        self.indicatorLeading.constant = hInset;
        self.indicatorTrailing.constant = -hInset;
        self.indicatorTop.constant = vInset;
        self.indicatorBottom.constant = -vInset;
        self.indicatorIsCapsule = capsulePill;
        self.selectionIndicator.hidden = NO;
    } else {
        if (self.indicatorConstraints.count) {
            [NSLayoutConstraint deactivateConstraints:self.indicatorConstraints];
        }
        self.indicatorItem = target;
        self.selectionIndicator.hidden = NO;
        self.indicatorLeading = [self.selectionIndicator.leadingAnchor constraintEqualToAnchor:target.leadingAnchor constant:hInset];
        self.indicatorTrailing = [self.selectionIndicator.trailingAnchor constraintEqualToAnchor:target.trailingAnchor constant:-hInset];
        self.indicatorTop = [self.selectionIndicator.topAnchor constraintEqualToAnchor:target.topAnchor constant:vInset];
        self.indicatorBottom = [self.selectionIndicator.bottomAnchor constraintEqualToAnchor:target.bottomAnchor constant:-vInset];
        self.indicatorConstraints = @[
            self.indicatorLeading,
            self.indicatorTrailing,
            self.indicatorTop,
            self.indicatorBottom,
        ];
        self.indicatorIsCapsule = capsulePill;
        [NSLayoutConstraint activateConstraints:self.indicatorConstraints];
    }
    BOOL reduce = [BNTheme sharedTheme].reduceMotion;
    if (animated && !reduce && self.hasPlacedIndicator) {
        NSTimeInterval duration = BNAutomationFlag(@"BN_DOCK_SLOW") ? 1.2 : 0.30;
        [UIView animateWithDuration:duration
                              delay:0
                            options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            [self layoutIfNeeded];
            [self updateSelectionIndicatorCornerRadius];
        } completion:nil];
    } else if (layoutNow) {
        [self layoutIfNeeded];
        [self updateSelectionIndicatorCornerRadius];
    }
    self.hasPlacedIndicator = YES;
}

- (void)itemTapped:(BNDockItemView *)sender {
    CFTimeInterval now = CACurrentMediaTime();
    BOOL alreadySelected = [self.selectedSection isEqualToString:sender.section];
    BOOL isDoubleTap = alreadySelected &&
                       self.lastTapWasAlreadySelected &&
                       [self.lastTappedSection isEqualToString:sender.section] &&
                       (now - self.lastTapTimestamp) <= 0.35;
    if (isDoubleTap) {
        self.lastTappedSection = nil;
        self.lastTapTimestamp = 0.0;
        self.lastTapWasAlreadySelected = NO;
        if ([self.delegate respondsToSelector:@selector(dock:didDoubleTapSection:)]) {
            [self.delegate dock:self didDoubleTapSection:sender.section];
            return;
        }
    }
    self.lastTappedSection = sender.section;
    self.lastTapTimestamp = now;
    self.lastTapWasAlreadySelected = alreadySelected;
    self.selectedSection = sender.section;
    if ([self.delegate respondsToSelector:@selector(dock:didSelectSection:)]) {
        [self.delegate dock:self didSelectSection:sender.section];
    }
}

- (void)themeTapped {
    if ([self.delegate respondsToSelector:@selector(dockDidToggleTheme:)]) {
        [self.delegate dockDidToggleTheme:self];
    }
}

#pragma mark - Long-press Drag

- (void)setDragging:(BOOL)dragging {
    if (_dragging == dragging) return;
    _dragging = dragging;
    [self updateChromeForCurrentMode];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer == self.dragLongPress) {
        return (!self.edgeHidden && !self.scrubbing);
    }
    if (gestureRecognizer == self.edgeQuickScrubLongPress) {
        return (self.edgeHidden && !BNDockModeIsHorizontal(self.layoutMode) && !self.dragging);
    }
    if (gestureRecognizer == self.edgePeekTapGesture) {
        return (self.edgeHidden && !BNDockModeIsHorizontal(self.layoutMode) && !self.scrubbing);
    }
    if (gestureRecognizer == self.swipeDownGesture ||
        gestureRecognizer == self.swipeUpGesture ||
        gestureRecognizer == self.swipeLeftGesture ||
        gestureRecognizer == self.swipeRightGesture) {
        if (self.dragging ||
            self.scrubbing ||
            self.dragLongPress.state == UIGestureRecognizerStateBegan ||
            self.dragLongPress.state == UIGestureRecognizerStateChanged ||
            self.edgeQuickScrubLongPress.state == UIGestureRecognizerStateBegan ||
            self.edgeQuickScrubLongPress.state == UIGestureRecognizerStateChanged) {
            return NO;
        }
        BOOL horizontal = BNDockModeIsHorizontal(self.layoutMode);
        if (horizontal) {
            if (gestureRecognizer == self.swipeRightGesture) return !self.capsuleMode;
            if (gestureRecognizer == self.swipeLeftGesture) return self.capsuleMode;
            return NO;
        }
        BOOL rightRail = (self.layoutMode == BNDockLayoutModeRightRail);
        UISwipeGestureRecognizer *inwardSwipe = rightRail ? self.swipeLeftGesture : self.swipeRightGesture;
        UISwipeGestureRecognizer *outwardSwipe = rightRail ? self.swipeRightGesture : self.swipeLeftGesture;
        if (gestureRecognizer == self.swipeDownGesture) return (!self.edgeHidden && !self.capsuleMode);
        if (gestureRecognizer == self.swipeUpGesture) return (!self.edgeHidden && self.capsuleMode);
        if (gestureRecognizer == inwardSwipe) return (self.edgeHidden || (!self.capsuleMode && !self.expanded));
        if (gestureRecognizer == outwardSwipe) return !self.edgeHidden;
        return NO;
    }
    return YES;
}

- (BOOL)allowsDragLongPressForTouchView:(nullable UIView *)touchView {
    if (self.edgeHidden || self.scrubbing) return NO;
    // In capsule mode there are no blank/grip gaps on top/bottom, so allow long-press anywhere
    // on the capsule; minimumPressDuration (0.28s) and allowableMovement (14pt) preserve quick taps/swipes.
    if (self.capsuleMode) {
        return (touchView == nil || [touchView isDescendantOfView:self]);
    }
    UIView *view = touchView;
    while (view && view != self) {
        if ([view isKindOfClass:UIControl.class]) return NO;
        view = view.superview;
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer == self.edgeQuickScrubLongPress) {
        return (self.edgeHidden && !BNDockModeIsHorizontal(self.layoutMode) && !self.dragging);
    }
    if (gestureRecognizer == self.edgePeekTapGesture) {
        return (self.edgeHidden && !BNDockModeIsHorizontal(self.layoutMode) && !self.scrubbing);
    }
    if (gestureRecognizer != self.dragLongPress) return YES;
    return [self allowsDragLongPressForTouchView:touch.view];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)gestureRecognizer;
    (void)otherGestureRecognizer;
    return NO;
}

#pragma mark - Edge Quick-Scrub & Liquid Lens

- (NSArray<UIView *> *)quickScrubTargets {
    NSMutableArray<UIView *> *targets = [NSMutableArray arrayWithCapacity:self.items.count + 1];
    for (BNDockItemView *item in self.items) {
        [targets addObject:item];
    }
    if (self.themeWrapper) {
        [targets addObject:self.themeWrapper];
    }
    return targets.copy;
}

- (void)syncLiquidLensSublayersForBounds:(CGRect)bounds {
    CGFloat radius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
    self.liquidLensSheenView.frame = bounds;
    if (CGRectGetWidth(bounds) > 0.0 && CGRectGetHeight(bounds) > 0.0) {
        self.liquidLensView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:radius].CGPath;
    } else {
        self.liquidLensView.layer.shadowPath = NULL;
    }
}

- (void)applyScrubVisualsForLensCenterY:(CGFloat)lensCenterY
                          hoveredTarget:(nullable UIView *)hoveredTarget
                                 active:(BOOL)active {
    BNTheme *theme = [BNTheme sharedTheme];
    for (UIView *target in [self quickScrubTargets]) {
        CGRect targetFrame = [self.chromeContainer convertRect:target.bounds fromView:target];
        CGFloat targetMidY = CGRectGetMidY(targetFrame);
        CGFloat p = 0.0;
        if (active) {
            p = MAX(0.0, MIN(1.0, 1.0 - fabs(lensCenterY - targetMidY) / 30.0));
        }
        CGFloat scale = 1.0 + 0.18 * p;
        BOOL isHovered = (target != nil && target == hoveredTarget);
        if ([target isKindOfClass:BNDockItemView.class]) {
            [(BNDockItemView *)target applyScrubHighlighted:isHovered scale:scale];
        } else if (target == self.themeWrapper) {
            self.themeButton.transform = CGAffineTransformMakeScale(scale, scale);
            self.themeButton.tintColor = isHovered ? [theme color:BNColorRoleAccent] : [theme color:BNColorRoleTextSecondary];
        }
    }
}

- (void)applyScrubTargetsAppearance {
    [self applyScrubVisualsForLensCenterY:self.lastScrubLensCenterY hoveredTarget:self.hoveredScrubTarget active:self.scrubVisualActive];
}

- (nullable UIView *)quickScrubTargetForFingerY:(CGFloat)y
                                  currentTarget:(nullable UIView *)currentTarget
                                  allowAnyFrame:(BOOL)allowAnyFrame
                                       outFrame:(CGRect *)outFrame
                                      firstMidY:(CGFloat *)outFirstMidY
                                       lastMidY:(CGFloat *)outLastMidY
                                defaultLensSize:(CGSize *)outDefaultLensSize {
    NSArray<UIView *> *targets = [self quickScrubTargets];
    if (!targets.count) {
        if (outFrame) *outFrame = CGRectZero;
        if (outDefaultLensSize) *outDefaultLensSize = CGSizeZero;
        return nil;
    }
    CGRect firstFrame = [self.chromeContainer convertRect:targets.firstObject.bounds fromView:targets.firstObject];
    CGRect lastFrame = [self.chromeContainer convertRect:targets.lastObject.bounds fromView:targets.lastObject];
    if (outFirstMidY) *outFirstMidY = CGRectGetMidY(firstFrame);
    if (outLastMidY) *outLastMidY = CGRectGetMidY(lastFrame);
    if (outDefaultLensSize) {
        *outDefaultLensSize = CGSizeMake(CGRectGetWidth(firstFrame) + 2.0, CGRectGetHeight(firstFrame) + 2.0);
    }

    // Rule A: Direct inner icon zone hit — only light up once the finger actually reaches inside the icon.
    for (UIView *target in targets) {
        CGRect f = [self.chromeContainer convertRect:target.bounds fromView:target];
        CGFloat innerHalf = MIN(18.0, CGRectGetHeight(f) * 0.36);
        if (fabs(y - CGRectGetMidY(f)) <= innerHalf) {
            if (outFrame) *outFrame = f;
            return target;
        }
    }

    // Rule B: Initial Began press inside any target bounds.
    if (allowAnyFrame) {
        for (UIView *target in targets) {
            CGRect f = [self.chromeContainer convertRect:target.bounds fromView:target];
            if (y >= CGRectGetMinY(f) + 1.0 && y <= CGRectGetMaxY(f) - 1.0) {
                if (outFrame) *outFrame = f;
                return target;
            }
        }
        if (outFrame) *outFrame = CGRectZero;
        return nil;
    }

    // Rule C: Hysteresis retention while still inside current target's frame.
    if (currentTarget != nil && [targets containsObject:currentTarget]) {
        CGRect cf = [self.chromeContainer convertRect:currentTarget.bounds fromView:currentTarget];
        if (y >= CGRectGetMinY(cf) + 2.0 && y <= CGRectGetMaxY(cf) - 2.0) {
            if (outFrame) *outFrame = cf;
            return currentTarget;
        }
    }

    // Rule D: Inter-icon gap — let lens track 1:1 without jumping highlight ahead.
    if (outFrame) *outFrame = CGRectZero;
    return nil;
}

- (void)beginQuickScrubSession {
    self.scrubSessionToken++;
    self.scrubRestoresCapsule = self.capsuleMode;
    self.scrubRestoresExpanded = self.expanded;
    self.scrubbing = YES;
    self.scrubVisualActive = YES;
    _capsuleMode = NO;
    _expanded = NO;
    [self applyDockArrangementForCurrentState];
    if ([self.delegate respondsToSelector:@selector(dockDidBeginQuickScrub:)]) {
        [self.delegate dockDidBeginQuickScrub:self];
    }
    if (self.superview) {
        [self.superview layoutIfNeeded];
    }
    [self layoutIfNeeded];
}

- (void)revealLiquidLensCenteredAtY:(CGFloat)lensCenterY
                           lensSize:(CGSize)lensSize
                             target:(nullable UIView *)target {
    self.lastScrubLensCenterY = lensCenterY;
    self.scrubVisualActive = YES;
    self.hoveredScrubTarget = target;
    CGFloat targetAlpha = target ? 1.0 : 0.86;
    CGRect lensBounds = CGRectMake(0.0, 0.0, lensSize.width, lensSize.height);
    [UIView performWithoutAnimation:^{
        self.liquidLensView.transform = CGAffineTransformIdentity;
        self.liquidLensView.bounds = lensBounds;
        self.liquidLensView.center = CGPointMake(CGRectGetMidX(self.stack.frame), lensCenterY);
        [self syncLiquidLensSublayersForBounds:lensBounds];
        [self applyLiquidLensTheme];
        self.liquidLensView.hidden = NO;
        self.liquidLensView.alpha = 0.0;
        self.liquidLensView.transform = CGAffineTransformMakeScale(0.82, 0.82);
    }];
    if ([BNTheme sharedTheme].reduceMotion) {
        self.liquidLensView.alpha = targetAlpha;
        self.liquidLensView.transform = CGAffineTransformIdentity;
        [self applyScrubVisualsForLensCenterY:lensCenterY hoveredTarget:target active:YES];
    } else {
        [UIView animateWithDuration:BNMotionRelease
                              delay:0
             usingSpringWithDamping:0.80
              initialSpringVelocity:0.35
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.liquidLensView.alpha = targetAlpha;
            self.liquidLensView.transform = CGAffineTransformIdentity;
            [self applyScrubVisualsForLensCenterY:lensCenterY hoveredTarget:target active:YES];
        } completion:nil];
    }
}

- (void)handleEdgeQuickScrub:(UILongPressGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateBegan) {
        if (!self.edgeHidden || BNDockModeIsHorizontal(self.layoutMode) || self.dragging) return;
        [self beginQuickScrubSession];
        CGPoint pt = [gr locationInView:self.chromeContainer];
        self.lastScrubFingerY = pt.y;
        CGRect targetFrame = CGRectZero;
        CGFloat firstMidY = 0.0;
        CGFloat lastMidY = 0.0;
        CGSize defaultLensSize = CGSizeZero;
        UIView *resolvedTarget = [self quickScrubTargetForFingerY:pt.y
                                                     currentTarget:nil
                                                     allowAnyFrame:YES
                                                          outFrame:&targetFrame
                                                         firstMidY:&firstMidY
                                                          lastMidY:&lastMidY
                                                   defaultLensSize:&defaultLensSize];
        if (defaultLensSize.width <= 0.0 || defaultLensSize.height <= 0.0) return;
        CGFloat lensCenterY = MAX(firstMidY - 8.0, MIN(lastMidY + 8.0, pt.y));
        CGSize lensSize = resolvedTarget
            ? CGSizeMake(CGRectGetWidth(targetFrame) + 2.0, CGRectGetHeight(targetFrame) + 2.0)
            : defaultLensSize;
        [self revealLiquidLensCenteredAtY:lensCenterY lensSize:lensSize target:resolvedTarget];
        return;
    }

    if (gr.state == UIGestureRecognizerStateChanged) {
        if (!self.scrubbing) return;
        CGPoint pt = [gr locationInView:self.chromeContainer];
        CGFloat dy = pt.y - self.lastScrubFingerY;
        self.lastScrubFingerY = pt.y;

        CGFloat dxOutside = 0.0;
        if (pt.x < CGRectGetMinX(self.bounds)) {
            dxOutside = CGRectGetMinX(self.bounds) - pt.x;
        } else if (pt.x > CGRectGetMaxX(self.bounds)) {
            dxOutside = pt.x - CGRectGetMaxX(self.bounds);
        }

        if (dxOutside > 180.0) {
            BOOL wasHovering = (self.hoveredScrubTarget != nil || self.scrubVisualActive);
            self.hoveredScrubTarget = nil;
            self.scrubVisualActive = NO;
            if (wasHovering || self.liquidLensView.alpha > 0.30) {
                if ([BNTheme sharedTheme].reduceMotion) {
                    self.liquidLensView.alpha = 0.25;
                    self.liquidLensView.transform = CGAffineTransformIdentity;
                    [self applyScrubVisualsForLensCenterY:self.lastScrubLensCenterY hoveredTarget:nil active:NO];
                } else {
                    [UIView animateWithDuration:0.16
                                          delay:0
                                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                                     animations:^{
                        self.liquidLensView.alpha = 0.25;
                        self.liquidLensView.transform = CGAffineTransformIdentity;
                        [self applyScrubVisualsForLensCenterY:self.lastScrubLensCenterY hoveredTarget:nil active:NO];
                    } completion:nil];
                }
            }
            return;
        }

        CGRect targetFrame = CGRectZero;
        CGFloat firstMidY = 0.0;
        CGFloat lastMidY = 0.0;
        CGSize defaultLensSize = CGSizeZero;
        UIView *resolvedTarget = [self quickScrubTargetForFingerY:pt.y
                                                     currentTarget:self.hoveredScrubTarget
                                                     allowAnyFrame:NO
                                                          outFrame:&targetFrame
                                                         firstMidY:&firstMidY
                                                          lastMidY:&lastMidY
                                                   defaultLensSize:&defaultLensSize];
        if (defaultLensSize.width <= 0.0 || defaultLensSize.height <= 0.0) return;

        CGFloat lensCenterY = MAX(firstMidY - 8.0, MIN(lastMidY + 8.0, pt.y));
        self.lastScrubLensCenterY = lensCenterY;
        BOOL wasCancelled = !self.scrubVisualActive;
        self.scrubVisualActive = YES;
        self.hoveredScrubTarget = resolvedTarget;

        CGSize lensSize = resolvedTarget
            ? CGSizeMake(CGRectGetWidth(targetFrame) + 2.0, CGRectGetHeight(targetFrame) + 2.0)
            : defaultLensSize;
        CGRect lensBounds = CGRectMake(0.0, 0.0, lensSize.width, lensSize.height);
        self.liquidLensView.bounds = lensBounds;
        self.liquidLensView.center = CGPointMake(CGRectGetMidX(self.stack.frame), lensCenterY);
        [self syncLiquidLensSublayersForBounds:lensBounds];

        CGFloat absDy = fabs(dy);
        if ([BNTheme sharedTheme].reduceMotion) {
            self.liquidLensView.transform = CGAffineTransformIdentity;
        } else if ([self.liquidLensView.layer animationForKey:@"transform"] == nil || absDy >= 1.5) {
            [self.liquidLensView.layer removeAnimationForKey:@"transform"];
            CGFloat scaleY = 1.06 + MIN(0.12, MAX(0.0, absDy * 0.012));
            CGFloat scaleX = 1.06 - MIN(0.05, MAX(0.0, absDy * 0.006));
            self.liquidLensView.transform = CGAffineTransformMakeScale(scaleX, scaleY);
        }

        CGFloat targetAlpha = resolvedTarget ? 1.0 : 0.86;
        if (wasCancelled || fabs(self.liquidLensView.alpha - targetAlpha) > 0.02) {
            [UIView animateWithDuration:BNMotionPress
                                  delay:0
                                options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                             animations:^{
                self.liquidLensView.alpha = targetAlpha;
            } completion:nil];
        }
        [self applyScrubVisualsForLensCenterY:lensCenterY hoveredTarget:resolvedTarget active:YES];
        return;
    }

    if (gr.state == UIGestureRecognizerStateEnded ||
        gr.state == UIGestureRecognizerStateCancelled ||
        gr.state == UIGestureRecognizerStateFailed) {
        if (!self.scrubbing) return;
        NSUInteger token = self.scrubSessionToken;
        UIView *selectedTarget = (gr.state == UIGestureRecognizerStateEnded) ? self.hoveredScrubTarget : nil;
        self.hoveredScrubTarget = nil;
        self.scrubVisualActive = NO;
        self.scrubbing = NO;

        self.lastTappedSection = nil;
        self.lastTapTimestamp = 0.0;
        self.lastTapWasAlreadySelected = NO;

        if ([selectedTarget isKindOfClass:BNDockItemView.class]) {
            BNDockItemView *item = (BNDockItemView *)selectedTarget;
            if (![self.selectedSection isEqualToString:item.section]) {
                self.selectedSection = item.section;
                if ([self.delegate respondsToSelector:@selector(dock:didSelectSection:)]) {
                    [self.delegate dock:self didSelectSection:item.section];
                }
            }
        } else if (selectedTarget == self.themeWrapper) {
            if ([self.delegate respondsToSelector:@selector(dockDidToggleTheme:)]) {
                [self.delegate dockDidToggleTheme:self];
            }
        }

        _expanded = self.scrubRestoresExpanded;
        [self updateSelectionAppearance];
        [self.themeButton applyTheme];
        BOOL noTarget = (!self.indicatorItem || self.indicatorItem.hidden);
        self.selectionIndicator.alpha = noTarget ? 0.0 : 1.0;

        void (^resetAnimations)(void) = ^{
            for (BNDockItemView *item in self.items) {
                item.iconView.transform = CGAffineTransformIdentity;
            }
            self.themeButton.transform = CGAffineTransformIdentity;
            self.liquidLensView.alpha = 0.0;
            self.liquidLensView.transform = CGAffineTransformMakeScale(0.84, 0.84);
        };
        void (^resetCompletion)(BOOL) = ^(BOOL finished) {
            (void)finished;
            if (token != self.scrubSessionToken) return;
            self.liquidLensView.hidden = YES;
            self.liquidLensView.transform = CGAffineTransformIdentity;
        };

        if ([BNTheme sharedTheme].reduceMotion) {
            resetAnimations();
            resetCompletion(YES);
        } else {
            [UIView animateWithDuration:BNMotionPanel
                                  delay:0
                 usingSpringWithDamping:0.86
                  initialSpringVelocity:0.20
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                             animations:resetAnimations
                             completion:resetCompletion];
        }

        if ([self.delegate respondsToSelector:@selector(dockDidEndQuickScrub:)]) {
            [self.delegate dockDidEndQuickScrub:self];
        } else {
            if (self.scrubRestoresCapsule) {
                [self setCapsuleMode:YES animated:YES];
            }
            [self updateEdgeHiddenAppearance];
        }
    }
}

#if BN_AUTOMATION
- (void)enterQuickScrubDemoAtIndex:(NSInteger)targetIndex {
    if (BNDockModeIsHorizontal(self.layoutMode)) return;
    [self beginQuickScrubSession];
    NSArray<UIView *> *targets = [self quickScrubTargets];
    if (!targets.count) return;
    NSInteger clamped = MAX(0, MIN((NSInteger)targets.count - 1, targetIndex));
    UIView *target = targets[(NSUInteger)clamped];
    CGRect targetFrame = [self.chromeContainer convertRect:target.bounds fromView:target];
    CGFloat targetMidY = CGRectGetMidY(targetFrame);
    self.lastScrubFingerY = targetMidY;
    CGSize lensSize = CGSizeMake(CGRectGetWidth(targetFrame) + 2.0, CGRectGetHeight(targetFrame) + 2.0);
    [self revealLiquidLensCenteredAtY:targetMidY lensSize:lensSize target:target];

    if (targets.count >= 2) {
        UIView *t0 = targets[0];
        UIView *t1 = targets[1];
        CGRect f0 = [self.chromeContainer convertRect:t0.bounds fromView:t0];
        CGRect f1 = [self.chromeContainer convertRect:t1.bounds fromView:t1];
        CGFloat mid01 = 0.5 * (CGRectGetMidY(f0) + CGRectGetMidY(f1));
        CGRect dummy = CGRectZero;
        CGFloat fm = 0.0, lm = 0.0;
        CGSize ds = CGSizeZero;
        UIView *hit0 = [self quickScrubTargetForFingerY:CGRectGetMidY(f0) currentTarget:nil allowAnyFrame:YES outFrame:&dummy firstMidY:&fm lastMidY:&lm defaultLensSize:&ds];
        UIView *hitPastMid = [self quickScrubTargetForFingerY:(mid01 + 2.0) currentTarget:t0 allowAnyFrame:NO outFrame:&dummy firstMidY:&fm lastMidY:&lm defaultLensSize:&ds];
        UIView *hitInside1 = [self quickScrubTargetForFingerY:(CGRectGetMidY(f1) - 14.0) currentTarget:hitPastMid allowAnyFrame:NO outFrame:&dummy firstMidY:&fm lastMidY:&lm defaultLensSize:&ds];
        BOOL trackPass = (hit0 == t0 && hitPastMid != t1 && hitInside1 == t1);
        BNTrace(@"dock quick_scrub_track_test pass=%d hit0=%d past_mid_is_gap=%d hit1=%d",
                trackPass ? 1 : 0,
                (hit0 == t0) ? 1 : 0,
                (hitPastMid == nil) ? 1 : 0,
                (hitInside1 == t1) ? 1 : 0);
    }

    BNTrace(@"dock quick_scrub_demo idx=%ld lens=%.0f,%.0f,%.0fx%.0f dock=%.0f,%.0f,%.0fx%.0f",
            (long)clamped,
            CGRectGetMinX(self.liquidLensView.frame),
            CGRectGetMinY(self.liquidLensView.frame),
            CGRectGetWidth(self.liquidLensView.bounds),
            CGRectGetHeight(self.liquidLensView.bounds),
            CGRectGetMinX(self.frame),
            CGRectGetMinY(self.frame),
            CGRectGetWidth(self.bounds),
            CGRectGetHeight(self.bounds));
}

- (BOOL)automationIsStatusHidden {
    return self.statusSlot.hidden;
}

- (CGFloat)automationStatusWidth {
    return CGRectGetWidth(self.statusSlot.bounds);
}

- (BOOL)automationHasChromeCornerAnimation {
    return ([self.chromeContainer.layer animationForKey:@"cornerRadius"] != nil ||
            [self.blurView.layer animationForKey:@"cornerRadius"] != nil);
}

- (BOOL)automationHasChromeBoundsAnimation {
    return ([self.chromeContainer.layer animationForKey:@"bounds.size"] != nil ||
            [self.chromeContainer.layer animationForKey:@"bounds"] != nil);
}

- (BOOL)automationHasShadowPathAnimation {
    return ([self.layer animationForKey:@"shadowPath"] != nil);
}

- (BOOL)automationAreCapsuleHiddenViewsSettledHidden {
    BOOL horizontal = BNDockModeIsHorizontal(self.layoutMode);
    for (UIView *view in [self viewsHiddenInCapsule:YES isHorizontal:horizontal]) {
        if (!view.hidden) return NO;
    }
    if (!horizontal) {
        if (self.capsuleGripSlot.hidden || self.capsuleGripSlot.alpha < 0.99) return NO;
    }
    CGFloat expectedRadius = [self effectiveDockCornerRadiusForSize:self.bounds.size];
    return fabs(self.chromeContainer.layer.cornerRadius - expectedRadius) < 0.1;
}

- (BOOL)automationAreExpandedViewsSettledVisible {
    BOOL horizontal = BNDockModeIsHorizontal(self.layoutMode);
    BOOL wide = (!horizontal || [self horizontalDensityContainerWidth] >= 500.0);
    if (!self.capsuleGripSlot.hidden) return NO;
    for (BNDockItemView *item in self.items) {
        if ([item.section isEqualToString:@"me"]) {
            if (item.hidden || item.alpha < 0.99) return NO;
            break;
        }
    }
    if (self.themeWrapper.hidden || self.themeWrapper.alpha < 0.99) return NO;
    if (wide) {
        if (self.statusSlot.hidden || self.statusSlot.alpha < 0.99) return NO;
        if (self.topDividerSlot.hidden || self.topDividerSlot.alpha < 0.99) return NO;
        if (self.dividerSlot.hidden || self.dividerSlot.alpha < 0.99) return NO;
    }
    CGFloat expectedRadius = [self effectiveDockCornerRadiusForSize:self.bounds.size];
    return fabs(self.chromeContainer.layer.cornerRadius - expectedRadius) < 0.1;
}

- (BOOL)automationIsSingleEngineLiveBlur {
    return (self.blurView != nil && !self.blurView.hidden && self.blurView.superview != nil);
}

- (BOOL)automationHasMatchingBlurFrame {
    if (!self.blurView) return YES;
    CGRect bb = self.blurView.bounds;
    CGRect db = self.bounds;
    return CGRectIsEmpty(db) || (fabs(CGRectGetWidth(bb) - CGRectGetWidth(db)) <= 0.5 &&
                                 fabs(CGRectGetHeight(bb) - CGRectGetHeight(db)) <= 0.5);
}

- (BOOL)automationChromeClipsToBounds {
    return self.chromeContainer.clipsToBounds;
}

- (BOOL)automationPresentationHasSafeCornerMargin {
    NSArray<CALayer *> *layers = self.blurView ? @[self.chromeContainer.layer, self.blurView.layer] : @[self.chromeContainer.layer];
    for (CALayer *layer in layers) {
        CALayer *pres = (CALayer *)layer.presentationLayer ?: layer;
        CGSize sz = pres.bounds.size;
        if (sz.width <= 0.5 || sz.height <= 0.5) continue;
        CGFloat minDim = MIN(sz.width, sz.height);
        if (minDim < 2.0 * pres.cornerRadius + 0.5) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)automationHasNonOverlappingVisibleStackItems {
    CGRect prevRect = CGRectNull;
    BOOL horizontal = BNDockModeIsHorizontal(self.layoutMode);
    NSInteger visibleCount = 0;
    for (UIView *sub in self.stack.arrangedSubviews) {
        if (sub.hidden) continue;
        CGRect frameInDock = [self convertRect:sub.bounds fromView:sub];
        if (CGRectGetWidth(frameInDock) <= 0.5 || CGRectGetHeight(frameInDock) <= 0.5) return NO;
        if (!CGRectContainsRect(CGRectInset(self.bounds, -0.5, -0.5), frameInDock)) return NO;
        if (!CGRectIsNull(prevRect)) {
            if (horizontal) {
                if (CGRectGetMinX(frameInDock) < CGRectGetMaxX(prevRect) - 0.5) return NO;
            } else {
                if (CGRectGetMinY(frameInDock) < CGRectGetMaxY(prevRect) - 0.5) return NO;
            }
        }
        prevRect = frameInDock;
        visibleCount++;
    }
    return visibleCount >= 4;
}

- (BOOL)automationHasStaleBackdropOrChromeAnimations {
    if (self.chromeContainer.layer.animationKeys.count > 0) return YES;
    if (BNLayerTreeHasAnimations(self.blurView.layer)) return YES;
    if (BNLayerTreeHasAnimations(self.tintOverlayView.layer)) return YES;
    return NO;
}

- (CGRect)automationBlurFrame {
    return self.blurView ? self.blurView.frame : CGRectZero;
}

- (CGRect)automationChromeBounds {
    return self.chromeContainer.bounds;
}
#endif

- (void)handleEdgePeekTap:(UITapGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateEnded) return;
    if (!self.edgeHidden || BNDockModeIsHorizontal(self.layoutMode)) return;
    if ([self.delegate respondsToSelector:@selector(dock:didToggleEdgeHidden:)]) {
        [self.delegate dock:self didToggleEdgeHidden:NO];
    } else {
        [self setEdgeHidden:NO animated:YES];
    }
}

- (void)handleCapsuleSwipe:(UISwipeGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateEnded || self.dragging) return;
    BOOL horizontal = BNDockModeIsHorizontal(self.layoutMode);
    if (gr.direction == UISwipeGestureRecognizerDirectionDown ||
        gr.direction == UISwipeGestureRecognizerDirectionUp) {
        if (horizontal || self.edgeHidden) return;
        BOOL nextCapsule = (gr.direction == UISwipeGestureRecognizerDirectionDown);
        if (nextCapsule == self.capsuleMode) return;
        if ([self.delegate respondsToSelector:@selector(dock:didToggleCapsuleMode:)]) {
            [self.delegate dock:self didToggleCapsuleMode:nextCapsule];
        } else {
            [self setCapsuleMode:nextCapsule animated:YES];
        }
        return;
    }
    if (gr.direction == UISwipeGestureRecognizerDirectionLeft ||
        gr.direction == UISwipeGestureRecognizerDirectionRight) {
        if (horizontal) {
            BOOL nextCapsule = (gr.direction == UISwipeGestureRecognizerDirectionRight);
            if (nextCapsule == self.capsuleMode) return;
            if ([self.delegate respondsToSelector:@selector(dock:didToggleCapsuleMode:)]) {
                [self.delegate dock:self didToggleCapsuleMode:nextCapsule];
            } else {
                [self setCapsuleMode:nextCapsule animated:YES];
            }
            return;
        }
        BOOL rightRail = (self.layoutMode == BNDockLayoutModeRightRail);
        BOOL isInward = (rightRail && gr.direction == UISwipeGestureRecognizerDirectionLeft) ||
                        (!rightRail && gr.direction == UISwipeGestureRecognizerDirectionRight);
        if (isInward) {
            if (self.edgeHidden) {
                if ([self.delegate respondsToSelector:@selector(dock:didToggleEdgeHidden:)]) {
                    [self.delegate dock:self didToggleEdgeHidden:NO];
                } else {
                    [self setEdgeHidden:NO animated:YES];
                }
            } else if (!self.capsuleMode && !self.expanded) {
                if ([self.delegate respondsToSelector:@selector(dock:didSetExpanded:)]) {
                    [self.delegate dock:self didSetExpanded:YES];
                } else if ([self.delegate respondsToSelector:@selector(dockDidToggleCompact:)]) {
                    [self.delegate dockDidToggleCompact:self];
                }
            }
        } else {
            if (!self.edgeHidden && !self.capsuleMode && self.expanded) {
                if ([self.delegate respondsToSelector:@selector(dock:didSetExpanded:)]) {
                    [self.delegate dock:self didSetExpanded:NO];
                } else if ([self.delegate respondsToSelector:@selector(dockDidToggleCompact:)]) {
                    [self.delegate dockDidToggleCompact:self];
                }
            } else if (!self.edgeHidden) {
                if ([self.delegate respondsToSelector:@selector(dock:didToggleEdgeHidden:)]) {
                    [self.delegate dock:self didToggleEdgeHidden:YES];
                } else {
                    [self setEdgeHidden:YES animated:YES];
                }
            }
        }
    }
}

- (void)handleDragLongPress:(UILongPressGestureRecognizer *)gr {
    CGPoint pt = [gr locationInView:self.window ?: self.superview];
    if (gr.state == UIGestureRecognizerStateBegan) {
        for (BNDockItemView *item in self.items) {
            [item cancelTrackingWithEvent:nil];
            item.highlighted = NO;
            [item.iconView.layer removeAllAnimations];
            [item.layer removeAnimationForKey:@"opacity"];
            item.iconView.transform = CGAffineTransformIdentity;
            if (!item.hidden) {
                item.alpha = 1.0;
            }
        }
        self.dragging = YES;
        if ([self.delegate respondsToSelector:@selector(dockDidBeginDragging:atPointInWindow:)]) {
            [self.delegate dockDidBeginDragging:self atPointInWindow:pt];
        }
    } else if (gr.state == UIGestureRecognizerStateChanged) {
        if ([self.delegate respondsToSelector:@selector(dock:didDragToPointInWindow:)]) {
            [self.delegate dock:self didDragToPointInWindow:pt];
        }
    } else if (gr.state == UIGestureRecognizerStateEnded) {
        self.dragging = NO;
        if ([self.delegate respondsToSelector:@selector(dock:didEndDraggingAtPointInWindow:cancelled:)]) {
            [self.delegate dock:self didEndDraggingAtPointInWindow:pt cancelled:NO];
        }
    } else if (gr.state == UIGestureRecognizerStateCancelled || gr.state == UIGestureRecognizerStateFailed) {
        self.dragging = NO;
        if ([self.delegate respondsToSelector:@selector(dock:didEndDraggingAtPointInWindow:cancelled:)]) {
            [self.delegate dock:self didEndDraggingAtPointInWindow:pt cancelled:YES];
        }
    }
}

- (void)applyTheme {
#if BN_AUTOMATION
    CFTimeInterval t0 = CACurrentMediaTime();
#endif
    [self updateChromeForCurrentMode];
#if BN_AUTOMATION
    CFTimeInterval t1 = CACurrentMediaTime();
#endif
    BNTheme *theme = [BNTheme sharedTheme];
    self.statusDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    self.timeLabel.textColor = [theme color:BNColorRoleTextPrimary];
    if (self.hasBatterySample) {
        [self applyStatusThemeColors];
    } else {
        [self updateStatusTimeAndBattery];
    }
    self.divider.backgroundColor = [theme color:BNColorRoleSeparator];
    self.capsuleGripBar.backgroundColor = [theme color:BNColorRoleSeparator];
    self.edgePeekBar.backgroundColor = [[theme color:BNColorRoleTextSecondary] colorWithAlphaComponent:0.65];
    self.themeButton.iconName = theme.isDark ? @"sun" : @"moon";
    [self.themeButton applyTheme];
#if BN_AUTOMATION
    CFTimeInterval t2 = CACurrentMediaTime();
#endif
    for (BNDockItemView *item in self.items) [item applyTheme];
    if (self.scrubbing) {
        [self applyScrubTargetsAppearance];
    }
    UIColor *indicatorBg = [theme color:BNColorRoleAccentSoft];
    if (self.window != nil && !self.edgeHidden && !self.selectionIndicator.hidden && ![theme reduceMotion]) {
        [UIView animateWithDuration:BNMotionPress
                              delay:0
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            self.selectionIndicator.backgroundColor = indicatorBg;
        } completion:nil];
    } else {
        self.selectionIndicator.backgroundColor = indicatorBg;
    }
#if BN_AUTOMATION
    CFTimeInterval t3 = CACurrentMediaTime();
    self.qaLastChromeMs = (t1 - t0) * 1000.0;
    self.qaLastStatusMs = (t2 - t1) * 1000.0;
    self.qaLastItemsMs = (t3 - t2) * 1000.0;
    self.qaLastApplyThemeMs = (t3 - t0) * 1000.0;
#endif
}

@end
