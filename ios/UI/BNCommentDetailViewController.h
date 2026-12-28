#import <UIKit/UIKit.h>
#import "BNCommentModels.h"
#import "BNPanelNavigationController.h"

NS_ASSUME_NONNULL_BEGIN

/// Reply thread. It can be pushed (legacy deep link) or embedded inside a
/// `BNPanelNavigationController` side panel; returns through `bn_panelNavigationController`,
/// `inlineBackHandler`, or `navigationController` without disturbing playback state.
@interface BNCommentDetailViewController : UIViewController <BNPanelContentController>
@property (nonatomic, copy, nullable) void (^inlineBackHandler)(void);
@property (nonatomic, copy, nullable) void (^composerModalStateChangedHandler)(BOOL active);
@property (nonatomic, copy, nullable) void (^openUserSpaceHandler)(long long mid, NSString *uname, NSString * _Nullable avatar);
@property (nonatomic, copy, nullable) void (^openSearchKeywordHandler)(NSString *keyword);
@property (nonatomic, copy, nullable) void (^rootCommentDeletedHandler)(long long rpid);
@property (nonatomic, copy, nullable) void (^subReplyDeletedHandler)(long long rootRpid, long long replyRpid);
@property (nonatomic, assign) BOOL inlineMode;
@property (nonatomic, strong, nullable) BNComment *targetReply;
- (instancetype)initWithComment:(BNComment *)comment
                            oid:(long long)oid
                       upperMid:(long long)upperMid;
- (instancetype)initWithComment:(BNComment *)comment
                            oid:(long long)oid
                      replyType:(NSInteger)replyType
                       upperMid:(long long)upperMid;
- (void)applyTheme;
- (void)dismissActiveComposer;
/// Development-only: show the composer using the same code path as tapping
/// 回复, without sending anything.
- (void)autotestOpenComposerWithText:(NSString *)text;
#if BN_AUTOMATION
- (void)qaOpenURL:(NSURL *)url;
#endif
@end

NS_ASSUME_NONNULL_END
