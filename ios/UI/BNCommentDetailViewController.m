#import "BNCommentDetailViewController.h"
#import "BNTheme.h"
#import "BNComponents.h"
#import "BNBiliClient.h"
#import "BNAccountSession.h"
#import "BNCommentCell.h"
#import "BNCommentText.h"
#import "BNCommentTextView.h"
#import "BNImageLoader.h"
#import "BNCommentComposerView.h"
#import "BNCommentAccountPopoverView.h"
#import "BNLoginViewController.h"
#import "BNEmojiPickerView.h"
#import "BNTrace.h"
#import "BNAutomation.h"
#import "BNImageViewerViewController.h"
#import "BNLinkRouter.h"
#import "BNNavigationController.h"
#import "BNUserSpaceViewController.h"

@interface BNCommentDetailHitButton : UIButton
@property (nonatomic, assign) UIEdgeInsets hitOutsets;
@end

@implementation BNCommentDetailHitButton
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    (void)event;
    if (self.hidden || !self.userInteractionEnabled || self.alpha <= 0.01) return NO;
    CGRect expanded = CGRectMake(CGRectGetMinX(self.bounds) - self.hitOutsets.left,
                                 CGRectGetMinY(self.bounds) - self.hitOutsets.top,
                                 CGRectGetWidth(self.bounds) + self.hitOutsets.left + self.hitOutsets.right,
                                 CGRectGetHeight(self.bounds) + self.hitOutsets.top + self.hitOutsets.bottom);
    return CGRectContainsPoint(expanded, point);
}
@end

@interface BNCommentDetailHeaderView : UIView
@property (nonatomic, assign) CGFloat horizontalInset;
@property (nonatomic, copy) NSArray<BNComment *> *replies;
@property (nonatomic, copy, nullable) void (^replyHandler)(void);
@property (nonatomic, copy, nullable) void (^likeHandler)(void);
@property (nonatomic, copy, nullable) void (^hateHandler)(void);
@property (nonatomic, copy, nullable) void (^shareHandler)(UIView *sourceView);
@property (nonatomic, copy, nullable) void (^toggleExpandHandler)(void);
@property (nonatomic, copy, nullable) void (^sortHandler)(void);
@property (nonatomic, copy, nullable) void (^openImageHandler)(NSInteger index);
@property (nonatomic, copy, nullable) void (^openURLHandler)(NSURL *url);
@property (nonatomic, copy, nullable) void (^openUserSpaceHandler)(void);
- (void)setSortMode:(NSInteger)mode;
- (void)configureWithComment:(BNComment *)comment total:(long long)total width:(CGFloat)width expanded:(BOOL)expanded;
- (CGRect)imageRectAtIndex:(NSInteger)index inView:(nullable UIView *)targetView;
- (void)applyTheme;
+ (CGFloat)heightForComment:(BNComment *)comment total:(long long)total width:(CGFloat)width expanded:(BOOL)expanded;
+ (CGFloat)heightForComment:(BNComment *)comment
                      total:(long long)total
                      width:(CGFloat)width
                   expanded:(BOOL)expanded
            horizontalInset:(CGFloat)horizontalInset;
@end

@implementation BNCommentDetailHeaderView {
    UIImageView *_avatar;
    UIImageView *_vipBadge;
    UILabel *_initial;
    UILabel *_name;
    BNCommentBadge *_levelBadge;
    BNCommentBadge *_upBadge;
    BNCommentTextView *_body;
    BNCommentDetailHitButton *_expandButton;
    BNCommentImageGridView *_imageGrid;
    UILabel *_meta;
    BNCommentAuthorHitButton *_authorHeaderButton;
    BNCommentActionBarView *_actionBar;
    UIView *_separatorBand;
    UIView *_divider;
    UILabel *_section;
    BNCommentDetailHitButton *_sortButton;
    BNComment *_comment;
    long long _total;
    CGFloat _width;
    BOOL _expanded;
    NSInteger _avatarGeneration;
    id _avatarLoadToken;
    NSString *_loadedAvatarURL;
    CGFloat _cachedLayoutWidth;
    BOOL _cachedLayoutDark;
    CGFloat _cachedNameW;
    CGFloat _cachedLevelW;
    CGFloat _cachedUpW;
    CGFloat _cachedBodyHeight;
    BOOL _cachedShowsToggle;
    CGFloat _cachedImagesHeight;
    CGFloat _cachedMetaW;
    CGFloat _cachedActionHeight;
}

+ (NSCache<NSString *, NSNumber *> *)headerHeightCache {
    static NSCache<NSString *, NSNumber *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 400;
    });
    return cache;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _horizontalInset = BNCommentEdgeInset;
    self.backgroundColor = UIColor.clearColor;
    self.clipsToBounds = NO;

    _avatar = [UIImageView new];
    _avatar.contentMode = UIViewContentModeScaleAspectFill;
    _avatar.clipsToBounds = YES;
    _avatar.userInteractionEnabled = NO;
    [self addSubview:_avatar];

    _initial = [UILabel new];
    _initial.textAlignment = NSTextAlignmentCenter;
    _initial.userInteractionEnabled = NO;
    [self addSubview:_initial];

    _vipBadge = [UIImageView new];
    _vipBadge.contentMode = UIViewContentModeScaleAspectFit;
    _vipBadge.userInteractionEnabled = NO;
    _vipBadge.hidden = YES;
    [self addSubview:_vipBadge];

    _name = [UILabel new];
    _name.font = [[BNTheme sharedTheme] font:BNTextRoleCommentName];
    _name.numberOfLines = 1;
    _name.lineBreakMode = NSLineBreakByTruncatingTail;
    _name.userInteractionEnabled = NO;
    [self addSubview:_name];

    _levelBadge = [BNCommentBadge pillBadgeWithText:nil];
    _levelBadge.hidden = YES;
    _levelBadge.userInteractionEnabled = NO;
    [self addSubview:_levelBadge];

    _upBadge = [BNCommentBadge pillBadgeWithText:nil];
    [_upBadge configureUpBadge];
    _upBadge.userInteractionEnabled = NO;
    [self addSubview:_upBadge];

    _meta = [UILabel new];
    _meta.font = [[BNTheme sharedTheme] font:BNTextRoleCommentTime];
    _meta.numberOfLines = 1;
    _meta.lineBreakMode = NSLineBreakByTruncatingTail;
    _meta.userInteractionEnabled = NO;
    [self addSubview:_meta];

    _authorHeaderButton = [BNCommentAuthorHitButton buttonWithType:UIButtonTypeCustom];
    _authorHeaderButton.accessibilityLabel = @"查看评论者主页";
    [_authorHeaderButton addTarget:self action:@selector(authorTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_authorHeaderButton];

    _body = [[BNCommentTextView alloc] initWithFrame:CGRectZero];
    _body.maximumLines = 0;
    _body.linksEnabled = YES;
    __weak typeof(self) weakSelf = self;
    _body.openURLHandler = ^(NSURL *url) {
        if (weakSelf.openURLHandler) weakSelf.openURLHandler(url);
    };
    [self addSubview:_body];

    _expandButton = [BNCommentDetailHitButton buttonWithType:UIButtonTypeSystem];
    _expandButton.hitOutsets = UIEdgeInsetsMake(4.0, 8.0, 4.0, 8.0);
    _expandButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    _expandButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleCommentMeta];
    [_expandButton setTitle:@"展开" forState:UIControlStateNormal];
    _expandButton.hidden = YES;
    [_expandButton addTarget:self action:@selector(expandTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_expandButton];

    _imageGrid = [[BNCommentImageGridView alloc] initWithFrame:CGRectZero];
    _imageGrid.hidden = YES;
    _imageGrid.openImageHandler = ^(NSInteger index) {
        if (weakSelf.openImageHandler) weakSelf.openImageHandler(index);
    };
    [self addSubview:_imageGrid];

    _actionBar = [[BNCommentActionBarView alloc] initWithFrame:CGRectZero];
    _actionBar.likeHandler = ^{
        if (weakSelf.likeHandler) weakSelf.likeHandler();
    };
    _actionBar.hateHandler = ^{
        if (weakSelf.hateHandler) weakSelf.hateHandler();
    };
    _actionBar.shareHandler = ^(UIView *sourceView) {
        if (weakSelf.shareHandler) weakSelf.shareHandler(sourceView);
    };
    _actionBar.replyHandler = ^{
        if (weakSelf.replyHandler) weakSelf.replyHandler();
    };
    [self addSubview:_actionBar];

    _separatorBand = [UIView new];
    [self addSubview:_separatorBand];

    _section = [UILabel new];
    _section.font = [[BNTheme sharedTheme] font:BNTextRoleCommentName];
    [self addSubview:_section];

    _sortButton = [BNCommentDetailHitButton buttonWithType:UIButtonTypeSystem];
    _sortButton.hitOutsets = UIEdgeInsetsMake(2.0, 8.0, 2.0, 8.0);
    _sortButton.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleMeta];
    _sortButton.imageEdgeInsets = UIEdgeInsetsMake(0, -4, 0, 4);
    _sortButton.titleEdgeInsets = UIEdgeInsetsMake(0, 2, 0, -2);
    [_sortButton setTitle:@"按热度" forState:UIControlStateNormal];
    [_sortButton addTarget:self action:@selector(sortTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_sortButton];

    _divider = [UIView new];
    [self addSubview:_divider];

    [self applyTheme];
    return self;
}

- (void)dealloc {
    if (_avatarLoadToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:_avatarLoadToken];
        _avatarLoadToken = nil;
    }
}

- (void)recomputeCachedMetricsForWidth:(CGFloat)width {
    CGFloat textWidth = MAX(width - self.horizontalInset * 2.0 - BNContentX, 80.0);
    BNTheme *theme = [BNTheme sharedTheme];
    _cachedLayoutWidth = width;
    _cachedLayoutDark = theme.isDark;
    _cachedLevelW = [_levelBadge preferredWidth];
    _cachedUpW = _upBadge.hidden ? 0.0 : [_upBadge preferredWidth];
    _cachedNameW = _name.text.length ? ceil([_name.text sizeWithAttributes:@{NSFontAttributeName: _name.font}].width) : 40.0;
    BOOL showsToggle = NO;
    _cachedBodyHeight = [BNCommentText cachedHeightForCommentBody:_comment
                                                             font:[theme font:BNTextRoleCommentBody]
                                                            color:[theme color:BNColorRoleTextPrimary]
                                                            width:textWidth
                                                         expanded:_expanded
                                                    minimumHeight:[theme lineHeight:BNTextRoleCommentBody]
                                                      showsToggle:&showsToggle];
    _cachedShowsToggle = showsToggle;
    _body.maximumLines = (showsToggle && !_expanded) ? BNCommentCollapsedMaxLines : 0;
    _cachedImagesHeight = [BNCommentImageGridView heightForPictures:_comment.pictures width:textWidth];
    NSString *metaText = [BNCommentText headerMetaForComment:_comment];
    _cachedMetaW = [BNCommentActionBarView measureMetaWidth:metaText];
    _cachedActionHeight = [BNCommentActionBarView heightForComment:_comment metaWidth:_cachedMetaW width:textWidth];
}

