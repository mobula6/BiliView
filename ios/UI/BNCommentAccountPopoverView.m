#import "BNCommentAccountPopoverView.h"
#import "BNTheme.h"
#import "BNAccountSession.h"
#import "BNImageLoader.h"

@interface BNPopoverAccountRowButton : UIButton
@property (nonatomic, assign) NSInteger slotIndex;
@property (nonatomic, assign) BOOL isAddRow;
@property (nonatomic, assign) BOOL rowSelected;
@property (nonatomic, assign) BOOL rowExpired;
@end

@implementation BNPopoverAccountRowButton
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.72 : 1.0;
}
@end

@interface BNCommentAccountPopoverView ()
@property (nonatomic, strong) UIButton *backdropButton;
@property (nonatomic, strong) UIView *panelShadowWrapper;
@property (nonatomic, strong) UIView *panelGlassClipView;
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIView *tintOverlayView;
@property (nonatomic, strong) UIView *borderOverlayView;
@property (nonatomic, strong) UIView *contentContainer;
@property (nonatomic, assign) CGRect anchorRect;
@property (nonatomic, assign) NSInteger selectedSlot;
@property (nonatomic, copy, nullable) void (^selectHandler)(NSInteger slot);
@property (nonatomic, copy, nullable) void (^addAccountHandler)(NSInteger targetSlot);
@property (nonatomic, copy, nullable) void (^dismissHandler)(void);
@property (nonatomic, assign) BOOL dismissing;
@property (nonatomic, assign) CGFloat popoverWidth;
@property (nonatomic, assign) CGFloat popoverHeight;
@end

@implementation BNCommentAccountPopoverView

+ (instancetype)presentInView:(UIView *)hostView
                   anchorRect:(CGRect)anchorRect
                 selectedSlot:(NSInteger)selectedSlot
                selectHandler:(void (^)(NSInteger))selectHandler
            addAccountHandler:(void (^)(NSInteger))addAccountHandler
               dismissHandler:(void (^)(void))dismissHandler {
    BNCommentAccountPopoverView *popover = [[BNCommentAccountPopoverView alloc] initWithFrame:hostView.bounds
                                                                                   anchorRect:anchorRect
                                                                                 selectedSlot:selectedSlot
                                                                                selectHandler:selectHandler
                                                                            addAccountHandler:addAccountHandler
                                                                               dismissHandler:dismissHandler];
    popover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [hostView addSubview:popover];
    [popover animateOpen];
    return popover;
}

- (instancetype)initWithFrame:(CGRect)frame
                   anchorRect:(CGRect)anchorRect
                 selectedSlot:(NSInteger)selectedSlot
                selectHandler:(void (^)(NSInteger))selectHandler
            addAccountHandler:(void (^)(NSInteger))addAccountHandler
               dismissHandler:(void (^)(void))dismissHandler {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    _anchorRect = anchorRect;
    _selectedSlot = selectedSlot;
    _selectHandler = [selectHandler copy];
    _addAccountHandler = [addAccountHandler copy];
    _dismissHandler = [dismissHandler copy];
    _popoverWidth = 232.0;

    _backdropButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _backdropButton.frame = self.bounds;
    _backdropButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _backdropButton.backgroundColor = UIColor.clearColor;
    _backdropButton.accessibilityLabel = @"关闭账号选择菜单";
    [_backdropButton addTarget:self action:@selector(backdropTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_backdropButton];

    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat radius = [theme radius:BNRadiusSurface];
    CGFloat onePx = 1.0 / [UIScreen mainScreen].scale;

    _panelShadowWrapper = [UIView new];
    _panelShadowWrapper.clipsToBounds = NO;
    _panelShadowWrapper.backgroundColor = UIColor.clearColor;
    _panelShadowWrapper.layer.shadowColor = UIColor.blackColor.CGColor;
    _panelShadowWrapper.layer.shadowOffset = CGSizeMake(0, 6);
    _panelShadowWrapper.layer.shadowRadius = 16;
    _panelShadowWrapper.layer.shadowOpacity = 0.0f;
    [self addSubview:_panelShadowWrapper];

    _panelGlassClipView = [UIView new];
    _panelGlassClipView.clipsToBounds = YES;
    _panelGlassClipView.layer.cornerRadius = radius;
    _panelGlassClipView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_panelShadowWrapper addSubview:_panelGlassClipView];

    _blurView = [[UIVisualEffectView alloc] initWithEffect:nil];
    _blurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_panelGlassClipView addSubview:_blurView];

    _tintOverlayView = [UIView new];
    _tintOverlayView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_panelGlassClipView addSubview:_tintOverlayView];

    _contentContainer = [UIView new];
    _contentContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_panelGlassClipView addSubview:_contentContainer];

    _borderOverlayView = [UIView new];
    _borderOverlayView.userInteractionEnabled = NO;
    _borderOverlayView.layer.cornerRadius = radius;
    _borderOverlayView.layer.borderWidth = onePx;
    _borderOverlayView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_panelGlassClipView addSubview:_borderOverlayView];

    [self buildRows];
    [self layoutPopover];
    return self;
}

