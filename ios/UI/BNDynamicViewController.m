#import "BNDynamicViewController.h"
#import <QuartzCore/QuartzCore.h>
#import "BNDynamicDetailViewController.h"
#import "BNPanelNavigationController.h"
#import "BNTheme.h"
#import "BNBackgroundManager.h"
#import "BNComponents.h"
#import "BNBiliClient.h"
#import "BNImageLoader.h"
#import "BNAccountButton.h"
#import "BNAccountSession.h"
#import "BNAutomation.h"
#import "BNTrace.h"
#import "BNNetworkMonitor.h"
#import "BNCommentText.h"
#import "BNCommentTextView.h"
#import "BNImageViewerViewController.h"
#import "BNUserSpaceViewController.h"
#import "BNVideoCardCell.h"
#import "BNVideoGridLayout.h"

static CGFloat const BNDynamicOuter = BNSpace8;
#define BNDynamicInset BNLayoutPanelInset
static CGFloat const BNDynamicCardGap = BNSpace12;
static CGFloat const BNDynamicHeaderBodyGap = 6.0;

static CGFloat BNDynamicSideMargin(CGFloat width, BOOL dualColumn) {
    if (dualColumn) return BNLayoutEdgeWide;
    return (width < 420.0) ? BNLayoutEdgeCompact : BNLayoutEdgeWide;
}

static CGFloat BNDynamicFeedCardWidth(CGFloat tableWidth, BOOL dualColumn) {
    if (dualColumn) {
        return MAX(tableWidth - (BNSpace16 + BNLayoutEdgeWide), 220.0);
    }
    CGFloat side = BNDynamicSideMargin(tableWidth, NO);
    return MIN(MAX(tableWidth - side * 2.0, 220.0), 820.0);
}

static CGFloat BNDynamicVideoBoxHeightForInner(CGFloat inner) {
    return (inner < 320.0) ? 84.0 : 96.0;
}

static NSCache<NSString *, NSAttributedString *> *BNDynamicRichAttrCache(void) {
    static NSCache<NSString *, NSAttributedString *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 400;
    });
    return cache;
}

static NSCache<NSString *, NSNumber *> *BNDynamicMeasureCache(void) {
    static NSCache<NSString *, NSNumber *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 800;
    });
    return cache;
}

static BOOL BNDynamicAllEmojisReady(NSArray<BNCommentEmoji *> * _Nullable emojis) {
    if (emojis.count == 0) return YES;
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (BNCommentEmoji *emoji in emojis) {
        if (emoji.url.length > 0 && ![loader cachedEmojiAtURL:emoji.url]) {
            return NO;
        }
    }
    return YES;
}

static NSString *BNDynamicRichCacheKey(NSString *roleTag,
                                       NSString *text,
                                       NSArray<BNCommentEmoji *> * _Nullable emojis,
                                       UIFont *font,
                                       CGFloat lineSpacing,
                                       BOOL isDark) {
    return [NSString stringWithFormat:@"%@|%d|%.1f|%.1f|%lu|%@",
            roleTag,
            isDark ? 1 : 0,
            font.pointSize,
            lineSpacing,
            (unsigned long)emojis.count,
            text ?: @""];
}

static NSAttributedString *BNDynamicRichAttributedString(NSString *roleTag,
                                                         NSString *text,
                                                         NSArray<BNCommentEmoji *> * _Nullable emojis,
                                                         UIFont *font,
                                                         UIColor *color,
                                                         CGFloat lineSpacing) {
    if (!text.length) {
        return [[NSAttributedString alloc] initWithString:@""];
    }
    BOOL isDark = [BNTheme sharedTheme].isDark;
    BOOL emojisReady = BNDynamicAllEmojisReady(emojis);
    NSString *key = emojisReady ? BNDynamicRichCacheKey(roleTag, text, emojis, font, lineSpacing, isDark) : nil;
    if (key) {
        NSAttributedString *cached = [BNDynamicRichAttrCache() objectForKey:key];
        if (cached) return cached;
    }
    NSAttributedString *built = [BNCommentText attributedStringWithMessage:text
                                                                    emojis:emojis ?: @[]
                                                                      font:font
                                                                     color:color
                                                               lineSpacing:lineSpacing];
    if (key && built) {
        [BNDynamicRichAttrCache() setObject:built forKey:key];
    }
    return built;
}

static CGFloat BNDynamicRichTextHeight(NSString *text,
                                       NSArray<BNCommentEmoji *> *emojis,
                                       UIFont *font,
                                       UIColor *color,
                                       CGFloat lineSpacing,
                                       NSInteger maxLines,
                                       CGFloat width) {
    if (!text.length || width <= 0) return 0;
    long widthHalf = lrint(width * 2.0);
    NSString *key = [NSString stringWithFormat:@"r|%.1f|%.1f|%ld|%ld|%lu|%@",
                     font.pointSize, lineSpacing, (long)maxLines, widthHalf,
                     (unsigned long)emojis.count, text];
    NSNumber *cached = [BNDynamicMeasureCache() objectForKey:key];
    if (cached) return (CGFloat)cached.doubleValue;

    NSAttributedString *attr = BNDynamicRichAttributedString(@"m", text, emojis, font, color, lineSpacing);
    CGFloat full = [BNCommentText heightForAttributedString:attr width:width];
    CGFloat maxHeight = ceil((font.lineHeight + lineSpacing) * maxLines);
    CGFloat result = MIN(full, maxHeight);
    [BNDynamicMeasureCache() setObject:@(result) forKey:key];
    return result;
}

static CGFloat BNDynamicTitleHeight(NSString *title, UIFont *font, CGFloat width) {
    if (!title.length || width <= 0) return 0;
    long widthHalf = lrint(width * 2.0);
    NSString *key = [NSString stringWithFormat:@"t|%.1f|%ld|%@", font.pointSize, widthHalf, title];
    NSNumber *cached = [BNDynamicMeasureCache() objectForKey:key];
    if (cached) return (CGFloat)cached.doubleValue;

    CGRect rect = [title boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                      options:NSStringDrawingUsesLineFragmentOrigin
                                   attributes:@{NSFontAttributeName: font}
                                      context:nil];
    CGFloat result = MIN(ceil(CGRectGetHeight(rect)), ceil(font.lineHeight * 2.2));
    [BNDynamicMeasureCache() setObject:@(result) forKey:key];
    return result;
}

static CGFloat BNDynamicImageHeight(BNDynamicItem *item, CGFloat width) {
    NSInteger count = (NSInteger)item.images.count;
    if (count <= 0) return 0;
    CGFloat gap = 6.0;
    if (count == 1) {
        return BNDynamicSingleImageDisplaySize(item.imageItems.firstObject, width, 340.0, 280.0, 320.0).height;
    }
    CGFloat mediaWidth = MIN(width, 560.0);
    if (count == 2) {
        CGFloat tile = floor((mediaWidth - gap) / 2.0);
        return MIN(floor(tile * 0.72), 210.0);
    }
    if (count == 3) {
        CGFloat tile = floor((mediaWidth - gap * 2.0) / 3.0);
        return tile;
    }
    CGFloat tile = floor((MIN(width, 460.0) - gap) / 2.0);
    return tile * 2.0 + gap;
}

static CGFloat BNDynamicQuoteHeight(BNDynamicItem *origin, CGFloat innerWidth) {
    if (!origin) return 0;
    long widthHalf = lrint(innerWidth * 2.0);
    NSString *key = [NSString stringWithFormat:@"q|%ld|%@|%lu|%lu|%lu|%d|%lu",
                     widthHalf,
                     origin.itemId ?: @"",
                     (unsigned long)[origin.text hash],
                     (unsigned long)origin.title.length,
                     (unsigned long)origin.text.length,
                     origin.video != nil ? 1 : 0,
                     (unsigned long)origin.images.count];
    NSNumber *cached = [BNDynamicMeasureCache() objectForKey:key];
    if (cached) return (CGFloat)cached.doubleValue;

    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat quoteInner = MAX(120.0, innerWidth - BNSpace16 * 2.0);
    CGFloat h = BNSpace12 + 18.0; // top pad + @author
    if (origin.title.length) {
        h += BNSpace4 + BNDynamicTitleHeight(origin.title, [theme font:BNTextRoleButton], quoteInner);
    }
    if (origin.text.length) {
        CGFloat qLineSpacing = [theme lineSpacing:BNTextRoleCommentPreview];
        h += BNSpace4 + BNDynamicRichTextHeight(origin.text, origin.emojis, [theme font:BNTextRoleCommentPreview], [theme color:BNColorRoleTextSecondary], qLineSpacing, 3, quoteInner);
    }
    if (origin.video) {
        h += BNSpace8 + 62.0;
    } else if (origin.images.count > 0) {
        h += BNSpace8 + 68.0;
    }
    h += BNSpace12;
    CGFloat result = ceil(h);
    [BNDynamicMeasureCache() setObject:@(result) forKey:key];
    return result;
}

#pragma mark - Compact Column Header

@interface BNDynamicColumnHeaderView : UIView
@property (nonatomic, strong) UIView *accentBar;
@property (nonatomic, strong) UILabel *titleLabel;
- (instancetype)initWithTitle:(NSString *)title leadingInset:(CGFloat)leadingInset trailingInset:(CGFloat)trailingInset;
- (void)applyTheme;
@end

@implementation BNDynamicColumnHeaderView