- (void)configureWithComment:(BNComment *)comment total:(long long)total width:(CGFloat)width expanded:(BOOL)expanded {
    _comment = comment;
    _total = total;
    _width = width;
    _expanded = expanded;
    _avatarGeneration += 1;
    if (_avatarLoadToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:_avatarLoadToken];
        _avatarLoadToken = nil;
    }
    NSInteger generation = _avatarGeneration;
    self.frame = CGRectMake(0.0, 0.0, width, [BNCommentDetailHeaderView heightForComment:comment total:total width:width expanded:expanded horizontalInset:self.horizontalInset]);
    _name.text = comment.uname.length ? comment.uname : @"用户";
    _initial.text = comment.uname.length ? [comment.uname substringToIndex:1] : @"?";
    _vipBadge.image = comment.isVip ? [[BNTheme sharedTheme] vipAvatarBadgeImage] : nil;
    _vipBadge.hidden = !comment.isVip;
    [_levelBadge configureLevelForComment:comment];
    _upBadge.hidden = !comment.isUp;
    _section.text = total > 0 ? [NSString stringWithFormat:@"共 %@ 条回复", BNFormatCount(total)] : @"全部回复";
    _meta.text = [BNCommentText headerMetaForComment:comment];
    [self applyTheme];

    CGFloat inset = self.horizontalInset;
    CGFloat textX = inset + BNContentX;
    CGFloat textWidth = MAX(width - inset * 2.0 - BNContentX, 80.0);
    [self recomputeCachedMetricsForWidth:width];
    [_actionBar configureWithComment:comment width:textWidth metaWidth:_cachedMetaW];
    if (_cachedBodyHeight > 0 &&
        (fabs(CGRectGetWidth(_body.bounds) - textWidth) > 0.5 ||
         fabs(CGRectGetHeight(_body.bounds) - _cachedBodyHeight) > 0.5)) {
        _body.frame = CGRectMake(textX, BNCommentTop + 20.0 + (_cachedMetaW > 0.0 ? 18.0 : 0.0) + 10.0, textWidth, _cachedBodyHeight);
    }

    __weak typeof(self) weakSelf = self;
    [_body setBodyBuilder:^NSAttributedString *{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self->_comment) return nil;
        BNTheme *t = [BNTheme sharedTheme];
        return [BNCommentText bodyForComment:self->_comment font:[t font:BNTextRoleCommentBody] color:[t color:BNColorRoleTextPrimary]];
    }];
    [_imageGrid configureWithPictures:comment.pictures width:textWidth];
    NSString *avatarURL = comment.avatar ?: @"";
    BOOL sameAvatar = (_avatar.image != nil && _loadedAvatarURL.length > 0 && [_loadedAvatarURL isEqualToString:avatarURL]);
    if (sameAvatar) {
        _initial.hidden = YES;
        _avatar.backgroundColor = UIColor.clearColor;
    } else {
        UIImage *cachedAvatar = avatarURL.length
            ? [[BNImageLoader sharedLoader] cachedAvatarAtURL:avatarURL targetWidth:BNAvatarSide * 2]
            : nil;
        if (cachedAvatar) {
            _avatar.image = cachedAvatar;
            _avatar.backgroundColor = UIColor.clearColor;
            _loadedAvatarURL = avatarURL;
            _initial.hidden = YES;
        } else {
            _avatar.image = nil;
            _avatar.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleControlFill];
            _initial.hidden = NO;
            _loadedAvatarURL = nil;
            if (avatarURL.length) {
                _avatarLoadToken = [[BNImageLoader sharedLoader] loadAvatarAtURL:avatarURL targetWidth:BNAvatarSide * 2 completion:^(UIImage *image) {
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self || self->_avatarGeneration != generation) return;
                    self->_avatarLoadToken = nil;
                    if (!image) return;
                    self->_avatar.image = image;
                    self->_avatar.backgroundColor = UIColor.clearColor;
                    self->_loadedAvatarURL = avatarURL;
                    self->_initial.hidden = YES;
                }];
            }
        }
    }
    [self setNeedsLayout];
}

- (CGRect)imageRectAtIndex:(NSInteger)index inView:(nullable UIView *)targetView {
    return [_imageGrid imageRectAtIndex:index inView:targetView];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    if (width <= 0.0) return;
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat inset = self.horizontalInset;
    CGFloat textX = inset + BNContentX;
    CGFloat textWidth = MAX(width - inset * 2.0 - BNContentX, 80.0);
    if (_comment && (fabs(width - _cachedLayoutWidth) >= 0.5 || _cachedLayoutDark != theme.isDark)) {
        [self recomputeCachedMetricsForWidth:width];
        [_actionBar configureWithComment:_comment width:textWidth metaWidth:_cachedMetaW];
    }
    CGFloat topY = BNCommentTop;
    _avatar.frame = CGRectMake(inset, topY, BNAvatarSide, BNAvatarSide);
    _avatar.layer.cornerRadius = BNAvatarSide / 2.0;
    _initial.frame = _avatar.frame;
    _vipBadge.frame = CGRectMake(CGRectGetMaxX(_avatar.frame) - 12.0, CGRectGetMaxY(_avatar.frame) - 12.0, 14.0, 14.0);
    CGFloat nameY = topY;
    CGFloat levelW = _cachedLevelW;
    CGFloat upW = _cachedUpW;
    CGFloat badgeReserve = 0.0;
    if (levelW > 0) badgeReserve += (badgeReserve > 0 ? 4.0 : 6.0) + levelW;
    if (upW > 0) badgeReserve += (badgeReserve > 0 ? 4.0 : 6.0) + upW;
    CGFloat maxNameW = MAX(20.0, textWidth - badgeReserve);
    CGFloat rawNameW = _cachedNameW;
    CGFloat nameW = MIN(MAX(20.0, rawNameW), maxNameW);
    _name.frame = CGRectMake(textX, nameY, nameW, 20.0);
    CGFloat cursorX = CGRectGetMaxX(_name.frame) + 6.0;
    if (levelW > 0) {
        _levelBadge.frame = CGRectMake(cursorX, nameY + 3.0, levelW, 14.0);
        cursorX += levelW + 4.0;
    } else {
        _levelBadge.frame = CGRectZero;
    }
    if (upW > 0) {
        _upBadge.frame = CGRectMake(cursorX, nameY + 2.0, upW, 16.0);
    } else {
        _upBadge.frame = CGRectZero;
    }
    _authorHeaderButton.frame = CGRectMake(inset - 6.0, MAX(0.0, topY - 6.0), MAX(0.0, width - inset * 2.0 + 12.0), BNAvatarSide + 12.0);
    _authorHeaderButton.avatarHitRect = CGRectMake(0.0, 0.0, BNAvatarSide + 10.0, BNAvatarSide + 10.0);
    _authorHeaderButton.nameHitRect = CGRectMake(6.0 + BNContentX - 4.0, 4.0, nameW + 8.0, 22.0);

    CGFloat cursorY = nameY + 20.0;
    if (_cachedMetaW > 0.0) {
        CGFloat metaY = cursorY + 2.0;
        _meta.frame = CGRectMake(textX, metaY, textWidth, 16.0);
        cursorY = metaY + 16.0;
    } else {
        _meta.frame = CGRectZero;
    }

    BOOL showsToggle = _cachedShowsToggle;
    CGFloat bodyHeight = _cachedBodyHeight;
    _body.maximumLines = (showsToggle && !_expanded) ? BNCommentCollapsedMaxLines : 0;
    if (bodyHeight > 0.0) {
        cursorY += 10.0;
        _body.frame = CGRectMake(textX, cursorY, textWidth, bodyHeight);
        cursorY += bodyHeight;
    } else {
        _body.frame = CGRectZero;
    }
    _expandButton.hidden = !showsToggle;
    if (showsToggle) {
        [_expandButton setTitle:(_expanded ? @"收起" : @"展开") forState:UIControlStateNormal];
        _expandButton.frame = CGRectMake(textX, cursorY + 6.0, textWidth, 24.0);
        cursorY += 6.0 + 24.0;
    } else {
        _expandButton.frame = CGRectZero;
    }
    CGFloat imagesHeight = _cachedImagesHeight;
    if (imagesHeight > 0.0) {
        cursorY += 10.0;
        _imageGrid.frame = CGRectMake(textX, cursorY, textWidth, imagesHeight);
        cursorY += imagesHeight;
    } else {
        _imageGrid.frame = CGRectZero;
    }

    CGFloat bottomY = MAX(cursorY, topY + BNAvatarSide) + 10.0;
    CGFloat actionHeight = _cachedActionHeight;
    _actionBar.frame = CGRectMake(textX, bottomY, textWidth, actionHeight);
    CGFloat bandY = bottomY + actionHeight + BNCommentBottom;
    _separatorBand.frame = CGRectMake(0.0, bandY, width, 6.0);

    CGFloat sectionRowY = bandY + 6.0;
    _section.frame = CGRectMake(inset, sectionRowY + 10.0, MAX(80.0, width - inset * 2.0 - 104.0), 20.0);
    _sortButton.frame = CGRectMake(width - inset - 96.0, sectionRowY, 96.0, 40.0);
    CGFloat onePixel = 1.0 / [UIScreen mainScreen].scale;
    _divider.frame = CGRectMake(0.0, sectionRowY + 40.0 - onePixel, width, onePixel);
}

- (void)authorTapped {
    if (self.openUserSpaceHandler) self.openUserSpaceHandler();
}

- (void)expandTapped {
    if (self.toggleExpandHandler) self.toggleExpandHandler();
}

- (void)sortTapped {
    if (self.sortHandler) self.sortHandler();
}

