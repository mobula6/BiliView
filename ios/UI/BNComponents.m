#import "BNComponents.h"
#import "BNTheme.h"
#import "BNModels.h"
#import "BNImageLoader.h"
#import "BNBackgroundManager.h"

#pragma mark - Icon button

@implementation BNIconButton

- (instancetype)initWithIcon:(NSString *)icon size:(NSInteger)size {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    _iconName = icon.copy;
    _iconSize = size;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.adjustsImageWhenHighlighted = NO;
    self.imageView.contentMode = UIViewContentModeScaleAspectFit;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    [self addTarget:self action:@selector(touchDown) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [self addTarget:self action:@selector(touchUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    [self applyTheme];
    [NSLayoutConstraint activateConstraints:@[
        [self.widthAnchor constraintGreaterThanOrEqualToConstant:BNTouchTargetMin],
        [self.heightAnchor constraintGreaterThanOrEqualToConstant:BNTouchTargetMin],
    ]];
    return self;
}

- (void)setIconName:(NSString *)iconName {
    _iconName = iconName.copy;
    [self applyTheme];
}

- (void)setIconSize:(NSInteger)iconSize {
    if (_iconSize == iconSize) return;
    _iconSize = iconSize;
    [self applyTheme];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    UIImage *image = [theme iconNamed:self.iconName size:self.iconSize filled:NO];
    if ([self imageForState:UIControlStateNormal] != image) {
        [self setImage:image forState:UIControlStateNormal];
    }
    self.tintColor = [theme color:BNColorRoleTextSecondary];
}

- (void)touchDown {
    if ([BNTheme sharedTheme].reduceMotion) return;
    [UIView animateWithDuration:BNMotionPress delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.transform = CGAffineTransformMakeScale(0.92, 0.92);
        self.alpha = 0.75;
    } completion:nil];
}

- (void)touchUp {
    [UIView animateWithDuration:BNMotionRelease delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.transform = CGAffineTransformIdentity;
        self.alpha = 1;
    } completion:nil];
}

@end

#pragma mark - Badge

@implementation BNBadgeLabel

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.textAlignment = NSTextAlignmentCenter;
    self.layer.masksToBounds = YES;
    [self applyTheme];
    return self;
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.font = [theme monospacedFont:BNTextRoleMicro];
    self.layer.cornerRadius = [theme radius:BNRadiusBadge];
    UIColor *fg = [theme color:BNColorRoleOnMedia];
    if (![self.textColor isEqual:fg]) {
        self.textColor = fg;
    }
    UIColor *bg = [theme color:BNColorRoleMediaScrim];
    if (![self.backgroundColor isEqual:bg]) {
        self.backgroundColor = bg;
    }
}

@end

#pragma mark - Page header

@interface BNPageHeaderView ()
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UIView *trailingContainer;
@property (nonatomic, strong) BNIconButton *backButton;
@property (nonatomic, strong) NSLayoutConstraint *titleLeading;
@property (nonatomic, strong) NSLayoutConstraint *titleLeadingWithBack;
@property (nonatomic, strong) NSLayoutConstraint *detailToTrailing;
@property (nonatomic, strong) NSLayoutConstraint *detailToEdge;
@end

@implementation BNPageHeaderView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _backButton = [[BNIconButton alloc] initWithIcon:@"chevron-left" size:BNIconSizeRegular];
    _backButton.accessibilityLabel = @"返回";
    _backButton.hidden = YES;
    _backButton.imageEdgeInsets = UIEdgeInsetsMake(0, -10, 0, 10);
    [_backButton addTarget:self action:@selector(backTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_backButton];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.numberOfLines = 1;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:_titleLabel];

    _detailLabel = [UILabel new];
    _detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _detailLabel.textAlignment = NSTextAlignmentRight;
    _detailLabel.numberOfLines = 1;
    [self addSubview:_detailLabel];

    _trailingContainer = [UIView new];
    _trailingContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_trailingContainer];

    _detailToTrailing = [_detailLabel.trailingAnchor constraintEqualToAnchor:_trailingContainer.leadingAnchor constant:-BNSpace12];
    _detailToEdge = [_detailLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor];
    _detailToEdge.active = YES;

    _titleLeading = [_titleLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor];
    _titleLeadingWithBack = [_titleLabel.leadingAnchor constraintEqualToAnchor:_backButton.trailingAnchor constant:-BNSpace4];
    _titleLeading.active = YES;
    [NSLayoutConstraint activateConstraints:@[
        [_backButton.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_backButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_backButton.widthAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_backButton.heightAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_titleLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_detailLabel.leadingAnchor constant:-BNSpace12],
        [_detailLabel.centerYAnchor constraintEqualToAnchor:_titleLabel.centerYAnchor],
        [_detailLabel.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor multiplier:0.5],
        [_trailingContainer.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_trailingContainer.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_trailingContainer.heightAnchor constraintEqualToAnchor:self.heightAnchor],
    ]];
    [self applyTheme];
    return self;
}

- (void)setTitle:(NSString *)title {
    _title = title.copy;
    self.titleLabel.text = title;
    self.accessibilityLabel = title;
}