- (instancetype)initWithTitle:(NSString *)title leadingInset:(CGFloat)leadingInset trailingInset:(CGFloat)trailingInset {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    _accentBar = [UIView new];
    _accentBar.translatesAutoresizingMaskIntoConstraints = NO;
    _accentBar.clipsToBounds = YES;
    [self addSubview:_accentBar];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.text = title;
    _titleLabel.numberOfLines = 1;
    [self addSubview:_titleLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_accentBar.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:leadingInset],
        [_accentBar.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_accentBar.widthAnchor constraintEqualToConstant:3],
        [_accentBar.heightAnchor constraintEqualToConstant:14],

        [_titleLabel.leadingAnchor constraintEqualToAnchor:_accentBar.trailingAnchor constant:8],
        [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-trailingInset],
        [_titleLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    [self applyTheme];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.accentBar.layer.cornerRadius = CGRectGetWidth(self.accentBar.bounds) / 2.0;
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.accentBar.backgroundColor = [theme color:BNColorRoleAccent];
    self.titleLabel.font = [theme font:BNTextRoleSectionTitle];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
}

@end

#pragma mark - Portrait/Compact Tab Bar

@interface BNDynamicSegmentBar : UIView
@property (nonatomic, assign) NSInteger selectedIndex;
@property (nonatomic, copy, nullable) void (^selectionHandler)(NSInteger index);
@property (nonatomic, strong) UIButton *videoButton;
@property (nonatomic, strong) UIButton *postButton;
@property (nonatomic, strong) UIView *indicator;
@property (nonatomic, strong) UIView *hairline;
@property (nonatomic, strong) NSLayoutConstraint *indicatorCenterX;
@property (nonatomic, strong) NSLayoutConstraint *indicatorWidth;
- (void)applyTheme;
- (void)setSelectedIndex:(NSInteger)selectedIndex animated:(BOOL)animated;
@end

@implementation BNDynamicSegmentBar

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    _videoButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _videoButton.translatesAutoresizingMaskIntoConstraints = NO;
    _videoButton.tag = 0;
    [_videoButton setTitle:@"视频" forState:UIControlStateNormal];
    [_videoButton addTarget:self action:@selector(tabTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_videoButton];

    _postButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _postButton.translatesAutoresizingMaskIntoConstraints = NO;
    _postButton.tag = 1;
    [_postButton setTitle:@"动态" forState:UIControlStateNormal];
    [_postButton addTarget:self action:@selector(tabTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_postButton];

    _hairline = [UIView new];
    _hairline.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_hairline];

    _indicator = [UIView new];
    _indicator.translatesAutoresizingMaskIntoConstraints = NO;
    _indicator.clipsToBounds = YES;
    [self addSubview:_indicator];

    _indicatorCenterX = [_indicator.centerXAnchor constraintEqualToAnchor:_videoButton.centerXAnchor];
    _indicatorWidth = [_indicator.widthAnchor constraintEqualToConstant:28];

    [NSLayoutConstraint activateConstraints:@[
        [_videoButton.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_videoButton.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_videoButton.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:BNLayoutEdgeCompact],

        [_postButton.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_postButton.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_postButton.leadingAnchor constraintEqualToAnchor:_videoButton.trailingAnchor],
        [_postButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-BNLayoutEdgeCompact],
        [_postButton.widthAnchor constraintEqualToAnchor:_videoButton.widthAnchor],

        [_hairline.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_hairline.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_hairline.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_hairline.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],

        [_indicator.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-1],
        [_indicator.heightAnchor constraintEqualToConstant:2.5],
        _indicatorCenterX,
        _indicatorWidth,
    ]];
    [self applyTheme];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.indicator.layer.cornerRadius = CGRectGetHeight(self.indicator.bounds) / 2.0;
}

- (void)tabTapped:(UIButton *)sender {
    if (sender.tag == self.selectedIndex) return;
    [self setSelectedIndex:sender.tag animated:YES];
    if (self.selectionHandler) self.selectionHandler(sender.tag);
}

- (void)setSelectedIndex:(NSInteger)selectedIndex {
    [self setSelectedIndex:selectedIndex animated:NO];
}

- (void)setSelectedIndex:(NSInteger)selectedIndex animated:(BOOL)animated {
    NSInteger clamped = (selectedIndex == 1) ? 1 : 0;
    _selectedIndex = clamped;
    UIButton *target = (clamped == 0) ? self.videoButton : self.postButton;
    self.indicatorCenterX.active = NO;
    self.indicatorCenterX = [self.indicator.centerXAnchor constraintEqualToAnchor:target.centerXAnchor];
    self.indicatorCenterX.active = YES;
    void (^updates)(void) = ^{
        [self applyTheme];
        [self layoutIfNeeded];
    };
    if (animated && self.window && ![BNTheme sharedTheme].reduceMotion) {
        [UIView animateWithDuration:BNMotionFade delay:0 options:UIViewAnimationOptionCurveEaseOut animations:updates completion:nil];
    } else {
        updates();
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL hasBg = [BNBackgroundManager sharedManager].hasActiveBackground;
    self.backgroundColor = hasBg ? [[theme color:BNColorRoleBackground] colorWithAlphaComponent:0.72] : [theme color:BNColorRoleBackground];
    self.hairline.backgroundColor = [theme color:BNColorRoleSeparator];
    self.indicator.backgroundColor = [theme color:BNColorRoleAccent];
    NSArray<UIButton *> *buttons = @[self.videoButton, self.postButton];
    for (NSInteger idx = 0; idx < (NSInteger)buttons.count; idx++) {
        UIButton *button = buttons[idx];
        BOOL active = (idx == self.selectedIndex);
        button.titleLabel.font = active ? [theme font:BNTextRoleSectionTitle] : [theme font:BNTextRoleButton];
        [button setTitleColor:[theme color:(active ? BNColorRoleAccentText : BNColorRoleTextSecondary)]
                     forState:UIControlStateNormal];
    }
}

@end

#pragma mark - Dynamic Cell

@interface BNDynamicCell () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UIControl *authorControl;
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *initialLabel;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UILabel *kindBadge;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) BNCommentTextView *bodyTextView;
@property (nonatomic, strong) NSArray<UIImageView *> *imageViews;
@property (nonatomic, strong) NSArray<UILabel *> *longImageBadges;
@property (nonatomic, strong) UILabel *moreImagesLabel;
@property (nonatomic, strong) UIControl *videoBox;
@property (nonatomic, strong) UIImageView *videoCover;
@property (nonatomic, strong) BNBadgeLabel *videoDurationLabel;
@property (nonatomic, strong) UILabel *videoTitle;
@property (nonatomic, strong) UILabel *videoMeta;
@property (nonatomic, strong) UIControl *quoteBox;
@property (nonatomic, strong) UIView *quoteRule;
@property (nonatomic, strong) UILabel *quoteName;
@property (nonatomic, strong) BNCommentTextView *quoteBodyView;
@property (nonatomic, strong) UIView *quoteVideoBox;
@property (nonatomic, strong) UIImageView *quoteVideoCover;
@property (nonatomic, strong) BNBadgeLabel *quoteVideoDuration;
@property (nonatomic, strong) UILabel *quoteVideoTitle;
@property (nonatomic, strong) NSArray<UIImageView *> *quoteMiniImages;
@property (nonatomic, strong) UIView *countsRow;
@property (nonatomic, strong) UIControl *commentControl;
@property (nonatomic, strong) UIImageView *likeIcon;
@property (nonatomic, strong) UILabel *likeCountLabel;
@property (nonatomic, strong) UIImageView *commentIcon;
@property (nonatomic, strong) UILabel *commentCountLabel;
@property (nonatomic, strong) UIImageView *forwardIcon;
@property (nonatomic, strong) UILabel *forwardCountLabel;
@property (nonatomic, strong) BNDynamicItem *item;
@property (nonatomic, strong) NSMutableArray *imageTokens;
@property (nonatomic, assign) NSInteger imageGeneration;
@property (nonatomic, assign) CGFloat cellWidth;
@property (nonatomic, assign) BOOL dualColumn;
@property (nonatomic, assign) BOOL hasAppliedTheme;
@property (nonatomic, assign) BOOL appliedDark;
@property (nonatomic, assign) BOOL appliedHasBg;
@property (nonatomic, assign) CGFloat cachedLayoutInnerWidth;
@property (nonatomic, assign) BOOL cachedLayoutDark;
@property (nonatomic, assign) CGFloat cachedTitleHeight;
@property (nonatomic, assign) CGFloat cachedBodyHeight;
@property (nonatomic, assign) CGFloat cachedImagesHeight;
@property (nonatomic, assign) CGFloat cachedQuoteHeight;
@property (nonatomic, assign) CGFloat cachedQuoteBodyHeight;
@property (nonatomic, copy, nullable) NSString *cachedQuoteBodyText;
@end

@implementation BNDynamicCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    _imageTokens = [NSMutableArray array];

    _card = [UIView new];
    _card.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusPanel];
    _card.clipsToBounds = NO;
    [self.contentView addSubview:_card];

    _authorControl = [UIControl new];
    [_authorControl addTarget:self action:@selector(authorTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_authorControl];

    _avatarView = [UIImageView new];
    _avatarView.contentMode = UIViewContentModeScaleAspectFill;
    _avatarView.clipsToBounds = YES;
    _avatarView.userInteractionEnabled = NO;
    [_authorControl addSubview:_avatarView];

    _initialLabel = [UILabel new];
    _initialLabel.textAlignment = NSTextAlignmentCenter;
    _initialLabel.userInteractionEnabled = NO;
    [_authorControl addSubview:_initialLabel];

    _nameLabel = [UILabel new];
    _nameLabel.numberOfLines = 1;
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _nameLabel.userInteractionEnabled = NO;
    [_authorControl addSubview:_nameLabel];

    _timeLabel = [UILabel new];
    _timeLabel.numberOfLines = 1;
    _timeLabel.userInteractionEnabled = NO;
    [_authorControl addSubview:_timeLabel];

    _kindBadge = [UILabel new];
    _kindBadge.textAlignment = NSTextAlignmentCenter;
    _kindBadge.clipsToBounds = YES;
    _kindBadge.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusBadge];
    [_card addSubview:_kindBadge];

    _titleLabel = [UILabel new];
    _titleLabel.numberOfLines = 2;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _titleLabel.hidden = YES;
    [_card addSubview:_titleLabel];

    _bodyTextView = [BNCommentTextView new];
    _bodyTextView.maximumLines = 6;
    [_card addSubview:_bodyTextView];

    NSMutableArray<UIImageView *> *images = [NSMutableArray array];
    NSMutableArray<UILabel *> *longBadges = [NSMutableArray array];
    for (NSInteger index = 0; index < 4; index++) {
        UIImageView *view = [UIImageView new];
        view.contentMode = UIViewContentModeScaleAspectFill;
        view.clipsToBounds = YES;
        view.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
        view.hidden = YES;
        view.userInteractionEnabled = YES;
        view.tag = index;
        UITapGestureRecognizer *imgTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(imageTapped:)];
        [view addGestureRecognizer:imgTap];
        [_card addSubview:view];
        [images addObject:view];

        UILabel *longBadge = [UILabel new];
        longBadge.text = @"长图";
        longBadge.textAlignment = NSTextAlignmentCenter;
        longBadge.clipsToBounds = YES;
        longBadge.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusBadge];
        longBadge.hidden = YES;
        longBadge.userInteractionEnabled = NO;
        [view addSubview:longBadge];
        [longBadges addObject:longBadge];
    }
    _imageViews = images.copy;
    _longImageBadges = longBadges.copy;

    _moreImagesLabel = [UILabel new];
    _moreImagesLabel.textAlignment = NSTextAlignmentCenter;
    _moreImagesLabel.hidden = YES;
    _moreImagesLabel.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleMediaScrim];
    _moreImagesLabel.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
    _moreImagesLabel.clipsToBounds = YES;
    _moreImagesLabel.userInteractionEnabled = NO;
    [_card addSubview:_moreImagesLabel];

    _videoBox = [UIControl new];
    _videoBox.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusSurface];
    _videoBox.clipsToBounds = NO;
    _videoBox.hidden = YES;
    [_videoBox addTarget:self action:@selector(videoTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_videoBox];

    _videoCover = [UIImageView new];
    _videoCover.contentMode = UIViewContentModeScaleAspectFill;
    _videoCover.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
    _videoCover.clipsToBounds = YES;
    _videoCover.userInteractionEnabled = NO;
    [_videoBox addSubview:_videoCover];

    _videoDurationLabel = [BNBadgeLabel new];
    _videoDurationLabel.translatesAutoresizingMaskIntoConstraints = YES;
    [_videoCover addSubview:_videoDurationLabel];

    _videoTitle = [UILabel new];
    _videoTitle.numberOfLines = 2;
    _videoTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    _videoTitle.userInteractionEnabled = NO;
    [_videoBox addSubview:_videoTitle];

    _videoMeta = [UILabel new];
    _videoMeta.numberOfLines = 1;
    _videoMeta.userInteractionEnabled = NO;
    [_videoBox addSubview:_videoMeta];

    _quoteBox = [UIControl new];
    _quoteBox.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
    _quoteBox.clipsToBounds = YES;
    _quoteBox.hidden = YES;
    [_quoteBox addTarget:self action:@selector(quoteTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_quoteBox];

    _quoteRule = [UIView new];
    _quoteRule.userInteractionEnabled = NO;
    [_quoteBox addSubview:_quoteRule];

    _quoteName = [UILabel new];
    _quoteName.numberOfLines = 1;
    _quoteName.userInteractionEnabled = NO;
    [_quoteBox addSubview:_quoteName];

    _quoteBodyView = [BNCommentTextView new];
    _quoteBodyView.maximumLines = 3;
    [_quoteBox addSubview:_quoteBodyView];

    _quoteVideoBox = [UIView new];
    _quoteVideoBox.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusBadge];
    _quoteVideoBox.clipsToBounds = YES;
    _quoteVideoBox.hidden = YES;
    _quoteVideoBox.userInteractionEnabled = NO;
    [_quoteBox addSubview:_quoteVideoBox];

    _quoteVideoCover = [UIImageView new];
    _quoteVideoCover.contentMode = UIViewContentModeScaleAspectFill;
    _quoteVideoCover.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusBadge];
    _quoteVideoCover.clipsToBounds = YES;
    [_quoteVideoBox addSubview:_quoteVideoCover];

    _quoteVideoDuration = [BNBadgeLabel new];
    _quoteVideoDuration.translatesAutoresizingMaskIntoConstraints = YES;
    [_quoteVideoCover addSubview:_quoteVideoDuration];

    _quoteVideoTitle = [UILabel new];
    _quoteVideoTitle.numberOfLines = 2;
    _quoteVideoTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    [_quoteVideoBox addSubview:_quoteVideoTitle];

    NSMutableArray<UIImageView *> *mini = [NSMutableArray array];
    for (NSInteger i = 0; i < 3; i++) {
        UIImageView *mv = [UIImageView new];
        mv.contentMode = UIViewContentModeScaleAspectFill;
        mv.clipsToBounds = YES;
        mv.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusBadge];
        mv.hidden = YES;
        mv.userInteractionEnabled = NO;
        [_quoteBox addSubview:mv];
        [mini addObject:mv];
    }
    _quoteMiniImages = mini.copy;

    _countsRow = [UIView new];
    _countsRow.userInteractionEnabled = YES;
    [_card addSubview:_countsRow];

    _commentControl = [UIControl new];
    _commentControl.backgroundColor = UIColor.clearColor;
    _commentControl.accessibilityLabel = @"查看评论";
    [_commentControl addTarget:self action:@selector(commentTapped) forControlEvents:UIControlEventTouchUpInside];
    [_countsRow addSubview:_commentControl];

    _likeIcon = [UIImageView new];
    _likeIcon.contentMode = UIViewContentModeScaleAspectFit;
    _likeCountLabel = [UILabel new];
    _commentIcon = [UIImageView new];
    _commentIcon.contentMode = UIViewContentModeScaleAspectFit;
    _commentCountLabel = [UILabel new];
    _forwardIcon = [UIImageView new];
    _forwardIcon.contentMode = UIViewContentModeScaleAspectFit;
    _forwardCountLabel = [UILabel new];
    for (UIView *sub in @[_likeIcon, _likeCountLabel, _commentIcon, _commentCountLabel, _forwardIcon, _forwardCountLabel]) {
        sub.userInteractionEnabled = NO;
        [_countsRow addSubview:sub];
    }

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(cardTapped)];
    tap.delegate = self;
    tap.cancelsTouchesInView = NO;
    [_card addGestureRecognizer:tap];
    [self applyTheme];
    return self;
}

- (NSString *)kindBadgeTitleForItem:(BNDynamicItem *)item {
    switch (item.kind) {
        case BNDynamicKindVideo: return @"视频投稿";
        case BNDynamicKindImage: return @"图文";
        case BNDynamicKindForward: return @"转发";
        case BNDynamicKindArticle: return @"专栏";
        case BNDynamicKindText: return @"动态";
    }
}

- (void)cancelPendingImages {
    for (id token in self.imageTokens) {
        [[BNImageLoader sharedLoader] cancelImageLoad:token];
    }
    [self.imageTokens removeAllObjects];
}

- (void)trackToken:(nullable id)token {
    if (token) [self.imageTokens addObject:token];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.imageGeneration += 1;
    [self cancelPendingImages];
    self.cachedLayoutInnerWidth = 0.0;
    self.cachedQuoteBodyText = nil;
}

- (void)recomputeCachedMetricsForInnerWidth:(CGFloat)inner {
    BNTheme *theme = [BNTheme sharedTheme];
    self.cachedLayoutInnerWidth = inner;
    self.cachedLayoutDark = theme.isDark;
    self.cachedTitleHeight = self.item.title.length
        ? BNDynamicTitleHeight(self.item.title, [theme font:BNTextRoleCardTitle], inner)
        : 0.0;
    CGFloat bodyLineSpacing = [theme lineSpacing:BNTextRoleBody];
    self.cachedBodyHeight = self.item.text.length
        ? BNDynamicRichTextHeight(self.item.text, self.item.emojis, [theme font:BNTextRoleBody], [theme color:BNColorRoleTextPrimary], bodyLineSpacing, 6, inner)
        : 0.0;
    self.cachedImagesHeight = self.item.images.count > 0
        ? BNDynamicImageHeight(self.item, inner)
        : 0.0;
    if (self.item.origin) {
        self.cachedQuoteHeight = BNDynamicQuoteHeight(self.item.origin, inner);
        CGFloat qw = MAX(120.0, inner - BNSpace16 * 2.0);
        CGFloat qLineSpacing = [theme lineSpacing:BNTextRoleCommentPreview];
        self.cachedQuoteBodyHeight = self.cachedQuoteBodyText.length
            ? BNDynamicRichTextHeight(self.cachedQuoteBodyText, self.item.origin.emojis, [theme font:BNTextRoleCommentPreview], [theme color:BNColorRoleTextSecondary], qLineSpacing, 3, qw)
            : 0.0;
    } else {
        self.cachedQuoteHeight = 0.0;
        self.cachedQuoteBodyHeight = 0.0;
    }
}

