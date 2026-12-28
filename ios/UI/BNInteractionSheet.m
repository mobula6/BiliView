#import "BNInteractionSheet.h"
#import "BNTheme.h"
#import "BNComponents.h"
#import "BNAccountSession.h"
#import "BNTrace.h"

#pragma mark - Coin Block & 22-Niang Official Asset Cache

static UIImage *BNCoinBlockImageForCount(NSInteger coinCount) {
    static NSCache<NSString *, UIImage *> *blockCache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        blockCache = [NSCache new];
        blockCache.countLimit = 4;
    });
    NSInteger count = (coinCount >= 2) ? 2 : 1;
    NSString *name = (count == 2) ? @"coin_block_2" : @"coin_block_1";
    UIImage *cached = [blockCache objectForKey:name];
    if (cached) return cached;
    UIImage *img = [UIImage imageNamed:name];
    UIImage *finalImg = img ? [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] : [UIImage new];
    if (img) [blockCache setObject:finalImg forKey:name];
    return finalImg;
}

static UIImage *BNMascot22JumpImageForCoinCount(NSInteger coinCount) {
    static NSCache<NSString *, UIImage *> *mascotCache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        mascotCache = [NSCache new];
        mascotCache.countLimit = 4;
    });
    NSInteger count = (coinCount >= 2) ? 2 : 1;
    NSString *name = (count == 2) ? @"coin_mascot_22_2" : @"coin_mascot_22_1";
    UIImage *cached = [mascotCache objectForKey:name];
    if (cached) return cached;
    UIImage *img = [UIImage imageNamed:name];
    UIImage *finalImg = img ? [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] : [UIImage new];
    if (img) [mascotCache setObject:finalImg forKey:name];
    return finalImg;
}

#pragma mark - Standard List Row Cell

@interface BNSheetCell : UITableViewCell
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UIImageView *checkView;
- (void)configureRow:(BNSheetRow *)row mode:(BNSheetMode)mode;
- (void)applyTheme;
@end

@implementation BNSheetCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    _titleLabel = [UILabel new];
    _titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleBody];
    [self.contentView addSubview:_titleLabel];
    _subtitleLabel = [UILabel new];
    _subtitleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleCommentTime];
    _subtitleLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextTertiary];
    [self.contentView addSubview:_subtitleLabel];
    _checkView = [UIImageView new];
    _checkView.contentMode = UIViewContentModeScaleAspectFit;
    [self.contentView addSubview:_checkView];
    [self applyTheme];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.contentView.bounds);
    CGFloat height = CGRectGetHeight(self.contentView.bounds);
    if (self.subtitleLabel.hidden) {
        _titleLabel.frame = CGRectMake(BNLayoutPanelInset, (height - 20) / 2.0, width - BNLayoutPanelInset * 4.0, 20);
    } else {
        _titleLabel.frame = CGRectMake(BNLayoutPanelInset, 10, width - BNLayoutPanelInset * 4.0, 20);
        _subtitleLabel.frame = CGRectMake(BNLayoutPanelInset, 30, width - BNLayoutPanelInset * 4.0, 16);
    }
    CGFloat checkSide = (CGFloat)BNIconSizeMedium;
    _checkView.frame = CGRectMake(width - BNLayoutPanelInset - BNSpace4 - checkSide, (CGRectGetHeight(self.bounds) - checkSide) / 2.0, checkSide, checkSide);
}
- (void)configureRow:(BNSheetRow *)row mode:(BNSheetMode)mode {
    _titleLabel.text = row.title;
    _subtitleLabel.text = row.subtitle.length ? row.subtitle : @"";
    _subtitleLabel.hidden = !row.subtitle.length;
    _checkView.hidden = mode == BNSheetModeImmediate || !row.selected;
    _checkView.image = row.selected ? [[BNTheme sharedTheme] iconNamed:@"check" size:BNIconSizeMedium filled:NO] : nil;
    _checkView.tintColor = [[BNTheme sharedTheme] color:BNColorRoleAccent];
    self.alpha = row.enabled ? 1.0 : 0.42;
    self.userInteractionEnabled = row.enabled;
    self.contentView.backgroundColor = row.selected && mode != BNSheetModeImmediate
        ? [[BNTheme sharedTheme] color:BNColorRoleAccentSoft] : UIColor.clearColor;
    [self applyTheme];
}
- (void)applyTheme {
    _titleLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextPrimary];
    _subtitleLabel.textColor = [[BNTheme sharedTheme] color:BNColorRoleTextTertiary];
}
@end

#pragma mark - Interaction Sheet & 22-Niang Coin Drawer

@interface BNInteractionSheet () <UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, copy) NSString *titleText;
@property (nonatomic, copy) NSString *messageText;
@property (nonatomic, copy) NSArray<BNSheetRow *> *rows;
@property (nonatomic, assign) BNSheetMode mode;
@property (nonatomic, copy) NSString *confirmTitle;

@property (nonatomic, strong) UIView *scrim;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UIView *headerSeparator;
@property (nonatomic, strong) UIView *footerSeparator;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *messageLabel;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIButton *cancelButton;
@property (nonatomic, strong) UIButton *confirmButton;

// Coin drawer widgets (BNSheetModeCoin)
@property (nonatomic, weak, nullable) UIView *drawerAnchorView;
@property (nonatomic, assign) NSInteger selectedCoinIndex;
@property (nonatomic, assign) BOOL submittingCoin;
@property (nonatomic, assign) BOOL dismissing;
@property (nonatomic, assign) BOOL draggingMascot;
@property (nonatomic, assign) BOOL coinDragArmedAtTop;
@property (nonatomic, assign) BOOL coinDragPeakBurstFired;
@property (nonatomic, assign) CGFloat mascotDragOffsetY;
@property (nonatomic, strong) UIView *coinCarouselContainer;
@property (nonatomic, strong) UIButton *leftChevronButton;
@property (nonatomic, strong) UIButton *rightChevronButton;
@property (nonatomic, strong) UIImageView *leftChevronIcon;
@property (nonatomic, strong) UIImageView *rightChevronIcon;
@property (nonatomic, strong) UIButton *blockOneButton;
@property (nonatomic, strong) UIButton *blockTwoButton;
@property (nonatomic, strong) UIButton *mascotButton;
@property (nonatomic, strong) UIImageView *mascotImageView;
@property (nonatomic, strong) UIPanGestureRecognizer *mascotPanGesture;
@property (nonatomic, strong) UIPanGestureRecognizer *carouselPanGesture;
@property (nonatomic, strong) UILabel *promptHintLabel;
@property (nonatomic, strong) UILabel *balanceLabel;
@property (nonatomic, strong) UIButton *alsoLikeButton;
@property (nonatomic, strong) UIView *alsoLikeBox;
@property (nonatomic, strong) UIImageView *alsoLikeCheck;
@property (nonatomic, strong) UILabel *alsoLikeLabel;
@property (nonatomic, strong) UIButton *coinHelpButton;
@end

@implementation BNInteractionSheet