- (void)setDetail:(NSString *)detail {
    _detail = detail.copy;
    self.detailLabel.text = detail;
    self.detailLabel.hidden = detail.length == 0;
}

- (void)setBackHandler:(void (^)(void))backHandler {
    _backHandler = [backHandler copy];
    self.backButton.hidden = backHandler == nil;
    _titleLeading.active = NO;
    _titleLeadingWithBack.active = NO;
    if (backHandler) _titleLeadingWithBack.active = YES;
    else _titleLeading.active = YES;
    [self setNeedsLayout];
}

- (void)backTapped {
    if (self.backHandler) self.backHandler();
}

- (void)setTrailingView:(UIView *)view {
    [self.trailingContainer.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    self.detailToTrailing.active = NO;
    self.detailToEdge.active = NO;
    if (!view) {
        self.detailToEdge.active = YES;
        return;
    }
    self.detailToTrailing.active = YES;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.trailingContainer addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:self.trailingContainer.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:self.trailingContainer.trailingAnchor],
        [view.centerYAnchor constraintEqualToAnchor:self.trailingContainer.centerYAnchor],
        [view.heightAnchor constraintLessThanOrEqualToAnchor:self.trailingContainer.heightAnchor],
    ]];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.titleLabel.font = [theme font:BNTextRolePageTitle];
    self.detailLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.detailLabel.font = [theme font:BNTextRoleMeta];
    [self.backButton applyTheme];
}

@end

#pragma mark - Subpage header

@interface BNSubpageHeaderView ()
@property (nonatomic, strong) BNIconButton *backButton;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UIView *trailingContainer;
@property (nonatomic, strong) NSLayoutConstraint *detailToTrailing;
@property (nonatomic, strong) NSLayoutConstraint *detailToEdge;
@end

@implementation BNSubpageHeaderView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    _backButton = [[BNIconButton alloc] initWithIcon:@"chevron-left" size:BNIconSizeRegular];
    _backButton.accessibilityLabel = @"返回";
    _backButton.imageEdgeInsets = UIEdgeInsetsMake(0, -10, 0, 10);
    [_backButton addTarget:self action:@selector(backTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_backButton];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.numberOfLines = 1;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:_titleLabel];

    _detailLabel = [UILabel new];
    _detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _detailLabel.textAlignment = NSTextAlignmentRight;
    _detailLabel.numberOfLines = 1;
    [_detailLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self addSubview:_detailLabel];

    _trailingContainer = [UIView new];
    _trailingContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_trailingContainer];

    _detailToTrailing = [_detailLabel.trailingAnchor constraintEqualToAnchor:_trailingContainer.leadingAnchor constant:-BNSpace12];
    _detailToEdge = [_detailLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor];
    _detailToEdge.active = YES;

    [NSLayoutConstraint activateConstraints:@[
        [_backButton.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_backButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_backButton.widthAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_backButton.heightAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:_backButton.trailingAnchor constant:-BNSpace4],
        [_titleLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_detailLabel.leadingAnchor constant:-BNSpace12],
        [_detailLabel.centerYAnchor constraintEqualToAnchor:_titleLabel.centerYAnchor],
        [_detailLabel.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor multiplier:0.45],
        [_trailingContainer.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_trailingContainer.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_trailingContainer.heightAnchor constraintEqualToAnchor:self.heightAnchor],
    ]];
    [self applyTheme];
    return self;
}

- (void)setTitle:(NSString *)title {
    _title = title.copy;
    self.titleLabel.text = title;
    self.accessibilityLabel = title;
}

- (void)setDetail:(NSString *)detail {
    _detail = detail.copy;
    self.detailLabel.text = detail;
    self.detailLabel.hidden = detail.length == 0;
}

- (void)setTrailingView:(UIView *)view {
    [self.trailingContainer.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    self.detailToTrailing.active = NO;
    self.detailToEdge.active = NO;
    if (!view) {
        self.detailToEdge.active = YES;
        return;
    }
    self.detailToTrailing.active = YES;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.trailingContainer addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:self.trailingContainer.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:self.trailingContainer.trailingAnchor],
        [view.centerYAnchor constraintEqualToAnchor:self.trailingContainer.centerYAnchor],
        [view.heightAnchor constraintLessThanOrEqualToAnchor:self.trailingContainer.heightAnchor],
    ]];
}

- (void)backTapped {
    if (self.backHandler) self.backHandler();
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.titleLabel.font = [theme font:BNTextRolePageTitle];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.detailLabel.font = [theme font:BNTextRoleMeta];
    self.detailLabel.textColor = [theme color:BNColorRoleTextTertiary];
    [self.backButton applyTheme];
}

@end

#pragma mark - Shared card / badge styling

@interface BNIconBadgeView ()
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, assign) NSInteger iconSize;
@end

@implementation BNIconBadgeView

