#import "BNSearchViewController.h"
#import <QuartzCore/QuartzCore.h>
#import "BNTheme.h"
#import "BNBackgroundManager.h"
#import "BNAutomation.h"
#import "BNTrace.h"
#import "BNComponents.h"
#import "BNImageLoader.h"
#import "BNVideoCardCell.h"
#import "BNVideoGridLayout.h"
#import "BNUserSpaceViewController.h"
#import "BNBiliClient.h"
#import "BNNavigationController.h"
#import "BNPanelNavigationController.h"

#pragma mark - Search field

@interface BNSearchField : UITextField
@property (nonatomic, strong) UIImageView *leadingIcon;
@property (nonatomic, copy, nullable) NSString *placeholderText;
- (void)applyTheme;
@end

@implementation BNSearchField

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.borderStyle = UITextBorderStyleNone;
    self.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusCover];
    self.layer.masksToBounds = YES;
    self.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.returnKeyType = UIReturnKeySearch;
    self.keyboardAppearance = [[BNTheme sharedTheme] keyboardAppearance];
    self.autocorrectionType = UITextAutocorrectionTypeNo;
    self.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.enablesReturnKeyAutomatically = NO;
    _placeholderText = @"搜索视频";
    self.accessibilityLabel = _placeholderText;

    UIView *left = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 40, 44)];
    _leadingIcon = [[UIImageView alloc] initWithFrame:CGRectMake(14, 13, 18, 18)];
    _leadingIcon.contentMode = UIViewContentModeScaleAspectFit;
    [left addSubview:_leadingIcon];
    self.leftView = left;
    self.leftViewMode = UITextFieldViewModeAlways;
    [self applyTheme];
    return self;
}

- (CGRect)leftViewRectForBounds:(CGRect)bounds {
    CGFloat h = CGRectGetHeight(bounds);
    CGFloat w = (h > 0.0 && h < 42.0) ? 34.0 : 40.0;
    return CGRectMake(0.0, 0.0, w, h);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.leftView && self.leadingIcon) {
        CGRect leftBounds = self.leftView.bounds;
        CGFloat h = CGRectGetHeight(leftBounds);
        BOOL compact = (h > 0.0 && h < 42.0);
        CGFloat iconSize = compact ? BNIconSizeSmall : BNIconSizeMedium;
        CGFloat iconX = compact ? 11.0 : 14.0;
        self.leadingIcon.frame = CGRectMake(iconX, floor((h - iconSize) * 0.5), iconSize, iconSize);
    }
}

- (void)setPlaceholderText:(NSString *)placeholderText {
    _placeholderText = placeholderText.length ? placeholderText.copy : @"搜索视频";
    self.accessibilityLabel = _placeholderText;
    [self applyTheme];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.backgroundColor = [theme color:BNColorRoleControlFill];
    self.textColor = [theme color:BNColorRoleTextPrimary];
    self.tintColor = [theme color:BNColorRoleAccent];
    self.keyboardAppearance = [theme keyboardAppearance];
    if (self.isFirstResponder) [self reloadInputViews];
    self.font = [theme font:BNTextRoleBody];
    self.leadingIcon.image = [theme iconNamed:@"search" size:BNIconSizeMedium filled:NO];
    self.leadingIcon.tintColor = [theme color:BNColorRoleTextTertiary];
    NSString *placeholder = self.placeholderText.length ? self.placeholderText : @"搜索视频";
    self.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder
                                                                  attributes:@{
        NSForegroundColorAttributeName: [theme color:BNColorRoleTextSecondary],
        NSFontAttributeName: [theme font:BNTextRoleBody],
    }];
}

@end

#pragma mark - Table row

@interface BNSearchRowCell : UITableViewCell
@property (nonatomic, strong) UILabel *rankLabel;
@property (nonatomic, strong) UIImageView *leadingIcon;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) NSLayoutConstraint *rankLeading;
@property (nonatomic, strong) NSLayoutConstraint *iconLeading;
@property (nonatomic, strong) NSLayoutConstraint *titleLeading;
@property (nonatomic, strong) NSLayoutConstraint *titleTrailing;
@property (nonatomic, assign) BOOL statusRow;
- (void)configureTitle:(NSString *)title icon:(nullable NSString *)icon rank:(nullable NSString *)rank;
- (void)applyTheme;
@end

@implementation BNSearchRowCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleDefault;
    self.preservesSuperviewLayoutMargins = NO;
    self.layoutMargins = UIEdgeInsetsMake(0, BNLayoutPanelInset, 0, BNLayoutPanelInset);
    self.separatorInset = UIEdgeInsetsMake(0, BNLayoutPanelInset + BNSpace32, 0, BNLayoutPanelInset);

    _rankLabel = [UILabel new];
    _rankLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _rankLabel.textAlignment = NSTextAlignmentCenter;
    [self.contentView addSubview:_rankLabel];

    _leadingIcon = [UIImageView new];
    _leadingIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _leadingIcon.contentMode = UIViewContentModeScaleAspectFit;
    [self.contentView addSubview:_leadingIcon];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.numberOfLines = 1;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.contentView addSubview:_titleLabel];

    _rankLeading = [_rankLabel.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:BNLayoutPanelInset];
    _iconLeading = [_leadingIcon.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:BNLayoutPanelInset];
    _titleLeading = [_titleLabel.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:BNLayoutPanelInset + BNSpace32];
    _titleTrailing = [_titleLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-BNLayoutPanelInset];
    [NSLayoutConstraint activateConstraints:@[
        _rankLeading,
        [_rankLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        [_rankLabel.widthAnchor constraintEqualToConstant:BNSpace24],
        _iconLeading,
        [_leadingIcon.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        [_leadingIcon.widthAnchor constraintEqualToConstant:BNIconSizeMedium],
        [_leadingIcon.heightAnchor constraintEqualToConstant:BNIconSizeMedium],
        _titleLeading,
        _titleTrailing,
        [_titleLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
    ]];
    [self applyTheme];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat edge = BNLayoutPanelInset;
    self.rankLeading.constant = edge;
    self.iconLeading.constant = edge;
    self.titleLeading.constant = edge + BNSpace32;
    self.titleTrailing.constant = -edge;
    self.separatorInset = UIEdgeInsetsMake(0, edge + BNSpace32, 0, edge);
}

- (void)configureTitle:(NSString *)title icon:(NSString *)icon rank:(NSString *)rank {
    self.titleLabel.text = title;
    self.rankLabel.text = rank;
    self.rankLabel.hidden = rank.length == 0;
    self.leadingIcon.hidden = rank.length > 0;
    self.statusRow = icon != nil && [icon isEqualToString:@"alert-circle"];
    if (icon.length) {
        self.leadingIcon.image = [[BNTheme sharedTheme] iconNamed:icon size:BNIconSizeMedium filled:NO];
    }
    self.selectionStyle = self.statusRow ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
    self.accessibilityLabel = title;
    [self applyTheme];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.titleLabel.font = [theme font:BNTextRoleBody];
    self.titleLabel.textColor = self.statusRow ? [theme color:BNColorRoleTextTertiary] : [theme color:BNColorRoleTextPrimary];
    self.rankLabel.font = [theme monospacedFont:BNTextRoleBody];
    self.leadingIcon.tintColor = [theme color:BNColorRoleTextTertiary];
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    [super setHighlighted:highlighted animated:animated];
    self.alpha = highlighted ? 0.62 : 1.0;
}

@end

#pragma mark - Landing square components

@interface BNHotSearchRowControl : UIControl
@property (nonatomic, strong) UILabel *rankLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIImageView *badgeView;
@property (nonatomic, assign) NSInteger rank;
@property (nonatomic, copy) NSString *keyword;
@property (nonatomic, strong, nullable) id badgeToken;
@property (nonatomic, assign) CGSize badgeAspectSize;
- (void)configureWithRank:(NSInteger)rank
                    title:(NSString *)title
                  keyword:(NSString *)keyword
                 badgeURL:(nullable NSString *)badgeURL;
- (void)applyTheme;
@end

@implementation BNHotSearchRowControl

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.layer.masksToBounds = YES;

    _rankLabel = [UILabel new];
    _rankLabel.textAlignment = NSTextAlignmentCenter;
    [self addSubview:_rankLabel];

    _titleLabel = [UILabel new];
    _titleLabel.numberOfLines = 1;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:_titleLabel];

    _badgeView = [UIImageView new];
    _badgeView.contentMode = UIViewContentModeScaleAspectFit;
    _badgeView.clipsToBounds = YES;
    _badgeView.hidden = YES;
    [self addSubview:_badgeView];

    [self applyTheme];
    return self;
}

- (void)dealloc {
    if (_badgeToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:_badgeToken];
        _badgeToken = nil;
    }
}

- (void)configureWithRank:(NSInteger)rank
                    title:(NSString *)title
                  keyword:(NSString *)keyword
                 badgeURL:(NSString *)badgeURL {
    if (self.badgeToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.badgeToken];
        self.badgeToken = nil;
    }
    self.rank = rank;
    self.keyword = keyword ?: @"";
    self.rankLabel.text = [NSString stringWithFormat:@"%ld", (long)rank];
    self.titleLabel.text = title ?: @"";
    self.badgeAspectSize = CGSizeZero;
    self.accessibilityLabel = [NSString stringWithFormat:@"热搜第%ld名 %@", (long)rank, title ?: @""];

    UIImage *cachedBadge = badgeURL.length
        ? [[BNImageLoader sharedLoader] cachedAspectImageAtURL:badgeURL targetWidth:48]
        : nil;
    if (cachedBadge && cachedBadge.size.width > 0 && cachedBadge.size.height > 0) {
        self.badgeView.image = cachedBadge;
        self.badgeAspectSize = cachedBadge.size;
        self.badgeView.hidden = NO;
    } else {
        self.badgeView.image = nil;
        self.badgeView.hidden = YES;
        if (badgeURL.length) {
            __weak typeof(self) weakSelf = self;
            self.badgeToken = [[BNImageLoader sharedLoader] loadAspectImageAtURL:badgeURL targetWidth:48 completion:^(UIImage *image) {
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                self.badgeToken = nil;
                if (image && image.size.width > 0 && image.size.height > 0) {
                    self.badgeView.image = image;
                    self.badgeAspectSize = image.size;
                    self.badgeView.hidden = NO;
                    [self setNeedsLayout];
                }
            }];
        }
    }
    [self applyTheme];
    [self setNeedsLayout];
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat dx = MIN(0.0, (CGRectGetWidth(self.bounds) - BNTouchTargetMin) * 0.5);
    CGFloat dy = MIN(0.0, (CGRectGetHeight(self.bounds) - BNTouchTargetMin) * 0.5);
    return CGRectContainsPoint(CGRectInset(self.bounds, dx, dy), point);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 0 || h <= 0) return;

    CGFloat padX = BNSpace4;
    self.rankLabel.frame = CGRectMake(padX, 0, BNSpace24, h);
    CGFloat rightEdge = w - padX;
    if (self.badgeView.image && self.badgeAspectSize.height > 0) {
        CGFloat iconH = BNIconSizeSmall;
        CGFloat iconW = ceil((self.badgeAspectSize.width / self.badgeAspectSize.height) * iconH);
        iconW = MIN(36.0, MAX(14.0, iconW));
        self.badgeView.hidden = NO;
        self.badgeView.frame = CGRectMake(rightEdge - iconW, (h - iconH) * 0.5, iconW, iconH);
        rightEdge -= (iconW + BNSpace8);
    } else {
        self.badgeView.hidden = YES;
    }
    CGFloat titleX = padX + BNSpace24 + BNSpace8;
    self.titleLabel.frame = CGRectMake(titleX, 0, MAX(0.0, rightEdge - titleX), h);
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.backgroundColor = highlighted ? [[BNTheme sharedTheme] color:BNColorRoleControlFill] : UIColor.clearColor;
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.rankLabel.font = [theme monospacedFont:BNTextRoleBody];
    switch (self.rank) {
        case 1: self.rankLabel.textColor = [theme color:BNColorRoleRank1]; break;
        case 2: self.rankLabel.textColor = [theme color:BNColorRoleRank2]; break;
        case 3: self.rankLabel.textColor = [theme color:BNColorRoleRank3]; break;
        default: self.rankLabel.textColor = [theme color:BNColorRoleTextTertiary]; break;
    }
    self.titleLabel.font = [theme font:BNTextRoleBody];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.layer.cornerRadius = [theme radius:BNRadiusControl];
    self.backgroundColor = self.highlighted ? [theme color:BNColorRoleControlFill] : UIColor.clearColor;
}

@end

@interface BNSearchWordButton : UIButton
@property (nonatomic, copy) NSString *keyword;
@property (nonatomic, assign) BOOL pillStyle;
- (void)applyTheme;
@end

@implementation BNSearchWordButton

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat dx = MIN(0.0, (CGRectGetWidth(self.bounds) - BNTouchTargetMin) * 0.5);
    CGFloat dy = MIN(0.0, (CGRectGetHeight(self.bounds) - BNTouchTargetMin) * 0.5);
    return CGRectContainsPoint(CGRectInset(self.bounds, dx, dy), point);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    if (self.pillStyle) {
        self.alpha = highlighted ? 0.65 : 1.0;
    } else {
        self.backgroundColor = highlighted ? [[BNTheme sharedTheme] color:BNColorRoleControlFill] : UIColor.clearColor;
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.layer.masksToBounds = YES;
    self.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self setTitleColor:[theme color:BNColorRoleTextPrimary] forState:UIControlStateNormal];
    self.layer.cornerRadius = [theme radius:BNRadiusControl];
    if (self.pillStyle) {
        self.backgroundColor = [theme color:BNColorRoleControlFill];
        self.titleLabel.font = [theme font:BNTextRoleCommentBody];
        self.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
        self.contentEdgeInsets = UIEdgeInsetsMake(0, BNSpace12, 0, BNSpace12);
    } else {
        self.backgroundColor = self.highlighted ? [theme color:BNColorRoleControlFill] : UIColor.clearColor;
        self.titleLabel.font = [theme font:BNTextRoleBody];
        self.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        self.contentEdgeInsets = UIEdgeInsetsMake(0, BNSpace8, 0, BNSpace8);
    }
}

@end

#pragma mark - User result row

@interface BNSearchUserCell : UITableViewCell
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *initialLabel;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UIImageView *levelBadgeView;
@property (nonatomic, strong) UILabel *metaLabel;
@property (nonatomic, strong) UILabel *signLabel;
@property (nonatomic, strong) UIImageView *chevronView;
@property (nonatomic, strong) NSLayoutConstraint *cardLeading;
@property (nonatomic, strong) NSLayoutConstraint *cardTrailing;
@property (nonatomic, strong) NSLayoutConstraint *levelWidthConstraint;
@property (nonatomic, strong, nullable) id avatarToken;
@property (nonatomic, copy, nullable) NSString *loadedAvatarURL;
@property (nonatomic, assign) NSInteger userLevel;
@property (nonatomic, assign) BOOL hasAppliedTheme;
@property (nonatomic, assign) BOOL appliedDark;
@property (nonatomic, assign) BOOL appliedHasBg;
- (void)configureWithUser:(BNUserSearchItem *)user;
- (void)applyTheme;
@end