- (instancetype)initWithTitle:(NSString *)title
                      message:(NSString *)message
                         rows:(NSArray<BNSheetRow *> *)rows
                         mode:(BNSheetMode)mode
                 confirmTitle:(NSString *)confirmTitle {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    _titleText = title;
    _messageText = message ?: @"";
    _rows = rows ?: @[];
    _mode = mode;
    _confirmTitle = confirmTitle ?: @"";
    _coinLikeSelected = YES;
    _coinBalance = -1.0;

    // Default to 2 coins when enabled (matching Bilibili HD), else 1 coin
    _selectedCoinIndex = 0;
    if (mode == BNSheetModeCoin) {
        if (_rows.count > 1 && _rows[1].selected) _selectedCoinIndex = 1;
        else if (_rows.count > 0 && _rows[0].selected) _selectedCoinIndex = 0;
        else if (_rows.count > 1 && _rows[1].enabled) _selectedCoinIndex = 1;
        for (NSInteger i = 0; i < (NSInteger)_rows.count; i++) {
            _rows[i].selected = (i == _selectedCoinIndex);
        }
    }

    self.backgroundColor = UIColor.clearColor;

    _scrim = [UIView new];
    [_scrim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(scrimTapped)]];
    [self addSubview:_scrim];

    _card = [UIView new];
    [_card.layer setMasksToBounds:NO];
    [self addSubview:_card];

    _titleLabel = [UILabel new];
    _titleLabel.text = title;
    _titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleSectionTitle];
    [_card addSubview:_titleLabel];

    if (_mode == BNSheetModeCoin) {
        [self setupCoinDrawerSubviews];
    } else {
        [self setupStandardSheetSubviews];
    }

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];
    [self applyTheme];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)themeChanged:(NSNotification *)note {
    (void)note;
    [self applyTheme];
}

- (void)setupStandardSheetSubviews {
    _headerSeparator = [UIView new];
    _headerSeparator.hidden = YES;
    [_card addSubview:_headerSeparator];

    _footerSeparator = [UIView new];
    _footerSeparator.hidden = YES;
    [_card addSubview:_footerSeparator];

    _closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _closeButton.accessibilityLabel = @"关闭";
    _closeButton.hidden = YES;
    [_closeButton addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_closeButton];

    _messageLabel = [UILabel new];
    _messageLabel.text = _messageText;
    _messageLabel.numberOfLines = 2;
    _messageLabel.font = [[BNTheme sharedTheme] font:BNTextRoleMeta];
    _messageLabel.hidden = !_messageText.length;
    [_card addSubview:_messageLabel];

    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _tableView.backgroundColor = UIColor.clearColor;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.rowHeight = 52;
    _tableView.clipsToBounds = YES;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.scrollEnabled = _rows.count > 6;
    [_tableView registerClass:[BNSheetCell class] forCellReuseIdentifier:@"row"];
    [_card addSubview:_tableView];

    _cancelButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_cancelButton setTitle:@"取消" forState:UIControlStateNormal];
    _cancelButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    [_cancelButton addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_cancelButton];

    _confirmButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_confirmButton setTitle:_confirmTitle forState:UIControlStateNormal];
    _confirmButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    _confirmButton.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];
    [_confirmButton addTarget:self action:@selector(confirmTapped) forControlEvents:UIControlEventTouchUpInside];
    _confirmButton.hidden = (_mode == BNSheetModeImmediate || !_confirmTitle.length);
    [_card addSubview:_confirmButton];
}

- (UIImage *)chevronImagePointingLeft:(BOOL)left solid:(BOOL)solid color:(UIColor *)color {
    CGSize sz = CGSizeMake(14.0, 20.0);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 0.0);
    UIBezierPath *tri = [UIBezierPath bezierPath];
    if (left) {
        [tri moveToPoint:CGPointMake(11.5, 2.5)];
        [tri addLineToPoint:CGPointMake(2.5, 10.0)];
        [tri addLineToPoint:CGPointMake(11.5, 17.5)];
    } else {
        [tri moveToPoint:CGPointMake(2.5, 2.5)];
        [tri addLineToPoint:CGPointMake(11.5, 10.0)];
        [tri addLineToPoint:CGPointMake(2.5, 17.5)];
    }
    [tri closePath];
    tri.lineJoinStyle = kCGLineJoinRound;
    tri.lineCapStyle = kCGLineCapRound;
    tri.lineWidth = 1.4;
    if (solid) {
        [color setFill];
        [tri fill];
    } else {
        [[color colorWithAlphaComponent:0.55] setStroke];
        [tri stroke];
    }
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

