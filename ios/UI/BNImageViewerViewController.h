#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Fullscreen image gallery with pinch-to-zoom, double-tap zoom, horizontal paging,
/// close control, and safe share/save options. Shared by comment images and dynamic feeds.
@interface BNImageViewerViewController : UIViewController

- (instancetype)initWithImageURLs:(NSArray<NSString *> *)imageURLs
                     initialIndex:(NSInteger)initialIndex;

/// Presents fullscreen/modal over the root controller (used by dynamic feed).
+ (void)presentFromViewController:(UIViewController *)presenter
                        imageURLs:(NSArray<NSString *> *)imageURLs
                     initialIndex:(NSInteger)initialIndex;

/// Presents embedded strictly inside `containerViewController`'s view bounds
/// (used by comments pane so images never cover the video player).
+ (nullable instancetype)presentInContainerViewController:(UIViewController *)containerViewController
                                                imageURLs:(NSArray<NSString *> *)imageURLs
                                             initialIndex:(NSInteger)initialIndex
                                               sourceRect:(CGRect)sourceRect;

- (void)dismissViewerAnimated:(BOOL)animated;

@end

NS_ASSUME_NONNULL_END