@implementation BNSearchUserCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    _cardView = [UIView new];
    _cardView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:_cardView];

    _avatarView = [UIImageView new];
    _avatarView.translatesAutoresizingMaskIntoConstraints = NO;
    _avatarView.contentMode = UIViewContentModeScaleAspectFill;
    _avatarView.clipsToBounds = YES;
    [_cardView addSubview:_avatarView];

    _initialLabel = [UILabel new];
    _initialLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _initialLabel.textAlignment = NSTextAlignmentCenter;
    [_cardView addSubview:_initialLabel];

    _nameLabel = [UILabel new];
    _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _nameLabel.numberOfLines = 1;
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_cardView addSubview:_nameLabel];

    _levelBadgeView = [UIImageView new];
    _levelBadgeView.translatesAutoresizingMaskIntoConstraints = NO;
    _levelBadgeView.contentMode = UIViewContentModeScaleAspectFit;
    [_cardView addSubview:_levelBadgeView];

    _metaLabel = [UILabel new];
    _metaLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _metaLabel.numberOfLines = 1;
    _metaLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_cardView addSubview:_metaLabel];

    _signLabel = [UILabel new];
    _signLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _signLabel.numberOfLines = 1;
    _signLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_cardView addSubview:_signLabel];

    _chevronView = [UIImageView new];
    _chevronView.translatesAutoresizingMaskIntoConstraints = NO;
    _chevronView.contentMode = UIViewContentModeScaleAspectFit;
    [_cardView addSubview:_chevronView];

    [_nameLabel setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_nameLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh - 1 forAxis:UILayoutConstraintAxisHorizontal];
    [_levelBadgeView setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    _levelWidthConstraint = [_levelBadgeView.widthAnchor constraintEqualToConstant:23];
    _cardLeading = [_cardView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:BNLayoutEdgeWide];
    _cardTrailing = [_cardView.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-BNLayoutEdgeWide];
    [NSLayoutConstraint activateConstraints:@[
        [_cardView.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:BNSpace4],
        [_cardView.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-BNSpace4],
        _cardLeading,
        _cardTrailing,

        [_avatarView.leadingAnchor constraintEqualToAnchor:_cardView.leadingAnchor constant:BNLayoutPanelInset],
        [_avatarView.centerYAnchor constraintEqualToAnchor:_cardView.centerYAnchor],
        [_avatarView.widthAnchor constraintEqualToConstant:52],
        [_avatarView.heightAnchor constraintEqualToConstant:52],

        [_initialLabel.centerXAnchor constraintEqualToAnchor:_avatarView.centerXAnchor],
        [_initialLabel.centerYAnchor constraintEqualToAnchor:_avatarView.centerYAnchor],
        [_initialLabel.widthAnchor constraintEqualToAnchor:_avatarView.widthAnchor],
        [_initialLabel.heightAnchor constraintEqualToAnchor:_avatarView.heightAnchor],

        [_nameLabel.topAnchor constraintEqualToAnchor:_cardView.topAnchor constant:14],
        [_nameLabel.leadingAnchor constraintEqualToAnchor:_avatarView.trailingAnchor constant:BNSpace12],

        [_levelBadgeView.leadingAnchor constraintEqualToAnchor:_nameLabel.trailingAnchor constant:BNSpace8],
        [_levelBadgeView.centerYAnchor constraintEqualToAnchor:_nameLabel.centerYAnchor],
        [_levelBadgeView.heightAnchor constraintEqualToConstant:BNIconSizeMicro],
        _levelWidthConstraint,
        [_levelBadgeView.trailingAnchor constraintLessThanOrEqualToAnchor:_chevronView.leadingAnchor constant:-BNSpace12],

        [_metaLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:BNSpace4],
        [_metaLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
        [_metaLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_chevronView.leadingAnchor constant:-BNSpace12],

        [_signLabel.topAnchor constraintEqualToAnchor:_metaLabel.bottomAnchor constant:BNSpace4],
        [_signLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
        [_signLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_chevronView.leadingAnchor constant:-BNSpace12],

        [_chevronView.trailingAnchor constraintEqualToAnchor:_cardView.trailingAnchor constant:-BNLayoutPanelInset],
        [_chevronView.centerYAnchor constraintEqualToAnchor:_cardView.centerYAnchor],
        [_chevronView.widthAnchor constraintEqualToConstant:BNIconSizeMedium],
        [_chevronView.heightAnchor constraintEqualToConstant:BNIconSizeMedium],
    ]];
    [self applyTheme];
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    if (self.avatarToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.avatarToken];
        self.avatarToken = nil;
    }
    self.loadedAvatarURL = nil;
    self.avatarView.image = nil;
    self.initialLabel.hidden = NO;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat edge = CGRectGetWidth(self.contentView.bounds) < 420.0 ? BNLayoutEdgeCompact : BNLayoutEdgeWide;
    if (fabs(self.cardLeading.constant - edge) > 0.1) {
        self.cardLeading.constant = edge;
        self.cardTrailing.constant = -edge;
    }
    self.avatarView.layer.cornerRadius = CGRectGetHeight(self.avatarView.bounds) / 2.0;
}

- (void)configureWithUser:(BNUserSearchItem *)user {
    self.nameLabel.text = user.name.length ? user.name : @"未命名用户";
    self.initialLabel.text = user.name.length ? [user.name substringToIndex:1] : @"U";
    self.userLevel = user.level;
    if (user.level > 0) {
        BNTheme *theme = [BNTheme sharedTheme];
        self.levelBadgeView.image = [theme commentLevelBadgeImageForLevel:user.level isSenior:NO];
        self.levelWidthConstraint.constant = self.levelBadgeView.image.size.width > 0 ? self.levelBadgeView.image.size.width : 23.0;
        self.levelBadgeView.hidden = NO;
    } else {
        self.levelBadgeView.image = nil;
        self.levelBadgeView.hidden = YES;
    }
    NSMutableArray<NSString *> *meta = [NSMutableArray array];
    [meta addObject:[NSString stringWithFormat:@"%@ 粉丝", BNFormatCount(user.fans)]];
    [meta addObject:[NSString stringWithFormat:@"%lld 视频", user.videos]];
    if (user.verify.length) [meta addObject:user.verify];
    self.metaLabel.text = [meta componentsJoinedByString:@" · "];
    self.signLabel.text = user.sign.length ? user.sign : @"进入个人空间查看 TA 的全部投稿";

    NSString *nextAvatar = user.avatar ?: @"";
    if (nextAvatar.length > 0 && [self.loadedAvatarURL isEqualToString:nextAvatar] &&
        (self.avatarView.image != nil || self.avatarToken != nil)) {
        self.initialLabel.hidden = (self.avatarView.image != nil);
        return;
    }
    if (self.avatarToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.avatarToken];
        self.avatarToken = nil;
    }
    self.loadedAvatarURL = nextAvatar;
    UIImage *cachedAvatar = nextAvatar.length
        ? [[BNImageLoader sharedLoader] cachedAvatarAtURL:nextAvatar targetWidth:104]
        : nil;
    if (cachedAvatar) {
        self.avatarView.image = cachedAvatar;
        self.avatarView.backgroundColor = UIColor.clearColor;
        self.initialLabel.hidden = YES;
        return;
    }
    self.initialLabel.hidden = NO;
    self.avatarView.image = nil;
    self.avatarView.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleControlFill];
    if (nextAvatar.length) {
        __weak typeof(self) weakSelf = self;
        self.avatarToken = [[BNImageLoader sharedLoader] loadAvatarAtURL:nextAvatar targetWidth:104 completion:^(UIImage *image) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self.avatarToken = nil;
            if (image) {
                self.avatarView.image = image;
                self.avatarView.backgroundColor = UIColor.clearColor;
                self.initialLabel.hidden = YES;
            }
        }];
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
    BNStyleSurfaceCard(self.cardView, BNRadiusSurface);
    BNStyleAvatarRing(self.avatarView);
    if (!self.avatarView.image) self.avatarView.backgroundColor = [theme color:BNColorRoleControlFill];
    self.initialLabel.font = [theme font:BNTextRoleCardTitle];
    self.initialLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.nameLabel.font = [theme font:BNTextRoleCardTitle];
    self.nameLabel.textColor = [theme color:BNColorRoleTextPrimary];
    if (self.userLevel > 0) {
        self.levelBadgeView.image = [theme commentLevelBadgeImageForLevel:self.userLevel isSenior:NO];
    }
    self.metaLabel.font = [theme monospacedFont:BNTextRoleMeta];
    self.metaLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.signLabel.font = [theme font:BNTextRoleMeta];
    self.signLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.chevronView.image = [theme iconNamed:@"chevron-right" size:BNIconSizeMedium filled:NO];
    self.chevronView.tintColor = [theme color:BNColorRoleTextTertiary];
}

@end

#pragma mark - Search

static NSString * const BNRecentSearchesKey = @"BNRecentSearches";
static NSString * const BNSearchDiscoverHiddenKey = @"BNSearchDiscoverHidden";

@interface BNSearchHitButton : UIButton
@end

@implementation BNSearchHitButton

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat dx = MIN(0.0, (CGRectGetWidth(self.bounds) - BNTouchTargetMin) * 0.5);
    CGFloat dy = MIN(0.0, (CGRectGetHeight(self.bounds) - BNTouchTargetMin) * 0.5);
    return CGRectContainsPoint(CGRectInset(self.bounds, dx, dy), point);
}

@end

static void BNConfigureLandingHeaderActionButton(UIButton *button, NSString *iconName, NSString *title) {
    BNTheme *theme = [BNTheme sharedTheme];
    [button setImage:[theme iconNamed:iconName size:BNIconSizeSmall filled:NO] forState:UIControlStateNormal];
    [button setTitle:title forState:UIControlStateNormal];
    button.tintColor = [theme color:BNColorRoleTextSecondary];
    [button setTitleColor:[theme color:BNColorRoleTextSecondary] forState:UIControlStateNormal];
    button.titleLabel.font = [theme font:BNTextRoleMeta];
    button.imageEdgeInsets = UIEdgeInsetsMake(0, -3, 0, 3);
    button.titleEdgeInsets = UIEdgeInsetsMake(0, 3, 0, -3);
    button.contentEdgeInsets = UIEdgeInsetsMake(6, BNSpace8, 6, BNSpace8);
}

@interface BNSearchViewController () <UITextFieldDelegate, UITableViewDataSource, UITableViewDelegate, UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching, UIScrollViewDelegate, UIGestureRecognizerDelegate, BNInteractivePopHandling, BNPanelContentController>
@property (nonatomic, strong) UIView *searchHeaderBar;
@property (nonatomic, strong) UIView *inlineHeaderDivider;
@property (nonatomic, strong) NSLayoutConstraint *headerBottomToField;
@property (nonatomic, strong) NSLayoutConstraint *headerBottomToFilter;
@property (nonatomic, strong) UIButton *backButton;
@property (nonatomic, strong) NSLayoutConstraint *backLeading;
@property (nonatomic, strong) BNLeftEdgePanGestureRecognizer *edgeBackGesture;
@property (nonatomic, assign) BOOL showingSearchFlow;
@property (nonatomic, assign) NSInteger landingTransitionGeneration;
@property (nonatomic, strong) BNSearchField *searchField;
@property (nonatomic, strong) UIView *filterContainer;
@property (nonatomic, strong) BNFilterPillBar *typeBar;
@property (nonatomic, strong) UIScrollView *sortScrollView;
@property (nonatomic, strong) BNFilterPillBar *sortBar;
@property (nonatomic, strong) NSLayoutConstraint *searchLeading;
@property (nonatomic, strong) NSLayoutConstraint *searchTrailing;
@property (nonatomic, strong) NSLayoutConstraint *filterLeading;
@property (nonatomic, strong) NSLayoutConstraint *filterTrailing;
@property (nonatomic, strong) NSLayoutConstraint *filterHeight;
@property (nonatomic, strong) NSLayoutConstraint *suggestLeading;
@property (nonatomic, strong) NSLayoutConstraint *suggestTrailing;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *filterRegularConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *filterCompactConstraints;
@property (nonatomic, assign) BOOL compactFilterLayout;
@property (nonatomic, assign) CGFloat lastHorizontalEdge;
@property (nonatomic, assign) CGFloat lastResultsWidth;

@property (nonatomic, strong) UIScrollView *landingScrollView;
@property (nonatomic, strong) UIRefreshControl *landingRefreshControl;
@property (nonatomic, strong) UIView *hotCard;
@property (nonatomic, strong) UIImageView *hotIconView;
@property (nonatomic, strong) UILabel *hotTitleLabel;
@property (nonatomic, strong) UIButton *hotRefreshButton;
@property (nonatomic, strong) UILabel *hotStatusLabel;
@property (nonatomic, strong) NSMutableArray<BNHotSearchRowControl *> *hotRowControls;

@property (nonatomic, strong) UIView *historyCard;
@property (nonatomic, strong) UIImageView *historyIconView;
@property (nonatomic, strong) UILabel *historyTitleLabel;
@property (nonatomic, strong) UIButton *historyClearButton;
@property (nonatomic, strong) UILabel *historyEmptyLabel;
@property (nonatomic, strong) NSMutableArray<BNSearchWordButton *> *historyChipButtons;

@property (nonatomic, strong) UIView *discoverCard;
@property (nonatomic, strong) UILabel *discoverTitleLabel;
@property (nonatomic, strong) UIButton *discoverRotateButton;
@property (nonatomic, strong) UIButton *discoverToggleButton;
@property (nonatomic, strong) UILabel *discoverHintLabel;
@property (nonatomic, strong) NSMutableArray<BNSearchWordButton *> *discoverButtons;

@property (nonatomic, assign) CGFloat lastLandingWidth;
@property (nonatomic, assign) BOOL landingLayoutDirty;

@property (nonatomic, strong) UITableView *suggestionTable;
@property (nonatomic, strong) UITableView *usersTable;
@property (nonatomic, strong) UIRefreshControl *usersRefreshControl;
@property (nonatomic, strong) BNLoadMoreFooter *usersFooter;
@property (nonatomic, strong) UIView *suggestionPanel;
@property (nonatomic, strong) NSLayoutConstraint *suggestionHeight;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UICollectionView *resultsCollection;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) BNStateView *stateView;

@property (nonatomic, copy) NSArray<NSString *> *recentSearches;
@property (nonatomic, copy) NSArray<NSDictionary *> *hotItems;
@property (nonatomic, copy) NSArray<NSString *> *discoverPool;
@property (nonatomic, assign) NSInteger discoverOffset;
@property (nonatomic, assign) BOOL discoverHidden;
@property (nonatomic, copy, nullable) NSString *defaultKeyword;
@property (nonatomic, copy) NSArray<NSString *> *suggestions;
@property (nonatomic, copy) NSArray<BNVideo *> *results;
@property (nonatomic, copy) NSArray<BNUserSearchItem *> *userResults;
@property (nonatomic, copy) NSString *currentKeyword;
@property (nonatomic, assign) NSInteger searchTypeIndex;
@property (nonatomic, assign) NSInteger videoSortIndex;
@property (nonatomic, strong) dispatch_block_t suggestionWork;
@property (nonatomic, assign) NSInteger suggestionGeneration;
@property (nonatomic, assign) NSInteger resultsGeneration;
@property (nonatomic, assign) NSInteger squareGeneration;
@property (nonatomic, assign) NSInteger placeholderGeneration;
@property (nonatomic, assign) BOOL hotLoading;
@property (nonatomic, assign) BOOL hotError;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL loadingMore;
@property (nonatomic, assign) BOOL showSkeleton;
@property (nonatomic, assign) BOOL hasMore;
@property (nonatomic, assign) BOOL footerRetry;
@property (nonatomic, assign) NSInteger page;
@property (nonatomic, weak) BNLoadMoreFooter *visibleFooter;
@property (nonatomic, strong) NSMutableDictionary<NSIndexPath *, id> *prefetchTokens;
@property (nonatomic, strong, nullable) BNBackdropView *backdropView;
@property (nonatomic, assign) CGFloat lastResultsScrollY;
@property (nonatomic, assign) CGFloat lastKeyboardOverlap;
@property (nonatomic, assign) BOOL searchHeaderCollapsed;
@property (nonatomic, assign) BOOL landingDataLoaded;
@property (nonatomic, assign) BOOL hasAppliedTheme;
@property (nonatomic, assign) BOOL appliedThemeDark;
@property (nonatomic, assign) BOOL appliedHasBg;
@property (nonatomic, assign) BOOL appliedPushed;
@property (nonatomic, assign) BOOL themeDirty;
#if BN_AUTOMATION
@property (nonatomic, assign) BOOL searchRaceTestRan;
@property (nonatomic, assign) BOOL didRunScrollPerf;
@property (nonatomic, assign) BOOL scrollPerfPreloadedMore;
@property (nonatomic, strong, nullable) CADisplayLink *scrollPerfLink;
@property (nonatomic, assign) CFTimeInterval scrollPerfStartTs;
@property (nonatomic, assign) CFTimeInterval scrollPerfPrevTs;
@property (nonatomic, assign) CGFloat scrollPerfOriginY;
@property (nonatomic, assign) CGFloat scrollPerfTargetDistance;
@property (nonatomic, assign) CGFloat scrollPerfVelocity;
@property (nonatomic, copy, nullable) NSString *scrollPerfModeName;
@property (nonatomic, strong, nullable) NSMutableArray<NSString *> *scrollPerfPendingModes;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *scrollPerfDeltasMs;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *scrollPerfWorkMs;
#endif
@end

@implementation BNSearchViewController

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (!self) return nil;
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:BNRecentSearchesKey];
    NSMutableArray<NSString *> *recent = [NSMutableArray array];
    for (id item in saved) {
        if ([item isKindOfClass:NSString.class] && [item length]) [recent addObject:item];
    }
    _recentSearches = recent;
    _hotItems = @[];
    _discoverPool = @[];
    _discoverHidden = [[NSUserDefaults standardUserDefaults] boolForKey:BNSearchDiscoverHiddenKey];
    _suggestions = @[];
    _results = @[];
    _userResults = @[];
    _hotRowControls = [NSMutableArray array];
    _historyChipButtons = [NSMutableArray array];
    _discoverButtons = [NSMutableArray array];
    _prefetchTokens = [NSMutableDictionary dictionary];
    _landingLayoutDirty = YES;
    _hasMore = YES;
    _page = 1;
    self.title = @"搜索";
    return self;
}

- (BOOL)isPushedOnNavigationStack {
    return !self.inlineMode &&
           !self.bn_panelNavigationController &&
           self.navigationController != nil &&
           self.navigationController.viewControllers.count > 1 &&
           [self.navigationController.viewControllers containsObject:self] &&
           self.navigationController.viewControllers.firstObject != self;
}

- (BOOL)alwaysShowsBackButton {
    return self.inlineMode || (self.bn_panelNavigationController != nil) || [self isPushedOnNavigationStack];
}

- (CGFloat)backButtonLeadOffset {
    return BNTouchTargetMin;
}

- (UIColor *)resolvedInlineBackgroundColor {
    if (self.inlineBackgroundColorProvider) {
        UIColor *bg = self.inlineBackgroundColorProvider();
        if (bg) return bg;
    }
    return [[BNTheme sharedTheme] color:BNColorRoleBackground];
}

- (void)dismissActiveInput {
    [self cancelPendingSuggestionsAndHidePanel];
    [self.searchField resignFirstResponder];
}

- (BOOL)hasHorizontalSwipeBlockerAtPointInWindow:(CGPoint)pointInWindow {
    if (!self.isViewLoaded) return NO;
    CGPoint localPoint = [self.view convertPoint:pointInWindow fromView:nil];
    UIView *hitView = [self.view hitTest:localPoint withEvent:nil];
    UIView *cursor = hitView;
    while (cursor && cursor != self.view) {
        if ([cursor isKindOfClass:[UISlider class]] ||
            [cursor isKindOfClass:[BNFilterPillBar class]] ||
            cursor == self.sortScrollView) {
            return YES;
        }
        if (([cursor isKindOfClass:[UITextField class]] || [cursor isKindOfClass:[UITextView class]]) &&
            cursor.isFirstResponder) {
            return YES;
        }
        if ([cursor isKindOfClass:[UIScrollView class]]) {
            UIScrollView *sv = (UIScrollView *)cursor;
            if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 2.0) {
                return YES;
            }
        }
        cursor = cursor.superview;
    }
    return NO;
}

#pragma mark - BNInteractivePopHandling & BNPanelContentController

- (BOOL)bn_shouldAllowInteractivePopAtPoint:(CGPoint)point {
    return ![self hasHorizontalSwipeBlockerAtPointInWindow:point];
}

- (nullable NSString *)panelUniqueKey {
    return self.currentKeyword.length ? [NSString stringWithFormat:@"search:%@", self.currentKeyword] : nil;
}

- (void)panelWillDisappearAnimated:(BOOL)animated {
    (void)animated;
    [self dismissActiveInput];
}

- (void)panelDismissActiveInputs {
    [self dismissActiveInput];
}

- (void)panelTeardownOnPop {
    [self dismissActiveInput];
    [self cancelPrefetchTokens];
    self.resultsGeneration += 1;
    self.squareGeneration += 1;
    self.placeholderGeneration += 1;
}

