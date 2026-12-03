#import "BNVideoGridLayout.h"
#import "BNTheme.h"

@interface BNVideoGridLayout ()
@property (nonatomic, assign) CGFloat preparedWidth;
@property (nonatomic, assign) UIEdgeInsets preparedInset;
@property (nonatomic, assign) CGFloat preparedGap;
@property (nonatomic, assign) CGFloat preparedLineGap;
@property (nonatomic, assign) CGFloat preparedTargetWidth;
@property (nonatomic, assign) NSInteger preparedMinColumns;
@property (nonatomic, assign) CGFloat pendingMetricsWidth;
@property (nonatomic, assign) BOOL updatingMetrics;
@end

@implementation BNVideoGridLayout

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _gap = BNLayoutGridGap;
    _lineGap = BNLayoutGridLineGap;
    _targetColumnWidth = 210;
    _minColumns = 2;
    self.minimumInteritemSpacing = _gap;
    self.minimumLineSpacing = _lineGap;
    self.sectionInset = UIEdgeInsetsMake(BNSpace8, BNLayoutEdgeWide, BNSpace32, BNLayoutEdgeWide);
    return self;
}

- (NSInteger)numberOfColumnsForWidth:(CGFloat)width {
    if (width < 340.0) {
        return 1;
    }
    NSInteger columns;
    if (width < 620.0) {
        columns = 2;
    } else if (width < 880.0) {
        columns = 3;
    } else {
        columns = 4;
    }
    return MAX(MAX(1, self.minColumns), columns);
}

- (BOOL)needsMetricsUpdateForWidth:(CGFloat)width {
    if (width <= 0) return NO;
    return fabs(width - self.preparedWidth) > 0.5 ||
           !UIEdgeInsetsEqualToEdgeInsets(self.sectionInset, self.preparedInset) ||
           fabs(self.gap - self.preparedGap) > 0.1 ||
           fabs(self.lineGap - self.preparedLineGap) > 0.1 ||
           fabs(self.targetColumnWidth - self.preparedTargetWidth) > 0.1 ||
           self.minColumns != self.preparedMinColumns ||
           self.itemSize.width <= 0;
}

- (void)applyMetricsForWidth:(CGFloat)width {
    if (![self needsMetricsUpdateForWidth:width]) return;
    self.preparedWidth = width;
    self.preparedInset = self.sectionInset;
    self.preparedGap = self.gap;
    self.preparedLineGap = self.lineGap;
    self.preparedTargetWidth = self.targetColumnWidth;
    self.preparedMinColumns = self.minColumns;

    NSInteger columns = [self numberOfColumnsForWidth:width];
    CGFloat usable = MAX(width - self.sectionInset.left - self.sectionInset.right, 160);
    CGFloat itemWidth = floor((usable - self.gap * (columns - 1)) / columns);
    CGFloat coverHeight = floor(itemWidth * 9.0 / 16.0);
    CGSize nextItemSize = CGSizeMake(itemWidth, coverHeight + 74);
    CGSize nextFooterSize = CGSizeMake(width, 56);

    // Update flow metrics outside prepareLayout; UICollectionViewFlowLayout
    // setters call invalidateLayout internally, so guard against re-entry.
    self.updatingMetrics = YES;
    if (!CGSizeEqualToSize(self.itemSize, nextItemSize)) self.itemSize = nextItemSize;
    if (fabs(self.minimumInteritemSpacing - self.gap) > 0.1) self.minimumInteritemSpacing = self.gap;
    if (fabs(self.minimumLineSpacing - self.lineGap) > 0.1) self.minimumLineSpacing = self.lineGap;
    if (!CGSizeEqualToSize(self.footerReferenceSize, nextFooterSize)) self.footerReferenceSize = nextFooterSize;
    self.updatingMetrics = NO;
}

- (void)prepareLayout {
    CGFloat width = self.pendingMetricsWidth > 0 ? self.pendingMetricsWidth : CGRectGetWidth(self.collectionView.bounds);
    [self applyMetricsForWidth:width];
    [super prepareLayout];
}

- (BOOL)shouldInvalidateLayoutForBoundsChange:(CGRect)newBounds {
    CGFloat nextWidth = CGRectGetWidth(newBounds);
    if (nextWidth <= 0) return NO;
    return fabs(nextWidth - self.preparedWidth) > 0.5 ||
           fabs(nextWidth - CGRectGetWidth(self.collectionView.bounds)) > 0.5;
}

- (UICollectionViewLayoutInvalidationContext *)invalidationContextForBoundsChange:(CGRect)newBounds {
    CGFloat nextWidth = CGRectGetWidth(newBounds);
    BOOL widthChanged = [self needsMetricsUpdateForWidth:nextWidth];
    if (widthChanged) self.pendingMetricsWidth = nextWidth;
    UICollectionViewFlowLayoutInvalidationContext *context =
        (UICollectionViewFlowLayoutInvalidationContext *)[super invalidationContextForBoundsChange:newBounds];
    context.invalidateFlowLayoutDelegateMetrics = widthChanged;
    context.invalidateFlowLayoutAttributes = YES;
    return context;
}

- (void)invalidateLayoutWithContext:(UICollectionViewLayoutInvalidationContext *)context {
    if (self.updatingMetrics) return;
    CGFloat targetWidth = self.pendingMetricsWidth > 0 ? self.pendingMetricsWidth : CGRectGetWidth(self.collectionView.bounds);
    self.pendingMetricsWidth = 0;
    if (targetWidth > 0 && [context isKindOfClass:UICollectionViewFlowLayoutInvalidationContext.class]) {
        UICollectionViewFlowLayoutInvalidationContext *flowContext = (UICollectionViewFlowLayoutInvalidationContext *)context;
        if ([self needsMetricsUpdateForWidth:targetWidth]) {
            flowContext.invalidateFlowLayoutDelegateMetrics = YES;
        }
    }
    [self applyMetricsForWidth:targetWidth];
    [super invalidateLayoutWithContext:context];
}

@end
