#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Lightweight native Bilibili audio (`au<sid>`) player controller backed by a single AVPlayer.
@interface BNAudioDetailViewController : UIViewController

- (instancetype)initWithAudioSid:(long long)sid NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
