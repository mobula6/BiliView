#import "BNImageViewerViewController.h"
#import "BNTheme.h"
#import "BNComponents.h"
#import "BNImageLoader.h"

@interface BNImageViewerPageCell : UICollectionViewCell <UIScrollViewDelegate>
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, copy) NSString *imageURL;
@property (nonatomic, assign) NSInteger loadGeneration;
@property (nonatomic, strong, nullable) id imageLoadToken;
@property (nonatomic, copy, nullable) void (^singleTapHandler)(void);
- (void)configureWithURL:(NSString *)url;
- (void)resetZoom;
@end

@implementation BNImageViewerPageCell

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;

    _scrollView = [[UIScrollView alloc] initWithFrame:self.contentView.bounds];
    _scrollView.delegate = self;
    _scrollView.minimumZoomScale = 1.0;
    _scrollView.maximumZoomScale = 3.5;
    _scrollView.bouncesZoom = YES;
    _scrollView.showsHorizontalScrollIndicator = NO;
    _scrollView.showsVerticalScrollIndicator = NO;
    _scrollView.decelerationRate = UIScrollViewDecelerationRateFast;
    [self.contentView addSubview:_scrollView];

    _imageView = [UIImageView new];
    _imageView.contentMode = UIViewContentModeScaleAspectFit;
    _imageView.clipsToBounds = YES;
    [_scrollView addSubview:_imageView];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    _spinner.hidesWhenStopped = YES;
    [self.contentView addSubview:_spinner];

    BNTheme *theme = [BNTheme sharedTheme];
    _retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _retryButton.hidden = YES;
    _retryButton.titleLabel.font = [theme font:BNTextRoleButton];
    [_retryButton setTitle:@"加载失败，点按重试" forState:UIControlStateNormal];
    [_retryButton setTitleColor:[theme color:BNColorRoleOnMedia] forState:UIControlStateNormal];
    _retryButton.backgroundColor = [theme color:BNColorRoleMediaScrim];
    _retryButton.layer.cornerRadius = [theme radius:BNRadiusControl];
    _retryButton.contentEdgeInsets = UIEdgeInsetsMake(0, 18, 0, 18);
    [_retryButton addTarget:self action:@selector(retryTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_retryButton];

    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleDoubleTap:)];
    doubleTap.numberOfTapsRequired = 2;
    [self.contentView addGestureRecognizer:doubleTap];

    UITapGestureRecognizer *singleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleSingleTap:)];
    singleTap.numberOfTapsRequired = 1;
    [singleTap requireGestureRecognizerToFail:doubleTap];
    [self.contentView addGestureRecognizer:singleTap];

    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.loadGeneration += 1;
    if (self.imageLoadToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.imageLoadToken];
        self.imageLoadToken = nil;
    }
    self.imageURL = @"";
    self.imageView.image = nil;
    self.retryButton.hidden = YES;
    [self.spinner stopAnimating];
    [self resetZoom];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.contentView.bounds;
    BOOL boundsChanged = !CGSizeEqualToSize(self.scrollView.bounds.size, bounds.size);
    self.scrollView.frame = bounds;
    self.spinner.center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    self.retryButton.frame = CGRectMake((CGRectGetWidth(bounds) - 180) / 2.0,
                                        (CGRectGetHeight(bounds) - 44) / 2.0,
                                        180,
                                        44);
    if (boundsChanged) {
        [self updateImageLayout];
    }
}

- (void)resetZoom {
    self.scrollView.zoomScale = 1.0;
    [self updateImageLayout];
}

- (void)configureWithURL:(NSString *)url {
    self.imageURL = url ?: @"";
    self.imageView.image = nil;
    self.retryButton.hidden = YES;
    [self.scrollView setZoomScale:1.0 animated:NO];
    [self startLoad];
}

- (void)retryTapped {
    [self startLoad];
}

- (void)startLoad {
    if (self.imageLoadToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.imageLoadToken];
        self.imageLoadToken = nil;
    }
    if (!self.imageURL.length) {
        [self.spinner stopAnimating];
        self.retryButton.hidden = NO;
        return;
    }
    self.loadGeneration += 1;
    NSInteger generation = self.loadGeneration;
    self.retryButton.hidden = YES;
    [self.spinner startAnimating];

    __weak typeof(self) weakSelf = self;
    self.imageLoadToken = [[BNImageLoader sharedLoader] loadFullImageAtURL:self.imageURL completion:^(UIImage *image) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.loadGeneration) return;
        self.imageLoadToken = nil;
        [self.spinner stopAnimating];
        if (!image) {
            self.retryButton.hidden = NO;
            return;
        }
        self.imageView.image = image;
        [self.scrollView setZoomScale:1.0 animated:NO];
        [self updateImageLayout];
    }];
}