- (void)configureWithItem:(BNDynamicItem *)item width:(CGFloat)width dualColumn:(BOOL)dualColumn {
    self.item = item;
    self.cellWidth = width;
    self.dualColumn = dualColumn;
    self.imageGeneration += 1;
    [self cancelPendingImages];
    NSInteger generation = self.imageGeneration;
    BNTheme *theme = [BNTheme sharedTheme];
    BNImageLoader *loader = [BNImageLoader sharedLoader];

    self.nameLabel.text = item.author.length ? item.author : @"UP主";
    self.initialLabel.text = item.author.length ? [item.author substringToIndex:1] : @"UP";
    self.timeLabel.text = item.timeText;
    self.kindBadge.text = [self kindBadgeTitleForItem:item];

    UIImage *cachedAvatar = item.avatar.length ? [loader cachedAvatarAtURL:item.avatar targetWidth:76] : nil;
    if (cachedAvatar) {
        self.avatarView.image = cachedAvatar;
        self.avatarView.backgroundColor = UIColor.clearColor;
        self.initialLabel.hidden = YES;
    } else {
        self.avatarView.image = nil;
        self.avatarView.backgroundColor = [theme color:BNColorRoleControlFill];
        self.initialLabel.hidden = NO;
        if (item.avatar.length) {
            __weak typeof(self) weakSelf = self;
            [self trackToken:[loader loadAvatarAtURL:item.avatar targetWidth:76 completion:^(UIImage *image) {
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || generation != self.imageGeneration || !image) return;
                self.avatarView.image = image;
                self.avatarView.backgroundColor = UIColor.clearColor;
                self.initialLabel.hidden = YES;
            }]];
        }
    }

    self.titleLabel.text = item.title;
    self.titleLabel.hidden = item.title.length == 0;

    BNDynamicItem *origin = item.origin;
    NSString *qText = nil;
    if (origin) {
        qText = origin.text;
        if (origin.title.length) {
            qText = qText.length ? [NSString stringWithFormat:@"%@ · %@", origin.title, qText] : origin.title;
        }
        if (!qText.length && origin.video) qText = origin.video.title;
    }
    self.cachedQuoteBodyText = qText;

    CGFloat cardWidth = BNDynamicFeedCardWidth(width, dualColumn);
    CGFloat inner = cardWidth - BNDynamicInset * 2.0;
    [self recomputeCachedMetricsForInnerWidth:inner];

    self.bodyTextView.hidden = item.text.length == 0;
    if (item.text.length) {
        if (fabs(CGRectGetWidth(self.bodyTextView.bounds) - inner) > 0.5 && self.cachedBodyHeight > 0.0) {
            self.bodyTextView.frame = CGRectMake(BNDynamicInset, 0.0, inner, self.cachedBodyHeight);
        }
        __weak typeof(item) weakItem = item;
        [self.bodyTextView setBodyBuilder:^NSAttributedString *{
            BNDynamicItem *strongItem = weakItem;
            if (!strongItem) return nil;
            BNTheme *t = [BNTheme sharedTheme];
            return BNDynamicRichAttributedString(@"b",
                                                 strongItem.text,
                                                 strongItem.emojis,
                                                 [t font:BNTextRoleBody],
                                                 [t color:BNColorRoleTextPrimary],
                                                 [t lineSpacing:BNTextRoleBody]);
        }];
    } else {
        [self.bodyTextView setBodyBuilder:nil];
    }

    UIColor *skeletonColor = [theme color:BNColorRoleSkeleton];
    for (NSInteger index = 0; index < (NSInteger)self.imageViews.count; index++) {
        UIImageView *view = self.imageViews[index];
        UILabel *longBadge = self.longImageBadges[index];
        if (index >= (NSInteger)item.images.count) {
            view.hidden = YES;
            view.image = nil;
            longBadge.hidden = YES;
            continue;
        }
        view.hidden = NO;
        BNDynamicImage *meta = index < (NSInteger)item.imageItems.count ? item.imageItems[index] : nil;
        BOOL isLong = meta.isLongStrip;
        longBadge.hidden = !isLong;
        NSString *url = item.images[index];
        // Cap inline feed image decode (including single long-strip preview) to 520pt;
        // full 2048px decode stays in fullscreen image viewer only.
        CGFloat targetWidth = (item.images.count == 1) ? 520.0 : 420.0;
        UIImage *cachedImg = url.length ? [loader cachedAspectImageAtURL:url targetWidth:targetWidth] : nil;
        if (cachedImg) {
            view.image = cachedImg;
            view.backgroundColor = UIColor.clearColor;
            continue;
        }
        view.image = nil;
        view.backgroundColor = skeletonColor;
        if (!url.length) continue;
        __weak typeof(self) weakSelf = self;
        id token = [loader loadAspectImageAtURL:url targetWidth:targetWidth completion:^(UIImage *image) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || generation != self.imageGeneration || !image) return;
            view.image = image;
            view.backgroundColor = UIColor.clearColor;
        }];
        [self trackToken:token];
    }
    BOOL overflow = item.imageTotal > (NSInteger)self.imageViews.count;
    self.moreImagesLabel.hidden = !overflow;
    if (overflow) {
        self.moreImagesLabel.text = [NSString stringWithFormat:@"+%ld", (long)MAX(0, item.imageTotal - (NSInteger)self.imageViews.count)];
    }

    self.videoBox.hidden = item.video == nil;
    if (item.video) {
        self.videoTitle.text = item.video.title;
        NSMutableArray *meta = [NSMutableArray array];
        if (item.video.author.length) [meta addObject:item.video.author];
        if (item.video.playCount > 0) [meta addObject:[NSString stringWithFormat:@"%@ 播放", BNFormatCount(item.video.playCount)]];
        if (item.video.hasDanmakuCount) [meta addObject:[NSString stringWithFormat:@"%@ 弹幕", BNFormatCount(item.video.danmakuCount)]];
        self.videoMeta.text = [meta componentsJoinedByString:@" · "];
        NSString *dur = BNFormatDuration(item.video.duration);
        self.videoDurationLabel.text = dur;
        self.videoDurationLabel.hidden = dur.length == 0;
        UIImage *cachedVideoCover = item.video.cover.length ? [loader cachedImageAtURL:item.video.cover targetWidth:320] : nil;
        if (cachedVideoCover) {
            self.videoCover.image = cachedVideoCover;
            self.videoCover.backgroundColor = UIColor.clearColor;
        } else {
            self.videoCover.image = nil;
            self.videoCover.backgroundColor = skeletonColor;
            if (item.video.cover.length) {
                __weak typeof(self) weakSelf = self;
                [self trackToken:[loader loadImageAtURL:item.video.cover targetWidth:320 completion:^(UIImage *image) {
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self || generation != self.imageGeneration || !image) return;
                    self.videoCover.image = image;
                    self.videoCover.backgroundColor = UIColor.clearColor;
                }]];
            }
        }
    }

    self.quoteBox.hidden = origin == nil;
    for (UIImageView *mv in self.quoteMiniImages) {
        mv.hidden = YES;
        mv.image = nil;
    }
    self.quoteVideoBox.hidden = YES;
    if (origin) {
        self.quoteName.text = origin.author.length ? [NSString stringWithFormat:@"@%@", origin.author] : @"@原动态";
        self.quoteBodyView.hidden = qText.length == 0;
        if (qText.length) {
            CGFloat qw = MAX(120.0, inner - BNSpace16 * 2.0);
            if (fabs(CGRectGetWidth(self.quoteBodyView.bounds) - qw) > 0.5 && self.cachedQuoteBodyHeight > 0.0) {
                self.quoteBodyView.frame = CGRectMake(BNSpace16, 0.0, qw, self.cachedQuoteBodyHeight);
            }
            __weak typeof(origin) weakOrigin = origin;
            NSString *qTextCopy = [qText copy];
            [self.quoteBodyView setBodyBuilder:^NSAttributedString *{
                BNDynamicItem *strongOrigin = weakOrigin;
                if (!strongOrigin) return nil;
                BNTheme *t = [BNTheme sharedTheme];
                return BNDynamicRichAttributedString(@"q",
                                                     qTextCopy,
                                                     strongOrigin.emojis,
                                                     [t font:BNTextRoleCommentPreview],
                                                     [t color:BNColorRoleTextSecondary],
                                                     [t lineSpacing:BNTextRoleCommentPreview]);
            }];
        } else {
            [self.quoteBodyView setBodyBuilder:nil];
        }
        if (origin.video) {
            self.quoteVideoBox.hidden = NO;
            self.quoteVideoTitle.text = origin.video.title;
            NSString *dur = BNFormatDuration(origin.video.duration);
            self.quoteVideoDuration.text = dur;
            self.quoteVideoDuration.hidden = dur.length == 0;
            UIImage *cachedQCover = origin.video.cover.length ? [loader cachedImageAtURL:origin.video.cover targetWidth:200] : nil;
            if (cachedQCover) {
                self.quoteVideoCover.image = cachedQCover;
                self.quoteVideoCover.backgroundColor = UIColor.clearColor;
            } else {
                self.quoteVideoCover.image = nil;
                self.quoteVideoCover.backgroundColor = skeletonColor;
                if (origin.video.cover.length) {
                    __weak typeof(self) weakSelf = self;
                    [self trackToken:[loader loadImageAtURL:origin.video.cover targetWidth:200 completion:^(UIImage *image) {
                        __strong typeof(weakSelf) self = weakSelf;
                        if (!self || generation != self.imageGeneration || !image) return;
                        self.quoteVideoCover.image = image;
                        self.quoteVideoCover.backgroundColor = UIColor.clearColor;
                    }]];
                }
            }
        } else if (origin.images.count > 0) {
            NSInteger limit = MIN((NSInteger)origin.images.count, (NSInteger)self.quoteMiniImages.count);
            for (NSInteger i = 0; i < limit; i++) {
                UIImageView *mv = self.quoteMiniImages[i];
                mv.hidden = NO;
                NSString *url = origin.images[i];
                UIImage *cachedMini = url.length ? [loader cachedAspectImageAtURL:url targetWidth:160] : nil;
                if (cachedMini) {
                    mv.image = cachedMini;
                    mv.backgroundColor = UIColor.clearColor;
                } else {
                    mv.image = nil;
                    mv.backgroundColor = skeletonColor;
                    if (url.length) {
                        __weak typeof(self) weakSelf = self;
                        [self trackToken:[loader loadAspectImageAtURL:url targetWidth:160 completion:^(UIImage *image) {
                            __strong typeof(weakSelf) self = weakSelf;
                            if (!self || generation != self.imageGeneration || !image) return;
                            mv.image = image;
                            mv.backgroundColor = UIColor.clearColor;
                        }]];
                    }
                }
            }
        }
    } else {
        [self.quoteBodyView setBodyBuilder:nil];
    }

    self.likeCountLabel.text = item.likeCount > 0 ? BNFormatCount(item.likeCount) : @"赞";
    self.commentCountLabel.text = item.commentCount > 0 ? BNFormatCount(item.commentCount) : @"评论";
    self.forwardCountLabel.text = item.forwardCount > 0 ? BNFormatCount(item.forwardCount) : @"转发";

    self.accessibilityLabel = [NSString stringWithFormat:@"%@，%@", item.author, item.text.length ? item.text : @"动态"];
    [self setNeedsLayout];
}