- (void)setSortMode:(NSInteger)mode {
    [_sortButton setTitle:mode == 2 ? @"按时间" : @"按热度" forState:UIControlStateNormal];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.backgroundColor = UIColor.clearColor;
    _avatar.backgroundColor = _avatar.image ? UIColor.clearColor : [theme color:BNColorRoleControlFill];
    BNStyleAvatarRing(_avatar);
    _initial.textColor = [theme color:BNColorRoleTextSecondary];
    _initial.font = [theme font:BNTextRoleCommentName];
    _vipBadge.image = _comment.isVip ? [theme vipAvatarBadgeImage] : nil;
    _name.textColor = _comment.vipPinkName ? [theme color:BNColorRoleVipPink] : [theme color:BNColorRoleTextPrimary];
    _meta.font = [theme font:BNTextRoleCommentTime];
    _meta.textColor = [theme color:BNColorRoleCommentAux];
    _separatorBand.backgroundColor = [theme color:BNColorRoleReplyBox];
    _divider.backgroundColor = [theme color:BNColorRoleSeparator];
    _section.font = [theme font:BNTextRoleCommentName];
    _section.textColor = [theme color:BNColorRoleTextPrimary];
    [_sortButton setImage:[theme iconNamed:@"sort-bars" size:14 filled:NO] forState:UIControlStateNormal];
    _sortButton.tintColor = [theme color:BNColorRoleTextSecondary];
    [_sortButton setTitleColor:[theme color:BNColorRoleTextSecondary] forState:UIControlStateNormal];
    _sortButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    [_expandButton setTitleColor:[theme color:BNColorRoleReplyAuthor] forState:UIControlStateNormal];
    [_actionBar applyTheme];
    [_levelBadge applyLevelThemeForComment:_comment];
    [_upBadge configureUpBadge];
    [_imageGrid applyTheme];
    if (_comment) {
        __weak typeof(self) weakSelf = self;
        [_body setBodyBuilder:^NSAttributedString *{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || !self->_comment) return nil;
            BNTheme *t = [BNTheme sharedTheme];
            return [BNCommentText bodyForComment:self->_comment font:[t font:BNTextRoleCommentBody] color:[t color:BNColorRoleTextPrimary]];
        }];
    }
}

+ (CGFloat)heightForComment:(BNComment *)comment total:(long long)total width:(CGFloat)width expanded:(BOOL)expanded {
    return [self heightForComment:comment total:total width:width expanded:expanded horizontalInset:BNCommentEdgeInset];
}

+ (CGFloat)heightForComment:(BNComment *)comment
                      total:(long long)total
                      width:(CGFloat)width
                   expanded:(BOOL)expanded
            horizontalInset:(CGFloat)horizontalInset {
    (void)total;
    if (!comment || width <= 0.0) return 0.0;
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat textWidth = MAX(width - horizontalInset * 2.0 - BNContentX, 80.0);
    NSString *metaText = [BNCommentText headerMetaForComment:comment];
    CGFloat metaW = [BNCommentActionBarView measureMetaWidth:metaText];
    BOOL twoLine = [BNCommentActionBarView usesTwoLineLayoutForComment:comment metaWidth:metaW width:textWidth];
    long widthHalf = lrint(width * 2.0);
    long insetHalf = lrint(horizontalInset * 2.0);
    NSString *cacheKey = [NSString stringWithFormat:@"hdr4:%lld:%ld:%ld:%d:%d:%d:%d:%lu:%lu:%lu:%lu",
                          comment.rpid,
                          widthHalf,
                          insetHalf,
                          theme.isDark ? 1 : 0,
                          expanded ? 1 : 0,
                          comment.upLiked ? 1 : 0,
                          twoLine ? 1 : 0,
                          (unsigned long)comment.message.length,
                          (unsigned long)comment.replyBody.length,
                          (unsigned long)comment.pictures.count,
                          (unsigned long)comment.jumpUrls.count];
    NSNumber *cached = [[self headerHeightCache] objectForKey:cacheKey];
    if (cached) return (CGFloat)cached.doubleValue;

    CGFloat cursorY = BNCommentTop + 20.0 + (metaW > 0.0 ? 18.0 : 0.0);
    BOOL showsToggle = NO;
    CGFloat bodyHeight = [BNCommentText cachedHeightForCommentBody:comment
                                                              font:[theme font:BNTextRoleCommentBody]
                                                             color:[theme color:BNColorRoleTextPrimary]
                                                             width:textWidth
                                                          expanded:expanded
                                                     minimumHeight:[theme lineHeight:BNTextRoleCommentBody]
                                                       showsToggle:&showsToggle];
    if (bodyHeight > 0.0) {
        cursorY += 10.0 + bodyHeight;
    }
    if (showsToggle) {
        cursorY += 6.0 + 24.0;
    }
    CGFloat imagesHeight = [BNCommentImageGridView heightForPictures:comment.pictures width:textWidth];
    if (imagesHeight > 0.0) {
        cursorY += 10.0 + imagesHeight;
    }
    CGFloat bottomY = MAX(cursorY, BNCommentTop + BNAvatarSide) + 10.0;
    CGFloat actionHeight = [BNCommentActionBarView heightForComment:comment metaWidth:metaW width:textWidth];
    CGFloat rootBottomY = bottomY + actionHeight + BNCommentBottom;
    CGFloat result = ceil(rootBottomY + 6.0 + 40.0);
    [[self headerHeightCache] setObject:@(result) forKey:cacheKey];
    return result;
}
@end

@interface BNReplyFooterView : UIView
@property (nonatomic, copy, nullable) void (^retryHandler)(void);
- (void)configureText:(NSString *)text loading:(BOOL)loading retry:(BOOL)retry;
- (void)applyTheme;
@end
@implementation BNReplyFooterView {
    UIActivityIndicatorView *_spinner;
    UILabel *_label;
    UIButton *_button;
}
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    _spinner.hidesWhenStopped = YES;
    [self addSubview:_spinner];
    _label = [UILabel new];
    _label.font = [[BNTheme sharedTheme] font:BNTextRoleMeta];
    _label.textAlignment = NSTextAlignmentCenter;
    [self addSubview:_label];
    _button = [UIButton buttonWithType:UIButtonTypeSystem];
    _button.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    [_button setTitle:@"重试" forState:UIControlStateNormal];
    [_button addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_button];
    [self applyTheme];
    return self;
}
- (void)configureText:(NSString *)text loading:(BOOL)loading retry:(BOOL)retry {
    _label.text = text;
    _button.hidden = !retry;
    if (loading) [_spinner startAnimating]; else [_spinner stopAnimating];
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);
    if (!_button.hidden) {
        _label.frame = CGRectMake(BNSpace16, 12.0, width - BNSpace16 * 2.0, height - 56.0);
        _button.frame = CGRectMake((width - 80.0) / 2.0, height - 46.0, 80.0, BNTouchTargetMin);
        _spinner.frame = CGRectZero;
    } else if (_spinner.isAnimating) {
        _button.frame = CGRectZero;
        CGFloat textW = _label.text.length
            ? ceil([_label.text sizeWithAttributes:@{NSFontAttributeName: _label.font}].width)
            : 0.0;
        CGFloat totalW = 20.0 + (textW > 0.0 ? (6.0 + textW) : 0.0);
        CGFloat startX = floor((width - totalW) * 0.5);
        _spinner.frame = CGRectMake(startX, (height - 20.0) * 0.5, 20.0, 20.0);
        _label.textAlignment = NSTextAlignmentLeft;
        _label.frame = CGRectMake(startX + 26.0, 0.0, textW, height);
    } else {
        _button.frame = CGRectZero;
        _spinner.frame = CGRectZero;
        _label.textAlignment = NSTextAlignmentCenter;
        _label.frame = CGRectMake(BNSpace16, 0.0, width - BNSpace16 * 2.0, height);
    }
}
- (void)tapped {
    if (self.retryHandler) self.retryHandler();
}
- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    _label.textColor = [theme color:BNColorRoleTextTertiary];
    _spinner.color = [theme color:BNColorRoleTextTertiary];
    [_button setTitleColor:[theme color:BNColorRoleAccentText] forState:UIControlStateNormal];
}
@end

@interface BNCommentDetailViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) BNComment *rootComment;
@property (nonatomic, assign) long long oid;
@property (nonatomic, assign) NSInteger replyType;
@property (nonatomic, assign) long long upperMid;
@property (nonatomic, strong) BNIconButton *backButton;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIView *headerDivider;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) BNCommentComposerView *composer;
@property (nonatomic, strong) BNEmojiPickerView *emojiPicker;
@property (nonatomic, strong) NSLayoutConstraint *pickerBottom;
@property (nonatomic, strong) NSLayoutConstraint *composerHeight;
@property (nonatomic, strong) NSLayoutConstraint *emojiHeight;
@property (nonatomic, assign) BOOL emojiOpen;
@property (nonatomic, strong, nullable) BNComment *activeReply;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *likingRpids;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *hatingRpids;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *expandedRpids;
@property (nonatomic, assign) BOOL rootExpanded;
@property (nonatomic, strong) BNCommentDetailHeaderView *commentHeader;
@property (nonatomic, strong) BNReplyFooterView *footer;
@property (nonatomic, copy) NSArray<BNComment *> *replies;
@property (nonatomic, assign) long long total;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL skeleton;
@property (nonatomic, assign) BOOL isEnd;
@property (nonatomic, assign) BOOL failed;
@property (nonatomic, assign) BOOL didLoad;
@property (nonatomic, copy) NSString *failureMessage;
@property (nonatomic, assign) NSInteger generation;
@property (nonatomic, assign) NSInteger targetSearchPagesLoaded;
@property (nonatomic, assign) BOOL targetJumpResolved;
@property (nonatomic, assign) BOOL targetPinnedFallback;
@property (nonatomic, assign) long long highlightedRpid;
@property (nonatomic, assign) NSInteger highlightToken;
@property (nonatomic, assign) CGFloat lastHeaderWidth;
@property (nonatomic, assign) BOOL headerDirty;
@property (nonatomic, assign) BOOL replyAutotestRan;
@property (nonatomic, assign) BOOL likeAutotestRan;
@property (nonatomic, assign) NSInteger sortMode;
@property (nonatomic, strong) UIControl *modalScrim;
@property (nonatomic, assign) BOOL composerEditing;
@property (nonatomic, assign) BOOL modalActive;
@property (nonatomic, assign) NSInteger selectedCommentSlot;
@property (nonatomic, weak, nullable) BNCommentAccountPopoverView *accountPopover;
@property (nonatomic, assign) BOOL replyPickerAutotestRan;
@end

@implementation BNCommentDetailViewController

- (instancetype)initWithComment:(BNComment *)comment oid:(long long)oid upperMid:(long long)upperMid {
    return [self initWithComment:comment oid:oid replyType:1 upperMid:upperMid];
}