- (instancetype)initWithIcon:(NSString *)icon iconSize:(NSInteger)iconSize badgeSide:(CGFloat)badgeSide {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _iconName = icon.copy;
    _iconSize = iconSize;
    self.userInteractionEnabled = NO;
    self.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
    self.clipsToBounds = YES;

    _iconView = [UIImageView new];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    [self addSubview:_iconView];

    [NSLayoutConstraint activateConstraints:@[
        [self.widthAnchor constraintEqualToConstant:badgeSide],
        [self.heightAnchor constraintEqualToConstant:badgeSide],
        [_iconView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_iconView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_iconView.widthAnchor constraintEqualToConstant:iconSize],
        [_iconView.heightAnchor constraintEqualToConstant:iconSize],
    ]];
    [self applyTheme];
    return self;
}

- (void)setIconName:(NSString *)iconName {
    _iconName = iconName.copy;
    [self applyTheme];
}

- (void)setHighlightedStyle:(BOOL)highlightedStyle {
    _highlightedStyle = highlightedStyle;
    [self applyTheme];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.backgroundColor = self.highlightedStyle ? [theme color:BNColorRoleAccent] : [theme color:BNColorRoleAccentSoft];
    self.iconView.image = [theme iconNamed:self.iconName size:self.iconSize filled:NO];
    self.iconView.tintColor = self.highlightedStyle ? [theme color:BNColorRoleOnAccent] : [theme color:BNColorRoleAccent];
}

@end

void BNStyleSurfaceCard(UIView *view, BNRadius radius) {
    if (!view) return;
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL hasBg = [BNBackgroundManager sharedManager].hasActiveBackground;
    view.backgroundColor = [theme color:(hasBg ? BNColorRoleSurfaceTranslucent : BNColorRoleSurface)];
    view.layer.cornerRadius = [theme radius:radius];
    view.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    view.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
}

void BNStyleAvatarRing(UIView *avatarView) {
    if (!avatarView) return;
    BNTheme *theme = [BNTheme sharedTheme];
    avatarView.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    avatarView.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
}

#pragma mark - Filter pill bar

@interface BNFilterPillButton : UIButton
@end

@implementation BNFilterPillButton

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat dx = MIN(0.0, (CGRectGetWidth(self.bounds) - BNTouchTargetMin) * 0.5);
    CGFloat dy = MIN(0.0, (CGRectGetHeight(self.bounds) - BNTouchTargetMin) * 0.5);
    return CGRectContainsPoint(CGRectInset(self.bounds, dx, dy), point);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat h = CGRectGetHeight(self.bounds);
    CGFloat radius = (h > 1.0) ? (h * 0.5) : [[BNTheme sharedTheme] radius:BNRadiusSurface];
    if (fabs(self.layer.cornerRadius - radius) > 0.1) {
        self.layer.cornerRadius = radius;
    }
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.72 : 1.0;
}

@end

@interface BNFilterPillBar ()
@property (nonatomic, strong) UIStackView *stack;
@property (nonatomic, copy) NSArray<BNFilterPillButton *> *buttons;
@end

@implementation BNFilterPillBar

- (instancetype)initWithTitles:(NSArray<NSString *> *)titles {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _stack = [[UIStackView alloc] init];
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    _stack.axis = UILayoutConstraintAxisHorizontal;
    _stack.spacing = BNSpace8;
    _stack.alignment = UIStackViewAlignmentCenter;
    [self addSubview:_stack];
    [NSLayoutConstraint activateConstraints:@[
        [_stack.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_stack.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor],
    ]];
    [self setTitles:titles];
    return self;
}

- (void)setTitles:(NSArray<NSString *> *)titles {
    for (UIView *sub in self.stack.arrangedSubviews) {
        [self.stack removeArrangedSubview:sub];
        [sub removeFromSuperview];
    }
    CGFloat defaultRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
    NSMutableArray<BNFilterPillButton *> *list = [NSMutableArray array];
    for (NSInteger index = 0; index < (NSInteger)titles.count; index++) {
        BNFilterPillButton *button = [[BNFilterPillButton alloc] initWithFrame:CGRectZero];
        button.translatesAutoresizingMaskIntoConstraints = NO;
        button.tag = index;
        button.clipsToBounds = YES;
        button.layer.cornerRadius = defaultRadius;
        button.titleLabel.textAlignment = NSTextAlignmentCenter;
        [button setTitle:titles[index] forState:UIControlStateNormal];
        button.contentEdgeInsets = UIEdgeInsetsMake(0, BNSpace12, 0, BNSpace12);
        [button.heightAnchor constraintEqualToConstant:BNSpace32].active = YES;
        [button addTarget:self action:@selector(pillTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.stack addArrangedSubview:button];
        [list addObject:button];
    }
    self.buttons = list.copy;
    if (self.selectedIndex >= (NSInteger)list.count) _selectedIndex = 0;
    [self applyTheme];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self.stack layoutIfNeeded];
    for (BNFilterPillButton *button in self.buttons) {
        CGFloat h = CGRectGetHeight(button.bounds);
        if (h > 1.0) {
            CGFloat radius = h * 0.5;
            if (fabs(button.layer.cornerRadius - radius) > 0.1) {
                button.layer.cornerRadius = radius;
            }
        }
    }
}

- (void)setSelectedIndex:(NSInteger)selectedIndex {
    if (selectedIndex < 0 || selectedIndex >= (NSInteger)self.buttons.count) return;
    _selectedIndex = selectedIndex;
    [self applyTheme];
}