- (void)updateImageLayout {
    CGSize boundsSize = self.scrollView.bounds.size;
    if (boundsSize.width <= 0 || boundsSize.height <= 0) return;
    UIImage *image = self.imageView.image;
    if (!image || image.size.width <= 0 || image.size.height <= 0) {
        self.imageView.frame = CGRectMake(0, 0, boundsSize.width, boundsSize.height);
        self.scrollView.contentSize = boundsSize;
        return;
    }
    self.scrollView.zoomScale = 1.0;
    CGFloat scale = MIN(boundsSize.width / image.size.width, boundsSize.height / image.size.height);
    CGFloat fitW = floor(image.size.width * scale);
    CGFloat fitH = floor(image.size.height * scale);
    self.imageView.frame = CGRectMake(0, 0, fitW, fitH);
    self.scrollView.contentSize = CGSizeMake(fitW, fitH);
    [self centerImageView];
}

- (void)centerImageView {
    CGSize boundsSize = self.scrollView.bounds.size;
    CGRect frame = self.imageView.frame;
    frame.origin.x = frame.size.width < boundsSize.width ? (boundsSize.width - frame.size.width) * 0.5 : 0.0;
    frame.origin.y = frame.size.height < boundsSize.height ? (boundsSize.height - frame.size.height) * 0.5 : 0.0;
    self.imageView.frame = frame;
}

#pragma mark - UIScrollViewDelegate

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    return self.imageView.image ? self.imageView : nil;
}

- (void)scrollViewDidZoom:(UIScrollView *)scrollView {
    [self centerImageView];
}

#pragma mark - Gestures

- (void)handleDoubleTap:(UITapGestureRecognizer *)tap {
    if (!self.imageView.image) return;
    if (self.scrollView.zoomScale > 1.05) {
        [self.scrollView setZoomScale:1.0 animated:YES];
        return;
    }
    CGPoint pt = [tap locationInView:self.imageView];
    CGFloat targetScale = 2.2;
    CGSize boundsSize = self.scrollView.bounds.size;
    CGFloat w = boundsSize.width / targetScale;
    CGFloat h = boundsSize.height / targetScale;
    CGRect zoomRect = CGRectMake(pt.x - w * 0.5, pt.y - h * 0.5, w, h);
    [self.scrollView zoomToRect:zoomRect animated:YES];
}

- (void)handleSingleTap:(UITapGestureRecognizer *)tap {
    if (tap.state == UIGestureRecognizerStateEnded && self.singleTapHandler) {
        self.singleTapHandler();
    }
}

@end

@interface BNImageViewerViewController () <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UIGestureRecognizerDelegate>
@property (nonatomic, copy) NSArray<NSString *> *imageURLs;
@property (nonatomic, assign) NSInteger currentIndex;
@property (nonatomic, strong) UIView *backdropView;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UICollectionViewFlowLayout *flowLayout;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UIButton *shareButton;
@property (nonatomic, strong) UILabel *counterLabel;
@property (nonatomic, assign) BOOL chromeHidden;
@property (nonatomic, assign) BOOL initialScrolled;
@property (nonatomic, assign) CGSize lastLayoutSize;
@property (nonatomic, assign) BOOL embeddedMode;
@property (nonatomic, assign) CGRect sourceRect;
@property (nonatomic, assign) BOOL dismissing;
@end

@implementation BNImageViewerViewController