- (void)buildRows {
    BNTheme *theme = [BNTheme sharedTheme];
    BNAccountSession *session = [BNAccountSession sharedSession];
    NSArray<BNAccountSlotInfo *> *slots = [session displaySlots];

    CGFloat pad = (CGFloat)BNSpace8;
    CGFloat rowHeight = 48.0;
    CGFloat addRowHeight = 42.0;
    CGFloat rowSpacing = (CGFloat)BNSpace4;
    CGFloat innerWidth = self.popoverWidth - pad * 2.0;
    CGFloat cursorY = pad;
    CGFloat controlRadius = [theme radius:BNRadiusControl];
    CGFloat badgeRadius = [theme radius:BNRadiusBadge];
    CGFloat onePx = 1.0 / [UIScreen mainScreen].scale;

    for (NSInteger i = 0; i < (NSInteger)slots.count; i++) {
        BNAccountSlotInfo *info = slots[i];
        BOOL selected = (info.loggedIn && !info.expired && info.slot == self.selectedSlot);

        BNPopoverAccountRowButton *row = [BNPopoverAccountRowButton buttonWithType:UIButtonTypeCustom];
        row.slotIndex = info.slot;
        row.rowSelected = selected;
        row.rowExpired = info.expired;
        row.frame = CGRectMake(pad, cursorY, innerWidth, rowHeight);
        row.layer.cornerRadius = controlRadius;
        row.backgroundColor = selected ? [theme color:BNColorRoleAccentSoft] : UIColor.clearColor;
        [row addTarget:self action:@selector(rowTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_contentContainer addSubview:row];

        CGFloat avatarSide = 28.0;
        UIImageView *avatarView = [[UIImageView alloc] initWithFrame:CGRectMake(BNSpace8, (rowHeight - avatarSide) / 2.0, avatarSide, avatarSide)];
        avatarView.contentMode = UIViewContentModeScaleAspectFill;
        avatarView.clipsToBounds = YES;
        avatarView.userInteractionEnabled = NO;
        avatarView.backgroundColor = [theme color:BNColorRoleControlFill];
        avatarView.layer.borderWidth = onePx;
        avatarView.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
        avatarView.layer.cornerRadius = CGRectGetHeight(avatarView.bounds) / 2.0;
        avatarView.alpha = info.expired ? 0.55 : 1.0;
        [row addSubview:avatarView];

        NSString *name = info.uname.length ? info.uname : (info.isMain ? @"主账号" : @"副账号");
        UILabel *initialLabel = [[UILabel alloc] initWithFrame:avatarView.bounds];
        initialLabel.textAlignment = NSTextAlignmentCenter;
        initialLabel.font = [theme font:BNTextRoleMeta];
        initialLabel.textColor = [theme color:BNColorRoleTextSecondary];
        initialLabel.text = name.length ? [name substringToIndex:1] : @"账";
        initialLabel.userInteractionEnabled = NO;
        [avatarView addSubview:initialLabel];

        if (info.face.length) {
            [[BNImageLoader sharedLoader] loadAvatarAtURL:info.face targetWidth:64 completion:^(UIImage *image) {
                if (!image) return;
                avatarView.image = image;
                initialLabel.hidden = YES;
            }];
        }

        // Right accessory: badge + optional checkmark
        CGFloat trailingX = innerWidth - (CGFloat)BNSpace8;
        if (selected) {
            CGFloat checkSide = (CGFloat)BNIconSizeSmall;
            UIImageView *checkView = [[UIImageView alloc] initWithFrame:CGRectMake(trailingX - checkSide, (rowHeight - checkSide) / 2.0, checkSide, checkSide)];
            checkView.image = [theme iconNamed:@"check" size:BNIconSizeSmall filled:NO];
            checkView.tintColor = [theme color:BNColorRoleAccent];
            checkView.userInteractionEnabled = NO;
            [row addSubview:checkView];
            trailingX -= (checkSide + (CGFloat)BNSpace4);
        }

        NSString *badgeText = info.expired ? @"已过期" : (info.isMain ? @"主号" : @"副号");
        UIFont *badgeFont = [theme font:BNTextRoleBadge];
        CGSize badgeSize = [badgeText sizeWithAttributes:@{NSFontAttributeName: badgeFont}];
        CGFloat pillW = ceil(badgeSize.width) + 10.0;
        CGFloat pillH = 18.0;
        UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(trailingX - pillW, (rowHeight - pillH) / 2.0, pillW, pillH)];
        badge.text = badgeText;
        badge.textAlignment = NSTextAlignmentCenter;
        badge.font = badgeFont;
        badge.clipsToBounds = YES;
        badge.layer.cornerRadius = badgeRadius;
        badge.userInteractionEnabled = NO;
        if (info.expired) {
            badge.backgroundColor = [[theme color:BNColorRoleDanger] colorWithAlphaComponent:0.14];
            badge.textColor = [theme color:BNColorRoleDanger];
        } else if (info.isMain) {
            badge.backgroundColor = [theme color:BNColorRoleAccentSoft];
            badge.textColor = [theme color:BNColorRoleAccent];
        } else {
            badge.backgroundColor = [theme color:BNColorRoleControlFill];
            badge.textColor = [theme color:BNColorRoleTextSecondary];
        }
        [row addSubview:badge];
        trailingX -= (pillW + (CGFloat)BNSpace8);

        CGFloat nameX = CGRectGetMaxX(avatarView.frame) + (CGFloat)BNSpace8;
        CGFloat nameW = MAX(40.0, trailingX - nameX);
        UILabel *nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(nameX, 0.0, nameW, rowHeight)];
        nameLabel.text = name;
        nameLabel.font = [theme font:BNTextRoleButton];
        nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        nameLabel.userInteractionEnabled = NO;
        if (info.expired) {
            nameLabel.textColor = [theme color:BNColorRoleTextTertiary];
        } else {
            nameLabel.textColor = selected ? [theme color:BNColorRoleAccent] : [theme color:BNColorRoleTextPrimary];
        }
        [row addSubview:nameLabel];
        row.accessibilityLabel = [NSString stringWithFormat:@"%@（%@）%@", name, badgeText, selected ? @"，当前已选" : @""];

        cursorY += rowHeight;
        if (i + 1 < (NSInteger)slots.count) {
            cursorY += rowSpacing;
        }
    }

    if (slots.count < 2) {
        cursorY += (CGFloat)BNSpace4;
        UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(pad + (CGFloat)BNSpace4, cursorY, innerWidth - (CGFloat)BNSpace8, onePx)];
        sep.backgroundColor = [[theme color:BNColorRoleSeparator] colorWithAlphaComponent:theme.isDark ? 0.65 : 0.72];
        [_contentContainer addSubview:sep];
        cursorY += (CGFloat)BNSpace4 + onePx;

        NSInteger emptySlot = [session firstAvailableSlotForNewLogin];
        BNPopoverAccountRowButton *addRow = [BNPopoverAccountRowButton buttonWithType:UIButtonTypeCustom];
        addRow.isAddRow = YES;
        addRow.slotIndex = emptySlot;
        addRow.frame = CGRectMake(pad, cursorY, innerWidth, addRowHeight);
        addRow.layer.cornerRadius = controlRadius;
        addRow.backgroundColor = UIColor.clearColor;
        addRow.accessibilityLabel = @"添加第二个账号";
        [addRow addTarget:self action:@selector(rowTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_contentContainer addSubview:addRow];

        CGFloat plusSide = (CGFloat)BNIconSizeSmall;
        UIImageView *plusView = [[UIImageView alloc] initWithFrame:CGRectMake(BNSpace8 + 6.0, (addRowHeight - plusSide) / 2.0, plusSide, plusSide)];
        plusView.image = [theme iconNamed:@"plus" size:BNIconSizeSmall filled:NO];
        plusView.tintColor = [theme color:BNColorRoleAccent];
        plusView.userInteractionEnabled = NO;
        [addRow addSubview:plusView];

        CGFloat titleX = CGRectGetMaxX(plusView.frame) + (CGFloat)BNSpace8 + 6.0;
        UILabel *addLabel = [[UILabel alloc] initWithFrame:CGRectMake(titleX, 0.0, MAX(60.0, innerWidth - titleX - (CGFloat)BNSpace8), addRowHeight)];
        addLabel.text = @"添加第二个账号";
        addLabel.font = [theme font:BNTextRoleButton];
        addLabel.textColor = [theme color:BNColorRoleAccent];
        addLabel.userInteractionEnabled = NO;
        [addRow addSubview:addLabel];

        cursorY += addRowHeight;
    }

    _popoverHeight = cursorY + pad;
}