+ (CGFloat)heightForItem:(BNDynamicItem *)item width:(CGFloat)width dualColumn:(BOOL)dualColumn {
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat cardWidth = BNDynamicFeedCardWidth(width, dualColumn);
    CGFloat inner = cardWidth - BNDynamicInset * 2.0;
    CGFloat y = BNDynamicInset + 36.0;
    BOOL usedFirstGap = NO;
    if (item.title.length) {
        y += BNDynamicHeaderBodyGap + BNDynamicTitleHeight(item.title, [theme font:BNTextRoleCardTitle], inner);
        usedFirstGap = YES;
    }
    CGFloat textHeight = BNDynamicRichTextHeight(item.text, item.emojis, [theme font:BNTextRoleBody], [theme color:BNColorRoleTextPrimary], [theme lineSpacing:BNTextRoleBody], 6, inner);
    if (textHeight > 0) {
        y += (usedFirstGap ? BNDynamicCardGap : BNDynamicHeaderBodyGap) + textHeight;
        usedFirstGap = YES;
    }
    if (item.video) {
        y += (usedFirstGap ? BNDynamicCardGap : BNDynamicHeaderBodyGap) + BNDynamicVideoBoxHeightForInner(inner);
        usedFirstGap = YES;
    }
    if (item.images.count) {
        y += (usedFirstGap ? BNDynamicCardGap : BNDynamicHeaderBodyGap) + BNDynamicImageHeight(item, inner);
        usedFirstGap = YES;
    }
    if (item.origin) {
        y += (usedFirstGap ? BNDynamicCardGap : BNDynamicHeaderBodyGap) + BNDynamicQuoteHeight(item.origin, inner);
        usedFirstGap = YES;
    }
    y += BNDynamicCardGap + BNSpace24;
    y += BNDynamicInset;
    return ceil(y + BNDynamicOuter * 2.0);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat width = CGRectGetWidth(self.contentView.bounds);
    if (width <= 0.0) return;
    CGFloat cardWidth = BNDynamicFeedCardWidth(width, self.dualColumn);
    CGFloat x = self.dualColumn
        ? ((width >= 260.0) ? BNSpace16 : MAX(0, floor((width - cardWidth) * BNSpace16 / (BNSpace16 + BNLayoutEdgeWide))))
        : floor((width - cardWidth) / 2.0);
    CGFloat cardHeight = CGRectGetHeight(self.contentView.bounds) - BNDynamicOuter * 2.0;
    self.card.frame = CGRectMake(x, BNDynamicOuter, cardWidth, cardHeight);

    CGFloat innerX = BNDynamicInset;
    CGFloat inner = cardWidth - BNDynamicInset * 2.0;
    if (self.item && (fabs(inner - self.cachedLayoutInnerWidth) >= 0.5 || self.cachedLayoutDark != theme.isDark)) {
        [self recomputeCachedMetricsForInnerWidth:inner];
    }
    CGFloat y = BNDynamicInset;

    self.kindBadge.frame = CGRectMake(innerX + inner - 64.0, y + 7.0, 64.0, 22.0);
    self.authorControl.frame = CGRectMake(innerX, y, MAX(120.0, inner - 74.0), 36.0);
    self.avatarView.frame = CGRectMake(0, 0, 36.0, 36.0);
    self.avatarView.layer.cornerRadius = CGRectGetHeight(self.avatarView.bounds) / 2.0;
    self.initialLabel.frame = self.avatarView.frame;
    CGFloat nameW = MAX(40.0, CGRectGetWidth(self.authorControl.bounds) - 46.0);
    self.nameLabel.frame = CGRectMake(46.0, 0, nameW, 18.0);
    self.timeLabel.frame = CGRectMake(46.0, 20.0, nameW, 16.0);
    y += 36.0;
    BOOL usedFirstGap = NO;

    if (!self.titleLabel.hidden) {
        y += BNDynamicHeaderBodyGap;
        usedFirstGap = YES;
        CGFloat titleH = self.cachedTitleHeight;
        self.titleLabel.frame = CGRectMake(innerX, y, inner, titleH);
        y += titleH;
    } else {
        self.titleLabel.frame = CGRectZero;
    }

    if (!self.bodyTextView.hidden) {
        y += usedFirstGap ? BNDynamicCardGap : BNDynamicHeaderBodyGap;
        usedFirstGap = YES;
        CGFloat bodyHeight = self.cachedBodyHeight;
        self.bodyTextView.frame = CGRectMake(innerX, y, inner, bodyHeight);
        y += bodyHeight;
    } else {
        self.bodyTextView.frame = CGRectZero;
    }

    if (!self.videoBox.hidden) {
        y += usedFirstGap ? BNDynamicCardGap : BNDynamicHeaderBodyGap;
        usedFirstGap = YES;
        CGFloat boxH = BNDynamicVideoBoxHeightForInner(inner);
        BOOL compactBox = (inner < 320.0);
        self.videoBox.frame = CGRectMake(innerX, y, inner, boxH);
        CGFloat coverWidth = compactBox ? 120.0 : 148.0;
        CGFloat coverHeight = compactBox ? 68.0 : 80.0;
        self.videoCover.frame = CGRectMake(BNSpace8, BNSpace8, coverWidth, coverHeight);
        self.videoDurationLabel.frame = CGRectMake(coverWidth - 44.0, coverHeight - 21.0, 40.0, 17.0);
        CGFloat textX = CGRectGetMaxX(self.videoCover.frame) + BNSpace12;
        CGFloat textW = MAX(40.0, inner - textX - BNSpace12);
        self.videoTitle.frame = CGRectMake(textX, BNSpace12, textW, 42.0);
        self.videoMeta.frame = CGRectMake(textX, compactBox ? 56.0 : 64.0, textW, 16.0);
        y += boxH;
    } else {
        self.videoBox.frame = CGRectZero;
    }

    NSInteger imageCount = self.item.images.count;
    if (imageCount > 0) {
        y += usedFirstGap ? BNDynamicCardGap : BNDynamicHeaderBodyGap;
        usedFirstGap = YES;
        CGFloat height = self.cachedImagesHeight;
        CGFloat gap = 6.0;
        CGFloat mediaWidth = MIN(inner, 560.0);
        if (imageCount == 1) {
            CGSize singleSize = BNDynamicSingleImageDisplaySize(self.item.imageItems.firstObject, inner, 340.0, 280.0, 320.0);
            self.imageViews[0].frame = CGRectMake(innerX, y, singleSize.width, singleSize.height);
        } else if (imageCount == 2) {
            CGFloat tile = floor((mediaWidth - gap) / 2.0);
            self.imageViews[0].frame = CGRectMake(innerX, y, tile, height);
            self.imageViews[1].frame = CGRectMake(innerX + tile + gap, y, tile, height);
        } else if (imageCount == 3) {
            CGFloat tile = floor((mediaWidth - gap * 2.0) / 3.0);
            for (NSInteger index = 0; index < 3; index++) {
                self.imageViews[index].frame = CGRectMake(innerX + index * (tile + gap), y, tile, tile);
            }
        } else {
            CGFloat tile = floor((MIN(inner, 460.0) - gap) / 2.0);
            for (NSInteger index = 0; index < 4; index++) {
                CGFloat column = index % 2;
                CGFloat row = index / 2;
                self.imageViews[index].frame = CGRectMake(innerX + column * (tile + gap), y + row * (tile + gap), tile, tile);
            }
        }
        BOOL overflow = !self.moreImagesLabel.hidden;
        NSInteger visibleCount = MIN(imageCount, (NSInteger)self.imageViews.count);
        for (NSInteger index = 0; index < visibleCount; index++) {
            UILabel *longBadge = self.longImageBadges[index];
            if (!longBadge.hidden) {
                CGRect imgBounds = self.imageViews[index].bounds;
                BOOL avoidMore = overflow && (index == visibleCount - 1);
                CGFloat bx = avoidMore ? 8.0 : MAX(6.0, CGRectGetWidth(imgBounds) - 40.0);
                CGFloat by = MAX(6.0, CGRectGetHeight(imgBounds) - 26.0);
                longBadge.frame = CGRectMake(bx, by, 32.0, 18.0);
            }
        }
        UIImageView *last = self.imageViews[visibleCount - 1];
        self.moreImagesLabel.frame = CGRectMake(CGRectGetMaxX(last.frame) - 46, CGRectGetMaxY(last.frame) - 28, 38, 20);
        y += height;
    }

    if (!self.quoteBox.hidden && self.item.origin) {
        y += usedFirstGap ? BNDynamicCardGap : BNDynamicHeaderBodyGap;
        CGFloat qH = self.cachedQuoteHeight;
        self.quoteBox.frame = CGRectMake(innerX, y, inner, qH);
        self.quoteRule.frame = CGRectMake(0, BNSpace8, 3.0, MAX(0, qH - BNSpace16));
        CGFloat qx = BNSpace16;
        CGFloat qw = MAX(120.0, inner - BNSpace16 * 2.0);
        CGFloat qy = BNSpace12;
        self.quoteName.frame = CGRectMake(qx, qy, qw, 18.0);
        qy += 18.0;
        if (!self.quoteBodyView.hidden) {
            qy += BNSpace4;
            CGFloat qbH = self.cachedQuoteBodyHeight;
            self.quoteBodyView.frame = CGRectMake(qx, qy, qw, qbH);
            qy += qbH;
        } else {
            self.quoteBodyView.frame = CGRectZero;
        }
        if (!self.quoteVideoBox.hidden) {
            qy += BNSpace8;
            self.quoteVideoBox.frame = CGRectMake(qx, qy, qw, 62.0);
            self.quoteVideoCover.frame = CGRectMake(BNSpace4, BNSpace4, 96.0, 54.0);
            self.quoteVideoDuration.frame = CGRectMake(96.0 - 40.0, 54.0 - 20.0, 36.0, 16.0);
            self.quoteVideoTitle.frame = CGRectMake(108.0, 10.0, MAX(40.0, qw - 116.0), 42.0);
        } else {
            self.quoteVideoBox.frame = CGRectZero;
            if (self.item.origin.images.count > 0) {
                qy += BNSpace8;
                NSInteger limit = MIN((NSInteger)self.item.origin.images.count, (NSInteger)self.quoteMiniImages.count);
                for (NSInteger i = 0; i < limit; i++) {
                    self.quoteMiniImages[i].frame = CGRectMake(qx + i * 74.0, qy, 68.0, 68.0);
                }
            }
        }
        y += qH;
    } else {
        self.quoteBox.frame = CGRectZero;
    }

    y += BNDynamicCardGap;
    self.countsRow.frame = CGRectMake(innerX, y - 10.0, inner, 44.0);
    CGFloat step = MIN(92.0, MAX(68.0, floor(inner / 3.0)));
    CGFloat labelW = MAX(36.0, step - BNSpace24);
    self.likeIcon.frame = CGRectMake(0, BNSpace4 + 10.0, BNIconSizeSmall, BNIconSizeSmall);
    self.likeCountLabel.frame = CGRectMake(BNSpace20, 13.0, labelW, 18.0);
    self.commentIcon.frame = CGRectMake(step, BNSpace4 + 10.0, BNIconSizeSmall, BNIconSizeSmall);
    self.commentCountLabel.frame = CGRectMake(step + BNSpace20, 13.0, labelW, 18.0);
    self.forwardIcon.frame = CGRectMake(step * 2.0, BNSpace4 + 10.0, BNIconSizeSmall, BNIconSizeSmall);
    self.forwardCountLabel.frame = CGRectMake(step * 2.0 + BNSpace20, 13.0, labelW, 18.0);
    self.commentControl.frame = CGRectMake(MAX(0.0, step - 6.0), 0.0, MAX(BNTouchTargetMin, step), 44.0);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *hit = touch.view;
    if (!hit) return YES;
    if ([hit isDescendantOfView:self.authorControl]) return NO;
    if ([hit isDescendantOfView:self.commentControl]) return NO;
    if (!self.videoBox.hidden && [hit isDescendantOfView:self.videoBox]) return NO;
    if (!self.quoteBox.hidden && [hit isDescendantOfView:self.quoteBox]) return NO;
    for (UIImageView *imgView in self.imageViews) {
        if (!imgView.hidden && [hit isDescendantOfView:imgView]) return NO;
    }
    return YES;
}

- (void)authorTapped {
    if (self.item.authorMid > 0 && self.authorHandler) {
        self.authorHandler(self.item.authorMid, self.item.author, self.item.avatar);
    }
}

- (void)imageTapped:(UITapGestureRecognizer *)tap {
    NSInteger index = tap.view.tag;
    if (index >= 0 && index < (NSInteger)self.item.images.count && self.imageHandler) {
        self.imageHandler(self.item.images, index);
    }
}

- (void)videoTapped {
    if (self.item.video && self.videoHandler) {
        self.videoHandler(self.item.video);
    }
}

- (void)quoteTapped {
    if (self.item.origin && self.quoteHandler) {
        self.quoteHandler(self.item.origin);
    }
}

- (void)cardTapped {
    if (!self.item) return;
    if (self.item.kind == BNDynamicKindVideo && self.item.video && self.videoHandler) {
        self.videoHandler(self.item.video);
        return;
    }
    if (self.detailHandler) self.detailHandler(self.item);
}

- (void)commentTapped {
    if (!self.item) return;
    if (self.commentHandler) {
        self.commentHandler(self.item);
        return;
    }
    if (self.detailHandler) self.detailHandler(self.item);
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL hasBg = [BNBackgroundManager sharedManager].hasActiveBackground;
    BOOL changed = !self.hasAppliedTheme || self.appliedDark != theme.isDark || self.appliedHasBg != hasBg;
    if (!changed) return;
    self.hasAppliedTheme = YES;
    self.appliedDark = theme.isDark;
    self.appliedHasBg = hasBg;
    BNStyleSurfaceCard(self.card, BNRadiusPanel);

    if (!self.avatarView.image) self.avatarView.backgroundColor = [theme color:BNColorRoleControlFill];
    BNStyleAvatarRing(self.avatarView);
    self.initialLabel.font = [theme font:BNTextRoleMeta];
    self.initialLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.nameLabel.font = [theme font:BNTextRoleCommentName];
    self.nameLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.timeLabel.font = [theme font:BNTextRoleCommentTime];
    self.timeLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.kindBadge.backgroundColor = [theme color:BNColorRoleControlFill];
    self.kindBadge.font = [theme font:BNTextRoleMicro];
    self.kindBadge.textColor = [theme color:BNColorRoleTextSecondary];
    self.titleLabel.font = [theme font:BNTextRoleCardTitle];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];

    self.videoBox.backgroundColor = [theme color:BNColorRoleReplyBox];
    self.videoBox.layer.cornerRadius = [theme radius:BNRadiusSurface];
    self.videoBox.layer.borderWidth = 0.0;
    self.videoTitle.font = [theme font:BNTextRoleButton];
    self.videoTitle.textColor = [theme color:BNColorRoleTextPrimary];
    self.videoMeta.font = [theme font:BNTextRoleCommentTime];
    self.videoMeta.textColor = [theme color:BNColorRoleTextSecondary];
    self.videoCover.backgroundColor = [theme color:BNColorRoleSkeleton];
    [self.videoDurationLabel applyTheme];

    self.quoteBox.backgroundColor = [theme color:BNColorRoleReplyBox];
    self.quoteRule.backgroundColor = [theme color:BNColorRoleAccent];
    self.quoteName.font = [theme font:BNTextRoleCommentMeta];
    self.quoteName.textColor = [theme color:BNColorRoleAccentText];
    self.quoteVideoBox.backgroundColor = [theme color:BNColorRoleSurface];
    self.quoteVideoCover.backgroundColor = [theme color:BNColorRoleSkeleton];
    [self.quoteVideoDuration applyTheme];
    self.quoteVideoTitle.font = [theme font:BNTextRoleMeta];
    self.quoteVideoTitle.textColor = [theme color:BNColorRoleTextPrimary];
    for (UIImageView *mv in self.quoteMiniImages) {
        mv.backgroundColor = [theme color:BNColorRoleSkeleton];
    }

    self.likeIcon.image = [theme iconNamed:@"thumb-up" size:BNIconSizeSmall filled:NO];
    self.commentIcon.image = [theme iconNamed:@"comment" size:BNIconSizeSmall filled:NO];
    self.forwardIcon.image = [theme iconNamed:@"share" size:BNIconSizeSmall filled:NO];
    for (UIImageView *icon in @[self.likeIcon, self.commentIcon, self.forwardIcon]) {
        icon.tintColor = [theme color:BNColorRoleTextSecondary];
    }
    for (UILabel *label in @[self.likeCountLabel, self.commentCountLabel, self.forwardCountLabel]) {
        label.font = [theme monospacedFont:BNTextRoleCommentTime];
        label.textColor = [theme color:BNColorRoleTextSecondary];
    }
    self.moreImagesLabel.font = [theme font:BNTextRoleBadge];
    self.moreImagesLabel.textColor = [theme color:BNColorRoleOnMedia];
    self.moreImagesLabel.backgroundColor = [theme color:BNColorRoleMediaScrim];
    for (UIImageView *imgView in self.imageViews) {
        imgView.backgroundColor = [theme color:BNColorRoleSkeleton];
    }
    for (UILabel *longBadge in self.longImageBadges) {
        longBadge.backgroundColor = [theme color:BNColorRoleMediaScrim];
        longBadge.font = [theme font:BNTextRoleBadge];
        longBadge.textColor = [theme color:BNColorRoleOnMedia];
    }
    if (self.item) {
        [self.bodyTextView setBodyBuilder:self.bodyTextView.bodyBuilder];
        [self.quoteBodyView setBodyBuilder:self.quoteBodyView.bodyBuilder];
    }
}

@end

#pragma mark - BNDynamicViewController

@interface BNDynamicPostListHostViewController : UIViewController <BNPanelContentController>
@property (nonatomic, copy, nullable) void (^willAppearHandler)(BOOL animated);
@end

@implementation BNDynamicPostListHostViewController

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (nullable NSString *)panelUniqueKey {
    return @"dynamic:post-list";
}

- (void)panelWillAppearAnimated:(BOOL)animated {
    if (self.willAppearHandler) self.willAppearHandler(animated);
}

