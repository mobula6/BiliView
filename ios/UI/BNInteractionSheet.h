#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface BNSheetRow : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, assign) BOOL selected;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) long long identifier;
+ (instancetype)rowWithTitle:(NSString *)title
                    subtitle:(nullable NSString *)subtitle
                  identifier:(long long)identifier
                    selected:(BOOL)selected
                     enabled:(BOOL)enabled;
@end

typedef NS_ENUM(NSInteger, BNSheetMode) {
    BNSheetModeSingle = 0,
    BNSheetModeMultiple,
    BNSheetModeImmediate,
    BNSheetModeCoin,
};

/// Compact overlay sheet used for coin, favorite and share. It is not a
/// navigation level: the video detail stays behind it and keeps playing.
@interface BNInteractionSheet : UIView
@property (nonatomic, copy, nullable) void (^confirmHandler)(NSArray<NSNumber *> *selectedRows);
@property (nonatomic, copy, nullable) void (^coinConfirmHandler)(NSInteger coinCount, BOOL alsoLike);
@property (nonatomic, copy, nullable) void (^rowHandler)(NSInteger rowIndex);
@property (nonatomic, copy, nullable) void (^dismissHandler)(void);
/// Initial & current state of the "同时点赞内容" toggle in BNSheetModeCoin (default YES).
@property (nonatomic, assign) BOOL coinLikeSelected;
/// Account coin balance shown in the coin drawer; negative reads from BNAccountSession.
@property (nonatomic, assign) double coinBalance;
- (instancetype)initWithTitle:(NSString *)title
                      message:(nullable NSString *)message
                         rows:(NSArray<BNSheetRow *> *)rows
                         mode:(BNSheetMode)mode
                 confirmTitle:(nullable NSString *)confirmTitle;
- (void)showInView:(UIView *)host;
/// Landscape drawer slides over the right-hand pane aligned to drawerAnchorView
/// (e.g. commentsCard) in any sheet mode, automatically falling back to a centered
/// bottom sheet in portrait/compact widths. Without drawerAnchorView, standard modes
/// present as a centered compact dialog.
- (void)showInView:(UIView *)host drawerAnchorView:(nullable UIView *)drawerAnchorView;
- (void)dismiss;
- (void)applyTheme;
/// Test/preview helper to inspect Stage 1 / Stage 2 coin outfits without mutating server state.
- (void)selectCoinOptionAtIndex:(NSInteger)index armed:(BOOL)armed;
#if BN_AUTOMATION
- (void)applyCoinDragPreviewProgress:(CGFloat)progress;
#endif
@end

NS_ASSUME_NONNULL_END
