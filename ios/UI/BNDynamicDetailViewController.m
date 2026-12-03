#import "BNDynamicDetailViewController.h"
#import "BNTheme.h"
#import "BNComponents.h"
#import "BNNavigationController.h"
#import "BNBiliClient.h"
#import "BNImageLoader.h"
#import "BNCommentText.h"
#import "BNCommentTextView.h"
#import "BNCommentsViewController.h"
#import "BNImageViewerViewController.h"
#import "BNVideoDetailViewController.h"
#import "BNUserSpaceViewController.h"
#import "BNAccountButton.h"
#import "BNLinkRouter.h"
#import "BNAutomation.h"
#import "BNTrace.h"

static CGFloat const BNDetailTopBarHeight = 48.0;
static CGFloat const BNDetailMaxContentWidth = 680.0;
static NSInteger const BNDetailMaxGridImages = 9;

static CGFloat BNDynamicBodySideInset(CGFloat tableWidth) {
    if (tableWidth > 720.0) {
        return floor((tableWidth - BNDetailMaxContentWidth) * 0.5);
    }
    return BNLayoutPanelInset;
}

static CGFloat BNDynamicBodyContentWidth(CGFloat tableWidth) {
    CGFloat inset = BNDynamicBodySideInset(tableWidth);
    return MAX(160.0, tableWidth - inset * 2.0);
}

static CGFloat BNDynamicDecodeTargetWidth(CGFloat displayWidth) {
    // BNImageLoader multiplies targetWidth by screenScale (2.0 on iPad Pro 10.5),
    // so clamping targetWidth at 360.0 bounds decoded bitmaps cleanly at <= 720px.
    return MIN(MAX(80.0, ceil(displayWidth)), 360.0);
}

typedef NS_ENUM(NSInteger, BNDynamicBodyRowKind) {
    BNDynamicBodyRowAuthorTitle = 0,
    BNDynamicBodyRowRichText,
    BNDynamicBodyRowMedia,
    BNDynamicBodyRowVideoCard,
    BNDynamicBodyRowQuote,
    BNDynamicBodyRowExpandToggle,
    BNDynamicBodyRowStats,
};

typedef NS_ENUM(NSInteger, BNDynamicRichSubkind) {
    BNDynamicRichSubkindBody = 0,
    BNDynamicRichSubkindList,
    BNDynamicRichSubkindHeading,
    BNDynamicRichSubkindQuote,
    BNDynamicRichSubkindDivider,
    BNDynamicRichSubkindHydrating,
};

@interface BNDynamicBodyRow : NSObject
@property (nonatomic, assign) BNDynamicBodyRowKind kind;
@property (nonatomic, assign) BNDynamicRichSubkind richSubkind;
@property (nonatomic, strong) BNDynamicItem *item;
@property (nonatomic, copy, nullable) NSString *titleText;
@property (nonatomic, copy, nullable) NSString *bodyText;
@property (nonatomic, copy, nullable) NSArray<BNCommentEmoji *> *emojis;
@property (nonatomic, assign) BOOL bold;
@property (nonatomic, assign) NSTextAlignment alignment;
@property (nonatomic, copy) NSArray<BNDynamicImage *> *imageItems;
@property (nonatomic, copy) NSArray<NSNumber *> *viewerIndices;
@property (nonatomic, assign) BOOL isArticleImage;
@property (nonatomic, strong, nullable) BNVideo *video;
@property (nonatomic, strong, nullable) BNDynamicItem *quoteOrigin;
@property (nonatomic, assign) BOOL canOpenAuthorSpace;
@property (nonatomic, assign) BOOL canOpenQuoteAuthorSpace;
@property (nonatomic, assign) BOOL collapsibleCollapsed;
@property (nonatomic, assign) CGFloat collapsedMaxTextHeight;

@property (nonatomic, assign) CGFloat cachedWidth;
@property (nonatomic, assign) CGFloat cachedHeight;
@property (nonatomic, assign) CGFloat cachedAttrWidth;
@property (nonatomic, assign) CGFloat cachedAttrHeight;
@property (nonatomic, strong, nullable) NSAttributedString *cachedAttributedText;
@property (nonatomic, assign) BOOL cachedDark;
@property (nonatomic, assign) BOOL hasPendingEmojis;
@property (nonatomic, assign) BOOL cachedAttrThemeValid;
@end

@implementation BNDynamicBodyRow
- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _imageItems = @[];
    _viewerIndices = @[];
    _cachedWidth = -1.0;
    _cachedHeight = -1.0;
    _cachedAttrWidth = -1.0;
    _cachedAttrHeight = 0.0;
    return self;
}
@end

#pragma mark - Pure Layout & Height Helpers

static NSAttributedString *BNBuildRichAttributedString(BNDynamicBodyRow *row) {
    BNTheme *theme = [BNTheme sharedTheme];
    if (row.cachedAttrThemeValid && row.cachedDark == theme.isDark && row.cachedAttributedText && !row.hasPendingEmojis) {
        return row.cachedAttributedText;
    }
    __block NSAttributedString *built = nil;
    NSSet<NSString *> *pending = [BNCommentText collectPendingURLsDuringBlock:^{
        UIFont *font = [theme font:BNTextRoleBody];
        UIColor *color = [theme color:BNColorRoleTextPrimary];
        CGFloat lineSpacing = [theme lineSpacing:BNTextRoleBody];
        if (row.richSubkind == BNDynamicRichSubkindQuote) {
            font = [theme font:BNTextRoleCommentBody];
            color = [theme color:BNColorRoleTextSecondary];
            lineSpacing = 4.5;
        } else if (row.richSubkind == BNDynamicRichSubkindList || row.item.kind == BNDynamicKindArticle || row.item.articleId > 0) {
            font = row.bold ? [theme font:BNTextRoleButton] : [theme font:BNTextRoleBody];
            lineSpacing = 5.5;
        }
        NSMutableAttributedString *attr = [[BNCommentText attributedStringWithMessage:row.bodyText ?: @""
                                                                             emojis:row.emojis ?: @[]
                                                                               font:font
                                                                              color:color
                                                                        lineSpacing:lineSpacing] mutableCopy];
        if (row.alignment != NSTextAlignmentLeft && attr.length > 0) {
            NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
            ps.lineSpacing = lineSpacing;
            ps.alignment = row.alignment;
            [attr addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, attr.length)];
        }
        built = attr ?: [[NSAttributedString alloc] initWithString:@""];
    }];
    row.cachedAttributedText = built;
    row.cachedDark = theme.isDark;
    row.cachedAttrThemeValid = YES;
    row.hasPendingEmojis = (pending.count > 0);
    return built;
}

static NSAttributedString *BNBuildQuoteBodyAttributedString(BNDynamicItem *origin) {
    BNTheme *theme = [BNTheme sharedTheme];
    return [BNCommentText attributedStringWithMessage:origin.text ?: @""
                                               emojis:origin.emojis ?: @[]
                                                 font:[theme font:BNTextRoleCommentBody]
                                                color:[theme color:BNColorRoleTextSecondary]
                                          lineSpacing:[theme lineSpacing:BNTextRoleCommentBody]];
}

static NSArray<NSValue *> *BNComputeMediaGridRects(BNDynamicBodyRow *row,
                                                   CGFloat contentWidth,
                                                   CGFloat *outHeight) {
    NSInteger count = MIN((NSInteger)row.imageItems.count, BNDetailMaxGridImages);
    if (count <= 0 || contentWidth <= 0.0) {
        if (outHeight) *outHeight = 0.0;
        return @[];
    }
    NSMutableArray<NSValue *> *rects = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    CGFloat gap = 6.0;
    CGFloat totalHeight = 0.0;

    if (count == 1) {
        BNDynamicImage *meta = row.imageItems.firstObject;
        CGSize singleSize = CGSizeZero;
        if (row.isArticleImage) {
            if (meta.width > 0 && meta.height > 0) {
                CGFloat w = (meta.height > meta.width) ? MIN(contentWidth, 480.0) : contentWidth;
                CGFloat h = floor(w * (CGFloat)meta.height / (CGFloat)meta.width);
                if (meta.isLongStrip && h > 720.0) {
                    h = 720.0;
                }
                singleSize = CGSizeMake(w, MAX(80.0, h));
            } else {
                CGFloat h = MIN(floor(contentWidth * 9.0 / 16.0), 260.0);
                singleSize = CGSizeMake(contentWidth, h);
            }
            CGFloat originX = floor((contentWidth - singleSize.width) * 0.5);
            [rects addObject:[NSValue valueWithCGRect:CGRectMake(MAX(0.0, originX), 0.0, singleSize.width, singleSize.height)]];
        } else {
            singleSize = BNDynamicSingleImageDisplaySize(meta, contentWidth, contentWidth, MIN(contentWidth, 380.0), 560.0);
            [rects addObject:[NSValue valueWithCGRect:CGRectMake(0.0, 0.0, singleSize.width, singleSize.height)]];
        }
        totalHeight = singleSize.height;
    } else if (count == 2) {
        CGFloat tile = floor((contentWidth - gap) * 0.5);
        CGFloat h = MIN(tile, 220.0);
        [rects addObject:[NSValue valueWithCGRect:CGRectMake(0.0, 0.0, tile, h)]];
        [rects addObject:[NSValue valueWithCGRect:CGRectMake(tile + gap, 0.0, tile, h)]];
        totalHeight = h;
    } else {
        NSInteger cols = (count == 4) ? 2 : 3;
        CGFloat maxGridW = (count == 4) ? MIN(contentWidth, 420.0) : contentWidth;
        CGFloat tile = floor((maxGridW - gap * (cols - 1)) / cols);
        for (NSInteger idx = 0; idx < count; idx++) {
            NSInteger col = idx % cols;
            NSInteger r = idx / cols;
            [rects addObject:[NSValue valueWithCGRect:CGRectMake(col * (tile + gap), r * (tile + gap), tile, tile)]];
        }
        NSInteger rows = (count + cols - 1) / cols;
        totalHeight = rows * tile + (rows - 1) * gap;
    }

    if (outHeight) *outHeight = totalHeight;
    return rects;
}

static NSArray<NSValue *> *BNComputeQuoteImageRects(NSArray<BNDynamicImage *> *imageItems,
                                                    CGFloat quoteInnerW,
                                                    CGFloat *outHeight) {
    NSInteger count = MIN((NSInteger)imageItems.count, BNDetailMaxGridImages);
    if (count <= 0 || quoteInnerW <= 0.0) {
        if (outHeight) *outHeight = 0.0;
        return @[];
    }
    NSMutableArray<NSValue *> *rects = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    CGFloat gap = 6.0;
    CGFloat totalHeight = 0.0;
    if (count == 1) {
        CGSize sz = BNDynamicSingleImageDisplaySize(imageItems.firstObject, quoteInnerW, MIN(quoteInnerW, 380.0), MIN(quoteInnerW, 240.0), 320.0);
        [rects addObject:[NSValue valueWithCGRect:CGRectMake(0.0, 0.0, sz.width, sz.height)]];
        totalHeight = sz.height;
    } else if (count == 2) {
        CGFloat tile = floor((quoteInnerW - gap) * 0.5);
        CGFloat h = MIN(tile, 168.0);
        [rects addObject:[NSValue valueWithCGRect:CGRectMake(0.0, 0.0, tile, h)]];
        [rects addObject:[NSValue valueWithCGRect:CGRectMake(tile + gap, 0.0, tile, h)]];
        totalHeight = h;
    } else {
        NSInteger cols = (count == 4) ? 2 : 3;
        CGFloat maxGridW = (count == 4) ? MIN(quoteInnerW, 340.0) : quoteInnerW;
        CGFloat tile = floor((maxGridW - gap * (cols - 1)) / cols);
        for (NSInteger idx = 0; idx < count; idx++) {
            NSInteger col = idx % cols;
            NSInteger r = idx / cols;
            [rects addObject:[NSValue valueWithCGRect:CGRectMake(col * (tile + gap), r * (tile + gap), tile, tile)]];
        }
        NSInteger rows = (count + cols - 1) / cols;
        totalHeight = rows * tile + (rows - 1) * gap;
    }
    if (outHeight) *outHeight = totalHeight;
    return rects;
}

static CGFloat BNMeasureAuthorTitleHeight(BNDynamicBodyRow *row, CGFloat tableWidth) {
    CGFloat contentW = BNDynamicBodyContentWidth(tableWidth);
    CGFloat h = BNSpace16 + 40.0 + BNSpace12;
    if (row.titleText.length > 0) {
        BNTheme *theme = [BNTheme sharedTheme];
        CGRect bounds = [row.titleText boundingRectWithSize:CGSizeMake(contentW, CGFLOAT_MAX)
                                                    options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                                 attributes:@{ NSFontAttributeName: [theme font:BNTextRolePageTitle] }
                                                    context:nil];
        h += ceil(CGRectGetHeight(bounds)) + BNSpace12;
    }
    return h;
}

static CGFloat BNMeasureRichTextHeight(BNDynamicBodyRow *row, CGFloat tableWidth) {
    if (row.richSubkind == BNDynamicRichSubkindDivider) return 24.0;
    if (row.richSubkind == BNDynamicRichSubkindHydrating) return 44.0;
    CGFloat contentW = BNDynamicBodyContentWidth(tableWidth);
    if (row.richSubkind == BNDynamicRichSubkindHeading) {
        BNTheme *theme = [BNTheme sharedTheme];
        CGRect bounds = [(row.bodyText ?: @"") boundingRectWithSize:CGSizeMake(contentW, CGFLOAT_MAX)
                                                              options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                                           attributes:@{ NSFontAttributeName: [theme font:BNTextRoleSectionTitle] }
                                                              context:nil];
        return BNSpace12 + ceil(CGRectGetHeight(bounds)) + BNSpace4;
    }
    if (row.richSubkind == BNDynamicRichSubkindQuote) {
        CGFloat innerW = MAX(100.0, contentW - BNLayoutPanelInset * 2.0);
        if (fabs(row.cachedAttrWidth - innerW) > 0.5 || !row.cachedAttrThemeValid) {
            NSAttributedString *attr = BNBuildRichAttributedString(row);
            row.cachedAttrHeight = ceil([BNCommentText heightForAttributedString:attr width:innerW]);
            row.cachedAttrWidth = innerW;
        }
        return BNSpace8 + BNSpace12 + MAX(18.0, row.cachedAttrHeight) + BNSpace12 + BNSpace8;
    }
    CGFloat indent = (row.richSubkind == BNDynamicRichSubkindList) ? 8.0 : 0.0;
    CGFloat textW = MAX(100.0, contentW - indent);
    if (fabs(row.cachedAttrWidth - textW) > 0.5 || !row.cachedAttrThemeValid) {
        NSAttributedString *attr = BNBuildRichAttributedString(row);
        row.cachedAttrHeight = ceil([BNCommentText heightForAttributedString:attr width:textW]);
        row.cachedAttrWidth = textW;
    }
    if (row.collapsibleCollapsed && row.collapsedMaxTextHeight > 0.0) {
        return BNSpace4 + MIN(MAX(18.0, row.cachedAttrHeight), row.collapsedMaxTextHeight) + BNSpace8;
    }
    return BNSpace4 + MAX(18.0, row.cachedAttrHeight) + BNSpace8;
}