- (BOOL)panelShouldBeginInteractivePopAtPoint:(CGPoint)pointInView {
    CGPoint windowPoint = [self.view convertPoint:pointInView toView:nil];
    return ![self hasHorizontalSwipeBlockerAtPointInWindow:windowPoint];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = self.inlineMode
        ? [self resolvedInlineBackgroundColor]
        : [[BNTheme sharedTheme] color:BNColorRoleBackground];
    if (self.inlineMode) {
        self.view.clipsToBounds = YES;
    }

    _edgeBackGesture = [[BNLeftEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(handleEdgeBack:)];
    _edgeBackGesture.maximumNumberOfTouches = 1;
    _edgeBackGesture.cancelsTouchesInView = YES;
    _edgeBackGesture.delaysTouchesBegan = NO;
    _edgeBackGesture.delegate = self;
    _edgeBackGesture.enabled = !self.inlineMode;
    [self.view addGestureRecognizer:_edgeBackGesture];

    [self buildLandingViews];

    BNVideoGridLayout *resultsLayout = [[BNVideoGridLayout alloc] init];
    if (self.inlineMode) {
        resultsLayout.gap = BNLayoutGridGap;
        resultsLayout.lineGap = BNSpace16;
        resultsLayout.sectionInset = UIEdgeInsetsMake(BNSpace8, BNLayoutEdgeCompact, BNSpace24, BNLayoutEdgeCompact);
    } else {
        resultsLayout.sectionInset = UIEdgeInsetsMake(BNSpace8, BNLayoutEdgeWide, BNSpace32, BNLayoutEdgeWide);
    }
    _resultsCollection = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:resultsLayout];
    _resultsCollection.translatesAutoresizingMaskIntoConstraints = NO;
    _resultsCollection.backgroundColor = UIColor.clearColor;
    _resultsCollection.dataSource = self;
    _resultsCollection.delegate = self;
    _resultsCollection.prefetchDataSource = self;
    _resultsCollection.alwaysBounceVertical = YES;
    _resultsCollection.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [_resultsCollection registerClass:BNVideoCardCell.class forCellWithReuseIdentifier:@"video"];
    [_resultsCollection registerClass:BNLoadMoreFooter.class
          forSupplementaryViewOfKind:UICollectionElementKindSectionFooter
                 withReuseIdentifier:@"footer"];
    _resultsCollection.hidden = YES;
    BNInstallHorizontalSwipeGuard(_resultsCollection);
    [self.view addSubview:_resultsCollection];

    _refreshControl = [[UIRefreshControl alloc] init];
    [_refreshControl addTarget:self action:@selector(refreshResults) forControlEvents:UIControlEventValueChanged];
    _resultsCollection.refreshControl = _refreshControl;

    _usersTable = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _usersTable.translatesAutoresizingMaskIntoConstraints = NO;
    _usersTable.backgroundColor = UIColor.clearColor;
    _usersTable.separatorStyle = UITableViewCellSeparatorStyleNone;
    _usersTable.alwaysBounceVertical = YES;
    _usersTable.rowHeight = 96;
    _usersTable.estimatedRowHeight = 0;
    _usersTable.dataSource = self;
    _usersTable.delegate = self;
    _usersTable.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [_usersTable registerClass:BNSearchUserCell.class forCellReuseIdentifier:@"user"];
    _usersTable.hidden = YES;
    BNInstallHorizontalSwipeGuard(_usersTable);
    [self.view addSubview:_usersTable];

    _usersRefreshControl = [[UIRefreshControl alloc] init];
    [_usersRefreshControl addTarget:self action:@selector(refreshResults) forControlEvents:UIControlEventValueChanged];
    _usersTable.refreshControl = _usersRefreshControl;

    _usersFooter = [[BNLoadMoreFooter alloc] initWithFrame:CGRectMake(0, 0, 1, 56)];
    _usersFooter.hidden = YES;
    __weak typeof(self) weakSelf = self;
    _usersFooter.retryHandler = ^{ [weakSelf loadMoreUsers]; };
    _usersTable.tableFooterView = _usersFooter;

    _stateView = [BNStateView new];
    _stateView.hidden = YES;
    _stateView.retryHandler = ^{ [weakSelf retryCurrentSearch]; };
    [self.view addSubview:_stateView];

    _searchHeaderBar = [UIView new];
    _searchHeaderBar.translatesAutoresizingMaskIntoConstraints = NO;
    _searchHeaderBar.clipsToBounds = NO;
    [self.view addSubview:_searchHeaderBar];

    _inlineHeaderDivider = [UIView new];
    _inlineHeaderDivider.translatesAutoresizingMaskIntoConstraints = NO;
    _inlineHeaderDivider.hidden = !self.inlineMode;
    [_searchHeaderBar addSubview:_inlineHeaderDivider];

    _backButton = [BNSearchHitButton buttonWithType:UIButtonTypeSystem];
    _backButton.translatesAutoresizingMaskIntoConstraints = NO;
    _backButton.layer.masksToBounds = YES;
    _backButton.accessibilityLabel = self.inlineMode ? @"返回评论" : ([self isPushedOnNavigationStack] ? @"返回" : @"返回搜索广场");
    BOOL showInitialBack = [self alwaysShowsBackButton];
    _backButton.hidden = !showInitialBack;
    _backButton.alpha = showInitialBack ? 1.0 : 0.0;
    [_backButton addTarget:self action:@selector(returnToLanding) forControlEvents:UIControlEventTouchUpInside];
    [_searchHeaderBar addSubview:_backButton];

    _searchField = [[BNSearchField alloc] initWithFrame:CGRectZero];
    _searchField.delegate = self;
    [_searchField addTarget:self action:@selector(searchFieldChanged) forControlEvents:UIControlEventEditingChanged];
    [_searchField addTarget:self action:@selector(searchSubmitted) forControlEvents:UIControlEventEditingDidEndOnExit];
    [_searchHeaderBar addSubview:_searchField];

    _filterContainer = [UIView new];
    _filterContainer.translatesAutoresizingMaskIntoConstraints = NO;
    _filterContainer.hidden = YES;
    [_searchHeaderBar addSubview:_filterContainer];

    _typeBar = [[BNFilterPillBar alloc] initWithTitles:@[@"视频", @"UP主"]];
    _typeBar.selectionHandler = ^(NSInteger index) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.searchTypeIndex == index) return;
        self.searchTypeIndex = index;
        self.sortBar.hidden = (index != 0);
        self.sortScrollView.hidden = (index != 0);
        [self updateFilterHeight];
        if (self.currentKeyword.length) {
            [self performSearch:self.currentKeyword];
        }
    };
    [_filterContainer addSubview:_typeBar];

    _sortScrollView = [UIScrollView new];
    _sortScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _sortScrollView.showsHorizontalScrollIndicator = NO;
    _sortScrollView.showsVerticalScrollIndicator = NO;
    _sortScrollView.alwaysBounceHorizontal = NO;
    [_filterContainer addSubview:_sortScrollView];

    _sortBar = [[BNFilterPillBar alloc] initWithTitles:@[@"综合排序", @"最多播放", @"最新发布", @"最多弹幕"]];
    _sortBar.selectionHandler = ^(NSInteger index) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.videoSortIndex == index) return;
        self.videoSortIndex = index;
        if (self.currentKeyword.length && self.searchTypeIndex == 0) {
            [self performSearch:self.currentKeyword];
        }
    };
    [_sortScrollView addSubview:_sortBar];

    _hintLabel = [UILabel new];
    _hintLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _hintLabel.textAlignment = NSTextAlignmentCenter;
    _hintLabel.numberOfLines = 2;
    _hintLabel.hidden = YES;
    [self.view addSubview:_hintLabel];

    _suggestionPanel = [UIView new];
    _suggestionPanel.translatesAutoresizingMaskIntoConstraints = NO;
    _suggestionPanel.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
    _suggestionPanel.layer.shadowRadius = 16;
    _suggestionPanel.layer.shadowOpacity = 0.10;
    _suggestionPanel.layer.shadowOffset = CGSizeMake(0, 6);
    _suggestionPanel.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    _suggestionPanel.hidden = YES;
    [self.view addSubview:_suggestionPanel];

    _suggestionTable = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _suggestionTable.translatesAutoresizingMaskIntoConstraints = NO;
    _suggestionTable.backgroundColor = UIColor.clearColor;
    _suggestionTable.separatorInset = UIEdgeInsetsMake(0, BNLayoutPanelInset + BNSpace32, 0, BNLayoutPanelInset);
    _suggestionTable.tableFooterView = [UIView new];
    _suggestionTable.dataSource = self;
    _suggestionTable.delegate = self;
    _suggestionTable.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
    _suggestionTable.layer.masksToBounds = YES;
    [_suggestionTable registerClass:BNSearchRowCell.class forCellReuseIdentifier:@"row"];
    [_suggestionPanel addSubview:_suggestionTable];

    CGFloat initialEdge = self.inlineMode ? BNLayoutEdgeCompact : BNLayoutEdgeWide;
    CGFloat initialLead = [self alwaysShowsBackButton] ? (initialEdge + [self backButtonLeadOffset]) : initialEdge;
    CGFloat backSize = 36.0;
    CGFloat fieldTop = self.inlineMode ? 6.0 : BNSpace16;
    CGFloat fieldHeight = self.inlineMode ? 36.0 : BNTouchTargetMin;
    CGFloat fieldBottom = self.inlineMode ? 6.0 : BNSpace12;
    CGFloat filterGap = self.inlineMode ? 6.0 : BNSpace8;
    _headerBottomToField = [_searchHeaderBar.bottomAnchor constraintEqualToAnchor:_searchField.bottomAnchor constant:fieldBottom];
    _headerBottomToFilter = [_searchHeaderBar.bottomAnchor constraintEqualToAnchor:_filterContainer.bottomAnchor constant:filterGap];
    _suggestionHeight = [_suggestionPanel.heightAnchor constraintEqualToConstant:0];
    _backLeading = [_backButton.leadingAnchor constraintEqualToAnchor:_searchHeaderBar.leadingAnchor constant:initialEdge];
    _searchLeading = [_searchField.leadingAnchor constraintEqualToAnchor:_searchHeaderBar.leadingAnchor constant:initialLead];
    _searchTrailing = [_searchField.trailingAnchor constraintEqualToAnchor:_searchHeaderBar.trailingAnchor constant:-initialEdge];
    _filterLeading = [_filterContainer.leadingAnchor constraintEqualToAnchor:_searchHeaderBar.leadingAnchor constant:initialEdge];
    _filterTrailing = [_filterContainer.trailingAnchor constraintEqualToAnchor:_searchHeaderBar.trailingAnchor constant:-initialEdge];
    _filterHeight = [_filterContainer.heightAnchor constraintEqualToConstant:BNSpace32];
    _suggestLeading = [_suggestionPanel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:initialLead];
    _suggestTrailing = [_suggestionPanel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-initialEdge];

    NSLayoutConstraint *sortWidthHug = [_sortScrollView.widthAnchor constraintEqualToAnchor:_sortBar.widthAnchor];
    sortWidthHug.priority = UILayoutPriorityDefaultLow;
    _filterRegularConstraints = @[
        [_typeBar.leadingAnchor constraintEqualToAnchor:_filterContainer.leadingAnchor],
        [_typeBar.centerYAnchor constraintEqualToAnchor:_filterContainer.centerYAnchor],
        [_typeBar.heightAnchor constraintEqualToConstant:BNSpace32],
        [_sortScrollView.leadingAnchor constraintGreaterThanOrEqualToAnchor:_typeBar.trailingAnchor constant:BNSpace16],
        [_sortScrollView.trailingAnchor constraintEqualToAnchor:_filterContainer.trailingAnchor],
        [_sortScrollView.centerYAnchor constraintEqualToAnchor:_filterContainer.centerYAnchor],
        [_sortScrollView.heightAnchor constraintEqualToConstant:BNSpace32],
        sortWidthHug,
    ];
    _filterCompactConstraints = @[
        [_typeBar.topAnchor constraintEqualToAnchor:_filterContainer.topAnchor],
        [_typeBar.leadingAnchor constraintEqualToAnchor:_filterContainer.leadingAnchor],
        [_typeBar.trailingAnchor constraintLessThanOrEqualToAnchor:_filterContainer.trailingAnchor],
        [_typeBar.heightAnchor constraintEqualToConstant:BNSpace32],
        [_sortScrollView.topAnchor constraintEqualToAnchor:_typeBar.bottomAnchor constant:BNSpace8],
        [_sortScrollView.leadingAnchor constraintEqualToAnchor:_filterContainer.leadingAnchor],
        [_sortScrollView.trailingAnchor constraintEqualToAnchor:_filterContainer.trailingAnchor],
        [_sortScrollView.heightAnchor constraintEqualToConstant:BNSpace32],
    ];
    _lastHorizontalEdge = initialEdge;
    [NSLayoutConstraint activateConstraints:@[
        [_searchHeaderBar.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_searchHeaderBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_searchHeaderBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        _headerBottomToField,

        [_backButton.centerYAnchor constraintEqualToAnchor:_searchField.centerYAnchor],
        _backLeading,
        [_backButton.widthAnchor constraintEqualToConstant:backSize],
        [_backButton.heightAnchor constraintEqualToConstant:backSize],

        [_searchField.topAnchor constraintEqualToAnchor:_searchHeaderBar.topAnchor constant:fieldTop],
        _searchLeading,
        _searchTrailing,
        [_searchField.heightAnchor constraintEqualToConstant:fieldHeight],

        [_inlineHeaderDivider.leadingAnchor constraintEqualToAnchor:_searchHeaderBar.leadingAnchor constant:initialEdge],
        [_inlineHeaderDivider.trailingAnchor constraintEqualToAnchor:_searchHeaderBar.trailingAnchor constant:-initialEdge],
        [_inlineHeaderDivider.bottomAnchor constraintEqualToAnchor:_searchHeaderBar.bottomAnchor],
        [_inlineHeaderDivider.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],

        [_filterContainer.topAnchor constraintEqualToAnchor:_searchField.bottomAnchor constant:filterGap],
        _filterLeading,
        _filterTrailing,
        _filterHeight,

        [_sortBar.topAnchor constraintEqualToAnchor:_sortScrollView.topAnchor],
        [_sortBar.bottomAnchor constraintEqualToAnchor:_sortScrollView.bottomAnchor],
        [_sortBar.leadingAnchor constraintEqualToAnchor:_sortScrollView.leadingAnchor],
        [_sortBar.trailingAnchor constraintEqualToAnchor:_sortScrollView.trailingAnchor],
        [_sortBar.heightAnchor constraintEqualToAnchor:_sortScrollView.heightAnchor],

        [_landingScrollView.topAnchor constraintEqualToAnchor:_searchField.bottomAnchor constant:fieldBottom],
        [_landingScrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_landingScrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_landingScrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_resultsCollection.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_resultsCollection.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_resultsCollection.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_resultsCollection.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_usersTable.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_usersTable.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_usersTable.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_usersTable.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_hintLabel.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:96],
        [_hintLabel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_hintLabel.widthAnchor constraintLessThanOrEqualToConstant:440],
        [_hintLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeCompact],
        [_hintLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeCompact],

        [_stateView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_stateView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:28],
        [_stateView.widthAnchor constraintLessThanOrEqualToConstant:460],
        [_stateView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide],
        [_stateView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide],

        [_suggestionPanel.topAnchor constraintEqualToAnchor:_searchField.bottomAnchor constant:BNSpace8],
        _suggestLeading,
        _suggestTrailing,
        _suggestionHeight,

        [_suggestionTable.topAnchor constraintEqualToAnchor:_suggestionPanel.topAnchor],
        [_suggestionTable.leadingAnchor constraintEqualToAnchor:_suggestionPanel.leadingAnchor],
        [_suggestionTable.trailingAnchor constraintEqualToAnchor:_suggestionPanel.trailingAnchor],
        [_suggestionTable.bottomAnchor constraintEqualToAnchor:_suggestionPanel.bottomAnchor],
    ]];
    [NSLayoutConstraint activateConstraints:_filterRegularConstraints];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNBackgroundDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [self updateResultsInsetsWithKeyboardOverlap:0.0];
    [self rebuildHistoryCard];
    [self rebuildDiscoverCard];
    [self applyTheme];
    self.landingDataLoaded = !self.inlineMode;
    if (!self.inlineMode) {
        [self loadLandingData];
    }
}