- (void)setupCoinDrawerSubviews {
    _headerSeparator = [UIView new];
    [_card addSubview:_headerSeparator];

    _closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _closeButton.accessibilityLabel = @"关闭";
    [_closeButton addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_closeButton];

    _coinCarouselContainer = [UIView new];
    _coinCarouselContainer.clipsToBounds = NO;
    [_card addSubview:_coinCarouselContainer];

    _leftChevronButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _leftChevronButton.accessibilityLabel = @"切换到2硬币";
    [_leftChevronButton addTarget:self action:@selector(leftChevronTapped) forControlEvents:UIControlEventTouchUpInside];
    [_coinCarouselContainer addSubview:_leftChevronButton];
    _leftChevronIcon = [UIImageView new];
    _leftChevronIcon.contentMode = UIViewContentModeScaleAspectFit;
    _leftChevronIcon.userInteractionEnabled = NO;
    [_leftChevronButton addSubview:_leftChevronIcon];

    _rightChevronButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _rightChevronButton.accessibilityLabel = @"切换到1硬币";
    [_rightChevronButton addTarget:self action:@selector(rightChevronTapped) forControlEvents:UIControlEventTouchUpInside];
    [_coinCarouselContainer addSubview:_rightChevronButton];
    _rightChevronIcon = [UIImageView new];
    _rightChevronIcon.contentMode = UIViewContentModeScaleAspectFit;
    _rightChevronIcon.userInteractionEnabled = NO;
    [_rightChevronButton addSubview:_rightChevronIcon];

    _blockOneButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _blockOneButton.tag = 0;
    _blockOneButton.accessibilityLabel = @"1 个硬币";
    _blockOneButton.adjustsImageWhenHighlighted = NO;
    [_blockOneButton addTarget:self action:@selector(blockButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
    [_coinCarouselContainer addSubview:_blockOneButton];

    _blockTwoButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _blockTwoButton.tag = 1;
    _blockTwoButton.accessibilityLabel = @"2 个硬币";
    _blockTwoButton.adjustsImageWhenHighlighted = NO;
    [_blockTwoButton addTarget:self action:@selector(blockButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
    [_coinCarouselContainer addSubview:_blockTwoButton];

    _carouselPanGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleCarouselSwipe:)];
    _carouselPanGesture.delegate = self;
    [_coinCarouselContainer addGestureRecognizer:_carouselPanGesture];

    _mascotButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _mascotButton.adjustsImageWhenHighlighted = NO;
    _mascotButton.accessibilityLabel = @"上划或点击22娘投硬币";
    [_mascotButton addTarget:self action:@selector(mascotTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_mascotButton];

    _mascotImageView = [UIImageView new];
    _mascotImageView.contentMode = UIViewContentModeScaleAspectFit;
    _mascotImageView.userInteractionEnabled = NO;
    [_mascotButton addSubview:_mascotImageView];

    _mascotPanGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleMascotPan:)];
    _mascotPanGesture.maximumNumberOfTouches = 1;
    _mascotPanGesture.cancelsTouchesInView = YES;
    _mascotPanGesture.delegate = self;
    [_mascotButton addGestureRecognizer:_mascotPanGesture];

    _promptHintLabel = [UILabel new];
    _promptHintLabel.textAlignment = NSTextAlignmentCenter;
    _promptHintLabel.text = @"上划或点击22娘投硬币";
    [_card addSubview:_promptHintLabel];

    _balanceLabel = [UILabel new];
    _balanceLabel.textAlignment = NSTextAlignmentCenter;
    [_card addSubview:_balanceLabel];

    _alsoLikeButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _alsoLikeButton.accessibilityLabel = @"同时点赞内容";
    [_alsoLikeButton addTarget:self action:@selector(alsoLikeTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_alsoLikeButton];

    _alsoLikeBox = [UIView new];
    _alsoLikeBox.userInteractionEnabled = NO;
    [_alsoLikeButton addSubview:_alsoLikeBox];

    _alsoLikeCheck = [UIImageView new];
    _alsoLikeCheck.contentMode = UIViewContentModeScaleAspectFit;
    _alsoLikeCheck.userInteractionEnabled = NO;
    [_alsoLikeBox addSubview:_alsoLikeCheck];

    _alsoLikeLabel = [UILabel new];
    _alsoLikeLabel.text = @"同时点赞内容";
    _alsoLikeLabel.userInteractionEnabled = NO;
    [_alsoLikeButton addSubview:_alsoLikeLabel];

    _coinHelpButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_coinHelpButton setTitle:@"如何获取硬币？" forState:UIControlStateNormal];
    [_coinHelpButton addTarget:self action:@selector(coinHelpTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_coinHelpButton];

    [self refreshBalanceLabel];
    [self refreshAlsoLikeVisuals];
}

- (BOOL)usesDrawerPresentation {
    return (self.mode == BNSheetModeCoin || self.drawerAnchorView != nil);
}

- (BOOL)isLandscapeDrawerLayout {
    if (![self usesDrawerPresentation]) return NO;
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    return (w >= 760.0 && w > h);
}

- (CGRect)drawerTargetFrameForHostBounds:(CGRect)bounds {
    CGFloat w = CGRectGetWidth(bounds);
    CGFloat h = CGRectGetHeight(bounds);
    if (w <= 0 || h <= 0) return CGRectZero;
    if ([self isLandscapeDrawerLayout]) {
        CGFloat drawerW = MIN(420.0, MAX(330.0, floor(w * 0.36) + 16.0));
        if (self.drawerAnchorView && self.drawerAnchorView.window && self.superview) {
            CGRect anchor = [self convertRect:self.drawerAnchorView.bounds fromView:self.drawerAnchorView];
            CGFloat candidateW = w - CGRectGetMinX(anchor) + 8.0;
            if (candidateW >= 300.0 && candidateW <= w * 0.48) {
                drawerW = candidateW;
            }
        }
        return CGRectMake(w - drawerW, 0, drawerW, h);
    }
    CGFloat sheetW = MIN(w, 540.0);
    CGFloat sheetH = (self.mode == BNSheetModeCoin)
        ? MIN(h - 72.0, 476.0)
        : MIN(h - 72.0, MAX(280.0, 52.0 + (self.messageText.length ? 28.0 : 0.0) + 52.0 * MIN(MAX((NSInteger)self.rows.count, 1), 7) + (self.mode == BNSheetModeImmediate ? 16.0 : 76.0)));
    return CGRectMake((w - sheetW) * 0.5, h - sheetH, sheetW, sheetH);
}

- (void)applyDrawerChromeForLandscape:(BOOL)landscapeDrawer targetFrame:(CGRect)targetFrame {
    self.card.clipsToBounds = NO;
    self.card.bounds = CGRectMake(0, 0, CGRectGetWidth(targetFrame), CGRectGetHeight(targetFrame));
    self.card.center = CGPointMake(CGRectGetMidX(targetFrame), CGRectGetMidY(targetFrame));
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat flushRadius = 0.0;
    self.card.layer.cornerRadius = flushRadius;

    if (landscapeDrawer) {
        self.scrim.backgroundColor = UIColor.clearColor;
        self.card.layer.mask = nil;
        self.card.layer.shadowColor = UIColor.blackColor.CGColor;
        self.card.layer.shadowOpacity = theme.isDark ? 0.34 : 0.14;
        self.card.layer.shadowRadius = 18.0;
        self.card.layer.shadowOffset = CGSizeMake(-4.0, 0.0);
        self.card.layer.shadowPath = [UIBezierPath bezierPathWithRect:self.card.bounds].CGPath;
    } else {
        self.scrim.backgroundColor = [theme color:BNColorRoleOverlay];
        self.card.layer.shadowOpacity = 0.0;
        self.card.layer.shadowPath = nil;
        CGFloat topR = [theme radius:BNRadiusPanel];
        UIBezierPath *maskPath = [UIBezierPath bezierPathWithRoundedRect:self.card.bounds
                                                       byRoundingCorners:(UIRectCornerTopLeft | UIRectCornerTopRight)
                                                             cornerRadii:CGSizeMake(topR, topR)];
        CAShapeLayer *maskLayer = [CAShapeLayer layer];
        maskLayer.frame = self.card.bounds;
        maskLayer.path = maskPath.CGPath;
        self.card.layer.mask = maskLayer;
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);
    if (width <= 0 || height <= 0) return;
    self.scrim.frame = self.bounds;
    if (self.dismissing) return;

    if (self.mode == BNSheetModeCoin) {
        [self layoutCoinDrawer];
        return;
    }
    if ([self usesDrawerPresentation]) {
        [self layoutStandardDrawer];
        return;
    }

    BNTheme *theme = [BNTheme sharedTheme];
    self.card.clipsToBounds = YES;
    self.card.layer.mask = nil;
    self.card.layer.shadowOpacity = 0.0;
    self.card.layer.shadowPath = nil;
    self.card.layer.cornerRadius = [theme radius:BNRadiusPanel];
    self.headerSeparator.hidden = YES;
    self.footerSeparator.hidden = YES;
    self.closeButton.hidden = YES;
    self.cancelButton.hidden = (self.mode == BNSheetModeImmediate);
    self.confirmButton.hidden = (self.mode == BNSheetModeImmediate || !self.confirmTitle.length);
    self.messageLabel.hidden = !self.messageText.length;
    self.tableView.scrollEnabled = self.rows.count > 6;

    CGFloat cardWidth = width > 0 ? MIN(MAX(220.0, width - 24.0), 440.0) : 440.0;
    CGFloat bodyHeight = 52 * MIN(self.rows.count, 7);
    CGFloat headerHeight = 52 + (self.messageText.length ? 26 : 8);
    CGFloat footerHeight = (self.mode == BNSheetModeImmediate) ? 0 : 64;
    CGFloat cardHeight = MIN(height - 72, headerHeight + bodyHeight + footerHeight + 16);
    CGRect cardRect = CGRectMake((width - cardWidth) / 2.0, (height - cardHeight) / 2.0, cardWidth, cardHeight);
    self.card.bounds = CGRectMake(0, 0, CGRectGetWidth(cardRect), CGRectGetHeight(cardRect));
    self.card.center = CGPointMake(CGRectGetMidX(cardRect), CGRectGetMidY(cardRect));
    CGFloat edge = BNLayoutPanelInset;
    CGFloat innerWidth = cardWidth - edge * 2.0;
    self.titleLabel.frame = CGRectMake(edge, 14, innerWidth, 24);
    self.messageLabel.frame = CGRectMake(edge, 40, innerWidth, 28);
    CGRect bodyFrame = CGRectMake(0, headerHeight, cardWidth, MAX(0, cardHeight - headerHeight - footerHeight - BNSpace8));
    self.tableView.frame = bodyFrame;
    if (self.mode != BNSheetModeImmediate) {
        self.cancelButton.frame = CGRectMake(edge, cardHeight - 52, 78, BNTouchTargetMin);
        self.confirmButton.frame = CGRectMake(cardWidth - edge - 112, cardHeight - 52, 112, 40);
    }
    [self.tableView layoutIfNeeded];
}

- (void)layoutStandardDrawer {
    if (self.dismissing) return;
    BOOL landscapeDrawer = [self isLandscapeDrawerLayout];
    CGRect targetFrame = [self drawerTargetFrameForHostBounds:self.bounds];
    [self applyDrawerChromeForLandscape:landscapeDrawer targetFrame:targetFrame];

    self.headerSeparator.hidden = NO;
    self.closeButton.hidden = NO;
    self.cancelButton.hidden = YES;
    BOOL showFooter = (self.mode != BNSheetModeImmediate && self.confirmTitle.length > 0);
    self.footerSeparator.hidden = !showFooter;
    self.confirmButton.hidden = !showFooter;

    CGFloat cw = CGRectGetWidth(self.card.bounds);
    CGFloat ch = CGRectGetHeight(self.card.bounds);
    CGFloat px = 1.0 / [UIScreen mainScreen].scale;
    CGFloat headerH = 52.0;
    CGFloat edge = BNLayoutPanelInset;
    self.titleLabel.frame = CGRectMake(edge, 14.0, cw - edge * 2.0 - BNTouchTargetMin, 24.0);
    self.closeButton.frame = CGRectMake(cw - BNSpace4 - BNTouchTargetMin, BNSpace4, BNTouchTargetMin, BNTouchTargetMin);
    self.headerSeparator.frame = CGRectMake(0, headerH - px, cw, px);

    CGFloat messageExtra = 0.0;
    if (self.messageText.length > 0) {
        self.messageLabel.hidden = NO;
        self.messageLabel.frame = CGRectMake(edge, headerH + 6.0, cw - edge * 2.0, 22.0);
        messageExtra = 28.0;
    } else {
        self.messageLabel.hidden = YES;
    }

    CGFloat tableTop = headerH + messageExtra;
    CGFloat footerH = showFooter ? 68.0 : BNSpace12;
    CGFloat footerY = ch - footerH;
    if (showFooter) {
        self.footerSeparator.frame = CGRectMake(0, footerY, cw, px);
        self.confirmButton.frame = CGRectMake(edge, footerY + BNSpace12, cw - edge * 2.0, BNTouchTargetMin);
    }

    self.tableView.scrollEnabled = YES;
    self.tableView.frame = CGRectMake(0, tableTop, cw, MAX(0.0, footerY - tableTop));
    [self.tableView layoutIfNeeded];
}

- (void)layoutCoinDrawer {
    if (self.dismissing) return;
    BOOL landscapeDrawer = [self isLandscapeDrawerLayout];
    CGRect targetFrame = [self drawerTargetFrameForHostBounds:self.bounds];
    [self applyDrawerChromeForLandscape:landscapeDrawer targetFrame:targetFrame];

    CGFloat cw = CGRectGetWidth(self.card.bounds);
    CGFloat ch = CGRectGetHeight(self.card.bounds);
    CGFloat px = 1.0 / [UIScreen mainScreen].scale;
    CGFloat headerH = 52.0;
    CGFloat edge = BNLayoutPanelInset;
    self.titleLabel.frame = CGRectMake(edge, 14.0, cw - edge * 2.0 - BNTouchTargetMin, 24.0);
    self.closeButton.frame = CGRectMake(cw - BNSpace4 - BNTouchTargetMin, BNSpace4, BNTouchTargetMin, BNTouchTargetMin);
    self.headerSeparator.frame = CGRectMake(0, headerH - px, cw, px);

    // Carousel area in upper third
    CGFloat carouselTop = landscapeDrawer ? MAX(76.0, ch * 0.115) : 64.0;
    CGFloat carouselH = 104.0;
    self.coinCarouselContainer.frame = CGRectMake(0, carouselTop, cw, carouselH);
    self.leftChevronButton.frame = CGRectMake(BNSpace8, (carouselH - BNTouchTargetMin) * 0.5, BNTouchTargetMin, BNTouchTargetMin);
    self.leftChevronIcon.frame = CGRectMake(15.0, BNSpace12, 14.0, 20.0);
    self.rightChevronButton.frame = CGRectMake(cw - BNSpace8 - BNTouchTargetMin, (carouselH - BNTouchTargetMin) * 0.5, BNTouchTargetMin, BNTouchTargetMin);
    self.rightChevronIcon.frame = CGRectMake(15.0, BNSpace12, 14.0, 20.0);

    [self applyCarouselGeometry];

    // Bottom action row
    CGFloat footerY = ch - 54.0;
    CGSize helpSize = [self.coinHelpButton sizeThatFits:CGSizeMake(160.0, BNTouchTargetMin)];
    CGFloat helpW = MIN(140.0, ceil(helpSize.width) + BNSpace12);
    self.coinHelpButton.frame = CGRectMake(cw - edge - helpW, footerY, helpW, BNTouchTargetMin);

    CGFloat likeW = MAX(140.0, CGRectGetMinX(self.coinHelpButton.frame) - edge - BNSpace8);
    self.alsoLikeButton.frame = CGRectMake(edge, footerY, likeW, BNTouchTargetMin);
    CGFloat boxSide = (CGFloat)BNIconSizeMedium;
    self.alsoLikeBox.frame = CGRectMake(0, (BNTouchTargetMin - boxSide) * 0.5, boxSide, boxSide);
    self.alsoLikeCheck.frame = CGRectMake(2.0, 2.0, boxSide - 4.0, boxSide - 4.0);
    self.alsoLikeLabel.frame = CGRectMake(boxSide + BNSpace8, 0, MAX(40.0, likeW - boxSide - BNSpace8), BNTouchTargetMin);

    // Center 22-niang + prompts between carousel and footer (transform-safe bounds + center)
    CGFloat contentTop = CGRectGetMaxY(self.coinCarouselContainer.frame) + BNSpace12;
    CGFloat contentBottom = footerY - BNSpace12;
    CGFloat availH = MAX(170.0, contentBottom - contentTop);
    CGFloat mascotH = MIN(156.0, MAX(116.0, availH - 64.0));
    CGFloat mascotW = round(mascotH * (288.0 / 312.0));
    CGFloat blockTotalH = mascotH + 8.0 + 18.0 + 4.0 + 20.0;
    CGFloat mascotY = contentTop + MAX(0.0, (availH - blockTotalH) * 0.42);

    self.mascotButton.bounds = CGRectMake(0, 0, mascotW, mascotH);
    self.mascotButton.center = CGPointMake(cw * 0.5, mascotY + mascotH * 0.5);
    self.mascotImageView.frame = self.mascotButton.bounds;
    CGFloat mascotBottom = mascotY + mascotH;
    self.promptHintLabel.frame = CGRectMake(16.0, mascotBottom + 8.0, cw - 32.0, 18.0);
    self.balanceLabel.frame = CGRectMake(16.0, CGRectGetMaxY(self.promptHintLabel.frame) + 4.0, cw - 32.0, 20.0);
}

- (void)applyCarouselGeometry {
    CGFloat cw = CGRectGetWidth(self.coinCarouselContainer.bounds);
    CGFloat ch = CGRectGetHeight(self.coinCarouselContainer.bounds);
    if (cw <= 0 || ch <= 0) return;

    CGFloat centerX = cw * 0.5;
    CGFloat cy = ch * 0.5;
    CGFloat bigSide = 94.0;
    CGFloat smallSide = 68.0;
    CGFloat sideOffset = (cw < 340.0) ? 90.0 : 102.0;

    CGRect oneFrame = CGRectZero;
    CGRect twoFrame = CGRectZero;
    if (self.selectedCoinIndex == 0) {
        oneFrame = CGRectMake(centerX - bigSide * 0.5, cy - bigSide * 0.5, bigSide, bigSide);
        twoFrame = CGRectMake(centerX + sideOffset - smallSide * 0.5, cy - smallSide * 0.5, smallSide, smallSide);
    } else {
        oneFrame = CGRectMake(centerX - sideOffset - smallSide * 0.5, cy - smallSide * 0.5, smallSide, smallSide);
        twoFrame = CGRectMake(centerX - bigSide * 0.5, cy - bigSide * 0.5, bigSide, bigSide);
    }

    self.blockOneButton.bounds = CGRectMake(0, 0, CGRectGetWidth(oneFrame), CGRectGetHeight(oneFrame));
    self.blockOneButton.center = CGPointMake(CGRectGetMidX(oneFrame), CGRectGetMidY(oneFrame));
    self.blockTwoButton.bounds = CGRectMake(0, 0, CGRectGetWidth(twoFrame), CGRectGetHeight(twoFrame));
    self.blockTwoButton.center = CGPointMake(CGRectGetMidX(twoFrame), CGRectGetMidY(twoFrame));

    BOOL twoEnabled = (self.rows.count > 1) ? self.rows[1].enabled : YES;
    self.blockOneButton.alpha = (self.selectedCoinIndex == 0) ? 1.0 : 0.88;
    self.blockTwoButton.alpha = twoEnabled ? ((self.selectedCoinIndex == 1) ? 1.0 : 0.88) : 0.36;

    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat shadowRadius = [theme radius:BNRadiusBadge];
    self.blockOneButton.layer.shadowColor = UIColor.blackColor.CGColor;
    self.blockOneButton.layer.shadowOpacity = (self.selectedCoinIndex == 0) ? 0.22 : 0.10;
    self.blockOneButton.layer.shadowRadius = (self.selectedCoinIndex == 0) ? 7.0 : 3.0;
    self.blockOneButton.layer.shadowOffset = CGSizeMake(0, 3);
    self.blockOneButton.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.blockOneButton.bounds cornerRadius:shadowRadius].CGPath;

    self.blockTwoButton.layer.shadowColor = UIColor.blackColor.CGColor;
    self.blockTwoButton.layer.shadowOpacity = (self.selectedCoinIndex == 1) ? 0.22 : 0.10;
    self.blockTwoButton.layer.shadowRadius = (self.selectedCoinIndex == 1) ? 7.0 : 3.0;
    self.blockTwoButton.layer.shadowOffset = CGSizeMake(0, 3);
    self.blockTwoButton.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.blockTwoButton.bounds cornerRadius:shadowRadius].CGPath;

    UIColor *chevColor = [theme color:BNColorRoleTextSecondary];
    // On option 1, option 2 sits on the right -> left arrow scrolls left to bring 2 into view.
    // On option 2, option 1 sits on the left -> right arrow scrolls right to bring 1 into view.
    BOOL canMoveLeft = (self.selectedCoinIndex == 0 && twoEnabled);
    BOOL canMoveRight = (self.selectedCoinIndex == 1);
    self.leftChevronIcon.image = [self chevronImagePointingLeft:YES solid:canMoveLeft color:chevColor];
    self.rightChevronIcon.image = [self chevronImagePointingLeft:NO solid:canMoveRight color:chevColor];
    self.leftChevronButton.enabled = canMoveLeft;
    self.rightChevronButton.enabled = canMoveRight;
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    if (self.mode == BNSheetModeCoin) {
        self.card.backgroundColor = [theme color:BNColorRoleBackgroundElevated];
        self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
        self.headerSeparator.backgroundColor = [theme color:BNColorRoleSeparator];
        [self.closeButton setImage:[theme iconNamed:@"close" size:BNIconSizeMedium filled:NO] forState:UIControlStateNormal];
        self.closeButton.tintColor = [theme color:BNColorRoleTextSecondary];

        [self.blockOneButton setImage:BNCoinBlockImageForCount(1) forState:UIControlStateNormal];
        [self.blockTwoButton setImage:BNCoinBlockImageForCount(2) forState:UIControlStateNormal];
        self.mascotImageView.image = BNMascot22JumpImageForCoinCount(self.selectedCoinIndex + 1);

        self.promptHintLabel.font = [theme font:BNTextRoleMeta];
        self.promptHintLabel.textColor = [theme color:BNColorRoleTextTertiary];
        self.balanceLabel.font = [theme monospacedFont:BNTextRoleCommentBody];
        self.balanceLabel.textColor = [theme color:BNColorRoleTextPrimary];

        self.alsoLikeLabel.font = [theme font:BNTextRoleCommentBody];
        self.alsoLikeLabel.textColor = [theme color:BNColorRoleTextPrimary];
        [self refreshAlsoLikeVisuals];

        self.coinHelpButton.titleLabel.font = [theme font:BNTextRoleMeta];
        [self.coinHelpButton setTitleColor:[theme color:BNColorRoleAccentText] forState:UIControlStateNormal];
        [self applyCarouselGeometry];
        return;
    }

    BOOL drawer = [self usesDrawerPresentation];
    self.scrim.backgroundColor = (drawer && [self isLandscapeDrawerLayout]) ? UIColor.clearColor : [theme color:BNColorRoleOverlay];
    self.card.backgroundColor = [theme color:BNColorRoleBackgroundElevated];
    if (!drawer) {
        self.card.layer.cornerRadius = [theme radius:BNRadiusPanel];
    }
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.messageLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.headerSeparator.backgroundColor = [theme color:BNColorRoleSeparator];
    self.footerSeparator.backgroundColor = [theme color:BNColorRoleSeparator];
    [self.closeButton setImage:[theme iconNamed:@"close" size:BNIconSizeMedium filled:NO] forState:UIControlStateNormal];
    self.closeButton.tintColor = [theme color:BNColorRoleTextSecondary];
    self.tableView.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    [self.cancelButton setTitleColor:[theme color:BNColorRoleTextSecondary] forState:UIControlStateNormal];
    self.confirmButton.backgroundColor = [theme color:BNColorRoleAccent];
    [self.confirmButton setTitleColor:[theme color:BNColorRoleOnAccent] forState:UIControlStateNormal];
    [self.tableView reloadData];
    if (drawer) [self setNeedsLayout];
}

