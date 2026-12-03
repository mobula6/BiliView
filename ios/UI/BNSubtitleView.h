#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Lightweight cached overlay rendering creator and official AI subtitles over
/// the video surface. Updates in O(1) between cue boundaries to minimize A10X CPU.
@interface BNSubtitleView : UIView

@property (nonatomic, assign) BOOL subtitleEnabled;

- (void)setCues:(nullable NSArray<NSDictionary *> *)cues;
- (void)updateTimeSeconds:(NSTimeInterval)seconds;
- (void)setFullscreen:(BOOL)fullscreen;
- (void)setBottomInset:(CGFloat)bottomInset animated:(BOOL)animated;
- (void)applyTheme;
- (void)clear;

@end

NS_ASSUME_NONNULL_END