- (void)buildLandingViews {
    _landingScrollView = [UIScrollView new];
    _landingScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _landingScrollView.backgroundColor = UIColor.clearColor;
    _landingScrollView.alwaysBounceVertical = YES;
    _landingScrollView.alwaysBounceHorizontal = NO;
    _landingScrollView.showsHorizontalScrollIndicator = NO;
    _landingScrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    _landingScrollView.delegate = self;
    BNInstallHorizontalSwipeGuard(_landingScrollView);
    [self.view addSubview:_landingScrollView];

    _landingRefreshControl = [[UIRefreshControl alloc] init];
    [_landingRefreshControl addTarget:self action:@selector(landingPulledToRefresh) forControlEvents:UIControlEventValueChanged];
    _landingScrollView.refreshControl = _landingRefreshControl;

    // 1. Hot searches card
    _hotCard = [UIView new];
    [_landingScrollView addSubview:_hotCard];

    _hotIconView = [UIImageView new];
    _hotIconView.contentMode = UIViewContentModeScaleAspectFit;
    [_hotCard addSubview:_hotIconView];

    _hotTitleLabel = [UILabel new];
    _hotTitleLabel.text = @"B站热搜";
    [_hotCard addSubview:_hotTitleLabel];

    _hotRefreshButton = [BNSearchHitButton buttonWithType:UIButtonTypeSystem];
    _hotRefreshButton.accessibilityLabel = @"刷新热搜";
    [_hotRefreshButton addTarget:self action:@selector(hotRefreshTapped) forControlEvents:UIControlEventTouchUpInside];
    [_hotCard addSubview:_hotRefreshButton];

    _hotStatusLabel = [UILabel new];
    _hotStatusLabel.textAlignment = NSTextAlignmentCenter;
    _hotStatusLabel.numberOfLines = 2;
    _hotStatusLabel.userInteractionEnabled = YES;
    [_hotStatusLabel addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(hotRefreshTapped)]];
    [_hotCard addSubview:_hotStatusLabel];

    // 2. Search history card
    _historyCard = [UIView new];
    [_landingScrollView addSubview:_historyCard];

    _historyIconView = [UIImageView new];
    _historyIconView.contentMode = UIViewContentModeScaleAspectFit;
    [_historyCard addSubview:_historyIconView];

    _historyTitleLabel = [UILabel new];
    _historyTitleLabel.text = @"搜索历史";
    [_historyCard addSubview:_historyTitleLabel];

    _historyClearButton = [BNSearchHitButton buttonWithType:UIButtonTypeSystem];
    _historyClearButton.accessibilityLabel = @"清空搜索历史";
    [_historyClearButton addTarget:self action:@selector(clearRecent) forControlEvents:UIControlEventTouchUpInside];
    [_historyCard addSubview:_historyClearButton];

    _historyEmptyLabel = [UILabel new];
    _historyEmptyLabel.text = @"暂无搜索历史";
    _historyEmptyLabel.textAlignment = NSTextAlignmentCenter;
    _historyEmptyLabel.numberOfLines = 1;
    [_historyCard addSubview:_historyEmptyLabel];

    // 3. Search discover card
    _discoverCard = [UIView new];
    [_landingScrollView addSubview:_discoverCard];

    _discoverTitleLabel = [UILabel new];
    _discoverTitleLabel.text = @"搜索发现";
    [_discoverCard addSubview:_discoverTitleLabel];

    _discoverRotateButton = [BNSearchHitButton buttonWithType:UIButtonTypeSystem];
    _discoverRotateButton.accessibilityLabel = @"换一换搜索发现";
    [_discoverRotateButton addTarget:self action:@selector(rotateDiscoverTapped) forControlEvents:UIControlEventTouchUpInside];
    [_discoverCard addSubview:_discoverRotateButton];

    _discoverToggleButton = [BNSearchHitButton buttonWithType:UIButtonTypeSystem];
    [_discoverToggleButton addTarget:self action:@selector(toggleDiscoverTapped) forControlEvents:UIControlEventTouchUpInside];
    [_discoverCard addSubview:_discoverToggleButton];

    _discoverHintLabel = [UILabel new];
    _discoverHintLabel.textAlignment = NSTextAlignmentCenter;
    _discoverHintLabel.numberOfLines = 2;
    [_discoverCard addSubview:_discoverHintLabel];
}

- (void)dealloc {
#if BN_AUTOMATION
    [self.scrollPerfLink invalidate];
    self.scrollPerfLink = nil;
#endif
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (self.suggestionWork) dispatch_block_cancel(self.suggestionWork);
    for (id token in _prefetchTokens.allValues) {
        [[BNImageLoader sharedLoader] cancelImageLoad:token];
    }
    [_prefetchTokens removeAllObjects];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.themeDirty || (self.hasAppliedTheme && self.appliedPushed != [self isPushedOnNavigationStack])) {
        self.themeDirty = NO;
        [self applyTheme];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
#if BN_AUTOMATION
    [self.scrollPerfLink invalidate];
    self.scrollPerfLink = nil;
#endif
}

- (void)cancelPrefetchTokens {
    for (id token in self.prefetchTokens.allValues) {
        [[BNImageLoader sharedLoader] cancelImageLoad:token];
    }
    [self.prefetchTokens removeAllObjects];
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.inlineMode) {
        NSString *autoKeyword = BNAutomationAction(@"BN_SEARCH_KEYWORD");
        NSString *autoSuggest = BNAutomationAction(@"BN_SEARCH_SUGGEST");
        if (autoKeyword.length && self.searchField.text.length == 0) {
            self.searchField.text = autoKeyword;
            [self searchSubmitted];
        } else if (autoSuggest.length && self.searchField.text.length == 0) {
            self.searchField.text = autoSuggest;
            [self.searchField becomeFirstResponder];
            [self searchFieldChanged];
        }
#if BN_AUTOMATION
        if ([BNAutomationValue(@"BN_SCROLL_PERF") isEqualToString:@"suite"] &&
            [BNAutomationValue(@"BN_AUTO_SECTION") isEqualToString:@"search"] &&
            BNAutomationValue(@"BN_OPEN_BVID").length == 0 &&
            !autoKeyword.length && !autoSuggest.length &&
            self.searchField.text.length == 0 && !self.showingSearchFlow) {
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || !self.view.window || self.showingSearchFlow) return;
                NSString *kw = self.defaultKeyword.length ? self.defaultKeyword : @"动画";
                [self submitSearchWithKeyword:kw];
            });
        }
        if ([BNAutomationAction(@"BN_SEARCH_RACE_TEST") isEqualToString:@"1"] && !self.searchRaceTestRan) {
            self.searchRaceTestRan = YES;
            NSString *raceTerm = self.searchField.text.length ? self.searchField.text : @"动画";
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                self.searchField.text = raceTerm;
                [self.searchField becomeFirstResponder];
                [self searchFieldChanged];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) s2 = weakSelf;
                    if (!s2) return;
                    [s2 submitSearchWithKeyword:raceTerm];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) s3 = weakSelf;
                        if (!s3) return;
                        BOOL suggestHidden = (s3.suggestionPanel.hidden && s3.hintLabel.hidden && s3.suggestions.count == 0);
                        [s3 setSearchHeaderCollapsed:YES animated:NO];
                        BOOL headerCollapsed = (s3.searchHeaderCollapsed &&
                                                s3.searchHeaderBar.alpha < 0.01 &&
                                                s3.searchHeaderBar.transform.ty < -1.0 &&
                                                !s3.searchHeaderBar.userInteractionEnabled);
                        [s3 setSearchHeaderCollapsed:NO animated:NO];
                        BOOL headerRestored = (!s3.searchHeaderCollapsed &&
                                               s3.searchHeaderBar.alpha > 0.99 &&
                                               CGAffineTransformIsIdentity(s3.searchHeaderBar.transform) &&
                                               s3.searchHeaderBar.userInteractionEnabled);
                        BNTrace(@"search ux_test suggest_hidden=%d header_collapsed=%d header_restored=%d",
                                suggestHidden ? 1 : 0,
                                headerCollapsed ? 1 : 0,
                                headerRestored ? 1 : 0);
                    });
                });
            });
        }
#endif
    }
}

- (CGFloat)resultsTopInset {
    CGFloat topPad = self.inlineMode ? 6.0 : BNSpace16;
    CGFloat fieldH = self.inlineMode ? 36.0 : BNTouchTargetMin;
    CGFloat filterGap = self.inlineMode ? 6.0 : BNSpace8;
    CGFloat filterH = (self.compactFilterLayout && self.searchTypeIndex == 0) ? (BNSpace32 * 2.0 + BNSpace8) : BNSpace32;
    return topPad + fieldH + filterGap + filterH + filterGap;
}

- (void)updateResultsInsetsWithKeyboardOverlap:(CGFloat)overlap {
    self.lastKeyboardOverlap = overlap;
    CGFloat topInset = [self resultsTopInset];
    CGFloat bottomInset = overlap > 0.0 ? (overlap + 8.0) : 0.0;
    CGFloat rightIndicator = self.inlineMode ? 2.0 : 0.0;
    CGFloat indicatorTop = self.searchHeaderCollapsed ? 0.0 : topInset;
    UIEdgeInsets landingInset = UIEdgeInsetsMake(0.0, 0.0, bottomInset, 0.0);
    self.landingScrollView.contentInset = landingInset;
    self.landingScrollView.scrollIndicatorInsets = UIEdgeInsetsMake(0.0, 0.0, bottomInset, rightIndicator);

    UIEdgeInsets resultsInset = UIEdgeInsetsMake(topInset, 0.0, bottomInset, 0.0);
    UIEdgeInsets indicatorInset = UIEdgeInsetsMake(indicatorTop, 0.0, bottomInset, rightIndicator);
    self.resultsCollection.contentInset = resultsInset;
    self.resultsCollection.scrollIndicatorInsets = indicatorInset;

    UIEdgeInsets usersInset = UIEdgeInsetsMake(topInset + 4.0, 0.0, MAX(24.0, bottomInset), 0.0);
    self.usersTable.contentInset = usersInset;
    self.usersTable.scrollIndicatorInsets = indicatorInset;
    self.suggestionTable.contentInset = UIEdgeInsetsZero;
}

- (void)updateSearchHeaderAppearance {
    if (self.inlineMode) {
        self.searchHeaderBar.backgroundColor = [[self resolvedInlineBackgroundColor] colorWithAlphaComponent:0.96];
        return;
    }
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL hasBg = [BNBackgroundManager sharedManager].hasActiveBackground;
    BOOL useBacking = self.showingSearchFlow || !self.filterContainer.hidden || !hasBg;
    self.searchHeaderBar.backgroundColor = useBacking
        ? [[theme color:BNColorRoleBackground] colorWithAlphaComponent:0.96]
        : UIColor.clearColor;
}

- (void)setSearchHeaderFiltersVisible:(BOOL)visible {
    self.filterContainer.hidden = !visible;
    if (visible) {
        self.headerBottomToField.active = NO;
        self.headerBottomToFilter.active = YES;
    } else {
        self.headerBottomToFilter.active = NO;
        self.headerBottomToField.active = YES;
    }
    [self updateSearchHeaderAppearance];
}

- (void)setSearchHeaderCollapsed:(BOOL)collapsed animated:(BOOL)animated {
    if (collapsed && (!self.showingSearchFlow || self.searchField.isFirstResponder)) {
        collapsed = NO;
    }
    if (_searchHeaderCollapsed == collapsed) return;
    _searchHeaderCollapsed = collapsed;
    CGFloat headerH = CGRectGetHeight(self.searchHeaderBar.bounds);
    if (headerH <= 1.0) {
        headerH = [self resultsTopInset];
    }
    CGAffineTransform targetTransform = collapsed
        ? CGAffineTransformMakeTranslation(0.0, -headerH)
        : CGAffineTransformIdentity;
    CGFloat targetAlpha = collapsed ? 0.0 : 1.0;
    self.searchHeaderBar.userInteractionEnabled = !collapsed;
    CGFloat topInset = [self resultsTopInset];
    CGFloat bottomInset = self.lastKeyboardOverlap > 0.0 ? (self.lastKeyboardOverlap + 8.0) : 0.0;
    CGFloat rightIndicator = self.inlineMode ? 2.0 : 0.0;
    UIEdgeInsets indicatorInset = UIEdgeInsetsMake(collapsed ? 0.0 : topInset, 0.0, bottomInset, rightIndicator);
    self.resultsCollection.scrollIndicatorInsets = indicatorInset;
    self.usersTable.scrollIndicatorInsets = indicatorInset;
    if (animated && ![BNTheme sharedTheme].reduceMotion && self.view.window != nil) {
        [UIView animateWithDuration:BNMotionFade
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            self.searchHeaderBar.transform = targetTransform;
            self.searchHeaderBar.alpha = targetAlpha;
        } completion:nil];
    } else {
        [self.searchHeaderBar.layer removeAllAnimations];
        self.searchHeaderBar.transform = targetTransform;
        self.searchHeaderBar.alpha = targetAlpha;
    }
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    self.landingLayoutDirty = YES;
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        self.landingLayoutDirty = YES;
        [self.view setNeedsLayout];
        [self invalidateResultsLayoutIfWidthChanged];
    }];
}

- (void)invalidateResultsLayoutIfWidthChanged {
    CGFloat resultsWidth = CGRectGetWidth(self.resultsCollection.bounds);
    if (resultsWidth > 0.5 && fabs(resultsWidth - self.lastResultsWidth) > 0.5) {
        self.lastResultsWidth = resultsWidth;
        [self.resultsCollection.collectionViewLayout invalidateLayout];
    }
}

- (void)updateFilterHeight {
    CGFloat targetH = (self.compactFilterLayout && self.searchTypeIndex == 0) ? (BNSpace32 * 2.0 + BNSpace8) : BNSpace32;
    if (fabs(self.filterHeight.constant - targetH) > 0.1) {
        self.filterHeight.constant = targetH;
    }
}

- (void)invalidateLandingLayout {
    self.landingLayoutDirty = YES;
    [self.view setNeedsLayout];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = CGRectGetWidth(self.view.bounds);
    CGFloat edge = (self.inlineMode || width < 420.0) ? BNLayoutEdgeCompact : BNLayoutEdgeWide;
    BOOL alwaysBack = [self alwaysShowsBackButton];
    BOOL showBack = alwaysBack || self.showingSearchFlow;
    CGFloat lead = showBack ? (edge + [self backButtonLeadOffset]) : edge;
    if (alwaysBack && (self.backButton.hidden || self.backButton.alpha < 0.99)) {
        self.backButton.hidden = NO;
        self.backButton.alpha = 1.0;
    }
    if (ABS(edge - self.lastHorizontalEdge) > 0.5 ||
        (alwaysBack && ABS(lead - self.searchLeading.constant) > 0.5)) {
        self.lastHorizontalEdge = edge;
        self.backLeading.constant = edge;
        self.searchLeading.constant = lead;
        self.searchTrailing.constant = -edge;
        self.filterLeading.constant = edge;
        self.filterTrailing.constant = -edge;
        self.suggestLeading.constant = lead;
        self.suggestTrailing.constant = -edge;
        self.suggestionTable.separatorInset = UIEdgeInsetsMake(0, BNLayoutPanelInset + BNSpace32, 0, BNLayoutPanelInset);
        if ([self.resultsCollection.collectionViewLayout isKindOfClass:BNVideoGridLayout.class]) {
            BNVideoGridLayout *grid = (BNVideoGridLayout *)self.resultsCollection.collectionViewLayout;
            if (self.inlineMode) {
                grid.gap = BNLayoutGridGap;
                grid.lineGap = BNSpace16;
                grid.sectionInset = UIEdgeInsetsMake(BNSpace8, edge, BNSpace24, edge);
            } else {
                grid.sectionInset = UIEdgeInsetsMake(BNSpace8, edge, BNSpace32, edge);
            }
            [grid invalidateLayout];
        }
    }
    [self invalidateResultsLayoutIfWidthChanged];
    self.backButton.layer.cornerRadius = CGRectGetHeight(self.backButton.bounds) / 2.0;
    BOOL compact = width < 540.0;
    if (compact != self.compactFilterLayout) {
        self.compactFilterLayout = compact;
        [NSLayoutConstraint deactivateConstraints:compact ? self.filterRegularConstraints : self.filterCompactConstraints];
        [NSLayoutConstraint activateConstraints:compact ? self.filterCompactConstraints : self.filterRegularConstraints];
    }
    [self updateFilterHeight];
    CGFloat targetTopInset = [self resultsTopInset];
    if (fabs(self.resultsCollection.contentInset.top - targetTopInset) > 0.5) {
        BOOL initialEmpty = (self.view.window == nil || self.results.count == 0);
        BOOL initialUsersEmpty = (self.view.window == nil || self.userResults.count == 0);
        BOOL resultsAtTop = initialEmpty || (self.resultsCollection.contentOffset.y + self.resultsCollection.contentInset.top <= 2.0);
        BOOL usersAtTop = initialUsersEmpty || (self.usersTable.contentOffset.y + self.usersTable.contentInset.top <= 2.0);
        [self updateResultsInsetsWithKeyboardOverlap:self.lastKeyboardOverlap];
        if (resultsAtTop && !self.resultsCollection.hidden) {
            [self.resultsCollection setContentOffset:CGPointMake(0, -self.resultsCollection.contentInset.top) animated:NO];
            self.lastResultsScrollY = -self.resultsCollection.contentInset.top;
        }
        if (usersAtTop && !self.usersTable.hidden) {
            [self.usersTable setContentOffset:CGPointMake(0, -self.usersTable.contentInset.top) animated:NO];
            self.lastResultsScrollY = -self.usersTable.contentInset.top;
        }
    }
    if (self.searchHeaderCollapsed) {
        CGFloat headerH = CGRectGetHeight(self.searchHeaderBar.bounds);
        if (headerH <= 1.0) headerH = targetTopInset;
        if (fabs(self.searchHeaderBar.transform.ty + headerH) > 0.5) {
            self.searchHeaderBar.transform = CGAffineTransformMakeTranslation(0.0, -headerH);
        }
    }
    CGFloat landingWidth = CGRectGetWidth(self.landingScrollView.bounds);
    if (landingWidth <= 0) landingWidth = width;
    if (landingWidth > 0 && (self.landingLayoutDirty || ABS(landingWidth - self.lastLandingWidth) > 0.5)) {
        [self layoutLandingCardsForWidth:landingWidth];
    }
    BNUpdateTableFooter(self.usersTable, self.usersFooter, self.usersFooter && !self.usersFooter.hidden);
}

#pragma mark - Landing square builders & layout