- (void)layoutPopover {
    CGFloat hostW = CGRectGetWidth(self.bounds);
    CGFloat hostH = CGRectGetHeight(self.bounds);
    CGFloat width = MIN(self.popoverWidth, MAX(180.0, hostW - (CGFloat)BNSpace24));
    CGFloat height = self.popoverHeight;

    CGFloat margin = (CGFloat)BNSpace12;
    CGFloat x = CGRectGetMaxX(self.anchorRect) + (CGFloat)BNSpace12 - width;
    x = MAX(margin, MIN(hostW - width - margin, x));
    CGFloat y = CGRectGetMinY(self.anchorRect) - (CGFloat)BNSpace8 - height;
    if (y < margin) {
        y = MIN(MAX(margin, hostH - height - margin), CGRectGetMaxY(self.anchorRect) + (CGFloat)BNSpace8);
    }

    _panelShadowWrapper.frame = CGRectMake(x, y, width, height);
    _panelGlassClipView.frame = _panelShadowWrapper.bounds;
    _blurView.frame = _panelGlassClipView.bounds;
    _tintOverlayView.frame = _panelGlassClipView.bounds;
    _contentContainer.frame = _panelGlassClipView.bounds;
    _borderOverlayView.frame = _panelGlassClipView.bounds;
}