- (void)setCoinLikeSelected:(BOOL)coinLikeSelected {
    _coinLikeSelected = coinLikeSelected;
    [self refreshAlsoLikeVisuals];
}

- (void)setCoinBalance:(double)coinBalance {
    _coinBalance = coinBalance;
    [self refreshBalanceLabel];
}

- (void)refreshBalanceLabel {
    if (self.mode != BNSheetModeCoin) return;
    double balance = self.coinBalance;
    if (balance < 0 && [BNAccountSession sharedSession].hasCoinBalance) {
        balance = [BNAccountSession sharedSession].coinBalance;
    }
    if (balance >= 0) {
        self.balanceLabel.text = [NSString stringWithFormat:@"硬币余额：%.1f", balance];
    } else if ([BNAccountSession sharedSession].loggedIn) {
        self.balanceLabel.text = @"硬币余额：--";
    } else {
        self.balanceLabel.text = @"登录后可查看硬币余额";
    }
}

- (void)refreshAlsoLikeVisuals {
    if (self.mode != BNSheetModeCoin) return;
    BNTheme *theme = [BNTheme sharedTheme];
    self.alsoLikeBox.layer.cornerRadius = [theme radius:BNRadiusMicro];
    if (self.coinLikeSelected) {
        self.alsoLikeBox.backgroundColor = [theme color:BNColorRoleAccent];
        self.alsoLikeBox.layer.borderWidth = 0.0;
        self.alsoLikeCheck.hidden = NO;
        self.alsoLikeCheck.image = [theme iconNamed:@"check" size:14 filled:NO];
        self.alsoLikeCheck.tintColor = [theme color:BNColorRoleOnAccent];
    } else {
        self.alsoLikeBox.backgroundColor = UIColor.clearColor;
        self.alsoLikeBox.layer.borderWidth = 1.5;
        self.alsoLikeBox.layer.borderColor = [[theme color:BNColorRoleTextTertiary] CGColor];
        self.alsoLikeCheck.hidden = YES;
    }
}

