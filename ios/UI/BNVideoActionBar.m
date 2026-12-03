#import "BNVideoActionBar.h"
#import "BNTheme.h"
#import "BNComponents.h"
#import "BNAutomation.h"
#import "BNTrace.h"

static void BNExtractRGBA(UIColor *color, CGFloat *r, CGFloat *g, CGFloat *b, CGFloat *a) {
    if ([color getRed:r green:g blue:b alpha:a]) return;
    CGFloat w = 0;
    if ([color getWhite:&w alpha:a]) {
        *r = w; *g = w; *b = w;
        return;
    }
    *r = 0; *g = 0; *b = 0; *a = 1;
}

static UIColor *BNBlendColor(UIColor *from, UIColor *to, CGFloat t) {
    CGFloat p = MAX(0, MIN(1, t));
    CGFloat r1, g1, b1, a1, r2, g2, b2, a2;
    BNExtractRGBA(from, &r1, &g1, &b1, &a1);
    BNExtractRGBA(to, &r2, &g2, &b2, &a2);
    return [UIColor colorWithRed:(r1 + (r2 - r1) * p)
                           green:(g1 + (g2 - g1) * p)
                            blue:(b1 + (b2 - b1) * p)
                           alpha:(a1 + (a2 - a1) * p)];
}

@interface BNSocialButton : UIControl
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) CAShapeLayer *chargeTrackLayer;
@property (nonatomic, strong) CAShapeLayer *chargeRingLayer;
@property (nonatomic, copy) NSString *iconName;
@property (nonatomic, assign) BOOL active;
@property (nonatomic, assign) BOOL pending;
@property (nonatomic, assign) BOOL chargingVisualActive;
- (instancetype)initWithIcon:(NSString *)icon title:(NSString *)title;
- (void)setTitle:(NSString *)title;
- (void)setChargeProgress:(CGFloat)progress active:(BOOL)active;
- (void)retractChargeRingAnimated;
- (void)playBurstWithAccentColor:(UIColor *)accent goldColor:(UIColor *)goldColor reduceMotion:(BOOL)reduceMotion;
- (void)applyTheme;
@end

@implementation BNSocialButton
- (instancetype)initWithIcon:(NSString *)icon title:(NSString *)title {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    _iconName = icon;
    self.layer.masksToBounds = NO;

    _chargeTrackLayer = [CAShapeLayer layer];
    _chargeTrackLayer.fillColor = UIColor.clearColor.CGColor;
    _chargeTrackLayer.lineWidth = 2.5;
    _chargeTrackLayer.hidden = YES;
    [self.layer addSublayer:_chargeTrackLayer];

    _chargeRingLayer = [CAShapeLayer layer];
    _chargeRingLayer.fillColor = UIColor.clearColor.CGColor;
    _chargeRingLayer.lineWidth = 2.5;
    _chargeRingLayer.lineCap = kCALineCapRound;
    _chargeRingLayer.strokeStart = 0;
    _chargeRingLayer.strokeEnd = 0;
    _chargeRingLayer.hidden = YES;
    [self.layer addSublayer:_chargeRingLayer];

    _iconView = [UIImageView new];
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    _iconView.userInteractionEnabled = NO;
    [self addSubview:_iconView];
    _titleLabel = [UILabel new];
    _titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleMicro];
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _titleLabel.adjustsFontSizeToFitWidth = YES;
    _titleLabel.minimumScaleFactor = 0.85;
    _titleLabel.userInteractionEnabled = NO;
    [self addSubview:_titleLabel];
    [self setTitle:title];
    [self applyTheme];
    return self;
}
- (void)setTitle:(NSString *)title {
    _titleLabel.text = title;
    self.accessibilityLabel = title;
}
- (void)setActive:(BOOL)active {
    _active = active;
    [self applyTheme];
}
- (void)setPending:(BOOL)pending {
    _pending = pending;
    self.alpha = pending ? 0.55 : 1.0;
    self.userInteractionEnabled = !pending;
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    if (self.chargingVisualActive || self.pending) return;
    if ([BNTheme sharedTheme].reduceMotion) {
        self.alpha = highlighted ? 0.65 : 1.0;
        return;
    }
    [UIView animateWithDuration:BNMotionPress
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.alpha = highlighted ? 0.68 : 1.0;
        self.iconView.transform = highlighted ? CGAffineTransformMakeScale(0.90, 0.90) : CGAffineTransformIdentity;
    } completion:nil];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    CGPoint iconCenter = CGPointMake(width / 2.0, 20.0);
    CGFloat iconSide = 28.0;
    CGAffineTransform savedTransform = self.iconView.transform;
    self.iconView.transform = CGAffineTransformIdentity;
    self.iconView.frame = CGRectMake(floor(iconCenter.x - iconSide / 2.0),
                                     floor(iconCenter.y - iconSide / 2.0),
                                     iconSide,
                                     iconSide);
    self.iconView.transform = savedTransform;
    self.titleLabel.frame = CGRectMake(2.0, 38.0, MAX(0.0, width - 4.0), 16.0);

    UIBezierPath *ringPath = [UIBezierPath bezierPathWithArcCenter:iconCenter
                                                            radius:17.5
                                                        startAngle:-M_PI_2
                                                          endAngle:-M_PI_2 + M_PI * 2.0
                                                         clockwise:YES];
    self.chargeTrackLayer.frame = self.bounds;
    self.chargeTrackLayer.path = ringPath.CGPath;
    self.chargeRingLayer.frame = self.bounds;
    self.chargeRingLayer.path = ringPath.CGPath;
}