@end

@interface BNDynamicViewController () <UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching, UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) BNDynamicSegmentBar *segmentBar;
@property (nonatomic, strong) UIView *videoColumnView;
@property (nonatomic, strong) BNDynamicColumnHeaderView *videoHeader;
@property (nonatomic, strong) BNVideoGridLayout *videoLayout;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UIRefreshControl *videoRefreshControl;
@property (nonatomic, weak) BNLoadMoreFooter *collectionFooter;
@property (nonatomic, strong) UILabel *videoEmptyLabel;

@property (nonatomic, strong) UIView *columnDivider;

@property (nonatomic, strong) UIView *postColumnView;
@property (nonatomic, strong) BNPanelNavigationController *postPanelNav;
@property (nonatomic, strong) BNDynamicPostListHostViewController *postListHostVC;
@property (nonatomic, strong) BNDynamicColumnHeaderView *postHeader;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) BNLoadMoreFooter *footer;
@property (nonatomic, strong) UILabel *postEmptyLabel;

@property (nonatomic, strong) BNStateView *stateView;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *dualColumnConstraints;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *singleColumnConstraints;
@property (nonatomic, strong) NSLayoutConstraint *videoEmptyLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *videoEmptyTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *postEmptyLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *postEmptyTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *stateLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *stateTrailingConstraint;

@property (nonatomic, strong) NSMutableArray<BNDynamicItem *> *allItems;
@property (nonatomic, strong) NSMutableArray<BNVideo *> *videoItems;
@property (nonatomic, strong) NSMutableArray<BNDynamicItem *> *postItems;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *heightCache;
@property (nonatomic, strong) NSMutableDictionary<NSIndexPath *, id> *prefetchTokens;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *postPrefetchTokens;
@property (nonatomic, assign) NSInteger selectedTabIndex;
@property (nonatomic, assign) NSInteger tabTransitionGeneration;
@property (nonatomic, strong) UIPanGestureRecognizer *tabSwipePan;
@property (nonatomic, assign) BOOL singleColumn;
@property (nonatomic, assign) BOOL columnsLogicalVisible;
@property (nonatomic, assign) NSInteger autoBackfillRemaining;
@property (nonatomic, assign) BOOL hasMore;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL loadingMore;
@property (nonatomic, assign) BOOL footerRetry;
@property (nonatomic, assign) BOOL didLoad;
@property (nonatomic, assign) NSInteger generation;
@property (nonatomic, assign) BOOL wasLoggedIn;
@property (nonatomic, assign) CGFloat lastTableWidth;
@property (nonatomic, assign) CGFloat lastCollectionWidth;
@property (nonatomic, assign) BOOL showingErrorState;
@property (nonatomic, assign) BOOL hasAppliedTheme;
@property (nonatomic, assign) BOOL appliedThemeDark;
@property (nonatomic, assign) BOOL appliedHasBg;
@property (nonatomic, assign) BOOL themeDirty;
#if BN_AUTOMATION
@property (nonatomic, assign) BOOL didRunScrollPerf;
@property (nonatomic, strong, nullable) CADisplayLink *scrollPerfLink;
@property (nonatomic, weak, nullable) UIScrollView *scrollPerfTargetView;
@property (nonatomic, assign) CFTimeInterval scrollPerfStartTs;
@property (nonatomic, assign) CFTimeInterval scrollPerfPrevTs;
@property (nonatomic, assign) CGFloat scrollPerfOriginY;
@property (nonatomic, assign) CGFloat scrollPerfTargetDistance;
@property (nonatomic, assign) CGFloat scrollPerfVelocity;
@property (nonatomic, copy, nullable) NSString *scrollPerfModeName;
@property (nonatomic, strong, nullable) NSMutableArray<NSDictionary *> *scrollPerfPendingRuns;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *scrollPerfDeltasMs;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *scrollPerfWorkMs;
#endif
@end

@implementation BNDynamicViewController

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (!self) return nil;
    _allItems = [NSMutableArray array];
    _videoItems = [NSMutableArray array];
    _postItems = [NSMutableArray array];
    _heightCache = [NSMutableDictionary dictionary];
    _prefetchTokens = [NSMutableDictionary dictionary];
    _postPrefetchTokens = [NSMutableDictionary dictionary];
    _columnsLogicalVisible = YES;
    _hasMore = YES;
    _autoBackfillRemaining = 3;
    self.title = @"动态";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];

    _segmentBar = [BNDynamicSegmentBar new];
    _segmentBar.hidden = YES;
    __weak typeof(self) weakSelf = self;
    _segmentBar.selectionHandler = ^(NSInteger index) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self switchSingleColumnTabToIndex:index animated:YES];
    };
    [self.view addSubview:_segmentBar];

    _tabSwipePan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleTabSwipePan:)];
    _tabSwipePan.maximumNumberOfTouches = 1;
    _tabSwipePan.cancelsTouchesInView = YES;
    _tabSwipePan.delegate = self;
    [self.view addGestureRecognizer:_tabSwipePan];

    _videoColumnView = [UIView new];
    _videoColumnView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_videoColumnView];

    _videoHeader = [[BNDynamicColumnHeaderView alloc] initWithTitle:@"视频" leadingInset:BNLayoutEdgeWide trailingInset:BNSpace16];
    [_videoColumnView addSubview:_videoHeader];

    _videoLayout = [BNVideoGridLayout new];
    _videoLayout.targetColumnWidth = 200;
    _videoLayout.gap = BNLayoutGridGap;
    _videoLayout.lineGap = BNLayoutGridLineGap;
    _videoLayout.minColumns = 1;
    _videoLayout.sectionInset = UIEdgeInsetsMake(BNSpace8, BNLayoutEdgeWide, BNSpace32, BNSpace16);
    _collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:_videoLayout];
    _collectionView.translatesAutoresizingMaskIntoConstraints = NO;
    _collectionView.backgroundColor = UIColor.clearColor;
    _collectionView.alwaysBounceVertical = YES;
    _collectionView.alwaysBounceHorizontal = NO;
    _collectionView.showsHorizontalScrollIndicator = NO;
    _collectionView.dataSource = self;
    _collectionView.delegate = self;
    _collectionView.prefetchDataSource = self;
    [_collectionView registerClass:BNVideoCardCell.class forCellWithReuseIdentifier:@"video"];
    [_collectionView registerClass:BNLoadMoreFooter.class
        forSupplementaryViewOfKind:UICollectionElementKindSectionFooter
               withReuseIdentifier:@"footer"];
    [_videoColumnView addSubview:_collectionView];

    _videoRefreshControl = [[UIRefreshControl alloc] init];
    [_videoRefreshControl addTarget:self action:@selector(pulledToRefresh) forControlEvents:UIControlEventValueChanged];
    _collectionView.refreshControl = _videoRefreshControl;

    _videoEmptyLabel = [UILabel new];
    _videoEmptyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _videoEmptyLabel.text = @"已加载动态中暂无投稿视频";
    _videoEmptyLabel.textAlignment = NSTextAlignmentCenter;
    _videoEmptyLabel.numberOfLines = 0;
    _videoEmptyLabel.hidden = YES;
    [_videoColumnView addSubview:_videoEmptyLabel];

    _columnDivider = [UIView new];
    _columnDivider.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_columnDivider];

    _postColumnView = [UIView new];
    _postColumnView.translatesAutoresizingMaskIntoConstraints = NO;
    _postColumnView.clipsToBounds = YES;
    [self.view addSubview:_postColumnView];

    _postListHostVC = [BNDynamicPostListHostViewController new];
    UIView *postHostView = _postListHostVC.view;

    _postHeader = [[BNDynamicColumnHeaderView alloc] initWithTitle:@"动态" leadingInset:BNSpace16 trailingInset:BNLayoutEdgeWide];
    [postHostView addSubview:_postHeader];

    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _tableView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableView.backgroundColor = UIColor.clearColor;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.estimatedRowHeight = 0;
    _tableView.alwaysBounceVertical = YES;
    _tableView.alwaysBounceHorizontal = NO;
    _tableView.showsHorizontalScrollIndicator = NO;
    [_tableView registerClass:BNDynamicCell.class forCellReuseIdentifier:@"dynamic"];
    [postHostView addSubview:_tableView];

    _refreshControl = [[UIRefreshControl alloc] init];
    [_refreshControl addTarget:self action:@selector(pulledToRefresh) forControlEvents:UIControlEventValueChanged];
    _tableView.refreshControl = _refreshControl;

    _footer = [[BNLoadMoreFooter alloc] initWithFrame:CGRectMake(0, 0, 1, 56)];
    _footer.hidden = YES;
    _tableView.tableFooterView = _footer;
    _footer.retryHandler = ^{ [weakSelf loadMore]; };

    _postEmptyLabel = [UILabel new];
    _postEmptyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _postEmptyLabel.text = @"已加载动态中暂无图文或转发";
    _postEmptyLabel.textAlignment = NSTextAlignmentCenter;
    _postEmptyLabel.numberOfLines = 0;
    _postEmptyLabel.hidden = YES;
    [postHostView addSubview:_postEmptyLabel];

    _postPanelNav = [[BNPanelNavigationController alloc] initWithRootViewController:_postListHostVC];
    _postPanelNav.fullWidthInteractivePopEnabled = YES;
    _postPanelNav.panelBackgroundColor = nil;
    _postListHostVC.willAppearHandler = ^(BOOL animated) {
        (void)animated;
        [weakSelf syncPostPanelAppearance];
    };
    _postPanelNav.stackDidChangeHandler = ^{
        [weakSelf syncPostPanelAppearance];
    };
    [self addChildViewController:_postPanelNav];
    _postPanelNav.view.translatesAutoresizingMaskIntoConstraints = NO;
    [_postColumnView addSubview:_postPanelNav.view];
    [_postPanelNav didMoveToParentViewController:self];

    _stateView = [BNStateView new];
    _stateView.hidden = YES;
    _stateView.retryHandler = ^{ [weakSelf retryTapped]; };
    [self.view addSubview:_stateView];

    _videoEmptyLeadingConstraint = [_videoEmptyLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_videoColumnView.leadingAnchor constant:20];
    _videoEmptyTrailingConstraint = [_videoEmptyLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_videoColumnView.trailingAnchor constant:-20];
    _postEmptyLeadingConstraint = [_postEmptyLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:postHostView.leadingAnchor constant:20];
    _postEmptyTrailingConstraint = [_postEmptyLabel.trailingAnchor constraintLessThanOrEqualToAnchor:postHostView.trailingAnchor constant:-20];
    _stateLeadingConstraint = [_stateView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:20];
    _stateTrailingConstraint = [_stateView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-20];

    [NSLayoutConstraint activateConstraints:@[
        [_segmentBar.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_segmentBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_segmentBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_segmentBar.heightAnchor constraintEqualToConstant:42],

        [_videoHeader.leadingAnchor constraintEqualToAnchor:_videoColumnView.leadingAnchor],
        [_videoHeader.trailingAnchor constraintEqualToAnchor:_videoColumnView.trailingAnchor],
        [_videoHeader.heightAnchor constraintEqualToConstant:32],
        [_collectionView.leadingAnchor constraintEqualToAnchor:_videoColumnView.leadingAnchor],
        [_collectionView.trailingAnchor constraintEqualToAnchor:_videoColumnView.trailingAnchor],
        [_collectionView.bottomAnchor constraintEqualToAnchor:_videoColumnView.bottomAnchor],

        [_videoEmptyLabel.centerXAnchor constraintEqualToAnchor:_collectionView.centerXAnchor],
        [_videoEmptyLabel.centerYAnchor constraintEqualToAnchor:_collectionView.centerYAnchor],
        _videoEmptyLeadingConstraint,
        _videoEmptyTrailingConstraint,

        [_postPanelNav.view.topAnchor constraintEqualToAnchor:_postColumnView.topAnchor],
        [_postPanelNav.view.leadingAnchor constraintEqualToAnchor:_postColumnView.leadingAnchor],
        [_postPanelNav.view.trailingAnchor constraintEqualToAnchor:_postColumnView.trailingAnchor],
        [_postPanelNav.view.bottomAnchor constraintEqualToAnchor:_postColumnView.bottomAnchor],

        [_postHeader.leadingAnchor constraintEqualToAnchor:postHostView.leadingAnchor],
        [_postHeader.trailingAnchor constraintEqualToAnchor:postHostView.trailingAnchor],
        [_postHeader.heightAnchor constraintEqualToConstant:32],
        [_tableView.leadingAnchor constraintEqualToAnchor:postHostView.leadingAnchor],
        [_tableView.trailingAnchor constraintEqualToAnchor:postHostView.trailingAnchor],
        [_tableView.bottomAnchor constraintEqualToAnchor:postHostView.bottomAnchor],

        [_postEmptyLabel.centerXAnchor constraintEqualToAnchor:_tableView.centerXAnchor],
        [_postEmptyLabel.centerYAnchor constraintEqualToAnchor:_tableView.centerYAnchor],
        _postEmptyLeadingConstraint,
        _postEmptyTrailingConstraint,

        [_stateView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_stateView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [_stateView.widthAnchor constraintLessThanOrEqualToConstant:460],
        _stateLeadingConstraint,
        _stateTrailingConstraint,
    ]];

    _dualColumnConstraints = @[
        [_videoColumnView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_videoColumnView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_videoColumnView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_videoColumnView.widthAnchor constraintEqualToAnchor:self.view.widthAnchor multiplier:0.52],

        [_videoHeader.topAnchor constraintEqualToAnchor:_videoColumnView.topAnchor constant:BNSpace16],
        [_collectionView.topAnchor constraintEqualToAnchor:_videoHeader.bottomAnchor constant:BNSpace4],

        [_columnDivider.leadingAnchor constraintEqualToAnchor:_videoColumnView.trailingAnchor],
        [_columnDivider.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:BNSpace16],
        [_columnDivider.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-BNSpace16],
        [_columnDivider.widthAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],

        [_postColumnView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_postColumnView.leadingAnchor constraintEqualToAnchor:_columnDivider.trailingAnchor],
        [_postColumnView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_postColumnView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_postHeader.topAnchor constraintEqualToAnchor:postHostView.topAnchor constant:BNSpace16],
        [_tableView.topAnchor constraintEqualToAnchor:_postHeader.bottomAnchor constant:BNSpace4],
    ];

    _singleColumnConstraints = @[
        [_videoColumnView.topAnchor constraintEqualToAnchor:_segmentBar.bottomAnchor],
        [_videoColumnView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_videoColumnView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_videoColumnView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_videoHeader.topAnchor constraintEqualToAnchor:_videoColumnView.topAnchor],
        [_collectionView.topAnchor constraintEqualToAnchor:_videoColumnView.topAnchor],

        [_postColumnView.topAnchor constraintEqualToAnchor:_segmentBar.bottomAnchor],
        [_postColumnView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_postColumnView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_postColumnView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_postHeader.topAnchor constraintEqualToAnchor:postHostView.topAnchor],
        [_tableView.topAnchor constraintEqualToAnchor:postHostView.topAnchor],
    ];

    [self updateResponsiveLayoutForSize:self.view.bounds.size];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNBackgroundDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountChanged:) name:BNAccountDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(popularIndexUpdated:) name:BNPopularIndexDidUpdateNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(networkReachabilityDidChange:) name:BNNetworkReachabilityDidChangeNotification object:nil];
    self.wasLoggedIn = [BNAccountSession sharedSession].loggedIn;
    [self applyTheme];
}

