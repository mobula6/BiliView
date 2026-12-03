#import "BNEmojiPickerView.h"
#import "BNTheme.h"
#import "BNBiliClient.h"
#import "BNCommentModels.h"
#import "BNImageLoader.h"

static const CGFloat BNEmojiPickerTabHeight = 40.0;

@interface BNEmojiGridCell : UICollectionViewCell
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, copy, nullable) NSString *imageURL;
@property (nonatomic, strong, nullable) id imageToken;
@property (nonatomic, assign) BOOL textChip;
- (void)configureWithItem:(BNEmoteItem *)item;
- (void)applyTheme;
@end

@implementation BNEmojiGridCell

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.contentView.clipsToBounds = YES;

    _imageView = [UIImageView new];
    _imageView.contentMode = UIViewContentModeScaleAspectFit;
    _imageView.hidden = YES;
    [self.contentView addSubview:_imageView];

    _titleLabel = [UILabel new];
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.numberOfLines = 1;
    _titleLabel.adjustsFontSizeToFitWidth = YES;
    _titleLabel.minimumScaleFactor = 0.7;
    [self.contentView addSubview:_titleLabel];

    [self applyTheme];
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    if (self.imageToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.imageToken];
        self.imageToken = nil;
    }
    self.imageURL = nil;
    self.imageView.image = nil;
    self.imageView.hidden = YES;
    self.titleLabel.text = @"";
    self.titleLabel.hidden = NO;
    self.textChip = NO;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.contentView.alpha = highlighted ? 0.55 : 1.0;
}

- (void)configureWithItem:(BNEmoteItem *)item {
    if (self.imageToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.imageToken];
        self.imageToken = nil;
    }
    self.textChip = item.isText || !item.url.length;
    if (self.textChip) {
        self.imageURL = nil;
        self.imageView.image = nil;
        self.imageView.hidden = YES;
        self.titleLabel.hidden = NO;
        self.titleLabel.text = item.text ?: @"";
        self.accessibilityLabel = item.text ?: @"表情";
        [self applyTheme];
        [self setNeedsLayout];
        return;
    }

    self.titleLabel.text = item.text ?: @"";
    self.accessibilityLabel = item.text ?: @"表情";
    UIImage *cached = [[BNImageLoader sharedLoader] cachedEmojiAtURL:item.url];
    if (cached) {
        self.imageURL = item.url;
        self.imageView.image = cached;
        self.imageView.hidden = NO;
        self.titleLabel.hidden = YES;
    } else {
        self.imageURL = item.url;
        self.imageView.image = nil;
        self.imageView.hidden = YES;
        self.titleLabel.hidden = NO;
        NSString *targetURL = [item.url copy];
        __weak typeof(self) weakSelf = self;
        self.imageToken = [[BNImageLoader sharedLoader] loadEmojiAtURL:targetURL completion:^(UIImage *image) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self.imageToken = nil;
            if (![self.imageURL isEqualToString:targetURL]) return;
            if (image) {
                self.imageView.image = image;
                self.imageView.hidden = NO;
                self.titleLabel.hidden = YES;
            }
        }];
    }
    [self applyTheme];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.contentView.bounds;
    if (self.textChip) {
        self.titleLabel.frame = CGRectInset(bounds, 6, 2);
        self.imageView.frame = CGRectZero;
    } else {
        CGFloat side = MIN(CGRectGetWidth(bounds), CGRectGetHeight(bounds)) - 10.0;
        side = MAX(20.0, side);
        self.imageView.frame = CGRectMake(floor((CGRectGetWidth(bounds) - side) / 2.0),
                                          floor((CGRectGetHeight(bounds) - side) / 2.0),
                                          side,
                                          side);
        self.titleLabel.frame = CGRectInset(bounds, 4, 2);
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    if (self.textChip) {
        self.contentView.backgroundColor = [theme color:BNColorRoleControlFill];
        self.contentView.layer.cornerRadius = [theme radius:BNRadiusControl];
        self.titleLabel.font = [theme font:BNTextRoleMeta];
        self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    } else {
        self.contentView.backgroundColor = UIColor.clearColor;
        self.contentView.layer.cornerRadius = [theme radius:BNRadiusMicro];
        self.titleLabel.font = [theme font:BNTextRoleMicro];
        self.titleLabel.textColor = [theme color:BNColorRoleTextTertiary];
    }
}