- (void)pillTapped:(UIButton *)sender {
    if (sender.tag == self.selectedIndex) return;
    self.selectedIndex = sender.tag;
    if (self.selectionHandler) self.selectionHandler(sender.tag);
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    for (NSInteger index = 0; index < (NSInteger)self.buttons.count; index++) {
        BNFilterPillButton *button = self.buttons[index];
        BOOL active = (index == self.selectedIndex);
        button.backgroundColor = active ? [theme color:BNColorRoleAccentSoft] : UIColor.clearColor;
        button.titleLabel.font = active ? [theme font:BNTextRoleCommentMeta] : [theme font:BNTextRoleMeta];
        [button setTitleColor:active ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextSecondary]
                    forState:UIControlStateNormal];
        CGFloat h = CGRectGetHeight(button.bounds);
        button.layer.cornerRadius = (h > 1.0) ? (h * 0.5) : [theme radius:BNRadiusSurface];
    }
}

@end

#pragma mark - Shared video row cell

@interface BNRowHitButton : UIButton
@end

@implementation BNRowHitButton

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat dx = MIN(0.0, (CGRectGetWidth(self.bounds) - BNTouchTargetMin) * 0.5);
    CGFloat dy = MIN(0.0, (CGRectGetHeight(self.bounds) - BNTouchTargetMin) * 0.5);
    return CGRectContainsPoint(CGRectInset(self.bounds, dx, dy), point);
}

@end

@interface BNVideoRowCell ()
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIImageView *coverView;
@property (nonatomic, strong) BNBadgeLabel *durationLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *metaLabel;
@property (nonatomic, strong) UIView *progressTrack;
@property (nonatomic, strong) UIView *progressFill;
@property (nonatomic, strong) UILabel *progressTextLabel;
@property (nonatomic, strong) UILabel *completedBadge;
@property (nonatomic, strong) UILabel *trailingLabel;
@property (nonatomic, strong) BNRowHitButton *primaryButton;
@property (nonatomic, strong) BNRowHitButton *removeButton;
@property (nonatomic, strong) BNVideo *video;
@property (nonatomic, assign) NSInteger imageGeneration;
@property (nonatomic, copy, nullable) NSString *loadedCoverURL;
@property (nonatomic, strong, nullable) id coverLoadToken;
@property (nonatomic, assign) double progressFraction;
@property (nonatomic, assign) CGFloat cachedDurationWidth;
@property (nonatomic, assign) CGFloat cachedProgressTextWidth;
@property (nonatomic, assign) BOOL hasAppliedTheme;
@property (nonatomic, assign) BOOL appliedDark;
@property (nonatomic, assign) BOOL appliedHasBg;
@end

@implementation BNVideoRowCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    _cardView = [UIView new];
    _cardView.clipsToBounds = NO;
    [self.contentView addSubview:_cardView];

    _coverView = [UIImageView new];
    _coverView.contentMode = UIViewContentModeScaleAspectFill;
    _coverView.clipsToBounds = YES;
    _coverView.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusCover];
    [_cardView addSubview:_coverView];

    _durationLabel = [BNBadgeLabel new];
    _durationLabel.translatesAutoresizingMaskIntoConstraints = YES;
    [_cardView addSubview:_durationLabel];

    _titleLabel = [UILabel new];
    _titleLabel.numberOfLines = 2;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_cardView addSubview:_titleLabel];

    _metaLabel = [UILabel new];
    _metaLabel.numberOfLines = 1;
    _metaLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_cardView addSubview:_metaLabel];

    _progressTrack = [UIView new];
    _progressTrack.clipsToBounds = NO;
    _progressTrack.hidden = YES;
    [_cardView addSubview:_progressTrack];

    _progressFill = [UIView new];
    [_progressTrack addSubview:_progressFill];

    _progressTextLabel = [UILabel new];
    _progressTextLabel.hidden = YES;
    [_cardView addSubview:_progressTextLabel];

    _completedBadge = [UILabel new];
    _completedBadge.textAlignment = NSTextAlignmentCenter;
    _completedBadge.text = @"✓ 已看完";
    _completedBadge.hidden = YES;
    _completedBadge.clipsToBounds = YES;
    [_cardView addSubview:_completedBadge];

    _trailingLabel = [UILabel new];
    _trailingLabel.textAlignment = NSTextAlignmentRight;
    _trailingLabel.hidden = YES;
    [_cardView addSubview:_trailingLabel];

    _primaryButton = [BNRowHitButton buttonWithType:UIButtonTypeSystem];
    _primaryButton.hidden = YES;
    _primaryButton.contentEdgeInsets = UIEdgeInsetsMake(0, BNSpace12, 0, BNSpace12);
    [_primaryButton addTarget:self action:@selector(primaryTapped) forControlEvents:UIControlEventTouchUpInside];
    [_cardView addSubview:_primaryButton];

    _removeButton = [BNRowHitButton buttonWithType:UIButtonTypeCustom];
    _removeButton.hidden = YES;
    _removeButton.accessibilityLabel = @"移除";
    [_removeButton addTarget:self action:@selector(removeTapped) forControlEvents:UIControlEventTouchUpInside];
    [_cardView addSubview:_removeButton];

    [self applyTheme];
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.imageGeneration += 1;
    if (self.coverLoadToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.coverLoadToken];
        self.coverLoadToken = nil;
    }
    self.loadedCoverURL = nil;
    self.coverView.image = nil;
    self.video = nil;
    self.primaryActionHandler = nil;
    self.removeHandler = nil;
    self.cachedDurationWidth = 0.0;
    self.cachedProgressTextWidth = 0.0;
    self.progressTrack.hidden = YES;
    self.progressTextLabel.hidden = YES;
    self.completedBadge.hidden = YES;
    self.trailingLabel.hidden = YES;
    self.primaryButton.hidden = YES;
    self.removeButton.hidden = YES;
}