+ (nullable instancetype)presentInContainerViewController:(UIViewController *)containerViewController
                                                imageURLs:(NSArray<NSString *> *)imageURLs
                                             initialIndex:(NSInteger)initialIndex
                                               sourceRect:(CGRect)sourceRect {
    if (!containerViewController || !containerViewController.isViewLoaded || imageURLs.count == 0) return nil;
    for (UIViewController *child in [containerViewController.childViewControllers copy]) {
        if ([child isKindOfClass:[BNImageViewerViewController class]]) {
            [(BNImageViewerViewController *)child dismissViewerAnimated:NO];
        }
    }
    BNImageViewerViewController *viewer = [[BNImageViewerViewController alloc] initWithImageURLs:imageURLs
                                                                                    initialIndex:initialIndex];
    if (!viewer || viewer.imageURLs.count == 0) return nil;
    viewer.embeddedMode = YES;
    viewer.sourceRect = sourceRect;

    [containerViewController addChildViewController:viewer];
    viewer.view.translatesAutoresizingMaskIntoConstraints = NO;
    [containerViewController.view addSubview:viewer.view];
    [NSLayoutConstraint activateConstraints:@[
        [viewer.view.topAnchor constraintEqualToAnchor:containerViewController.view.topAnchor],
        [viewer.view.leadingAnchor constraintEqualToAnchor:containerViewController.view.leadingAnchor],
        [viewer.view.trailingAnchor constraintEqualToAnchor:containerViewController.view.trailingAnchor],
        [viewer.view.bottomAnchor constraintEqualToAnchor:containerViewController.view.bottomAnchor],
    ]];
    [viewer didMoveToParentViewController:containerViewController];
    [containerViewController.view layoutIfNeeded];
    [viewer animateEmbeddedPresentation];
    return viewer;
}

+ (void)presentFromViewController:(UIViewController *)presenter
                        imageURLs:(NSArray<NSString *> *)imageURLs
                     initialIndex:(NSInteger)initialIndex {
    if (!presenter || imageURLs.count == 0) return;
    UIViewController *host = presenter;
    while (host.parentViewController &&
           ![host.parentViewController isKindOfClass:UINavigationController.class] &&
           ![host.parentViewController isKindOfClass:UITabBarController.class]) {
        host = host.parentViewController;
    }
    BNImageViewerViewController *viewer = [[BNImageViewerViewController alloc] initWithImageURLs:imageURLs
                                                                                    initialIndex:initialIndex];
    viewer.modalPresentationStyle = UIModalPresentationOverFullScreen;
    viewer.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    [host presentViewController:viewer animated:YES completion:nil];
}

