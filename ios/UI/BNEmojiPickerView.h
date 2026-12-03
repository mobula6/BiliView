#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Official Bilibili comment emote drawer (256pt expanded, 0pt collapsed).
/// Fetches official emote packages via BNBiliClient and emits raw emote tokens
/// like `[doge]` or kaomoji strings when tapped.
@interface BNEmojiPickerView : UIView

@property (nonatomic, copy, nullable) void (^selectEmoteHandler)(NSString *token);
@property (nonatomic, copy, nullable) void (^backspaceHandler)(void);

- (void)loadPackagesIfNeeded;
- (void)reloadPackages;
- (void)applyTheme;

@end

NS_ASSUME_NONNULL_END