- (void)animateOpen {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL reduceTransparency = UIAccessibilityIsReduceTransparencyEnabled();
    BOOL reduceMotion = theme.reduceMotion;
    UIBlurEffect *targetBlur = reduceTransparency
        ? nil
        : [UIBlurEffect effectWithStyle:(theme.isDark ? UIBlurEffectStyleDark : UIBlurEffectStyleLight)];
    UIColor *tintColor = reduceTransparency
        ? [theme color:BNColorRoleBackgroundElevated]
        : [theme color:BNColorRoleDockGlassTint];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.panelShadowWrapper.transform = CGAffineTransformIdentity;
    [self layoutPopover];
    self.panelShadowWrapper.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.panelShadowWrapper.bounds
                                                                          cornerRadius:[theme radius:BNRadiusSurface]].CGPath;
    self.blurView.hidden = reduceTransparency;
    self.tintOverlayView.backgroundColor = tintColor;
    self.borderOverlayView.layer.borderColor = [[theme color:BNColorRoleDockGlassBorder] CGColor];
    if (reduceMotion) {
        self.blurView.effect = targetBlur;
        self.tintOverlayView.alpha = 1.0;
        self.borderOverlayView.alpha = 1.0;
        self.contentContainer.alpha = 1.0;
        self.panelShadowWrapper.layer.shadowOpacity = 0.24f;
        [CATransaction commit];
        return;
    }
    self.blurView.effect = nil;
    self.tintOverlayView.alpha = 0.0;
    self.borderOverlayView.alpha = 0.0;
    self.contentContainer.alpha = 0.0;
    self.panelShadowWrapper.layer.shadowOpacity = 0.0f;
    self.panelShadowWrapper.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(0.92, 0.92),
                                                              CGAffineTransformMakeTranslation(0.0, 10.0));
    [CATransaction commit];

    CABasicAnimation *shadowAnim = [CABasicAnimation animationWithKeyPath:@"shadowOpacity"];
    shadowAnim.fromValue = @(0.0f);
    shadowAnim.toValue = @(0.24f);
    shadowAnim.duration = 0.20;
    shadowAnim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [self.panelShadowWrapper.layer addAnimation:shadowAnim forKey:@"bnPopoverShadowOpen"];
    self.panelShadowWrapper.layer.shadowOpacity = 0.24f;

    [UIView animateWithDuration:0.20
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        if (!reduceTransparency) {
            self.blurView.effect = targetBlur;
        }
        self.tintOverlayView.alpha = 1.0;
        self.borderOverlayView.alpha = 1.0;
        self.contentContainer.alpha = 1.0;
        self.panelShadowWrapper.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)backdropTapped {
    [self dismissAnimated:YES];
}