- (void)invalidateVideoLayoutIfWidthChanged {
    CGFloat colWidth = CGRectGetWidth(self.collectionView.bounds);
    if (colWidth > 0.5 && fabs(colWidth - self.lastCollectionWidth) > 0.5) {
        self.lastCollectionWidth = colWidth;
        [self.videoLayout invalidateLayout];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateResponsiveLayoutForSize:self.view.bounds.size];
    [self invalidateVideoLayoutIfWidthChanged];
    CGFloat w = CGRectGetWidth(self.tableView.bounds);
    if (w > 0 && fabs(w - self.lastTableWidth) > 0.5) {
        self.lastTableWidth = w;
        [self.heightCache removeAllObjects];
        if (self.postItems.count > 0) [self.tableView reloadData];
    }
    BNUpdateTableFooter(self.tableView, self.footer, self.footer && !self.footer.hidden);
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    __weak typeof(self) weakSelf = self;
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self updateResponsiveLayoutForSize:size];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self updateResponsiveLayoutForSize:self.view.bounds.size];
        [self invalidateVideoLayoutIfWidthChanged];
    }];
}

- (void)updateResponsiveLayoutForSize:(CGSize)size {
    if (size.width <= 0 || size.height <= 0) return;
    BOOL nextSingle = (size.height > size.width) || (size.width < 760.0);
    CGFloat sideMargin = BNDynamicSideMargin(size.width, !nextSingle);

    self.videoEmptyLeadingConstraint.constant = sideMargin;
    self.videoEmptyTrailingConstraint.constant = -sideMargin;
    self.postEmptyLeadingConstraint.constant = sideMargin;
    self.postEmptyTrailingConstraint.constant = -sideMargin;
    self.stateLeadingConstraint.constant = sideMargin;
    self.stateTrailingConstraint.constant = -sideMargin;

    UIEdgeInsets nextInset = nextSingle
        ? UIEdgeInsetsMake(BNSpace12, sideMargin, BNSpace32, sideMargin)
        : UIEdgeInsetsMake(BNSpace8, BNLayoutEdgeWide, BNSpace32, BNSpace16);
    BOOL insetChanged = !UIEdgeInsetsEqualToEdgeInsets(self.videoLayout.sectionInset, nextInset);
    if (insetChanged) {
        self.videoLayout.sectionInset = nextInset;
        [self.videoLayout invalidateLayout];
    }

    BOOL needsConstraintSwap = (nextSingle != self.singleColumn) ||
        (!self.dualColumnConstraints.firstObject.active && !self.singleColumnConstraints.firstObject.active);
    if (needsConstraintSwap) {
        self.singleColumn = nextSingle;
        self.tabTransitionGeneration += 1;
        self.videoColumnView.transform = CGAffineTransformIdentity;
        self.videoColumnView.alpha = 1.0;
        self.postColumnView.transform = CGAffineTransformIdentity;
        self.postColumnView.alpha = 1.0;
        [NSLayoutConstraint deactivateConstraints:nextSingle ? self.dualColumnConstraints : self.singleColumnConstraints];
        [NSLayoutConstraint activateConstraints:nextSingle ? self.singleColumnConstraints : self.dualColumnConstraints];
        self.segmentBar.hidden = !nextSingle;
        self.videoHeader.hidden = nextSingle;
        self.postHeader.hidden = nextSingle;
        [self applyActiveColumnVisibility];
        [self.heightCache removeAllObjects];
        if (self.postItems.count > 0) [self.tableView reloadData];
    }
}

- (void)viewDidAppearHook {
    if (![BNAutomationAction(@"BN_DYNAMIC_SCROLL") isEqualToString:@"bottom"]) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        for (UIScrollView *scrollView in @[self.collectionView, self.tableView]) {
            [scrollView layoutIfNeeded];
            CGFloat bottom = MAX(0, scrollView.contentSize.height - CGRectGetHeight(scrollView.bounds));
            [scrollView setContentOffset:CGPointMake(0, bottom) animated:NO];
        }
    });
}

- (void)cancelAllPrefetches {
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (id token in self.prefetchTokens.allValues) {
        [loader cancelImageLoad:token];
    }
    [self.prefetchTokens removeAllObjects];
    for (id token in self.postPrefetchTokens.allValues) {
        [loader cancelImageLoad:token];
    }
    [self.postPrefetchTokens removeAllObjects];
}

- (void)dealloc {
#if BN_AUTOMATION
    [self.scrollPerfLink invalidate];
    self.scrollPerfLink = nil;
#endif
    [self closeAllInlineDetails];
    [self cancelAllPrefetches];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.didLoad && !self.loading) [self loadFirstPage];
    [self viewDidAppearHook];
#if BN_AUTOMATION
    [self triggerScrollPerfSuiteIfReadyWithDelay:2.2];
#endif
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self cancelAllPrefetches];
#if BN_AUTOMATION
    [self.scrollPerfLink invalidate];
    self.scrollPerfLink = nil;
#endif
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.themeDirty) {
        self.themeDirty = NO;
        [self applyTheme];
    }
    BOOL loggedIn = [BNAccountSession sharedSession].loggedIn;
    if (loggedIn != self.wasLoggedIn) {
        self.wasLoggedIn = loggedIn;
        [self loadFirstPage];
    }
}

- (void)themeChanged:(NSNotification *)note {
    (void)note;
    if (!self.isViewLoaded || self.view.window == nil) {
        self.themeDirty = YES;
        return;
    }
    [self applyTheme];
}

- (void)accountChanged:(NSNotification *)note {
    BOOL loggedIn = [BNAccountSession sharedSession].loggedIn;
    if (!loggedIn && self.didLoad) {
        self.didLoad = NO;
        [self closeAllInlineDetails];
        [self cancelAllPrefetches];
        [self.allItems removeAllObjects];
        [self.videoItems removeAllObjects];
        [self.postItems removeAllObjects];
        [self.heightCache removeAllObjects];
        [self.collectionView reloadData];
        [self.tableView reloadData];
        [self showLoginState];
    }
}

- (void)syncPostPanelAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL hasBg = [BNBackgroundManager sharedManager].hasActiveBackground;
    BOOL solidOpaque = !hasBg;
    UIColor *bg = hasBg ? UIColor.clearColor : [theme color:BNColorRoleBackground];
    if (self.postPanelNav.isViewLoaded) {
        self.postPanelNav.view.opaque = solidOpaque;
        self.postPanelNav.view.backgroundColor = bg;
    }
    if (self.postListHostVC.isViewLoaded) {
        self.postListHostVC.view.opaque = solidOpaque;
        self.postListHostVC.view.backgroundColor = bg;
    }
    if (self.postPanelNav.viewControllers.count <= 1) {
        self.tableView.hidden = NO;
        [self applyActiveColumnVisibility];
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BOOL isDark = theme.isDark;
    BOOL hasBg = [BNBackgroundManager sharedManager].hasActiveBackground;
    if (self.hasAppliedTheme &&
        self.appliedThemeDark == isDark &&
        self.appliedHasBg == hasBg &&
        !self.themeDirty) {
        return;
    }
    self.hasAppliedTheme = YES;
    self.appliedThemeDark = isDark;
    self.appliedHasBg = hasBg;
    self.themeDirty = NO;
    UIColor *bg = hasBg ? UIColor.clearColor : [theme color:BNColorRoleBackground];
    BOOL solidOpaque = !hasBg;
    self.view.opaque = solidOpaque;
    self.view.backgroundColor = bg;
    [self.postPanelNav applyTheme];
    [self syncPostPanelAppearance];
    self.columnDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    self.collectionView.opaque = solidOpaque;
    self.collectionView.backgroundColor = bg;
    self.tableView.opaque = solidOpaque;
    self.tableView.backgroundColor = bg;
    self.videoRefreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    self.refreshControl.tintColor = [theme color:BNColorRoleTextTertiary];
    UIScrollViewIndicatorStyle indStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    self.collectionView.indicatorStyle = indStyle;
    self.tableView.indicatorStyle = indStyle;
    self.videoEmptyLabel.font = [theme font:BNTextRoleMeta];
    self.videoEmptyLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.postEmptyLabel.font = [theme font:BNTextRoleMeta];
    self.postEmptyLabel.textColor = [theme color:BNColorRoleTextTertiary];
    [self.segmentBar applyTheme];
    [self.videoHeader applyTheme];
    [self.postHeader applyTheme];
    [self.stateView applyTheme];
    [self.footer applyTheme];
    [self.collectionFooter applyTheme];
    for (UIView *sub in self.collectionView.subviews) {
        if (sub.hidden) continue;
        if ([sub isKindOfClass:[BNVideoCardCell class]]) [(BNVideoCardCell *)sub applyTheme];
    }
    for (UITableViewCell *cell in self.tableView.visibleCells) {
        if ([cell respondsToSelector:@selector(applyTheme)]) [(id)cell applyTheme];
    }
}

- (void)switchSingleColumnTabToIndex:(NSInteger)nextIndex animated:(BOOL)animated {
    if (!self.singleColumn || nextIndex < 0 || nextIndex > 1) return;
    if (nextIndex == self.selectedTabIndex) {
        [self.segmentBar setSelectedIndex:nextIndex animated:animated];
        [self applyActiveColumnVisibility];
        return;
    }
    NSInteger prevIndex = self.selectedTabIndex;
    self.selectedTabIndex = nextIndex;
    [self.segmentBar setSelectedIndex:nextIndex animated:animated];
    [self updateEmptyOrBackfillIfNeeded];

    if (!animated || !self.columnsLogicalVisible || [BNTheme sharedTheme].reduceMotion || !self.view.window) {
        self.tabTransitionGeneration += 1;
        self.videoColumnView.transform = CGAffineTransformIdentity;
        self.videoColumnView.alpha = 1.0;
        self.postColumnView.transform = CGAffineTransformIdentity;
        self.postColumnView.alpha = 1.0;
        [self applyActiveColumnVisibility];
        return;
    }

    self.tabTransitionGeneration += 1;
    NSInteger gen = self.tabTransitionGeneration;
    UIView *incoming = (nextIndex == 0) ? self.videoColumnView : self.postColumnView;
    UIView *outgoing = (prevIndex == 0) ? self.videoColumnView : self.postColumnView;
    BOOL forward = (nextIndex > prevIndex);
    CGFloat shift = MIN(88.0, MAX(40.0, CGRectGetWidth(self.view.bounds) * 0.16));

    self.columnDivider.hidden = YES;
    outgoing.hidden = NO;
    outgoing.alpha = 1.0;
    outgoing.transform = CGAffineTransformIdentity;
    incoming.hidden = NO;
    incoming.alpha = 0.0;
    incoming.transform = CGAffineTransformMakeTranslation(forward ? shift : -shift, 0);

    [UIView animateWithDuration:BNMotionPage
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        incoming.alpha = 1.0;
        incoming.transform = CGAffineTransformIdentity;
        outgoing.alpha = 0.0;
        outgoing.transform = CGAffineTransformMakeTranslation(forward ? -shift * 0.65 : shift * 0.65, 0);
    } completion:^(BOOL finished) {
        (void)finished;
        if (gen != self.tabTransitionGeneration) return;
        outgoing.transform = CGAffineTransformIdentity;
        outgoing.alpha = 1.0;
        incoming.transform = CGAffineTransformIdentity;
        incoming.alpha = 1.0;
        [self applyActiveColumnVisibility];
    }];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer == self.tabSwipePan) {
        if (!self.singleColumn ||
            !self.columnsLogicalVisible ||
            self.postPanelNav.viewControllers.count > 1 ||
            self.postPanelNav.animatingTransition) {
            return NO;
        }
        CGPoint v = [self.tabSwipePan velocityInView:self.view];
        return fabs(v.x) > fabs(v.y) * 1.25 && fabs(v.x) > 30.0;
    }
    return YES;
}

- (void)handleTabSwipePan:(UIPanGestureRecognizer *)gesture {
    if (!self.singleColumn ||
        !self.columnsLogicalVisible ||
        self.postPanelNav.viewControllers.count > 1 ||
        self.postPanelNav.animatingTransition) {
        return;
    }
    if (gesture.state == UIGestureRecognizerStateEnded) {
        CGFloat dx = [gesture translationInView:self.view].x;
        CGFloat vx = [gesture velocityInView:self.view].x;
        if ((dx <= -36.0 || vx <= -280.0) && self.selectedTabIndex == 0) {
            [self switchSingleColumnTabToIndex:1 animated:YES];
        } else if ((dx >= 36.0 || vx >= 280.0) && self.selectedTabIndex == 1) {
            [self switchSingleColumnTabToIndex:0 animated:YES];
        }
    }
}

- (void)applyActiveColumnVisibility {
    if (!self.columnsLogicalVisible) {
        self.videoColumnView.hidden = YES;
        self.columnDivider.hidden = YES;
        self.postColumnView.hidden = YES;
        return;
    }
    if (self.singleColumn) {
        self.columnDivider.hidden = YES;
        self.videoColumnView.hidden = (self.selectedTabIndex != 0);
        self.postColumnView.hidden = (self.selectedTabIndex != 1);
    } else {
        self.columnDivider.hidden = NO;
        self.videoColumnView.hidden = NO;
        self.postColumnView.hidden = NO;
    }
}

- (void)setColumnsVisible:(BOOL)visible {
    self.columnsLogicalVisible = visible;
    [self applyActiveColumnVisibility];
}