- (void)configureWithVideo:(BNVideo *)video
                      meta:(NSString *)meta
              trailingText:(NSString *)trailingText
           primaryActionTitle:(NSString *)primaryActionTitle {
    self.video = video;
    self.titleLabel.text = video.title.length ? video.title : @"未命名视频";
    self.metaLabel.text = meta ?: @"";
    NSString *dur = BNFormatDuration(video.duration);
    self.durationLabel.text = dur;
    self.durationLabel.hidden = dur.length == 0;
    self.cachedDurationWidth = dur.length
        ? ceil([dur sizeWithAttributes:@{NSFontAttributeName: self.durationLabel.font}].width)
        : 0.0;
    self.trailingLabel.text = trailingText ?: @"";
    self.trailingLabel.hidden = trailingText.length == 0;
    self.primaryButton.hidden = primaryActionTitle.length == 0;
    if (primaryActionTitle.length) {
        [self.primaryButton setTitle:primaryActionTitle forState:UIControlStateNormal];
    }
    self.removeButton.hidden = self.removeHandler == nil;

    NSString *nextCover = video.cover ?: @"";
    if (nextCover.length > 0 && [self.loadedCoverURL isEqualToString:nextCover] &&
        (self.coverView.image != nil || self.coverLoadToken != nil)) {
        if (self.coverView.image) self.coverView.backgroundColor = UIColor.clearColor;
        [self setNeedsLayout];
        return;
    }

    self.imageGeneration += 1;
    NSInteger generation = self.imageGeneration;
    if (self.coverLoadToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.coverLoadToken];
        self.coverLoadToken = nil;
    }
    self.loadedCoverURL = nextCover;
    UIImage *cached = nextCover.length
        ? [[BNImageLoader sharedLoader] cachedImageAtURL:nextCover targetWidth:320]
        : nil;
    if (cached) {
        self.coverView.image = cached;
        self.coverView.backgroundColor = UIColor.clearColor;
        [self setNeedsLayout];
        return;
    }

    self.coverView.image = nil;
    self.coverView.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleSkeleton];
    if (nextCover.length) {
        __weak typeof(self) weakSelf = self;
        self.coverLoadToken = [[BNImageLoader sharedLoader] loadImageAtURL:nextCover targetWidth:320 completion:^(UIImage *image) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.imageGeneration != generation) return;
            self.coverLoadToken = nil;
            if (image) {
                self.coverView.image = image;
                self.coverView.backgroundColor = UIColor.clearColor;
            }
        }];
    }
    [self setNeedsLayout];
}

- (void)configureProgressSeconds:(NSInteger)progress
                        duration:(NSInteger)duration
                       completed:(BOOL)completed
                            show:(BOOL)show {
    if (!show || duration <= 0) {
        self.progressTrack.hidden = YES;
        self.progressTextLabel.hidden = YES;
        self.completedBadge.hidden = YES;
        self.progressFraction = 0;
        self.cachedProgressTextWidth = 0.0;
        [self setNeedsLayout];
        return;
    }
    double frac = completed ? 1.0 : MIN(1.0, MAX(0.0, (double)progress / (double)duration));
    self.progressFraction = frac;
    self.progressTrack.hidden = NO;
    self.progressTextLabel.hidden = NO;
    NSInteger pct = (NSInteger)llround(frac * 100.0);
    NSString *currentText = completed ? BNFormatDuration(duration) : (progress > 0 ? BNFormatDuration(progress) : @"00:00");
    NSString *progressText = [NSString stringWithFormat:@"%@ / %@ · %ld%%",
                              currentText,
                              BNFormatDuration(duration),
                              (long)pct];
    self.progressTextLabel.text = progressText;
    self.cachedProgressTextWidth = ceil([progressText sizeWithAttributes:@{NSFontAttributeName: self.progressTextLabel.font}].width);
    self.completedBadge.hidden = !completed;
    [self setNeedsLayout];
}

- (void)setRemoveHandler:(void (^)(void))removeHandler {
    _removeHandler = [removeHandler copy];
    self.removeButton.hidden = removeHandler == nil;
    [self setNeedsLayout];
}

- (void)primaryTapped {
    if (self.primaryActionHandler) self.primaryActionHandler();
}