- (void)rebuildHotCard {
    for (BNHotSearchRowControl *row in self.hotRowControls) {
        [row removeFromSuperview];
    }
    [self.hotRowControls removeAllObjects];

    NSInteger count = MIN(10, (NSInteger)self.hotItems.count);
    for (NSInteger i = 0; i < count; i++) {
        NSDictionary *item = self.hotItems[i];
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *kw = [item[@"keyword"] isKindOfClass:NSString.class] ? item[@"keyword"] : @"";
        NSString *showName = [item[@"show_name"] isKindOfClass:NSString.class] ? item[@"show_name"] : @"";
        NSString *iconURL = [item[@"icon"] isKindOfClass:NSString.class] ? item[@"icon"] : @"";
        NSString *display = showName.length ? showName : kw;
        NSString *searchKey = kw.length ? kw : showName;
        if (!display.length) continue;

        BNHotSearchRowControl *row = [BNHotSearchRowControl new];
        [row configureWithRank:i + 1 title:display keyword:searchKey badgeURL:iconURL];
        [row addTarget:self action:@selector(hotRowTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.hotCard addSubview:row];
        [self.hotRowControls addObject:row];
    }

    if (self.hotRowControls.count > 0) {
        self.hotStatusLabel.hidden = YES;
    } else {
        self.hotStatusLabel.hidden = NO;
        self.hotStatusLabel.text = self.hotLoading ? @"正在获取热搜…" : @"热搜暂时不可用，点按重试";
    }
    self.hotRefreshButton.enabled = !self.hotLoading;
    self.hotRefreshButton.alpha = self.hotLoading ? 0.5 : 1.0;
    [self invalidateLandingLayout];
}

- (void)rebuildHistoryCard {
    for (BNSearchWordButton *chip in self.historyChipButtons) {
        [chip removeFromSuperview];
    }
    [self.historyChipButtons removeAllObjects];

    for (NSInteger i = 0; i < (NSInteger)self.recentSearches.count; i++) {
        NSString *term = self.recentSearches[i];
        BNSearchWordButton *chip = [BNSearchWordButton buttonWithType:UIButtonTypeCustom];
        chip.pillStyle = YES;
        chip.keyword = term;
        chip.tag = i;
        [chip setTitle:term forState:UIControlStateNormal];
        chip.accessibilityLabel = [NSString stringWithFormat:@"历史搜索 %@", term];
        [chip applyTheme];
        [chip addTarget:self action:@selector(wordButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(historyChipLongPressed:)];
        longPress.minimumPressDuration = 0.45;
        [chip addGestureRecognizer:longPress];
        [self.historyCard addSubview:chip];
        [self.historyChipButtons addObject:chip];
    }

    BOOL hasRecent = self.historyChipButtons.count > 0;
    self.historyClearButton.hidden = !hasRecent;
    self.historyEmptyLabel.hidden = hasRecent;
    [self invalidateLandingLayout];
}

- (NSArray<NSString *> *)currentDiscoverBatch {
    NSInteger total = (NSInteger)self.discoverPool.count;
    if (total <= 0) return @[];
    NSInteger count = MIN(10, total);
    NSInteger start = self.discoverOffset % total;
    NSMutableArray<NSString *> *batch = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    for (NSInteger i = 0; i < count; i++) {
        [batch addObject:self.discoverPool[(NSUInteger)((start + i) % total)]];
    }
    return batch;
}

- (void)rebuildDiscoverCard {
    for (BNSearchWordButton *btn in self.discoverButtons) {
        [btn removeFromSuperview];
    }
    [self.discoverButtons removeAllObjects];

    BNTheme *theme = [BNTheme sharedTheme];
    [self.discoverToggleButton setImage:[theme iconNamed:(self.discoverHidden ? @"eye-off" : @"eye") size:18 filled:NO]
                               forState:UIControlStateNormal];
    self.discoverToggleButton.accessibilityLabel = self.discoverHidden ? @"显示搜索发现" : @"隐藏搜索发现";

    NSArray<NSString *> *batch = self.discoverHidden ? @[] : [self currentDiscoverBatch];
    for (NSString *word in batch) {
        BNSearchWordButton *btn = [BNSearchWordButton buttonWithType:UIButtonTypeCustom];
        btn.pillStyle = NO;
        btn.keyword = word;
        [btn setTitle:word forState:UIControlStateNormal];
        btn.accessibilityLabel = [NSString stringWithFormat:@"搜索发现 %@", word];
        [btn applyTheme];
        [btn addTarget:self action:@selector(wordButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.discoverCard addSubview:btn];
        [self.discoverButtons addObject:btn];
    }

    self.discoverRotateButton.hidden = self.discoverHidden || (self.discoverPool.count == 0);
    if (self.discoverHidden) {
        self.discoverHintLabel.hidden = NO;
        self.discoverHintLabel.text = @"搜索发现已隐藏，点击右上角图标恢复";
    } else if (self.discoverButtons.count == 0) {
        self.discoverHintLabel.hidden = NO;
        self.discoverHintLabel.text = self.hotLoading ? @"正在获取搜索发现…" : @"暂无搜索发现";
    } else {
        self.discoverHintLabel.hidden = YES;
    }
    [self invalidateLandingLayout];
}

- (CGFloat)layoutHotCardForWidth:(CGFloat)cardWidth {
    CGFloat cardPad = BNLayoutPanelInset;
    CGFloat topPad = BNSpace16;
    CGFloat headerH = 34.0;
    CGFloat bodyGap = BNSpace8;
    CGFloat bottomPad = BNSpace16;
    CGFloat innerW = MAX(100.0, cardWidth - cardPad * 2.0);

    CGFloat headerCenterY = topPad + headerH * 0.5;
    self.hotIconView.frame = CGRectMake(cardPad, headerCenterY - BNIconSizeMedium * 0.5, BNIconSizeMedium, BNIconSizeMedium);
    CGSize refreshSize = [self.hotRefreshButton sizeThatFits:CGSizeMake(140.0, 34.0)];
    CGFloat refreshW = MIN(100.0, ceil(refreshSize.width) + 6.0);
    CGFloat refreshH = 34.0;
    self.hotRefreshButton.frame = CGRectMake(cardWidth - cardPad - refreshW, headerCenterY - refreshH * 0.5, refreshW, refreshH);
    CGFloat titleX = CGRectGetMaxX(self.hotIconView.frame) + BNSpace8;
    CGFloat titleW = MAX(40.0, CGRectGetMinX(self.hotRefreshButton.frame) - titleX - BNSpace8);
    self.hotTitleLabel.frame = CGRectMake(titleX, topPad, titleW, headerH);

    CGFloat bodyTop = topPad + headerH + bodyGap;
    if (self.hotRowControls.count == 0) {
        CGFloat statusH = 68.0;
        self.hotStatusLabel.frame = CGRectMake(cardPad, bodyTop + BNSpace12, innerW, statusH);
        return bodyTop + BNSpace12 + statusH + bottomPad;
    }

    CGFloat rowH = BNSpace32;
    CGFloat rowGap = BNSpace4;
    CGFloat y = bodyTop;
    for (NSInteger idx = 0; idx < (NSInteger)self.hotRowControls.count; idx++) {
        BNHotSearchRowControl *row = self.hotRowControls[(NSUInteger)idx];
        row.frame = CGRectMake(cardPad - BNSpace4, y, innerW + BNSpace8, rowH);
        y += rowH;
        if (idx + 1 < (NSInteger)self.hotRowControls.count) y += rowGap;
    }
    return y + bottomPad;
}

- (CGFloat)layoutHistoryCardForWidth:(CGFloat)cardWidth {
    CGFloat cardPad = BNLayoutPanelInset;
    CGFloat topPad = BNSpace16;
    CGFloat headerH = 34.0;
    CGFloat bodyGap = BNSpace8;
    CGFloat bottomPad = BNSpace16;
    CGFloat innerW = MAX(100.0, cardWidth - cardPad * 2.0);

    CGFloat headerCenterY = topPad + headerH * 0.5;
    self.historyIconView.frame = CGRectMake(cardPad, headerCenterY - BNIconSizeMedium * 0.5, BNIconSizeMedium, BNIconSizeMedium);
    CGSize clearSize = [self.historyClearButton sizeThatFits:CGSizeMake(140.0, 34.0)];
    CGFloat clearW = MIN(100.0, ceil(clearSize.width) + 6.0);
    CGFloat clearH = 34.0;
    self.historyClearButton.frame = CGRectMake(cardWidth - cardPad - clearW, headerCenterY - clearH * 0.5, clearW, clearH);
    CGFloat titleX = CGRectGetMaxX(self.historyIconView.frame) + BNSpace8;
    CGFloat titleW = MAX(40.0, CGRectGetMinX(self.historyClearButton.frame) - titleX - BNSpace8);
    self.historyTitleLabel.frame = CGRectMake(titleX, topPad, titleW, headerH);

    CGFloat bodyTop = topPad + headerH + bodyGap;
    if (self.historyChipButtons.count == 0) {
        CGFloat emptyH = 68.0;
        self.historyEmptyLabel.frame = CGRectMake(cardPad, bodyTop + BNSpace12, innerW, emptyH);
        return bodyTop + BNSpace12 + emptyH + bottomPad;
    }

    CGFloat chipH = BNSpace32;
    CGFloat chipGapX = BNSpace8;
    CGFloat chipGapY = BNSpace8;
    CGFloat x = cardPad;
    CGFloat y = bodyTop;
    CGFloat rightLimit = cardPad + innerW;
    UIFont *chipFont = [[BNTheme sharedTheme] font:BNTextRoleCommentBody];
    for (BNSearchWordButton *chip in self.historyChipButtons) {
        CGSize textSize = [chip.keyword boundingRectWithSize:CGSizeMake(innerW, chipH)
                                                     options:NSStringDrawingUsesLineFragmentOrigin
                                                  attributes:@{NSFontAttributeName: chipFont}
                                                     context:nil].size;
        CGFloat chipW = MIN(innerW, MAX(48.0, ceil(textSize.width) + BNSpace24));
        if (x > cardPad + 0.5 && (x + chipW) > rightLimit + 0.5) {
            x = cardPad;
            y += chipH + chipGapY;
        }
        chip.frame = CGRectMake(x, y, chipW, chipH);
        x += chipW + chipGapX;
    }
    return y + chipH + bottomPad;
}

- (CGFloat)layoutDiscoverCardForWidth:(CGFloat)cardWidth viewportWidth:(CGFloat)viewportWidth {
    CGFloat cardPad = BNLayoutPanelInset;
    CGFloat topPad = BNSpace16;
    CGFloat headerH = 34.0;
    CGFloat bodyGap = BNSpace8;
    CGFloat bottomPad = BNSpace16;
    CGFloat innerW = MAX(100.0, cardWidth - cardPad * 2.0);

    CGFloat headerCenterY = topPad + headerH * 0.5;
    CGFloat toggleW = 36.0;
    CGFloat toggleH = 34.0;
    self.discoverToggleButton.frame = CGRectMake(cardWidth - cardPad - toggleW + BNSpace4, headerCenterY - toggleH * 0.5, toggleW, toggleH);

    CGFloat rightBoundary = CGRectGetMinX(self.discoverToggleButton.frame);
    if (!self.discoverRotateButton.hidden) {
        CGSize rotateSize = [self.discoverRotateButton sizeThatFits:CGSizeMake(140.0, 34.0)];
        CGFloat rotateW = MIN(110.0, ceil(rotateSize.width) + 6.0);
        CGFloat rotateH = 34.0;
        self.discoverRotateButton.frame = CGRectMake(rightBoundary - BNSpace4 - rotateW, headerCenterY - rotateH * 0.5, rotateW, rotateH);
        rightBoundary = CGRectGetMinX(self.discoverRotateButton.frame);
    }

    CGFloat titleW = MAX(40.0, rightBoundary - cardPad - BNSpace8);
    self.discoverTitleLabel.frame = CGRectMake(cardPad, topPad, titleW, headerH);

    CGFloat bodyTop = topPad + headerH + bodyGap;
    if (self.discoverHidden || self.discoverButtons.count == 0) {
        CGFloat hintH = BNTouchTargetMin;
        self.discoverHintLabel.frame = CGRectMake(cardPad, bodyTop, innerW, hintH);
        return bodyTop + hintH + bottomPad;
    }

    NSInteger cols = (viewportWidth < 360.0) ? 1 : 2;
    CGFloat colGap = BNLayoutGridGap;
    CGFloat rowGap = BNSpace8;
    CGFloat itemH = BNSpace32;
    CGFloat colW = (cols == 2) ? floor((innerW - colGap) * 0.5) : innerW;
    NSInteger count = (NSInteger)self.discoverButtons.count;
    for (NSInteger i = 0; i < count; i++) {
        NSInteger row = i / cols;
        NSInteger col = i % cols;
        BNSearchWordButton *btn = self.discoverButtons[(NSUInteger)i];
        btn.frame = CGRectMake(cardPad + col * (colW + colGap), bodyTop + row * (itemH + rowGap), colW, itemH);
    }
    NSInteger rows = (count + cols - 1) / cols;
    return bodyTop + rows * itemH + MAX(0, rows - 1) * rowGap + bottomPad;
}

- (void)layoutLandingCardsForWidth:(CGFloat)width {
    if (width <= 0) return;
    self.lastLandingWidth = width;
    self.landingLayoutDirty = NO;

    CGFloat edge = (self.inlineMode || width < 420.0) ? BNLayoutEdgeCompact : BNLayoutEdgeWide;
    BOOL wide = (width >= 680.0);
    CGFloat cardGap = BNLayoutGridGap;
    CGFloat topPad = BNSpace4;
    CGFloat bottomPad = BNSpace32;
    CGFloat innerTotalWidth = MAX(180.0, width - edge * 2.0);

    if (wide) {
        CGFloat pairWidth = innerTotalWidth - cardGap;
        CGFloat hotWidth = floor(pairWidth * 0.52);
        CGFloat historyWidth = pairWidth - hotWidth;

        CGFloat hotH = [self layoutHotCardForWidth:hotWidth];
        CGFloat historyH = [self layoutHistoryCardForWidth:historyWidth];
        CGFloat rowH = MAX(hotH, historyH);

        self.hotCard.frame = CGRectMake(edge, topPad, hotWidth, rowH);
        self.historyCard.frame = CGRectMake(edge + hotWidth + cardGap, topPad, historyWidth, rowH);

        if (self.hotRowControls.count == 0) {
            CGFloat hotPad = BNLayoutPanelInset;
            CGFloat hotBodyTop = BNSpace16 + 34.0 + BNSpace8;
            CGFloat availableH = MAX(48.0, rowH - hotBodyTop - BNSpace16);
            self.hotStatusLabel.frame = CGRectMake(hotPad, hotBodyTop, MAX(80.0, hotWidth - hotPad * 2.0), availableH);
        }
        if (self.historyChipButtons.count == 0) {
            CGFloat cardPad = BNLayoutPanelInset;
            CGFloat bodyTop = BNSpace16 + 34.0 + BNSpace8;
            CGFloat availableH = MAX(48.0, rowH - bodyTop - BNSpace16);
            self.historyEmptyLabel.frame = CGRectMake(cardPad, bodyTop, MAX(80.0, historyWidth - cardPad * 2.0), availableH);
        }

        CGFloat discoverH = [self layoutDiscoverCardForWidth:innerTotalWidth viewportWidth:width];
        self.discoverCard.frame = CGRectMake(edge, topPad + rowH + cardGap, innerTotalWidth, discoverH);
    } else {
        CGFloat hotH = [self layoutHotCardForWidth:innerTotalWidth];
        self.hotCard.frame = CGRectMake(edge, topPad, innerTotalWidth, hotH);

        CGFloat historyH = [self layoutHistoryCardForWidth:innerTotalWidth];
        self.historyCard.frame = CGRectMake(edge, CGRectGetMaxY(self.hotCard.frame) + cardGap, innerTotalWidth, historyH);

        CGFloat discoverH = [self layoutDiscoverCardForWidth:innerTotalWidth viewportWidth:width];
        self.discoverCard.frame = CGRectMake(edge, CGRectGetMaxY(self.historyCard.frame) + cardGap, innerTotalWidth, discoverH);
    }

    CGFloat totalHeight = CGRectGetMaxY(self.discoverCard.frame) + bottomPad;
    self.landingScrollView.contentSize = CGSizeMake(width, totalHeight);
}

#pragma mark - Theme & Navigation

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL pushed = [self isPushedOnNavigationStack];
    BOOL hasBg = !self.inlineMode && [BNBackgroundManager sharedManager].hasActiveBackground;
    BOOL isDark = theme.isDark;
    if (self.hasAppliedTheme &&
        self.appliedThemeDark == isDark &&
        self.appliedHasBg == hasBg &&
        self.appliedPushed == pushed &&
        !self.themeDirty) {
        return;
    }
    self.hasAppliedTheme = YES;
    self.appliedThemeDark = isDark;
    self.appliedHasBg = hasBg;
    self.appliedPushed = pushed;
    self.themeDirty = NO;
    if (pushed && !self.backdropView) {
        self.backdropView = BNAttachBackdropToView(self.view);
    }
    [self.backdropView refreshAppearance];
    if (self.inlineMode) {
        self.view.backgroundColor = [self resolvedInlineBackgroundColor];
    } else {
        self.view.backgroundColor = (!pushed && hasBg) ? UIColor.clearColor : [theme color:BNColorRoleBackground];
    }
    BOOL solidOpaque = self.inlineMode || !hasBg;
    UIColor *listBg = solidOpaque
        ? (self.inlineMode ? [self resolvedInlineBackgroundColor] : [theme color:BNColorRoleBackground])
        : UIColor.clearColor;
    self.resultsCollection.opaque = solidOpaque;
    self.resultsCollection.backgroundColor = listBg;
    self.usersTable.opaque = solidOpaque;
    self.usersTable.backgroundColor = listBg;
    [self updateSearchHeaderAppearance];
    [self.searchField applyTheme];
    [self.typeBar applyTheme];
    [self.sortBar applyTheme];

    BNStyleSurfaceCard(self.hotCard, BNRadiusSurface);
    BNStyleSurfaceCard(self.historyCard, BNRadiusSurface);
    BNStyleSurfaceCard(self.discoverCard, BNRadiusSurface);

    self.hotIconView.image = [theme iconNamed:@"flame" size:BNIconSizeMedium filled:NO];
    self.hotIconView.tintColor = [theme color:BNColorRoleRank1];
    self.hotTitleLabel.font = [theme font:BNTextRoleSectionTitle];
    self.hotTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    BNConfigureLandingHeaderActionButton(self.hotRefreshButton, @"refresh", @"刷新");
    self.hotStatusLabel.font = [theme font:BNTextRoleMeta];
    self.hotStatusLabel.textColor = [theme color:BNColorRoleTextTertiary];
    for (BNHotSearchRowControl *row in self.hotRowControls) {
        [row applyTheme];
    }

    self.historyIconView.image = [theme iconNamed:@"history" size:BNIconSizeMedium filled:NO];
    self.historyIconView.tintColor = [theme color:BNColorRoleTextSecondary];
    self.historyTitleLabel.font = [theme font:BNTextRoleSectionTitle];
    self.historyTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    BNConfigureLandingHeaderActionButton(self.historyClearButton, @"trash", @"清空");
    self.historyEmptyLabel.font = [theme font:BNTextRoleMeta];
    self.historyEmptyLabel.textColor = [theme color:BNColorRoleTextTertiary];
    for (BNSearchWordButton *chip in self.historyChipButtons) {
        [chip applyTheme];
    }

    self.discoverTitleLabel.font = [theme font:BNTextRoleSectionTitle];
    self.discoverTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    BNConfigureLandingHeaderActionButton(self.discoverRotateButton, @"refresh", @"换一换");
    [self.discoverToggleButton setImage:[theme iconNamed:(self.discoverHidden ? @"eye-off" : @"eye") size:BNIconSizeMedium filled:NO]
                               forState:UIControlStateNormal];
    self.discoverToggleButton.tintColor = [theme color:BNColorRoleTextSecondary];
    self.discoverHintLabel.font = [theme font:BNTextRoleMeta];
    self.discoverHintLabel.textColor = [theme color:BNColorRoleTextTertiary];
    for (BNSearchWordButton *btn in self.discoverButtons) {
        [btn applyTheme];
    }

    self.suggestionTable.separatorColor = [theme color:BNColorRoleSeparator];
    self.suggestionPanel.backgroundColor = [theme color:BNColorRoleBackgroundElevated];
    self.suggestionPanel.layer.shadowColor = UIColor.blackColor.CGColor;
    self.suggestionPanel.layer.borderColor = [[theme color:BNColorRoleSeparator] CGColor];
    self.backButton.backgroundColor = [theme color:BNColorRoleControlFill];
    [self.backButton setImage:[theme iconNamed:@"arrow-left" size:(self.inlineMode ? BNIconSizeMedium : BNIconSizeRegular) filled:NO] forState:UIControlStateNormal];
    self.backButton.tintColor = [theme color:BNColorRoleTextPrimary];
    self.inlineHeaderDivider.backgroundColor = [theme color:BNColorRoleSeparator];

    self.hintLabel.font = [theme font:BNTextRoleBody];
    self.hintLabel.textColor = [theme color:BNColorRoleTextSecondary];
    [self.stateView applyTheme];
    self.landingRefreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    self.refreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    self.usersRefreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    [self.usersFooter applyTheme];
    UIColor *cellSurface = (self.inlineMode || ![BNBackgroundManager sharedManager].hasActiveBackground)
        ? (self.inlineMode ? [self resolvedInlineBackgroundColor] : [theme color:BNColorRoleBackground])
        : nil;
    for (UIView *sub in self.resultsCollection.subviews) {
        if (sub.hidden) continue;
        if ([sub isKindOfClass:[BNVideoCardCell class]]) {
            BNVideoCardCell *card = (BNVideoCardCell *)sub;
            card.surfaceBackgroundColor = cellSurface;
            [card applyTheme];
        }
    }
    for (UITableViewCell *cell in self.usersTable.visibleCells) {
        if ([cell isKindOfClass:BNSearchUserCell.class]) [(BNSearchUserCell *)cell applyTheme];
    }
    [self.suggestionTable reloadData];
    [self invalidateLandingLayout];
}

- (void)themeChanged:(NSNotification *)note {
    (void)note;
    if (!self.isViewLoaded || self.view.window == nil) {
        self.themeDirty = YES;
        return;
    }
    [self applyTheme];
}

- (void)scrollToTop {
    [self setSearchHeaderCollapsed:NO animated:YES];
    if (!self.usersTable.hidden) {
        [self.usersTable setContentOffset:CGPointMake(0, -self.usersTable.contentInset.top) animated:YES];
        self.lastResultsScrollY = -self.usersTable.contentInset.top;
    } else if (!self.resultsCollection.hidden) {
        [self.resultsCollection setContentOffset:CGPointMake(0, -self.resultsCollection.contentInset.top) animated:YES];
        self.lastResultsScrollY = -self.resultsCollection.contentInset.top;
    } else {
        [self.landingScrollView setContentOffset:CGPointMake(0, -self.landingScrollView.contentInset.top) animated:YES];
    }
}

- (void)searchKeyword:(NSString *)keyword {
    NSString *trimmed = [keyword ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) return;
    [self loadViewIfNeeded];
    [self submitSearchWithKeyword:trimmed];
}

#pragma mark - Square & Default Placeholder

- (void)landingPulledToRefresh {
    [self loadLandingData];
}

- (void)hotRefreshTapped {
    if (self.hotLoading) return;
    [self loadSearchSquare];
}

- (void)rotateDiscoverTapped {
    NSInteger total = (NSInteger)self.discoverPool.count;
    if (total <= 10) {
        [self loadSearchSquare];
        return;
    }
    self.discoverOffset = (self.discoverOffset + 10) % total;
    [self rebuildDiscoverCard];
}

- (void)toggleDiscoverTapped {
    self.discoverHidden = !self.discoverHidden;
    [[NSUserDefaults standardUserDefaults] setBool:self.discoverHidden forKey:BNSearchDiscoverHiddenKey];
    [self rebuildDiscoverCard];
}

- (void)hotRowTapped:(BNHotSearchRowControl *)sender {
    if (!sender.keyword.length) return;
    [self submitSearchWithKeyword:sender.keyword];
}

- (void)wordButtonTapped:(BNSearchWordButton *)sender {
    if (!sender.keyword.length) return;
    [self submitSearchWithKeyword:sender.keyword];
}

- (void)historyChipLongPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    if (![gesture.view isKindOfClass:BNSearchWordButton.class]) return;
    BNSearchWordButton *chip = (BNSearchWordButton *)gesture.view;
    NSInteger idx = chip.tag;
    if (idx < 0 || idx >= (NSInteger)self.recentSearches.count) return;
    NSMutableArray<NSString *> *updated = [self.recentSearches mutableCopy];
    [updated removeObjectAtIndex:(NSUInteger)idx];
    self.recentSearches = updated.copy;
    if (self.recentSearches.count) {
        [[NSUserDefaults standardUserDefaults] setObject:self.recentSearches forKey:BNRecentSearchesKey];
    } else {
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:BNRecentSearchesKey];
    }
    [self rebuildHistoryCard];
    BNShowToast(@"已删除该条搜索历史", NO);
}