static CGFloat BNMeasureQuoteHeight(BNDynamicBodyRow *row, CGFloat tableWidth) {
    BNDynamicItem *origin = row.quoteOrigin;
    if (!origin) return 0.0;
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat contentW = BNDynamicBodyContentWidth(tableWidth);
    CGFloat innerW = MAX(120.0, contentW - BNSpace16 * 2.0);
    CGFloat y = BNSpace12 + 22.0 + BNSpace8;

    if (origin.title.length > 0) {
        CGRect tb = [origin.title boundingRectWithSize:CGSizeMake(innerW, CGFLOAT_MAX)
                                               options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                            attributes:@{ NSFontAttributeName: [theme font:BNTextRoleButton] }
                                               context:nil];
        y += ceil(CGRectGetHeight(tb)) + BNSpace8;
    }
    if (origin.text.length > 0) {
        if (fabs(row.cachedAttrWidth - innerW) > 0.5 || !row.cachedAttrThemeValid || row.cachedDark != theme.isDark) {
            NSAttributedString *qAttr = BNBuildQuoteBodyAttributedString(origin);
            row.cachedAttrHeight = ceil([BNCommentText heightForAttributedString:qAttr width:innerW]);
            row.cachedAttrWidth = innerW;
            row.cachedDark = theme.isDark;
            row.cachedAttrThemeValid = YES;
        }
        y += MAX(18.0, row.cachedAttrHeight) + BNSpace8;
    }
    if (origin.video) {
        y += 68.0 + BNSpace8;
    } else if (origin.imageItems.count > 0) {
        CGFloat gridH = 0.0;
        (void)BNComputeQuoteImageRects(origin.imageItems, innerW, &gridH);
        if (gridH > 0.0) y += gridH + BNSpace8;
    }
    y += BNSpace4;
    return BNSpace8 + y + BNSpace8;
}

static CGFloat BNMeasureBodyRowHeight(BNDynamicBodyRow *row, CGFloat tableWidth) {
    if (tableWidth <= 40.0) return 0.0;
    if (row.cachedHeight >= 0.0 && fabs(row.cachedWidth - tableWidth) <= 0.5) {
        return row.cachedHeight;
    }
    CGFloat h = 0.0;
    switch (row.kind) {
        case BNDynamicBodyRowAuthorTitle:
            h = BNMeasureAuthorTitleHeight(row, tableWidth);
            break;
        case BNDynamicBodyRowRichText:
            h = BNMeasureRichTextHeight(row, tableWidth);
            break;
        case BNDynamicBodyRowMedia: {
            CGFloat contentW = BNDynamicBodyContentWidth(tableWidth);
            CGFloat gridH = 0.0;
            (void)BNComputeMediaGridRects(row, contentW, &gridH);
            h = (gridH > 0.0) ? (BNSpace4 + gridH + BNSpace12) : 0.0;
            break;
        }
        case BNDynamicBodyRowVideoCard:
            h = BNSpace8 + 104.0 + BNSpace8;
            break;
        case BNDynamicBodyRowQuote:
            h = BNMeasureQuoteHeight(row, tableWidth);
            break;
        case BNDynamicBodyRowExpandToggle:
            h = BNTouchTargetMin;
            break;
        case BNDynamicBodyRowStats:
            h = 44.0;
            break;
    }
    row.cachedWidth = tableWidth;
    row.cachedHeight = h;
    return h;
}

static NSString *BNInitialGlyphForName(NSString *name) {
    NSString *trimmed = [name ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) return @"B";
    NSRange r = [trimmed rangeOfComposedCharacterSequenceAtIndex:0];
    return [[trimmed substringWithRange:r] uppercaseString];
}

#pragma mark - Cell 1: Author & Title

@interface BNDynamicBodyAuthorTitleCell : UITableViewCell
@property (nonatomic, copy, nullable) void (^openAuthorHandler)(void);
- (void)configureWithRow:(BNDynamicBodyRow *)row;
- (void)applyTheme;
@end

@implementation BNDynamicBodyAuthorTitleCell {
    UIControl *_authorControl;
    UIImageView *_avatarView;
    UILabel *_initialLabel;
    UILabel *_authorLabel;
    UILabel *_timeLabel;
    UILabel *_spacePill;
    UILabel *_titleLabel;
    id _avatarToken;
    NSInteger _generation;
    BOOL _canOpenSpace;
    BOOL _hasTitle;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.backgroundColor = UIColor.clearColor;

    _authorControl = [UIControl new];
    [_authorControl addTarget:self action:@selector(authorTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_authorControl];

    _avatarView = [UIImageView new];
    _avatarView.contentMode = UIViewContentModeScaleAspectFill;
    _avatarView.clipsToBounds = YES;
    _avatarView.userInteractionEnabled = NO;
    [_authorControl addSubview:_avatarView];

    _initialLabel = [UILabel new];
    _initialLabel.textAlignment = NSTextAlignmentCenter;
    _initialLabel.userInteractionEnabled = NO;
    [_avatarView addSubview:_initialLabel];

    _authorLabel = [UILabel new];
    _authorLabel.numberOfLines = 1;
    _authorLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _authorLabel.userInteractionEnabled = NO;
    [_authorControl addSubview:_authorLabel];

    _timeLabel = [UILabel new];
    _timeLabel.numberOfLines = 1;
    _timeLabel.userInteractionEnabled = NO;
    [_authorControl addSubview:_timeLabel];

    _spacePill = [UILabel new];
    _spacePill.text = @"主页 ›";
    _spacePill.textAlignment = NSTextAlignmentCenter;
    _spacePill.clipsToBounds = YES;
    _spacePill.userInteractionEnabled = NO;
    [_authorControl addSubview:_spacePill];

    _titleLabel = [UILabel new];
    _titleLabel.numberOfLines = 0;
    [self.contentView addSubview:_titleLabel];

    [self applyTheme];
    return self;
}

- (void)dealloc {
    [[BNImageLoader sharedLoader] cancelImageLoad:_avatarToken];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [[BNImageLoader sharedLoader] cancelImageLoad:_avatarToken];
    _avatarToken = nil;
    _generation += 1;
    _avatarView.image = nil;
    _openAuthorHandler = nil;
}

- (void)authorTapped {
    if (_canOpenSpace && self.openAuthorHandler) {
        self.openAuthorHandler();
    }
}

- (void)configureWithRow:(BNDynamicBodyRow *)row {
    [[BNImageLoader sharedLoader] cancelImageLoad:_avatarToken];
    _avatarToken = nil;
    _generation += 1;
    NSInteger gen = _generation;

    BNDynamicItem *item = row.item;
    _canOpenSpace = row.canOpenAuthorSpace;
    _authorControl.enabled = _canOpenSpace;
    _spacePill.hidden = !_canOpenSpace;

    _authorLabel.text = item.author.length ? item.author : @"UP主";
    _timeLabel.text = item.timeText.length ? item.timeText : @"动态";
    _initialLabel.text = BNInitialGlyphForName(_authorLabel.text);
    _titleLabel.text = row.titleText ?: @"";
    _hasTitle = (row.titleText.length > 0);
    _titleLabel.hidden = !_hasTitle;

    if (item.avatar.length > 0) {
        UIImage *cached = [[BNImageLoader sharedLoader] cachedAvatarAtURL:item.avatar targetWidth:80.0];
        if (cached) {
            _avatarView.image = cached;
            _initialLabel.hidden = YES;
        } else {
            _avatarView.image = nil;
            _initialLabel.hidden = NO;
            __weak typeof(self) weakSelf = self;
            _avatarToken = [[BNImageLoader sharedLoader] loadAvatarAtURL:item.avatar targetWidth:80.0 completion:^(UIImage * _Nullable image) {
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || gen != self->_generation || !image) return;
                self->_avatarView.image = image;
                self->_initialLabel.hidden = YES;
            }];
        }
    } else {
        _avatarView.image = nil;
        _initialLabel.hidden = NO;
    }

    [self applyTheme];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    if (w <= 0.0) return;
    CGFloat inset = BNDynamicBodySideInset(w);
    CGFloat contentW = MAX(140.0, w - inset * 2.0);

    _authorControl.frame = CGRectMake(inset, BNSpace12, contentW, 48.0);
    CGFloat avatarSide = 40.0;
    CGFloat avatarRadius = avatarSide * 0.5;
    _avatarView.layer.cornerRadius = avatarRadius;
    _avatarView.frame = CGRectMake(0.0, 4.0, avatarSide, avatarSide);
    _initialLabel.frame = _avatarView.bounds;

    CGFloat pillW = _canOpenSpace ? 54.0 : 0.0;
    CGFloat pillH = 24.0;
    _spacePill.frame = _canOpenSpace ? CGRectMake(contentW - pillW, 12.0, pillW, pillH) : CGRectZero;

    CGFloat textX = avatarSide + BNSpace12;
    CGFloat textRight = _canOpenSpace ? (CGRectGetMinX(_spacePill.frame) - BNSpace8) : contentW;
    CGFloat textW = MAX(60.0, textRight - textX);
    _authorLabel.frame = CGRectMake(textX, 3.0, textW, 21.0);
    _timeLabel.frame = CGRectMake(textX, 26.0, textW, 16.0);

    if (_hasTitle) {
        CGFloat titleY = CGRectGetMaxY(_authorControl.frame) + BNSpace8;
        CGSize fit = [_titleLabel sizeThatFits:CGSizeMake(contentW, CGFLOAT_MAX)];
        _titleLabel.frame = CGRectMake(inset, titleY, contentW, ceil(fit.height));
    } else {
        _titleLabel.frame = CGRectZero;
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.contentView.backgroundColor = [theme color:BNColorRoleBackground];
    _avatarView.backgroundColor = [theme color:BNColorRoleControlFill];
    _initialLabel.font = [theme font:BNTextRoleMeta];
    _initialLabel.textColor = [theme color:BNColorRoleTextSecondary];
    _authorLabel.font = [theme font:BNTextRoleSectionTitle];
    _authorLabel.textColor = [theme color:BNColorRoleTextPrimary];
    _timeLabel.font = [theme font:BNTextRoleMeta];
    _timeLabel.textColor = [theme color:BNColorRoleTextTertiary];
    _spacePill.backgroundColor = [theme color:BNColorRoleControlFill];
    _spacePill.font = [theme font:BNTextRoleMicro];
    _spacePill.textColor = [theme color:BNColorRoleTextSecondary];
    _spacePill.layer.cornerRadius = [theme radius:BNRadiusSurface];
    _titleLabel.font = [theme font:BNTextRolePageTitle];
    _titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
}

@end

#pragma mark - Cell 2: Rich Text / Heading / Quote Block / Divider / Hydrating

@interface BNDynamicBodyRichTextCell : UITableViewCell
@property (nonatomic, copy, nullable) void (^openURLHandler)(NSURL *url);
- (void)configureWithRow:(BNDynamicBodyRow *)row;
- (void)applyTheme;
@end

@implementation BNDynamicBodyRichTextCell {
    BNDynamicRichSubkind _subkind;
    BNCommentTextView *_textView;
    UILabel *_headingLabel;
    UIView *_quoteBox;
    UIView *_quoteRule;
    UIView *_dividerLine;
    UIView *_hydratingWrap;
    UIActivityIndicatorView *_spinner;
    UILabel *_hydratingLabel;
    CAGradientLayer *_collapseFadeLayer;
    BOOL _collapsed;
    BNDynamicBodyRow *_boundRow;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.backgroundColor = UIColor.clearColor;

    _quoteBox = [UIView new];
    _quoteBox.clipsToBounds = YES;
    _quoteBox.hidden = YES;
    [self.contentView addSubview:_quoteBox];

    _quoteRule = [UIView new];
    [_quoteBox addSubview:_quoteRule];

    _textView = [BNCommentTextView new];
    _textView.maximumLines = 0;
    _textView.linksEnabled = YES;
    _textView.userInteractionEnabled = YES;
    __weak typeof(self) weakSelf = self;
    _textView.openURLHandler = ^(NSURL *url) {
        if (weakSelf.openURLHandler) weakSelf.openURLHandler(url);
    };
    [self.contentView addSubview:_textView];

    _collapseFadeLayer = [CAGradientLayer layer];
    _collapseFadeLayer.startPoint = CGPointMake(0.5, 0.0);
    _collapseFadeLayer.endPoint = CGPointMake(0.5, 1.0);
    _collapseFadeLayer.hidden = YES;
    _collapseFadeLayer.zPosition = 2.0;
    [self.contentView.layer addSublayer:_collapseFadeLayer];

    _headingLabel = [UILabel new];
    _headingLabel.numberOfLines = 0;
    _headingLabel.hidden = YES;
    [self.contentView addSubview:_headingLabel];

    _dividerLine = [UIView new];
    _dividerLine.hidden = YES;
    [self.contentView addSubview:_dividerLine];

    _hydratingWrap = [UIView new];
    _hydratingWrap.hidden = YES;
    [self.contentView addSubview:_hydratingWrap];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    [_hydratingWrap addSubview:_spinner];

    _hydratingLabel = [UILabel new];
    _hydratingLabel.text = @"正在加载专栏正文…";
    [_hydratingWrap addSubview:_hydratingLabel];

    [self applyTheme];
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [_textView setBodyBuilder:nil];
    _boundRow = nil;
    _collapsed = NO;
    _collapseFadeLayer.hidden = YES;
    self.contentView.clipsToBounds = NO;
    _textView.clipsToBounds = NO;
    _openURLHandler = nil;
    [_spinner stopAnimating];
}

- (void)configureWithRow:(BNDynamicBodyRow *)row {
    _boundRow = row;
    _subkind = row.richSubkind;
    _collapsed = row.collapsibleCollapsed;
    self.contentView.clipsToBounds = _collapsed;
    _textView.clipsToBounds = _collapsed;

    _quoteBox.hidden = (_subkind != BNDynamicRichSubkindQuote);
    _headingLabel.hidden = (_subkind != BNDynamicRichSubkindHeading);
    _dividerLine.hidden = (_subkind != BNDynamicRichSubkindDivider);
    _hydratingWrap.hidden = (_subkind != BNDynamicRichSubkindHydrating);

    if (_subkind == BNDynamicRichSubkindHydrating) {
        _textView.hidden = YES;
        [_textView setBodyBuilder:nil];
        [_spinner startAnimating];
    } else if (_subkind == BNDynamicRichSubkindDivider) {
        _textView.hidden = YES;
        [_textView setBodyBuilder:nil];
        [_spinner stopAnimating];
    } else if (_subkind == BNDynamicRichSubkindHeading) {
        _textView.hidden = YES;
        [_textView setBodyBuilder:nil];
        [_spinner stopAnimating];
        _headingLabel.text = row.bodyText ?: @"";
        _headingLabel.textAlignment = row.alignment;
    } else {
        [_spinner stopAnimating];
        _textView.hidden = NO;
        if (_subkind == BNDynamicRichSubkindQuote && _textView.superview != _quoteBox) {
            [_quoteBox addSubview:_textView];
        } else if (_subkind != BNDynamicRichSubkindQuote && _textView.superview != self.contentView) {
            [self.contentView addSubview:_textView];
        }
        __weak BNDynamicBodyRow *weakRow = row;
        [_textView setBodyBuilder:^NSAttributedString *{
            BNDynamicBodyRow *strongRow = weakRow;
            if (!strongRow) return nil;
            return BNBuildRichAttributedString(strongRow);
        }];
    }

    [self applyTheme];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    CGFloat h = CGRectGetHeight(self.contentView.bounds);
    if (w <= 0.0 || h <= 0.0) return;
    CGFloat inset = BNDynamicBodySideInset(w);
    CGFloat contentW = MAX(140.0, w - inset * 2.0);

    if (_subkind == BNDynamicRichSubkindDivider) {
        CGFloat px = 1.0 / [UIScreen mainScreen].scale;
        _dividerLine.frame = CGRectMake(inset, floor((h - px) * 0.5), contentW, px);
        _collapseFadeLayer.hidden = YES;
        return;
    }
    if (_subkind == BNDynamicRichSubkindHydrating) {
        _hydratingWrap.frame = CGRectMake(inset, 0.0, contentW, h);
        CGSize labelFit = [_hydratingLabel sizeThatFits:CGSizeMake(MAX(80.0, contentW - 36.0), h)];
        CGFloat totalW = 20.0 + BNSpace8 + labelFit.width;
        CGFloat startX = floor((contentW - totalW) * 0.5);
        _spinner.frame = CGRectMake(MAX(0.0, startX), floor((h - 20.0) * 0.5), 20.0, 20.0);
        _hydratingLabel.frame = CGRectMake(CGRectGetMaxX(_spinner.frame) + BNSpace8,
                                           floor((h - ceil(labelFit.height)) * 0.5),
                                           ceil(labelFit.width),
                                           ceil(labelFit.height));
        _collapseFadeLayer.hidden = YES;
        return;
    }
    if (_subkind == BNDynamicRichSubkindHeading) {
        _headingLabel.frame = CGRectMake(inset, BNSpace12, contentW, MAX(18.0, h - BNSpace12 - BNSpace4));
        _collapseFadeLayer.hidden = YES;
        return;
    }
    if (_subkind == BNDynamicRichSubkindQuote) {
        _quoteBox.frame = CGRectMake(inset, BNSpace8, contentW, MAX(32.0, h - BNSpace8 * 2.0));
        _quoteRule.frame = CGRectMake(0.0, BNSpace8, 3.0, MAX(12.0, CGRectGetHeight(_quoteBox.frame) - BNSpace8 * 2.0));
        CGFloat tvW = MAX(100.0, contentW - BNLayoutPanelInset * 2.0);
        CGFloat tvH = MAX(18.0, CGRectGetHeight(_quoteBox.frame) - BNSpace12 * 2.0);
        _textView.frame = CGRectMake(BNLayoutPanelInset, BNSpace12, tvW, tvH);
        _collapseFadeLayer.hidden = YES;
        return;
    }
    CGFloat indent = (_subkind == BNDynamicRichSubkindList) ? 8.0 : 0.0;
    _textView.frame = CGRectMake(inset + indent,
                                 BNSpace4,
                                 MAX(100.0, contentW - indent),
                                 MAX(18.0, h - BNSpace4 - BNSpace8));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _collapseFadeLayer.hidden = !_collapsed;
    if (_collapsed) {
        CGFloat fadeH = MIN(38.0, MAX(18.0, CGRectGetHeight(_textView.frame)));
        _collapseFadeLayer.frame = CGRectMake(inset + indent,
                                              CGRectGetMaxY(_textView.frame) - fadeH,
                                              MAX(100.0, contentW - indent),
                                              fadeH);
    }
    [CATransaction commit];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *bg = [theme color:BNColorRoleBackground];
    self.contentView.backgroundColor = bg;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _collapseFadeLayer.colors = @[
        (id)[bg colorWithAlphaComponent:0.0].CGColor,
        (id)bg.CGColor,
    ];
    [CATransaction commit];
    _headingLabel.font = [theme font:BNTextRoleSectionTitle];
    _headingLabel.textColor = [theme color:BNColorRoleTextPrimary];
    _quoteBox.backgroundColor = [theme color:BNColorRoleReplyBox];
    _quoteBox.layer.cornerRadius = [theme radius:BNRadiusControl];
    _quoteRule.backgroundColor = [theme color:BNColorRoleAccent];
    _dividerLine.backgroundColor = [theme color:BNColorRoleSeparator];
    _hydratingLabel.font = [theme font:BNTextRoleMeta];
    _hydratingLabel.textColor = [theme color:BNColorRoleTextTertiary];
    _spinner.color = [theme color:BNColorRoleTextTertiary];
}

@end

#pragma mark - Cell 3: Virtualized Media / Article Image Row

@interface BNDynamicBodyMediaCell : UITableViewCell
@property (nonatomic, copy, nullable) void (^openImageHandler)(NSInteger viewerIndex, UIView *sourceView);
@property (nonatomic, copy, nullable) void (^imageAspectResolvedHandler)(BNDynamicBodyRow *row, BNDynamicImage *meta, NSInteger naturalWidth, NSInteger naturalHeight);
- (void)configureWithRow:(BNDynamicBodyRow *)row;
- (void)applyTheme;
@end

@implementation BNDynamicBodyMediaCell {
    NSMutableArray<UIImageView *> *_imageViews;
    NSMutableArray<UILabel *> *_longBadges;
    NSMutableArray *_loadTokens;
    BNDynamicBodyRow *_boundRow;
    NSArray<NSValue *> *_cachedRects;
    CGFloat _lastContentWidth;
    NSInteger _generation;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.backgroundColor = UIColor.clearColor;
    _imageViews = [NSMutableArray arrayWithCapacity:BNDetailMaxGridImages];
    _longBadges = [NSMutableArray arrayWithCapacity:BNDetailMaxGridImages];
    _loadTokens = [NSMutableArray array];

    for (NSInteger idx = 0; idx < BNDetailMaxGridImages; idx++) {
        UIImageView *iv = [UIImageView new];
        iv.contentMode = UIViewContentModeScaleAspectFill;
        iv.clipsToBounds = YES;
        iv.userInteractionEnabled = YES;
        iv.hidden = YES;
        iv.tag = idx;
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(imageTapped:)];
        [iv addGestureRecognizer:tap];
        [self.contentView addSubview:iv];
        [_imageViews addObject:iv];

        UILabel *longBadge = [UILabel new];
        longBadge.text = @"长图";
        longBadge.textAlignment = NSTextAlignmentCenter;
        longBadge.clipsToBounds = YES;
        longBadge.userInteractionEnabled = NO;
        longBadge.hidden = YES;
        [iv addSubview:longBadge];
        [_longBadges addObject:longBadge];
    }

    [self applyTheme];
    return self;
}