- (void)removeTapped {
    if (self.removeHandler) self.removeHandler();
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    CGFloat h = CGRectGetHeight(self.contentView.bounds);
    self.cardView.frame = CGRectMake(0, BNSpace4, w, MAX(0, h - BNSpace8));
    CGFloat cw = CGRectGetWidth(self.cardView.bounds);
    CGFloat ch = CGRectGetHeight(self.cardView.bounds);
    CGFloat coverH = MAX(68, ch - BNSpace24);
    CGFloat coverW = floor(coverH * 16.0 / 9.0);
    self.coverView.frame = CGRectMake(BNSpace16, BNSpace12, coverW, coverH);
    if (!self.durationLabel.hidden) {
        CGFloat durW = MIN(coverW - BNSpace12, MAX(40.0, self.cachedDurationWidth + BNSpace12));
        self.durationLabel.frame = CGRectMake(BNSpace16 + coverW - durW - BNSpace8,
                                              BNSpace12 + coverH - BNSpace4 - 17.0,
                                              durW,
                                              17.0);
    } else {
        self.durationLabel.frame = CGRectZero;
    }

    CGFloat rightEdge = cw - BNSpace16;
    if (!self.removeButton.hidden) {
        self.removeButton.frame = CGRectMake(rightEdge - 36.0, (ch - 36.0) / 2.0, 36.0, 36.0);
        self.removeButton.layer.cornerRadius = CGRectGetHeight(self.removeButton.bounds) / 2.0;
        rightEdge -= (36.0 + BNSpace8);
    }
    if (!self.primaryButton.hidden) {
        CGFloat btnW = 80.0;
        self.primaryButton.frame = CGRectMake(rightEdge - btnW, (ch - BNSpace32) / 2.0, btnW, BNSpace32);
        self.primaryButton.layer.cornerRadius = CGRectGetHeight(self.primaryButton.bounds) / 2.0;
        rightEdge -= (btnW + BNSpace12);
    }
    if (!self.trailingLabel.hidden) {
        CGFloat tw = 122.0;
        self.trailingLabel.frame = CGRectMake(rightEdge - tw, (ch - 18.0) / 2.0, tw, 18.0);
        rightEdge -= (tw + BNSpace12);
    }

    CGFloat textX = CGRectGetMaxX(self.coverView.frame) + BNSpace16;
    CGFloat textW = MAX(80.0, rightEdge - textX);
    self.titleLabel.frame = CGRectMake(textX, BNSpace12, textW, 40.0);
    self.metaLabel.frame = CGRectMake(textX, BNSpace12 + 40.0 + BNSpace4, textW, 16.0);

    if (!self.progressTrack.hidden) {
        CGFloat progY = ch - BNSpace12 - BNSpace12;
        CGFloat barW = MIN(textW - 180.0, MAX(120.0, textW * 0.48));
        if (textW < 280.0) barW = textW * 0.45;
        self.progressTrack.frame = CGRectMake(textX, progY + BNSpace4, barW, BNSpace4);
        self.progressTrack.layer.cornerRadius = CGRectGetHeight(self.progressTrack.bounds) / 2.0;
        self.progressFill.frame = CGRectMake(0, 0, floor(barW * self.progressFraction), BNSpace4);
        self.progressFill.layer.cornerRadius = CGRectGetHeight(self.progressFill.bounds) / 2.0;
        CGFloat labelX = CGRectGetMaxX(self.progressTrack.frame) + BNSpace8;
        CGFloat badgeW = self.completedBadge.hidden ? 0.0 : 62.0;
        CGFloat maxProgLabelW = MAX(40.0, textX + textW - labelX - badgeW - BNSpace8);
        self.progressTextLabel.frame = CGRectMake(labelX, progY - 2.0, maxProgLabelW, 16.0);
        if (!self.completedBadge.hidden) {
            CGFloat textEnd = labelX + MIN(self.cachedProgressTextWidth + BNSpace8, maxProgLabelW);
            self.completedBadge.frame = CGRectMake(MIN(textEnd, textX + textW - badgeW), progY - 3.0, badgeW, 18.0);
            self.completedBadge.layer.cornerRadius = CGRectGetHeight(self.completedBadge.bounds) / 2.0;
        }
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL hasBg = [BNBackgroundManager sharedManager].hasActiveBackground;
    if (self.hasAppliedTheme && self.appliedDark == theme.isDark && self.appliedHasBg == hasBg) {
        return;
    }
    self.hasAppliedTheme = YES;
    self.appliedDark = theme.isDark;
    self.appliedHasBg = hasBg;
    BNStyleSurfaceCard(self.cardView, BNRadiusPanel);
    self.coverView.layer.cornerRadius = [theme radius:BNRadiusCover];
    if (!self.coverView.image) {
        self.coverView.backgroundColor = [theme color:BNColorRoleSkeleton];
    }
    [self.durationLabel applyTheme];
    self.titleLabel.font = [theme font:BNTextRoleCardTitle];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.metaLabel.font = [theme font:BNTextRoleMeta];
    self.metaLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.progressTrack.backgroundColor = [theme color:BNColorRoleControlFill];
    self.progressFill.backgroundColor = [theme color:BNColorRoleAccent];
    self.progressTextLabel.font = [theme monospacedFont:BNTextRoleMicro];
    self.progressTextLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.completedBadge.backgroundColor = [theme color:BNColorRoleAccentSoft];
    self.completedBadge.font = [theme font:BNTextRoleBadge];
    self.completedBadge.textColor = [theme color:BNColorRoleAccentText];
    self.trailingLabel.font = [theme monospacedFont:BNTextRoleMeta];
    self.trailingLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.primaryButton.backgroundColor = [theme color:BNColorRoleAccentSoft];
    self.primaryButton.titleLabel.font = [theme font:BNTextRoleButton];
    [self.primaryButton setTitleColor:[theme color:BNColorRoleAccentText] forState:UIControlStateNormal];
    self.removeButton.backgroundColor = [theme color:BNColorRoleControlFill];
    [self.removeButton setImage:[theme iconNamed:@"trash" size:BNIconSizeSmall filled:NO] forState:UIControlStateNormal];
    self.removeButton.tintColor = [theme color:BNColorRoleTextSecondary];
}

@end

#pragma mark - State view

@interface BNStateView ()
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *messageLabel;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, assign) BNStateKind kind;
@end