- (void)loadLandingData {
    [self loadSearchSquare];
    [self loadSearchDefaultPlaceholder];
}

- (void)loadSearchDefaultPlaceholder {
    self.placeholderGeneration += 1;
    NSInteger gen = self.placeholderGeneration;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchSearchDefaultPlaceholderWithCompletion:^(NSString *showName, NSString *keyword) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || gen != self.placeholderGeneration) return;
        NSString *kw = [keyword ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *show = [showName ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *resolvedKey = kw.length ? kw : show;
        NSString *display = show.length ? show : kw;
        if (!resolvedKey.length || !display.length) return;
        self.defaultKeyword = resolvedKey;
        self.searchField.placeholderText = [NSString stringWithFormat:@"大家都在搜：%@", display];
    }];
}

- (void)loadSearchSquare {
    self.squareGeneration += 1;
    NSInteger gen = self.squareGeneration;
    self.hotLoading = YES;
    self.hotError = NO;
    [self rebuildHotCard];
    if (!self.discoverHidden && self.discoverPool.count == 0) {
        [self rebuildDiscoverCard];
    }

    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchSearchSquareWithCompletion:^(NSArray<NSDictionary *> *hotItems, NSArray<NSString *> *discoverItems, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || gen != self.squareGeneration) return;
        self.hotLoading = NO;
        [self.landingRefreshControl endRefreshing];
        if (error) {
            self.hotError = YES;
            if (self.hotItems.count > 0 || self.discoverPool.count > 0) {
                BNShowToast(error.localizedDescription ?: @"刷新热搜失败", YES);
            }
            [self rebuildHotCard];
            [self rebuildDiscoverCard];
            return;
        }
        self.hotError = NO;
        if (hotItems.count > 0 || self.hotItems.count == 0) {
            self.hotItems = hotItems ?: @[];
        }
        if (discoverItems.count > 0 || self.discoverPool.count == 0) {
            self.discoverPool = discoverItems ?: @[];
            self.discoverOffset = 0;
        }
        [self rebuildHotCard];
        [self rebuildDiscoverCard];
    }];
}

#pragma mark - Field

- (void)textFieldDidBeginEditing:(UITextField *)textField {
    if (textField == self.searchField) {
        [self setSearchHeaderCollapsed:NO animated:YES];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self searchSubmitted];
    return YES;
}

- (void)cancelPendingSuggestionsAndHidePanel {
    if (self.suggestionWork) {
        dispatch_block_cancel(self.suggestionWork);
        self.suggestionWork = nil;
    }
    self.suggestionGeneration += 1;
    self.suggestions = @[];
    [self hideSuggestionPanel];
    self.hintLabel.hidden = YES;
}

- (NSArray<UIView *> *)searchFlowViews {
    return @[
        self.filterContainer,
        self.resultsCollection,
        self.usersTable,
        self.stateView,
        self.hintLabel,
        self.suggestionPanel,
    ];
}

- (void)updateSearchFlowVisible:(BOOL)visible {
    self.showingSearchFlow = visible;
    CGFloat edge = self.lastHorizontalEdge > 0 ? self.lastHorizontalEdge : (self.inlineMode ? BNLayoutEdgeCompact : BNLayoutEdgeWide);
    BOOL showBack = [self alwaysShowsBackButton] || visible;
    CGFloat lead = showBack ? (edge + [self backButtonLeadOffset]) : edge;
    self.backLeading.constant = edge;
    self.searchLeading.constant = lead;
    self.suggestLeading.constant = lead;
    self.backButton.hidden = !showBack;
    self.backButton.alpha = showBack ? 1.0 : 0.0;
    self.backButton.accessibilityLabel = (self.bn_panelNavigationController != nil || [self isPushedOnNavigationStack])
        ? @"返回"
        : (self.inlineMode ? @"返回评论" : @"返回搜索广场");
    [self updateSearchHeaderAppearance];
}

- (void)resetSearchStateResigningKeyboard:(BOOL)resign {
    [self cancelPendingSuggestionsAndHidePanel];
    self.resultsGeneration += 1;
    [self cancelPrefetchTokens];
    self.loading = NO;
    self.loadingMore = NO;
    self.showSkeleton = NO;
    [self.refreshControl endRefreshing];
    [self.usersRefreshControl endRefreshing];
    self.currentKeyword = @"";
    if (resign) {
        self.searchField.text = @"";
        [self.searchField resignFirstResponder];
    }
}

- (void)returnToLanding {
    if (self.inlineMode) {
        [self dismissActiveInput];
        BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
        if (panelNav) {
            [panelNav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
            return;
        }
        if (self.inlineBackHandler) {
            self.inlineBackHandler();
        }
        return;
    }
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav) {
        [self dismissActiveInput];
        [panelNav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
        return;
    }
    if ([self isPushedOnNavigationStack]) {
        [self dismissActiveInput];
        [self.navigationController popViewControllerAnimated:YES];
        return;
    }
    if (!self.showingSearchFlow) return;
    [self setSearchHeaderCollapsed:NO animated:YES];
    if ([BNTheme sharedTheme].reduceMotion || self.view.window == nil) {
        [self exitSearchToLandingResigningKeyboard:YES];
        return;
    }
    self.landingTransitionGeneration += 1;
    NSInteger transitionGen = self.landingTransitionGeneration;
    [self resetSearchStateResigningKeyboard:YES];

    NSArray<UIView *> *tracked = [self searchFlowViews];
    NSMutableArray<UIView *> *animatingOut = [NSMutableArray array];
    for (UIView *view in tracked) {
        if (!view.hidden) [animatingOut addObject:view];
    }

    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    self.landingScrollView.hidden = NO;
    self.landingScrollView.alpha = 0.0;
    self.landingScrollView.transform = CGAffineTransformMakeTranslation(-width * 0.18, 0.0);
    [self invalidateLandingLayout];

    // Update constraints so search field glides back smoothly while backButton fades out.
    self.showingSearchFlow = NO;
    CGFloat edge = self.lastHorizontalEdge > 0 ? self.lastHorizontalEdge : BNLayoutEdgeWide;
    self.backLeading.constant = edge;
    self.searchLeading.constant = edge;
    self.suggestLeading.constant = edge;
    self.backButton.hidden = NO;

    [UIView animateWithDuration:BNMotionFade
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        [self.view layoutIfNeeded];
        self.backButton.alpha = 0.0;
        self.landingScrollView.alpha = 1.0;
        self.landingScrollView.transform = CGAffineTransformIdentity;
        CGAffineTransform slideOut = CGAffineTransformMakeTranslation(width, 0.0);
        for (UIView *view in animatingOut) {
            view.transform = slideOut;
        }
    } completion:^(BOOL finished) {
        (void)finished;
        if (self.landingTransitionGeneration != transitionGen || self.showingSearchFlow) return;
        for (UIView *view in tracked) {
            view.transform = CGAffineTransformIdentity;
            view.hidden = YES;
        }
        [self setSearchHeaderFiltersVisible:NO];
        self.backButton.hidden = YES;
        self.backButton.alpha = 0.0;
    }];
}

- (void)exitSearchToLandingResigningKeyboard:(BOOL)resign {
    self.landingTransitionGeneration += 1;
    [self setSearchHeaderCollapsed:NO animated:NO];
    [self resetSearchStateResigningKeyboard:resign];
    for (UIView *view in [self searchFlowViews]) {
        view.transform = CGAffineTransformIdentity;
        view.hidden = YES;
    }
    self.landingScrollView.transform = CGAffineTransformIdentity;
    self.landingScrollView.alpha = 1.0;
    self.landingScrollView.hidden = NO;
    [self updateSearchFlowVisible:NO];
    [self setSearchHeaderFiltersVisible:NO];
    [self invalidateLandingLayout];
    if (self.inlineMode && !self.landingDataLoaded) {
        self.landingDataLoaded = YES;
        [self loadLandingData];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer == self.edgeBackGesture) {
        if (self.inlineMode || self.bn_panelNavigationController != nil) return NO;
        if (!self.showingSearchFlow || self.navigationController.viewControllers.count > 1) return NO;
        return [self.edgeBackGesture evaluateTouchStart:touch];
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer == self.edgeBackGesture) {
        if (self.inlineMode || self.bn_panelNavigationController != nil) return NO;
        if (!self.showingSearchFlow || self.navigationController.viewControllers.count > 1) return NO;
        if (!self.edgeBackGesture.touchStartedInEdgeZone) return NO;
        CGPoint vel = [self.edgeBackGesture velocityInView:self.view];
        CGPoint trans = [self.edgeBackGesture translationInView:self.view];
        if (trans.x < 0.0 || (trans.x <= 0.0 && vel.x <= 0.0)) return NO;
        BOOL horizByTrans = (trans.x > 0.0 && trans.x >= fabs(trans.y) * 0.55);
        BOOL horizByVel = (vel.x > 0.0 && vel.x >= fabs(vel.y) * 0.55);
        return horizByTrans || horizByVel;
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (gestureRecognizer == self.edgeBackGesture &&
        !self.inlineMode &&
        self.bn_panelNavigationController == nil &&
        otherGestureRecognizer != self.edgeBackGesture &&
        [otherGestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]] &&
        otherGestureRecognizer.view &&
        [otherGestureRecognizer.view isDescendantOfView:self.view]) {
        return self.showingSearchFlow &&
               self.navigationController.viewControllers.count <= 1 &&
               self.edgeBackGesture.touchStartedInEdgeZone;
    }
    return NO;
}

- (void)handleEdgeBack:(BNLeftEdgePanGestureRecognizer *)gesture {
    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    CGFloat tx = MAX(0.0, [gesture translationInView:self.view].x);
    CGFloat progress = MAX(0.0, MIN(1.0, tx / width));
    NSArray<UIView *> *tracked = [self searchFlowViews];
    if (gesture.state == UIGestureRecognizerStateBegan ||
        gesture.state == UIGestureRecognizerStateChanged) {
        if (gesture.state == UIGestureRecognizerStateBegan) {
            self.landingTransitionGeneration += 1;
            [self setSearchHeaderCollapsed:NO animated:YES];
            self.landingScrollView.hidden = NO;
            [self invalidateLandingLayout];
        }
        self.landingScrollView.alpha = 0.55 + 0.45 * progress;
        self.landingScrollView.transform = CGAffineTransformMakeTranslation(-width * 0.18 * (1.0 - progress), 0.0);
        CGAffineTransform shift = CGAffineTransformMakeTranslation(tx, 0.0);
        for (UIView *view in tracked) {
            if (!view.hidden) view.transform = shift;
        }
        return;
    }
    CGFloat vx = [gesture velocityInView:self.view].x;
    BOOL finish = (gesture.state == UIGestureRecognizerStateEnded) &&
                  (tx >= 90.0 || vx >= 320.0) &&
                  (vx >= -120.0);
    if (finish) {
        NSTimeInterval dur = [BNTheme sharedTheme].reduceMotion ? 0.01 : BNMotionRelease;
        [UIView animateWithDuration:dur delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            CGAffineTransform out = CGAffineTransformMakeTranslation(width, 0.0);
            for (UIView *view in tracked) {
                if (!view.hidden) view.transform = out;
            }
            self.landingScrollView.alpha = 1.0;
            self.landingScrollView.transform = CGAffineTransformIdentity;
        } completion:^(BOOL finished) {
            (void)finished;
            [self exitSearchToLandingResigningKeyboard:YES];
        }];
    } else {
        NSTimeInterval dur = [BNTheme sharedTheme].reduceMotion ? 0.01 : BNMotionFade;
        [UIView animateWithDuration:dur delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0.2 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
            for (UIView *view in tracked) view.transform = CGAffineTransformIdentity;
            self.landingScrollView.alpha = 0.55;
            self.landingScrollView.transform = CGAffineTransformMakeTranslation(-width * 0.18, 0.0);
        } completion:^(BOOL finished) {
            (void)finished;
            self.landingScrollView.transform = CGAffineTransformIdentity;
            self.landingScrollView.alpha = 1.0;
            if (self.showingSearchFlow) self.landingScrollView.hidden = YES;
        }];
    }
}