- (void)setChargeProgress:(CGFloat)progress active:(BOOL)active {
    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *accent = [theme color:BNColorRoleAccent];
    UIColor *baseTint = self.active ? accent : [theme color:BNColorRoleTextSecondary];
    if (!active) {
        self.chargingVisualActive = NO;
        [self.chargeRingLayer removeAllAnimations];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.chargeRingLayer.strokeEnd = 0;
        self.chargeRingLayer.hidden = YES;
        self.chargeTrackLayer.hidden = YES;
        [CATransaction commit];
        self.iconView.transform = CGAffineTransformIdentity;
        self.iconView.tintColor = baseTint;
        return;
    }
    self.chargingVisualActive = YES;
    CGFloat clamped = MAX(0, MIN(1, progress));
    [self.chargeRingLayer removeAnimationForKey:@"retract"];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.chargeTrackLayer.strokeColor = [accent colorWithAlphaComponent:0.18].CGColor;
    self.chargeRingLayer.strokeColor = accent.CGColor;
    self.chargeTrackLayer.hidden = NO;
    self.chargeRingLayer.hidden = NO;
    self.chargeRingLayer.strokeEnd = clamped;
    [CATransaction commit];

    CGFloat scale = 1.0 + 0.14 * clamped;
    self.iconView.transform = CGAffineTransformMakeScale(scale, scale);
    self.iconView.tintColor = BNBlendColor(baseTint, accent, clamped);
}

- (void)retractChargeRingAnimated {
    if (!self.chargingVisualActive) {
        [self setChargeProgress:0 active:NO];
        return;
    }
    self.chargingVisualActive = NO;
    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *baseTint = self.active ? [theme color:BNColorRoleAccent] : [theme color:BNColorRoleTextSecondary];
    CGFloat currentStroke = self.chargeRingLayer.strokeEnd;
    if ([theme reduceMotion]) {
        [self setChargeProgress:0 active:NO];
        return;
    }
    [CATransaction begin];
    __weak typeof(self) weakSelf = self;
    [CATransaction setCompletionBlock:^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.chargingVisualActive) return;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.chargeTrackLayer.hidden = YES;
        self.chargeRingLayer.hidden = YES;
        self.chargeRingLayer.strokeEnd = 0;
        [CATransaction commit];
    }];
    CABasicAnimation *retract = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
    retract.fromValue = @(currentStroke);
    retract.toValue = @(0.0);
    retract.duration = BNMotionRelease;
    retract.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [self.chargeRingLayer addAnimation:retract forKey:@"retract"];
    self.chargeRingLayer.strokeEnd = 0;
    [CATransaction commit];

    [UIView animateWithDuration:BNMotionRelease delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.iconView.transform = CGAffineTransformIdentity;
        self.iconView.tintColor = baseTint;
    } completion:nil];
}