- (instancetype)initWithImageURLs:(NSArray<NSString *> *)imageURLs initialIndex:(NSInteger)initialIndex {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    NSMutableArray<NSString *> *clean = [NSMutableArray array];
    for (NSString *url in imageURLs) {
        if ([url isKindOfClass:NSString.class] && url.length) [clean addObject:url];
    }
    _imageURLs = clean.copy;
    _currentIndex = MAX(0, MIN(initialIndex, (NSInteger)clean.count - 1));
    return self;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    BNTheme *theme = [BNTheme sharedTheme];
    self.view.backgroundColor = UIColor.clearColor;
    self.view.clipsToBounds = self.embeddedMode;

    _backdropView = [[UIView alloc] initWithFrame:self.view.bounds];
    _backdropView.backgroundColor = UIColor.blackColor;
    _backdropView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_backdropView];

    _flowLayout = [[UICollectionViewFlowLayout alloc] init];
    _flowLayout.scrollDirection = UICollectionViewScrollDirectionHorizontal;
    _flowLayout.minimumLineSpacing = 0;
    _flowLayout.minimumInteritemSpacing = 0;

    _collectionView = [[UICollectionView alloc] initWithFrame:self.view.bounds collectionViewLayout:_flowLayout];
    _collectionView.backgroundColor = UIColor.clearColor;
    _collectionView.pagingEnabled = YES;
    _collectionView.showsHorizontalScrollIndicator = NO;
    _collectionView.showsVerticalScrollIndicator = NO;
    _collectionView.alwaysBounceVertical = NO;
    _collectionView.alwaysBounceHorizontal = (self.imageURLs.count > 1);
    _collectionView.dataSource = self;
    _collectionView.delegate = self;
    [_collectionView registerClass:[BNImageViewerPageCell class] forCellWithReuseIdentifier:@"page"];
    [self.view addSubview:_collectionView];

    _closeButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _closeButton.translatesAutoresizingMaskIntoConstraints = NO;
    _closeButton.backgroundColor = [theme color:BNColorRoleMediaScrim];
    [_closeButton setImage:[theme iconNamed:@"close" size:20 filled:NO] forState:UIControlStateNormal];
    _closeButton.tintColor = [theme color:BNColorRoleOnMedia];
    _closeButton.accessibilityLabel = @"关闭图片预览";
    [_closeButton addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_closeButton];

    _shareButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _shareButton.translatesAutoresizingMaskIntoConstraints = NO;
    _shareButton.backgroundColor = [theme color:BNColorRoleMediaScrim];
    [_shareButton setImage:[theme iconNamed:@"share" size:20 filled:NO] forState:UIControlStateNormal];
    _shareButton.tintColor = [theme color:BNColorRoleOnMedia];
    _shareButton.accessibilityLabel = @"保存或分享图片";
    [_shareButton addTarget:self action:@selector(shareTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_shareButton];

    _counterLabel = [UILabel new];
    _counterLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _counterLabel.textAlignment = NSTextAlignmentCenter;
    _counterLabel.font = [theme monospacedFont:BNTextRoleMicro];
    _counterLabel.textColor = [theme color:BNColorRoleOnMedia];
    _counterLabel.backgroundColor = [theme color:BNColorRoleMediaScrim];
    _counterLabel.clipsToBounds = YES;
    [self.view addSubview:_counterLabel];

    NSLayoutYAxisAnchor *topAnchor = self.embeddedMode ? self.view.topAnchor : self.topLayoutGuide.bottomAnchor;
    CGFloat topConstant = self.embeddedMode ? 12.0 : 14.0;
    [NSLayoutConstraint activateConstraints:@[
        [_closeButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:self.embeddedMode ? 14.0 : 20.0],
        [_closeButton.topAnchor constraintEqualToAnchor:topAnchor constant:topConstant],
        [_closeButton.widthAnchor constraintEqualToConstant:44],
        [_closeButton.heightAnchor constraintEqualToConstant:44],

        [_shareButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:self.embeddedMode ? -14.0 : -20.0],
        [_shareButton.topAnchor constraintEqualToAnchor:topAnchor constant:topConstant],
        [_shareButton.widthAnchor constraintEqualToConstant:44],
        [_shareButton.heightAnchor constraintEqualToConstant:44],

        [_counterLabel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_counterLabel.centerYAnchor constraintEqualToAnchor:_closeButton.centerYAnchor],
        [_counterLabel.widthAnchor constraintGreaterThanOrEqualToConstant:58],
        [_counterLabel.heightAnchor constraintEqualToConstant:28],
    ]];

    UIPanGestureRecognizer *dismissPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDismissPan:)];
    dismissPan.delegate = self;
    [self.view addGestureRecognizer:dismissPan];

    [self updateCounter];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.closeButton.layer.cornerRadius = CGRectGetHeight(self.closeButton.bounds) / 2.0;
    self.shareButton.layer.cornerRadius = CGRectGetHeight(self.shareButton.bounds) / 2.0;
    self.counterLabel.layer.cornerRadius = CGRectGetHeight(self.counterLabel.bounds) / 2.0;

    CGSize size = self.view.bounds.size;
    if (!CGSizeEqualToSize(size, self.lastLayoutSize)) {
        self.lastLayoutSize = size;
        self.collectionView.frame = self.view.bounds;
        [self.flowLayout invalidateLayout];
        if (self.imageURLs.count > 0 && size.width > 0) {
            self.collectionView.contentOffset = CGPointMake(self.currentIndex * size.width, 0);
        }
        self.initialScrolled = YES;
    } else if (!self.initialScrolled && self.imageURLs.count > 0 && size.width > 0) {
        self.initialScrolled = YES;
        self.collectionView.contentOffset = CGPointMake(self.currentIndex * size.width, 0);
    }
}

- (void)updateCounter {
    if (self.imageURLs.count <= 1) {
        self.counterLabel.hidden = YES;
    } else {
        self.counterLabel.hidden = NO;
        self.counterLabel.text = [NSString stringWithFormat:@"  %ld / %lu  ",
                                  (long)(self.currentIndex + 1),
                                  (unsigned long)self.imageURLs.count];
    }
}

- (void)toggleChrome {
    self.chromeHidden = !self.chromeHidden;
    CGFloat targetAlpha = self.chromeHidden ? 0.0 : 1.0;
    [UIView animateWithDuration:BNMotionFade animations:^{
        self.closeButton.alpha = targetAlpha;
        self.shareButton.alpha = targetAlpha;
        self.counterLabel.alpha = targetAlpha;
    }];
}