- (instancetype)initWithComment:(BNComment *)comment
                            oid:(long long)oid
                      replyType:(NSInteger)replyType
                       upperMid:(long long)upperMid {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    _rootComment = comment;
    _oid = oid;
    _replyType = replyType > 0 ? replyType : 1;
    _upperMid = upperMid;
    _total = comment.replyCount;
    _generation = 1;
    _sortMode = 3;
    _likingRpids = [NSMutableSet set];
    _hatingRpids = [NSMutableSet set];
    _expandedRpids = [NSMutableSet set];
    _selectedCommentSlot = -1;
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
    self.view.backgroundColor = self.inlineMode ? UIColor.clearColor : [[BNTheme sharedTheme] color:BNColorRoleBackground];
    _backButton = [[BNIconButton alloc] initWithIcon:@"chevron-left" size:20];
    _backButton.translatesAutoresizingMaskIntoConstraints = NO;
    _backButton.accessibilityLabel = self.inlineMode ? @"返回评论列表" : @"返回视频";
    [_backButton addTarget:self action:@selector(backTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_backButton];
    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.text = self.inlineMode ? @"回复详情" : @"评论详情";
    _titleLabel.textAlignment = self.inlineMode ? NSTextAlignmentCenter : NSTextAlignmentLeft;
    [self.view addSubview:_titleLabel];
    _headerDivider = [UIView new];
    _headerDivider.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_headerDivider];
    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _tableView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableView.backgroundColor = UIColor.clearColor;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.allowsSelection = NO;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _tableView.estimatedRowHeight = 0;
    _tableView.rowHeight = 110;
    _tableView.contentInset = UIEdgeInsetsMake(0, 0, 24, 0);
    _tableView.scrollIndicatorInsets = UIEdgeInsetsMake(4.0, 0.0, 10.0, 2.0);
    [_tableView registerClass:[BNCommentCell class] forCellReuseIdentifier:@"reply"];
    [_tableView registerClass:[BNCommentSkeletonCell class] forCellReuseIdentifier:@"skeleton"];
    [self.view addSubview:_tableView];
    BNInstallHorizontalSwipeGuard(_tableView);

    _modalScrim = [UIControl new];
    _modalScrim.translatesAutoresizingMaskIntoConstraints = NO;
    _modalScrim.alpha = 0.0;
    _modalScrim.hidden = YES;
    [_modalScrim addTarget:self action:@selector(modalScrimTapped) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *scrimPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(modalScrimSwallowPan:)];
    [_modalScrim addGestureRecognizer:scrimPan];
    [self.view addSubview:_modalScrim];

    _composer = [[BNCommentComposerView alloc] initWithFrame:CGRectZero];
    _composer.translatesAutoresizingMaskIntoConstraints = NO;
    __weak typeof(self) weakComposerSelf = self;
    _composer.cancelHandler = ^{ [weakComposerSelf cancelReplyTarget]; };
    _composer.sendHandler = ^(NSString *text) { [weakComposerSelf sendReply:text]; };
    _composer.emojiToggleHandler = ^{ [weakComposerSelf toggleEmojiPicker]; };
    _composer.accountTapHandler = ^(UIView *sourceView) {
        (void)sourceView;
        [weakComposerSelf openAccountSelectorPopover];
    };
    _composer.textFieldFocusHandler = ^{
        weakComposerSelf.composerEditing = YES;
        [weakComposerSelf setEmojiDrawerOpen:NO animated:YES];
        [weakComposerSelf updateComposerModalStateAnimated:YES];
    };
    _composer.textFieldBlurHandler = ^{
        weakComposerSelf.composerEditing = NO;
        [weakComposerSelf updateComposerModalStateAnimated:YES];
    };
    [self.view addSubview:_composer];

    _emojiPicker = [[BNEmojiPickerView alloc] initWithFrame:CGRectZero];
    _emojiPicker.translatesAutoresizingMaskIntoConstraints = NO;
    _emojiPicker.hidden = YES;
    _emojiPicker.selectEmoteHandler = ^(NSString *token) {
        [weakComposerSelf.composer insertTextAtCursor:token];
    };
    _emojiPicker.backspaceHandler = ^{
        [weakComposerSelf.composer deleteBackwardSmartEmote];
    };
    [self.view addSubview:_emojiPicker];

    _pickerBottom = [_emojiPicker.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    _emojiHeight = [_emojiPicker.heightAnchor constraintEqualToConstant:0];
    _composerHeight = [_composer.heightAnchor constraintEqualToConstant:_composer.preferredHeight];
    [NSLayoutConstraint activateConstraints:@[
        [_backButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:4.0],
        [_backButton.topAnchor constraintEqualToAnchor:self.topLayoutGuide.bottomAnchor constant:2.0],
        [_backButton.widthAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_backButton.heightAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_titleLabel.centerYAnchor constraintEqualToAnchor:_backButton.centerYAnchor],
        [_headerDivider.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:self.inlineMode ? BNLayoutEdgeCompact : 0.0],
        [_headerDivider.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:self.inlineMode ? -BNLayoutEdgeCompact : 0.0],
        [_headerDivider.topAnchor constraintEqualToAnchor:_backButton.bottomAnchor constant:2.0],
        [_headerDivider.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],
        [_tableView.topAnchor constraintEqualToAnchor:_headerDivider.bottomAnchor],
        [_tableView.bottomAnchor constraintEqualToAnchor:_composer.topAnchor],
        [_modalScrim.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_modalScrim.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_modalScrim.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_modalScrim.bottomAnchor constraintEqualToAnchor:_composer.topAnchor],
        [_composer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_composer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_composer.bottomAnchor constraintEqualToAnchor:_emojiPicker.topAnchor],
        _composerHeight,
        [_emojiPicker.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_emojiPicker.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        _emojiHeight,
        _pickerBottom,
    ]];
    [self resetComposerToDefault];
    if (self.inlineMode) {
        [NSLayoutConstraint activateConstraints:@[
            [_titleLabel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
            [_titleLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_backButton.trailingAnchor constant:4],
            [_tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
            [_tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        ]];
    } else {
        [NSLayoutConstraint activateConstraints:@[
            [_titleLabel.leadingAnchor constraintEqualToAnchor:_backButton.trailingAnchor constant:6],
            [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-24],
            [_tableView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:24],
            [_tableView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-24],
        ]];
        NSLayoutConstraint *wide = [_tableView.widthAnchor constraintEqualToConstant:760];
        wide.priority = 750;
        wide.active = YES;
        [_tableView.widthAnchor constraintLessThanOrEqualToAnchor:self.view.widthAnchor constant:-48].active = YES;
        [_tableView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor].active = YES;
    }
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountChanged:) name:BNAccountDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountSlotsChanged:) name:BNAccountSlotsDidChangeNotification object:nil];
    [self syncComposerAccountButton];
    [self applyTheme];
    [self startLoading];
}

- (void)accountChanged:(NSNotification *)note {
    (void)note;
    [self.emojiPicker reloadPackages];
    [self syncComposerAccountButton];
}

- (void)accountSlotsChanged:(NSNotification *)note {
    (void)note;
    [self syncComposerAccountButton];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.accountPopover dismissAnimated:NO];
    self.accountPopover = nil;
    [self closeInputAccessories];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [self.accountPopover dismissAnimated:NO];
    self.accountPopover = nil;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.didLoad && !self.loading) [self startLoading];
    if ([BNAutomationAction(@"BN_REPLY_AUTO_BACK") isEqualToString:@"1"]) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf.navigationController popViewControllerAnimated:YES];
        });
    }
}

- (void)updateBackButtonVisibility {
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && ![panelNav.viewControllers containsObject:self]) {
        return;
    }
    BOOL canPop = (panelNav && panelNav.viewControllers.count > 1)
        || (self.inlineBackHandler != nil)
        || (self.navigationController && self.navigationController.viewControllers.count > 1)
        || (!panelNav && !self.inlineMode);
    self.backButton.hidden = !canPop;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateBackButtonVisibility];
    self.backButton.layer.cornerRadius = CGRectGetHeight(self.backButton.bounds) / 2.0;
    if (self.inlineMode && self.view.superview) {
        UIColor *hostBg = self.view.superview.backgroundColor;
        CGFloat alpha = 0.0;
        if (hostBg && ![hostBg isEqual:UIColor.clearColor] &&
            [hostBg getRed:NULL green:NULL blue:NULL alpha:&alpha] && alpha > 0.9 &&
            ![hostBg isEqual:self.view.backgroundColor]) {
            self.view.backgroundColor = hostBg;
            self.view.opaque = YES;
            self.tableView.backgroundColor = hostBg;
            self.tableView.opaque = YES;
            for (UITableViewCell *cell in self.tableView.visibleCells) {
                if ([cell isKindOfClass:BNCommentCell.class]) {
                    ((BNCommentCell *)cell).surfaceBackgroundColor = hostBg;
                }
            }
        }
    }
    [self updateTableHeader];
}

- (void)startLoading {
    if (self.oid <= 0 || self.rootComment.rpid <= 0) {
        self.failed = YES;
        self.failureMessage = @"评论信息不完整";
        [self updateFooter];
        return;
    }
    self.loading = YES;
    self.skeleton = YES;
    self.failed = NO;
    self.isEnd = NO;
    self.replies = @[];
    self.total = self.rootComment.replyCount;
    self.targetSearchPagesLoaded = 0;
    self.targetJumpResolved = NO;
    self.targetPinnedFallback = NO;
    self.highlightedRpid = 0;
    self.highlightToken += 1;
    self.generation += 1;
    [[BNBiliClient sharedClient] resetRepliesForOid:self.oid replyType:self.replyType root:self.rootComment.rpid upperMid:self.upperMid mode:self.sortMode];
    [self.tableView reloadData];
    [self updateFooter];
    [self fetchPageFirst:YES];
}

#if BN_AUTOMATION
- (void)scheduleQAFlashScrollbarIfNeeded {
    if (!BNAutomationFlag(@"BN_QA_FLASH_SCROLLBAR")) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.modalActive) return;
        [self.tableView layoutIfNeeded];
        CGFloat maxOffset = self.tableView.contentSize.height - CGRectGetHeight(self.tableView.bounds);
        if (maxOffset > 0.0) {
            if (self.tableView.contentOffset.y < 1.0 && ![BNAutomationValue(@"BN_REPLY_SCROLL") length]) {
                [self.tableView setContentOffset:CGPointMake(0, MIN(40.0, maxOffset)) animated:NO];
            }
            [self.tableView flashScrollIndicators];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) innerSelf = weakSelf;
                if (innerSelf && !innerSelf.modalActive) {
                    [innerSelf.tableView flashScrollIndicators];
                }
            });
        }
    });
}
#endif

- (void)flashHighlightForReplyRpid:(long long)rpid {
    if (rpid <= 0) return;
    self.highlightedRpid = rpid;
    NSInteger token = ++self.highlightToken;
    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *wash = [theme color:BNColorRoleAccentSoft];
    NSUInteger rowIdx = [self.replies indexOfObjectPassingTest:^BOOL(BNComment *item, NSUInteger idx, BOOL *stop) {
        (void)idx;
        if (item.rpid == rpid) {
            if (stop) *stop = YES;
            return YES;
        }
        return NO;
    }];
    if (rowIdx != NSNotFound) {
        NSIndexPath *ip = [NSIndexPath indexPathForRow:(NSInteger)rowIdx inSection:0];
        UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:ip];
        if ([cell isKindOfClass:BNCommentCell.class]) {
            ((BNCommentCell *)cell).highlightWashActive = YES;
        }
        if (cell) {
            cell.contentView.backgroundColor = wash;
        }
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.85 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.highlightToken != token) return;
        self.highlightedRpid = 0;
        NSUInteger curIdx = [self.replies indexOfObjectPassingTest:^BOOL(BNComment *item, NSUInteger idx, BOOL *stop) {
            (void)idx;
            if (item.rpid == rpid) {
                if (stop) *stop = YES;
                return YES;
            }
            return NO;
        }];
        UITableViewCell *cell = (curIdx != NSNotFound)
            ? [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:(NSInteger)curIdx inSection:0]]
            : nil;
        if (cell && ![BNTheme sharedTheme].reduceMotion) {
            UIColor *restBg = ([cell isKindOfClass:BNCommentCell.class] && ((BNCommentCell *)cell).surfaceBackgroundColor)
                ? ((BNCommentCell *)cell).surfaceBackgroundColor
                : [[BNTheme sharedTheme] color:BNColorRoleBackground];
            [UIView animateWithDuration:0.45 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
                cell.contentView.backgroundColor = restBg;
            } completion:^(BOOL finished) {
                (void)finished;
                if ([cell isKindOfClass:BNCommentCell.class] && self.highlightedRpid != rpid) {
                    ((BNCommentCell *)cell).highlightWashActive = NO;
                }
            }];
        } else if (cell) {
            if ([cell isKindOfClass:BNCommentCell.class]) {
                ((BNCommentCell *)cell).highlightWashActive = NO;
            } else {
                cell.contentView.backgroundColor = UIColor.clearColor;
            }
        }
    });
}

