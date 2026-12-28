#import <UIKit/UIKit.h>
#import "BNCommentModels.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const BNCommentEmojiDidLoadNotification;
FOUNDATION_EXPORT NSString * const BNCommentLinkURLAttribute;
FOUNDATION_EXPORT const NSInteger BNCommentCollapsedMaxLines;

/// Builds one attributed body string with inline Bilibili emoji, official reply
/// target styling, @mentions, and URL detection. Attachments keep a fixed
/// box so a late image never changes a row's height.
@interface BNCommentText : NSObject

+ (NSAttributedString *)attributedStringWithMessage:(NSString *)message
                                             emojis:(nullable NSArray<BNCommentEmoji *> *)emojis
                                               font:(UIFont *)font
                                              color:(UIColor *)color
                                        lineSpacing:(CGFloat)lineSpacing;

+ (NSAttributedString *)bodyForComment:(BNComment *)comment
                                  font:(UIFont *)font
                                 color:(UIColor *)color;

+ (NSAttributedString *)replyPreviewForComment:(BNComment *)comment;

+ (NSAttributedString *)replyPreviewForComment:(BNComment *)comment
                                      nameFont:(UIFont *)nameFont
                                      bodyFont:(UIFont *)bodyFont
                                     nameColor:(UIColor *)nameColor
                                     bodyColor:(UIColor *)bodyColor;

+ (NSSet<NSString *> *)collectPendingURLsDuringBlock:(void (^)(void))block;

+ (UIImage *)upBadgeImage;

/// Official Bilibili comment header meta: `<M月d日 or yyyy年M月d日>  <IP属地>`.
+ (NSString *)headerMetaForComment:(BNComment *)comment;

+ (CGFloat)heightForAttributedString:(NSAttributedString *)string
                               width:(CGFloat)width;

+ (CGFloat)heightForAttributedString:(NSAttributedString *)string
                               width:(CGFloat)width
                            maxLines:(NSInteger)maxLines
                         isTruncated:(nullable BOOL *)isTruncated;

+ (CGFloat)heightForCommentBody:(nullable NSAttributedString *)body
                          width:(CGFloat)width
                       expanded:(BOOL)expanded
                  minimumHeight:(CGFloat)minimumHeight
                    showsToggle:(nullable BOOL *)showsToggle;

+ (CGFloat)cachedHeightForCommentBody:(BNComment *)comment
                                 font:(UIFont *)font
                                color:(UIColor *)color
                                width:(CGFloat)width
                             expanded:(BOOL)expanded
                        minimumHeight:(CGFloat)minimumHeight
                          showsToggle:(nullable BOOL *)showsToggle;

+ (CGFloat)cachedPreviewRowHeightForReply:(BNComment *)reply
                                    width:(CGFloat)width;

+ (void)prepareSharedMetricsOnMainThread;
+ (void)invalidateCaches;

@end

NS_ASSUME_NONNULL_END