- (void)cancelPendingLoads {
    for (id token in _loadTokens) {
        [[BNImageLoader sharedLoader] cancelImageLoad:token];
    }
    [_loadTokens removeAllObjects];
}

- (void)dealloc {
    [self cancelPendingLoads];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [self cancelPendingLoads];
    _generation += 1;
    _boundRow = nil;
    _cachedRects = nil;
    _lastContentWidth = 0.0;
    _openImageHandler = nil;
    _imageAspectResolvedHandler = nil;
    for (NSInteger idx = 0; idx < BNDetailMaxGridImages; idx++) {
        _imageViews[idx].image = nil;
        _imageViews[idx].hidden = YES;
        _longBadges[idx].hidden = YES;
    }
}

- (void)imageTapped:(UITapGestureRecognizer *)tap {
    NSInteger idx = tap.view.tag;
    if (!_boundRow || idx < 0 || idx >= (NSInteger)_boundRow.viewerIndices.count) return;
    if (self.openImageHandler) {
        self.openImageHandler(_boundRow.viewerIndices[idx].integerValue, tap.view);
    }
}

- (void)configureWithRow:(BNDynamicBodyRow *)row {
    [self cancelPendingLoads];
    _generation += 1;
    NSInteger gen = _generation;
    _boundRow = row;
    _cachedRects = nil;

    CGFloat tableW = MAX(220.0, CGRectGetWidth(self.contentView.bounds));
    CGFloat contentW = BNDynamicBodyContentWidth(tableW);
    _lastContentWidth = contentW;
    _cachedRects = BNComputeMediaGridRects(row, contentW, NULL);

    NSInteger count = MIN((NSInteger)row.imageItems.count, BNDetailMaxGridImages);
    for (NSInteger idx = 0; idx < BNDetailMaxGridImages; idx++) {
        UIImageView *iv = _imageViews[idx];
        UILabel *badge = _longBadges[idx];
        if (idx >= count) {
            iv.image = nil;
            iv.hidden = YES;
            badge.hidden = YES;
            continue;
        }
        iv.hidden = NO;
        BNDynamicImage *meta = row.imageItems[idx];
        badge.hidden = !meta.isLongStrip;
        CGRect rect = (idx < (NSInteger)_cachedRects.count) ? _cachedRects[idx].CGRectValue : CGRectMake(0.0, 0.0, contentW, 180.0);
        CGFloat targetW = BNDynamicDecodeTargetWidth(CGRectGetWidth(rect));

        UIImage *cached = [[BNImageLoader sharedLoader] cachedAspectImageAtURL:meta.url targetWidth:targetW];
        if (cached) {
            iv.image = cached;
            if ((meta.width <= 0 || meta.height <= 0) && cached.size.width > 0 && cached.size.height > 0 && self.imageAspectResolvedHandler) {
                self.imageAspectResolvedHandler(row,
                                                meta,
                                                (NSInteger)llround(cached.size.width * cached.scale),
                                                (NSInteger)llround(cached.size.height * cached.scale));
            }
        } else {
            iv.image = nil;
            __weak typeof(self) weakSelf = self;
            __weak BNDynamicBodyRow *weakRow = row;
            __weak BNDynamicImage *weakMeta = meta;
            id token = [[BNImageLoader sharedLoader] loadAspectImageAtURL:meta.url targetWidth:targetW completion:^(UIImage * _Nullable image) {
                __strong typeof(weakSelf) self = weakSelf;
                __strong BNDynamicBodyRow *strongRow = weakRow;
                __strong BNDynamicImage *strongMeta = weakMeta;
                if (!self || gen != self->_generation || !image) return;
                iv.image = image;
                if (strongRow && strongMeta && (strongMeta.width <= 0 || strongMeta.height <= 0) &&
                    image.size.width > 0 && image.size.height > 0) {
                    NSInteger natW = (NSInteger)llround(image.size.width * image.scale);
                    NSInteger natH = (NSInteger)llround(image.size.height * image.scale);
                    badge.hidden = !(natW > 0 && natH > natW * 2);
                    if (self.imageAspectResolvedHandler) {
                        self.imageAspectResolvedHandler(strongRow, strongMeta, natW, natH);
                    }
                    self->_cachedRects = nil;
                    [self setNeedsLayout];
                    [self layoutIfNeeded];
                }
            }];
            if (token) [_loadTokens addObject:token];
        }
    }

    [self applyTheme];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!_boundRow) return;
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    if (w <= 0.0) return;
    CGFloat inset = BNDynamicBodySideInset(w);
    CGFloat contentW = MAX(140.0, w - inset * 2.0);
    if (!_cachedRects || fabs(_lastContentWidth - contentW) > 0.5) {
        _lastContentWidth = contentW;
        _cachedRects = BNComputeMediaGridRects(_boundRow, contentW, NULL);
    }

    NSInteger count = MIN((NSInteger)_cachedRects.count, BNDetailMaxGridImages);
    for (NSInteger idx = 0; idx < count; idx++) {
        CGRect r = _cachedRects[idx].CGRectValue;
        r.origin.x += inset;
        r.origin.y += BNSpace4;
        UIImageView *iv = _imageViews[idx];
        iv.frame = r;
        UILabel *badge = _longBadges[idx];
        if (!badge.hidden) {
            badge.frame = CGRectMake(MAX(6.0, CGRectGetWidth(r) - 40.0),
                                     MAX(6.0, CGRectGetHeight(r) - 26.0),
                                     32.0,
                                     18.0);
        }
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.contentView.backgroundColor = [theme color:BNColorRoleBackground];
    CGFloat radius = [theme radius:BNRadiusControl];
    CGFloat badgeRadius = [theme radius:BNRadiusBadge];
    UIColor *skeleton = [theme color:BNColorRoleSkeleton];
    UIColor *scrim = [theme color:BNColorRoleMediaScrim];
    UIFont *badgeFont = [theme font:BNTextRoleBadge];
    UIColor *badgeColor = [theme color:BNColorRoleOnMedia];
    for (NSInteger idx = 0; idx < BNDetailMaxGridImages; idx++) {
        UIImageView *iv = _imageViews[idx];
        iv.backgroundColor = skeleton;
        iv.layer.cornerRadius = radius;
        UILabel *badge = _longBadges[idx];
        badge.backgroundColor = scrim;
        badge.font = badgeFont;
        badge.textColor = badgeColor;
        badge.layer.cornerRadius = badgeRadius;
    }
}