@end

@interface BNEmojiPickerView () <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>
@property (nonatomic, strong) UIView *topDivider;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UIButton *backspaceButton;
@property (nonatomic, strong) UIView *tabBarView;
@property (nonatomic, strong) UIView *tabTopDivider;
@property (nonatomic, strong) UIScrollView *tabScrollView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, copy) NSArray<BNEmotePackage *> *packages;
@property (nonatomic, assign) NSInteger selectedPackageIndex;
@property (nonatomic, strong) NSMutableArray<UIButton *> *tabButtons;
@property (nonatomic, strong) NSMutableArray<id> *tabImageTokens;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL loadedOnce;
@property (nonatomic, assign) NSInteger loadGeneration;
@property (nonatomic, assign) CGFloat lastCollectionWidth;
@end

@implementation BNEmojiPickerView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.clipsToBounds = YES;
    _packages = @[];
    _tabButtons = [NSMutableArray array];
    _tabImageTokens = [NSMutableArray array];

    _topDivider = [UIView new];
    [self addSubview:_topDivider];

    UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
    layout.minimumLineSpacing = 6;
    layout.minimumInteritemSpacing = 4;
    layout.sectionInset = UIEdgeInsetsMake(10, 12, 54, 12);
    _collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
    _collectionView.backgroundColor = UIColor.clearColor;
    _collectionView.alwaysBounceVertical = YES;
    _collectionView.showsVerticalScrollIndicator = YES;
    _collectionView.dataSource = self;
    _collectionView.delegate = self;
    [_collectionView registerClass:[BNEmojiGridCell class] forCellWithReuseIdentifier:@"emote"];
    [self addSubview:_collectionView];

    _backspaceButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _backspaceButton.accessibilityLabel = @"退格删除";
    _backspaceButton.layer.shadowOpacity = 0.12;
    _backspaceButton.layer.shadowRadius = 4;
    _backspaceButton.layer.shadowOffset = CGSizeMake(0, 2);
    [_backspaceButton addTarget:self action:@selector(backspaceTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_backspaceButton];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    _spinner.hidesWhenStopped = YES;
    [self addSubview:_spinner];

    _statusLabel = [UILabel new];
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    _statusLabel.numberOfLines = 2;
    _statusLabel.hidden = YES;
    [self addSubview:_statusLabel];

    _retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_retryButton setTitle:@"点击重试" forState:UIControlStateNormal];
    _retryButton.hidden = YES;
    [_retryButton addTarget:self action:@selector(reloadPackages) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_retryButton];

    _tabBarView = [UIView new];
    [self addSubview:_tabBarView];

    _tabTopDivider = [UIView new];
    [_tabBarView addSubview:_tabTopDivider];

    _tabScrollView = [UIScrollView new];
    _tabScrollView.showsHorizontalScrollIndicator = NO;
    _tabScrollView.showsVerticalScrollIndicator = NO;
    [_tabBarView addSubview:_tabScrollView];

    [self applyTheme];
    return self;
}

- (void)dealloc {
    [self cancelTabImageLoads];
}

- (void)cancelTabImageLoads {
    for (id token in self.tabImageTokens) {
        [[BNImageLoader sharedLoader] cancelImageLoad:token];
    }
    [self.tabImageTokens removeAllObjects];
}

- (void)loadPackagesIfNeeded {
    if (self.loading) return;
    if (self.loadedOnce && self.packages.count > 0) return;
    [self reloadPackages];
}