- (void)playBurstWithAccentColor:(UIColor *)accent goldColor:(UIColor *)goldColor reduceMotion:(BOOL)reduceMotion {
    self.chargingVisualActive = NO;
    [self.chargeRingLayer removeAllAnimations];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.chargeTrackLayer.hidden = YES;
    self.chargeRingLayer.hidden = YES;
    self.chargeRingLayer.strokeEnd = 0;
    [CATransaction commit];
    self.iconView.transform = CGAffineTransformIdentity;
    self.iconView.tintColor = accent;

    if (reduceMotion) {
        [UIView animateWithDuration:BNMotionPress animations:^{
            self.alpha = 0.72;
        } completion:^(BOOL finished) {
            (void)finished;
            self.alpha = self.pending ? 0.55 : 1.0;
        }];
        return;
    }

    CGPoint center = CGPointMake(CGRectGetWidth(self.bounds) / 2.0, 21.0);
    // 1. Expanding outer pink ring flash.
    CAShapeLayer *flashRing = [CAShapeLayer layer];
    flashRing.bounds = CGRectMake(0, 0, 36, 36);
    flashRing.position = center;
    flashRing.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0.5, 0.5, 35, 35)].CGPath;
    flashRing.fillColor = UIColor.clearColor.CGColor;
    flashRing.strokeColor = accent.CGColor;
    flashRing.lineWidth = 2.5;
    [self.layer addSublayer:flashRing];

    CABasicAnimation *ringScale = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    ringScale.fromValue = @(0.95);
    ringScale.toValue = @(1.65);
    CABasicAnimation *ringFade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    ringFade.fromValue = @(0.92);
    ringFade.toValue = @(0.0);
    CAAnimationGroup *ringGroup = [CAAnimationGroup animation];
    ringGroup.animations = @[ringScale, ringFade];
    ringGroup.duration = 0.42;
    ringGroup.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    ringGroup.removedOnCompletion = NO;
    ringGroup.fillMode = kCAFillModeForwards;

    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        [flashRing removeFromSuperlayer];
    }];
    [flashRing addAnimation:ringGroup forKey:@"burstRing"];
    [CATransaction commit];

    // 2. Radiating accent + gold particle dots.
    const NSInteger particleCount = 8;
    for (NSInteger i = 0; i < particleCount; i++) {
        BOOL gold = (i % 2 == 1);
        CGFloat dotSize = gold ? 4.2 : 3.6;
        CALayer *dot = [CALayer layer];
        dot.bounds = CGRectMake(0, 0, dotSize, dotSize);
        dot.cornerRadius = dotSize / 2.0;
        dot.position = center;
        dot.backgroundColor = (gold ? goldColor : accent).CGColor;
        [self.layer addSublayer:dot];

        CGFloat angle = (CGFloat)i * (M_PI * 2.0 / (CGFloat)particleCount) + 0.24;
        CGFloat dist = gold ? 25.0 : 20.0;
        CGPoint endPos = CGPointMake(center.x + cos(angle) * dist, center.y + sin(angle) * dist);

        CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position"];
        move.fromValue = [NSValue valueWithCGPoint:center];
        move.toValue = [NSValue valueWithCGPoint:endPos];
        CABasicAnimation *dotScale = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        dotScale.fromValue = @(1.15);
        dotScale.toValue = @(0.25);
        CAKeyframeAnimation *dotAlpha = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        dotAlpha.values = @[@(1.0), @(0.95), @(0.0)];
        dotAlpha.keyTimes = @[@(0.0), @(0.45), @(1.0)];

        CAAnimationGroup *dotGroup = [CAAnimationGroup animation];
        dotGroup.animations = @[move, dotScale, dotAlpha];
        dotGroup.duration = 0.44;
        dotGroup.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        dotGroup.removedOnCompletion = NO;
        dotGroup.fillMode = kCAFillModeForwards;

        [CATransaction begin];
        [CATransaction setCompletionBlock:^{
            [dot removeFromSuperlayer];
        }];
        [dot addAnimation:dotGroup forKey:@"burstDot"];
        [CATransaction commit];
    }

    // 3. Elastic icon spring bounce 0.86 -> 1.24 -> 1.0.
    CAKeyframeAnimation *bounce = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    bounce.values = @[@(0.86), @(1.24), @(0.96), @(1.0)];
    bounce.keyTimes = @[@(0.0), @(0.42), @(0.76), @(1.0)];
    bounce.duration = 0.42;
    bounce.timingFunctions = @[
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
    ];
    [self.iconView.layer addAnimation:bounce forKey:@"burstBounce"];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.iconView.image = [theme iconNamed:self.iconName size:28 filled:YES];
    self.iconView.tintColor = self.active ? [theme color:BNColorRoleAccent] : [theme color:BNColorRoleTextSecondary];
    self.titleLabel.font = [theme font:BNTextRoleMicro];
    self.titleLabel.textColor = self.active ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextSecondary];
    self.backgroundColor = UIColor.clearColor;
    CGFloat zeroRadius = 0.0;
    self.layer.cornerRadius = zeroRadius;
    self.chargeTrackLayer.strokeColor = [[theme color:BNColorRoleAccent] colorWithAlphaComponent:0.18].CGColor;
    self.chargeRingLayer.strokeColor = [theme color:BNColorRoleAccent].CGColor;
}
@end