#pragma mark - Coin Drawer Interactions

- (void)selectCoinOptionAtIndex:(NSInteger)index armed:(BOOL)armed {
    (void)armed;
    if (self.mode != BNSheetModeCoin) return;
    [self switchToCoinIndex:index animated:(self.window != nil && ![BNTheme sharedTheme].reduceMotion)];
}

- (void)switchToCoinIndex:(NSInteger)index animated:(BOOL)animated {
    if (self.submittingCoin || self.draggingMascot) return;
    if (index < 0 || index >= (NSInteger)self.rows.count) return;
    if (!self.rows[index].enabled) {
        BNShowToast(self.rows[index].subtitle.length ? self.rows[index].subtitle : @"该档位暂不可投币", NO);
        return;
    }
    self.selectedCoinIndex = index;
    for (NSInteger i = 0; i < (NSInteger)self.rows.count; i++) {
        self.rows[i].selected = (i == index);
    }
    BNTheme *theme = [BNTheme sharedTheme];
    self.mascotImageView.image = BNMascot22JumpImageForCoinCount(index + 1);

    void (^apply)(void) = ^{
        [self applyCarouselGeometry];
    };
    if (animated && self.window && !theme.reduceMotion) {
        [UIView animateWithDuration:BNMotionPanel
                              delay:0
             usingSpringWithDamping:0.80
              initialSpringVelocity:0.35
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:apply
                         completion:nil];
    } else {
        apply();
    }
}