- (void)reloadPackages {
    self.loading = YES;
    self.loadGeneration += 1;
    NSInteger generation = self.loadGeneration;
    self.statusLabel.hidden = YES;
    self.retryButton.hidden = YES;
    if (self.packages.count == 0) {
        [self.spinner startAnimating];
    }

    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchCommentEmotePackagesWithCompletion:^(NSArray<BNEmotePackage *> *packages, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.loadGeneration) return;
        self.loading = NO;
        [self.spinner stopAnimating];
        if (error || packages.count == 0) {
            if (self.packages.count == 0) {
                self.statusLabel.text = error.localizedDescription.length ? error.localizedDescription : @"暂无可用表情";
                self.statusLabel.hidden = NO;
                self.retryButton.hidden = NO;
            }
            return;
        }
        self.loadedOnce = YES;
        self.packages = packages;
        if (self.selectedPackageIndex >= (NSInteger)packages.count) {
            self.selectedPackageIndex = 0;
        }
        self.statusLabel.hidden = YES;
        self.retryButton.hidden = YES;
        [self rebuildPackageTabs];
        [self.collectionView reloadData];
        [self setNeedsLayout];
    }];
}

- (nullable BNEmotePackage *)currentPackage {
    if (self.selectedPackageIndex < 0 || self.selectedPackageIndex >= (NSInteger)self.packages.count) {
        return nil;
    }
    return self.packages[self.selectedPackageIndex];
}

- (BOOL)isTextPackage:(BNEmotePackage *)pkg {
    if (!pkg) return NO;
    if (pkg.type == 4) return YES;
    return pkg.emotes.count > 0 && pkg.emotes.firstObject.isText;
}

- (void)rebuildPackageTabs {
    [self cancelTabImageLoads];
    for (UIButton *btn in self.tabButtons) {
        [btn removeFromSuperview];
    }
    [self.tabButtons removeAllObjects];

    BNTheme *theme = [BNTheme sharedTheme];
    for (NSInteger index = 0; index < (NSInteger)self.packages.count; index++) {
        BNEmotePackage *pkg = self.packages[index];
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = index;
        button.clipsToBounds = YES;
        button.accessibilityLabel = pkg.text.length ? pkg.text : @"表情包";
        button.titleLabel.font = [theme font:BNTextRoleMeta];
        button.imageView.contentMode = UIViewContentModeScaleAspectFit;
        [button addTarget:self action:@selector(tabTapped:) forControlEvents:UIControlEventTouchUpInside];

        if (pkg.url.length && ![self isTextPackage:pkg]) {
            UIImage *cached = [[BNImageLoader sharedLoader] cachedEmojiAtURL:pkg.url];
            if (cached) {
                [button setImage:[cached imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] forState:UIControlStateNormal];
                button.imageEdgeInsets = UIEdgeInsetsMake(7, 13, 7, 13);
            } else {
                [button setTitle:(pkg.text.length ? pkg.text : @"表情") forState:UIControlStateNormal];
                button.contentEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 10);
                __weak typeof(button) weakBtn = button;
                id token = [[BNImageLoader sharedLoader] loadEmojiAtURL:pkg.url completion:^(UIImage *image) {
                    __strong typeof(weakBtn) strongBtn = weakBtn;
                    if (!strongBtn || !image) return;
                    [strongBtn setTitle:nil forState:UIControlStateNormal];
                    strongBtn.contentEdgeInsets = UIEdgeInsetsZero;
                    [strongBtn setImage:[image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] forState:UIControlStateNormal];
                    strongBtn.imageEdgeInsets = UIEdgeInsetsMake(7, 13, 7, 13);
                }];
                if (token) [self.tabImageTokens addObject:token];
            }
        } else {
            [button setTitle:(pkg.text.length ? pkg.text : @"颜文字") forState:UIControlStateNormal];
            button.contentEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 10);
        }
        [self.tabScrollView addSubview:button];
        [self.tabButtons addObject:button];
    }
    [self updateTabSelectionAppearance];
    [self layoutTabs];
}