- (NSInteger)resolveTargetReplyJumpIfNeeded {
    if (self.targetJumpResolved || !self.targetReply || self.targetReply.rpid <= 0) {
        return NSNotFound;
    }
    long long targetRpid = self.targetReply.rpid;
    NSUInteger matchIdx = [self.replies indexOfObjectPassingTest:^BOOL(BNComment *item, NSUInteger idx, BOOL *stop) {
        (void)idx;
        if (item.rpid == targetRpid) {
            if (stop) *stop = YES;
            return YES;
        }
        return NO;
    }];
    if (matchIdx != NSNotFound) {
        self.targetJumpResolved = YES;
        NSIndexPath *ip = [NSIndexPath indexPathForRow:(NSInteger)matchIdx inSection:0];
        BOOL animated = ![BNTheme sharedTheme].reduceMotion && self.tableView.window != nil;
        if (self.tableView.window != nil && (NSInteger)matchIdx < [self.tableView numberOfRowsInSection:0]) {
            [self.view layoutIfNeeded];
            [self.tableView layoutIfNeeded];
            [self.tableView scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:animated];
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((animated ? 0.25 : 0.02) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (self) [self flashHighlightForReplyRpid:targetRpid];
            });
        } else {
            self.highlightedRpid = targetRpid;
        }
        BNTrace(@"reply_detail target_jump rpid=%lld row=%lu strategy=matched", targetRpid, (unsigned long)matchIdx);
        return (NSInteger)matchIdx;
    }
    if (!self.isEnd && self.targetSearchPagesLoaded < 5 && !self.loading) {
        self.targetSearchPagesLoaded += 1;
        [self loadMore];
        return NSNotFound;
    }
    if (self.isEnd || self.targetSearchPagesLoaded >= 5) {
        self.targetJumpResolved = YES;
        self.targetPinnedFallback = YES;
        NSMutableArray<BNComment *> *merged = [NSMutableArray arrayWithObject:self.targetReply];
        for (BNComment *item in self.replies) {
            if (item.rpid != targetRpid) [merged addObject:item];
        }
        self.replies = merged.copy;
        [self.tableView reloadData];
        [self updateFooter];
        if (self.tableView.window != nil && [self.tableView numberOfRowsInSection:0] > 0) {
            [self.view layoutIfNeeded];
            [self.tableView layoutIfNeeded];
            [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]
                                  atScrollPosition:UITableViewScrollPositionTop
                                          animated:![BNTheme sharedTheme].reduceMotion];
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (self) [self flashHighlightForReplyRpid:targetRpid];
            });
        } else {
            self.highlightedRpid = targetRpid;
        }
        BNTrace(@"reply_detail target_jump rpid=%lld row=0 strategy=pinned_fallback", targetRpid);
        return 0;
    }
    return NSNotFound;
}

- (void)fetchPageFirst:(BOOL)first {
#if BN_AUTOMATION
    if (first && BNAutomationFlag(@"BN_QA_SHOW_SYNTHETIC_COMMENTS") && self.rootComment.rpid == 9900101) {
        self.loading = NO;
        self.skeleton = NO;
        self.failed = NO;
        self.didLoad = YES;
        self.isEnd = YES;
        self.replies = self.rootComment.previewReplies ?: @[];
        self.total = MAX((long long)self.replies.count, self.rootComment.replyCount);
        [self.tableView reloadData];
        self.headerDirty = YES;
        [self updateTableHeader];
        [self updateFooter];
        [self resolveTargetReplyJumpIfNeeded];
        [self scheduleQAFlashScrollbarIfNeeded];
        return;
    }
#endif
    NSInteger generation = self.generation;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] loadNextReplyPageForOid:self.oid replyType:self.replyType root:self.rootComment.rpid mode:self.sortMode completion:^(BNReplyPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.generation) return;
        if (error || !page) {
            self.loading = NO;
            self.skeleton = NO;
            self.failed = YES;
            self.failureMessage = error.localizedDescription ?: @"回复加载失败，请重试";
            [self.tableView reloadData];
            [self updateFooter];
            BNTrace(@"reply_detail error message=%@", self.failureMessage);
            return;
        }
        NSArray<BNComment *> *incoming = page.replies ?: @[];
        if (self.targetPinnedFallback && self.targetReply && self.targetReply.rpid > 0) {
            NSMutableArray<BNComment *> *merged = [NSMutableArray arrayWithObject:self.targetReply];
            for (BNComment *item in incoming) {
                if (item.rpid != self.targetReply.rpid) [merged addObject:item];
            }
            incoming = merged.copy;
        }
        NSUInteger snapshotCount = self.replies.count;
        NSUInteger precomputeStart = (first || snapshotCount == 0 || self.targetPinnedFallback) ? 0 : MIN(snapshotCount, incoming.count);
        CGFloat detailWidth = self.isViewLoaded ? CGRectGetWidth(self.tableView.bounds) : 0.0;
        if (detailWidth <= 0.0 && self.isViewLoaded) {
            detailWidth = CGRectGetWidth(self.view.bounds);
        }
        if (detailWidth <= 0.0) {
            detailWidth = 360.0;
        }
        [BNCommentCell precomputeLayoutForComments:incoming
                                        startIndex:precomputeStart
                                             width:detailWidth
                                      showsPreview:NO
                                        completion:^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || generation != self.generation) return;
            self.loading = NO;
            self.skeleton = NO;
            self.failed = NO;
            self.didLoad = YES;
            if (page.root) self.rootComment = page.root;
            self.isEnd = page.isEnd;
            NSUInteger oldCount = self.replies.count;
            self.replies = incoming;
            if (first && self.replies.count == 0 && self.isEnd) {
                self.total = 0;
                self.rootComment.replyCount = 0;
            } else {
                self.total = MAX(page.total, self.total);
            }
            if (first || oldCount == 0 || self.targetPinnedFallback) {
                [self.tableView reloadData];
            } else if (self.replies.count > oldCount && oldCount == snapshotCount) {
                NSMutableArray *paths = [NSMutableArray array];
                for (NSUInteger index = oldCount; index < self.replies.count; index++) {
                    [paths addObject:[NSIndexPath indexPathForRow:(NSInteger)index inSection:0]];
                }
                [UIView performWithoutAnimation:^{
                    [self.tableView insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
                }];
            } else {
                [self.tableView reloadData];
            }
            self.headerDirty = YES;
            [self updateTableHeader];
            [self updateFooter];
            [self resolveTargetReplyJumpIfNeeded];
            BNTrace(@"reply_detail page n=%lu total=%lld end=%d", (unsigned long)self.replies.count, self.total, self.isEnd);
            if (first && [BNAutomationAction(@"BN_REPLY_SORT_AUTOTEST") isEqualToString:@"1"]) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (self) [self toggleSort];
                });
            }
            if (first && !self.likeAutotestRan && self.replies.count > 0
                && [BNAutomationAction(@"BN_REPLY_LIKE_AUTOTEST") length] > 0) {
                self.likeAutotestRan = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (self.replies.count > 0) [self likeComment:self.replies.firstObject];
                });
            }
#if BN_AUTOMATION
            if (first && [BNAutomationAction(@"BN_OPEN_REPLY_PICKER") isEqualToString:@"1"] && !self.replyPickerAutotestRan) {
                self.replyPickerAutotestRan = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self) return;
                    [self.composer setText:@"回复双账号草稿"];
                    [self openAccountSelectorPopover];
                });
            }
#endif
            NSString *replyOpen = BNAutomationAction(@"BN_REPLY_REPLY_OPEN");
            if (first && replyOpen.length && !self.replyAutotestRan) {
                self.replyAutotestRan = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self) return;
                    [self beginReplyToComment:self.rootComment];
                    [self.composer setText:replyOpen];
                });
            }
            if ([BNAutomationValue(@"BN_REPLY_SCROLL") length]) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self) return;
                    [self.tableView layoutIfNeeded];
                    CGFloat bottom = MAX(0, self.tableView.contentSize.height - CGRectGetHeight(self.tableView.bounds));
                    [self.tableView setContentOffset:CGPointMake(0, bottom) animated:NO];
                });
            }
#if BN_AUTOMATION
            if (first) {
                [self scheduleQAFlashScrollbarIfNeeded];
            }
#endif
        }];
    }];
}

- (void)toggleSort {
    if (self.loading) return;
    self.sortMode = self.sortMode == 2 ? 3 : 2;
    BNTrace(@"reply_detail sort mode=%ld", (long)self.sortMode);
    [self.tableView setContentOffset:CGPointZero animated:NO];
    [self startLoading];
}

- (void)loadMore {
    if (self.loading || self.isEnd || self.skeleton || self.oid <= 0) return;
    self.loading = YES;
    [self updateFooter];
    [self fetchPageFirst:NO];
}