- (void)leftChevronTapped {
    if (self.submittingCoin) return;
    [self switchToCoinIndex:1 animated:YES];
}

- (void)rightChevronTapped {
    if (self.submittingCoin) return;
    [self switchToCoinIndex:0 animated:YES];
}

- (void)blockButtonTapped:(UIButton *)sender {
    if (self.submittingCoin) return;
    [self switchToCoinIndex:sender.tag animated:YES];
}

- (void)alsoLikeTapped {
    if (self.submittingCoin) return;
    self.coinLikeSelected = !self.coinLikeSelected;
}

- (void)coinHelpTapped {
    UIViewController *presenter = nil;
    UIResponder *resp = self.nextResponder;
    while (resp) {
        if ([resp isKindOfClass:UIViewController.class]) {
            presenter = (UIViewController *)resp;
            break;
        }
        resp = resp.nextResponder;
    }
    if (!presenter) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"如何获取硬币"
                                                                   message:@"每日登录可获得 1 枚登录硬币，投给喜欢的视频可支持 UP 主创作（每次 1～2 枚，不可撤回）。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer == self.mascotPanGesture) {
        if (self.submittingCoin) return NO;
        CGPoint v = [self.mascotPanGesture velocityInView:self.card];
        return fabs(v.y) > fabs(v.x);
    }
    if (gestureRecognizer == self.carouselPanGesture) {
        if (self.submittingCoin || self.draggingMascot) return NO;
        CGPoint v = [self.carouselPanGesture velocityInView:self.coinCarouselContainer];
        return fabs(v.x) > fabs(v.y) * 1.1;
    }
    return YES;
}

- (void)handleCarouselSwipe:(UIPanGestureRecognizer *)gesture {
    if (self.submittingCoin || self.draggingMascot) return;
    if (gesture.state == UIGestureRecognizerStateEnded) {
        CGFloat dx = [gesture translationInView:self.coinCarouselContainer].x;
        CGFloat vx = [gesture velocityInView:self.coinCarouselContainer].x;
        if (dx < -30.0 || vx < -260.0) {
            [self switchToCoinIndex:1 animated:YES];
        } else if (dx > 30.0 || vx > 260.0) {
            [self switchToCoinIndex:0 animated:YES];
        }
    }
}

- (UIButton *)activeCoinBlockButton {
    return (self.selectedCoinIndex == 1) ? self.blockTwoButton : self.blockOneButton;
}

- (CGFloat)coinMascotMaxLiftDistance {
    CGFloat mascotRestMinY = self.mascotButton.center.y - CGRectGetHeight(self.mascotButton.bounds) * 0.5;
    CGFloat blockBottomY = CGRectGetMaxY(self.coinCarouselContainer.frame) - 18.0;
    return MAX(68.0, mascotRestMinY - blockBottomY);
}

- (void)applyCoinDragVisualsForDeltaY:(CGFloat)dy allowPeakBurst:(BOOL)allowPeakBurst {
    CGFloat maxLift = [self coinMascotMaxLiftDistance];
    CGFloat visualLift = 0.0;
    CGFloat progress = 0.0;
    if (dy <= 0.0) {
        CGFloat lift = -dy;
        visualLift = (lift <= maxLift)
            ? lift
            : (maxLift + 14.0 * (1.0 - exp(-(lift - maxLift) / 36.0)));
        progress = MIN(1.0, MAX(0.0, lift / maxLift));
    } else {
        visualLift = -(12.0 * (1.0 - exp(-dy / 40.0)));
        progress = 0.0;
    }

    self.mascotDragOffsetY = -visualLift;
    CGFloat scaleX = 1.0 - 0.03 * progress;
    CGFloat scaleY = 1.0 + 0.04 * progress;
    self.mascotButton.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(scaleX, scaleY),
                                                          CGAffineTransformMakeTranslation(0.0, -visualLift));

    UIButton *activeBlock = [self activeCoinBlockButton];
    CGFloat blockPhase = MIN(1.0, MAX(0.0, (progress - 0.72) / 0.28));
    CGFloat blockLift = -12.0 * blockPhase;
    CGFloat blockScale = 1.0 + 0.09 * blockPhase;
    activeBlock.transform = (blockPhase > 0.0)
        ? CGAffineTransformConcat(CGAffineTransformMakeScale(blockScale, blockScale),
                                  CGAffineTransformMakeTranslation(0.0, blockLift))
        : CGAffineTransformIdentity;

    BOOL nextArmed = self.coinDragArmedAtTop ? (progress >= 0.90) : (progress >= 0.95);
    self.coinDragArmedAtTop = nextArmed;
    BNTheme *theme = [BNTheme sharedTheme];
    if (nextArmed) {
        self.promptHintLabel.text = @"松手投币";
        self.promptHintLabel.textColor = [theme color:BNColorRoleAccentText];
        if (allowPeakBurst && !self.coinDragPeakBurstFired) {
            self.coinDragPeakBurstFired = YES;
            CGPoint sparkCenter = [self.card convertPoint:activeBlock.center fromView:self.coinCarouselContainer];
            [self playSparklesFromPoint:sparkCenter];
        }
    } else {
        if (progress < 0.85) {
            self.coinDragPeakBurstFired = NO;
        }
        self.promptHintLabel.text = (progress >= 0.15) ? @"继续上划至顶部投币" : @"上划或点击22娘投硬币";
        self.promptHintLabel.textColor = [theme color:BNColorRoleTextTertiary];
    }
}