- (void)popularIndexUpdated:(NSNotification *)note {
    if (!self.videoItems.count) return;
    NSMutableArray<NSNumber *> *before = [NSMutableArray arrayWithCapacity:self.videoItems.count];
    for (BNVideo *video in self.videoItems) {
        [before addObject:@(video.isPopular)];
    }
    [[BNBiliClient sharedClient] annotatePopularVideos:self.videoItems];
    for (NSIndexPath *indexPath in [self.collectionView indexPathsForVisibleItems]) {
        if (indexPath.item < 0 || indexPath.item >= (NSInteger)self.videoItems.count) continue;
        BNVideo *video = self.videoItems[indexPath.item];
        if (![before[indexPath.item] boolValue] && video.isPopular) {
            BNVideoCardCell *cell = (BNVideoCardCell *)[self.collectionView cellForItemAtIndexPath:indexPath];
            if ([cell isKindOfClass:[BNVideoCardCell class]]) {
                cell.cardStyle = BNVideoCardStyleDynamic;
                cell.showsAuthorAvatar = YES;
                [cell configureWithVideo:video];
                [cell applyTheme];
            }
        }
    }
}

- (void)rebuildFilteredItems {
    [self.videoItems removeAllObjects];
    [self.postItems removeAllObjects];
    for (BNDynamicItem *item in self.allItems) {
        if (item.kind == BNDynamicKindVideo && item.video) {
            if (!item.video.author.length && item.author.length) {
                item.video.author = item.author;
            }
            if (!item.video.authorAvatar.length && item.avatar.length) {
                item.video.authorAvatar = item.avatar;
            }
            if (!item.video.publishTimeText.length && item.timeText.length) {
                item.video.publishTimeText = item.timeText;
            }
            [self.videoItems addObject:item.video];
        } else {
            [self.postItems addObject:item];
        }
    }
    [[BNBiliClient sharedClient] annotatePopularVideos:self.videoItems];
}

- (void)updateEmptyOrBackfillIfNeeded {
    if (![BNAccountSession sharedSession].loggedIn) return;
    if (self.allItems.count == 0) {
        if (!self.loading && !self.hasMore) {
            [self showEmpty];
        }
        return;
    }
    if (self.videoItems.count == 0 && self.postItems.count == 0) {
        if (!self.loading && !self.loadingMore && !self.hasMore) {
            [self showEmpty];
        }
        return;
    }
    self.showingErrorState = NO;
    self.stateView.hidden = YES;
    [self setColumnsVisible:YES];
    BOOL canShowColumnEmpty = !self.loading && !self.loadingMore && (!self.hasMore || self.autoBackfillRemaining <= 0);
    self.videoEmptyLabel.hidden = !(canShowColumnEmpty && self.videoItems.count == 0);
    self.postEmptyLabel.hidden = !(canShowColumnEmpty && self.postItems.count == 0);

    if (self.hasMore && !self.loading && !self.loadingMore && self.autoBackfillRemaining > 0 &&
        (self.videoItems.count < 6 || self.postItems.count < 4)) {
        self.autoBackfillRemaining -= 1;
        [self loadMore];
    }
}

- (void)scrollToTop {
    if (self.singleColumn) {
        UIScrollView *active = (self.selectedTabIndex == 0) ? (UIScrollView *)self.collectionView : self.tableView;
        [active setContentOffset:CGPointMake(0, -active.contentInset.top) animated:YES];
        return;
    }
    [self.collectionView setContentOffset:CGPointMake(0, -self.collectionView.contentInset.top) animated:YES];
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.contentInset.top) animated:YES];
}

- (void)pulledToRefresh {
    if (self.loading) {
        [self.videoRefreshControl endRefreshing];
        [self.refreshControl endRefreshing];
        return;
    }
    [self loadFirstPage];
}

- (void)loadFirstPage {
    if (self.loading) return;
    if (![BNAccountSession sharedSession].loggedIn) {
        [self showLoginState];
        return;
    }
    self.generation += 1;
    NSInteger generation = self.generation;
    self.loading = YES;
    self.loadingMore = NO;
    self.footerRetry = NO;
    self.hasMore = YES;
    self.autoBackfillRemaining = 3;
    self.showingErrorState = NO;
    self.stateView.hidden = YES;
    self.videoEmptyLabel.hidden = YES;
    self.postEmptyLabel.hidden = YES;
    [self setColumnsVisible:YES];
    [self cancelAllPrefetches];
    [self.allItems removeAllObjects];
    [self.videoItems removeAllObjects];
    [self.postItems removeAllObjects];
    [self.heightCache removeAllObjects];
    [self.collectionView reloadData];
    [self.tableView reloadData];
    [self updateFooter];
    [[BNBiliClient sharedClient] resetDynamicFeed];
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] loadNextDynamicPageWithCompletion:^(BNDynamicPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.generation) return;
        self.loading = NO;
        [self.videoRefreshControl endRefreshing];
        [self.refreshControl endRefreshing];
        if (error || !page) {
            if (self.allItems.count == 0) {
                [self showError:error.localizedDescription];
            } else {
                BNShowToast(error.localizedDescription ?: @"刷新失败", YES);
            }
            [self updateFooter];
            BNTrace(@"dynamic first_error message=%@", error.localizedDescription ?: @"");
            return;
        }
        self.didLoad = YES;
        [self.allItems addObjectsFromArray:page.items];
        [self rebuildFilteredItems];
        self.hasMore = page.hasMore;
        [self.collectionView reloadData];
        [self.tableView reloadData];
        [self updateFooter];
        [self updateEmptyOrBackfillIfNeeded];
        BNTrace(@"dynamic page videos=%lu posts=%lu more=%d",
                (unsigned long)self.videoItems.count,
                (unsigned long)self.postItems.count,
                self.hasMore);
        if (self.videoItems.count > 0) {
            NSInteger dmOk = 0, timeOk = 0, popOk = 0;
            for (BNVideo *video in self.videoItems) {
                if (video.hasDanmakuCount) dmOk += 1;
                if (BNFormatPublishTime(video.publishedAt, video.publishTimeText).length > 0) timeOk += 1;
                if (video.isPopular) popOk += 1;
            }
            BNTrace(@"dynamic video_badges n=%lu dm=%ld time=%ld popular=%ld",
                    (unsigned long)self.videoItems.count, (long)dmOk, (long)timeOk, (long)popOk);
        }
        NSString *openFirst = BNAutomationAction(@"BN_DYNAMIC_OPEN_FIRST");
        if (openFirst.length > 0 && self.postItems.count > 0) {
            BNDynamicItem *targetPost = self.postItems.firstObject;
            if ([openFirst isEqualToString:@"image"]) {
                for (BNDynamicItem *candidate in self.postItems) {
                    if (candidate.images.count > 0) {
                        targetPost = candidate;
                        break;
                    }
                }
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) innerSelf = weakSelf;
                if (!innerSelf) return;
                [innerSelf openDynamicDetail:targetPost];
                if ([BNAutomationAction(@"BN_DYNAMIC_AUTO_CLOSE") isEqualToString:@"1"]) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [innerSelf popInlineDynamicDetailAnimated:YES];
                    });
                }
            });
        }
#if BN_AUTOMATION
        [self triggerScrollPerfSuiteIfReadyWithDelay:2.2];
#endif
    }];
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
    if (self.didRunScrollPerf || !self.didLoad) return;
    if (![BNAutomationValue(@"BN_SCROLL_PERF") isEqualToString:@"suite"]) return;
    if (BNAutomationValue(@"BN_OPEN_BVID").length > 0) return;
    NSString *autoSection = BNAutomationValue(@"BN_AUTO_SECTION");
    if (autoSection.length > 0 && ![autoSection isEqualToString:@"dynamic"]) return;
    if (self.postItems.count == 0 && self.videoItems.count == 0) return;
    if (self.loading || self.loadingMore) return;

    self.didRunScrollPerf = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.view.window || ![self isActiveTopHost]) return;
        if (self.loading || self.loadingMore) {
            self.didRunScrollPerf = NO;
            [self triggerScrollPerfSuiteIfReadyWithDelay:1.0];
            return;
        }
        NSString *feedSpec = [BNAutomationValue(@"BN_DYNAMIC_FEED").lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSArray<NSString *> *modes = [self resolvedScrollPerfModes];
        NSMutableArray<NSDictionary *> *runs = [NSMutableArray array];
        if ([feedSpec isEqualToString:@"both"] || [feedSpec isEqualToString:@"all"]) {
            for (NSString *m in modes) {
                [runs addObject:@{@"feed": @"post", @"mode": m}];
            }
            for (NSString *m in modes) {
                [runs addObject:@{@"feed": @"video", @"mode": m}];
            }
        } else if ([feedSpec isEqualToString:@"video"]) {
            for (NSString *m in modes) {
                [runs addObject:@{@"feed": @"video", @"mode": m}];
            }
        } else if ([feedSpec isEqualToString:@"post"]) {
            for (NSString *m in modes) {
                [runs addObject:@{@"feed": @"post", @"mode": m}];
            }
        } else {
            NSString *defaultFeed = (self.postItems.count > 0) ? @"post" : @"video";
            if (self.singleColumn && self.selectedTabIndex == 0 && self.videoItems.count > 0) {
                defaultFeed = @"video";
            }
            for (NSString *m in modes) {
                [runs addObject:@{@"feed": defaultFeed, @"mode": m}];
            }
        }
        self.scrollPerfPendingRuns = runs;
        [self startNextScrollPerfRun];
    });
}

- (void)startNextScrollPerfRun {
    if (!self.view.window || ![self isActiveTopHost] || self.scrollPerfLink || self.scrollPerfPendingRuns.count == 0) return;
    NSDictionary *run = self.scrollPerfPendingRuns.firstObject;
    [self.scrollPerfPendingRuns removeObjectAtIndex:0];
    NSString *feed = run[@"feed"];
    NSString *modeName = run[@"mode"];

    BOOL wantVideo = [feed isEqualToString:@"video"];
    if (self.singleColumn) {
        NSInteger targetIdx = wantVideo ? 0 : 1;
        if (self.selectedTabIndex != targetIdx) {
            [self switchSingleColumnTabToIndex:targetIdx animated:NO];
            [self.view layoutIfNeeded];
        }
    }
    UIScrollView *target = wantVideo ? (UIScrollView *)self.collectionView : (UIScrollView *)self.tableView;
    [target layoutIfNeeded];
    CGFloat originY = -target.contentInset.top;
    [target setContentOffset:CGPointMake(0.0, originY) animated:NO];
    CGFloat bottomOffsetY = MAX(originY, target.contentSize.height + target.contentInset.bottom - CGRectGetHeight(target.bounds));
    CGFloat distance = MIN(1800.0, MAX(0.0, bottomOffsetY - originY));
    if (distance < 60.0) {
        // If default post feed wasn't tall enough and video feed exists in dual-column, fall back cleanly.
        if (!wantVideo && !self.singleColumn && self.videoItems.count > 0 && ![BNAutomationValue(@"BN_DYNAMIC_FEED") length]) {
            UIScrollView *fallback = self.collectionView;
            [fallback layoutIfNeeded];
            CGFloat fOriginY = -fallback.contentInset.top;
            CGFloat fBottom = MAX(fOriginY, fallback.contentSize.height + fallback.contentInset.bottom - CGRectGetHeight(fallback.bounds));
            CGFloat fDist = MIN(1800.0, MAX(0.0, fBottom - fOriginY));
            if (fDist >= 60.0) {
                target = fallback;
                originY = fOriginY;
                distance = fDist;
            }
        }
    }
    if (distance < 60.0) {
        BNTrace(@"perf_skip page=dynamic mode=%@ feed=%@ max_offset=%.1f",
                modeName, feed, bottomOffsetY - originY);
        if (self.scrollPerfPendingRuns.count > 0) {
            [self startNextScrollPerfRun];
        }
        return;
    }

    self.scrollPerfTargetView = target;
    self.scrollPerfModeName = modeName;
    self.scrollPerfVelocity = [BNDynamicViewController velocityForScrollPerfMode:modeName];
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
    UIScrollView *target = self.scrollPerfTargetView;
    if (!target) {
        [link invalidate];
        self.scrollPerfLink = nil;
        return;
    }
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
        [target setContentOffset:CGPointMake(0.0, self.scrollPerfOriginY) animated:NO];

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

        BNTrace(@"perf_result page=dynamic mode=%@ frames=%lu fps=%.1f avg_ms=%.2f p95_ms=%.2f max_ms=%.2f work_avg=%.2f work_max=%.2f gt10=%ld gt16=%ld",
                self.scrollPerfModeName ?: @"slow",
                (unsigned long)n, fps, avgMs, p95Ms, maxMs, workAvg, workMax, (long)gt10, (long)gt16);
        self.scrollPerfDeltasMs = nil;
        self.scrollPerfWorkMs = nil;
        self.scrollPerfTargetView = nil;

        if (self.scrollPerfPendingRuns.count > 0) {
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf startNextScrollPerfRun];
            });
        }
        return;
    }

    CFTimeInterval t0 = CACurrentMediaTime();
    CGFloat maxOffsetY = MAX(self.scrollPerfOriginY, target.contentSize.height + target.contentInset.bottom - CGRectGetHeight(target.bounds));
    CGFloat offsetY = MIN(maxOffsetY, self.scrollPerfOriginY + traveled);
    [target setContentOffset:CGPointMake(0.0, offsetY) animated:NO];
    double workMs = (CACurrentMediaTime() - t0) * 1000.0;
    [self.scrollPerfWorkMs addObject:@(workMs)];
}
#endif