- (void)updateTableHeader {
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (width <= 0) return;
    if (!self.headerDirty && ABS(width - self.lastHeaderWidth) < 0.5) return;
    self.lastHeaderWidth = width;
    self.headerDirty = NO;
    if (!self.commentHeader) {
        self.commentHeader = [[BNCommentDetailHeaderView alloc] initWithFrame:CGRectZero];
        __weak typeof(self) weakSelf = self;
        self.commentHeader.replyHandler = ^{ [weakSelf beginReplyToComment:weakSelf.rootComment]; };
        self.commentHeader.likeHandler = ^{ [weakSelf likeComment:weakSelf.rootComment]; };
        self.commentHeader.hateHandler = ^{ [weakSelf hateComment:weakSelf.rootComment]; };
        self.commentHeader.shareHandler = ^(UIView *sourceView) {
            [BNCommentCell presentShareMenuForComment:weakSelf.rootComment
                                                  oid:weakSelf.oid
                                            replyType:weakSelf.replyType
                                   fromViewController:weakSelf
                                           sourceView:sourceView
                                        deleteHandler:^(BNComment *target, NSInteger ownerSlot) {
                [weakSelf deleteComment:target usingSlot:ownerSlot isRoot:YES];
            }];
        };
        self.commentHeader.toggleExpandHandler = ^{ [weakSelf toggleExpandRoot]; };
        self.commentHeader.sortHandler = ^{ [weakSelf toggleSort]; };
        self.commentHeader.openImageHandler = ^(NSInteger index) {
            CGRect rect = weakSelf.commentHeader ? [weakSelf.commentHeader imageRectAtIndex:index inView:weakSelf.view] : CGRectZero;
            [weakSelf openPictures:weakSelf.rootComment.pictures initialIndex:index sourceRect:rect];
        };
        self.commentHeader.openURLHandler = ^(NSURL *url) { [weakSelf openCommentURL:url]; };
        self.commentHeader.openUserSpaceHandler = ^{ [weakSelf openUserSpaceForComment:weakSelf.rootComment]; };
    }
    self.commentHeader.horizontalInset = BNCommentEdgeInset;
    [self.commentHeader configureWithComment:self.rootComment total:self.total width:width expanded:self.rootExpanded];
    [self.commentHeader setSortMode:self.sortMode];
    self.tableView.tableHeaderView = self.commentHeader;
}

- (void)toggleExpandRoot {
    self.rootExpanded = !self.rootExpanded;
    self.headerDirty = YES;
    [self updateTableHeader];
}

- (void)toggleExpandComment:(BNComment *)comment {
    if (!comment || comment.rpid <= 0) return;
    NSNumber *key = @(comment.rpid);
    if ([self.expandedRpids containsObject:key]) {
        [self.expandedRpids removeObject:key];
    } else {
        [self.expandedRpids addObject:key];
    }
    NSUInteger index = [self.replies indexOfObjectPassingTest:^BOOL(BNComment *item, NSUInteger idx, BOOL *stop) {
        (void)idx;
        if (item.rpid == comment.rpid) {
            if (stop) *stop = YES;
            return YES;
        }
        return NO;
    }];
    if (index != NSNotFound && (NSInteger)index < [self.tableView numberOfRowsInSection:0]) {
        NSIndexPath *path = [NSIndexPath indexPathForRow:(NSInteger)index inSection:0];
        [self.tableView reloadRowsAtIndexPaths:@[path] withRowAnimation:UITableViewRowAnimationNone];
    }
}

- (void)updateFooter {
    CGFloat height = 0;
    NSString *text = @"";
    BOOL retry = NO;
    BOOL loading = NO;
    if (self.skeleton) {
        height = 0;
    } else if (self.failed) {
        height = 92;
        text = self.failureMessage.length ? self.failureMessage : @"回复加载失败";
        retry = YES;
    } else if (self.replies.count == 0) {
        height = 84;
        text = @"还没有回复";
    } else if (self.loading) {
        height = 52;
        text = @"正在加载";
        loading = YES;
    } else if (self.isEnd) {
        height = 52;
        text = @"没有更多回复了";
    } else {
        height = 24;
    }
    if (!self.footer) {
        self.footer = [[BNReplyFooterView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, height)];
        __weak typeof(self) weakSelf = self;
        self.footer.retryHandler = ^{ [weakSelf retryTapped]; };
    }
    self.footer.frame = CGRectMake(0, 0, self.tableView.bounds.size.width, height);
    [self.footer configureText:text loading:loading retry:retry];
    self.tableView.tableFooterView = height > 0 ? self.footer : nil;
}

- (void)retryTapped {
    if (self.replies.count == 0) {
        [self startLoading];
    } else {
        self.failed = NO;
        self.loading = YES;
        [self updateFooter];
        [self fetchPageFirst:NO];
    }
}

- (void)backTapped {
    [self closeInputAccessories];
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

#pragma mark - BNPanelContentController

- (nullable NSString *)panelUniqueKey {
    return [NSString stringWithFormat:@"reply:%lld:%ld:%lld",
            self.oid, (long)self.replyType, self.rootComment.rpid];
}

- (void)panelDismissActiveInputs {
    [self closeInputAccessories];
}

- (void)panelWillDisappearAnimated:(BOOL)animated {
    (void)animated;
    [self closeInputAccessories];
}

- (BOOL)panelShouldBeginInteractivePopAtPoint:(CGPoint)pointInView {
    (void)pointInView;
    if (self.modalActive) {
        return NO;
    }
    for (UIViewController *child in self.childViewControllers) {
        if ([child isKindOfClass:[BNImageViewerViewController class]]) {
            return NO;
        }
    }
    return YES;
}

- (void)themeChanged:(NSNotification *)note {
    [self applyTheme];
}

- (void)reloadTargetComment:(BNComment *)comment {
    if (!comment) return;
    if (comment == self.rootComment || comment.rpid == self.rootComment.rpid) {
        self.headerDirty = YES;
        [self updateTableHeader];
        return;
    }
    NSUInteger index = [self.replies indexOfObjectIdenticalTo:comment];
    if (index == NSNotFound) {
        index = [self.replies indexOfObjectPassingTest:^BOOL(BNComment *item, NSUInteger idx, BOOL *stop) {
            (void)idx;
            if (item.rpid == comment.rpid) {
                if (stop) *stop = YES;
                return YES;
            }
            return NO;
        }];
    }
    if (index != NSNotFound && (NSInteger)index < [self.tableView numberOfRowsInSection:0]) {
        [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:(NSInteger)index inSection:0]]
                              withRowAnimation:UITableViewRowAnimationNone];
    }
}

- (void)likeComment:(BNComment *)comment {
    if (!comment || comment.rpid <= 0 || [self.likingRpids containsObject:@(comment.rpid)]) return;
    if (![BNAccountSession sharedSession].loggedIn) {
        BNShowToast(@"请先登录", YES);
        return;
    }
    [self.likingRpids addObject:@(comment.rpid)];
    BOOL desired = !comment.liked;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] toggleCommentLikeForOid:self.oid replyType:self.replyType rpid:comment.rpid desired:desired count:comment.like completion:^(NSDictionary *snapshot, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self.likingRpids removeObject:@(comment.rpid)];
        NSDictionary *state = snapshot[@"comments"][[NSString stringWithFormat:@"%lld", comment.rpid]];
        if ([state isKindOfClass:NSDictionary.class]) {
            comment.liked = [state[@"liked"] boolValue];
            comment.hated = [state[@"hated"] boolValue];
            comment.like = [state[@"count"] longLongValue];
            [self reloadTargetComment:comment];
        }
        BNTrace(@"reply_detail like rpid=%lld desired=%d error=%@", comment.rpid, desired, error.localizedDescription ?: @"");
        if (error) BNShowToast(error.localizedDescription, YES);
    }];
}

- (void)hateComment:(BNComment *)comment {
    if (!comment || comment.rpid <= 0 || [self.hatingRpids containsObject:@(comment.rpid)]) return;
    if (![BNAccountSession sharedSession].loggedIn) {
        BNShowToast(@"请先登录", YES);
        return;
    }
    [self.hatingRpids addObject:@(comment.rpid)];
    BOOL desired = !comment.hated;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] toggleCommentHateForOid:self.oid replyType:self.replyType rpid:comment.rpid desired:desired liked:comment.liked count:comment.like completion:^(NSDictionary *snapshot, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self.hatingRpids removeObject:@(comment.rpid)];
        NSDictionary *state = snapshot[@"comments"][[NSString stringWithFormat:@"%lld", comment.rpid]];
        if ([state isKindOfClass:NSDictionary.class]) {
            comment.liked = [state[@"liked"] boolValue];
            comment.hated = [state[@"hated"] boolValue];
            comment.like = [state[@"count"] longLongValue];
            [self reloadTargetComment:comment];
        }
        BNTrace(@"reply_detail hate rpid=%lld desired=%d error=%@", comment.rpid, desired, error.localizedDescription ?: @"");
        if (error) BNShowToast(error.localizedDescription, YES);
    }];
}

- (void)resetComposerToDefault {
    self.activeReply = self.rootComment;
    NSString *owner = self.rootComment.uname.length ? self.rootComment.uname : @"楼主";
    NSString *placeholder = [NSString stringWithFormat:@"回复 @%@", owner];
    [self.composer configureWithContext:nil placeholder:placeholder];
    self.composerHeight.constant = self.composer.preferredHeight;
    self.composer.hidden = NO;
}

- (void)setEmojiDrawerOpen:(BOOL)open animated:(BOOL)animated {
    if (self.emojiOpen == open && (self.emojiHeight.constant > 0) == open) {
        [self updateComposerModalStateAnimated:animated];
        return;
    }
    self.emojiOpen = open;
    self.composer.emojiActive = open;
    if (open) {
        self.emojiPicker.hidden = NO;
        [self.emojiPicker loadPackagesIfNeeded];
    }
    self.emojiHeight.constant = open ? 256.0 : 0.0;
    if (open) {
        self.pickerBottom.constant = 0;
    }
    [self updateComposerModalStateAnimated:animated];
    void (^animations)(void) = ^{
        [self.view layoutIfNeeded];
    };
    void (^completion)(BOOL) = ^(BOOL finished) {
        (void)finished;
        if (!self.emojiOpen) self.emojiPicker.hidden = YES;
    };
    if (animated) {
        [UIView animateWithDuration:BNMotionPanel delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut animations:animations completion:completion];
    } else {
        animations();
        completion(YES);
    }
}

- (void)toggleEmojiPicker {
    if (self.emojiOpen) {
        self.composerEditing = YES;
        [self.composer focus];
        [self setEmojiDrawerOpen:NO animated:YES];
    } else {
        [self setEmojiDrawerOpen:YES animated:YES];
        [self.composer resign];
    }
}

- (void)closeInputAccessories {
    self.composerEditing = NO;
    [self.composer resign];
    [self setEmojiDrawerOpen:NO animated:NO];
    self.pickerBottom.constant = 0;
    [self updateComposerModalStateAnimated:NO];
    [self.view layoutIfNeeded];
}

- (void)updateComposerModalStateAnimated:(BOOL)animated {
    BOOL active = self.composerEditing || self.emojiOpen;
    if (self.modalActive == active) return;
    self.modalActive = active;
    self.tableView.scrollEnabled = !active;
    if (active) {
        self.modalScrim.hidden = NO;
        [self.view bringSubviewToFront:self.modalScrim];
        [self.view bringSubviewToFront:self.composer];
        [self.view bringSubviewToFront:self.emojiPicker];
        if (self.accountPopover) [self.view bringSubviewToFront:self.accountPopover];
    }
    void (^apply)(void) = ^{
        self.modalScrim.alpha = active ? 1.0 : 0.0;
    };
    void (^done)(BOOL) = ^(BOOL finished) {
        (void)finished;
        if (!self.modalActive) self.modalScrim.hidden = YES;
    };
    if (animated && ![BNTheme sharedTheme].reduceMotion) {
        [UIView animateWithDuration:BNMotionFade delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:apply completion:done];
    } else {
        apply();
        done(YES);
    }
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && panelNav.topViewController == self) {
        [panelNav setContentModalActive:active];
    }
    if (self.composerModalStateChangedHandler) {
        self.composerModalStateChangedHandler(active);
    }
}