@implementation BNStateView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    _iconView = [UIImageView new];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    [self addSubview:_iconView];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.numberOfLines = 2;
    [self addSubview:_titleLabel];

    _messageLabel = [UILabel new];
    _messageLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _messageLabel.textAlignment = NSTextAlignmentCenter;
    _messageLabel.numberOfLines = 3;
    [self addSubview:_messageLabel];

    _retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _retryButton.translatesAutoresizingMaskIntoConstraints = NO;
    _retryButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    _retryButton.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
    _retryButton.contentEdgeInsets = UIEdgeInsetsMake(0, BNSpace24, 0, BNSpace24);
    [_retryButton addTarget:self action:@selector(retryTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_retryButton];

    [NSLayoutConstraint activateConstraints:@[
        [_iconView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_iconView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_iconView.widthAnchor constraintEqualToConstant:40],
        [_iconView.heightAnchor constraintEqualToConstant:40],
        [_titleLabel.topAnchor constraintEqualToAnchor:_iconView.bottomAnchor constant:BNSpace16],
        [_titleLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:BNSpace24],
        [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-BNSpace24],
        [_titleLabel.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_messageLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:BNSpace8],
        [_messageLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:BNSpace24],
        [_messageLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-BNSpace24],
        [_messageLabel.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_retryButton.topAnchor constraintEqualToAnchor:_messageLabel.bottomAnchor constant:BNSpace24],
        [_retryButton.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_retryButton.heightAnchor constraintGreaterThanOrEqualToConstant:BNTouchTargetMin],
        [_retryButton.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
    ]];
    [self applyTheme];
    return self;
}

- (void)configureKind:(BNStateKind)kind
                title:(NSString *)title
              message:(NSString *)message
           retryTitle:(NSString *)retryTitle {
    self.kind = kind;
    self.titleLabel.text = title;
    self.messageLabel.text = message;
    self.retryButton.hidden = retryTitle.length == 0;
    [self.retryButton setTitle:retryTitle forState:UIControlStateNormal];
    self.iconView.image = [[BNTheme sharedTheme] iconNamed:(kind == BNStateKindError ? @"alert-circle" : @"inbox")
                                                     size:40
                                                   filled:NO];
}

- (void)retryTapped {
    if (self.retryHandler) self.retryHandler();
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.iconView.tintColor = [theme color:BNColorRoleTextTertiary];
    self.titleLabel.font = [theme font:BNTextRoleSectionTitle];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.messageLabel.font = [theme font:BNTextRoleMeta];
    self.messageLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.retryButton.titleLabel.font = [theme font:BNTextRoleButton];
    self.retryButton.layer.cornerRadius = [theme radius:BNRadiusControl];
    self.retryButton.backgroundColor = [theme color:BNColorRoleControlFill];
    [self.retryButton setTitleColor:[theme color:BNColorRoleTextPrimary] forState:UIControlStateNormal];
}

@end


#pragma mark - Load more footer

@interface BNLoadMoreFooter ()
@property (nonatomic, strong) UIStackView *stack;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, assign) BNLoadMoreFooterState state;
@end

@implementation BNLoadMoreFooter

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _stack = [UIStackView new];
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    _stack.axis = UILayoutConstraintAxisHorizontal;
    _stack.alignment = UIStackViewAlignmentCenter;
    _stack.spacing = BNSpace8;
    [self addSubview:_stack];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    _spinner.translatesAutoresizingMaskIntoConstraints = NO;
    _spinner.hidesWhenStopped = YES;
    [_stack addArrangedSubview:_spinner];

    _label = [UILabel new];
    _label.translatesAutoresizingMaskIntoConstraints = NO;
    _label.textAlignment = NSTextAlignmentCenter;
    [_stack addArrangedSubview:_label];

    [NSLayoutConstraint activateConstraints:@[
        [_stack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:BNSpace16],
        [_stack.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-BNSpace16],
    ]];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)];
    [self addGestureRecognizer:tap];
    [self applyTheme];
    [self setState:BNLoadMoreFooterStateIdle];
    return self;
}