- (void)resetMascotDragAnimated:(BOOL)animated {
    self.coinDragArmedAtTop = NO;
    self.coinDragPeakBurstFired = NO;
    self.mascotDragOffsetY = 0.0;
    BNTheme *theme = [BNTheme sharedTheme];
    self.promptHintLabel.text = @"上划或点击22娘投硬币";
    self.promptHintLabel.textColor = [theme color:BNColorRoleTextTertiary];
    void (^reset)(void) = ^{
        self.mascotButton.transform = CGAffineTransformIdentity;
        [self activeCoinBlockButton].transform = CGAffineTransformIdentity;
    };
    if (animated && self.window && !theme.reduceMotion) {
        [UIView animateWithDuration:BNMotionPanel
                              delay:0.0
             usingSpringWithDamping:0.74
              initialSpringVelocity:0.25
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:reset
                         completion:nil];
    } else {
        reset();
    }
}

#if BN_AUTOMATION
- (void)applyCoinDragPreviewProgress:(CGFloat)progress {
    if (self.mode != BNSheetModeCoin) return;
    [self layoutIfNeeded];
    CGFloat clamped = MIN(1.0, MAX(0.0, progress));
    self.coinDragArmedAtTop = NO;
    self.coinDragPeakBurstFired = NO;
    CGFloat dy = -(clamped * [self coinMascotMaxLiftDistance]);
    [self applyCoinDragVisualsForDeltaY:dy allowPeakBurst:NO];
}
#endif

- (void)handleMascotPan:(UIPanGestureRecognizer *)gesture {
    if (self.submittingCoin) return;
    CGFloat dy = [gesture translationInView:self.card].y;
    CGFloat vy = [gesture velocityInView:self.card].y;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.draggingMascot = YES;
        self.coinDragArmedAtTop = NO;
        self.coinDragPeakBurstFired = NO;
        [self.mascotButton.layer removeAllAnimations];
        [[self activeCoinBlockButton].layer removeAllAnimations];
        [self applyCoinDragVisualsForDeltaY:dy allowPeakBurst:YES];
    } else if (gesture.state == UIGestureRecognizerStateChanged) {
        if (!self.draggingMascot) return;
        [self applyCoinDragVisualsForDeltaY:dy allowPeakBurst:YES];
    } else if (gesture.state == UIGestureRecognizerStateEnded) {
        self.draggingMascot = NO;
        CGFloat maxLift = [self coinMascotMaxLiftDistance];
        CGFloat finalProgress = (dy < 0.0) ? MIN(1.0, (-dy) / maxLift) : 0.0;
        BOOL shouldSubmit = self.coinDragArmedAtTop && (finalProgress >= 0.92) && (vy <= 180.0);
        if (shouldSubmit) {
            NSInteger idx = self.selectedCoinIndex;
            BOOL enabled = (idx >= 0 && idx < (NSInteger)self.rows.count && self.rows[idx].enabled);
            if (enabled) {
                [self submitCoinJumpFromOffsetY:self.mascotDragOffsetY alreadyAtPeak:YES];
            } else {
                [self resetMascotDragAnimated:YES];
                NSString *msg = (idx >= 0 && idx < (NSInteger)self.rows.count && self.rows[idx].subtitle.length)
                    ? self.rows[idx].subtitle
                    : @"该档位暂不可投币";
                BNShowToast(msg, NO);
            }
        } else {
            [self resetMascotDragAnimated:YES];
        }
    } else if (gesture.state == UIGestureRecognizerStateCancelled || gesture.state == UIGestureRecognizerStateFailed) {
        self.draggingMascot = NO;
        [self resetMascotDragAnimated:YES];
    }
}

- (void)mascotTapped {
    if (self.submittingCoin || self.draggingMascot) return;
    [self submitCoinJumpFromOffsetY:0.0 alreadyAtPeak:NO];
}

- (void)playSparklesFromPoint:(CGPoint)origin {
    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *gold = [theme color:BNColorRoleCoinGold];
    UIColor *accent = [theme color:BNColorRoleAccent];
    for (NSInteger i = 0; i < 8; i++) {
        BOOL useGold = (i % 2 == 0);
        CGFloat dotSide = useGold ? 5.0 : 4.0;
        CALayer *dot = [CALayer layer];
        dot.bounds = CGRectMake(0, 0, dotSide, dotSide);
        dot.cornerRadius = dotSide * 0.5;
        dot.position = origin;
        dot.backgroundColor = (useGold ? gold : accent).CGColor;
        [self.card.layer addSublayer:dot];

        CGFloat angle = (CGFloat)i * (M_PI * 2.0 / 8.0) + 0.22;
        CGFloat dist = useGold ? 36.0 : 28.0;
        CGPoint dst = CGPointMake(origin.x + cos(angle) * dist, origin.y + sin(angle) * dist);

        CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position"];
        move.fromValue = [NSValue valueWithCGPoint:origin];
        move.toValue = [NSValue valueWithCGPoint:dst];

        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @(1.0);
        fade.toValue = @(0.0);

        CAAnimationGroup *group = [CAAnimationGroup animation];
        group.animations = @[move, fade];
        group.duration = BNMotionPage;
        group.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        group.removedOnCompletion = NO;
        group.fillMode = kCAFillModeForwards;

        [CATransaction begin];
        [CATransaction setCompletionBlock:^{
            [dot removeFromSuperlayer];
        }];
        [dot addAnimation:group forKey:@"coinSpark"];
        [CATransaction commit];
    }
}