- (void)modalScrimTapped {
    [self dismissActiveComposer];
}

- (void)modalScrimSwallowPan:(UIPanGestureRecognizer *)pan {
    (void)pan;
}

- (void)dismissActiveComposer {
    self.composerEditing = NO;
    [self.composer resign];
    [self setEmojiDrawerOpen:NO animated:YES];
    [self updateComposerModalStateAnimated:YES];
}

- (NSInteger)resolvedCommentSlot {
    BNAccountSession *session = [BNAccountSession sharedSession];
    if (self.selectedCommentSlot >= 0) {
        return self.selectedCommentSlot;
    }
    BNAccountSlotInfo *defaultInfo = [session slotInfoAtIndex:session.defaultCommentSlot];
    if (defaultInfo.loggedIn && !defaultInfo.expired) {
        return defaultInfo.slot;
    }
    BNAccountSlotInfo *firstLive = [session loggedInSlots].firstObject;
    if (firstLive) return firstLive.slot;
    return session.mainSlot;
}

- (void)syncComposerAccountButton {
    BNAccountSession *session = [BNAccountSession sharedSession];
    NSInteger targetSlot = [self resolvedCommentSlot];
    BNAccountSlotInfo *info = [session slotInfoAtIndex:targetSlot];
    BOOL show = (session.loggedInCount > 0 || (self.selectedCommentSlot >= 0 && info.expired));
    [self.composer configureSenderAccount:info showAvatar:show];
}

- (void)openAccountSelectorPopover {
    if (self.accountPopover) {
        [self.accountPopover dismissAnimated:YES];
        self.accountPopover = nil;
        return;
    }
    CGRect anchor = [self.composer accountButtonFrameInView:self.view];
    if (CGRectIsEmpty(anchor)) return;
    [self.view bringSubviewToFront:self.composer];
    NSInteger currentSlot = [self resolvedCommentSlot];
    __weak typeof(self) weakSelf = self;
    self.accountPopover = [BNCommentAccountPopoverView presentInView:self.view
                                                          anchorRect:anchor
                                                        selectedSlot:currentSlot
                                                       selectHandler:^(NSInteger slot) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.selectedCommentSlot = slot;
        [self syncComposerAccountButton];
    } addAccountHandler:^(NSInteger targetSlot) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        UIViewController *host = self.view.window.rootViewController ?: self;
        [BNLoginViewController presentFromViewController:host targetSlot:targetSlot completion:^(BOOL loggedIn) {
            __strong typeof(weakSelf) innerSelf = weakSelf;
            if (!innerSelf) return;
            if (loggedIn) {
                innerSelf.selectedCommentSlot = targetSlot;
            }
            [innerSelf syncComposerAccountButton];
        }];
    } dismissHandler:^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self) self.accountPopover = nil;
    }];
}

- (void)deleteComment:(BNComment *)target usingSlot:(NSInteger)ownerSlot isRoot:(BOOL)isRoot {
    if (!target || target.rpid <= 0) return;
    BNAccountSlotInfo *owner = [[BNAccountSession sharedSession] slotInfoAtIndex:ownerSlot];
    NSString *ownerName = owner.uname.length ? owner.uname : (owner.isMain ? @"主账号" : @"副账号");
    if (!owner || !owner.loggedIn || owner.expired) {
        BNShowToast([NSString stringWithFormat:@"「%@」登录已失效，请前往设置重新扫码", ownerName], YES);
        return;
    }
    long long targetRpid = target.rpid;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] deleteCommentOid:self.oid
                                        replyType:self.replyType
                                             rpid:targetRpid
                                      accountSlot:ownerSlot
                                       completion:^(long long rpid, NSError *error) {
        (void)rpid;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (error) {
            BOOL risk = [error.userInfo[BNErrorRiskControlKey] boolValue];
            BOOL authExpired = [error.userInfo[BNErrorAuthExpiredKey] boolValue];
            NSString *msg = nil;
            if (authExpired) {
                msg = [NSString stringWithFormat:@"「%@」登录已失效，请前往设置重新扫码", ownerName];
            } else if (risk) {
                msg = [NSString stringWithFormat:@"「%@」%@（未自动切号）", ownerName, error.localizedDescription ?: @"操作受限"];
            } else {
                msg = error.localizedDescription ?: @"删除失败，请重试";
            }
            BNShowToast(msg, YES);
            return;
        }
        BNShowToast([NSString stringWithFormat:@"已使用「%@」删除评论", ownerName], NO);
        if (isRoot) {
            if (self.rootCommentDeletedHandler) {
                self.rootCommentDeletedHandler(targetRpid);
            }
            [self backTapped];
            return;
        }
        NSMutableArray<BNComment *> *updated = [self.replies mutableCopy] ?: [NSMutableArray array];
        NSUInteger idx = [updated indexOfObjectPassingTest:^BOOL(BNComment *obj, NSUInteger i, BOOL *stop) {
            (void)i; (void)stop;
            return obj.rpid == targetRpid;
        }];
        if (idx != NSNotFound) {
            [updated removeObjectAtIndex:idx];
            self.replies = updated.copy;
            self.total = MAX(0LL, self.total - 1);
            self.rootComment.replyCount = MAX(0LL, self.rootComment.replyCount - 1);
            if (!self.skeleton && (NSInteger)idx < [self.tableView numberOfRowsInSection:0]) {
                [self.tableView deleteRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:(NSInteger)idx inSection:0]]
                                      withRowAnimation:UITableViewRowAnimationAutomatic];
            } else {
                [self.tableView reloadData];
            }
            self.headerDirty = YES;
            [self updateTableHeader];
            [self updateFooter];
        }
        if (self.subReplyDeletedHandler) {
            self.subReplyDeletedHandler(self.rootComment.rpid, targetRpid);
        }
    }];
}

- (void)beginReplyToComment:(BNComment *)comment {
    if (!comment || comment.rpid <= 0 || self.modalActive) return;
    if ([BNAccountSession sharedSession].loggedInCount == 0) {
        BNShowToast(@"请先登录", YES);
        return;
    }
    self.activeReply = comment;
    if (comment == self.rootComment) {
        [self resetComposerToDefault];
    } else {
        NSString *context = [NSString stringWithFormat:@"回复 @%@", comment.uname.length ? comment.uname : @"用户"];
        [self.composer configureWithContext:context placeholder:@"写回复…"];
        self.composer.hidden = NO;
        self.composerHeight.constant = self.composer.preferredHeight;
    }
    self.composerEditing = YES;
    [self setEmojiDrawerOpen:NO animated:YES];
    [self.view layoutIfNeeded];
    [self.composer focus];
}

- (void)autotestOpenComposerWithText:(NSString *)text {
    [self beginReplyToComment:self.rootComment];
    [self.composer setText:text];
}

- (void)cancelReplyTarget {
    [self.accountPopover dismissAnimated:NO];
    self.accountPopover = nil;
    [self.composer clear];
    [self resetComposerToDefault];
    [self closeInputAccessories];
}

- (void)sendReply:(NSString *)text {
    BNComment *target = self.activeReply ?: self.rootComment;
    if (!target || !text.length) return;
    BNAccountSession *session = [BNAccountSession sharedSession];
    if (session.loggedInCount == 0) {
        BNShowToast(@"请先登录", YES);
        return;
    }
    NSInteger sendSlot = [self resolvedCommentSlot];
    BNAccountSlotInfo *sender = [session slotInfoAtIndex:sendSlot];
    if (!sender || !sender.loggedIn || sender.expired) {
        NSString *name = sender.uname.length ? sender.uname : (sender.isMain ? @"主账号" : @"副账号");
        BNShowToast([NSString stringWithFormat:@"「%@」登录已失效，请点击头像切换或重新扫码", name], YES);
        return;
    }
    long long senderMid = sender.mid;
    NSString *senderUname = sender.uname.length ? [sender.uname copy] : @"我";
    NSString *senderFace = [sender.face copy] ?: @"";

    long long root = self.rootComment.rpid;
    long long parent = target.rpid;
    [self.accountPopover dismissAnimated:YES];
    self.accountPopover = nil;
    [self.composer setSending:YES];
    BNTrace(@"reply_detail reply_begin slot=%ld root=%lld parent=%lld chars=%lu",
            (long)sendSlot, root, parent, (unsigned long)text.length);
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] sendCommentReplyOid:self.oid
                                           replyType:self.replyType
                                                root:root
                                              parent:parent
                                             message:text
                                         accountSlot:sendSlot
                                          completion:^(long long rpid, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self.composer setSending:NO];
        if (error || rpid <= 0) {
            BNTrace(@"reply_detail reply_failed slot=%ld error=%@", (long)sendSlot, error.localizedDescription ?: @"");
            BOOL risk = [error.userInfo[BNErrorRiskControlKey] boolValue];
            BOOL authExpired = [error.userInfo[BNErrorAuthExpiredKey] boolValue];
            NSString *toastMsg = nil;
            if (authExpired) {
                toastMsg = [NSString stringWithFormat:@"「%@」登录已失效，请前往设置重新扫码", senderUname];
                [self syncComposerAccountButton];
            } else if (risk) {
                toastMsg = [NSString stringWithFormat:@"「%@」%@（未自动切号）",
                            senderUname, error.localizedDescription ?: @"触发风控限制"];
            } else {
                toastMsg = error.localizedDescription ?: @"回复发送失败，请重试";
            }
            BNShowToast(toastMsg, YES);
            return;
        }
        BOOL replyingToSub = (target.rpid != root && target.uname.length > 0);
        NSDictionary *dictionary = @{
            @"rpid": @(rpid), @"oid": @(self.oid), @"root": @(root), @"parent": @(parent),
            @"mid": @(senderMid), @"uname": senderUname, @"avatar": senderFace,
            @"message": replyingToSub ? [NSString stringWithFormat:@"回复 @%@ :%@", target.uname, text] : text,
            @"reply_body": text,
            @"reply_to_name": replyingToSub ? target.uname : @"",
            @"reply_to_mid": replyingToSub ? @(target.mid) : @0,
            @"time_text": @"刚刚",
            @"ctime": @([[NSDate date] timeIntervalSince1970]),
            @"like": @0, @"reply_count": @0, @"level": @(-1), @"is_senior": @NO, @"is_up": @(self.upperMid > 0 && senderMid == self.upperMid),
            @"is_top": @NO, @"liked": @NO, @"hated": @NO, @"emojis": @[], @"pictures": @[], @"replies": @[],
        };
        BNComment *reply = [[BNComment alloc] initWithDictionary:dictionary];
        if (reply) {
            self.replies = [self.replies arrayByAddingObject:reply];
            self.total += 1;
            self.isEnd = YES;
            [self.tableView reloadData];
            self.headerDirty = YES;
            [self updateTableHeader];
            [self updateFooter];
        }
        self.selectedCommentSlot = -1;
        [self syncComposerAccountButton];
        [self.composer clear];
        [self resetComposerToDefault];
        [self closeInputAccessories];
        BNTrace(@"reply_detail reply_ok slot=%ld rpid=%lld", (long)sendSlot, rpid);
    }];
}