- (void)searchFieldChanged {
    if (self.suggestionWork) {
        dispatch_block_cancel(self.suggestionWork);
        self.suggestionWork = nil;
    }
    self.resultsGeneration += 1;
    [self cancelPrefetchTokens];
    self.loading = NO;
    self.loadingMore = NO;
    [self.refreshControl endRefreshing];
    [self.usersRefreshControl endRefreshing];
    NSString *term = [self.searchField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    self.suggestionGeneration += 1;
    if (!term.length) {
        [self exitSearchToLandingResigningKeyboard:NO];
        return;
    }
    [self updateSearchFlowVisible:YES];
    [self setSearchHeaderCollapsed:NO animated:YES];
    [self setSearchHeaderFiltersVisible:NO];
    self.landingScrollView.hidden = YES;
    self.resultsCollection.hidden = YES;
    self.usersTable.hidden = YES;
    self.stateView.hidden = YES;
    self.suggestions = @[];
    [self hideSuggestionPanel];
    self.hintLabel.text = [NSString stringWithFormat:@"正在查找与「%@」相关的建议", term];
    self.hintLabel.hidden = NO;
    NSInteger generation = self.suggestionGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_block_t work = dispatch_block_create(DISPATCH_BLOCK_INHERIT_QOS_CLASS, ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.suggestionGeneration || !self.searchField.isFirstResponder) return;
        [[BNBiliClient sharedClient] fetchSuggestions:term completion:^(NSArray<NSString *> *items, NSError *error) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || generation != self.suggestionGeneration || !self.searchField.isFirstResponder) return;
            self.suggestions = items ?: @[];
            if (self.suggestions.count) {
                self.hintLabel.hidden = YES;
                [self showSuggestionPanel];
            } else {
                self.hintLabel.text = [NSString stringWithFormat:@"按下搜索键，查找「%@」", term];
                self.hintLabel.hidden = NO;
            }
        }];
    });
    self.suggestionWork = work;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)), dispatch_get_main_queue(), work);
}

- (void)submitSearchWithKeyword:(NSString *)keyword {
    NSString *term = [keyword ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!term.length) return;
    self.searchField.text = term;
    [self.searchField resignFirstResponder];
    [self cancelPendingSuggestionsAndHidePanel];
    [self rememberSearch:term];
    [self performSearch:term];
}

- (void)searchSubmitted {
    NSString *term = [self.searchField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!term.length) {
        term = [self.defaultKeyword ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    }
    if (!term.length) return;
    [self submitSearchWithKeyword:term];
}

- (NSString *)currentVideoOrder {
    switch (self.videoSortIndex) {
        case 1: return @"click";
        case 2: return @"pubdate";
        case 3: return @"dm";
        default: return @"totalrank";
    }
}

- (void)performSearch:(NSString *)term {
    BOOL wasShowingFlow = self.showingSearchFlow;
    self.currentKeyword = term;
    [self cancelPendingSuggestionsAndHidePanel];
    self.resultsGeneration += 1;
    [self cancelPrefetchTokens];
    self.loading = YES;
    self.loadingMore = NO;
    self.footerRetry = NO;
    self.hasMore = YES;
    self.page = 1;
    [self setSearchHeaderFiltersVisible:YES];
    self.sortBar.hidden = (self.searchTypeIndex != 0);
    self.sortScrollView.hidden = (self.searchTypeIndex != 0);
    [self updateFilterHeight];
    [self updateResultsInsetsWithKeyboardOverlap:self.lastKeyboardOverlap];
    [self setSearchHeaderCollapsed:NO animated:YES];
    self.lastResultsScrollY = -[self resultsTopInset];
    self.stateView.hidden = YES;
    NSInteger generation = self.resultsGeneration;
    __weak typeof(self) weakSelf = self;

    if (self.searchTypeIndex == 1) {
        self.showSkeleton = NO;
        self.resultsCollection.hidden = YES;
        self.usersTable.hidden = NO;
        self.userResults = @[];
        [self.usersTable reloadData];
        [self.usersTable setContentOffset:CGPointMake(0, -self.usersTable.contentInset.top) animated:NO];
        [self updateUsersFooter];
        [[BNBiliClient sharedClient] fetchUserSearchPage:1 keyword:term completion:^(BNUserSearchPage *page, NSError *error) {
            [weakSelf handleUserSearchPage:page error:error generation:generation];
        }];
    } else {
        self.showSkeleton = YES;
        self.results = @[];
        self.usersTable.hidden = YES;
        self.resultsCollection.hidden = NO;
        [self.resultsCollection reloadData];
        [self.resultsCollection setContentOffset:CGPointMake(0, -self.resultsCollection.contentInset.top) animated:NO];
        [[BNBiliClient sharedClient] fetchSearchPage:1
                                            keyword:term
                                              order:[self currentVideoOrder]
                                         completion:^(BNApiPage *page, NSError *error) {
            [weakSelf handleSearchPage:page error:error generation:generation];
        }];
    }

    if (!wasShowingFlow && !self.inlineMode && ![BNTheme sharedTheme].reduceMotion && self.view.window != nil) {
        self.landingTransitionGeneration += 1;
        NSInteger transitionGen = self.landingTransitionGeneration;
        CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
        UIView *resultsView = (self.searchTypeIndex == 1) ? self.usersTable : self.resultsCollection;
        CGAffineTransform enterTransform = CGAffineTransformMakeTranslation(width, 0.0);
        self.filterContainer.transform = enterTransform;
        resultsView.transform = enterTransform;
        self.landingScrollView.hidden = NO;
        self.landingScrollView.alpha = 1.0;
        self.landingScrollView.transform = CGAffineTransformIdentity;

        self.showingSearchFlow = YES;
        CGFloat edge = self.lastHorizontalEdge > 0 ? self.lastHorizontalEdge : BNLayoutEdgeWide;
        CGFloat leadOffset = [self backButtonLeadOffset];
        self.backLeading.constant = edge;
        self.searchLeading.constant = edge + leadOffset;
        self.suggestLeading.constant = edge + leadOffset;
        self.backButton.hidden = NO;
        self.backButton.alpha = 0.0;

        [UIView animateWithDuration:BNMotionPanel
                              delay:0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            [self.view layoutIfNeeded];
            self.backButton.alpha = 1.0;
            self.filterContainer.transform = CGAffineTransformIdentity;
            resultsView.transform = CGAffineTransformIdentity;
            self.landingScrollView.alpha = 0.0;
            self.landingScrollView.transform = CGAffineTransformMakeTranslation(-width * 0.18, 0.0);
        } completion:^(BOOL finished) {
            (void)finished;
            self.landingScrollView.transform = CGAffineTransformIdentity;
            self.landingScrollView.alpha = 1.0;
            if (self.landingTransitionGeneration == transitionGen && self.showingSearchFlow) {
                self.landingScrollView.hidden = YES;
            }
        }];
    } else {
        [self updateSearchFlowVisible:YES];
        self.landingScrollView.hidden = YES;
        self.landingScrollView.alpha = 1.0;
        self.landingScrollView.transform = CGAffineTransformIdentity;
        self.filterContainer.transform = CGAffineTransformIdentity;
        self.resultsCollection.transform = CGAffineTransformIdentity;
        self.usersTable.transform = CGAffineTransformIdentity;
    }
}

- (void)retryCurrentSearch {
    if (self.currentKeyword.length) [self performSearch:self.currentKeyword];
}

- (void)refreshResults {
    NSString *term = self.searchField.text;
    if (!term.length && self.currentKeyword.length) term = self.currentKeyword;
    if (!term.length || self.loading) {
        [self.refreshControl endRefreshing];
        [self.usersRefreshControl endRefreshing];
        return;
    }
    self.resultsGeneration += 1;
    [self cancelPrefetchTokens];
    self.loading = YES;
    self.loadingMore = NO;
    self.footerRetry = NO;
    self.page = 1;
    NSInteger generation = self.resultsGeneration;
    __weak typeof(self) weakSelf = self;
    if (self.searchTypeIndex == 1) {
        [[BNBiliClient sharedClient] fetchUserSearchPage:1 keyword:term completion:^(BNUserSearchPage *page, NSError *error) {
            [weakSelf handleUserSearchPage:page error:error generation:generation];
        }];
        return;
    }
    [[BNBiliClient sharedClient] fetchSearchPage:1
                                        keyword:term
                                          order:[self currentVideoOrder]
                                     completion:^(BNApiPage *page, NSError *error) {
        [weakSelf handleSearchPage:page error:error generation:generation];
    }];
}

- (void)handleUserSearchPage:(BNUserSearchPage *)page error:(NSError *)error generation:(NSInteger)generation {
    if (generation != self.resultsGeneration) return;
    self.loading = NO;
    [self.usersRefreshControl endRefreshing];
    if (error || !page) {
        [self.usersTable reloadData];
        if (self.userResults.count == 0) {
            self.usersTable.hidden = YES;
            [self.stateView configureKind:BNStateKindError
                                   title:@"搜索没有完成"
                                 message:error.localizedDescription ?: @"请稍后重试"
                              retryTitle:@"重试"];
            self.stateView.hidden = NO;
        } else {
            BNShowToast(error.localizedDescription ?: @"刷新失败", YES);
        }
        return;
    }
    self.userResults = page.users ?: @[];
    self.hasMore = page.hasMore && self.userResults.count > 0;
    self.page = 2;
    self.footerRetry = NO;
    [self.usersTable reloadData];
    [self.usersTable setContentOffset:CGPointMake(0, -self.usersTable.contentInset.top) animated:NO];
    self.lastResultsScrollY = -self.usersTable.contentInset.top;
    [self setSearchHeaderCollapsed:NO animated:YES];
    if (self.userResults.count == 0) {
        self.usersTable.hidden = YES;
        [self.stateView configureKind:BNStateKindEmpty
                               title:@"没有找到相关 UP 主"
                             message:@"换个关键词或昵称试试。"
                          retryTitle:nil];
        self.stateView.hidden = NO;
    } else {
        self.stateView.hidden = YES;
        self.usersTable.hidden = NO;
    }
    [self updateUsersFooter];
}

- (void)loadMoreUsers {
    if (self.searchTypeIndex != 1 || self.loading || self.loadingMore || !self.hasMore || self.userResults.count == 0) return;
    self.loadingMore = YES;
    self.footerRetry = NO;
    [self updateUsersFooter];
    NSInteger generation = self.resultsGeneration;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchUserSearchPage:self.page keyword:self.currentKeyword completion:^(BNUserSearchPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.resultsGeneration) return;
        self.loadingMore = NO;
        if (error || !page) {
            self.footerRetry = YES;
            [self updateUsersFooter];
            BNShowToast(error.localizedDescription ?: @"加载更多失败", YES);
            return;
        }
        NSUInteger oldCount = self.userResults.count;
        NSMutableArray<BNUserSearchItem *> *merged = [self.userResults mutableCopy];
        NSMutableSet<NSNumber *> *seen = [NSMutableSet set];
        for (BNUserSearchItem *u in self.userResults) [seen addObject:@(u.mid)];
        NSInteger added = 0;
        for (BNUserSearchItem *u in page.users) {
            if (u.mid > 0 && ![seen containsObject:@(u.mid)]) {
                [seen addObject:@(u.mid)];
                [merged addObject:u];
                added += 1;
            }
        }
        self.userResults = merged;
        self.hasMore = page.hasMore && added > 0;
        self.page += 1;
        self.footerRetry = NO;
        if (added > 0 && oldCount > 0 && self.usersTable.window != nil &&
            [self.usersTable numberOfRowsInSection:0] == (NSInteger)oldCount) {
            NSMutableArray<NSIndexPath *> *paths = [NSMutableArray arrayWithCapacity:(NSUInteger)added];
            for (NSUInteger i = oldCount; i < merged.count; i++) {
                [paths addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:0]];
            }
            [UIView performWithoutAnimation:^{
                @try {
                    [self.usersTable insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
                } @catch (NSException *exception) {
                    [self.usersTable reloadData];
                }
            }];
        } else if (added > 0) {
            [self.usersTable reloadData];
        }
        [self updateUsersFooter];
    }];
}

- (void)updateUsersFooter {
    BNLoadMoreFooterState state = BNLoadMoreFooterStateIdle;
    if (self.loadingMore) state = BNLoadMoreFooterStateLoading;
    else if (self.footerRetry) state = BNLoadMoreFooterStateRetry;
    else if (!self.hasMore && self.userResults.count > 0) state = BNLoadMoreFooterStateEnd;
    BNUpdateTableFooter(self.usersTable, self.usersFooter, state != BNLoadMoreFooterStateIdle);
    [self.usersFooter setState:state];
}

- (void)handleSearchPage:(BNApiPage *)page error:(NSError *)error generation:(NSInteger)generation {
    if (generation != self.resultsGeneration) return;
    self.loading = NO;
    self.showSkeleton = NO;
    [self.refreshControl endRefreshing];
    if (error || !page) {
        [self.resultsCollection reloadData];
        if (self.results.count == 0) {
            self.resultsCollection.hidden = YES;
            [self.stateView configureKind:BNStateKindError
                                   title:@"搜索没有完成"
                                 message:error.localizedDescription ?: @"请稍后重试"
                              retryTitle:@"重试"];
            self.stateView.hidden = NO;
        } else {
            BNShowToast(error.localizedDescription ?: @"刷新失败", YES);
        }
        return;
    }
    self.results = page.videos ?: @[];
    self.hasMore = page.hasMore;
    self.page = 2;
    self.footerRetry = NO;
    [self.resultsCollection reloadData];
    [self.resultsCollection setContentOffset:CGPointMake(0, -self.resultsCollection.contentInset.top) animated:NO];
    self.lastResultsScrollY = -self.resultsCollection.contentInset.top;
    [self setSearchHeaderCollapsed:NO animated:YES];
    if (self.results.count == 0) {
        self.resultsCollection.hidden = YES;
        [self.stateView configureKind:BNStateKindEmpty
                               title:@"没有找到相关视频"
                             message:@"换个关键词试试，或者换个说法。"
                          retryTitle:nil];
        self.stateView.hidden = NO;
    } else {
        self.stateView.hidden = YES;
        self.resultsCollection.hidden = NO;
    }
    [self updateFooter];
#if BN_AUTOMATION
    if (BNAutomationValue(@"BN_SEARCH_KEYWORD").length > 0) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [self.view layoutIfNeeded];
            NSMutableArray<NSString *> *typeRadii = [NSMutableArray array];
            NSMutableArray<NSString *> *sortRadii = [NSMutableArray array];
            __block BOOL allClips = YES;
            void (^collect)(UIView *, NSMutableArray<NSString *> *) = ^(UIView *bar, NSMutableArray<NSString *> *out) {
                for (UIView *sub in bar.subviews) {
                    if ([sub isKindOfClass:[UIStackView class]]) {
                        for (UIView *child in ((UIStackView *)sub).arrangedSubviews) {
                            if ([child isKindOfClass:[UIButton class]]) {
                                [out addObject:[NSString stringWithFormat:@"%.1f", child.layer.cornerRadius]];
                                if (!child.clipsToBounds) allClips = NO;
                            }
                        }
                    }
                }
            };
            collect(self.typeBar, typeRadii);
            collect(self.sortBar, sortRadii);
            BNTrace(@"search_filter_pills type_r=%@ sort_r=%@ clips=%d sort_hidden=%d",
                    [typeRadii componentsJoinedByString:@","] ?: @"",
                    [sortRadii componentsJoinedByString:@","] ?: @"",
                    allClips ? 1 : 0,
                    self.sortBar.hidden ? 1 : 0);
        });
    }
    if (self.results.count >= 8) {
        [self triggerScrollPerfSuiteIfReadyWithDelay:2.0];
    }
#endif
}

#if BN_AUTOMATION
+ (CGFloat)velocityForScrollPerfMode:(NSString *)mode {
    if ([mode isEqualToString:@"vslow"]) return 60.0;
    if ([mode isEqualToString:@"fast"]) return 1400.0;
    return 180.0;
}

- (NSArray<NSString *> *)resolvedScrollPerfModes {
    NSString *raw = BNAutomationValue(@"BN_SCROLL_PERF_MODE");
    if (!raw.length || [raw isEqualToString:@"all"]) {
        return @[@"vslow", @"slow", @"fast"];
    }
    NSMutableArray<NSString *> *modes = [NSMutableArray array];
    for (NSString *part in [raw componentsSeparatedByString:@","]) {
        NSString *clean = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
        if ([clean isEqualToString:@"vslow"] || [clean isEqualToString:@"slow"] || [clean isEqualToString:@"fast"]) {
            [modes addObject:clean];
        }
    }
    return modes.count > 0 ? modes : @[@"slow"];
}

- (void)triggerScrollPerfSuiteIfReadyWithDelay:(NSTimeInterval)delay {
    if (self.didRunScrollPerf || self.results.count < 8) return;
    if (![BNAutomationValue(@"BN_SCROLL_PERF") isEqualToString:@"suite"]) return;
    if (BNAutomationValue(@"BN_OPEN_BVID").length > 0) return;
    NSString *autoSection = BNAutomationValue(@"BN_AUTO_SECTION");
    if (autoSection.length > 0 && ![autoSection isEqualToString:@"search"]) return;

    self.didRunScrollPerf = YES;
    if (self.results.count < 24 && self.hasMore && !self.loading && !self.loadingMore && !self.scrollPerfPreloadedMore) {
        self.scrollPerfPreloadedMore = YES;
        [self loadMoreResults];
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.view.window || self.resultsCollection.hidden) return;
        self.scrollPerfPendingModes = [[self resolvedScrollPerfModes] mutableCopy];
        [self startNextScrollPerfMode];
    });
}

