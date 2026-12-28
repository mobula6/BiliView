#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Development-only automation gate.
///
/// The shipping IPA is compiled with `BN_AUTOMATION=0`; every environment
/// override (screen capture hooks, auto navigation, social actions, forced
/// qualities) is ignored. A development build is produced explicitly with
/// `BILI_AUTOMATION=1 tools/build.sh`. This keeps an inherited `idevicedebug`
/// environment from ever driving a normal launch.
BOOL BNAutomationEnabled(void);

/// Repeatable development configuration value (e.g. BN_THEME). Nil unless the
/// build and process are explicitly in automation mode.
NSString * _Nullable BNAutomationValue(NSString *key);

/// One-shot action value. Consumed on first read so a resumed process cannot
/// replay a like/follow/favorite/comment action on the next video.
NSString * _Nullable BNAutomationAction(NSString *key);

/// YES when the action/config value equals "1".
BOOL BNAutomationFlag(NSString *key);

/// Development-only clean screenshot: renders the key window into a PNG at
/// `path` after `delay`. This avoids the landscape capture seam produced by
/// some iOS 10 screenshot tools on the review device.
void BNScheduleWindowSnapshot(NSTimeInterval delay, NSString *path);

NS_ASSUME_NONNULL_END