- (void)animateEmbeddedPresentation {
    if (!self.embeddedMode) return;
    if ([BNTheme sharedTheme].reduceMotion) {
        self.backdropView.alpha = 1.0;
        self.collectionView.alpha = 1.0;
        self.collectionView.transform = CGAffineTransformIdentity;
        return;
    }
    CGRect bounds = self.view.bounds;
    CGAffineTransform startTransform = CGAffineTransformMakeScale(0.90, 0.90);
    if (!CGRectIsEmpty(self.sourceRect) && CGRectGetWidth(bounds) > 1 && CGRectGetHeight(bounds) > 1) {
        CGFloat dx = CGRectGetMidX(self.sourceRect) - CGRectGetMidX(bounds);
        CGFloat dy = CGRectGetMidY(self.sourceRect) - CGRectGetMidY(bounds);
        CGFloat scale = MIN(MAX(CGRectGetWidth(self.sourceRect) / CGRectGetWidth(bounds), 0.28), 0.80);
        startTransform = CGAffineTransformTranslate(CGAffineTransformIdentity, dx, dy);
        startTransform = CGAffineTransformScale(startTransform, scale, scale);
    }
    self.backdropView.alpha = 0.0;
    self.closeButton.alpha = 0.0;
    self.shareButton.alpha = 0.0;
    self.counterLabel.alpha = 0.0;
    self.collectionView.alpha = 0.15;
    self.collectionView.transform = startTransform;
    [UIView animateWithDuration:BNMotionPanel delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.backdropView.alpha = 1.0;
        self.closeButton.alpha = 1.0;
        self.shareButton.alpha = 1.0;
        self.counterLabel.alpha = 1.0;
        self.collectionView.alpha = 1.0;
        self.collectionView.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)dismissViewerAnimated:(BOOL)animated {
    if (self.dismissing) return;
    self.dismissing = YES;
    if (!self.embeddedMode) {
        [self dismissViewControllerAnimated:animated completion:nil];
        return;
    }
    self.view.userInteractionEnabled = NO;
    void (^cleanup)(void) = ^{
        [self willMoveToParentViewController:nil];
        [self.view removeFromSuperview];
        [self removeFromParentViewController];
    };
    if (!animated || [BNTheme sharedTheme].reduceMotion) {
        cleanup();
        return;
    }
    CGRect bounds = self.view.bounds;
    CGAffineTransform endTransform = CGAffineTransformMakeScale(0.90, 0.90);
    if (!CGRectIsEmpty(self.sourceRect) && CGRectGetWidth(bounds) > 1 && CGRectGetHeight(bounds) > 1) {
        CGFloat dx = (CGRectGetMidX(self.sourceRect) - CGRectGetMidX(bounds)) * 0.55;
        CGFloat dy = (CGRectGetMidY(self.sourceRect) - CGRectGetMidY(bounds)) * 0.55;
        endTransform = CGAffineTransformTranslate(CGAffineTransformIdentity, dx, dy);
        endTransform = CGAffineTransformScale(endTransform, 0.65, 0.65);
    }
    [UIView animateWithDuration:BNMotionRelease delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.backdropView.alpha = 0.0;
        self.closeButton.alpha = 0.0;
        self.shareButton.alpha = 0.0;
        self.counterLabel.alpha = 0.0;
        self.collectionView.alpha = 0.0;
        self.collectionView.transform = endTransform;
    } completion:^(BOOL finished) {
        (void)finished;
        cleanup();
    }];
}

- (void)closeTapped {
    [self dismissViewerAnimated:YES];
}

- (nullable BNImageViewerPageCell *)currentCell {
    if (self.currentIndex < 0 || self.currentIndex >= (NSInteger)self.imageURLs.count) return nil;
    NSIndexPath *path = [NSIndexPath indexPathForItem:self.currentIndex inSection:0];
    return (BNImageViewerPageCell *)[self.collectionView cellForItemAtIndexPath:path];
}