- (void)updateTabSelectionAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    CGFloat radius = [theme radius:BNRadiusControl];
    for (NSInteger index = 0; index < (NSInteger)self.tabButtons.count; index++) {
        UIButton *btn = self.tabButtons[index];
        BOOL selected = (index == self.selectedPackageIndex);
        btn.layer.cornerRadius = radius;
        btn.backgroundColor = selected ? [theme color:BNColorRoleAccentSoft] : UIColor.clearColor;
        [btn setTitleColor:(selected ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextSecondary])
                  forState:UIControlStateNormal];
    }
}

- (void)layoutTabs {
    CGFloat x = 8.0;
    CGFloat barH = BNEmojiPickerTabHeight;
    for (NSInteger index = 0; index < (NSInteger)self.tabButtons.count; index++) {
        UIButton *btn = self.tabButtons[index];
        BNEmotePackage *pkg = index < (NSInteger)self.packages.count ? self.packages[index] : nil;
        CGFloat btnW = 48.0;
        NSString *title = [btn titleForState:UIControlStateNormal];
        if (title.length || (pkg && [self isTextPackage:pkg])) {
            NSString *measure = title.length ? title : (pkg.text ?: @"颜文字");
            CGFloat textW = ceil([measure sizeWithAttributes:@{NSFontAttributeName: btn.titleLabel.font}].width);
            btnW = MAX(48.0, textW + 20.0);
        }
        btn.frame = CGRectMake(x, 3.0, btnW, barH - 6.0);
        x += btnW + 6.0;
    }
    self.tabScrollView.contentSize = CGSizeMake(MAX(x + 4.0, CGRectGetWidth(self.tabBarView.bounds)), barH);
}

- (void)tabTapped:(UIButton *)sender {
    if (sender.tag == self.selectedPackageIndex) return;
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.packages.count) return;
    self.selectedPackageIndex = sender.tag;
    [self updateTabSelectionAppearance];
    [self.collectionView setContentOffset:CGPointZero animated:NO];
    [self.collectionView reloadData];
}

- (void)backspaceTapped {
    if (self.backspaceHandler) self.backspaceHandler();
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);
    CGFloat onePixel = 1.0 / [UIScreen mainScreen].scale;
    self.topDivider.frame = CGRectMake(0, 0, width, onePixel);

    CGFloat bodyHeight = MAX(0, height - BNEmojiPickerTabHeight - onePixel);
    self.collectionView.frame = CGRectMake(0, onePixel, width, bodyHeight);
    if (ABS(self.lastCollectionWidth - width) > 0.5) {
        self.lastCollectionWidth = width;
        [self.collectionView.collectionViewLayout invalidateLayout];
    }

    self.backspaceButton.frame = CGRectMake(MAX(12, width - 12 - 48), MAX(8, bodyHeight - 44), 48, 36);
    self.backspaceButton.layer.cornerRadius = [[BNTheme sharedTheme] radius:BNRadiusControl];

    self.tabBarView.frame = CGRectMake(0, MAX(0, height - BNEmojiPickerTabHeight), width, BNEmojiPickerTabHeight);
    self.tabTopDivider.frame = CGRectMake(0, 0, width, onePixel);
    self.tabScrollView.frame = CGRectMake(0, onePixel, width, MAX(0, BNEmojiPickerTabHeight - onePixel));
    [self layoutTabs];

    self.spinner.center = CGPointMake(width / 2.0, bodyHeight / 2.0);
    self.statusLabel.frame = CGRectMake(24, MAX(12, bodyHeight / 2.0 - 26), MAX(40, width - 48), 36);
    self.retryButton.frame = CGRectMake(MAX(12, (width - 100) / 2.0), CGRectGetMaxY(self.statusLabel.frame) + 4, 100, 34);
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.backgroundColor = [theme color:BNColorRoleBackground];
    self.topDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    self.tabBarView.backgroundColor = [theme color:BNColorRoleBackgroundElevated];
    self.tabTopDivider.backgroundColor = [theme color:BNColorRoleSeparator];

    self.backspaceButton.backgroundColor = [theme color:BNColorRoleSurface];
    self.backspaceButton.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    self.backspaceButton.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
    self.backspaceButton.layer.shadowColor = UIColor.blackColor.CGColor;
    [self.backspaceButton setImage:[theme iconNamed:@"backspace" size:20 filled:NO] forState:UIControlStateNormal];
    self.backspaceButton.tintColor = [theme color:BNColorRoleTextPrimary];

    self.collectionView.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    self.spinner.activityIndicatorViewStyle = theme.isDark ? UIActivityIndicatorViewStyleWhite : UIActivityIndicatorViewStyleGray;
    self.statusLabel.font = [theme font:BNTextRoleMeta];
    self.statusLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.retryButton.titleLabel.font = [theme font:BNTextRoleButton];
    [self.retryButton setTitleColor:[theme color:BNColorRoleAccentText] forState:UIControlStateNormal];

    [self updateTabSelectionAppearance];
    for (UICollectionViewCell *cell in self.collectionView.visibleCells) {
        if ([cell isKindOfClass:[BNEmojiGridCell class]]) [(BNEmojiGridCell *)cell applyTheme];
    }
}

