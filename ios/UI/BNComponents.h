#import <UIKit/UIKit.h>
#import "BNTheme.h"

NS_ASSUME_NONNULL_BEGIN

/// 44x44 icon-only control with a single visual language.
@interface BNIconButton : UIButton
- (instancetype)initWithIcon:(NSString *)icon size:(NSInteger)size;
@property (nonatomic, copy) NSString *iconName;
@property (nonatomic, assign) NSInteger iconSize;
- (void)applyTheme;
@end

/// Small label with a translucent dark capsule used for video duration.
@interface BNBadgeLabel : UILabel
- (void)applyTheme;
@end

/// Page title plus optional trailing detail. Pages do not build their own
/// title typography.
@interface BNPageHeaderView : UIView
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *detail;
/// Optional back control for pages that are pushed while the system navigation
/// bar stays hidden. Nil hides the control and keeps the title at the edge.
@property (nonatomic, copy, nullable) void (^backHandler)(void);
- (void)setTrailingView:(UIView *)view;
- (void)applyTheme;
@end

/// Pushed-page header: back control, title, optional detail. Uses the same
/// tokens as the root page headers so pushed pages do not grow their own style.
@interface BNSubpageHeaderView : UIView
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *detail;
@property (nonatomic, copy, nullable) void (^backHandler)(void);
- (void)setTrailingView:(nullable UIView *)view;
- (void)applyTheme;
@end

/// Soft-tinted rounded-square icon badge used across grouped lists (settings, folders).
@interface BNIconBadgeView : UIView
- (instancetype)initWithIcon:(NSString *)icon iconSize:(NSInteger)iconSize badgeSide:(CGFloat)badgeSide;
@property (nonatomic, copy) NSString *iconName;
@property (nonatomic, assign) BOOL highlightedStyle;
- (void)applyTheme;
@end

/// Horizontal capsule filter strip (`全部`, `视频`, etc.) shared across feed/history/later.
@interface BNFilterPillBar : UIView
- (instancetype)initWithTitles:(NSArray<NSString *> *)titles;
@property (nonatomic, assign) NSInteger selectedIndex;
@property (nonatomic, copy, nullable) void (^selectionHandler)(NSInteger index);
- (void)setTitles:(NSArray<NSString *> *)titles;
- (void)applyTheme;
@end

@class BNVideo;

/// Horizontal video row card shared across History, Watch Later, and Favorites.
@interface BNVideoRowCell : UITableViewCell
@property (nonatomic, copy, nullable) void (^primaryActionHandler)(void);
@property (nonatomic, copy, nullable) void (^removeHandler)(void);
- (void)configureWithVideo:(BNVideo *)video
                      meta:(NSString *)meta
              trailingText:(nullable NSString *)trailingText
           primaryActionTitle:(nullable NSString *)primaryActionTitle;
- (void)configureProgressSeconds:(NSInteger)progress
                        duration:(NSInteger)duration
                       completed:(BOOL)completed
                            show:(BOOL)show;
- (void)applyTheme;
@end

/// Apply unified surface card appearance (`Surface` background, `CardBorder` hairline, radius).
FOUNDATION_EXPORT void BNStyleSurfaceCard(UIView *view, BNRadius radius);
/// Apply unified circular avatar border ring so dark avatars stay legible against dark surfaces.
FOUNDATION_EXPORT void BNStyleAvatarRing(UIView *avatarView);

typedef NS_ENUM(NSInteger, BNStateKind) {
    BNStateKindEmpty = 0,
    BNStateKindError,
};

@interface BNStateView : UIView
@property (nonatomic, copy, nullable) void (^retryHandler)(void);
- (void)configureKind:(BNStateKind)kind
                title:(NSString *)title
              message:(NSString *)message
           retryTitle:(nullable NSString *)retryTitle;
- (void)applyTheme;
@end

typedef NS_ENUM(NSInteger, BNLoadMoreFooterState) {
    BNLoadMoreFooterStateIdle = 0,
    BNLoadMoreFooterStateLoading,
    BNLoadMoreFooterStateRetry,
    BNLoadMoreFooterStateEnd,
};

/// Shared end-of-list / pagination footer.
@interface BNLoadMoreFooter : UICollectionReusableView
@property (nonatomic, copy, nullable) void (^retryHandler)(void);
- (void)setState:(BNLoadMoreFooterState)state;
- (void)applyTheme;
@end

/// Positions or hides a UITableView footer without resetting its origin over rows.
FOUNDATION_EXPORT void BNUpdateTableFooter(UITableView *tableView, UIView *footer, BOOL visible);

/// One transient message at a time; never blocks touches and never presents
/// technical language.
FOUNDATION_EXPORT void BNShowToast(NSString *message, BOOL isError);
FOUNDATION_EXPORT void BNShowToastInView(UIView *host, NSString *message, BOOL isError);

NS_ASSUME_NONNULL_END