- (void)shareTapped {
    if (self.currentIndex < 0 || self.currentIndex >= (NSInteger)self.imageURLs.count) return;
    NSString *url = self.imageURLs[self.currentIndex];
    UIImage *image = [self currentCell].imageView.image;
    BOOL canSavePhotos = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"NSPhotoLibraryUsageDescription"] != nil;

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    if (image && canSavePhotos) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"保存图片到相册" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [weakSelf saveImageToPhotos:image];
        }]];
    }
    if (image || url.length) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"系统分享" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [weakSelf openSystemShareWithImage:image urlString:url];
        }]];
    }
    if (url.length) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"复制图片链接" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [UIPasteboard generalPasteboard].string = url;
            BNShowToastInView(weakSelf.view, @"图片链接已复制", NO);
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.shareButton;
    sheet.popoverPresentationController.sourceRect = self.shareButton.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)saveImageToPhotos:(UIImage *)image {
    if (!image) return;
    if (![[NSBundle mainBundle] objectForInfoDictionaryKey:@"NSPhotoLibraryUsageDescription"]) {
        BNShowToastInView(self.view, @"暂不支持保存到相册", YES);
        return;
    }
    UIImageWriteToSavedPhotosAlbum(image, self, @selector(image:didFinishSavingWithError:contextInfo:), NULL);
}

- (void)image:(UIImage *)image didFinishSavingWithError:(NSError *)error contextInfo:(void *)contextInfo {
    if (error) {
        BNShowToastInView(self.view, @"保存失败，请检查相册权限", YES);
    } else {
        BNShowToastInView(self.view, @"已保存到相册", NO);
    }
}

- (void)openSystemShareWithImage:(nullable UIImage *)image urlString:(NSString *)urlString {
    NSMutableArray *items = [NSMutableArray array];
    if (image) [items addObject:image];
    NSURL *url = [NSURL URLWithString:urlString];
    if (!image && url) [items addObject:url];
    if (items.count == 0) return;

    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil];
    if (![[NSBundle mainBundle] objectForInfoDictionaryKey:@"NSPhotoLibraryUsageDescription"]) {
        activity.excludedActivityTypes = @[UIActivityTypeSaveToCameraRoll];
    }
    activity.popoverPresentationController.sourceView = self.shareButton;
    activity.popoverPresentationController.sourceRect = self.shareButton.bounds;
    [self presentViewController:activity animated:YES completion:nil];
}

#pragma mark - Swipe down to dismiss

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (![gestureRecognizer isKindOfClass:UIPanGestureRecognizer.class]) return YES;
    BNImageViewerPageCell *cell = [self currentCell];
    if (cell && cell.scrollView.zoomScale > 1.02) return NO;
    CGPoint v = [(UIPanGestureRecognizer *)gestureRecognizer velocityInView:self.view];
    return v.y > 0 && fabs(v.y) > fabs(v.x) * 1.4;
}

- (void)handleDismissPan:(UIPanGestureRecognizer *)pan {
    CGPoint t = [pan translationInView:self.view];
    CGPoint v = [pan velocityInView:self.view];
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat dy = MAX(0, t.y);
        CGFloat progress = MIN(1.0, dy / 260.0);
        self.collectionView.transform = CGAffineTransformMakeTranslation(0, dy);
        self.backdropView.alpha = 1.0 - progress * 0.65;
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        if (t.y > 90 || v.y > 600) {
            [self dismissViewerAnimated:YES];
        } else {
            [UIView animateWithDuration:BNMotionRelease delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
                self.collectionView.transform = CGAffineTransformIdentity;
                self.backdropView.alpha = 1.0;
            } completion:nil];
        }
    }
}

#pragma mark - UICollectionViewDataSource / Delegate

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return (NSInteger)self.imageURLs.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    BNImageViewerPageCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"page" forIndexPath:indexPath];
    [cell configureWithURL:self.imageURLs[indexPath.item]];
    __weak typeof(self) weakSelf = self;
    cell.singleTapHandler = ^{ [weakSelf toggleChrome]; };
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView didEndDisplayingCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)indexPath {
    if ([cell isKindOfClass:BNImageViewerPageCell.class]) {
        [(BNImageViewerPageCell *)cell resetZoom];
    }
}

- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)collectionViewLayout sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    return collectionView.bounds.size;
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != self.collectionView) return;
    if (!scrollView.isDragging && !scrollView.isDecelerating) return;
    CGFloat w = CGRectGetWidth(scrollView.bounds);
    if (w <= 0) return;
    NSInteger page = (NSInteger)llround(scrollView.contentOffset.x / w);
    page = MAX(0, MIN(page, (NSInteger)self.imageURLs.count - 1));
    if (page != self.currentIndex) {
        self.currentIndex = page;
        [self updateCounter];
    }
}

@end