#pragma mark - UICollectionView

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return (NSInteger)[self currentPackage].emotes.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    BNEmojiGridCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"emote" forIndexPath:indexPath];
    BNEmotePackage *pkg = [self currentPackage];
    if (indexPath.item >= 0 && indexPath.item < (NSInteger)pkg.emotes.count) {
        [cell configureWithItem:pkg.emotes[indexPath.item]];
    }
    [cell applyTheme];
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    BNEmotePackage *pkg = [self currentPackage];
    if (!pkg || indexPath.item < 0 || indexPath.item >= (NSInteger)pkg.emotes.count) return;
    BNEmoteItem *item = pkg.emotes[indexPath.item];
    if (item.text.length && self.selectEmoteHandler) {
        self.selectEmoteHandler(item.text);
    }
}

- (CGSize)collectionView:(UICollectionView *)collectionView
                  layout:(UICollectionViewLayout *)collectionViewLayout
  sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    BNEmotePackage *pkg = [self currentPackage];
    CGFloat width = MAX(CGRectGetWidth(collectionView.bounds) - 24.0, 120.0);
    if ([self isTextPackage:pkg]) {
        CGFloat itemW = floor((width - 2.0 * 8.0) / 3.0);
        return CGSizeMake(MAX(60.0, itemW), 40.0);
    }
    BOOL large = pkg.emotes.count > 0 && pkg.emotes.firstObject.size >= 2;
    if (large) {
        CGFloat itemW = floor((width - 3.0 * 8.0) / 4.0);
        return CGSizeMake(MAX(48.0, itemW), 56.0);
    }
    CGFloat itemW = floor((width - 6.0 * 4.0) / 7.0);
    return CGSizeMake(MAX(34.0, itemW), 42.0);
}

- (CGFloat)collectionView:(UICollectionView *)collectionView
                   layout:(UICollectionViewLayout *)collectionViewLayout
minimumInteritemSpacingForSectionAtIndex:(NSInteger)section {
    BNEmotePackage *pkg = [self currentPackage];
    if ([self isTextPackage:pkg]) return 8.0;
    BOOL large = pkg.emotes.count > 0 && pkg.emotes.firstObject.size >= 2;
    return large ? 8.0 : 4.0;
}

- (CGFloat)collectionView:(UICollectionView *)collectionView
                   layout:(UICollectionViewLayout *)collectionViewLayout
minimumLineSpacingForSectionAtIndex:(NSInteger)section {
    BNEmotePackage *pkg = [self currentPackage];
    if ([self isTextPackage:pkg]) return 8.0;
    return 6.0;
}

@end