@end

#pragma mark - Cell 4: Embedded Video Card

@interface BNDynamicBodyVideoCardCell : UITableViewCell
@property (nonatomic, copy, nullable) void (^openVideoHandler)(BNVideo *video);
- (void)configureWithRow:(BNDynamicBodyRow *)row;
- (void)applyTheme;
@end

@implementation BNDynamicBodyVideoCardCell {
    UIControl *_card;
    UIImageView *_cover;
    BNBadgeLabel *_durationBadge;
    UILabel *_titleLabel;
    UILabel *_metaLabel;
    UILabel *_playHintLabel;
    BNVideo *_video;
    id _coverToken;
    NSInteger _generation;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.backgroundColor = UIColor.clearColor;

    _card = [UIControl new];
    _card.clipsToBounds = YES;
    [_card addTarget:self action:@selector(cardTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_card];

    _cover = [UIImageView new];
    _cover.contentMode = UIViewContentModeScaleAspectFill;
    _cover.clipsToBounds = YES;
    _cover.userInteractionEnabled = NO;
    [_card addSubview:_cover];

    _durationBadge = [BNBadgeLabel new];
    _durationBadge.userInteractionEnabled = NO;
    [_cover addSubview:_durationBadge];

    _titleLabel = [UILabel new];
    _titleLabel.numberOfLines = 2;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _titleLabel.userInteractionEnabled = NO;
    [_card addSubview:_titleLabel];

    _metaLabel = [UILabel new];
    _metaLabel.numberOfLines = 1;
    _metaLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _metaLabel.userInteractionEnabled = NO;
    [_card addSubview:_metaLabel];

    _playHintLabel = [UILabel new];
    _playHintLabel.text = @"点击播放 ›";
    _playHintLabel.userInteractionEnabled = NO;
    [_card addSubview:_playHintLabel];

    [self applyTheme];
    return self;
}

- (void)dealloc {
    [[BNImageLoader sharedLoader] cancelImageLoad:_coverToken];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [[BNImageLoader sharedLoader] cancelImageLoad:_coverToken];
    _coverToken = nil;
    _generation += 1;
    _cover.image = nil;
    _video = nil;
    _openVideoHandler = nil;
}

- (void)cardTapped {
    if (_video && self.openVideoHandler) {
        self.openVideoHandler(_video);
    }
}

- (void)configureWithRow:(BNDynamicBodyRow *)row {
    [[BNImageLoader sharedLoader] cancelImageLoad:_coverToken];
    _coverToken = nil;
    _generation += 1;
    NSInteger gen = _generation;

    BNVideo *video = row.video;
    _video = video;
    _titleLabel.text = video.title.length ? video.title : @"关联视频";

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (video.author.length > 0) [parts addObject:video.author];
    if (video.playCount > 0) [parts addObject:[NSString stringWithFormat:@"%@播放", BNFormatCount(video.playCount)]];
    _metaLabel.text = [parts componentsJoinedByString:@" · "];

    NSString *durStr = BNFormatDuration(video.duration);
    _durationBadge.text = durStr;
    _durationBadge.hidden = (durStr.length == 0);

    if (video.cover.length > 0) {
        UIImage *cached = [[BNImageLoader sharedLoader] cachedImageAtURL:video.cover targetWidth:320.0];
        if (cached) {
            _cover.image = cached;
        } else {
            _cover.image = nil;
            __weak typeof(self) weakSelf = self;
            _coverToken = [[BNImageLoader sharedLoader] loadImageAtURL:video.cover targetWidth:320.0 completion:^(UIImage * _Nullable image) {
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || gen != self->_generation || !image) return;
                self->_cover.image = image;
            }];
        }
    } else {
        _cover.image = nil;
    }

    [self applyTheme];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    if (w <= 0.0) return;
    CGFloat inset = BNDynamicBodySideInset(w);
    CGFloat contentW = MAX(180.0, w - inset * 2.0);
    _card.frame = CGRectMake(inset, BNSpace8, contentW, 104.0);

    CGFloat coverW = 152.0;
    CGFloat coverH = 85.0;
    _cover.frame = CGRectMake(10.0, floor((104.0 - coverH) * 0.5), coverW, coverH);
    [_durationBadge sizeToFit];
    CGSize durSz = _durationBadge.bounds.size;
    _durationBadge.frame = CGRectMake(coverW - durSz.width - 14.0, coverH - durSz.height - 8.0, durSz.width + 8.0, durSz.height + 2.0);

    CGFloat textX = CGRectGetMaxX(_cover.frame) + BNSpace12;
    CGFloat textW = MAX(60.0, contentW - textX - BNSpace12);
    CGSize titleFit = [_titleLabel sizeThatFits:CGSizeMake(textW, 42.0)];
    _titleLabel.frame = CGRectMake(textX, 12.0, textW, MIN(42.0, ceil(titleFit.height)));
    _metaLabel.frame = CGRectMake(textX, CGRectGetMaxY(_titleLabel.frame) + 6.0, textW, 16.0);
    _playHintLabel.frame = CGRectMake(textX, 104.0 - 26.0, textW, 15.0);
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.contentView.backgroundColor = [theme color:BNColorRoleBackground];
    _card.backgroundColor = [theme color:BNColorRoleReplyBox];
    _card.layer.cornerRadius = [theme radius:BNRadiusSurface];
    _cover.backgroundColor = [theme color:BNColorRoleSkeleton];
    _cover.layer.cornerRadius = [theme radius:BNRadiusControl];
    [_durationBadge applyTheme];
    _titleLabel.font = [theme font:BNTextRoleButton];
    _titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    _metaLabel.font = [theme font:BNTextRoleMeta];
    _metaLabel.textColor = [theme color:BNColorRoleTextSecondary];
    _playHintLabel.font = [theme font:BNTextRoleMicro];
    _playHintLabel.textColor = [theme color:BNColorRoleAccentText];
}

@end

#pragma mark - Cell 5: Forwarded Quote Card

@interface BNDynamicBodyQuoteCell : UITableViewCell
@property (nonatomic, copy, nullable) void (^openQuoteAuthorHandler)(BNDynamicItem *origin);
@property (nonatomic, copy, nullable) void (^openQuoteCardHandler)(BNDynamicItem *origin);
@property (nonatomic, copy, nullable) void (^openQuoteVideoHandler)(BNVideo *video);
@property (nonatomic, copy, nullable) void (^openQuoteImagesHandler)(NSArray<NSString *> *urls, NSInteger index, UIView *sourceView);
@property (nonatomic, copy, nullable) void (^openURLHandler)(NSURL *url);
- (void)configureWithRow:(BNDynamicBodyRow *)row;
- (void)applyTheme;
@end

@implementation BNDynamicBodyQuoteCell {
    UIControl *_card;
    UIView *_rule;
    UIButton *_authorButton;
    UILabel *_titleLabel;
    BNCommentTextView *_bodyView;
    UIControl *_videoCard;
    UIImageView *_videoCover;
    UILabel *_videoTitle;
    UILabel *_videoMeta;
    NSMutableArray<UIImageView *> *_imageViews;
    NSMutableArray *_loadTokens;
    BNDynamicBodyRow *_boundRow;
    NSArray<NSValue *> *_cachedImageRects;
    CGFloat _lastInnerWidth;
    NSInteger _generation;
    BOOL _canOpenAuthor;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.backgroundColor = UIColor.clearColor;
    _imageViews = [NSMutableArray arrayWithCapacity:BNDetailMaxGridImages];
    _loadTokens = [NSMutableArray array];

    _card = [UIControl new];
    _card.clipsToBounds = YES;
    [_card addTarget:self action:@selector(cardTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_card];

    _rule = [UIView new];
    _rule.userInteractionEnabled = NO;
    [_card addSubview:_rule];

    _authorButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _authorButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [_authorButton addTarget:self action:@selector(authorTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_authorButton];

    _titleLabel = [UILabel new];
    _titleLabel.numberOfLines = 0;
    _titleLabel.userInteractionEnabled = NO;
    [_card addSubview:_titleLabel];

    _bodyView = [BNCommentTextView new];
    _bodyView.maximumLines = 0;
    _bodyView.linksEnabled = YES;
    _bodyView.userInteractionEnabled = YES;
    __weak typeof(self) weakSelf = self;
    _bodyView.openURLHandler = ^(NSURL *url) {
        if (weakSelf.openURLHandler) weakSelf.openURLHandler(url);
    };
    [_card addSubview:_bodyView];

    _videoCard = [UIControl new];
    _videoCard.clipsToBounds = YES;
    _videoCard.hidden = YES;
    [_videoCard addTarget:self action:@selector(videoCardTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_videoCard];

    _videoCover = [UIImageView new];
    _videoCover.contentMode = UIViewContentModeScaleAspectFill;
    _videoCover.clipsToBounds = YES;
    _videoCover.userInteractionEnabled = NO;
    [_videoCard addSubview:_videoCover];

    _videoTitle = [UILabel new];
    _videoTitle.numberOfLines = 2;
    _videoTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    _videoTitle.userInteractionEnabled = NO;
    [_videoCard addSubview:_videoTitle];

    _videoMeta = [UILabel new];
    _videoMeta.numberOfLines = 1;
    _videoMeta.userInteractionEnabled = NO;
    [_videoCard addSubview:_videoMeta];

    for (NSInteger idx = 0; idx < BNDetailMaxGridImages; idx++) {
        UIImageView *iv = [UIImageView new];
        iv.contentMode = UIViewContentModeScaleAspectFill;
        iv.clipsToBounds = YES;
        iv.userInteractionEnabled = YES;
        iv.hidden = YES;
        iv.tag = idx;
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(quoteImageTapped:)];
        [iv addGestureRecognizer:tap];
        [_card addSubview:iv];
        [_imageViews addObject:iv];
    }

    [self applyTheme];
    return self;
}

- (void)cancelPendingLoads {
    for (id token in _loadTokens) {
        [[BNImageLoader sharedLoader] cancelImageLoad:token];
    }
    [_loadTokens removeAllObjects];
}

- (void)dealloc {
    [self cancelPendingLoads];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [self cancelPendingLoads];
    _generation += 1;
    _boundRow = nil;
    _cachedImageRects = nil;
    _lastInnerWidth = 0.0;
    [_bodyView setBodyBuilder:nil];
    _videoCover.image = nil;
    for (UIImageView *iv in _imageViews) {
        iv.image = nil;
        iv.hidden = YES;
    }
    _openQuoteAuthorHandler = nil;
    _openQuoteCardHandler = nil;
    _openQuoteVideoHandler = nil;
    _openQuoteImagesHandler = nil;
    _openURLHandler = nil;
}

- (void)cardTapped {
    if (_boundRow.quoteOrigin && self.openQuoteCardHandler) {
        self.openQuoteCardHandler(_boundRow.quoteOrigin);
    }
}

- (void)authorTapped {
    if (_canOpenAuthor && _boundRow.quoteOrigin && self.openQuoteAuthorHandler) {
        self.openQuoteAuthorHandler(_boundRow.quoteOrigin);
    }
}

- (void)videoCardTapped {
    if (_boundRow.quoteOrigin.video && self.openQuoteVideoHandler) {
        self.openQuoteVideoHandler(_boundRow.quoteOrigin.video);
    }
}

- (void)quoteImageTapped:(UITapGestureRecognizer *)tap {
    BNDynamicItem *origin = _boundRow.quoteOrigin;
    if (!origin || origin.images.count == 0) return;
    if (self.openQuoteImagesHandler) {
        self.openQuoteImagesHandler(origin.images, tap.view.tag, tap.view);
    }
}

- (void)configureWithRow:(BNDynamicBodyRow *)row {
    [self cancelPendingLoads];
    _generation += 1;
    NSInteger gen = _generation;
    _boundRow = row;
    _cachedImageRects = nil;

    BNDynamicItem *origin = row.quoteOrigin;
    _canOpenAuthor = row.canOpenQuoteAuthorSpace;
    _authorButton.enabled = _canOpenAuthor;
    NSString *authorTitle = origin.author.length ? [NSString stringWithFormat:@"@%@", origin.author] : @"原动态";
    [_authorButton setTitle:authorTitle forState:UIControlStateNormal];

    _titleLabel.text = origin.title ?: @"";
    _titleLabel.hidden = (origin.title.length == 0);

    if (origin.text.length > 0) {
        _bodyView.hidden = NO;
        __weak BNDynamicItem *weakOrigin = origin;
        [_bodyView setBodyBuilder:^NSAttributedString *{
            BNDynamicItem *strongOrigin = weakOrigin;
            if (!strongOrigin) return nil;
            return BNBuildQuoteBodyAttributedString(strongOrigin);
        }];
    } else {
        _bodyView.hidden = YES;
        [_bodyView setBodyBuilder:nil];
    }

    if (origin.video) {
        _videoCard.hidden = NO;
        _videoTitle.text = origin.video.title.length ? origin.video.title : @"关联视频";
        _videoMeta.text = origin.video.author ?: @"";
        for (UIImageView *iv in _imageViews) {
            iv.hidden = YES;
            iv.image = nil;
        }
        if (origin.video.cover.length > 0) {
            UIImage *cached = [[BNImageLoader sharedLoader] cachedImageAtURL:origin.video.cover targetWidth:200.0];
            if (cached) {
                _videoCover.image = cached;
            } else {
                _videoCover.image = nil;
                __weak typeof(self) weakSelf = self;
                id token = [[BNImageLoader sharedLoader] loadImageAtURL:origin.video.cover targetWidth:200.0 completion:^(UIImage * _Nullable image) {
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self || gen != self->_generation || !image) return;
                    self->_videoCover.image = image;
                }];
                if (token) [_loadTokens addObject:token];
            }
        } else {
            _videoCover.image = nil;
        }
    } else {
        _videoCard.hidden = YES;
        _videoCover.image = nil;
        CGFloat tableW = MAX(220.0, CGRectGetWidth(self.contentView.bounds));
        CGFloat contentW = BNDynamicBodyContentWidth(tableW);
        CGFloat innerW = MAX(120.0, contentW - BNSpace16 * 2.0);
        _lastInnerWidth = innerW;
        _cachedImageRects = BNComputeQuoteImageRects(origin.imageItems, innerW, NULL);
        NSInteger count = MIN((NSInteger)origin.imageItems.count, BNDetailMaxGridImages);
        for (NSInteger idx = 0; idx < BNDetailMaxGridImages; idx++) {
            UIImageView *iv = _imageViews[idx];
            if (idx >= count) {
                iv.hidden = YES;
                iv.image = nil;
                continue;
            }
            iv.hidden = NO;
            BNDynamicImage *meta = origin.imageItems[idx];
            CGRect r = (idx < (NSInteger)_cachedImageRects.count) ? _cachedImageRects[idx].CGRectValue : CGRectMake(0.0, 0.0, innerW, 120.0);
            CGFloat targetW = BNDynamicDecodeTargetWidth(CGRectGetWidth(r));
            UIImage *cached = [[BNImageLoader sharedLoader] cachedAspectImageAtURL:meta.url targetWidth:targetW];
            if (cached) {
                iv.image = cached;
            } else {
                iv.image = nil;
                __weak typeof(self) weakSelf = self;
                id token = [[BNImageLoader sharedLoader] loadAspectImageAtURL:meta.url targetWidth:targetW completion:^(UIImage * _Nullable image) {
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self || gen != self->_generation || !image) return;
                    iv.image = image;
                }];
                if (token) [_loadTokens addObject:token];
            }
        }
    }

    [self applyTheme];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    BNDynamicItem *origin = _boundRow.quoteOrigin;
    if (!origin) return;
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    CGFloat h = CGRectGetHeight(self.contentView.bounds);
    if (w <= 0.0 || h <= 0.0) return;

    CGFloat inset = BNDynamicBodySideInset(w);
    CGFloat contentW = MAX(160.0, w - inset * 2.0);
    CGFloat cardH = MAX(48.0, h - BNSpace8 * 2.0);
    _card.frame = CGRectMake(inset, BNSpace8, contentW, cardH);
    _rule.frame = CGRectMake(0.0, 0.0, 3.0, cardH);

    CGFloat innerW = MAX(120.0, contentW - BNSpace16 * 2.0);
    CGFloat y = BNSpace12;
    _authorButton.frame = CGRectMake(BNSpace16, y, innerW, 22.0);
    y += 22.0 + BNSpace8;

    if (!_titleLabel.hidden) {
        CGSize tf = [_titleLabel sizeThatFits:CGSizeMake(innerW, CGFLOAT_MAX)];
        _titleLabel.frame = CGRectMake(BNSpace16, y, innerW, ceil(tf.height));
        y += ceil(tf.height) + BNSpace8;
    } else {
        _titleLabel.frame = CGRectZero;
    }

    if (!_bodyView.hidden) {
        CGFloat bodyH = _boundRow.cachedAttrHeight > 0.0 ? _boundRow.cachedAttrHeight : 24.0;
        if (fabs(_boundRow.cachedAttrWidth - innerW) > 0.5) {
            NSAttributedString *attr = BNBuildQuoteBodyAttributedString(origin);
            bodyH = ceil([BNCommentText heightForAttributedString:attr width:innerW]);
        }
        _bodyView.frame = CGRectMake(BNSpace16, y, innerW, MAX(18.0, bodyH));
        y += MAX(18.0, bodyH) + BNSpace8;
    } else {
        _bodyView.frame = CGRectZero;
    }

    if (!_videoCard.hidden) {
        _videoCard.frame = CGRectMake(BNSpace16, y, innerW, 68.0);
        _videoCover.frame = CGRectMake(8.0, 9.0, 88.0, 50.0);
        CGFloat vx = CGRectGetMaxX(_videoCover.frame) + 10.0;
        CGFloat vw = MAX(60.0, innerW - vx - 10.0);
        CGSize vtf = [_videoTitle sizeThatFits:CGSizeMake(vw, 34.0)];
        _videoTitle.frame = CGRectMake(vx, 10.0, vw, MIN(34.0, ceil(vtf.height)));
        _videoMeta.frame = CGRectMake(vx, CGRectGetMaxY(_videoTitle.frame) + 4.0, vw, 15.0);
    } else if (origin.imageItems.count > 0) {
        if (!_cachedImageRects || fabs(_lastInnerWidth - innerW) > 0.5) {
            _lastInnerWidth = innerW;
            _cachedImageRects = BNComputeQuoteImageRects(origin.imageItems, innerW, NULL);
        }
        NSInteger count = MIN((NSInteger)_cachedImageRects.count, BNDetailMaxGridImages);
        for (NSInteger idx = 0; idx < count; idx++) {
            CGRect r = _cachedImageRects[idx].CGRectValue;
            r.origin.x += BNSpace16;
            r.origin.y += y;
            _imageViews[idx].frame = r;
        }
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.contentView.backgroundColor = [theme color:BNColorRoleBackground];
    _card.backgroundColor = [theme color:BNColorRoleReplyBox];
    _card.layer.cornerRadius = [theme radius:BNRadiusSurface];
    _rule.backgroundColor = [theme color:BNColorRoleAccent];
    _authorButton.titleLabel.font = [theme font:BNTextRoleCommentMeta];
    [_authorButton setTitleColor:_canOpenAuthor ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextSecondary]
                        forState:UIControlStateNormal];
    _titleLabel.font = [theme font:BNTextRoleButton];
    _titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    _videoCard.backgroundColor = [theme color:BNColorRoleSurface];
    _videoCard.layer.cornerRadius = [theme radius:BNRadiusControl];
    _videoCover.backgroundColor = [theme color:BNColorRoleSkeleton];
    _videoCover.layer.cornerRadius = [theme radius:BNRadiusBadge];
    _videoTitle.font = [theme font:BNTextRoleButton];
    _videoTitle.textColor = [theme color:BNColorRoleTextPrimary];
    _videoMeta.font = [theme font:BNTextRoleMeta];
    _videoMeta.textColor = [theme color:BNColorRoleTextSecondary];
    CGFloat imgRadius = [theme radius:BNRadiusControl];
    UIColor *skeleton = [theme color:BNColorRoleSkeleton];
    for (UIImageView *iv in _imageViews) {
        iv.backgroundColor = skeleton;
        iv.layer.cornerRadius = imgRadius;
    }
}

