#import <UIKit/UIKit.h>

@class BNAccountSlotInfo;

NS_ASSUME_NONNULL_BEGIN

/// Compact reply composer used by the comment panel and reply detail. It is a
/// bar, not a modal page; the host owns keyboard insets.
@interface BNCommentComposerView : UIView
@property (nonatomic, copy, nullable) void (^sendHandler)(NSString *text);
@property (nonatomic, copy, nullable) void (^cancelHandler)(void);
@property (nonatomic, copy, nullable) void (^emojiToggleHandler)(void);
@property (nonatomic, copy, nullable) void (^accountTapHandler)(UIView *sourceView);
@property (nonatomic, copy, nullable) void (^textFieldFocusHandler)(void);
@property (nonatomic, copy, nullable) void (^textFieldBlurHandler)(void);
@property (nonatomic, assign) BOOL emojiActive;
- (void)configureWithContext:(nullable NSString *)context placeholder:(NSString *)placeholder;
- (void)configureSenderAccount:(nullable BNAccountSlotInfo *)slotInfo showAvatar:(BOOL)showAvatar;
- (CGRect)accountButtonFrameInView:(nullable UIView *)targetView;
- (void)focus;
- (void)resign;
- (void)setSending:(BOOL)sending;
- (void)clear;
- (void)setText:(NSString *)text;
- (void)insertTextAtCursor:(NSString *)text;
- (void)deleteBackwardSmartEmote;
@property (nonatomic, readonly) NSString *text;
@property (nonatomic, readonly) CGFloat preferredHeight;
- (void)applyTheme;
@end

NS_ASSUME_NONNULL_END