@interface BNVideoActionBar ()
@property (nonatomic, strong) BNSocialButton *likeButton;
@property (nonatomic, strong) BNSocialButton *dislikeButton;
@property (nonatomic, strong) BNSocialButton *coinButton;
@property (nonatomic, strong) BNSocialButton *favoriteButton;
@property (nonatomic, strong) BNSocialButton *shareButton;
@property (nonatomic, assign) BOOL suppressNextLikeTap;
@property (nonatomic, strong, nullable) CADisplayLink *tripleDisplayLink;
@property (nonatomic, assign) CFTimeInterval tripleChargeStartedAt;
@property (nonatomic, assign) BOOL tripleCharging;
@property (nonatomic, assign) BOOL tripleCompletedThisPress;
@property (nonatomic, assign) BOOL triplePreviewMode;
@end

@implementation BNVideoActionBar
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _likeButton = [[BNSocialButton alloc] initWithIcon:@"thumb-up" title:@"点赞"];
    _dislikeButton = [[BNSocialButton alloc] initWithIcon:@"thumb-down" title:@"不喜欢"];
    _coinButton = [[BNSocialButton alloc] initWithIcon:@"coin" title:@"投币"];
    _favoriteButton = [[BNSocialButton alloc] initWithIcon:@"star" title:@"收藏"];
    _shareButton = [[BNSocialButton alloc] initWithIcon:@"share" title:@"转发"];
    for (BNSocialButton *button in @[_likeButton, _dislikeButton, _coinButton, _favoriteButton, _shareButton]) {
        [self addSubview:button];
        [button addTarget:self action:@selector(buttonTapped:) forControlEvents:UIControlEventTouchUpInside];
    }
    UILongPressGestureRecognizer *triplePress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(likeLongPressed:)];
    triplePress.minimumPressDuration = 0.22;
    [_likeButton addGestureRecognizer:triplePress];
    _likeButton.accessibilityHint = @"长按一键三连";
    _likeButton.tag = BNSocialActionLike;
    _dislikeButton.tag = BNSocialActionDislike;
    _coinButton.tag = BNSocialActionCoin;
    _favoriteButton.tag = BNSocialActionFavorite;
    _shareButton.tag = BNSocialActionShare;
    [self applyTheme];
    return self;
}
- (void)dealloc {
    [self invalidateTripleDisplayLink];
}
- (void)willMoveToWindow:(UIWindow *)newWindow {
    [super willMoveToWindow:newWindow];
    if (!newWindow) {
        [self cancelTripleChargeWithRetract:NO];
    }
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat colWidth = CGRectGetWidth(self.bounds) / 5.0;
    CGFloat height = CGRectGetHeight(self.bounds);
    NSArray *buttons = @[self.likeButton, self.dislikeButton, self.coinButton, self.favoriteButton, self.shareButton];
    for (NSInteger index = 0; index < (NSInteger)buttons.count; index++) {
        BNSocialButton *button = buttons[index];
        button.frame = CGRectMake(index * colWidth, 0, colWidth, height);
    }
}
- (void)applySocial:(BNVideoSocial *)social {
    [self.likeButton setTitle:social.likeCount > 0 ? BNFormatCount(social.likeCount) : @"点赞"];
    self.likeButton.active = social.liked;
    self.likeButton.pending = social.likePending;
    [self.dislikeButton setTitle:@"不喜欢"];
    self.dislikeButton.active = social.disliked;
    self.dislikeButton.pending = social.likePending;
    NSString *coinTitle = social.coinCount > 0
        ? BNFormatCount(social.coinCount)
        : (social.coinGiven > 0 ? [NSString stringWithFormat:@"已投 %lld", social.coinGiven] : @"投币");
    [self.coinButton setTitle:coinTitle];
    self.coinButton.active = social.coinGiven > 0;
    self.coinButton.pending = social.coinPending;
    NSString *favTitle = social.favoriteCount > 0
        ? BNFormatCount(social.favoriteCount)
        : (social.favorited ? @"已收藏" : @"收藏");
    [self.favoriteButton setTitle:favTitle];
    self.favoriteButton.active = social.favorited;
    self.favoriteButton.pending = social.favoritePending;
    self.favoriteButton.iconName = @"star";
    [self.shareButton setTitle:social.shareCount > 0 ? BNFormatCount(social.shareCount) : @"转发"];
}
- (void)buttonTapped:(BNSocialButton *)button {
    if (button.pending) return;
    if (button == self.likeButton && self.suppressNextLikeTap) {
        self.suppressNextLikeTap = NO;
        return;
    }
    if (self.actionHandler) self.actionHandler((BNSocialAction)button.tag);
}
- (void)invalidateTripleDisplayLink {
    if (self.tripleDisplayLink) {
        [self.tripleDisplayLink invalidate];
        self.tripleDisplayLink = nil;
    }
}
- (void)startTripleChargePreview:(BOOL)previewOnly {
    [self cancelTripleChargeWithRetract:NO];
    self.triplePreviewMode = previewOnly;
    self.tripleCompletedThisPress = NO;
    self.tripleCharging = YES;
    self.tripleChargeStartedAt = CACurrentMediaTime();
    [self layoutIfNeeded];
    for (BNSocialButton *btn in @[self.likeButton, self.coinButton, self.favoriteButton]) {
        [btn setChargeProgress:0.0 active:YES];
    }
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tripleChargeTick:)];
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.tripleDisplayLink = link;
}
- (void)cancelTripleChargeWithRetract:(BOOL)animated {
    [self invalidateTripleDisplayLink];
    self.tripleCharging = NO;
    self.triplePreviewMode = NO;
    for (BNSocialButton *btn in @[self.likeButton, self.coinButton, self.favoriteButton]) {
        if (animated) [btn retractChargeRingAnimated];
        else [btn setChargeProgress:0 active:NO];
    }
}
- (void)tripleChargeTick:(CADisplayLink *)link {
    (void)link;
    if (!self.tripleCharging) {
        [self invalidateTripleDisplayLink];
        return;
    }
    CGFloat progress = MIN(1.0, (CACurrentMediaTime() - self.tripleChargeStartedAt) / 1.10);
    for (BNSocialButton *btn in @[self.likeButton, self.coinButton, self.favoriteButton]) {
        [btn setChargeProgress:progress active:YES];
    }
    if (progress >= 1.0) {
        BOOL previewOnly = self.triplePreviewMode;
        [self invalidateTripleDisplayLink];
        self.tripleCharging = NO;
        self.triplePreviewMode = NO;
        self.tripleCompletedThisPress = YES;
        if (!previewOnly && [UIImpactFeedbackGenerator class]) {
            UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
            [feedback impactOccurred];
        }
        BNTheme *theme = [BNTheme sharedTheme];
        UIColor *accent = [theme color:BNColorRoleAccent];
        UIColor *gold = [theme color:BNColorRoleCoinGold];
        BOOL reduce = theme.reduceMotion;
        for (BNSocialButton *btn in @[self.likeButton, self.coinButton, self.favoriteButton]) {
            [btn playBurstWithAccentColor:accent goldColor:gold reduceMotion:reduce];
        }
        if (previewOnly) {
            BNTrace(@"social triple_preview burst");
        } else if (self.tripleActionHandler) {
            self.tripleActionHandler();
        }
    }
}
- (void)likeLongPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.suppressNextLikeTap = YES;
        if (self.likeButton.pending || self.tripleCharging) return;
        if ([UIImpactFeedbackGenerator class]) {
            UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
            [feedback impactOccurred];
        }
        [self startTripleChargePreview:NO];
    } else if (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled ||
               gesture.state == UIGestureRecognizerStateFailed) {
        if (!self.tripleCompletedThisPress) {
            [self cancelTripleChargeWithRetract:YES];
        }
        self.tripleCompletedThisPress = NO;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            self.suppressNextLikeTap = NO;
        });
    }
}
- (void)playTriplePreviewAnimationForTesting {
    if (!BNAutomationEnabled()) return;
    BNTrace(@"social triple_preview start");
    [self startTripleChargePreview:YES];
}
- (void)applyTheme {
    self.backgroundColor = UIColor.clearColor;
    CGFloat zeroRadius = 0.0;
    self.layer.cornerRadius = zeroRadius;
    self.layer.borderWidth = 0.0;
    for (BNSocialButton *button in @[self.likeButton, self.dislikeButton, self.coinButton, self.favoriteButton, self.shareButton]) {
        [button applyTheme];
    }
}
@end