- (void)applyKeyboardOverlap:(CGFloat)overlap info:(nullable NSDictionary *)info {
    if (self.composer.hidden) return;
    if (overlap > 0 && self.emojiOpen) {
        self.emojiOpen = NO;
        self.composer.emojiActive = NO;
        self.emojiHeight.constant = 0;
        self.emojiPicker.hidden = YES;
    }
    self.pickerBottom.constant = -overlap;
    NSTimeInterval duration = info ? [info[UIKeyboardAnimationDurationUserInfoKey] doubleValue] : 0.25;
    NSInteger curveRaw = info ? [info[UIKeyboardAnimationCurveUserInfoKey] integerValue] : UIViewAnimationCurveEaseOut;
    UIViewAnimationOptions options = (UIViewAnimationOptions)(curveRaw << 16) | UIViewAnimationOptionBeginFromCurrentState;
    [UIView animateWithDuration:duration delay:0 options:options animations:^{
        [self.view layoutIfNeeded];
    } completion:nil];
}

- (void)keyboardWillChange:(NSNotification *)note {
    NSDictionary *info = note.userInfo;
    CGRect rawEnd = [info[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect endInView = [self.view convertRect:rawEnd fromView:nil];
    CGRect intersection = CGRectIntersection(self.view.bounds, endInView);
    CGFloat overlap = CGRectIsNull(intersection) ? 0 : MAX(0, CGRectGetHeight(intersection));
    [self applyKeyboardOverlap:overlap info:info];
}

- (void)keyboardWillHide:(NSNotification *)note {
    [self applyKeyboardOverlap:0 info:note.userInfo];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *bg = (!self.inlineMode || !self.view.backgroundColor || [self.view.backgroundColor isEqual:UIColor.clearColor])
        ? [theme color:BNColorRoleBackground]
        : self.view.backgroundColor;
    self.view.backgroundColor = bg;
    self.view.opaque = YES;
    self.tableView.backgroundColor = bg;
    self.tableView.opaque = YES;
    self.titleLabel.font = [theme font:BNTextRoleSectionTitle];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.headerDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    self.modalScrim.backgroundColor = [theme color:BNColorRoleOverlay];
    [self.backButton applyTheme];
    self.tableView.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    [self.commentHeader applyTheme];
    if (self.commentHeader) {
        self.headerDirty = YES;
        [self updateTableHeader];
    }
    [self.footer applyTheme];
    [self.composer applyTheme];
    [self.emojiPicker applyTheme];
    for (UITableViewCell *cell in self.tableView.visibleCells) {
        if ([cell isKindOfClass:BNCommentCell.class]) {
            ((BNCommentCell *)cell).surfaceBackgroundColor = bg;
        }
        if ([cell respondsToSelector:@selector(applyTheme)]) [(id)cell applyTheme];
    }
    [self setNeedsStatusBarAppearanceUpdate];
}

- (void)openPictures:(NSArray<BNCommentPicture *> *)pictures initialIndex:(NSInteger)index sourceRect:(CGRect)sourceRect {
    if (pictures.count == 0 || self.modalActive) return;
    NSMutableArray<NSString *> *urls = [NSMutableArray arrayWithCapacity:pictures.count];
    for (BNCommentPicture *pic in pictures) {
        if (pic.url.length) [urls addObject:pic.url];
    }
    if (urls.count == 0) return;
    if (self.inlineMode) {
        [BNImageViewerViewController presentInContainerViewController:self
                                                            imageURLs:urls
                                                         initialIndex:index
                                                           sourceRect:sourceRect];
    } else {
        [BNImageViewerViewController presentFromViewController:self imageURLs:urls initialIndex:index];
    }
}

- (BOOL)tryOpenUserSpaceURL:(NSURL *)url {
    NSString *host = url.host.lowercaseString ?: @"";
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    NSString *path = url.path ?: @"";
    NSString *midString = nil;
    NSRegularExpression *regex = nil;
    if ([host isEqualToString:@"space.bilibili.com"]) {
        regex = [NSRegularExpression regularExpressionWithPattern:@"^/([0-9]+)" options:0 error:nil];
    } else if ([scheme isEqualToString:@"bilibili"] && ([host isEqualToString:@"space"] || [host isEqualToString:@"author"])) {
        regex = [NSRegularExpression regularExpressionWithPattern:@"^/([0-9]+)" options:0 error:nil];
    } else if ([host isEqualToString:@"bilibili.com"] || [host hasSuffix:@".bilibili.com"]) {
        regex = [NSRegularExpression regularExpressionWithPattern:@"^/space/([0-9]+)" options:0 error:nil];
    }
    if (regex && path.length > 0) {
        NSTextCheckingResult *match = [regex firstMatchInString:path options:0 range:NSMakeRange(0, path.length)];
        if (match && match.numberOfRanges >= 2) {
            NSRange r = [match rangeAtIndex:1];
            if (r.location != NSNotFound && r.length > 0) {
                midString = [path substringWithRange:r];
            }
        }
    }
    long long mid = midString.length ? midString.longLongValue : 0;
    if (mid <= 0) return NO;
    NSString *name = nil;
    NSURLComponents *comps = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    for (NSURLQueryItem *item in comps.queryItems) {
        if ([item.name isEqualToString:@"name"] && item.value.length > 0) {
            name = item.value;
            break;
        }
    }
    [self openUserSpaceMid:mid name:name avatar:nil];
    return YES;
}

- (void)openCommentURL:(NSURL *)url {
    if (!url || self.modalActive) return;
    [self closeInputAccessories];
    if ([self tryOpenUserSpaceURL:url]) {
        return;
    }
    NSString *searchKeyword = [BNLinkRouter searchKeywordFromURL:url];
    if (searchKeyword.length && self.openSearchKeywordHandler) {
        self.openSearchKeywordHandler(searchKeyword);
        return;
    }
    if ([BNLinkRouter openURL:url fromViewController:self]) {
        return;
    }
    NSString *scheme = url.scheme.lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return;
    if ([[UIApplication sharedApplication] canOpenURL:url]) {
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }
}

#if BN_AUTOMATION
- (void)qaOpenURL:(NSURL *)url {
    [self openCommentURL:url];
}
#endif

- (void)openUserSpaceMid:(long long)mid name:(nullable NSString *)uname avatar:(nullable NSString *)avatar {
    if (self.modalActive || mid <= 0) return;
    [self closeInputAccessories];
    if (self.openUserSpaceHandler) {
        self.openUserSpaceHandler(mid, uname ?: @"", avatar);
        return;
    }
    if (!self.navigationController) return;
    BNUserSpaceViewController *space = [[BNUserSpaceViewController alloc] initWithMid:mid
                                                                                name:uname
                                                                              avatar:avatar];
    [self.navigationController pushViewController:space animated:YES];
}

- (void)openUserSpaceForComment:(BNComment *)comment {
    if (!comment || comment.mid <= 0) return;
    [self openUserSpaceMid:comment.mid name:comment.uname avatar:comment.avatar];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.skeleton ? 3 : (NSInteger)self.replies.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.skeleton) return 92;
    if (indexPath.row >= (NSInteger)self.replies.count) return 0;
    BNComment *comment = self.replies[indexPath.row];
    BOOL expanded = [self.expandedRpids containsObject:@(comment.rpid)];
    return [BNCommentCell heightForComment:comment width:CGRectGetWidth(tableView.bounds) showsPreview:NO expanded:expanded];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.skeleton) {
        BNCommentSkeletonCell *cell = [tableView dequeueReusableCellWithIdentifier:@"skeleton" forIndexPath:indexPath];
        [cell applyTheme];
        return cell;
    }
    BNCommentCell *cell = [tableView dequeueReusableCellWithIdentifier:@"reply" forIndexPath:indexPath];
    BNComment *comment = self.replies[indexPath.row];
    BOOL expanded = [self.expandedRpids containsObject:@(comment.rpid)];
    [cell configureWithComment:comment width:CGRectGetWidth(tableView.bounds) showsPreview:NO expanded:expanded];
    UIColor *bg = (self.view.backgroundColor && ![self.view.backgroundColor isEqual:UIColor.clearColor])
        ? self.view.backgroundColor
        : [[BNTheme sharedTheme] color:BNColorRoleBackground];
    cell.surfaceBackgroundColor = bg;
    cell.highlightWashActive = (self.highlightedRpid > 0 && comment.rpid == self.highlightedRpid);
    __weak typeof(self) weakSelf = self;
    __weak BNCommentCell *weakCell = cell;
    cell.likeHandler = ^(BNComment *selected) { [weakSelf likeComment:selected]; };
    cell.hateHandler = ^(BNComment *selected) { [weakSelf hateComment:selected]; };
    cell.shareHandler = ^(BNComment *selected, UIView *sourceView) {
        [BNCommentCell presentShareMenuForComment:selected
                                              oid:weakSelf.oid
                                        replyType:weakSelf.replyType
                               fromViewController:weakSelf
                                       sourceView:sourceView
                                    deleteHandler:^(BNComment *target, NSInteger ownerSlot) {
            [weakSelf deleteComment:target usingSlot:ownerSlot isRoot:NO];
        }];
    };
    cell.replyHandler = ^(BNComment *selected) { [weakSelf beginReplyToComment:selected]; };
    cell.toggleExpandHandler = ^(BNComment *selected) { [weakSelf toggleExpandComment:selected]; };
    cell.openImageHandler = ^(BNComment *selected, NSInteger index) {
        CGRect rect = weakCell ? [weakCell imageRectAtIndex:index inView:weakSelf.view] : CGRectZero;
        [weakSelf openPictures:selected.pictures initialIndex:index sourceRect:rect];
    };
    cell.openURLHandler = ^(NSURL *url) { [weakSelf openCommentURL:url]; };
    cell.openUserSpaceHandler = ^(BNComment *selected) { [weakSelf openUserSpaceForComment:selected]; };
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != self.tableView) return;
    if (self.loading || self.isEnd || self.skeleton || self.failed) return;
    CGFloat viewHeight = CGRectGetHeight(scrollView.bounds);
    CGFloat remaining = scrollView.contentSize.height - (scrollView.contentOffset.y + viewHeight);
    if (remaining <= MAX(900.0, viewHeight * 1.6)) [self loadMore];
}

@end
