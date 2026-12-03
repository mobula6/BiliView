#import <UIKit/UIKit.h>
#import "BNCommentModels.h"
#import "BNModels.h"
#import "BNPanelNavigationController.h"

NS_ASSUME_NONNULL_BEGIN

@class BNSearchViewController;
@class BNUserSpaceViewController;
@class BNCommentsViewController;

/// Optional Section 0 body datasource so continuous detail screens (such as
/// Dynamic / Article detail) can virtualize post/article blocks inside the
/// same 120Hz `UITableView` directly above Section 1 comments.
@protocol BNCommentsBodySectionDataSource <NSObject>
- (NSInteger)numberOfBodyRowsInCommentsController:(BNCommentsViewController *)controller;
- (CGFloat)commentsController:(BNCommentsViewController *)controller
      heightForBodyRowAtIndex:(NSInteger)row
                        width:(CGFloat)width;
- (UITableViewCell *)commentsController:(BNCommentsViewController *)controller
                   cellForBodyRowAtIndex:(NSInteger)row
                               tableView:(UITableView *)tableView;
@optional
- (void)commentsController:(BNCommentsViewController *)controller
       willDisplayBodyRowAtIndex:(NSInteger)row;
- (void)commentsController:(BNCommentsViewController *)controller
    didEndDisplayingBodyRowAtIndex:(NSInteger)row;
- (void)commentsControllerDidScroll:(BNCommentsViewController *)controller;
@end

/// Right-column comment panel on the video detail page (or continuous dynamic detail page).
/// When hosted inside a `BNPanelNavigationController`, reply threads, search,
/// inline spaces, and inline videos push cleanly onto the panel stack while
/// preserving this controller's scroll offset, sort mode, and expanded state.
@interface BNCommentsViewController : UIViewController <BNPanelContentController>
@property (nonatomic, weak, nullable) id<BNCommentsBodySectionDataSource> bodySectionDataSource;
@property (nonatomic, assign) BOOL hideStandaloneTopBar;
@property (nonatomic, assign) BOOL autoHideComposerUntilCommentsVisible;
@property (nonatomic, assign) long long suppressAuthorSpaceMid;
@property (nonatomic, copy, nullable) void (^openRepliesHandler)(BNComment *comment);
@property (nonatomic, copy, nullable) void (^loginHandler)(void);
@property (nonatomic, copy, nullable) void (^openUserSpaceHandler)(long long mid, NSString *uname, NSString * _Nullable avatar);
@property (nonatomic, copy, nullable) void (^openVideoHandler)(BNVideo *video);
@property (nonatomic, copy, nullable) void (^totalChangedHandler)(long long total);
@property (nonatomic, copy, nullable) void (^composerModalStateChangedHandler)(BOOL active);
@property (nonatomic, copy, nullable) void (^externalOpenSearchHandler)(NSString *keyword);
@property (nonatomic, copy, nullable) void (^willPresentInlineVideoHandler)(void);
@property (nonatomic, copy, nullable) void (^didDismissAllInlineVideosHandler)(void);
@property (nonatomic, copy, nullable) void (^inlineSpaceFullscreenHandler)(BNUserSpaceViewController *space, BOOL wantsFullscreen);
@property (nonatomic, copy, nullable) void (^inlineSpaceVideoInFullscreenHandler)(BNVideo *video);
@property (nonatomic, readonly) BOOL isUserDraggingTable;
- (void)registerBodyCellClass:(Class)cellClass forReuseIdentifier:(NSString *)identifier;
- (void)reloadBodySection;
- (void)reloadBodySectionWithHeightDeltaIfAboveViewport:(CGFloat)delta anchorRow:(NSInteger)row;
- (void)scrollToCommentsSectionAnimated:(BOOL)animated;
- (void)revealComposerForInputAnimated:(BOOL)animated;
- (void)configureWithOid:(long long)oid upperMid:(long long)upperMid totalHint:(long long)total;
- (void)configureWithOid:(long long)oid
               replyType:(NSInteger)replyType
                upperMid:(long long)upperMid
               totalHint:(long long)total;
- (void)loadIfNeeded;
- (void)accountDidChange;
/// Dismisses the active comment/reply keyboard, emoji picker, and dimming scrim.
- (void)dismissActiveComposer;
/// Show the reply thread for one root comment. Pushes onto `bn_panelNavigationController`
/// when present, or falls back to the embedded thread overlay otherwise.
@property (nonatomic, readonly) BOOL showingThread;
@property (nonatomic, readonly) BOOL showingInlineImage;
@property (nonatomic, readonly) BOOL showingInlineSearch;
@property (nonatomic, readonly) BOOL showingInlineVideo;
@property (nonatomic, readonly) BOOL showingInlineFullscreen;
@property (nonatomic, readonly) NSUInteger inlineStackCount;
- (void)showRepliesForComment:(BNComment *)comment;
- (void)showRepliesForComment:(BNComment *)comment targetReply:(nullable BNComment *)targetReply;
- (void)closeReplyThreadAnimated:(BOOL)animated;
- (void)showInlineSearchWithKeyword:(NSString *)keyword;
- (void)closeInlineSearchAnimated:(BOOL)animated;
- (void)pushInlineUserSpaceWithMid:(long long)mid name:(nullable NSString *)name avatar:(nullable NSString *)avatar;
- (void)detachInlineViewControllerForFullscreen:(UIViewController *)vc;
- (void)reattachInlineViewController:(UIViewController *)vc;
- (void)popTopInlineViewControllerAnimated:(BOOL)animated;
- (void)closeAllInlineViewControllersAnimated:(BOOL)animated;
- (BOOL)canAcceptExternalInlineDismissPan;
- (void)pauseAllInlineVideos;
- (BOOL)handleEscapeKeyInInlineStack;
- (void)beginInlineSearchInteractiveDismiss;
- (void)updateInlineSearchInteractiveDismissTranslationX:(CGFloat)translationX;
- (void)finishInlineSearchInteractiveDismissTranslationX:(CGFloat)translationX
                                               velocityX:(CGFloat)velocityX
                                               cancelled:(BOOL)cancelled;
- (void)openCommentURL:(NSURL *)url;
- (void)applyTheme;
- (CGFloat)scrollOffset;
#if BN_AUTOMATION
- (nullable BNSearchViewController *)qaInlineSearchController;
- (nullable UIViewController *)qaTopInlineViewController;
- (NSUInteger)qaInlineStackCount;
- (void)qaPushInlineUserSpaceMid:(long long)mid name:(nullable NSString *)name;
- (nullable BNComment *)qaFirstComment;
- (void)qaOpenURLThroughThread:(NSURL *)url;
- (nullable UITableView *)qaTableView;
- (nullable UIView *)qaComposerView;
- (BOOL)qaComposerVisible;
- (NSInteger)qaBodyRowCount;
#endif
@end

NS_ASSUME_NONNULL_END