- (void)loadMore {
    if (self.loading || self.loadingMore || !self.hasMore || self.allItems.count == 0) return;
    self.loadingMore = YES;
    self.footerRetry = NO;
    [self updateFooter];
    NSInteger generation = self.generation;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] loadNextDynamicPageWithCompletion:^(BNDynamicPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.generation) return;
        self.loadingMore = NO;
        if (error || !page) {
            self.footerRetry = YES;
            [self updateFooter];
            BNShowToast(error.localizedDescription ?: @"动态加载失败", YES);
            return;
        }
        NSMutableSet *seen = [NSMutableSet set];
        for (BNDynamicItem *item in self.allItems) if (item.itemId.length) [seen addObject:item.itemId];
        NSInteger prevVideoCount = (NSInteger)self.videoItems.count;
        NSInteger prevPostCount = (NSInteger)self.postItems.count;
        NSMutableArray<BNVideo *> *newVideos = [NSMutableArray array];
        NSMutableArray<BNDynamicItem *> *newPosts = [NSMutableArray array];
        NSInteger added = 0;
        for (BNDynamicItem *item in page.items) {
            if (item.itemId.length && [seen containsObject:item.itemId]) continue;
            [self.allItems addObject:item];
            added += 1;
            if (item.kind == BNDynamicKindVideo && item.video) {
                if (!item.video.author.length && item.author.length) {
                    item.video.author = item.author;
                }
                if (!item.video.authorAvatar.length && item.avatar.length) {
                    item.video.authorAvatar = item.avatar;
                }
                if (!item.video.publishTimeText.length && item.timeText.length) {
                    item.video.publishTimeText = item.timeText;
                }
                [newVideos addObject:item.video];
            } else {
                [newPosts addObject:item];
            }
        }
        self.hasMore = page.hasMore && added > 0;
        if (newVideos.count > 0) {
            [self.videoItems addObjectsFromArray:newVideos];
            if (self.collectionView.window && !self.videoColumnView.hidden && !self.collectionView.hidden &&
                [self.collectionView numberOfItemsInSection:0] == prevVideoCount && prevVideoCount > 0) {
                NSMutableArray<NSIndexPath *> *paths = [NSMutableArray arrayWithCapacity:newVideos.count];
                for (NSInteger i = 0; i < (NSInteger)newVideos.count; i++) {
                    [paths addObject:[NSIndexPath indexPathForItem:prevVideoCount + i inSection:0]];
                }
                @try {
                    [UIView performWithoutAnimation:^{
                        [self.collectionView insertItemsAtIndexPaths:paths];
                    }];
                } @catch (NSException *exception) {
                    [self.collectionView reloadData];
                }
            } else {
                [self.collectionView reloadData];
            }
        }
        if (newPosts.count > 0) {
            [self.postItems addObjectsFromArray:newPosts];
            if (self.tableView.window && !self.postColumnView.hidden && !self.tableView.hidden &&
                [self.tableView numberOfRowsInSection:0] == prevPostCount && prevPostCount > 0) {
                NSMutableArray<NSIndexPath *> *paths = [NSMutableArray arrayWithCapacity:newPosts.count];
                for (NSInteger i = 0; i < (NSInteger)newPosts.count; i++) {
                    [paths addObject:[NSIndexPath indexPathForRow:prevPostCount + i inSection:0]];
                }
                @try {
                    [UIView performWithoutAnimation:^{
                        [self.tableView insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
                    }];
                } @catch (NSException *exception) {
                    [self.tableView reloadData];
                }
            } else {
                [self.tableView reloadData];
            }
        }
        [self updateFooter];
        [self updateEmptyOrBackfillIfNeeded];
#if BN_AUTOMATION
        [self triggerScrollPerfSuiteIfReadyWithDelay:1.4];
#endif
    }];
}

- (void)retryTapped {
    if (![BNAccountSession sharedSession].loggedIn) {
        [self presentLogin];
        return;
    }
    [self loadFirstPage];
}

- (void)presentLogin {
    __weak typeof(self) weakSelf = self;
    BNPresentAccountPanel(self, ^(BOOL loggedIn) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.wasLoggedIn = loggedIn;
        if (loggedIn) [self loadFirstPage];
        else [self showLoginState];
    });
}

- (void)networkReachabilityDidChange:(NSNotification *)note {
    (void)note;
    if (![BNNetworkMonitor sharedMonitor].reachable) return;
    if (![BNAccountSession sharedSession].loggedIn) return;
    if (self.showingErrorState && !self.loading) {
        [self loadFirstPage];
    } else if (self.footerRetry && self.hasMore && !self.loadingMore && !self.loading && self.allItems.count > 0) {
        [self loadMore];
    }
}

- (void)showLoginState {
    self.showingErrorState = NO;
    [self setColumnsVisible:NO];
    [self.stateView configureKind:BNStateKindEmpty
                           title:@"登录后查看关注动态"
                         message:@"动态来自你关注的 UP 主，登录后按时间排列。"
                      retryTitle:@"登录"];
    self.stateView.hidden = NO;
}

- (void)showEmpty {
    self.showingErrorState = NO;
    [self setColumnsVisible:NO];
    [self.stateView configureKind:BNStateKindEmpty
                           title:@"还没有新的动态"
                         message:@"关注的 UP 主发布内容后会出现在这里。"
                      retryTitle:@"重新加载"];
    self.stateView.hidden = NO;
}

- (void)showError:(NSString *)message {
    self.showingErrorState = YES;
    [self setColumnsVisible:NO];
    [self.stateView configureKind:BNStateKindError
                           title:@"动态没能加载出来"
                         message:message.length ? message : @"请检查网络后重试"
                      retryTitle:@"重试"];
    self.stateView.hidden = NO;
}

- (void)updateFooter {
    BNLoadMoreFooterState videoState = BNLoadMoreFooterStateIdle;
    if (self.loadingMore) videoState = BNLoadMoreFooterStateLoading;
    else if (self.footerRetry) videoState = BNLoadMoreFooterStateRetry;
    else if (!self.hasMore && self.videoItems.count > 0) videoState = BNLoadMoreFooterStateEnd;
    [self.collectionFooter setState:videoState];

    BNLoadMoreFooterState postState = BNLoadMoreFooterStateIdle;
    if (self.loadingMore) postState = BNLoadMoreFooterStateLoading;
    else if (self.footerRetry) postState = BNLoadMoreFooterStateRetry;
    else if (!self.hasMore && self.postItems.count > 0) postState = BNLoadMoreFooterStateEnd;
    BNUpdateTableFooter(self.tableView, self.footer, postState != BNLoadMoreFooterStateIdle);
    [self.footer setState:postState];
}

#pragma mark - Navigation

- (BOOL)isActiveTopHost {
    UIViewController *top = self.navigationController.topViewController;
    for (UIViewController *vc = self; vc; vc = vc.parentViewController) {
        if (vc == top) return YES;
    }
    return NO;
}

- (void)openDynamicDetail:(BNDynamicItem *)item {
    [self openDynamicDetail:item scrollToComments:NO];
}

- (void)openDynamicDetail:(BNDynamicItem *)item scrollToComments:(BOOL)scrollToComments {
    if (!item || self.postPanelNav.animatingTransition || ![self isActiveTopHost]) return;
    if (self.singleColumn && self.selectedTabIndex != 1) {
        [self switchSingleColumnTabToIndex:1 animated:NO];
    }
    [self.postPanelNav dismissAllInputs];

    BNDynamicDetailViewController *detail = [[BNDynamicDetailViewController alloc] initWithItem:item];
    detail.inlineMode = YES;
    detail.scrollToCommentsOnOpen = scrollToComments;
    detail.videoSelectionHandler = self.videoSelectionHandler;
    detail.openVideoHandler = self.videoSelectionHandler;
    __weak typeof(self) weakSelf = self;
    detail.inlineBackHandler = ^{
        [weakSelf popInlineDynamicDetailAnimated:YES];
    };
    detail.openDynamicHandler = ^(BNDynamicItem *origin) {
        [weakSelf openDynamicDetail:origin];
    };

    BNTrace(@"dynamic inline_detail_open id=%@ stack=%lu dual=%d",
            item.itemId ?: @"",
            (unsigned long)(self.postPanelNav.viewControllers.count + 1),
            !self.singleColumn ? 1 : 0);
    [self.postPanelNav pushViewController:detail animated:![BNTheme sharedTheme].reduceMotion];
}

- (void)popInlineDynamicDetailAnimated:(BOOL)animated {
    if (self.postPanelNav.viewControllers.count <= 1) return;
    [self.postPanelNav popViewControllerAnimated:(animated && ![BNTheme sharedTheme].reduceMotion)];
}

- (void)closeAllInlineDetails {
    if (self.postPanelNav.viewControllers.count <= 1) return;
    [self.postPanelNav popToRootViewControllerAnimated:NO];
    [self syncPostPanelAppearance];
}

- (void)openUserSpaceMid:(long long)mid name:(NSString *)name avatar:(NSString *)avatar {
    if (mid <= 0 || !self.navigationController || ![self isActiveTopHost]) return;
    BNUserSpaceViewController *space = [[BNUserSpaceViewController alloc] initWithMid:mid name:name avatar:avatar];
    space.videoSelectionHandler = self.videoSelectionHandler;
    [self.navigationController pushViewController:space animated:YES];
}

#pragma mark - Video Grid

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return self.videoItems.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    BNVideoCardCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"video" forIndexPath:indexPath];
    cell.cardStyle = BNVideoCardStyleDynamic;
    cell.showsAuthorAvatar = YES;
    if (indexPath.item < (NSInteger)self.videoItems.count) {
        [cell configureWithVideo:self.videoItems[indexPath.item]];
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
    self.collectionFooter = footer;
    __weak typeof(self) weakSelf = self;
    footer.retryHandler = ^{ [weakSelf loadMore]; };
    [footer applyTheme];
    [self updateFooter];
    return footer;
}

- (void)collectionView:(UICollectionView *)collectionView willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)indexPath {
    if ([cell isKindOfClass:[BNVideoCardCell class]]) [(BNVideoCardCell *)cell applyTheme];
    if (self.videoItems.count > 0 && indexPath.item >= (NSInteger)self.videoItems.count - 10) {
        [self loadMore];
    }
}

- (void)collectionView:(UICollectionView *)collectionView prefetchItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (NSIndexPath *indexPath in indexPaths) {
        if (indexPath.item < 0 || indexPath.item >= (NSInteger)self.videoItems.count) continue;
        id existing = self.prefetchTokens[indexPath];
        if (existing) {
            [loader cancelImageLoad:existing];
            [self.prefetchTokens removeObjectForKey:indexPath];
        }
        NSString *cover = self.videoItems[indexPath.item].cover;
        if (!cover.length) continue;
        id token = [loader prefetchImageAtURL:cover targetWidth:240];
        if (token) self.prefetchTokens[indexPath] = token;
    }
}

- (void)collectionView:(UICollectionView *)collectionView cancelPrefetchingForItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    for (NSIndexPath *indexPath in indexPaths) {
        id token = self.prefetchTokens[indexPath];
        if (token) {
            [loader cancelImageLoad:token];
            [self.prefetchTokens removeObjectForKey:indexPath];
        }
    }
}

- (BOOL)collectionView:(UICollectionView *)collectionView shouldHighlightItemAtIndexPath:(NSIndexPath *)indexPath {
    return self.videoSelectionHandler != nil;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.item >= (NSInteger)self.videoItems.count) return;
    BNVideo *video = self.videoItems[indexPath.item];
    if (self.videoSelectionHandler) self.videoSelectionHandler(video);
}

#pragma mark - Posts Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.postItems.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    BNDynamicItem *item = self.postItems[indexPath.row];
    CGFloat width = CGRectGetWidth(tableView.bounds);
    BOOL dual = !self.singleColumn;
    NSString *key = [NSString stringWithFormat:@"%@|%ld|%.0f|%d", item.itemId ?: @"", (long)indexPath.row, width, dual ? 1 : 0];
    NSNumber *cached = self.heightCache[key];
    if (cached) return cached.doubleValue;
    CGFloat height = [BNDynamicCell heightForItem:item width:width dualColumn:dual];
    self.heightCache[key] = @(height);
    return height;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView != self.tableView || self.postItems.count == 0) return;
    if (self.postPrefetchTokens.count > 48) {
        BNImageLoader *loader = [BNImageLoader sharedLoader];
        for (id token in self.postPrefetchTokens.allValues) [loader cancelImageLoad:token];
        [self.postPrefetchTokens removeAllObjects];
    }
    BNImageLoader *loader = [BNImageLoader sharedLoader];
    NSInteger end = MIN((NSInteger)self.postItems.count - 1, indexPath.row + 3);
    for (NSInteger row = indexPath.row + 1; row <= end; row++) {
        BNDynamicItem *nextItem = self.postItems[row];
        NSString *url = nextItem.images.firstObject;
        CGFloat targetWidth = (nextItem.images.count == 1) ? 520 : 420;
        BOOL isSingleLong = (nextItem.images.count == 1 && nextItem.imageItems.firstObject.isLongStrip);
        if (isSingleLong) url = nil;
        if (!url.length) {
            url = nextItem.origin.images.firstObject;
            targetWidth = 160;
        }
        if (!url.length || self.postPrefetchTokens[url]) continue;
        id token = [loader prefetchAspectImageAtURL:url targetWidth:targetWidth];
        if (token) self.postPrefetchTokens[url] = token;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BNDynamicCell *cell = [tableView dequeueReusableCellWithIdentifier:@"dynamic" forIndexPath:indexPath];
    BNDynamicItem *item = self.postItems[indexPath.row];
    [cell configureWithItem:item width:CGRectGetWidth(tableView.bounds) dualColumn:!self.singleColumn];
    __weak typeof(self) weakSelf = self;
    cell.videoHandler = ^(BNVideo *video) {
        if (weakSelf.videoSelectionHandler) weakSelf.videoSelectionHandler(video);
    };
    cell.detailHandler = ^(BNDynamicItem *selectedItem) {
        [weakSelf openDynamicDetail:selectedItem];
    };
    cell.commentHandler = ^(BNDynamicItem *selectedItem) {
        [weakSelf openDynamicDetail:selectedItem scrollToComments:YES];
    };
    cell.quoteHandler = ^(BNDynamicItem *origin) {
        if (origin.video && weakSelf.videoSelectionHandler) {
            weakSelf.videoSelectionHandler(origin.video);
        } else {
            [weakSelf openDynamicDetail:origin];
        }
    };
    cell.imageHandler = ^(NSArray<NSString *> *urls, NSInteger index) {
        [BNImageViewerViewController presentFromViewController:weakSelf imageURLs:urls initialIndex:index];
    };
    cell.authorHandler = ^(long long mid, NSString *name, NSString *avatar) {
        [weakSelf openUserSpaceMid:mid name:name avatar:avatar];
    };
    [cell applyTheme];
    return cell;
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != self.collectionView && scrollView != self.tableView) return;
    if (self.loading || self.loadingMore || !self.hasMore || self.footerRetry || self.allItems.count == 0) return;
    if (scrollView == self.collectionView && self.videoItems.count == 0) return;
    if (scrollView == self.tableView && self.postItems.count == 0) return;
    CGFloat preloadDistance = MAX(850.0, CGRectGetHeight(scrollView.bounds) * 1.4);
    CGFloat remaining = scrollView.contentSize.height - CGRectGetHeight(scrollView.bounds) - scrollView.contentOffset.y;
    if (remaining <= preloadDistance) {
        [self loadMore];
    }
}

@end