- (void)submitCoinJumpFromOffsetY:(CGFloat)offsetY alreadyAtPeak:(BOOL)alreadyAtPeak {
    (void)offsetY;
    if (self.submittingCoin) return;
    NSInteger idx = self.selectedCoinIndex;
    if (idx < 0 || idx >= (NSInteger)self.rows.count) return;
    BNSheetRow *pickedRow = self.rows[idx];
    if (!pickedRow.enabled) {
        [self resetMascotDragAnimated:YES];
        BNShowToast(pickedRow.subtitle.length ? pickedRow.subtitle : @"该档位暂不可投币", NO);
        return;
    }

    self.submittingCoin = YES;
    self.scrim.userInteractionEnabled = NO;
    self.closeButton.enabled = NO;
    self.coinCarouselContainer.userInteractionEnabled = NO;
    self.mascotButton.userInteractionEnabled = NO;

    NSInteger coinCount = pickedRow.identifier >= 2 ? 2 : 1;
    BOOL alsoLike = self.coinLikeSelected;
    NSArray<NSNumber *> *selectedIndices = @[@(idx)];
    void (^finishSubmit)(void) = ^{
        if (self.coinConfirmHandler) {
            self.coinConfirmHandler(coinCount, alsoLike);
        } else if (self.confirmHandler) {
            self.confirmHandler(selectedIndices);
        } else {
            [self dismiss];
        }
    };

    BNTheme *theme = [BNTheme sharedTheme];
    self.promptHintLabel.text = @"上划或点击22娘投硬币";
    self.promptHintLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.coinDragArmedAtTop = NO;
    self.coinDragPeakBurstFired = NO;
    self.mascotDragOffsetY = 0.0;
    UIButton *activeBlock = [self activeCoinBlockButton];

    if (theme.reduceMotion) {
        self.mascotButton.transform = CGAffineTransformIdentity;
        activeBlock.transform = CGAffineTransformIdentity;
        finishSubmit();
        return;
    }

    if (alreadyAtPeak) {
        CGPoint sparkCenter = [self.card convertPoint:activeBlock.center fromView:self.coinCarouselContainer];
        [self playSparklesFromPoint:sparkCenter];
        [UIView animateWithDuration:0.10 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
            activeBlock.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(1.10, 1.10),
                                                            CGAffineTransformMakeTranslation(0.0, -14.0));
        } completion:^(BOOL innerDone) {
            (void)innerDone;
            [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.68 initialSpringVelocity:0.3 options:UIViewAnimationOptionCurveEaseOut animations:^{
                activeBlock.transform = CGAffineTransformIdentity;
                self.mascotButton.transform = CGAffineTransformIdentity;
            } completion:^(BOOL settleDone) {
                (void)settleDone;
                finishSubmit();
            }];
        }];
        return;
    }

    CGFloat jumpDistance = [self coinMascotMaxLiftDistance];
    [UIView animateWithDuration:0.15 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.mascotButton.transform = CGAffineTransformMakeTranslation(0, -jumpDistance);
    } completion:^(BOOL finished) {
        (void)finished;
        CGPoint sparkCenter = [self.card convertPoint:activeBlock.center fromView:self.coinCarouselContainer];
        [self playSparklesFromPoint:sparkCenter];
        [UIView animateWithDuration:0.12 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            activeBlock.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(1.09, 1.09),
                                                            CGAffineTransformMakeTranslation(0, -12.0));
        } completion:^(BOOL innerDone) {
            (void)innerDone;
            [UIView animateWithDuration:0.20 delay:0 usingSpringWithDamping:0.65 initialSpringVelocity:0.3 options:UIViewAnimationOptionCurveEaseOut animations:^{
                activeBlock.transform = CGAffineTransformIdentity;
                self.mascotButton.transform = CGAffineTransformIdentity;
            } completion:^(BOOL settleDone) {
                (void)settleDone;
                finishSubmit();
            }];
        }];
    }];
}

#pragma mark - Show & Dismiss

- (void)showInView:(UIView *)host {
    [self showInView:host drawerAnchorView:nil];
}

- (void)showInView:(UIView *)host drawerAnchorView:(UIView *)drawerAnchorView {
    self.drawerAnchorView = drawerAnchorView;
    self.frame = host.bounds;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [host addSubview:self];
    [self refreshBalanceLabel];
    [self applyTheme];
    [self setNeedsLayout];
    [self layoutIfNeeded];

    BOOL reduce = [[BNTheme sharedTheme] reduceMotion];
    if ([self usesDrawerPresentation]) {
        BOOL landscape = [self isLandscapeDrawerLayout];
        self.scrim.alpha = 0;
        self.card.transform = landscape
            ? CGAffineTransformMakeTranslation(CGRectGetWidth(self.card.bounds), 0)
            : CGAffineTransformMakeTranslation(0, CGRectGetHeight(self.card.bounds));
        [UIView animateWithDuration:(reduce ? 0 : BNMotionPage)
                              delay:0
                            options:UIViewAnimationOptionCurveEaseOut
                         animations:^{
            self.scrim.alpha = 1;
            self.card.transform = CGAffineTransformIdentity;
        } completion:nil];
        return;
    }

    self.alpha = 0;
    self.card.transform = CGAffineTransformMakeScale(0.96, 0.96);
    [UIView animateWithDuration:(reduce ? 0 : BNMotionFade)
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.alpha = 1;
        self.card.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)dismiss {
    if (self.dismissing) return;
    self.dismissing = YES;
    self.userInteractionEnabled = NO;
    void (^onDismiss)(void) = self.dismissHandler;
    self.dismissHandler = nil;
    BOOL reduce = [[BNTheme sharedTheme] reduceMotion];
    if ([self usesDrawerPresentation]) {
        BOOL landscape = [self isLandscapeDrawerLayout];
        CGAffineTransform outTx = landscape
            ? CGAffineTransformMakeTranslation(CGRectGetWidth(self.card.bounds), 0)
            : CGAffineTransformMakeTranslation(0, CGRectGetHeight(self.card.bounds));
        NSString *tag = (self.mode == BNSheetModeCoin) ? @"coin_sheet" : @"drawer_sheet";
        BNTrace(@"%@ dismiss landscape=%d tx=%.0f center=(%.0f,%.0f)",
                tag, landscape ? 1 : 0, landscape ? outTx.tx : outTx.ty, self.card.center.x, self.card.center.y);
        [UIView animateWithDuration:(reduce ? 0 : BNMotionPanel)
                              delay:0
                            options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            self.scrim.alpha = 0;
            self.card.transform = outTx;
        } completion:^(BOOL finished) {
            (void)finished;
            BNTrace(@"%@ dismiss_done center=(%.0f,%.0f) tx=%.0f ty=%.0f",
                    tag, self.card.center.x, self.card.center.y, self.card.transform.tx, self.card.transform.ty);
            [self removeFromSuperview];
            if (onDismiss) onDismiss();
        }];
        return;
    }

    [UIView animateWithDuration:(reduce ? 0 : BNMotionPress) animations:^{
        self.alpha = 0;
    } completion:^(BOOL finished) {
        (void)finished;
        [self removeFromSuperview];
        if (onDismiss) onDismiss();
    }];
}

- (void)scrimTapped {
    if (self.submittingCoin) return;
    [self dismiss];
}

- (void)cancelTapped {
    if (self.submittingCoin) return;
    [self dismiss];
}

- (void)confirmTapped {
    if (self.submittingCoin) return;
    NSMutableArray<NSNumber *> *selected = [NSMutableArray array];
    for (NSInteger index = 0; index < (NSInteger)self.rows.count; index++) {
        if (self.rows[index].selected) [selected addObject:@(index)];
    }
    if (self.confirmHandler) self.confirmHandler(selected.copy);
}

#pragma mark - UITableViewDataSource & Delegate

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.rows.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BNSheetCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row" forIndexPath:indexPath];
    [cell configureRow:self.rows[indexPath.row] mode:self.mode];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    if (indexPath.row >= (NSInteger)self.rows.count) return;
    BNSheetRow *row = self.rows[indexPath.row];
    if (!row.enabled) return;
    if (self.mode == BNSheetModeImmediate) {
        if (self.rowHandler) self.rowHandler(indexPath.row);
        return;
    }
    if (self.mode == BNSheetModeSingle) {
        for (BNSheetRow *candidate in self.rows) candidate.selected = NO;
        row.selected = YES;
    } else {
        row.selected = !row.selected;
    }
    [tableView reloadData];
}

@end

@implementation BNSheetRow
+ (instancetype)rowWithTitle:(NSString *)title
                    subtitle:(NSString *)subtitle
                  identifier:(long long)identifier
                    selected:(BOOL)selected
                     enabled:(BOOL)enabled {
    BNSheetRow *row = [BNSheetRow new];
    row.title = title;
    row.subtitle = subtitle ?: @"";
    row.identifier = identifier;
    row.selected = selected;
    row.enabled = enabled;
    return row;
}
@end
