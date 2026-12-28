#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const BNThemeDidChangeNotification;

typedef NS_ENUM(NSInteger, BNColorRole) {
    BNColorRoleBackground = 0,
    BNColorRoleBackgroundElevated,
    BNColorRoleSurface,
    BNColorRoleTextPrimary,
    BNColorRoleTextSecondary,
    BNColorRoleTextTertiary,
    BNColorRoleSeparator,
    BNColorRoleAccent,
    BNColorRoleAccentText,
    BNColorRoleAccentSoft,
    BNColorRoleOnAccent,
    BNColorRoleSkeleton,
    BNColorRoleControlFill,
    BNColorRoleOverlay,
    BNColorRoleDanger,
    BNColorRoleSuccess,
    BNColorRoleMediaScrim,
    BNColorRoleOnMedia,
    BNColorRoleCardBorder,
    BNColorRoleReplyAuthor,
    BNColorRoleReplyBox,
    BNColorRoleCoinGold,
    BNColorRoleCoinGoldDeep,
    BNColorRoleMascot22Primary,
    BNColorRoleMascot22Accent,
    BNColorRoleMascot33Primary,
    BNColorRoleMascot33Accent,
    BNColorRoleMascotSkin,
    BNColorRoleMascotBlush,
    BNColorRoleRank1,
    BNColorRoleRank2,
    BNColorRoleRank3,
    BNColorRoleVipPink,
    BNColorRoleReplyLink,
    BNColorRoleCoinWoodLight,
    BNColorRoleCoinWoodDark,
    BNColorRoleCoinSilver,
    BNColorRoleCoinSilverEdge,
    BNColorRoleMascot22Hair,
    BNColorRoleMascot22RedTop,
    BNColorRoleMascot22Overalls,
    BNColorRoleMascot22Vest,
    BNColorRoleMascot22Skirt,
    BNColorRoleRcmdBadgeBg,
    BNColorRoleRcmdBadgeText,
    BNColorRolePopularBadgeFill,
    BNColorRoleCoverStatScrim,
    BNColorRoleCoverStatForeground,
    BNColorRoleCoverStatShadow,
    BNColorRoleDockGlassTint,
    BNColorRoleDockGlassBorder,
    BNColorRoleSurfaceTranslucent,
    BNColorRoleBackgroundVeil,
    BNColorRoleDockLiquidLensFill,
    BNColorRoleDockLiquidLensBorder,
    BNColorRoleCommentAux,
    BNColorRolePlayerMenuScrim,
    BNColorRolePlayerMenuScrimOpaque,
    BNColorRolePlayerMenuBorder,
    BNColorRolePlayerMenuText,
    BNColorRolePlayerMenuMutedText,
    BNColorRolePlayerMenuSelectedBg,
    BNColorRolePlayerMenuSelectedText,
};

typedef NS_ENUM(NSInteger, BNTextRole) {
    BNTextRolePageTitle = 0,
    BNTextRoleSectionTitle,
    BNTextRoleCardTitle,
    BNTextRoleBody,
    BNTextRoleMeta,
    BNTextRoleMicro,
    BNTextRoleDockLabel,
    BNTextRoleButton,
    BNTextRoleStatistic,
    BNTextRoleCommentBody,
    BNTextRoleCommentMeta,
    BNTextRoleCommentPreview,
    BNTextRoleCommentName,
    BNTextRoleCommentTime,
    BNTextRoleBadge,
    BNTextRoleDetailTitle,
    BNTextRoleDetailAuthor,
    BNTextRoleDetailMeta,
    BNTextRoleRelatedTitle,
    BNTextRoleCommentHeading,
    BNTextRoleCommentTab,
    BNTextRoleCommentTabActive,
    BNTextRoleCommentInput,
    BNTextRoleSettingTitle,
    BNTextRolePlayerMenu,
    BNTextRolePlayerTitle,
    BNTextRolePlayerControl,
    BNTextRolePlayerControlCompact,
};

typedef NS_ENUM(NSInteger, BNIconSize) {
    BNIconSizeMicro = 12,
    BNIconSizeSmall = 16,
    BNIconSizeMedium = 18,
    BNIconSizeRegular = 20,
    BNIconSizeLarge = 24,
};

typedef NS_ENUM(NSInteger, BNSpace) {
    BNSpace2 = 2,
    BNSpace4 = 4,
    BNSpace8 = 8,
    BNSpace12 = 12,
    BNSpace16 = 16,
    BNSpace20 = 20,
    BNSpace24 = 24,
    BNSpace32 = 32,
};

