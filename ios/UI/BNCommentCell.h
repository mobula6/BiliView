#import <UIKit/UIKit.h>
#import "BNCommentModels.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT const CGFloat BNCommentEdgeInset;
FOUNDATION_EXPORT const CGFloat BNAvatarSide;
FOUNDATION_EXPORT const CGFloat BNAvatarGap;
FOUNDATION_EXPORT const CGFloat BNContentX;
FOUNDATION_EXPORT const CGFloat BNCommentTop;
FOUNDATION_EXPORT const CGFloat BNCommentBottom;

/// Restricts author-profile tap hit-testing strictly to the avatar and
/// author name rectangles so metadata/date/IP and trailing whitespace never
/// steal taps intended for nearby body links or row actions.
@interface BNCommentAuthorHitButton : UIButton
@property (nonatomic, assign) CGRect avatarHitRect;
@property (nonatomic, assign) CGRect nameHitRect;
@end

/// Shared compact badge (`LV0`..`LV6`/`LV6⚡`, `UP`, `置顶`) used by both
/// comment rows and reply detail headers.
@interface BNCommentBadge : UILabel
@property (nonatomic, assign) CGFloat horizontalPadding;
+ (instancetype)pillBadgeWithText:(nullable NSString *)text;
- (void)configureLevelForComment:(nullable BNComment *)comment;
- (void)applyLevelThemeForComment:(nullable BNComment *)comment;
- (void)configureUpBadge;
- (void)configureTopBadge;
- (CGFloat)preferredWidth;
@end

/// Shared comment picture thumbnail strip/grid (1-9 images) used by both
/// `BNCommentCell` and `BNCommentDetailHeaderView`.
@interface BNCommentImageGridView : UIView
@property (nonatomic, copy, nullable) void (^openImageHandler)(NSInteger index);
+ (CGFloat)heightForPictures:(NSArray<BNCommentPicture *> *)pictures width:(CGFloat)width;
- (void)configureWithPictures:(NSArray<BNCommentPicture *> *)pictures width:(CGFloat)width;
- (CGRect)imageRectAtIndex:(NSInteger)index inView:(nullable UIView *)targetView;
- (void)reset;
- (void)applyTheme;
@end

/// Shared bottom action group ([👍 count] [👎] [💬] [⋯]) aligned right with
/// adaptive 1-line / 2-line fallback and `UP主觉得很赞` pill row below.
@interface BNCommentActionBarView : UIView
@property (nonatomic, strong, readonly) BNCommentBadge *upLikedBadge;
@property (nonatomic, assign, readonly) BOOL twoLineLayout;
@property (nonatomic, copy, nullable) void (^likeHandler)(void);
@property (nonatomic, copy, nullable) void (^hateHandler)(void);
@property (nonatomic, copy, nullable) void (^shareHandler)(UIView *sourceView);
@property (nonatomic, copy, nullable) void (^replyHandler)(void);
+ (CGFloat)measureMetaWidth:(nullable NSString *)metaText;
+ (CGFloat)actionsWidthForComment:(nullable BNComment *)comment;
+ (BOOL)usesTwoLineLayoutForComment:(nullable BNComment *)comment
                          metaWidth:(CGFloat)metaWidth
                              width:(CGFloat)width;
+ (BOOL)usesTwoLineLayoutForComment:(nullable BNComment *)comment
                           metaText:(nullable NSString *)metaText
                              width:(CGFloat)width;
+ (CGFloat)heightForComment:(nullable BNComment *)comment;
+ (CGFloat)heightForComment:(nullable BNComment *)comment width:(CGFloat)width;
+ (CGFloat)heightForComment:(nullable BNComment *)comment
                  metaWidth:(CGFloat)metaWidth
                      width:(CGFloat)width;
- (void)configureWithComment:(nullable BNComment *)comment;
- (void)configureWithComment:(nullable BNComment *)comment
                       width:(CGFloat)width
                   metaWidth:(CGFloat)metaWidth;
- (void)applyTheme;
@end

@interface BNCommentCell : UITableViewCell
@property (nonatomic, strong, readonly) UIButton *authorHeaderButton;
@property (nonatomic, strong, readonly) UIButton *expandButton;
@property (nonatomic, strong, readonly) BNCommentActionBarView *actionBar;
@property (nonatomic, strong, nullable) UIColor *surfaceBackgroundColor;
@property (nonatomic, assign) BOOL highlightWashActive;
@property (nonatomic, copy, nullable) void (^openRepliesHandler)(BNComment *comment);
@property (nonatomic, copy, nullable) void (^openReplyTargetHandler)(BNComment *comment, BNComment *targetReply);
@property (nonatomic, copy, nullable) void (^likeHandler)(BNComment *comment);
@property (nonatomic, copy, nullable) void (^hateHandler)(BNComment *comment);
@property (nonatomic, copy, nullable) void (^shareHandler)(BNComment *comment, UIView *sourceView);
@property (nonatomic, copy, nullable) void (^replyHandler)(BNComment *comment);
@property (nonatomic, copy, nullable) void (^toggleExpandHandler)(BNComment *comment);
@property (nonatomic, copy, nullable) void (^openImageHandler)(BNComment *comment, NSInteger index);
@property (nonatomic, copy, nullable) void (^openURLHandler)(NSURL *url);
@property (nonatomic, copy, nullable) void (^openUserSpaceHandler)(BNComment *comment);
- (void)handlePreviewTapAtPointInBox:(CGPoint)pt;
+ (CGFloat)heightForComment:(BNComment *)comment width:(CGFloat)width showsPreview:(BOOL)showsPreview;
+ (CGFloat)heightForComment:(BNComment *)comment
                      width:(CGFloat)width
               showsPreview:(BOOL)showsPreview
                   expanded:(BOOL)expanded;
+ (void)precomputeLayoutForComments:(NSArray<BNComment *> *)comments
                         startIndex:(NSUInteger)startIndex
                              width:(CGFloat)width
                       showsPreview:(BOOL)showsPreview
                         completion:(nullable void (^)(void))completion;
- (void)configureWithComment:(BNComment *)comment
                       width:(CGFloat)width
                showsPreview:(BOOL)showsPreview;
- (void)configureWithComment:(BNComment *)comment
                       width:(CGFloat)width
                showsPreview:(BOOL)showsPreview
                    expanded:(BOOL)expanded;
- (CGRect)imageRectAtIndex:(NSInteger)index inView:(nullable UIView *)targetView;
- (void)applyTheme;
+ (void)presentShareMenuForComment:(BNComment *)comment
                               oid:(long long)oid
                         replyType:(NSInteger)replyType
                fromViewController:(UIViewController *)viewController
                        sourceView:(nullable UIView *)sourceView;
+ (void)presentShareMenuForComment:(BNComment *)comment
                               oid:(long long)oid
                         replyType:(NSInteger)replyType
                fromViewController:(UIViewController *)viewController
                        sourceView:(nullable UIView *)sourceView
                     deleteHandler:(nullable void (^)(BNComment *comment, NSInteger ownerSlot))deleteHandler;
@end

@interface BNCommentSkeletonCell : UITableViewCell
- (void)applyTheme;
@end

NS_ASSUME_NONNULL_END