- (void)rowTapped:(BNPopoverAccountRowButton *)sender {
    if (self.dismissing) return;
    NSInteger slot = sender.slotIndex;
    BOOL isAdd = sender.isAddRow || sender.rowExpired;
    void (^selectBlock)(NSInteger) = self.selectHandler;
    void (^addBlock)(NSInteger) = self.addAccountHandler;
    [self dismissAnimated:YES];
    if (isAdd) {
        if (addBlock) addBlock(slot);
    } else {
        if (selectBlock) selectBlock(slot);
    }
}

- (void)dismissAnimated:(BOOL)animated {
    if (self.dismissing) return;
    self.dismissing = YES;
    self.userInteractionEnabled = NO;
    void (^onDismiss)(void) = self.dismissHandler;
    self.dismissHandler = nil;
    self.selectHandler = nil;
    self.addAccountHandler = nil;

    BOOL reduceMotion = [BNTheme sharedTheme].reduceMotion;
    if (!animated || reduceMotion) {
        [self removeFromSuperview];
        if (onDismiss) onDismiss();
        return;
    }

    CABasicAnimation *shadowAnim = [CABasicAnimation animationWithKeyPath:@"shadowOpacity"];
    shadowAnim.fromValue = @(self.panelShadowWrapper.layer.shadowOpacity);
    shadowAnim.toValue = @(0.0f);
    shadowAnim.duration = 0.16;
    shadowAnim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
    [self.panelShadowWrapper.layer addAnimation:shadowAnim forKey:@"bnPopoverShadowClose"];
    self.panelShadowWrapper.layer.shadowOpacity = 0.0f;

    [UIView animateWithDuration:0.16
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                     animations:^{
        self.blurView.effect = nil;
        self.tintOverlayView.alpha = 0.0;
        self.borderOverlayView.alpha = 0.0;
        self.contentContainer.alpha = 0.0;
        self.panelShadowWrapper.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(0.92, 0.92),
                                                                  CGAffineTransformMakeTranslation(0.0, 10.0));
    } completion:^(BOOL finished) {
        (void)finished;
        [self removeFromSuperview];
        if (onDismiss) onDismiss();
    }];
}

@end