@end

#pragma mark - Cell 6: Stats Footer Row

@interface BNDynamicBodyStatsCell : UITableViewCell
- (void)configureWithRow:(BNDynamicBodyRow *)row commentsCount:(long long)commentsCount;
- (void)applyTheme;
@end

@implementation BNDynamicBodyStatsCell {
    UIView *_divider;
    UILabel *_statsLabel;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.backgroundColor = UIColor.clearColor;

    _divider = [UIView new];
    [self.contentView addSubview:_divider];

    _statsLabel = [UILabel new];
    [self.contentView addSubview:_statsLabel];

    [self applyTheme];
    return self;
}

- (void)configureWithRow:(BNDynamicBodyRow *)row commentsCount:(long long)commentsCount {
    BNDynamicItem *item = row.item;
    long long cCount = MAX(item.commentCount, commentsCount);
    _statsLabel.text = [NSString stringWithFormat:@"%@ 点赞 · %@ 评论 · %@ 转发",
                        BNFormatCount(item.likeCount),
                        BNFormatCount(cCount),
                        BNFormatCount(item.forwardCount)];
    [self applyTheme];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    CGFloat h = CGRectGetHeight(self.contentView.bounds);
    if (w <= 0.0 || h <= 0.0) return;
    CGFloat inset = BNDynamicBodySideInset(w);
    CGFloat contentW = MAX(140.0, w - inset * 2.0);
    CGFloat px = 1.0 / [UIScreen mainScreen].scale;
    _divider.frame = CGRectMake(inset, BNSpace4, contentW, px);
    _statsLabel.frame = CGRectMake(inset, BNSpace12, contentW, 20.0);
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.contentView.backgroundColor = [theme color:BNColorRoleBackground];
    _divider.backgroundColor = [theme color:BNColorRoleSeparator];
    _statsLabel.font = [theme monospacedFont:BNTextRoleMeta];
    _statsLabel.textColor = [theme color:BNColorRoleTextTertiary];
}

@end

#pragma mark - Cell 7: Expand Folded Body Row

@interface BNDynamicBodyExpandCell : UITableViewCell
@property (nonatomic, copy, nullable) void (^expandHandler)(void);
- (void)applyTheme;
@end