typedef NS_ENUM(NSInteger, BNRadius) {
    BNRadiusControl = 8,
    BNRadiusBadge = 6,
    BNRadiusCover = 10,
    BNRadiusSurface = 12,
    BNRadiusPanel = 16,
    BNRadiusDock = 25,
    BNRadiusMicro = 4,
    BNRadiusChip = 3,
};

FOUNDATION_EXPORT const CGFloat BNLayoutEdgeWide;
FOUNDATION_EXPORT const CGFloat BNLayoutEdgeCompact;
FOUNDATION_EXPORT const CGFloat BNLayoutPanelInset;
FOUNDATION_EXPORT const CGFloat BNLayoutGridGap;
FOUNDATION_EXPORT const CGFloat BNLayoutGridLineGap;
FOUNDATION_EXPORT const CGFloat BNTouchTargetMin;

FOUNDATION_EXPORT const NSTimeInterval BNMotionPress;
FOUNDATION_EXPORT const NSTimeInterval BNMotionRelease;
FOUNDATION_EXPORT const NSTimeInterval BNMotionFade;
FOUNDATION_EXPORT const NSTimeInterval BNMotionPanel;
FOUNDATION_EXPORT const NSTimeInterval BNMotionPage;
FOUNDATION_EXPORT const NSTimeInterval BNMotionFullscreen;
FOUNDATION_EXPORT const CGFloat BNMotionSpringDamping;
FOUNDATION_EXPORT const CGFloat BNMotionParallaxRatio;

/// Semantic tokens. There is one palette for the whole app; pages never own
/// their own colors, fonts or radii.
@interface BNTheme : NSObject

@property (nonatomic, readonly, getter=isDark) BOOL dark;
@property (nonatomic, readonly) BOOL reduceMotion;

+ (instancetype)sharedTheme;
- (void)setDark:(BOOL)dark notify:(BOOL)notify;
- (void)toggle;

- (UIColor *)color:(BNColorRole)role;
- (UIColor *)color:(BNColorRole)role forDark:(BOOL)dark;
- (UIColor *)commentLevelBackgroundColorForLevel:(NSInteger)level isSenior:(BOOL)isSenior;
- (UIColor *)commentLevelForegroundColorForLevel:(NSInteger)level isSenior:(BOOL)isSenior;
- (UIImage *)commentLevelBadgeImageForLevel:(NSInteger)level isSenior:(BOOL)isSenior;
- (UIImage *)commentUpBadgeImage;
- (UIImage *)commentTopBadgeImage;
- (UIImage *)vipAvatarBadgeImage;
- (UIImage *)vipAvatarBadgeImageForDark:(BOOL)dark;
- (UIImage *)smallVipAvatarBadgeImage;
- (UIImage *)coverScrimImage;
- (UIKeyboardAppearance)keyboardAppearance;
- (UIFont *)font:(BNTextRole)role;
- (UIFont *)monospacedFont:(BNTextRole)role;
- (CGFloat)lineHeight:(BNTextRole)role;
- (CGFloat)lineSpacing:(BNTextRole)role;
/// Danmaku uses a user-scaled size on top of the media chrome; the family and
/// weight still come from the design system.
- (UIFont *)danmakuFontOfSize:(CGFloat)size;
- (CGFloat)radius:(BNRadius)radius;

/// Load a Tabler PNG from the app bundle as a tintable image.
- (nullable UIImage *)iconNamed:(NSString *)name size:(NSInteger)size filled:(BOOL)filled;

@end

static inline CGFloat BNS(CGFloat value) {
    return value;
}

/// Human-readable counts used by cards and metadata.
FOUNDATION_EXPORT NSString *BNFormatCount(long long count);
/// mm:ss or h:mm:ss.
FOUNDATION_EXPORT NSString *BNFormatDuration(long long seconds);
/// yyyy-MM-dd from unix timestamp; empty when the timestamp is zero.
FOUNDATION_EXPORT NSString *BNFormatDate(long long unixSeconds);
/// yyyy-MM-dd HH:mm from unix timestamp; empty when the timestamp is zero.
FOUNDATION_EXPORT NSString *BNFormatDateTime(long long unixSeconds);
/// yyyy年M月d日 HH:mm from unix timestamp (year always shown).
FOUNDATION_EXPORT NSString *BNFormatVideoDateTime(long long unixSeconds);
/// Concise comment date: "刚刚", "X分钟前", "X小时前", "M月d日", or "yyyy年M月d日".
FOUNDATION_EXPORT NSString *BNFormatCommentDate(long long unixSeconds);
/// Concise relative publish time ("刚刚", "50分钟前", "1小时前", "昨天", "2天前", "M月d日").
FOUNDATION_EXPORT NSString *BNFormatPublishTime(long long unixSeconds, NSString * _Nullable fallbackText);

NS_ASSUME_NONNULL_END