- (void)startNextScrollPerfMode {
    if (!self.view.window || self.resultsCollection.hidden || self.scrollPerfLink || self.scrollPerfPendingModes.count == 0) return;
    NSString *modeName = self.scrollPerfPendingModes.firstObject;
    [self.scrollPerfPendingModes removeObjectAtIndex:0];

    [self.resultsCollection layoutIfNeeded];
    CGFloat originY = -self.resultsCollection.contentInset.top;
    [self.resultsCollection setContentOffset:CGPointMake(0.0, originY) animated:NO];
    self.lastResultsScrollY = originY;
    [self setSearchHeaderCollapsed:NO animated:NO];

    CGFloat bottomOffsetY = MAX(originY, self.resultsCollection.contentSize.height + self.resultsCollection.contentInset.bottom - CGRectGetHeight(self.resultsCollection.bounds));
    CGFloat distance = MIN(1800.0, MAX(0.0, bottomOffsetY - originY));
    if (distance < 60.0) {
        BNTrace(@"perf_skip page=search mode=%@ max_offset=%.1f items=%lu",
                modeName, bottomOffsetY - originY, (unsigned long)self.results.count);
        if (self.scrollPerfPendingModes.count > 0) {
            [self startNextScrollPerfMode];
        }
        return;
    }

    self.scrollPerfModeName = modeName;
    self.scrollPerfVelocity = [BNSearchViewController velocityForScrollPerfMode:modeName];
    self.scrollPerfTargetDistance = distance;
    self.scrollPerfOriginY = originY;
    self.scrollPerfStartTs = 0.0;
    self.scrollPerfPrevTs = 0.0;
    self.scrollPerfDeltasMs = [NSMutableArray arrayWithCapacity:512];
    self.scrollPerfWorkMs = [NSMutableArray arrayWithCapacity:512];

    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(scrollPerfSuiteTick:)];
    link.preferredFramesPerSecond = 120;
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.scrollPerfLink = link;
}

- (void)scrollPerfSuiteTick:(CADisplayLink *)link {
    CFTimeInterval ts = link.timestamp;
    if (self.scrollPerfStartTs <= 0.0) {
        self.scrollPerfStartTs = ts;
        self.scrollPerfPrevTs = ts;
        return;
    }
    double deltaMs = (ts - self.scrollPerfPrevTs) * 1000.0;
    self.scrollPerfPrevTs = ts;
    [self.scrollPerfDeltasMs addObject:@(deltaMs)];

    CFTimeInterval elapsed = ts - self.scrollPerfStartTs;
    CGFloat traveled = (CGFloat)(elapsed * self.scrollPerfVelocity);
    if (traveled >= self.scrollPerfTargetDistance) {
        [link invalidate];
        self.scrollPerfLink = nil;
        [self.resultsCollection setContentOffset:CGPointMake(0.0, self.scrollPerfOriginY) animated:NO];
        [self setSearchHeaderCollapsed:NO animated:NO];

        NSArray<NSNumber *> *sorted = [self.scrollPerfDeltasMs sortedArrayUsingSelector:@selector(compare:)];
        NSUInteger n = sorted.count;
        double sumMs = 0.0, maxMs = 0.0;
        NSInteger gt10 = 0, gt16 = 0;
        for (NSNumber *num in sorted) {
            double v = num.doubleValue;
            sumMs += v;
            if (v > maxMs) maxMs = v;
            if (v > 10.5) gt10 += 1;
            if (v > 16.7) gt16 += 1;
        }
        double avgMs = n > 0 ? (sumMs / (double)n) : 0.0;
        double fps = (sumMs > 0.0 && n > 0) ? ((double)n * 1000.0 / sumMs) : 0.0;
        NSUInteger p95Idx = n > 0 ? MIN(n - 1, (NSUInteger)floor((double)(n - 1) * 0.95)) : 0;
        double p95Ms = n > 0 ? sorted[p95Idx].doubleValue : 0.0;

        double workSum = 0.0, workMax = 0.0;
        for (NSNumber *w in self.scrollPerfWorkMs) {
            double wv = w.doubleValue;
            workSum += wv;
            if (wv > workMax) workMax = wv;
        }
        double workAvg = self.scrollPerfWorkMs.count > 0 ? (workSum / (double)self.scrollPerfWorkMs.count) : 0.0;

        BNTrace(@"perf_result page=search mode=%@ frames=%lu fps=%.1f avg_ms=%.2f p95_ms=%.2f max_ms=%.2f work_avg=%.2f work_max=%.2f gt10=%ld gt16=%ld",
                self.scrollPerfModeName ?: @"slow",
                (unsigned long)n, fps, avgMs, p95Ms, maxMs, workAvg, workMax, (long)gt10, (long)gt16);
        self.scrollPerfDeltasMs = nil;
        self.scrollPerfWorkMs = nil;

        if (self.scrollPerfPendingModes.count > 0) {
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf startNextScrollPerfMode];
            });
        }
        return;
    }

    CFTimeInterval t0 = CACurrentMediaTime();
    CGFloat maxOffsetY = MAX(self.scrollPerfOriginY, self.resultsCollection.contentSize.height + self.resultsCollection.contentInset.bottom - CGRectGetHeight(self.resultsCollection.bounds));
    CGFloat offsetY = MIN(maxOffsetY, self.scrollPerfOriginY + traveled);
    [self.resultsCollection setContentOffset:CGPointMake(0.0, offsetY) animated:NO];
    double workMs = (CACurrentMediaTime() - t0) * 1000.0;
    [self.scrollPerfWorkMs addObject:@(workMs)];
}
#endif

- (void)loadMoreResults {
    if (self.loading || self.loadingMore || !self.hasMore || self.showSkeleton || self.results.count == 0) return;
    self.loadingMore = YES;
    self.footerRetry = NO;
    [self updateFooter];
    NSInteger generation = self.resultsGeneration;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchSearchPage:self.page
                                        keyword:self.currentKeyword
                                          order:[self currentVideoOrder]
                                     completion:^(BNApiPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.resultsGeneration) return;
        self.loadingMore = NO;
        if (error || !page) {
            self.footerRetry = YES;
            [self updateFooter];
            BNShowToast(error.localizedDescription ?: @"加载更多失败", YES);
            return;
        }
        NSUInteger oldCount = self.results.count;
        NSMutableArray<BNVideo *> *merged = [self.results mutableCopy];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (BNVideo *video in self.results) if (video.bvid.length) [seen addObject:video.bvid];
        NSInteger added = 0;
        for (BNVideo *video in page.videos) {
            if (video.bvid.length && ![seen containsObject:video.bvid]) {
                [seen addObject:video.bvid];
                [merged addObject:video];
                added += 1;
            }
        }
        self.results = merged;
        self.hasMore = page.hasMore && added > 0;
        self.page += 1;
        self.footerRetry = NO;
        if (added > 0 && oldCount > 0 && !self.showSkeleton &&
            self.resultsCollection.window != nil &&
            [self.resultsCollection numberOfItemsInSection:0] == (NSInteger)oldCount) {
            NSMutableArray<NSIndexPath *> *paths = [NSMutableArray arrayWithCapacity:(NSUInteger)added];
            for (NSUInteger i = oldCount; i < merged.count; i++) {
                [paths addObject:[NSIndexPath indexPathForItem:(NSInteger)i inSection:0]];
            }
            [UIView performWithoutAnimation:^{
                @try {
                    [self.resultsCollection insertItemsAtIndexPaths:paths];
                } @catch (NSException *exception) {
                    [self.resultsCollection reloadData];
                }
            }];
        } else if (added > 0) {
            [self.resultsCollection reloadData];
        }
        [self updateFooter];
    }];
}

- (void)updateFooter {
    BNLoadMoreFooterState state = BNLoadMoreFooterStateIdle;
    if (self.loadingMore) state = BNLoadMoreFooterStateLoading;
    else if (self.footerRetry) state = BNLoadMoreFooterStateRetry;
    else if (!self.hasMore && self.results.count > 0) state = BNLoadMoreFooterStateEnd;
    [self.visibleFooter setState:state];
}

#pragma mark - Recent

- (void)rememberSearch:(NSString *)term {
    NSMutableArray<NSString *> *recent = [self.recentSearches mutableCopy];
    [recent removeObject:term];
    [recent insertObject:term atIndex:0];
    while (recent.count > 12) [recent removeLastObject];
    self.recentSearches = recent;
    [[NSUserDefaults standardUserDefaults] setObject:recent forKey:BNRecentSearchesKey];
    [self rebuildHistoryCard];
}

- (void)clearRecent {
    self.recentSearches = @[];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:BNRecentSearchesKey];
    [self rebuildHistoryCard];
}

#pragma mark - Suggestion panel

- (void)showSuggestionPanel {
    if (!self.suggestions.count) { [self hideSuggestionPanel]; return; }
    self.suggestionHeight.constant = MIN(46 * self.suggestions.count, 276);
    self.suggestionPanel.hidden = NO;
    [self.suggestionTable reloadData];
    [self.view bringSubviewToFront:self.suggestionPanel];
}

- (void)hideSuggestionPanel {
    self.suggestionPanel.hidden = YES;
    self.suggestionHeight.constant = 0;
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (tableView == self.suggestionTable) return self.suggestions.count;
    if (tableView == self.usersTable) return self.userResults.count;
    return 0;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.usersTable) return 96;
    return 46;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.usersTable) {
        BNSearchUserCell *cell = [tableView dequeueReusableCellWithIdentifier:@"user" forIndexPath:indexPath];
        if (indexPath.row < (NSInteger)self.userResults.count) {
            [cell configureWithUser:self.userResults[indexPath.row]];
        }
        [cell applyTheme];
        return cell;
    }
    BNSearchRowCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row" forIndexPath:indexPath];
    if (indexPath.row < (NSInteger)self.suggestions.count) {
        [cell configureTitle:self.suggestions[indexPath.row] icon:@"search" rank:nil];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.usersTable && indexPath.row >= (NSInteger)self.userResults.count - 3) {
        [self loadMoreUsers];
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (tableView == self.usersTable) {
        if (indexPath.row >= (NSInteger)self.userResults.count) return;
        [self cancelPendingSuggestionsAndHidePanel];
        [self.searchField resignFirstResponder];
        BNUserSearchItem *user = self.userResults[indexPath.row];
        if (user.mid <= 0) return;
        if (self.userSelectionHandler) {
            self.userSelectionHandler(user.mid, user.name ?: @"", user.avatar);
            return;
        }
        BNUserSpaceViewController *space = [[BNUserSpaceViewController alloc] initWithMid:user.mid
                                                                                    name:user.name
                                                                                  avatar:user.avatar];
        space.videoSelectionHandler = self.videoSelectionHandler;
        BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
        if (panelNav) {
            space.inlineMode = YES;
            space.inlineBackgroundColorProvider = self.inlineBackgroundColorProvider;
            [panelNav pushViewController:space animated:![BNTheme sharedTheme].reduceMotion];
        } else {
            [self.navigationController pushViewController:space animated:YES];
        }
        return;
    }
    if (tableView == self.suggestionTable && indexPath.row < (NSInteger)self.suggestions.count) {
        [self submitSearchWithKeyword:self.suggestions[indexPath.row]];
    }
}

#pragma mark - Results collection

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return self.showSkeleton ? 8 : self.results.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    BNVideoCardCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"video" forIndexPath:indexPath];
    UIColor *cellSurface = (self.inlineMode || ![BNBackgroundManager sharedManager].hasActiveBackground)
        ? (self.inlineMode ? [self resolvedInlineBackgroundColor] : [[BNTheme sharedTheme] color:BNColorRoleBackground])
        : nil;
    cell.surfaceBackgroundColor = cellSurface;
    if (self.showSkeleton) {
        [cell setSkeleton:YES];
    } else if (indexPath.item < (NSInteger)self.results.count) {
        [cell configureWithVideo:self.results[indexPath.item]];
    }
    [cell applyTheme];
    return cell;
}

- (UICollectionReusableView *)collectionView:(UICollectionView *)collectionView
           viewForSupplementaryElementOfKind:(NSString *)kind
                                 atIndexPath:(NSIndexPath *)indexPath {
    BNLoadMoreFooter *footer = [collectionView dequeueReusableSupplementaryViewOfKind:kind
                                                                  withReuseIdentifier:@"footer"
                                                                         forIndexPath:indexPath];
    self.visibleFooter = footer;
    __weak typeof(self) weakSelf = self;
    footer.retryHandler = ^{ [weakSelf loadMoreResults]; };
    [footer applyTheme];
    [self updateFooter];
    return footer;
}

- (void)collectionView:(UICollectionView *)collectionView willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)indexPath {
    if ([cell isKindOfClass:[BNVideoCardCell class]]) [(BNVideoCardCell *)cell applyTheme];
    [self.prefetchTokens removeObjectForKey:indexPath];
    if (!self.showSkeleton && indexPath.item >= MAX(0, (NSInteger)self.results.count - 10)) [self loadMoreResults];
}

- (void)collectionView:(UICollectionView *)collectionView prefetchItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    if (collectionView != self.resultsCollection || self.showSkeleton) return;
    for (NSIndexPath *indexPath in indexPaths) {
        if (indexPath.section != 0 || indexPath.item < 0 || indexPath.item >= (NSInteger)self.results.count) continue;
        if (self.prefetchTokens[indexPath]) continue;
        BNVideo *video = self.results[indexPath.item];
        id token = [[BNImageLoader sharedLoader] prefetchImageAtURL:video.cover targetWidth:240];
        if (token) self.prefetchTokens[indexPath] = token;
    }
}

- (void)collectionView:(UICollectionView *)collectionView cancelPrefetchingForItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    if (collectionView != self.resultsCollection) return;
    for (NSIndexPath *indexPath in indexPaths) {
        id token = self.prefetchTokens[indexPath];
        if (token) {
            [[BNImageLoader sharedLoader] cancelImageLoad:token];
            [self.prefetchTokens removeObjectForKey:indexPath];
        }
    }
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if (scrollView == self.resultsCollection || scrollView == self.usersTable) {
        [self cancelPendingSuggestionsAndHidePanel];
        [self.searchField resignFirstResponder];
        self.lastResultsScrollY = scrollView.contentOffset.y;
    }
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    CGFloat viewHeight = CGRectGetHeight(scrollView.bounds);
    if (viewHeight <= 0 || scrollView.contentSize.height <= 0) return;
    if ((scrollView == self.resultsCollection || scrollView == self.usersTable) &&
        self.showingSearchFlow && !self.searchField.isFirstResponder) {
        BOOL hasItems = (scrollView == self.resultsCollection)
            ? (!self.resultsCollection.hidden && !self.showSkeleton && self.results.count > 0)
            : (!self.usersTable.hidden && self.userResults.count > 0);
        if (hasItems) {
            CGFloat offsetY = scrollView.contentOffset.y;
            CGFloat topInset = scrollView.contentInset.top;
            CGFloat maxOffsetY = MAX(-topInset, scrollView.contentSize.height + scrollView.contentInset.bottom - viewHeight);
            CGFloat clampedY = MIN(offsetY, maxOffsetY);
            if (clampedY + topInset <= 16.0) {
                [self setSearchHeaderCollapsed:NO animated:YES];
                self.lastResultsScrollY = clampedY;
            } else if ((maxOffsetY + topInset) > 120.0 && offsetY <= maxOffsetY + 1.0) {
                CGFloat deltaY = clampedY - self.lastResultsScrollY;
                if (!self.searchHeaderCollapsed) {
                    if (deltaY > 14.0 && (clampedY + topInset) > 48.0) {
                        [self setSearchHeaderCollapsed:YES animated:YES];
                        self.lastResultsScrollY = clampedY;
                    } else if (clampedY < self.lastResultsScrollY) {
                        self.lastResultsScrollY = clampedY;
                    }
                } else {
                    if (deltaY < -10.0) {
                        [self setSearchHeaderCollapsed:NO animated:YES];
                        self.lastResultsScrollY = clampedY;
                    } else if (clampedY > self.lastResultsScrollY) {
                        self.lastResultsScrollY = clampedY;
                    }
                }
            }
        }
    }
    CGFloat remaining = scrollView.contentSize.height - (scrollView.contentOffset.y + viewHeight);
    if (scrollView == self.resultsCollection) {
        if (self.searchTypeIndex != 0 || self.loading || self.loadingMore || !self.hasMore || self.showSkeleton || self.results.count == 0) return;
        if (remaining <= MAX(900.0, viewHeight * 1.4)) [self loadMoreResults];
    } else if (scrollView == self.usersTable) {
        if (self.searchTypeIndex != 1 || self.loading || self.loadingMore || !self.hasMore || self.userResults.count == 0) return;
        if (remaining <= MAX(800.0, viewHeight * 1.35)) [self loadMoreUsers];
    }
}

- (BOOL)collectionView:(UICollectionView *)collectionView shouldHighlightItemAtIndexPath:(NSIndexPath *)indexPath {
    return self.videoSelectionHandler != nil;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    if (self.showSkeleton || indexPath.item >= (NSInteger)self.results.count) return;
    [self cancelPendingSuggestionsAndHidePanel];
    [self.searchField resignFirstResponder];
    if (self.videoSelectionHandler) self.videoSelectionHandler(self.results[indexPath.item]);
}

#pragma mark - Keyboard

- (void)keyboardChanged:(NSNotification *)note {
    CGRect rawFrame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect endInView = [self.view convertRect:rawFrame fromView:nil];
    CGRect intersection = CGRectIntersection(self.view.bounds, endInView);
    CGFloat overlap = CGRectIsNull(intersection) ? 0 : MAX(0, CGRectGetHeight(intersection));
    [self updateResultsInsetsWithKeyboardOverlap:overlap];
}

#if BN_AUTOMATION
- (NSInteger)qaVideoResultCount {
    return self.showSkeleton ? 0 : (NSInteger)self.results.count;
}

- (nullable NSString *)qaSelectFirstVideoExcludingBvid:(nullable NSString *)excludeBvid {
    if (self.showSkeleton || self.results.count == 0) return nil;
    for (NSInteger i = 0; i < (NSInteger)self.results.count; i++) {
        BNVideo *candidate = self.results[(NSUInteger)i];
        if (!candidate.bvid.length) continue;
        if (excludeBvid.length && [candidate.bvid isEqualToString:excludeBvid]) continue;
        [self collectionView:self.resultsCollection didSelectItemAtIndexPath:[NSIndexPath indexPathForItem:i inSection:0]];
        return candidate.bvid;
    }
    return nil;
}

- (void)qaSwitchToUsersTabAndLoad {
    if (self.searchTypeIndex == 1) return;
    self.searchTypeIndex = 1;
    self.typeBar.selectedIndex = 1;
    self.sortBar.hidden = YES;
    self.sortScrollView.hidden = YES;
    [self updateFilterHeight];
    if (self.currentKeyword.length) {
        [self performSearch:self.currentKeyword];
    }
}

- (NSInteger)qaUserResultCount {
    return (NSInteger)self.userResults.count;
}
#endif

@end
