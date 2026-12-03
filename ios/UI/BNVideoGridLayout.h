#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// The only video grid geometry. Home, popular and search all use it.
@interface BNVideoGridLayout : UICollectionViewFlowLayout
@property (nonatomic, assign) CGFloat gap;
@property (nonatomic, assign) CGFloat targetColumnWidth;
@property (nonatomic, assign) CGFloat lineGap;
@property (nonatomic, assign) NSInteger minColumns;
- (NSInteger)numberOfColumnsForWidth:(CGFloat)width;
@end

NS_ASSUME_NONNULL_END