- (void)setState:(BNLoadMoreFooterState)state {
    _state = state;
    switch (state) {
        case BNLoadMoreFooterStateLoading:
            self.label.text = @"正在加载";
            self.label.hidden = NO;
            self.spinner.hidden = NO;
            [self.spinner startAnimating];
            break;
        case BNLoadMoreFooterStateRetry:
            self.label.text = @"加载失败，点按重试";
            self.label.hidden = NO;
            [self.spinner stopAnimating];
            self.spinner.hidden = YES;
            break;
        case BNLoadMoreFooterStateEnd:
            self.label.text = @"已经到底了";
            self.label.hidden = NO;
            [self.spinner stopAnimating];
            self.spinner.hidden = YES;
            break;
        case BNLoadMoreFooterStateIdle:
            self.label.hidden = YES;
            [self.spinner stopAnimating];
            self.spinner.hidden = YES;
            break;
    }
    self.accessibilityLabel = self.label.hidden ? nil : self.label.text;
}

- (void)tapped {
    if (self.state == BNLoadMoreFooterStateRetry && self.retryHandler) self.retryHandler();
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.label.font = [theme font:BNTextRoleMeta];
    self.label.textColor = [theme color:BNColorRoleTextTertiary];
    self.spinner.color = [theme color:BNColorRoleTextTertiary];
}

@end

#pragma mark - Toast

static __weak UIView *BNActiveToast;

void BNUpdateTableFooter(UITableView *tableView, UIView *footer, BOOL visible) {
    if (!tableView || !footer) return;
    footer.hidden = !visible;
    if (!visible) {
        if (tableView.tableFooterView != nil) tableView.tableFooterView = nil;
        return;
    }
    CGFloat width = CGRectGetWidth(tableView.bounds);
    CGFloat height = 56.0;
    CGRect frame = footer.frame;
    if (fabs(CGRectGetWidth(frame) - width) > 0.5 || fabs(CGRectGetHeight(frame) - height) > 0.5 || tableView.tableFooterView != footer) {
        frame.size = CGSizeMake(width, height);
        footer.frame = frame;
        tableView.tableFooterView = footer;
    }
}

void BNShowToast(NSString *message, BOOL isError) {
    UIWindow *window = [UIApplication sharedApplication].keyWindow;
    if (window) BNShowToastInView(window, message, isError);
}

void BNShowToastInView(UIView *host, NSString *message, BOOL isError) {
    if (!host || !message.length) return;
    [BNActiveToast removeFromSuperview];
    BNTheme *theme = [BNTheme sharedTheme];
    UIView *toast = [UIView new];
    toast.translatesAutoresizingMaskIntoConstraints = NO;
    toast.backgroundColor = [theme color:BNColorRoleTextPrimary];
    toast.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusCover];
    toast.alpha = 0;
    toast.userInteractionEnabled = NO;
    toast.accessibilityTraits = UIAccessibilityTraitStaticText;

    UIImageView *icon = [UIImageView new];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.image = [theme iconNamed:(isError ? @"alert-circle" : @"check") size:BNIconSizeSmall filled:NO];
    icon.tintColor = isError ? [theme color:BNColorRoleDanger] : [theme color:BNColorRoleSuccess];
    [toast addSubview:icon];

    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = message;
    label.font = [theme font:BNTextRoleMeta];
    label.textColor = [theme color:BNColorRoleBackground];
    label.numberOfLines = 2;
    [toast addSubview:label];

    [host addSubview:toast];
    [NSLayoutConstraint activateConstraints:@[
        [toast.centerXAnchor constraintEqualToAnchor:host.centerXAnchor],
        [toast.bottomAnchor constraintEqualToAnchor:host.bottomAnchor constant:-BNSpace24],
        [toast.leadingAnchor constraintGreaterThanOrEqualToAnchor:host.leadingAnchor constant:BNSpace16],
        [toast.trailingAnchor constraintLessThanOrEqualToAnchor:host.trailingAnchor constant:-BNSpace16],
        [icon.leadingAnchor constraintEqualToAnchor:toast.leadingAnchor constant:BNSpace16],
        [icon.centerYAnchor constraintEqualToAnchor:toast.centerYAnchor],
        [icon.widthAnchor constraintEqualToConstant:BNIconSizeSmall],
        [icon.heightAnchor constraintEqualToConstant:BNIconSizeSmall],
        [label.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:BNSpace8],
        [label.trailingAnchor constraintEqualToAnchor:toast.trailingAnchor constant:-BNSpace16],
        [label.topAnchor constraintEqualToAnchor:toast.topAnchor constant:BNSpace12],
        [label.bottomAnchor constraintEqualToAnchor:toast.bottomAnchor constant:-BNSpace12],
    ]];
    BNActiveToast = toast;
    if ([theme reduceMotion]) {
        toast.alpha = 1;
    } else {
        toast.transform = CGAffineTransformMakeTranslation(0, 6);
        [UIView animateWithDuration:BNMotionFade delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            toast.alpha = 1;
            toast.transform = CGAffineTransformIdentity;
        } completion:nil];
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.16 animations:^{
            toast.alpha = 0;
        } completion:^(BOOL finished) {
            [toast removeFromSuperview];
        }];
    });

    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, message);
}