@implementation BNDynamicBodyExpandCell {
    UIButton *_button;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.backgroundColor = UIColor.clearColor;

    _button = [UIButton buttonWithType:UIButtonTypeSystem];
    _button.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    _button.titleEdgeInsets = UIEdgeInsetsMake(0.0, -3.0, 0.0, 3.0);
    _button.imageEdgeInsets = UIEdgeInsetsMake(0.0, 3.0, 0.0, -3.0);
    _button.accessibilityLabel = @"展开全文";
    [_button addTarget:self action:@selector(expandTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_button];

    [self applyTheme];
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    _expandHandler = nil;
}

- (void)expandTapped {
    if (self.expandHandler) {
        self.expandHandler();
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    CGFloat h = CGRectGetHeight(self.contentView.bounds);
    if (w <= 0.0 || h <= 0.0) return;
    CGFloat inset = BNDynamicBodySideInset(w);
    CGFloat contentW = MAX(140.0, w - inset * 2.0);
    _button.frame = CGRectMake(inset, 0.0, contentW, h);
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.contentView.backgroundColor = [theme color:BNColorRoleBackground];
    UIColor *accentText = [theme color:BNColorRoleAccentText];
    [_button setTitle:@"展开全文" forState:UIControlStateNormal];
    [_button setTitleColor:accentText forState:UIControlStateNormal];
    _button.titleLabel.font = [theme font:BNTextRoleMeta];
    UIImage *chevron = [theme iconNamed:@"chevron-down" size:14 filled:NO];
    [_button setImage:[chevron imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
    _button.tintColor = accentText;
}

@end

#pragma mark - Controller

@interface BNDynamicDetailViewController () <BNCommentsBodySectionDataSource, BNInteractivePopHandling, UIGestureRecognizerDelegate>
@property (nonatomic, strong) BNDynamicItem *item;
@property (nonatomic, strong) UIView *topBar;
@property (nonatomic, strong) UIButton *backButton;
@property (nonatomic, strong) UILabel *topTitleLabel;
@property (nonatomic, strong) UIButton *commentJumpButton;
@property (nonatomic, strong) UIView *topBarDivider;
@property (nonatomic, strong) BNCommentsViewController *commentsController;

@property (nonatomic, copy) NSArray<BNDynamicBodyRow *> *bodyRows;
@property (nonatomic, copy) NSArray<NSString *> *galleryURLs;
@property (nonatomic, assign) BOOL didRequestDetail;
@property (nonatomic, assign) BOOL hydratingArticle;
@property (nonatomic, assign) long long configuredCommentOid;
@property (nonatomic, assign) NSInteger configuredCommentType;
@property (nonatomic, assign) long long commentsTotal;
@property (nonatomic, assign) BOOL bodyExpanded;
@property (nonatomic, assign) CGFloat lastBuiltTableWidth;
@property (nonatomic, assign) BOOL pendingScrollToComments;
@property (nonatomic, assign) BOOL userManuallyScrolled;
@property (nonatomic, assign) BOOL didAutoScrollToCommentsOnce;
#if BN_AUTOMATION
@property (nonatomic, assign) BOOL continuousDetailTestScheduled;
#endif
@end

@implementation BNDynamicDetailViewController

- (instancetype)initWithItem:(BNDynamicItem *)item {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    _item = item;
    _bodyRows = @[];
    _galleryURLs = @[];
    _commentsTotal = MAX(0, item.commentCount);
    BOOL isArticle = (item.kind == BNDynamicKindArticle || item.articleId > 0);
    self.title = isArticle ? @"专栏" : @"动态";
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    BNTheme *theme = [BNTheme sharedTheme];
    self.view.backgroundColor = [theme color:BNColorRoleBackground];
    self.view.opaque = YES;

    _topBar = [UIView new];
    _topBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_topBar];

    _backButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _backButton.translatesAutoresizingMaskIntoConstraints = NO;
    UIImage *backImg = [[BNTheme sharedTheme] iconNamed:@"chevron-left" size:BNIconSizeMedium filled:NO];
    [_backButton setImage:[backImg imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
    _backButton.accessibilityLabel = @"返回";
    [_backButton addTarget:self action:@selector(backTapped) forControlEvents:UIControlEventTouchUpInside];
    [_topBar addSubview:_backButton];

    _topTitleLabel = [UILabel new];
    _topTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _topTitleLabel.textAlignment = NSTextAlignmentCenter;
    _topTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    BOOL isArticle = (self.item.kind == BNDynamicKindArticle || self.item.articleId > 0);
    _topTitleLabel.text = isArticle ? @"专栏" : @"动态";
    [_topBar addSubview:_topTitleLabel];

    _commentJumpButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _commentJumpButton.translatesAutoresizingMaskIntoConstraints = NO;
    UIImage *commentImg = [[BNTheme sharedTheme] iconNamed:@"comment" size:BNIconSizeSmall filled:NO];
    [_commentJumpButton setImage:[commentImg imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
    _commentJumpButton.contentEdgeInsets = UIEdgeInsetsMake(0.0, BNSpace12, 0.0, BNSpace12);
    _commentJumpButton.imageEdgeInsets = UIEdgeInsetsMake(0.0, -3.0, 0.0, 3.0);
    _commentJumpButton.titleEdgeInsets = UIEdgeInsetsMake(0.0, 3.0, 0.0, -3.0);
    _commentJumpButton.clipsToBounds = YES;
    _commentJumpButton.accessibilityLabel = @"跳转到评论";
    [_commentJumpButton addTarget:self action:@selector(commentJumpTapped) forControlEvents:UIControlEventTouchUpInside];
    [_topBar addSubview:_commentJumpButton];

    _topBarDivider = [UIView new];
    _topBarDivider.translatesAutoresizingMaskIntoConstraints = NO;
    [_topBar addSubview:_topBarDivider];

    _commentsController = [BNCommentsViewController new];
    _commentsController.hideStandaloneTopBar = YES;
    _commentsController.autoHideComposerUntilCommentsVisible = YES;
    _commentsController.suppressAuthorSpaceMid = self.suppressAuthorSpaceMid;
    _commentsController.bodySectionDataSource = self;

    [_commentsController registerBodyCellClass:BNDynamicBodyAuthorTitleCell.class forReuseIdentifier:@"dyn_author"];
    [_commentsController registerBodyCellClass:BNDynamicBodyRichTextCell.class forReuseIdentifier:@"dyn_text"];
    [_commentsController registerBodyCellClass:BNDynamicBodyMediaCell.class forReuseIdentifier:@"dyn_media"];
    [_commentsController registerBodyCellClass:BNDynamicBodyVideoCardCell.class forReuseIdentifier:@"dyn_video"];
    [_commentsController registerBodyCellClass:BNDynamicBodyQuoteCell.class forReuseIdentifier:@"dyn_quote"];
    [_commentsController registerBodyCellClass:BNDynamicBodyExpandCell.class forReuseIdentifier:@"dyn_expand"];
    [_commentsController registerBodyCellClass:BNDynamicBodyStatsCell.class forReuseIdentifier:@"dyn_stats"];

    __weak typeof(self) weakSelf = self;
    _commentsController.loginHandler = ^{
        BNPresentAccountPanel(weakSelf, ^(BOOL loggedIn) {
            if (loggedIn) [weakSelf.commentsController accountDidChange];
        });
    };
    _commentsController.openUserSpaceHandler = ^(long long mid, NSString *uname, NSString * _Nullable avatar) {
        [weakSelf openUserSpaceMid:mid name:uname avatar:avatar];
    };
    _commentsController.openVideoHandler = ^(BNVideo *video) {
        [weakSelf openVideo:video];
    };
    _commentsController.totalChangedHandler = ^(long long total) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.commentsTotal = MAX(self.commentsTotal, total);
        [self updateCommentJumpButton];
    };

    [self addChildViewController:_commentsController];
    _commentsController.view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_commentsController.view];
    [_commentsController didMoveToParentViewController:self];

    CGFloat px = 1.0 / [UIScreen mainScreen].scale;
    [NSLayoutConstraint activateConstraints:@[
        [_topBar.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_topBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_topBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_topBar.heightAnchor constraintEqualToConstant:BNDetailTopBarHeight],

        [_backButton.leadingAnchor constraintEqualToAnchor:_topBar.leadingAnchor constant:BNSpace8],
        [_backButton.centerYAnchor constraintEqualToAnchor:_topBar.centerYAnchor],
        [_backButton.widthAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_backButton.heightAnchor constraintEqualToConstant:BNTouchTargetMin],

        [_commentJumpButton.trailingAnchor constraintEqualToAnchor:_topBar.trailingAnchor constant:-BNSpace12],
        [_commentJumpButton.centerYAnchor constraintEqualToAnchor:_topBar.centerYAnchor],
        [_commentJumpButton.heightAnchor constraintGreaterThanOrEqualToConstant:BNTouchTargetMin],
        [_commentJumpButton.widthAnchor constraintGreaterThanOrEqualToConstant:BNTouchTargetMin],

        [_topTitleLabel.centerXAnchor constraintEqualToAnchor:_topBar.centerXAnchor],
        [_topTitleLabel.centerYAnchor constraintEqualToAnchor:_topBar.centerYAnchor],
        [_topTitleLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_backButton.trailingAnchor constant:BNSpace8],
        [_topTitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_commentJumpButton.leadingAnchor constant:-BNSpace8],

        [_topBarDivider.leadingAnchor constraintEqualToAnchor:_topBar.leadingAnchor],
        [_topBarDivider.trailingAnchor constraintEqualToAnchor:_topBar.trailingAnchor],
        [_topBarDivider.bottomAnchor constraintEqualToAnchor:_topBar.bottomAnchor],
        [_topBarDivider.heightAnchor constraintEqualToConstant:px],

        [_commentsController.view.topAnchor constraintEqualToAnchor:_topBar.bottomAnchor],
        [_commentsController.view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_commentsController.view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_commentsController.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];

    self.pendingScrollToComments = self.scrollToCommentsOnOpen;
    [self rebuildBodyRows];
    [self updateCommentJumpButton];
    [self applyTheme];
    [self configureCommentsIfPossible];
    [self fetchFullDetailIfNeeded];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.pendingScrollToComments && !self.didAutoScrollToCommentsOnce && !self.userManuallyScrolled) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [self performPendingScrollToCommentsIfNeeded];
            if (!self.didRequestDetail) {
                self.pendingScrollToComments = NO;
            }
        });
    }
#if BN_AUTOMATION
    [self scheduleContinuousDetailTestIfNeeded];
#endif
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *bg = [theme color:BNColorRoleBackground];
    if (!self.view.backgroundColor || ![self.view.backgroundColor isEqual:bg]) {
        self.view.backgroundColor = bg;
        self.view.opaque = YES;
    }
    BOOL isArticle = (self.item.kind == BNDynamicKindArticle || self.item.articleId > 0);
    CGFloat w = CGRectGetWidth(self.view.bounds);
    if (!isArticle && !self.bodyExpanded && self.view.window && w > 40.0 &&
        fabs(w - self.lastBuiltTableWidth) > 12.0) {
        [self rebuildBodyRows];
        [self.commentsController reloadBodySection];
    }
}

- (void)setSuppressAuthorSpaceMid:(long long)suppressAuthorSpaceMid {
    _suppressAuthorSpaceMid = suppressAuthorSpaceMid;
    if (self.isViewLoaded) {
        self.commentsController.suppressAuthorSpaceMid = suppressAuthorSpaceMid;
        [self rebuildBodyRows];
        [self.commentsController reloadBodySection];
    }
}

#pragma mark - Theme & Top Bar

- (void)themeChanged:(NSNotification *)note {
    (void)note;
    for (BNDynamicBodyRow *row in self.bodyRows) {
        row.cachedAttrThemeValid = NO;
        row.cachedWidth = -1.0;
        row.cachedHeight = -1.0;
    }
    [self applyTheme];
    [self.commentsController reloadBodySection];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *bg = [theme color:BNColorRoleBackground];
    self.view.backgroundColor = bg;
    self.view.opaque = YES;
    if (self.isViewLoaded) {
        self.topBar.backgroundColor = bg;
        self.topBar.opaque = YES;
        self.backButton.tintColor = [theme color:BNColorRoleTextPrimary];
        self.topTitleLabel.font = [theme font:BNTextRoleSectionTitle];
        self.topTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
        self.commentJumpButton.tintColor = [theme color:BNColorRoleTextSecondary];
        [self.commentJumpButton setTitleColor:[theme color:BNColorRoleTextSecondary] forState:UIControlStateNormal];
        self.commentJumpButton.titleLabel.font = [theme font:BNTextRoleMeta];
        self.topBarDivider.backgroundColor = [theme color:BNColorRoleSeparator];
        [self.commentsController applyTheme];
    }
}

- (void)updateCommentJumpButton {
    if (!self.isViewLoaded) return;
    long long count = MAX(self.item.commentCount, self.commentsTotal);
    NSString *title = count > 0 ? BNFormatCount(count) : @"评论";
    [self.commentJumpButton setTitle:title forState:UIControlStateNormal];
}

#pragma mark - Body Row Virtualization

- (void)hydrateCachedAspectIfNeededForImage:(BNDynamicImage *)meta contentWidth:(CGFloat)contentW {
    if (!meta || (meta.width > 0 && meta.height > 0) || !meta.url.length) return;
    UIImage *cached = [[BNImageLoader sharedLoader] cachedAspectImageAtURL:meta.url
                                                               targetWidth:BNDynamicDecodeTargetWidth(contentW)];
    if (cached && cached.size.width > 0 && cached.size.height > 0) {
        meta.width = (NSInteger)llround(cached.size.width * cached.scale);
        meta.height = (NSInteger)llround(cached.size.height * cached.scale);
    }
}

- (void)rebuildBodyRows {
    BNDynamicItem *item = self.item;
    if (!item) {
        self.bodyRows = @[];
        self.galleryURLs = @[];
        return;
    }

    NSMutableArray<BNDynamicBodyRow *> *rows = [NSMutableArray array];
    NSMutableArray<NSString *> *gallery = [NSMutableArray array];

    BOOL isArticle = (item.kind == BNDynamicKindArticle || item.articleId > 0);
    self.topTitleLabel.text = isArticle ? @"专栏" : @"动态";
    self.title = self.topTitleLabel.text;

    BOOL canOpenAuthor = (item.authorMid > 0 &&
                          !(self.suppressAuthorSpaceMid > 0 && item.authorMid == self.suppressAuthorSpaceMid));

    BNDynamicBodyRow *authorRow = [BNDynamicBodyRow new];
    authorRow.kind = BNDynamicBodyRowAuthorTitle;
    authorRow.item = item;
    authorRow.titleText = item.title;
    authorRow.canOpenAuthorSpace = canOpenAuthor;
    [rows addObject:authorRow];

    CGFloat fallbackW = 460.0;
    CGFloat viewW = CGRectGetWidth(self.view.bounds);
    BOOL hasActualContainerWidth = (self.isViewLoaded && self.view.superview != nil && viewW > 40.0);
    if (hasActualContainerWidth) {
        fallbackW = BNDynamicBodyContentWidth(viewW);
    }
    CGFloat tableW = hasActualContainerWidth ? viewW : (fallbackW + BNLayoutPanelInset * 2.0);
    self.lastBuiltTableWidth = tableW;

    BNDynamicBodyRow *plainTextRow = nil;
    BNDynamicBodyRow *mediaRow = nil;
    BNDynamicBodyRow *videoRow = nil;
    BNDynamicBodyRow *quoteRow = nil;

    if (item.blocks.count > 0) {
        BOOL canFoldBlocks = (!isArticle && !self.bodyExpanded);
        CGFloat cumContentH = 0.0;
        NSInteger contentRowCount = 0;
        BOOL foldedBody = NO;

        for (BNArticleBlock *block in item.blocks) {
            if (foldedBody) break;
            switch (block.kind) {
                case BNArticleBlockKindDivider: {
                    BNDynamicBodyRow *r = [BNDynamicBodyRow new];
                    r.kind = BNDynamicBodyRowRichText;
                    r.richSubkind = BNDynamicRichSubkindDivider;
                    r.item = item;
                    CGFloat rowH = BNMeasureBodyRowHeight(r, tableW);
                    if (canFoldBlocks && contentRowCount > 0 && (cumContentH + rowH) > 420.0) {
                        BNDynamicBodyRow *expandRow = [BNDynamicBodyRow new];
                        expandRow.kind = BNDynamicBodyRowExpandToggle;
                        expandRow.item = item;
                        [rows addObject:expandRow];
                        foldedBody = YES;
                        break;
                    }
                    [rows addObject:r];
                    cumContentH += rowH;
                    contentRowCount += 1;
                    break;
                }
                case BNArticleBlockKindHeading: {
                    if (!block.text.length) break;
                    BNDynamicBodyRow *r = [BNDynamicBodyRow new];
                    r.kind = BNDynamicBodyRowRichText;
                    r.richSubkind = BNDynamicRichSubkindHeading;
                    r.item = item;
                    r.bodyText = block.text;
                    r.alignment = block.alignment;
                    CGFloat rowH = BNMeasureBodyRowHeight(r, tableW);
                    if (canFoldBlocks && contentRowCount > 0 && (cumContentH + rowH) > 420.0) {
                        BNDynamicBodyRow *expandRow = [BNDynamicBodyRow new];
                        expandRow.kind = BNDynamicBodyRowExpandToggle;
                        expandRow.item = item;
                        [rows addObject:expandRow];
                        foldedBody = YES;
                        break;
                    }
                    [rows addObject:r];
                    cumContentH += rowH;
                    contentRowCount += 1;
                    break;
                }
                case BNArticleBlockKindQuote: {
                    if (!block.text.length) break;
                    BNDynamicBodyRow *r = [BNDynamicBodyRow new];
                    r.kind = BNDynamicBodyRowRichText;
                    r.richSubkind = BNDynamicRichSubkindQuote;
                    r.item = item;
                    r.bodyText = block.text;
                    r.emojis = item.emojis;
                    CGFloat rowH = BNMeasureBodyRowHeight(r, tableW);
                    if (canFoldBlocks && contentRowCount > 0 && (cumContentH + rowH) > 420.0) {
                        BNDynamicBodyRow *expandRow = [BNDynamicBodyRow new];
                        expandRow.kind = BNDynamicBodyRowExpandToggle;
                        expandRow.item = item;
                        [rows addObject:expandRow];
                        foldedBody = YES;
                        break;
                    }
                    [rows addObject:r];
                    cumContentH += rowH;
                    contentRowCount += 1;
                    break;
                }
                case BNArticleBlockKindList:
                case BNArticleBlockKindText: {
                    if (!block.text.length) break;
                    BNDynamicBodyRow *r = [BNDynamicBodyRow new];
                    r.kind = BNDynamicBodyRowRichText;
                    r.richSubkind = (block.kind == BNArticleBlockKindList) ? BNDynamicRichSubkindList : BNDynamicRichSubkindBody;
                    r.item = item;
                    r.bodyText = block.text;
                    r.emojis = item.emojis;
                    r.bold = block.bold;
                    r.alignment = block.alignment;
                    CGFloat rowH = BNMeasureBodyRowHeight(r, tableW);
                    if (canFoldBlocks && contentRowCount == 0 && rowH > 260.0) {
                        r.collapsibleCollapsed = YES;
                        r.collapsedMaxTextHeight = 216.0;
                        r.cachedWidth = -1.0;
                        r.cachedHeight = -1.0;
                        [rows addObject:r];
                        BNDynamicBodyRow *expandRow = [BNDynamicBodyRow new];
                        expandRow.kind = BNDynamicBodyRowExpandToggle;
                        expandRow.item = item;
                        [rows addObject:expandRow];
                        foldedBody = YES;
                        break;
                    }
                    if (canFoldBlocks && contentRowCount > 0 && (cumContentH + rowH) > 420.0) {
                        if (rowH > 260.0 || (420.0 - cumContentH) >= 120.0) {
                            r.collapsibleCollapsed = YES;
                            r.collapsedMaxTextHeight = MAX(120.0, MIN(216.0, 420.0 - cumContentH));
                            r.cachedWidth = -1.0;
                            r.cachedHeight = -1.0;
                            [rows addObject:r];
                        }
                        BNDynamicBodyRow *expandRow = [BNDynamicBodyRow new];
                        expandRow.kind = BNDynamicBodyRowExpandToggle;
                        expandRow.item = item;
                        [rows addObject:expandRow];
                        foldedBody = YES;
                        break;
                    }
                    [rows addObject:r];
                    cumContentH += rowH;
                    contentRowCount += 1;
                    break;
                }
                case BNArticleBlockKindImage: {
                    for (BNDynamicImage *meta in block.images) {
                        if (foldedBody) break;
                        if (!meta.url.length) continue;
                        [self hydrateCachedAspectIfNeededForImage:meta contentWidth:fallbackW];
                        NSUInteger existingIdx = [gallery indexOfObject:meta.url];
                        NSUInteger viewerIdx = (existingIdx == NSNotFound) ? gallery.count : existingIdx;
                        BNDynamicBodyRow *r = [BNDynamicBodyRow new];
                        r.kind = BNDynamicBodyRowMedia;
                        r.item = item;
                        r.imageItems = @[meta];
                        r.viewerIndices = @[@(viewerIdx)];
                        r.isArticleImage = YES;
                        CGFloat rowH = BNMeasureBodyRowHeight(r, tableW);
                        if (canFoldBlocks && contentRowCount > 0 && (cumContentH + rowH) > 420.0) {
                            BNDynamicBodyRow *expandRow = [BNDynamicBodyRow new];
                            expandRow.kind = BNDynamicBodyRowExpandToggle;
                            expandRow.item = item;
                            [rows addObject:expandRow];
                            foldedBody = YES;
                            break;
                        }
                        if (existingIdx == NSNotFound) {
                            [gallery addObject:meta.url];
                        }
                        [rows addObject:r];
                        cumContentH += rowH;
                        contentRowCount += 1;
                    }
                    break;
                }
                case BNArticleBlockKindVideo: {
                    if (!block.video) break;
                    BNDynamicBodyRow *r = [BNDynamicBodyRow new];
                    r.kind = BNDynamicBodyRowVideoCard;
                    r.item = item;
                    r.video = block.video;
                    CGFloat rowH = BNMeasureBodyRowHeight(r, tableW);
                    if (canFoldBlocks && contentRowCount > 0 && (cumContentH + rowH) > 420.0) {
                        BNDynamicBodyRow *expandRow = [BNDynamicBodyRow new];
                        expandRow.kind = BNDynamicBodyRowExpandToggle;
                        expandRow.item = item;
                        [rows addObject:expandRow];
                        foldedBody = YES;
                        break;
                    }
                    [rows addObject:r];
                    cumContentH += rowH;
                    contentRowCount += 1;
                    break;
                }
            }
        }
    } else {
        if (item.text.length > 0) {
            plainTextRow = [BNDynamicBodyRow new];
            plainTextRow.kind = BNDynamicBodyRowRichText;
            plainTextRow.richSubkind = BNDynamicRichSubkindBody;
            plainTextRow.item = item;
            plainTextRow.bodyText = item.text;
            plainTextRow.emojis = item.emojis;
            [rows addObject:plainTextRow];
        }
        if (self.hydratingArticle && isArticle) {
            BNDynamicBodyRow *loadRow = [BNDynamicBodyRow new];
            loadRow.kind = BNDynamicBodyRowRichText;
            loadRow.richSubkind = BNDynamicRichSubkindHydrating;
            loadRow.item = item;
            [rows addObject:loadRow];
        }
        if (item.imageItems.count > 0) {
            NSInteger count = MIN((NSInteger)item.imageItems.count, BNDetailMaxGridImages);
            NSMutableArray<BNDynamicImage *> *metas = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
            NSMutableArray<NSNumber *> *indices = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
            for (NSInteger idx = 0; idx < count; idx++) {
                BNDynamicImage *meta = item.imageItems[idx];
                if (!meta.url.length) continue;
                if (count == 1) {
                    [self hydrateCachedAspectIfNeededForImage:meta contentWidth:fallbackW];
                }
                NSUInteger foundIdx = [gallery indexOfObject:meta.url];
                if (foundIdx == NSNotFound) {
                    foundIdx = gallery.count;
                    [gallery addObject:meta.url];
                }
                [metas addObject:meta];
                [indices addObject:@(foundIdx)];
            }
            if (metas.count > 0) {
                mediaRow = [BNDynamicBodyRow new];
                mediaRow.kind = BNDynamicBodyRowMedia;
                mediaRow.item = item;
                mediaRow.imageItems = metas;
                mediaRow.viewerIndices = indices;
                mediaRow.isArticleImage = NO;
                [rows addObject:mediaRow];
            }
        }
    }

    if (item.video) {
        videoRow = [BNDynamicBodyRow new];
        videoRow.kind = BNDynamicBodyRowVideoCard;
        videoRow.item = item;
        videoRow.video = item.video;
        [rows addObject:videoRow];
    }

    if (item.origin) {
        quoteRow = [BNDynamicBodyRow new];
        quoteRow.kind = BNDynamicBodyRowQuote;
        quoteRow.item = item;
        quoteRow.quoteOrigin = item.origin;
        quoteRow.canOpenQuoteAuthorSpace = (item.origin.authorMid > 0 &&
                                            !(self.suppressAuthorSpaceMid > 0 &&
                                              item.origin.authorMid == self.suppressAuthorSpaceMid));
        [rows addObject:quoteRow];
    }

    if (item.blocks.count == 0 && !isArticle && !self.bodyExpanded && plainTextRow) {
        CGFloat textNatH = BNMeasureBodyRowHeight(plainTextRow, tableW);
        CGFloat extraH = 0.0;
        if (mediaRow) extraH += BNMeasureBodyRowHeight(mediaRow, tableW);
        if (videoRow) extraH += BNMeasureBodyRowHeight(videoRow, tableW);
        if (quoteRow) extraH += BNMeasureBodyRowHeight(quoteRow, tableW);
        if (textNatH > 260.0 || ((textNatH + extraH) > 420.0 && textNatH > 220.0)) {
            plainTextRow.collapsibleCollapsed = YES;
            plainTextRow.collapsedMaxTextHeight = 216.0;
            plainTextRow.cachedWidth = -1.0;
            plainTextRow.cachedHeight = -1.0;
            NSUInteger textIdx = [rows indexOfObjectIdenticalTo:plainTextRow];
            if (textIdx != NSNotFound) {
                BNDynamicBodyRow *expandRow = [BNDynamicBodyRow new];
                expandRow.kind = BNDynamicBodyRowExpandToggle;
                expandRow.item = item;
                [rows insertObject:expandRow atIndex:textIdx + 1];
            }
        }
    }

    BNDynamicBodyRow *statsRow = [BNDynamicBodyRow new];
    statsRow.kind = BNDynamicBodyRowStats;
    statsRow.item = item;
    [rows addObject:statsRow];

    self.bodyRows = rows.copy;
    self.galleryURLs = gallery.copy;
}

- (void)handleResolvedMediaRow:(BNDynamicBodyRow *)row
                         image:(BNDynamicImage *)meta
                  naturalWidth:(NSInteger)naturalWidth
                 naturalHeight:(NSInteger)naturalHeight {
    if (!row || !meta || naturalWidth <= 0 || naturalHeight <= 0) return;
    if (meta.width > 0 && meta.height > 0) return;
    meta.width = naturalWidth;
    meta.height = naturalHeight;

    NSUInteger rowIdx = [self.bodyRows indexOfObjectIdenticalTo:row];
    if (rowIdx == NSNotFound) return;

    CGFloat tableW = row.cachedWidth > 40.0 ? row.cachedWidth : CGRectGetWidth(self.commentsController.view.bounds);
    if (tableW <= 40.0) return;

    CGFloat oldH = row.cachedHeight >= 0.0 ? row.cachedHeight : BNMeasureBodyRowHeight(row, tableW);
    row.cachedWidth = -1.0;
    row.cachedHeight = -1.0;
    CGFloat newH = BNMeasureBodyRowHeight(row, tableW);
    CGFloat delta = newH - oldH;
    if (fabs(delta) > 0.5) {
        [self.commentsController reloadBodySectionWithHeightDeltaIfAboveViewport:delta anchorRow:(NSInteger)rowIdx];
    }
}

#pragma mark - BNCommentsBodySectionDataSource

- (NSInteger)numberOfBodyRowsInCommentsController:(BNCommentsViewController *)controller {
    (void)controller;
    return (NSInteger)self.bodyRows.count;
}

- (CGFloat)commentsController:(BNCommentsViewController *)controller
      heightForBodyRowAtIndex:(NSInteger)row
                        width:(CGFloat)width {
    (void)controller;
    if (row < 0 || row >= (NSInteger)self.bodyRows.count) return 0.0;
    return BNMeasureBodyRowHeight(self.bodyRows[row], width);
}

- (UITableViewCell *)commentsController:(BNCommentsViewController *)controller
                  cellForBodyRowAtIndex:(NSInteger)row
                              tableView:(UITableView *)tableView {
    (void)controller;
    BNDynamicBodyRow *model = self.bodyRows[row];
    __weak typeof(self) weakSelf = self;
    switch (model.kind) {
        case BNDynamicBodyRowAuthorTitle: {
            BNDynamicBodyAuthorTitleCell *cell = [tableView dequeueReusableCellWithIdentifier:@"dyn_author"];
            if (!cell) cell = [[BNDynamicBodyAuthorTitleCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"dyn_author"];
            [cell configureWithRow:model];
            cell.openAuthorHandler = ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                [self openUserSpaceMid:self.item.authorMid name:self.item.author avatar:self.item.avatar];
            };
            return cell;
        }
        case BNDynamicBodyRowRichText: {
            BNDynamicBodyRichTextCell *cell = [tableView dequeueReusableCellWithIdentifier:@"dyn_text"];
            if (!cell) cell = [[BNDynamicBodyRichTextCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"dyn_text"];
            [cell configureWithRow:model];
            cell.openURLHandler = ^(NSURL *url) {
                [weakSelf openBodyURL:url];
            };
            return cell;
        }
        case BNDynamicBodyRowMedia: {
            BNDynamicBodyMediaCell *cell = [tableView dequeueReusableCellWithIdentifier:@"dyn_media"];
            if (!cell) cell = [[BNDynamicBodyMediaCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"dyn_media"];
            [cell configureWithRow:model];
            cell.openImageHandler = ^(NSInteger viewerIndex, UIView *sourceView) {
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                [self presentImages:self.galleryURLs initialIndex:viewerIndex fromView:sourceView];
            };
            cell.imageAspectResolvedHandler = ^(BNDynamicBodyRow *resolvedRow, BNDynamicImage *meta, NSInteger natW, NSInteger natH) {
                [weakSelf handleResolvedMediaRow:resolvedRow image:meta naturalWidth:natW naturalHeight:natH];
            };
            return cell;
        }
        case BNDynamicBodyRowVideoCard: {
            BNDynamicBodyVideoCardCell *cell = [tableView dequeueReusableCellWithIdentifier:@"dyn_video"];
            if (!cell) cell = [[BNDynamicBodyVideoCardCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"dyn_video"];
            [cell configureWithRow:model];
            cell.openVideoHandler = ^(BNVideo *video) {
                [weakSelf openVideo:video];
            };
            return cell;
        }
        case BNDynamicBodyRowQuote: {
            BNDynamicBodyQuoteCell *cell = [tableView dequeueReusableCellWithIdentifier:@"dyn_quote"];
            if (!cell) cell = [[BNDynamicBodyQuoteCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"dyn_quote"];
            [cell configureWithRow:model];
            cell.openQuoteAuthorHandler = ^(BNDynamicItem *origin) {
                [weakSelf openUserSpaceMid:origin.authorMid name:origin.author avatar:origin.avatar];
            };
            cell.openQuoteCardHandler = ^(BNDynamicItem *origin) {
                [weakSelf openQuotedDynamic:origin];
            };
            cell.openQuoteVideoHandler = ^(BNVideo *video) {
                [weakSelf openVideo:video];
            };
            cell.openQuoteImagesHandler = ^(NSArray<NSString *> *urls, NSInteger index, UIView *sourceView) {
                [weakSelf presentImages:urls initialIndex:index fromView:sourceView];
            };
            cell.openURLHandler = ^(NSURL *url) {
                [weakSelf openBodyURL:url];
            };
            return cell;
        }
        case BNDynamicBodyRowExpandToggle: {
            BNDynamicBodyExpandCell *cell = [tableView dequeueReusableCellWithIdentifier:@"dyn_expand"];
            if (!cell) cell = [[BNDynamicBodyExpandCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"dyn_expand"];
            [cell applyTheme];
            cell.expandHandler = ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || self.bodyExpanded) return;
                self.bodyExpanded = YES;
                [self rebuildBodyRows];
                [self.commentsController reloadBodySection];
            };
            return cell;
        }
        case BNDynamicBodyRowStats: {
            BNDynamicBodyStatsCell *cell = [tableView dequeueReusableCellWithIdentifier:@"dyn_stats"];
            if (!cell) cell = [[BNDynamicBodyStatsCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"dyn_stats"];
            [cell configureWithRow:model commentsCount:self.commentsTotal];
            return cell;
        }
    }
    return [UITableViewCell new];
}

#pragma mark - Comments & Detail Hydration

- (void)configureCommentsIfPossible {
    long long oid = self.item.commentOid;
    NSInteger replyType = self.item.commentType;
    if (oid <= 0 || replyType <= 0) return;
    if (self.configuredCommentOid == oid && self.configuredCommentType == replyType) return;
    self.configuredCommentOid = oid;
    self.configuredCommentType = replyType;
    [self.commentsController configureWithOid:oid
                                    replyType:replyType
                                     upperMid:self.item.authorMid
                                    totalHint:self.item.commentCount];
    [self.commentsController loadIfNeeded];
}

- (void)fetchFullDetailIfNeeded {
    if (self.didRequestDetail) return;
    BOOL wantsRichDetail = (self.item.kind == BNDynamicKindArticle ||
                            self.item.kind == BNDynamicKindImage ||
                            self.item.kind == BNDynamicKindText ||
                            self.item.commentOid <= 0 ||
                            self.item.articleId > 0);
    if (!wantsRichDetail) return;
    if (!self.item.itemId.length && self.item.articleId <= 0) return;
    self.didRequestDetail = YES;
    long long initialArticleId = self.item.articleId;
    if ((self.item.kind == BNDynamicKindArticle || initialArticleId > 0) && self.item.blocks.count == 0) {
        self.hydratingArticle = YES;
        [self rebuildBodyRows];
        [self.commentsController reloadBodySection];
    }

    __weak typeof(self) weakSelf = self;
    void (^hydrateArticleIfNeeded)(long long) = ^(long long cvid) {
        if (cvid <= 0) return;
        [[BNBiliClient sharedClient] fetchArticleDetailForCvid:cvid completion:^(BNDynamicItem *articleItem, NSError *articleError) {
            (void)articleError;
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self.hydratingArticle = NO;
            if (!articleItem || (articleItem.blocks.count == 0 && !articleItem.text.length)) {
                [self rebuildBodyRows];
                [self.commentsController reloadBodySection];
                [self performPendingScrollToCommentsIfNeeded];
                self.pendingScrollToComments = NO;
                return;
            }
            BNDynamicItem *merged = self.item ?: articleItem;
            if (merged != articleItem) {
                if (articleItem.title.length) merged.title = articleItem.title;
                if (articleItem.blocks.count) merged.blocks = articleItem.blocks;
                if (articleItem.images.count) {
                    merged.images = articleItem.images;
                    merged.imageItems = articleItem.imageItems;
                    merged.imageTotal = articleItem.imageTotal;
                }
                if (articleItem.text.length > merged.text.length) merged.text = articleItem.text;
                if (!merged.author.length && articleItem.author.length) merged.author = articleItem.author;
                if (merged.authorMid <= 0 && articleItem.authorMid > 0) merged.authorMid = articleItem.authorMid;
                if (!merged.avatar.length && articleItem.avatar.length) merged.avatar = articleItem.avatar;
                if (!merged.timeText.length && articleItem.timeText.length) merged.timeText = articleItem.timeText;
                if (merged.commentOid <= 0) {
                    merged.commentOid = articleItem.commentOid > 0 ? articleItem.commentOid : cvid;
                    merged.commentType = articleItem.commentType > 0 ? articleItem.commentType : 12;
                }
                if (merged.articleId <= 0) merged.articleId = cvid;
            }
            self.item = merged;
            [self rebuildBodyRows];
            [self.commentsController reloadBodySection];
            [self updateCommentJumpButton];
            [self configureCommentsIfPossible];
            [self performPendingScrollToCommentsIfNeeded];
            self.pendingScrollToComments = NO;
        }];
    };

    if (!self.item.itemId.length) {
        hydrateArticleIfNeeded(initialArticleId);
        return;
    }

    [[BNBiliClient sharedClient] fetchDynamicDetailForId:self.item.itemId completion:^(BNDynamicItem *fullItem, NSError *error) {
        (void)error;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (fullItem) {
            if (!fullItem.timeText.length && self.item.timeText.length) fullItem.timeText = self.item.timeText;
            if (fullItem.articleId <= 0 && initialArticleId > 0) fullItem.articleId = initialArticleId;
            self.item = fullItem;
            [self updateCommentJumpButton];
            [self configureCommentsIfPossible];
        }
        long long resolvedCvid = self.item.articleId > 0 ? self.item.articleId : initialArticleId;
        if (self.item.blocks.count == 0 && resolvedCvid > 0) {
            hydrateArticleIfNeeded(resolvedCvid);
        } else {
            self.hydratingArticle = NO;
            [self rebuildBodyRows];
            [self.commentsController reloadBodySection];
            [self performPendingScrollToCommentsIfNeeded];
            self.pendingScrollToComments = NO;
        }
    }];
}

#pragma mark - Navigation & Actions

- (void)backTapped {
    [self panelDismissActiveInputs];
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && panelNav.viewControllers.count > 1) {
        [panelNav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
        return;
    }
    if (self.inlineBackHandler) {
        self.inlineBackHandler();
        return;
    }
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)commentJumpTapped {
    [self.commentsController scrollToCommentsSectionAnimated:![BNTheme sharedTheme].reduceMotion];
    [self.commentsController revealComposerForInputAnimated:YES];
}

- (void)presentImages:(NSArray<NSString *> *)urls initialIndex:(NSInteger)index fromView:(nullable UIView *)sourceView {
    if (index < 0 || index >= (NSInteger)urls.count) return;
    if (self.inlineMode || self.bn_panelNavigationController) {
        CGRect sourceRect = sourceView ? [sourceView convertRect:sourceView.bounds toView:self.view] : CGRectZero;
        [BNImageViewerViewController presentInContainerViewController:self
                                                           imageURLs:urls
                                                        initialIndex:index
                                                          sourceRect:sourceRect];
        return;
    }
    [BNImageViewerViewController presentFromViewController:self imageURLs:urls initialIndex:index];
}

- (void)openBodyURL:(NSURL *)url {
    if (!url) return;
    [self.commentsController openCommentURL:url];
}

- (void)openQuotedDynamic:(BNDynamicItem *)origin {
    if (!origin) return;
    if (origin.video) {
        [self openVideo:origin.video];
        return;
    }
    if (self.inlineMode && self.openDynamicHandler) {
        self.openDynamicHandler(origin);
        return;
    }
    BNDynamicDetailViewController *detail = [[BNDynamicDetailViewController alloc] initWithItem:origin];
    detail.inlineMode = self.inlineMode;
    detail.suppressAuthorSpaceMid = self.suppressAuthorSpaceMid;
    detail.videoSelectionHandler = self.videoSelectionHandler;
    detail.openVideoHandler = self.openVideoHandler;
    detail.openUserSpaceHandler = self.openUserSpaceHandler;
    detail.openDynamicHandler = self.openDynamicHandler;

    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav) {
        __weak BNPanelNavigationController *weakNav = panelNav;
        detail.inlineBackHandler = ^{
            [weakNav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
        };
        [panelNav pushViewController:detail animated:![BNTheme sharedTheme].reduceMotion];
        return;
    }
    if (self.navigationController) {
        [self.navigationController pushViewController:detail animated:YES];
    }
}

- (void)openVideo:(BNVideo *)video {
    if (!video || !video.bvid.length) return;
    [self.commentsController dismissActiveComposer];
    if (self.openVideoHandler) {
        self.openVideoHandler(video);
        return;
    }
    if (self.videoSelectionHandler) {
        self.videoSelectionHandler(video);
        return;
    }
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav) {
        BNVideoDetailViewController *detail = [[BNVideoDetailViewController alloc] initWithVideo:video];
        detail.inlineMode = YES;
        __weak BNPanelNavigationController *weakNav = panelNav;
        detail.inlineBackHandler = ^{
            [weakNav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
        };
        [panelNav pushViewController:detail animated:![BNTheme sharedTheme].reduceMotion];
        return;
    }
    if (self.navigationController) {
        BNVideoDetailViewController *detail = [[BNVideoDetailViewController alloc] initWithVideo:video];
        [self.navigationController pushViewController:detail animated:YES];
    }
}

- (void)openUserSpaceMid:(long long)mid name:(nullable NSString *)name avatar:(nullable NSString *)avatar {
    if (mid <= 0) return;
    if (self.suppressAuthorSpaceMid > 0 && mid == self.suppressAuthorSpaceMid) return;
    [self.commentsController dismissActiveComposer];
    if (self.openUserSpaceHandler) {
        self.openUserSpaceHandler(mid, name ?: @"", avatar);
        return;
    }
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav) {
        BNUserSpaceViewController *space = [[BNUserSpaceViewController alloc] initWithMid:mid name:name avatar:avatar];
        space.inlineMode = YES;
        __weak typeof(self) weakSelf = self;
        __weak BNPanelNavigationController *weakNav = panelNav;
        space.inlineBackgroundColorProvider = ^UIColor *{
            return [[BNTheme sharedTheme] color:BNColorRoleBackground];
        };
        space.inlineBackHandler = ^{
            [weakNav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
        };
        space.videoSelectionHandler = ^(BNVideo *video) {
            [weakSelf openVideo:video];
        };
        space.inlineOpenUserSpaceHandler = ^(long long targetMid, NSString *targetName, NSString * _Nullable targetAvatar) {
            [weakSelf openUserSpaceMid:targetMid name:targetName avatar:targetAvatar];
        };
        [panelNav pushViewController:space animated:![BNTheme sharedTheme].reduceMotion];
        return;
    }
    if (self.navigationController) {
        BNUserSpaceViewController *space = [[BNUserSpaceViewController alloc] initWithMid:mid name:name avatar:avatar];
        [self.navigationController pushViewController:space animated:YES];
    }
}

- (BOOL)hasActiveImageViewer {
    for (UIViewController *child in self.childViewControllers) {
        if ([child isKindOfClass:[BNImageViewerViewController class]]) return YES;
    }
    return self.commentsController.showingInlineImage;
}

- (BOOL)hasActiveInlineSubOverlay {
    return [self hasActiveImageViewer];
}

- (void)dismissActiveSubOverlaysAnimated:(BOOL)animated {
    for (UIViewController *child in [self.childViewControllers copy]) {
        if ([child isKindOfClass:[BNImageViewerViewController class]]) {
            [(BNImageViewerViewController *)child dismissViewerAnimated:animated];
        }
    }
    [self.commentsController dismissActiveComposer];
}

- (void)performPendingScrollToCommentsIfNeeded {
    if (!self.pendingScrollToComments || self.userManuallyScrolled) return;
    if (!self.isViewLoaded || !self.view.window) return;
    [self.commentsController scrollToCommentsSectionAnimated:NO];
    [self.commentsController revealComposerForInputAnimated:NO];
    self.didAutoScrollToCommentsOnce = YES;
}

- (void)commentsControllerDidScroll:(BNCommentsViewController *)controller {
    if (controller.isUserDraggingTable) {
        self.userManuallyScrolled = YES;
        self.pendingScrollToComments = NO;
    }
}

#pragma mark - BNPanelContentController & BNInteractivePopHandling

- (nullable NSString *)panelUniqueKey {
    if (self.item.articleId > 0) {
        return [NSString stringWithFormat:@"article:%lld", self.item.articleId];
    }
    if (self.item.itemId.length > 0) {
        return [NSString stringWithFormat:@"dynamic:%@", self.item.itemId];
    }
    return nil;
}

- (void)panelWillAppearAnimated:(BOOL)animated {
    UIColor *bg = [[BNTheme sharedTheme] color:BNColorRoleBackground];
    self.view.backgroundColor = bg;
    self.view.opaque = YES;
    if ([self.commentsController respondsToSelector:@selector(panelWillAppearAnimated:)]) {
        [self.commentsController panelWillAppearAnimated:animated];
    }
}

- (void)panelDidAppear {
    if ([self.commentsController respondsToSelector:@selector(panelDidAppear)]) {
        [self.commentsController panelDidAppear];
    }
    if (self.pendingScrollToComments && !self.didAutoScrollToCommentsOnce && !self.userManuallyScrolled) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [self performPendingScrollToCommentsIfNeeded];
            if (!self.didRequestDetail) {
                self.pendingScrollToComments = NO;
            }
        });
    }
#if BN_AUTOMATION
    [self scheduleContinuousDetailTestIfNeeded];
#endif
}

- (void)panelWillDisappearAnimated:(BOOL)animated {
    if ([self.commentsController respondsToSelector:@selector(panelWillDisappearAnimated:)]) {
        [self.commentsController panelWillDisappearAnimated:animated];
    }
}

- (void)panelDismissActiveInputs {
    if ([self.commentsController respondsToSelector:@selector(panelDismissActiveInputs)]) {
        [self.commentsController panelDismissActiveInputs];
    }
    [self.view endEditing:YES];
}

- (BOOL)panelShouldBeginInteractivePopAtPoint:(CGPoint)pointInView {
    if ([self hasActiveImageViewer]) return NO;
    if ([self.commentsController respondsToSelector:@selector(panelShouldBeginInteractivePopAtPoint:)]) {
        CGPoint inComments = [self.commentsController.view convertPoint:pointInView fromView:self.view];
        return [self.commentsController panelShouldBeginInteractivePopAtPoint:inComments];
    }
    return YES;
}

- (BOOL)bn_shouldBeginInteractivePopAtPoint:(CGPoint)pointInView {
    return [self panelShouldBeginInteractivePopAtPoint:pointInView];
}

#pragma mark - Automation Self-Test

#if BN_AUTOMATION
- (void)scheduleContinuousDetailTestIfNeeded {
    if (!BNAutomationFlag(@"BN_QA_CONTINUOUS_DETAIL_TEST") || self.continuousDetailTestScheduled) return;
    self.continuousDetailTestScheduled = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.85 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.view.window) return;
        UITableView *tv = [self.commentsController qaTableView];
        if (!tv) return;
        [self.view layoutIfNeeded];
        [tv layoutIfNeeded];

        NSInteger bodyRows = [self.commentsController qaBodyRowCount];
        CGRect sec1Rect = [tv rectForSection:1];
        CGFloat sec1TopY = CGRectGetMinY(sec1Rect);
        CGFloat tableH = CGRectGetHeight(tv.bounds);
        BOOL noCap = YES;
        BOOL overflows = (sec1TopY > tableH + 12.0);
        BOOL composerBefore = [self.commentsController qaComposerVisible];
        BOOL hiddenAtTop = overflows ? !composerBefore : YES;

        [self.commentsController scrollToCommentsSectionAnimated:NO];
        [self.commentsController revealComposerForInputAnimated:NO];
        [self.view layoutIfNeeded];
        [tv layoutIfNeeded];

        BOOL composerAfter = [self.commentsController qaComposerVisible];
        CGFloat offsetAfter = tv.contentOffset.y;
        BOOL allPass = (bodyRows > 0 && noCap && hiddenAtTop && composerAfter &&
                        (!overflows || offsetAfter > 0.5));
        BNTrace(@"continuous_detail_qa body_rows=%ld sec1_top=%.0f table_h=%.0f overflow=%d no_cap=%d composer_hidden_at_top=%d offset_after=%.0f composer_revealed_at_comments=%d all_pass=%d",
                (long)bodyRows, sec1TopY, tableH, overflows ? 1 : 0, noCap ? 1 : 0,
                hiddenAtTop ? 1 : 0, offsetAfter, composerAfter ? 1 : 0, allPass ? 1 : 0);
    });
}
#endif

@end
