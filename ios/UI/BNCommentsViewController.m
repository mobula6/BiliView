#import "BNCommentsViewController.h"
#import <QuartzCore/QuartzCore.h>
#import "BNTheme.h"
#import "BNComponents.h"
#import "BNBiliClient.h"
#import "BNCommentCell.h"
#import "BNCommentText.h"
#import "BNCommentTextView.h"
#import "BNCore.h"
#import "BNAccountSession.h"
#import "BNTrace.h"
#import "BNCommentComposerView.h"
#import "BNCommentAccountPopoverView.h"
#import "BNLoginViewController.h"
#import "BNEmojiPickerView.h"
#import "BNAutomation.h"
#import "BNCommentDetailViewController.h"
#import "BNImageViewerViewController.h"
#import "BNLinkRouter.h"
#import "BNNavigationController.h"
#import "BNUserSpaceViewController.h"
#import "BNSearchViewController.h"
#import "BNVideoDetailViewController.h"

#if BN_AUTOMATION
@interface BNCommentDetailHeaderView : UIView
- (void)configureWithComment:(BNComment *)comment total:(long long)total width:(CGFloat)width expanded:(BOOL)expanded;
@end
#endif

@interface BNCommentsSectionHeaderView : UIView
@property (nonatomic, copy, nullable) void (^hotTappedHandler)(void);
@property (nonatomic, copy, nullable) void (^latestTappedHandler)(void);
- (void)configureWithTotal:(long long)total sortMode:(NSInteger)mode backgroundColor:(UIColor *)backgroundColor;
- (void)applyTheme;
@end

@implementation BNCommentsSectionHeaderView {
    UIView *_topDivider;
    UIView *_bottomDivider;
    UILabel *_titleLabel;
    UILabel *_countLabel;
    UIButton *_hotButton;
    UIButton *_latestButton;
    UIView *_sortUnderline;
    NSInteger _mode;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _mode = 3;
    self.opaque = YES;

    _topDivider = [UIView new];
    [self addSubview:_topDivider];

    _bottomDivider = [UIView new];
    [self addSubview:_bottomDivider];

    _titleLabel = [UILabel new];
    _titleLabel.text = @"评论";
    [self addSubview:_titleLabel];

    _countLabel = [UILabel new];
    [self addSubview:_countLabel];

    _hotButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _hotButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    [_hotButton setTitle:@"最热" forState:UIControlStateNormal];
    [_hotButton addTarget:self action:@selector(hotTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_hotButton];

    _latestButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _latestButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    [_latestButton setTitle:@"最新" forState:UIControlStateNormal];
    [_latestButton addTarget:self action:@selector(latestTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_latestButton];

    _sortUnderline = [UIView new];
    [self addSubview:_sortUnderline];

    [self applyTheme];
    return self;
}

- (void)hotTapped {
    if (self.hotTappedHandler) self.hotTappedHandler();
}

- (void)latestTapped {
    if (self.latestTappedHandler) self.latestTappedHandler();
}

- (void)configureWithTotal:(long long)total sortMode:(NSInteger)mode backgroundColor:(UIColor *)backgroundColor {
    _mode = mode;
    if (backgroundColor) {
        self.backgroundColor = backgroundColor;
    }
    _countLabel.text = total > 0 ? BNFormatCount(total) : @"";
    [self updateSortAppearance];
    [self setNeedsLayout];
}

- (void)updateSortAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    _hotButton.titleLabel.font = [theme font:(_mode == 3 ? BNTextRoleCommentTabActive : BNTextRoleCommentTab)];
    _latestButton.titleLabel.font = [theme font:(_mode == 2 ? BNTextRoleCommentTabActive : BNTextRoleCommentTab)];
    [_hotButton setTitleColor:_mode == 3 ? [theme color:BNColorRoleTextPrimary] : [theme color:BNColorRoleTextTertiary] forState:UIControlStateNormal];
    [_latestButton setTitleColor:_mode == 2 ? [theme color:BNColorRoleTextPrimary] : [theme color:BNColorRoleTextTertiary] forState:UIControlStateNormal];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    if (!self.backgroundColor || [self.backgroundColor isEqual:UIColor.clearColor]) {
        self.backgroundColor = [theme color:BNColorRoleBackground];
    }
    _topDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    _bottomDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    _titleLabel.font = [theme font:BNTextRoleCommentHeading];
    _titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    _countLabel.font = [theme font:BNTextRoleDetailMeta];
    _countLabel.textColor = [theme color:BNColorRoleTextTertiary];
    _hotButton.titleLabel.font = [theme font:(_mode == 3 ? BNTextRoleCommentTabActive : BNTextRoleCommentTab)];
    _latestButton.titleLabel.font = [theme font:(_mode == 2 ? BNTextRoleCommentTabActive : BNTextRoleCommentTab)];
    _sortUnderline.backgroundColor = [theme color:BNColorRoleAccent];
    [self updateSortAppearance];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 0.0 || h <= 0.0) return;
    CGFloat px = 1.0 / [UIScreen mainScreen].scale;
    CGFloat inset = 18.0;
    _topDivider.frame = CGRectMake(0.0, 0.0, w, px);
    _bottomDivider.frame = CGRectMake(0.0, h - px, w, px);

    CGFloat btnW = BNTouchTargetMin;
    CGFloat btnH = BNTouchTargetMin;
    CGFloat btnY = floor((h - btnH) * 0.5);
    _latestButton.frame = CGRectMake(w - inset - btnW, btnY, btnW, btnH);
    _hotButton.frame = CGRectMake(CGRectGetMinX(_latestButton.frame) - 4.0 - btnW, btnY, btnW, btnH);

    CGFloat titleW = [_titleLabel sizeThatFits:CGSizeMake(120.0, h)].width;
    _titleLabel.frame = CGRectMake(inset, floor((h - 32.0) * 0.5), titleW, 32.0);
    CGFloat countX = CGRectGetMaxX(_titleLabel.frame) + 8.0;
    CGFloat maxCountW = MAX(0.0, CGRectGetMinX(_hotButton.frame) - 8.0 - countX);
    _countLabel.frame = CGRectMake(countX, floor((h - 18.0) * 0.5), maxCountW, 18.0);

    UIButton *selected = _mode == 2 ? _latestButton : _hotButton;
    [selected layoutIfNeeded];
    CGRect titleFrame = selected.titleLabel.text.length
        ? [selected.titleLabel convertRect:selected.titleLabel.bounds toView:self]
        : selected.frame;
    CGFloat underlineW = 18.0;
    CGFloat underlineH = 3.0;
    _sortUnderline.layer.cornerRadius = underlineH * 0.5;
    _sortUnderline.frame = CGRectMake(CGRectGetMidX(titleFrame) - underlineW * 0.5,
                                      h - underlineH - 1.0,
                                      underlineW,
                                      underlineH);
}

@end

typedef NS_ENUM(NSInteger, BNCommentFooterKind) {
    BNCommentFooterKindHidden = 0,
    BNCommentFooterKindLoading,
    BNCommentFooterKindEnd,
    BNCommentFooterKindRetry,
    BNCommentFooterKindEmpty,
    BNCommentFooterKindLimited,
};

@interface BNCommentPanelFooter : UIView
@property (nonatomic, copy, nullable) void (^retryHandler)(void);
@property (nonatomic, copy, nullable) void (^loginHandler)(void);
@property (nonatomic, assign) BNCommentFooterKind kind;
- (void)configureKind:(BNCommentFooterKind)kind text:(NSString *)text;
- (void)applyTheme;
@end

@implementation BNCommentPanelFooter {
    UIActivityIndicatorView *_spinner;
    UILabel *_label;
    UIButton *_action;
}
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    _spinner.hidesWhenStopped = YES;
    [self addSubview:_spinner];
    _label = [UILabel new];
    _label.textAlignment = NSTextAlignmentCenter;
    _label.numberOfLines = 2;
    [self addSubview:_label];
    _action = [UIButton buttonWithType:UIButtonTypeSystem];
    _action.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleButton];
    [_action addTarget:self action:@selector(actionTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_action];
    [self applyTheme];
    return self;
}
- (void)configureKind:(BNCommentFooterKind)kind text:(NSString *)text {
    _kind = kind;
    _label.text = text;
    BOOL action = kind == BNCommentFooterKindRetry || kind == BNCommentFooterKindLimited;
    _action.hidden = !action;
    [_action setTitle:kind == BNCommentFooterKindRetry ? @"重试" : @"登录" forState:UIControlStateNormal];
    if (kind == BNCommentFooterKindLoading) [_spinner startAnimating]; else [_spinner stopAnimating];
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);
    if (self.kind == BNCommentFooterKindRetry || self.kind == BNCommentFooterKindLimited) {
        _label.frame = CGRectMake(16, 18, width - 32, 20);
        _action.frame = CGRectMake((width - 88) / 2.0, 44, 88, 44);
        _spinner.frame = CGRectZero;
    } else {
        _action.frame = CGRectZero;
        _label.frame = CGRectMake(16, 0, width - 32, height);
        _spinner.frame = CGRectMake(width / 2.0 - 44, height / 2.0 - 10, 20, 20);
        _label.textAlignment = NSTextAlignmentCenter;
    }
}
- (void)actionTapped {
    if (self.kind == BNCommentFooterKindRetry && self.retryHandler) self.retryHandler();
    if (self.kind == BNCommentFooterKindLimited && self.loginHandler) self.loginHandler();
}
- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    _label.font = [theme font:BNTextRoleMeta];
    _label.textColor = [theme color:BNColorRoleTextTertiary];
    _spinner.color = [theme color:BNColorRoleTextTertiary];
    [_action setTitleColor:[theme color:BNColorRoleAccentText] forState:UIControlStateNormal];
}
@end

@interface BNCommentsViewController () <UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) UIButton *hotButton;
@property (nonatomic, strong) UIButton *latestButton;
@property (nonatomic, strong) UIView *sortUnderline;
@property (nonatomic, strong) UIView *headerDivider;
@property (nonatomic, strong) BNCommentsSectionHeaderView *sectionHeaderView;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSLayoutConstraint *tableTopConstraint;
@property (nonatomic, strong) NSLayoutConstraint *tableBottomToComposer;
@property (nonatomic, strong) NSLayoutConstraint *tableBottomToView;
@property (nonatomic, strong) NSMutableDictionary<NSString *, Class> *registeredBodyCellClasses;
@property (nonatomic, strong) BNCommentComposerView *composer;
@property (nonatomic, strong) BNEmojiPickerView *emojiPicker;
@property (nonatomic, strong) NSLayoutConstraint *pickerBottom;
@property (nonatomic, strong) NSLayoutConstraint *composerHeight;
@property (nonatomic, strong) NSLayoutConstraint *emojiHeight;
@property (nonatomic, assign) BOOL emojiOpen;
@property (nonatomic, assign) BOOL composerTucked;
@property (nonatomic, assign) BOOL composerForcedVisible;
@property (nonatomic, strong, nullable) BNComment *activeReply;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *likingRpids;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *hatingRpids;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *expandedRpids;
@property (nonatomic, assign) BOOL commentAutotestRan;
@property (nonatomic, assign) BOOL userSpaceAutotestRan;
@property (nonatomic, strong) BNCommentPanelFooter *footer;
@property (nonatomic, copy) NSArray<BNComment *> *comments;
@property (nonatomic, assign) long long oid;
@property (nonatomic, assign) NSInteger replyType;
@property (nonatomic, assign) long long upperMid;
@property (nonatomic, assign) long long total;
@property (nonatomic, assign) long long totalHint;
@property (nonatomic, assign) NSInteger mode;
@property (nonatomic, assign) BOOL didLoad;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL skeleton;
@property (nonatomic, assign) BOOL isEnd;
@property (nonatomic, assign) BOOL limited;
@property (nonatomic, assign) BOOL failed;
@property (nonatomic, copy) NSString *failureMessage;
@property (nonatomic, assign) NSInteger generation;
@property (nonatomic, strong, nullable) BNCommentDetailViewController *threadController;
@property (nonatomic, weak, nullable) BNCommentDetailViewController *pushedThreadController;
@property (nonatomic, strong, nullable) BNComment *pendingReloadThreadComment;
@property (nonatomic, strong, nullable) BNComment *threadRoot;
@property (nonatomic, assign) BOOL showingThread;
@property (nonatomic, assign) BOOL animatingThreadTransition;
@property (nonatomic, assign) CGFloat savedListOffset;
@property (nonatomic, strong, nullable) UIPanGestureRecognizer *threadPanGesture;
@property (nonatomic, strong) NSMutableArray<UIViewController *> *inlineStack;
@property (nonatomic, weak, nullable) UIViewController *detachedFullscreenInlineVC;
@property (nonatomic, assign) BOOL didNotifyInlineVideoPresent;
@property (nonatomic, assign) BOOL animatingInlineSearchTransition;
@property (nonatomic, assign) BOOL inlineSearchInteractiveDismissing;
@property (nonatomic, assign) CGFloat savedSearchListOffset;
@property (nonatomic, strong, nullable) UIPanGestureRecognizer *inlineSearchPanGesture;
@property (nonatomic, strong) UIControl *modalScrim;
@property (nonatomic, assign) BOOL composerEditing;
@property (nonatomic, assign) BOOL modalActive;
@property (nonatomic, assign) BOOL threadModalActive;
@property (nonatomic, assign) BOOL reportedModalActive;
@property (nonatomic, strong, nullable) UIColor *appliedSurfaceBg;
@property (nonatomic, assign) NSInteger selectedCommentSlot;
@property (nonatomic, weak, nullable) BNCommentAccountPopoverView *accountPopover;
#if BN_AUTOMATION
@property (nonatomic, assign) BOOL didRunScrollPerf;
@property (nonatomic, assign) BOOL didRunCommentScrollBench;
@property (nonatomic, strong, nullable) CADisplayLink *scrollPerfLink;
@property (nonatomic, assign) CFTimeInterval scrollPerfStartTs;
@property (nonatomic, assign) CFTimeInterval scrollPerfPrevTs;
@property (nonatomic, assign) CGFloat scrollPerfOriginY;
@property (nonatomic, assign) CGFloat scrollPerfTargetDistance;
@property (nonatomic, assign) CGFloat scrollPerfVelocity;
@property (nonatomic, copy, nullable) NSString *scrollPerfModeName;
@property (nonatomic, strong, nullable) NSMutableArray<NSString *> *scrollPerfPendingModes;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *scrollPerfDeltasMs;
@property (nonatomic, strong, nullable) NSMutableArray<NSNumber *> *scrollPerfWorkMs;
#endif
@end

@implementation BNCommentsViewController

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (!self) return nil;
    _replyType = 1;
    _mode = 3;
    _likingRpids = [NSMutableSet set];
    _hatingRpids = [NSMutableSet set];
    _expandedRpids = [NSMutableSet set];
    _inlineStack = [NSMutableArray array];
    _registeredBodyCellClasses = [NSMutableDictionary dictionary];
    _selectedCommentSlot = -1;
    NSString *sort = BNAutomationValue(@"BN_COMMENT_SORT");
    if ([sort isEqualToString:@"latest"]) _mode = 2;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    self.view.clipsToBounds = YES;

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.text = @"评论";
    [self.view addSubview:_titleLabel];

    _countLabel = [UILabel new];
    _countLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_countLabel];

    _hotButton = [self sortButtonWithTitle:@"最热" action:@selector(hotTapped)];
    _latestButton = [self sortButtonWithTitle:@"最新" action:@selector(latestTapped)];
    [self.view addSubview:_hotButton];
    [self.view addSubview:_latestButton];

    _sortUnderline = [UIView new];
    [self.view addSubview:_sortUnderline];

    _headerDivider = [UIView new];
    [self.view addSubview:_headerDivider];

    _sectionHeaderView = [[BNCommentsSectionHeaderView alloc] initWithFrame:CGRectMake(0.0, 0.0, 320.0, 54.0)];
    __weak typeof(self) weakHeaderSelf = self;
    _sectionHeaderView.hotTappedHandler = ^{ [weakHeaderSelf hotTapped]; };
    _sectionHeaderView.latestTappedHandler = ^{ [weakHeaderSelf latestTapped]; };

    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _tableView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableView.backgroundColor = UIColor.clearColor;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.allowsSelection = NO;
    _tableView.showsVerticalScrollIndicator = YES;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _tableView.estimatedRowHeight = 0;
    _tableView.rowHeight = 120;
    _tableView.contentInset = UIEdgeInsetsMake(0, 0, 12, 0);
    _tableView.scrollIndicatorInsets = UIEdgeInsetsMake(4.0, 0.0, 10.0, 2.0);
    [_tableView registerClass:[BNCommentCell class] forCellReuseIdentifier:@"comment"];
    [_tableView registerClass:[BNCommentSkeletonCell class] forCellReuseIdentifier:@"skeleton"];
    [self.registeredBodyCellClasses enumerateKeysAndObjectsUsingBlock:^(NSString *identifier, Class cellClass, BOOL *stop) {
        (void)stop;
        [self->_tableView registerClass:cellClass forCellReuseIdentifier:identifier];
    }];
    [self.view addSubview:_tableView];
    BNInstallHorizontalSwipeGuard(_tableView);

    _modalScrim = [UIControl new];
    _modalScrim.translatesAutoresizingMaskIntoConstraints = NO;
    _modalScrim.alpha = 0.0;
    _modalScrim.hidden = YES;
    [_modalScrim addTarget:self action:@selector(modalScrimTapped) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *scrimPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(modalScrimSwallowPan:)];
    [_modalScrim addGestureRecognizer:scrimPan];
    [self.view addSubview:_modalScrim];

    _composer = [[BNCommentComposerView alloc] initWithFrame:CGRectZero];
    _composer.translatesAutoresizingMaskIntoConstraints = NO;
    __weak typeof(self) weakComposerSelf = self;
    _composer.cancelHandler = ^{ [weakComposerSelf cancelReplyTarget]; };
    _composer.sendHandler = ^(NSString *text) { [weakComposerSelf sendMessage:text]; };
    _composer.emojiToggleHandler = ^{ [weakComposerSelf toggleEmojiPicker]; };
    _composer.accountTapHandler = ^(UIView *sourceView) {
        (void)sourceView;
        [weakComposerSelf openAccountSelectorPopover];
    };
    _composer.textFieldFocusHandler = ^{
        weakComposerSelf.composerEditing = YES;
        [weakComposerSelf evaluateAutoHideComposerAnimated:YES];
        [weakComposerSelf setEmojiDrawerOpen:NO animated:YES];
        [weakComposerSelf updateComposerModalStateAnimated:YES];
    };
    _composer.textFieldBlurHandler = ^{
        weakComposerSelf.composerEditing = NO;
        [weakComposerSelf updateComposerModalStateAnimated:YES];
        [weakComposerSelf evaluateAutoHideComposerAnimated:YES];
    };
    [self.view addSubview:_composer];

    _emojiPicker = [[BNEmojiPickerView alloc] initWithFrame:CGRectZero];
    _emojiPicker.translatesAutoresizingMaskIntoConstraints = NO;
    _emojiPicker.hidden = YES;
    _emojiPicker.selectEmoteHandler = ^(NSString *token) {
        [weakComposerSelf.composer insertTextAtCursor:token];
    };
    _emojiPicker.backspaceHandler = ^{
        [weakComposerSelf.composer deleteBackwardSmartEmote];
    };
    [self.view addSubview:_emojiPicker];

    _pickerBottom = [_emojiPicker.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    _emojiHeight = [_emojiPicker.heightAnchor constraintEqualToConstant:0];
    _composerHeight = [_composer.heightAnchor constraintEqualToConstant:_composer.preferredHeight];
    _tableTopConstraint = [_tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:(self.hideStandaloneTopBar ? 0.0 : 54.0)];
    _tableBottomToComposer = [_tableView.bottomAnchor constraintEqualToAnchor:_composer.topAnchor];
    _tableBottomToView = [_tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    _tableBottomToComposer.active = !self.autoHideComposerUntilCommentsVisible;
    _tableBottomToView.active = self.autoHideComposerUntilCommentsVisible;

    [NSLayoutConstraint activateConstraints:@[
        [_titleLabel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:18.0],
        [_titleLabel.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:11.0],
        [_titleLabel.heightAnchor constraintEqualToConstant:32.0],
        [_countLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.trailingAnchor constant:8.0],
        [_countLabel.centerYAnchor constraintEqualToAnchor:_titleLabel.centerYAnchor],
        [_countLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_hotButton.leadingAnchor constant:-8.0],
        [_latestButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-18.0],
        [_latestButton.centerYAnchor constraintEqualToAnchor:_titleLabel.centerYAnchor],
        [_latestButton.widthAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_latestButton.heightAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_hotButton.trailingAnchor constraintEqualToAnchor:_latestButton.leadingAnchor constant:-4.0],
        [_hotButton.centerYAnchor constraintEqualToAnchor:_titleLabel.centerYAnchor],
        [_hotButton.widthAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_hotButton.heightAnchor constraintEqualToConstant:BNTouchTargetMin],
        [_headerDivider.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_headerDivider.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_headerDivider.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:53.0],
        [_headerDivider.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale],
        _tableTopConstraint,
        [_tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_modalScrim.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_modalScrim.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_modalScrim.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_modalScrim.bottomAnchor constraintEqualToAnchor:_composer.topAnchor],
        [_composer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_composer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_composer.bottomAnchor constraintEqualToAnchor:_emojiPicker.topAnchor],
        _composerHeight,
        [_emojiPicker.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_emojiPicker.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        _emojiHeight,
        _pickerBottom,
    ]];
    [self resetComposerToDefault];
    [self updateHeaderChromeMode];
    [self updateComposerBottomPinning];
    [self evaluateAutoHideComposerAnimated:NO];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountSlotsChanged:) name:BNAccountSlotsDidChangeNotification object:nil];
    [self syncComposerAccountButton];
    [self applyTheme];
}

- (void)accountSlotsChanged:(NSNotification *)note {
    (void)note;
    [self syncComposerAccountButton];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.accountPopover dismissAnimated:NO];
    self.accountPopover = nil;
    [self closeInputAccessories];
#if BN_AUTOMATION
    [self.scrollPerfLink invalidate];
    self.scrollPerfLink = nil;
#endif
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [self.accountPopover dismissAnimated:NO];
    self.accountPopover = nil;
}

- (void)dealloc {
#if BN_AUTOMATION
    [self.scrollPerfLink invalidate];
    self.scrollPerfLink = nil;
#endif
    [self closeAllInlineViewControllersAnimated:NO];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UIButton *)sortButtonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [[BNTheme sharedTheme] font:BNTextRoleCommentMeta];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self loadIfNeeded];
#if BN_AUTOMATION
    if (BNAutomationFlag(@"BN_QA_COMMENT_UX")) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self) [self runCommentUXSelfTestIfNeeded];
        });
    }
#endif
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIColor *surfaceBg = [self resolvedThreadBackgroundColor];
    if (!self.appliedSurfaceBg || ![self.appliedSurfaceBg isEqual:surfaceBg]) {
        self.appliedSurfaceBg = surfaceBg;
        self.view.backgroundColor = surfaceBg;
        self.view.opaque = YES;
        self.tableView.backgroundColor = surfaceBg;
        self.tableView.opaque = YES;
        [self.sectionHeaderView configureWithTotal:self.total sortMode:self.mode backgroundColor:surfaceBg];
        for (UITableViewCell *cell in self.tableView.visibleCells) {
            if ([cell isKindOfClass:BNCommentCell.class]) {
                ((BNCommentCell *)cell).surfaceBackgroundColor = surfaceBg;
            }
        }
    }
    [self layoutSortUnderline];
    [self evaluateAutoHideComposerAnimated:NO];
}

- (void)layoutSortUnderline {
    UIButton *selected = self.mode == 2 ? self.latestButton : self.hotButton;
    if (self.hideStandaloneTopBar || !selected || self.showingThread || self.showingInlineSearch) {
        self.sortUnderline.hidden = YES;
        return;
    }
    [selected setNeedsLayout];
    [selected layoutIfNeeded];
    CGRect buttonFrame = [selected convertRect:selected.bounds toView:self.view];
    CGRect titleFrame = selected.titleLabel.text.length
        ? [selected.titleLabel convertRect:selected.titleLabel.bounds toView:self.view]
        : buttonFrame;
    CGFloat underlineW = 18.0;
    CGFloat underlineH = 3.0;
    self.sortUnderline.hidden = NO;
    self.sortUnderline.layer.cornerRadius = underlineH * 0.5;
    self.sortUnderline.frame = CGRectMake(CGRectGetMidX(titleFrame) - underlineW * 0.5,
                                          54.0 - underlineH - 1.0,
                                          underlineW,
                                          underlineH);
}

#pragma mark - Continuous Body Section & Auto-Hide Composer API

- (void)setBodySectionDataSource:(nullable id<BNCommentsBodySectionDataSource>)bodySectionDataSource {
    if (_bodySectionDataSource == bodySectionDataSource) return;
    _bodySectionDataSource = bodySectionDataSource;
    if (self.isViewLoaded) {
        [self.tableView reloadData];
        [self updateFooter];
        [self evaluateAutoHideComposerAnimated:NO];
    }
}

- (void)setHideStandaloneTopBar:(BOOL)hideStandaloneTopBar {
    if (_hideStandaloneTopBar == hideStandaloneTopBar) return;
    _hideStandaloneTopBar = hideStandaloneTopBar;
    if (self.isViewLoaded) {
        [self updateHeaderChromeMode];
        [self.tableView reloadData];
    }
}

- (void)setAutoHideComposerUntilCommentsVisible:(BOOL)autoHideComposerUntilCommentsVisible {
    if (_autoHideComposerUntilCommentsVisible == autoHideComposerUntilCommentsVisible) return;
    _autoHideComposerUntilCommentsVisible = autoHideComposerUntilCommentsVisible;
    if (self.isViewLoaded) {
        [self updateComposerBottomPinning];
        [self evaluateAutoHideComposerAnimated:NO];
    }
}

- (void)updateHeaderChromeMode {
    if (!self.isViewLoaded) return;
    BOOL hideStandalone = self.hideStandaloneTopBar;
    self.tableTopConstraint.constant = hideStandalone ? 0.0 : 54.0;
    BOOL hideAll = hideStandalone || self.showingThread || self.showingInlineSearch;
    self.titleLabel.hidden = hideAll;
    self.countLabel.hidden = hideAll;
    self.hotButton.hidden = hideAll;
    self.latestButton.hidden = hideAll;
    self.headerDivider.hidden = hideAll;
    if (hideAll) {
        self.sortUnderline.hidden = YES;
    } else {
        [self layoutSortUnderline];
    }
    [self.sectionHeaderView configureWithTotal:self.total
                                      sortMode:self.mode
                               backgroundColor:(self.appliedSurfaceBg ?: [self resolvedThreadBackgroundColor])];
}

- (void)updateComposerBottomPinning {
    if (!self.isViewLoaded) return;
    BOOL autoHide = self.autoHideComposerUntilCommentsVisible;
    if (autoHide) {
        self.tableBottomToComposer.active = NO;
        self.tableBottomToView.active = YES;
        self.tableView.contentInset = UIEdgeInsetsMake(0.0, 0.0, 64.0, 0.0);
    } else {
        self.tableBottomToView.active = NO;
        self.tableBottomToComposer.active = YES;
        self.tableView.contentInset = UIEdgeInsetsMake(0.0, 0.0, 12.0, 0.0);
        self.tableView.scrollIndicatorInsets = UIEdgeInsetsMake(4.0, 0.0, 10.0, 2.0);
    }
}

- (void)registerBodyCellClass:(Class)cellClass forReuseIdentifier:(NSString *)identifier {
    if (!cellClass || !identifier.length) return;
    self.registeredBodyCellClasses[identifier] = cellClass;
    if (self.isViewLoaded) {
        [self.tableView registerClass:cellClass forCellReuseIdentifier:identifier];
    }
}

- (void)reloadBodySection {
    if (!self.isViewLoaded) return;
    [UIView performWithoutAnimation:^{
        [self.tableView reloadData];
    }];
    [self.tableView layoutIfNeeded];
    [self updateFooter];
    [self evaluateAutoHideComposerAnimated:NO];
}

- (void)reloadBodySectionWithHeightDeltaIfAboveViewport:(CGFloat)delta anchorRow:(NSInteger)row {
    if (!self.isViewLoaded) return;
    NSInteger currentRows = [self.tableView numberOfRowsInSection:0];
    NSInteger targetRows = self.bodySectionDataSource ? MAX(0, [self.bodySectionDataSource numberOfBodyRowsInCommentsController:self]) : 0;
    if ([self.tableView numberOfSections] != 2 || currentRows != targetRows || row < 0 || row >= currentRows) {
        [self reloadBodySection];
        return;
    }
    CGRect rowRect = [self.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    BOOL isAboveViewport = (!CGRectIsEmpty(rowRect) && CGRectGetMaxY(rowRect) <= self.tableView.contentOffset.y + 1.0);
    CGPoint oldOffset = self.tableView.contentOffset;
    [UIView performWithoutAnimation:^{
        [self.tableView beginUpdates];
        [self.tableView endUpdates];
    }];
    if (isAboveViewport && fabs(delta) > 0.5) {
        CGFloat minY = -self.tableView.contentInset.top;
        CGFloat maxY = MAX(minY, self.tableView.contentSize.height + self.tableView.contentInset.bottom - CGRectGetHeight(self.tableView.bounds));
        CGFloat nextY = MAX(minY, MIN(maxY, oldOffset.y + delta));
        [self.tableView setContentOffset:CGPointMake(oldOffset.x, nextY) animated:NO];
    }
    [self evaluateAutoHideComposerAnimated:NO];
}

- (CGFloat)section1TopOffsetY {
    if (!self.isViewLoaded || [self.tableView numberOfSections] < 2) return 0.0;
    CGRect sec1Rect = [self.tableView rectForSection:1];
    CGRect sec0Rect = [self.tableView rectForSection:0];
    if (!CGRectIsEmpty(sec1Rect)) return CGRectGetMinY(sec1Rect);
    return CGRectGetMaxY(sec0Rect);
}

- (void)scrollToCommentsSectionAnimated:(BOOL)animated {
    if (!self.isViewLoaded) return;
    [self.view layoutIfNeeded];
    [self.tableView layoutIfNeeded];
    CGFloat sec1TopY = [self section1TopOffsetY];
    CGFloat minY = -self.tableView.contentInset.top;
    CGFloat maxY = MAX(minY, self.tableView.contentSize.height + self.tableView.contentInset.bottom - CGRectGetHeight(self.tableView.bounds));
    CGFloat targetY = MAX(minY, MIN(maxY, sec1TopY));
    [self.tableView setContentOffset:CGPointMake(0.0, targetY) animated:animated];
}

- (void)revealComposerForInputAnimated:(BOOL)animated {
    self.composerForcedVisible = YES;
    [self evaluateAutoHideComposerAnimated:animated];
}

- (BOOL)isUserDraggingTable {
    return self.isViewLoaded && (self.tableView.isDragging || self.tableView.isTracking);
}

- (void)evaluateAutoHideComposerAnimated:(BOOL)animated {
    if (!self.isViewLoaded) return;
    if (!self.autoHideComposerUntilCommentsVisible) {
        if (self.composerTucked || self.composer.alpha < 0.99 || !CGAffineTransformIsIdentity(self.composer.transform)) {
            self.composerTucked = NO;
            self.composer.transform = CGAffineTransformIdentity;
            self.composer.alpha = 1.0;
            self.composer.userInteractionEnabled = !self.showingThread && !self.showingInlineSearch;
        }
        return;
    }

    NSInteger bodyRows = self.bodySectionDataSource ? MAX(0, [self.bodySectionDataSource numberOfBodyRowsInCommentsController:self]) : 0;
    BOOL hasDraftOrFocus = self.composerEditing || self.emojiOpen || (self.activeReply != nil) || (self.composer.text.length > 0) || self.composerForcedVisible;
    BOOL commentsVisible = NO;
    CGFloat tableH = CGRectGetHeight(self.tableView.bounds);
    if (bodyRows == 0) {
        commentsVisible = YES;
    } else if (tableH > 0.0 && [self.tableView numberOfSections] > 1) {
        CGFloat sec1TopY = [self section1TopOffsetY];
        if (sec1TopY > 0.0) {
            CGFloat visibleBottomY = self.tableView.contentOffset.y + tableH;
            commentsVisible = (visibleBottomY >= sec1TopY + 12.0);
        }
    }

    BOOL wantTucked = !(hasDraftOrFocus || commentsVisible);
    CGFloat slideDist = MAX(52.0, CGRectGetHeight(self.composer.bounds)) + 8.0;
    CGAffineTransform targetTransform = wantTucked ? CGAffineTransformMakeTranslation(0.0, slideDist) : CGAffineTransformIdentity;
    CGFloat targetAlpha = wantTucked ? 0.0 : 1.0;
    self.composer.userInteractionEnabled = !wantTucked;

    UIEdgeInsets ind = self.tableView.scrollIndicatorInsets;
    CGFloat targetIndBottom = wantTucked ? 10.0 : 62.0;
    if (fabs(ind.bottom - targetIndBottom) > 0.5) {
        ind.bottom = targetIndBottom;
        self.tableView.scrollIndicatorInsets = ind;
    }

    if (self.composerTucked == wantTucked &&
        fabs(self.composer.alpha - targetAlpha) < 0.01 &&
        fabs(self.composer.transform.ty - targetTransform.ty) < 0.5) {
        return;
    }
    self.composerTucked = wantTucked;

    BOOL canAnimate = animated && self.view.window != nil && ![BNTheme sharedTheme].reduceMotion;
    if (canAnimate) {
        [UIView animateWithDuration:BNMotionPanel
                              delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.composer.transform = targetTransform;
            self.composer.alpha = targetAlpha;
        } completion:nil];
    } else {
        self.composer.transform = targetTransform;
        self.composer.alpha = targetAlpha;
    }
}

#pragma mark - BNPanelContentController

- (nullable NSString *)panelUniqueKey {
    if (self.oid <= 0) return nil;
    return [NSString stringWithFormat:@"comments:%lld:%ld", self.oid, (long)self.replyType];
}

- (void)panelWillAppearAnimated:(BOOL)animated {
    (void)animated;
    if (self.pendingReloadThreadComment) {
        BNComment *target = self.pendingReloadThreadComment;
        self.pendingReloadThreadComment = nil;
        [self reloadComment:target];
    }
    if (self.didNotifyInlineVideoPresent) {
        BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
        BOOL stillHasInlineVideo = NO;
        if (panelNav) {
            for (UIViewController *vc in [self panelStackControllersAboveHost:panelNav]) {
                if ([vc isKindOfClass:[BNVideoDetailViewController class]]) {
                    stillHasInlineVideo = YES;
                    break;
                }
            }
        } else {
            stillHasInlineVideo = [self showingInlineVideo];
        }
        if (!stillHasInlineVideo) {
            self.didNotifyInlineVideoPresent = NO;
            if (self.didDismissAllInlineVideosHandler) {
                self.didDismissAllInlineVideosHandler();
            }
        }
    }
    [self updateReportedModalState];
}

- (void)panelDidAppear {
    [self updateReportedModalState];
    [self evaluateAutoHideComposerAnimated:NO];
}

- (void)panelWillDisappearAnimated:(BOOL)animated {
    (void)animated;
    [self closeInputAccessories];
}

- (void)panelDismissActiveInputs {
    [self closeInputAccessories];
    [self dismissInputsOnInlineViewController:self.inlineStack.lastObject];
}

- (BOOL)panelShouldBeginInteractivePopAtPoint:(CGPoint)pointInView {
    (void)pointInView;
    return !self.modalActive && !self.showingThread && !self.showingInlineSearch && ![self hasActiveImageViewer];
}

- (void)configureWithOid:(long long)oid upperMid:(long long)upperMid totalHint:(long long)totalHint {
    [self configureWithOid:oid replyType:1 upperMid:upperMid totalHint:totalHint];
}

- (void)configureWithOid:(long long)oid
               replyType:(NSInteger)replyType
                upperMid:(long long)upperMid
               totalHint:(long long)totalHint {
    NSInteger normalizedType = replyType > 0 ? replyType : 1;
    if (self.oid == oid && self.replyType == normalizedType && self.didLoad) {
        if (upperMid > 0 && self.upperMid != upperMid) self.upperMid = upperMid;
        self.totalHint = MAX(self.totalHint, totalHint);
        [self updateHeader];
        return;
    }
    self.oid = oid;
    self.replyType = normalizedType;
    self.upperMid = upperMid;
    self.totalHint = totalHint;
    self.total = MAX(totalHint, 0);
    self.didLoad = NO;
    self.comments = @[];
    self.isEnd = NO;
    self.limited = NO;
    self.failed = NO;
    self.skeleton = NO;
    self.generation += 1;
    [self.expandedRpids removeAllObjects];
    for (UIViewController *child in [self.childViewControllers copy]) {
        if ([child isKindOfClass:[BNImageViewerViewController class]]) {
            [(BNImageViewerViewController *)child dismissViewerAnimated:NO];
        }
    }
    if (self.showingInlineSearch) {
        [self closeInlineSearchAnimated:NO];
    }
    if (self.showingThread) {
        [self closeReplyThreadAnimated:NO];
    }
    [self dismissActiveComposer];
    [self updateHeader];
    if (self.isViewLoaded) {
        [self.tableView reloadData];
        [self updateFooter];
    }
}

- (void)loadIfNeeded {
    if (self.didLoad || self.loading || self.oid <= 0) return;
    [self reloadFirstPage];
}

- (void)reloadFirstPage {
    if (self.oid <= 0) return;
    self.generation += 1;
    NSInteger generation = self.generation;
    self.loading = YES;
    self.skeleton = YES;
    self.didLoad = NO;
    self.isEnd = NO;
    self.limited = NO;
    self.failed = NO;
    self.comments = @[];
    [[BNBiliClient sharedClient] resetCommentsForOid:self.oid replyType:self.replyType mode:self.mode upperMid:self.upperMid];
    [self updateHeader];
    [self.tableView reloadData];
    [self updateFooter];
    [self fetchPageWithGeneration:generation first:YES];
}

- (void)fetchPageWithGeneration:(NSInteger)generation first:(BOOL)first {
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] loadNextCommentPageForOid:self.oid replyType:self.replyType mode:self.mode completion:^(BNCommentPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || generation != self.generation) return;
        if (error || !page) {
            self.loading = NO;
            self.skeleton = NO;
            self.failed = YES;
            self.failureMessage = error.localizedDescription ?: @"评论加载失败，请重试";
            if (first || self.comments.count == 0) {
                [self.tableView reloadData];
            }
            [self updateFooter];
            BNTrace(@"comments error first=%d message=%@", first, self.failureMessage);
            return;
        }
        NSUInteger snapshotCount = self.comments.count;
        NSArray<BNComment *> *incoming = page.comments ?: @[];
#if BN_AUTOMATION
        if (first && BNAutomationFlag(@"BN_QA_SHOW_SYNTHETIC_COMMENTS")) {
            incoming = [self commentsWithSyntheticShowcaseIfNeeded:incoming];
        }
#endif
        BOOL fullReloadOnArrival = (first || snapshotCount == 0 || self.skeleton);
        NSUInteger precomputeStart = fullReloadOnArrival ? 0 : MIN(snapshotCount, incoming.count);
        CGFloat layoutWidth = self.isViewLoaded ? CGRectGetWidth(self.tableView.bounds) : 0.0;
        if (layoutWidth <= 0.0 && self.isViewLoaded) {
            layoutWidth = CGRectGetWidth(self.view.bounds);
        }
        if (layoutWidth <= 0.0) {
            layoutWidth = 360.0;
        }
        [BNCommentCell precomputeLayoutForComments:incoming
                                        startIndex:precomputeStart
                                             width:layoutWidth
                                      showsPreview:YES
                                        completion:^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || generation != self.generation) return;
            CFTimeInterval applyStart = CACurrentMediaTime();
            BOOL wasSkeleton = self.skeleton;
            self.loading = NO;
            self.skeleton = NO;
            self.failed = NO;
            self.didLoad = YES;
            self.total = MAX(page.total, self.totalHint);
            self.isEnd = page.isEnd;
            self.limited = page.limited;
            NSUInteger oldCount = self.comments.count;
            self.comments = incoming;
            if (first || oldCount == 0 || wasSkeleton) {
                if (wasSkeleton && !first && self.bodySectionDataSource != nil &&
                    [self.tableView numberOfSections] == 2 &&
                    [self.tableView numberOfRowsInSection:0] == [self.bodySectionDataSource numberOfBodyRowsInCommentsController:self]) {
                    [UIView performWithoutAnimation:^{
                        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
                    }];
                } else {
                    [self.tableView reloadData];
                }
            } else if (self.comments.count > oldCount &&
                       oldCount == snapshotCount &&
                       self.tableView.window != nil &&
                       [self.tableView numberOfRowsInSection:1] == (NSInteger)oldCount) {
                NSMutableArray<NSIndexPath *> *paths = [NSMutableArray arrayWithCapacity:self.comments.count - oldCount];
                for (NSUInteger index = oldCount; index < self.comments.count; index++) {
                    [paths addObject:[NSIndexPath indexPathForRow:(NSInteger)index inSection:1]];
                }
                [UIView performWithoutAnimation:^{
                    @try {
                        [self.tableView insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
                    } @catch (NSException *exception) {
                        BNTrace(@"comments insert_fallback reason=%@", exception.reason ?: @"");
                        [self.tableView reloadData];
                    }
                }];
            } else {
                [self.tableView reloadData];
            }
            [self updateHeader];
            [self updateFooter];
            [self evaluateAutoHideComposerAnimated:NO];
            double applyMs = (CACurrentMediaTime() - applyStart) * 1000.0;
            BNTrace(@"comments page n=%lu total=%lld end=%d limited=%d mode=%ld apply_ms=%.2f",
                    (unsigned long)self.comments.count, self.total, self.isEnd, self.limited, (long)self.mode, applyMs);
            if (first) {
                NSString *autotest = BNAutomationAction(@"BN_COMMENT_LIKE_AUTOTEST");
                if (autotest.length && !self.commentAutotestRan && self.comments.count > 0) {
                    self.commentAutotestRan = YES;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (!self || self.comments.count == 0) return;
                        [self likeComment:self.comments.firstObject];
                    });
                }
                NSString *replyOpen = BNAutomationAction(@"BN_COMMENT_REPLY_OPEN");
                if (replyOpen.length && !self.commentAutotestRan && self.comments.count > 0) {
                    self.commentAutotestRan = YES;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (!self || self.comments.count == 0) return;
                        [self beginReplyToComment:self.comments.firstObject];
                        [self.composer setText:replyOpen];
                    });
                }
                NSString *replyAutotest = BNAutomationAction(@"BN_COMMENT_REPLY_AUTOTEST");
                if (replyAutotest.length && !self.commentAutotestRan && self.comments.count > 0) {
                    self.commentAutotestRan = YES;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (!self || self.comments.count == 0) return;
                        [self beginReplyToComment:self.comments.firstObject];
                        [self.composer setText:replyAutotest];
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            [self sendReplyTextIfPossible];
                        });
                    });
                }
                if ([BNAutomationAction(@"BN_COMMENT_EMOJI_OPEN") isEqualToString:@"1"] && !self.commentAutotestRan) {
                    self.commentAutotestRan = YES;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (!self) return;
                        [self openEmojiPickerForAutomation];
                    });
                }
#if BN_AUTOMATION
                if ([BNAutomationAction(@"BN_OPEN_COMPOSER_ACCOUNT_PICKER") isEqualToString:@"1"] && !self.commentAutotestRan) {
                    self.commentAutotestRan = YES;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (!self) return;
                        [self.composer setText:@"双账号草稿测试"];
                        self.composerForcedVisible = YES;
                        [self evaluateAutoHideComposerAnimated:NO];
                        [self openAccountSelectorPopover];
                    });
                }
                if ([BNAutomationAction(@"BN_OPEN_COMMENT_DELETE_MENU") isEqualToString:@"1"] && !self.commentAutotestRan) {
                    self.commentAutotestRan = YES;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (!self || ![BNAccountSession sharedSession].automationMockActive) return;
                        BNAccountSlotInfo *sec = [[BNAccountSession sharedSession] slotInfoAtIndex:1];
                        if (!sec.loggedIn) sec = [[BNAccountSession sharedSession] slotInfoAtIndex:[BNAccountSession sharedSession].mainSlot];
                        NSDictionary *mockDict = @{
                            @"rpid": @99887766, @"oid": @(self.oid > 0 ? self.oid : 1), @"root": @0, @"parent": @0,
                            @"mid": @(sec.mid), @"uname": sec.uname.length ? sec.uname : @"副号小号", @"avatar": @"",
                            @"message": @"这是由副号发表的评论，点击右下三个点可用副号身份删除。",
                            @"reply_body": @"这是由副号发表的评论，点击右下三个点可用副号身份删除。",
                            @"time_text": @"刚刚", @"ctime": @([[NSDate date] timeIntervalSince1970]),
                            @"like": @2, @"reply_count": @0, @"level": @5, @"is_senior": @NO, @"is_up": @NO, @"is_top": @NO,
                            @"liked": @NO, @"hated": @NO, @"emojis": @[], @"pictures": @[], @"replies": @[],
                        };
                        BNComment *mockComment = [[BNComment alloc] initWithDictionary:mockDict];
                        if (mockComment) {
                            NSMutableArray *list = [NSMutableArray arrayWithObject:mockComment];
                            [list addObjectsFromArray:self.comments ?: @[]];
                            self.comments = list.copy;
                            [self.tableView reloadData];
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]];
                                UIView *source = [cell isKindOfClass:BNCommentCell.class] ? ((BNCommentCell *)cell).actionBar : cell;
                                [BNCommentCell presentShareMenuForComment:mockComment
                                                                      oid:(self.oid > 0 ? self.oid : 1)
                                                                replyType:self.replyType
                                                       fromViewController:self
                                                               sourceView:source
                                                            deleteHandler:^(BNComment *target, NSInteger ownerSlot) {
                                    [self deleteComment:target usingSlot:ownerSlot];
                                }];
                            });
                        }
                    });
                }
                if ([BNAutomationAction(@"BN_SEND_RISK_AUTOTEST") isEqualToString:@"1"] && !self.commentAutotestRan) {
                    self.commentAutotestRan = YES;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (!self) return;
                        if ([BNAccountSession sharedSession].hasDualAccounts) {
                            self.selectedCommentSlot = 1;
                            [self syncComposerAccountButton];
                        }
                        [self.composer setText:@"风控保留草稿测试"];
                        self.composerForcedVisible = YES;
                        [self evaluateAutoHideComposerAnimated:NO];
                        [self sendMessage:@"风控保留草稿测试"];
                    });
                }
#endif
                if ([BNAutomationAction(@"BN_COMMENT_SCROLL") isEqualToString:@"bottom"]) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (!self) return;
                        [self.tableView layoutIfNeeded];
                        CGFloat bottom = MAX(0, self.tableView.contentSize.height - CGRectGetHeight(self.tableView.bounds));
                        [self.tableView setContentOffset:CGPointMake(0, bottom) animated:NO];
                    });
                }
                NSString *openFirstReply = BNAutomationAction(@"BN_COMMENT_OPEN_FIRST_REPLY");
                if (openFirstReply.length) {
                    BOOL afterScroll = [BNAutomationValue(@"BN_COMMENT_SCROLL") length] > 0;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((afterScroll ? 2.4 : 0.7) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (!self) return;
                        BNTrace(@"comments autotest_open n=%lu mode=%ld", (unsigned long)self.comments.count, (long)self.mode);
                        NSInteger index = 0;
                        for (BNComment *comment in self.comments) {
                            if (index < 6) BNTrace(@"comments autotest_row rpid=%lld count=%lld", comment.rpid, comment.replyCount);
                            index += 1;
                            if (comment.replyCount >= 5) {
                                BNTrace(@"comments autotest_target rpid=%lld count=%lld", comment.rpid, comment.replyCount);
                                [self showRepliesForComment:comment];
                                break;
                            }
                            if (index >= 6) break;
                        }
                    });
                }
                if ([BNAutomationAction(@"BN_AUTO_COMMENT_USER") isEqualToString:@"1"] && !self.userSpaceAutotestRan) {
                    for (BNComment *comment in self.comments) {
                        if (comment.mid > 0) {
                            self.userSpaceAutotestRan = YES;
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                __strong typeof(weakSelf) self = weakSelf;
                                if (!self) return;
                                BNTrace(@"comments auto_open_user mid=%lld name=%@", comment.mid, comment.uname ?: @"");
                                [self openUserSpaceMid:comment.mid name:comment.uname avatar:comment.avatar];
                            });
                            break;
                        }
                    }
                }
#if BN_AUTOMATION
                [self runCommentUXSelfTestIfNeeded];
                [self triggerScrollPerfSuiteIfReadyWithDelay:2.4];
                [self triggerCommentScrollBenchIfNeeded];
                if (BNAutomationFlag(@"BN_QA_FLASH_SCROLLBAR")) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (!self || self.showingThread || self.modalActive) return;
                        [self.tableView layoutIfNeeded];
                        if (self.tableView.contentSize.height > CGRectGetHeight(self.tableView.bounds) + 60.0) {
                            if (self.tableView.contentOffset.y < 1.0) {
                                [self.tableView setContentOffset:CGPointMake(0, 48.0) animated:NO];
                            }
                            [self.tableView flashScrollIndicators];
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                __strong typeof(weakSelf) innerSelf = weakSelf;
                                if (innerSelf && !innerSelf.showingThread && !innerSelf.modalActive) {
                                    [innerSelf.tableView flashScrollIndicators];
                                }
                            });
                        }
                    });
                }
                if (BNAutomationFlag(@"BN_QA_JUMP_PREVIEW_REPLY") && self.comments.count > 0) {
                    BNComment *targetRoot = nil;
                    for (BNComment *c in self.comments) {
                        if (c.previewReplies.count >= 2) { targetRoot = c; break; }
                    }
                    BNComment *targetReply = targetRoot ? targetRoot.previewReplies.lastObject : nil;
                    if (targetRoot && targetReply) {
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            __strong typeof(weakSelf) innerSelf = weakSelf;
                            if (innerSelf && !innerSelf.showingThread) {
                                [innerSelf showRepliesForComment:targetRoot targetReply:targetReply];
                            }
                        });
                    }
                }
#endif
            }
        }];
    }];
}

#if BN_AUTOMATION
- (NSArray<BNComment *> *)commentsWithSyntheticShowcaseIfNeeded:(NSArray<BNComment *> *)incoming {
    BOOL hasSearchWord = NO;
    BOOL hasUpLiked = NO;
    BOOL hasReplyTarget = NO;
    for (BNComment *c in incoming) {
        for (BNCommentJumpURL *j in c.jumpUrls) {
            if (j.isSearch) {
                hasSearchWord = YES;
                break;
            }
        }
        if (c.upLiked) hasUpLiked = YES;
        if (c.replyToName.length > 0) hasReplyTarget = YES;
        for (BNComment *r in c.previewReplies) {
            if (r.replyToName.length > 0) hasReplyTarget = YES;
        }
    }
    if (hasSearchWord && hasUpLiked && hasReplyTarget) {
        return incoming ?: @[];
    }
    long long now = (long long)[[NSDate date] timeIntervalSince1970];
    NSString *longBody = @"关于这台 iPad Pro 10.5 的日常体验，打开 ProMotion 120Hz 后刷评论区和弹幕非常跟手。\n"
                          @"第一点：作者整行头部信息（头像、昵称、时间与IP属地空白区域）都可以点击进入个人主页。\n"
                          @"第二点：长评论超过六行会自动折叠，并且整行“展开/收起”按钮横向铺满内容区。\n"
                          @"第三点：蓝色搜索关键词右侧自带放大镜角标，点击可直接跳站内搜索。\n"
                          @"第四点：UP主觉得很赞标签统一采用官方中性浅灰底色，不再抢占视觉焦点。\n"
                          @"第五点：子回复中的 回复 @某人 也采用中性浅灰并支持直接点击进入被回复人主页。\n"
                          @"第六点：在 560pt 宽度的评论栏中稳定触发六行折叠以验证展开与收起功能。\n"
                          @"第七点：继续保留干净清晰的原生字体排版与高对比度深浅主题支持。";
    BNComment *showcaseRoot = [[BNComment alloc] initWithDictionary:@{
        @"rpid": @9900101,
        @"oid": @(self.oid),
        @"root": @0,
        @"parent": @0,
        @"mid": @880001,
        @"uname": @"极客iPad评测",
        @"avatar": @"",
        @"message": longBody,
        @"reply_body": longBody,
        @"ctime": @(now - 1800),
        @"location": @"广东",
        @"like": @1284,
        @"reply_count": @2,
        @"level": @6,
        @"is_senior": @YES,
        @"up_liked": @YES,
        @"sub_reply_entry_text": @"共2条回复",
        @"jump_urls": @[
            @{
                @"key": @"ProMotion 120Hz",
                @"title": @"ProMotion 120Hz",
                @"url": @"https://search.bilibili.com/all?keyword=ProMotion%20120Hz",
                @"is_search": @YES,
                @"type": @0,
                @"icon": @"",
            }
        ],
        @"replies": @[
            @{
                @"rpid": @9900103,
                @"oid": @(self.oid),
                @"root": @9900101,
                @"parent": @9900101,
                @"mid": @880002,
                @"uname": @"卡尔罗特c",
                @"message": @"别的无所谓，主要你是 700 多买的，在我的印象里这个卡虽然当时不算性价比很高但现在这张 rx580 满血版在 1080P 下还是挺能打的，第二行结尾测试截断展示[doge]",
                @"reply_body": @"别的无所谓，主要你是 700 多买的，在我的印象里这个卡虽然当时不算性价比很高但现在这张 rx580 满血版在 1080P 下还是挺能打的，第二行结尾测试截断展示[doge]",
                @"ctime": @(now - 600),
                @"location": @"山东",
                @"level": @6,
                @"emojis": @[
                    @{ @"text": @"[doge]", @"url": @"https://i0.hdslb.com/bfs/emote/qa_doge.png", @"size": @1 },
                ],
            },
            @{
                @"rpid": @9900104,
                @"oid": @(self.oid),
                @"root": @9900101,
                @"parent": @9900103,
                @"mid": @880003,
                @"uname": @"科技区同学",
                @"message": @"回复 @果粉老王 :支持，iOS 10.3.3 续航和流畅度都很好",
                @"reply_body": @"支持，iOS 10.3.3 续航和流畅度都很好",
                @"reply_to_name": @"果粉老王",
                @"reply_to_mid": @880002,
                @"ctime": @(now - 120),
                @"location": @"北京",
                @"level": @5,
            },
        ],
    }];
    BNComment *showcaseReply = [[BNComment alloc] initWithDictionary:@{
        @"rpid": @9900102,
        @"oid": @(self.oid),
        @"root": @0,
        @"parent": @0,
        @"mid": @880002,
        @"uname": @"果粉老王",
        @"message": @"回复 @极客iPad评测 :刚才试了下 ProMotion 120Hz 关键词搜索和点击 @被回复人 主页都非常顺畅。",
        @"reply_body": @"刚才试了下 ProMotion 120Hz 关键词搜索和点击 @被回复人 主页都非常顺畅。",
        @"reply_to_name": @"极客iPad评测",
        @"reply_to_mid": @880001,
        @"ctime": @(now - 300),
        @"location": @"上海",
        @"like": @42,
        @"reply_count": @0,
        @"level": @4,
        @"jump_urls": @[
            @{
                @"key": @"ProMotion 120Hz",
                @"title": @"ProMotion 120Hz",
                @"url": @"https://search.bilibili.com/all?keyword=ProMotion%20120Hz",
                @"is_search": @YES,
                @"type": @0,
                @"icon": @"",
            }
        ],
    }];
    NSMutableArray<BNComment *> *merged = [NSMutableArray array];
    if (showcaseRoot) [merged addObject:showcaseRoot];
    if (showcaseReply) [merged addObject:showcaseReply];
    if (incoming.count > 0) [merged addObjectsFromArray:incoming];
    return merged.copy;
}

- (void)runCommentUXSelfTestIfNeeded {
    if (!BNAutomationFlag(@"BN_QA_COMMENT_UX")) return;
    static BOOL sRan = NO;
    if (sRan) return;
    sRan = YES;

    long long now = (long long)[[NSDate date] timeIntervalSince1970];
    NSString *longBody = @"这是一条用于验证评论区交互的多行测试评论，包含可搜索蓝色关键词 测试热词 以及长文本自动折叠行为。\n"
                          @"第二行：测试不同设备宽度下的自动换行与行高测量准确性。\n"
                          @"第三行：继续补充内容以确保在 560pt 宽度下稳定超过六行触发折叠。\n"
                          @"第四行：验证点击整行展开按钮右侧空白区域也能正常触发展开。\n"
                          @"第五行：验证点击作者整行头部信息区（包括时间与IP归属地右侧空白）可进入主页。\n"
                          @"第六行：验证 UP主觉得很赞 标签改为官方中性浅灰样式。\n"
                          @"第七行：确保收起与展开状态下的点击与布局完全一致。\n"
                          @"第八行：测试结束。";
    BNComment *longComment = [[BNComment alloc] initWithDictionary:@{
        @"rpid": @990001,
        @"oid": @(self.oid > 0 ? self.oid : 1),
        @"mid": @880001,
        @"uname": @"测试UP观察员",
        @"message": longBody,
        @"reply_body": longBody,
        @"ctime": @(now - 3600),
        @"location": @"广东",
        @"like": @99,
        @"reply_count": @2,
        @"level": @6,
        @"is_senior": @YES,
        @"up_liked": @YES,
        @"jump_urls": @[
            @{
                @"key": @"测试热词",
                @"title": @"测试热词",
                @"url": @"https://search.bilibili.com/all?keyword=%E6%B5%8B%E8%AF%95%E7%83%AD%E8%AF%8D",
                @"is_search": @YES,
                @"type": @0,
                @"icon": @"",
            }
        ],
    }];

    BNComment *subReply = [[BNComment alloc] initWithDictionary:@{
        @"rpid": @990002,
        @"oid": @(self.oid > 0 ? self.oid : 1),
        @"root": @990001,
        @"parent": @990001,
        @"mid": @880002,
        @"uname": @"回复测试员",
        @"message": @"回复 @浩浩要高冷 :测试支持",
        @"reply_body": @"测试支持",
        @"reply_to_name": @"浩浩要高冷",
        @"reply_to_mid": @123456,
        @"ctime": @(now - 120),
        @"location": @"上海",
        @"level": @4,
    }];

    CGFloat testWidth = 560.0;
    CGFloat cellHeight = [BNCommentCell heightForComment:longComment width:testWidth showsPreview:NO expanded:NO];
    BNCommentCell *cell = [[BNCommentCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ux_selftest"];
    cell.frame = CGRectMake(0, 0, testWidth, cellHeight);
    cell.contentView.frame = cell.bounds;
    [cell configureWithComment:longComment width:testWidth showsPreview:NO expanded:NO];
    [cell setNeedsLayout];
    [cell layoutIfNeeded];

    Class headerCls = NSClassFromString(@"BNCommentDetailHeaderView");
    BNCommentDetailHeaderView *detailHeader = [headerCls new];
    if (detailHeader) {
        [detailHeader configureWithComment:longComment total:2 width:testWidth expanded:NO];
        [detailHeader setNeedsLayout];
        [detailHeader layoutIfNeeded];
    }

    CGPoint cellAvatarPt = CGPointMake(BNCommentEdgeInset + BNAvatarSide * 0.5, BNCommentTop + BNAvatarSide * 0.5);
    CGPoint cellNamePt = CGPointMake(BNCommentEdgeInset + BNContentX + 24.0, BNCommentTop + 10.0);
    CGPoint cellMetaPt = CGPointMake(BNCommentEdgeInset + BNContentX + 24.0, BNCommentTop + 28.0);
    CGPoint cellMetaRightPt = CGPointMake(testWidth - BNCommentEdgeInset - 20.0, BNCommentTop + 28.0);
    CGPoint cellNameRightPt = CGPointMake(testWidth - BNCommentEdgeInset - 20.0, BNCommentTop + 10.0);
    CGPoint cellBodyPt = CGPointMake(120.0, 72.0);

    BOOL cellAvatarHit = ([cell.contentView hitTest:cellAvatarPt withEvent:nil] == cell.authorHeaderButton);
    BOOL cellNameHit = ([cell.contentView hitTest:cellNamePt withEvent:nil] == cell.authorHeaderButton);
    BOOL cellMetaMiss = ([cell.contentView hitTest:cellMetaPt withEvent:nil] != cell.authorHeaderButton)
        && ([cell.contentView hitTest:cellMetaRightPt withEvent:nil] != cell.authorHeaderButton)
        && ([cell.contentView hitTest:cellNameRightPt withEvent:nil] != cell.authorHeaderButton)
        && ([cell.contentView hitTest:cellBodyPt withEvent:nil] != cell.authorHeaderButton);

    UIView *detailHeaderBtn = nil;
    UIView *detailExpandBtn = nil;
    UIView *detailExpandHit = nil;
    BOOL detailAvatarNameHit = NO;
    BOOL detailMetaMiss = NO;
    if (detailHeader) {
        detailHeaderBtn = [detailHeader valueForKey:@"_authorHeaderButton"];
        CGPoint detailAvatarPt = cellAvatarPt;
        CGPoint detailNamePt = cellNamePt;
        CGPoint detailMetaPt = cellMetaPt;
        CGPoint detailMetaRightPt = cellMetaRightPt;
        CGPoint detailNameRightPt = cellNameRightPt;
        detailAvatarNameHit = (detailHeaderBtn != nil)
            && ([detailHeader hitTest:detailAvatarPt withEvent:nil] == detailHeaderBtn)
            && ([detailHeader hitTest:detailNamePt withEvent:nil] == detailHeaderBtn);
        detailMetaMiss = ([detailHeader hitTest:detailMetaPt withEvent:nil] != detailHeaderBtn)
            && ([detailHeader hitTest:detailMetaRightPt withEvent:nil] != detailHeaderBtn)
            && ([detailHeader hitTest:detailNameRightPt withEvent:nil] != detailHeaderBtn);
        detailExpandBtn = [detailHeader valueForKey:@"_expandButton"];
        if (detailExpandBtn && !detailExpandBtn.hidden) {
            CGPoint detailExpandPt = [detailHeader convertPoint:CGPointMake(CGRectGetWidth(detailExpandBtn.bounds) - 24.0, CGRectGetMidY(detailExpandBtn.bounds))
                                                       fromView:detailExpandBtn];
            detailExpandHit = [detailHeader hitTest:detailExpandPt withEvent:nil];
        }
    }
    BOOL headerTapAvatarNameOnly = cellAvatarHit && cellNameHit && cellMetaMiss && detailAvatarNameHit && detailMetaMiss;

    BOOL expandFullRow = NO;
    if (!cell.expandButton.hidden && CGRectGetWidth(cell.expandButton.frame) >= 400.0) {
        CGPoint expandRightBlankPt = [cell.contentView convertPoint:CGPointMake(CGRectGetWidth(cell.expandButton.bounds) - 24.0, CGRectGetMidY(cell.expandButton.bounds))
                                                           fromView:cell.expandButton];
        UIView *cellExpandHit = [cell.contentView hitTest:expandRightBlankPt withEvent:nil];
        expandFullRow = (cellExpandHit == cell.expandButton)
            && (detailExpandBtn != nil && !detailExpandBtn.hidden && CGRectGetWidth(detailExpandBtn.frame) >= 400.0 && detailExpandHit == detailExpandBtn);
    }

    BNTheme *theme = [BNTheme sharedTheme];
    UIFont *bodyFont = [theme font:BNTextRoleCommentBody];
    UIColor *bodyColor = [theme color:BNColorRoleTextPrimary];

    BOOL replyTargetLink = NO;
    NSAttributedString *replyAttr = [BNCommentText bodyForComment:subReply font:bodyFont color:bodyColor];
    NSRange targetRange = [replyAttr.string rangeOfString:@"@浩浩要高冷"];
    if (targetRange.location != NSNotFound && targetRange.length > 0) {
        id linkObj = [replyAttr attribute:BNCommentLinkURLAttribute atIndex:targetRange.location effectiveRange:NULL];
        UIColor *targetFg = [replyAttr attribute:NSForegroundColorAttributeName atIndex:targetRange.location effectiveRange:NULL];
        UIColor *prefixFg = [replyAttr attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
        NSURL *linkURL = [linkObj isKindOfClass:NSURL.class] ? linkObj : nil;
        replyTargetLink = ([linkURL.host.lowercaseString isEqualToString:@"space.bilibili.com"]
                           && [linkURL.path containsString:@"123456"]
                           && [targetFg isEqual:[theme color:BNColorRoleTextSecondary]]
                           && ![targetFg isEqual:[theme color:BNColorRoleAccentText]]
                           && [prefixFg isEqual:[theme color:BNColorRoleTextTertiary]]
                           && ![prefixFg isEqual:[theme color:BNColorRoleAccentText]]);
    }

    BOOL searchSuperscript = NO;
    NSAttributedString *bodyAttr = [BNCommentText bodyForComment:longComment font:bodyFont color:bodyColor];
    NSRange kwRange = [bodyAttr.string rangeOfString:@"测试热词"];
    if (kwRange.location != NSNotFound && ![bodyAttr.string containsString:@"B站搜索"]) {
        NSUInteger attachIdx = NSMaxRange(kwRange);
        if (attachIdx < bodyAttr.length) {
            NSTextAttachment *att = [bodyAttr attribute:NSAttachmentAttributeName atIndex:attachIdx effectiveRange:NULL];
            NSURL *kwURL = [bodyAttr attribute:BNCommentLinkURLAttribute atIndex:kwRange.location effectiveRange:NULL];
            NSURL *attURL = [bodyAttr attribute:BNCommentLinkURLAttribute atIndex:attachIdx effectiveRange:NULL];
            searchSuperscript = ([att isKindOfClass:NSTextAttachment.class]
                                 && att.image != nil
                                 && [kwURL.host.lowercaseString isEqualToString:@"search.bilibili.com"]
                                 && [attURL.host.lowercaseString isEqualToString:@"search.bilibili.com"]);
        }
    }

    BNCommentBadge *upLiked = cell.actionBar.upLikedBadge;
    BOOL upLikedVisibleInit = (upLiked != nil
                               && !upLiked.hidden
                               && CGRectGetWidth(upLiked.frame) > 40.0
                               && CGRectGetHeight(upLiked.frame) >= 16.0);
    BOOL upLikedGray = (upLikedVisibleInit
                        && [upLiked.backgroundColor isEqual:[theme color:BNColorRoleReplyBox]]
                        && [upLiked.textColor isEqual:[theme color:BNColorRoleTextSecondary]]
                        && ![upLiked.backgroundColor isEqual:[theme color:BNColorRoleAccentSoft]]
                        && ![upLiked.textColor isEqual:[theme color:BNColorRoleAccentText]]);

    BOOL tableEdgeToEdge = NO;
    if (self.tableView.superview != nil) {
        [self.view layoutIfNeeded];
        CGFloat viewW = CGRectGetWidth(self.view.bounds);
        tableEdgeToEdge = (viewW <= 0.0 || fabs(CGRectGetMaxX(self.tableView.frame) - viewW) <= 0.5);
    }
    UIEdgeInsets ind = self.tableView.scrollIndicatorInsets;
    CGFloat contentRight = testWidth - BNCommentEdgeInset;
    CGFloat scrollbarTrackLeft = testWidth - ind.right - 3.0;
    BOOL scrollbarClearance = tableEdgeToEdge
        && (ind.right >= 1.5 && ind.right <= 4.0)
        && (ind.bottom >= 8.0)
        && ((scrollbarTrackLeft - contentRight) >= 11.0);

    BNComment *previewRoot = [[BNComment alloc] initWithDictionary:@{
        @"rpid": @990050,
        @"oid": @(self.oid > 0 ? self.oid : 1),
        @"mid": @880050,
        @"uname": @"预览测试根评论",
        @"message": @"测试点击特定子回复跳转与共X条回复从顶打开",
        @"reply_body": @"测试点击特定子回复跳转与共X条回复从顶打开",
        @"ctime": @(now - 600),
        @"reply_count": @8,
        @"sub_reply_entry_text": @"共8条回复",
        @"replies": @[
            @{ @"rpid": @990051, @"oid": @(self.oid > 0 ? self.oid : 1), @"root": @990050, @"parent": @990050, @"mid": @880051, @"uname": @"子回复甲", @"message": @"第一条预览回复", @"reply_body": @"第一条预览回复", @"ctime": @(now - 300) },
            @{ @"rpid": @990052, @"oid": @(self.oid > 0 ? self.oid : 1), @"root": @990050, @"parent": @990050, @"mid": @880052, @"uname": @"子回复乙", @"message": @"回复 @子回复甲 :第二条预览回复目标", @"reply_body": @"第二条预览回复目标", @"reply_to_name": @"子回复甲", @"reply_to_mid": @880051, @"ctime": @(now - 120) },
        ],
    }];
    CGFloat prevCellH = [BNCommentCell heightForComment:previewRoot width:testWidth showsPreview:YES expanded:NO];
    BNCommentCell *previewCell = [[BNCommentCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ux_preview_test"];
    previewCell.frame = CGRectMake(0, 0, testWidth, prevCellH);
    previewCell.contentView.frame = previewCell.bounds;
    [previewCell configureWithComment:previewRoot width:testWidth showsPreview:YES expanded:NO];
    [previewCell setNeedsLayout];
    [previewCell layoutIfNeeded];

    __block long long gotTargetRpid = 0;
    __block long long gotTopRootRpid = 0;
    __block BOOL gotTopFromTarget = NO;
    previewCell.openReplyTargetHandler = ^(BNComment *root, BNComment *target) {
        (void)root;
        gotTargetRpid = target.rpid;
    };
    previewCell.openRepliesHandler = ^(BNComment *root) {
        gotTopRootRpid = root.rpid;
        gotTopFromTarget = YES;
    };
    NSArray<UIView *> *pvArr = [previewCell valueForKey:@"_previewViews"];
    UIView *pv1 = (pvArr.count >= 2) ? pvArr[1] : nil;
    UIView *moreBtn = [previewCell valueForKey:@"_moreButton"];
    BOOL previewRowTarget = NO;
    BOOL moreTopOpen = NO;
    if (pv1 && !pv1.hidden) {
        [previewCell handlePreviewTapAtPointInBox:pv1.center];
        previewRowTarget = (gotTargetRpid == 990052 && !gotTopFromTarget);
    }
    gotTargetRpid = 0;
    gotTopRootRpid = 0;
    gotTopFromTarget = NO;
    if (moreBtn && !moreBtn.hidden) {
        [previewCell handlePreviewTapAtPointInBox:moreBtn.center];
        moreTopOpen = (gotTopFromTarget && gotTopRootRpid == 990050 && gotTargetRpid == 0);
    }

    BNCommentDetailViewController *jumpMatchVC = [[BNCommentDetailViewController alloc] initWithComment:previewRoot oid:(self.oid > 0 ? self.oid : 1) replyType:self.replyType upperMid:self.upperMid];
    jumpMatchVC.targetReply = previewRoot.previewReplies.lastObject;
    [jumpMatchVC setValue:@(NO) forKey:@"isEnd"];
    [jumpMatchVC setValue:(previewRoot.previewReplies ?: @[]) forKey:@"replies"];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wundeclared-selector"
    NSInteger matchedRow = (NSInteger)(intptr_t)[jumpMatchVC performSelector:@selector(resolveTargetReplyJumpIfNeeded)];
    BNComment *missingReply = [[BNComment alloc] initWithDictionary:@{ @"rpid": @990099, @"oid": @(self.oid > 0 ? self.oid : 1), @"root": @990050, @"mid": @880099, @"uname": @"离线目标", @"message": @"兜底置顶测试", @"ctime": @(now - 60) }];
    BNCommentDetailViewController *jumpPinVC = [[BNCommentDetailViewController alloc] initWithComment:previewRoot oid:(self.oid > 0 ? self.oid : 1) replyType:self.replyType upperMid:self.upperMid];
    jumpPinVC.targetReply = missingReply;
    [jumpPinVC setValue:@(YES) forKey:@"isEnd"];
    [jumpPinVC setValue:(previewRoot.previewReplies ?: @[]) forKey:@"replies"];
    NSInteger pinnedRow = (NSInteger)(intptr_t)[jumpPinVC performSelector:@selector(resolveTargetReplyJumpIfNeeded)];
#pragma clang diagnostic pop
    NSArray<BNComment *> *pinnedReplies = [jumpPinVC valueForKey:@"replies"];
    BOOL targetJumpOk = (matchedRow == 1)
        && (pinnedRow == 0)
        && (pinnedReplies.firstObject.rpid == 990099);

    BNComment *karlRoot = [[BNComment alloc] initWithDictionary:@{
        @"rpid": @990060,
        @"oid": @(self.oid > 0 ? self.oid : 1),
        @"mid": @880060,
        @"uname": @"卡尔罗特c",
        @"message": @"主楼测试评论",
        @"reply_body": @"主楼测试评论",
        @"ctime": @(now - 600),
        @"reply_count": @12,
        @"sub_reply_entry_text": @"共12条回复",
        @"up_liked": @YES,
        @"replies": @[
            @{
                @"rpid": @990061,
                @"oid": @(self.oid > 0 ? self.oid : 1),
                @"root": @990060,
                @"parent": @990060,
                @"mid": @880060,
                @"uname": @"卡尔罗特c",
                @"message": @"别的无所谓，主要你是 700 多买的，在我的印象里这个卡不值这个价，但现在这个卡还是挺能打的[doge]",
                @"reply_body": @"别的无所谓，主要你是 700 多买的，在我的印象里这个卡不值这个价，但现在这个卡还是挺能打的[doge]",
                @"ctime": @(now - 300),
                @"emojis": @[
                    @{ @"text": @"[doge]", @"url": @"https://i0.hdslb.com/bfs/emote/qa_doge.png", @"size": @1 },
                ],
            },
        ],
    }];
    CGFloat narrowWidth = 380.0;
    CGFloat karlH = [BNCommentCell heightForComment:karlRoot width:narrowWidth showsPreview:YES expanded:NO];
    BNCommentCell *karlCell = [[BNCommentCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ux_karl_preview"];
    karlCell.frame = CGRectMake(0, 0, narrowWidth, karlH);
    karlCell.contentView.frame = karlCell.bounds;
    [karlCell configureWithComment:karlRoot width:narrowWidth showsPreview:YES expanded:NO];
    [karlCell setNeedsLayout];
    [karlCell layoutIfNeeded];
    NSArray<BNCommentTextView *> *karlPvs = [karlCell valueForKey:@"_previewViews"];
    BNCommentTextView *karlPv0 = karlPvs.firstObject;
    NSInteger renderedLines = 0;
    NSUInteger line2Glyphs = 0;
    CGRect karlUsed = CGRectZero;
    if (karlPv0) {
        [karlPv0 layoutIfNeeded];
        [karlPv0.layoutManager ensureLayoutForTextContainer:karlPv0.textContainer];
        karlUsed = [karlPv0.layoutManager usedRectForTextContainer:karlPv0.textContainer];
        NSUInteger nGlyphs = karlPv0.layoutManager.numberOfGlyphs;
        NSUInteger gIdx = 0;
        while (gIdx < nGlyphs) {
            NSRange lineRange = NSMakeRange(0, 0);
            [karlPv0.layoutManager lineFragmentRectForGlyphAtIndex:gIdx effectiveRange:&lineRange];
            if (lineRange.length == 0) break;
            renderedLines += 1;
            if (renderedLines == 2) line2Glyphs = lineRange.length;
            gIdx = NSMaxRange(lineRange);
        }
    }
    BOOL previewTwoLineOk = (karlPv0 != nil
                             && renderedLines == 2
                             && line2Glyphs > 0
                             && CGRectGetHeight(karlPv0.frame) >= CGRectGetHeight(karlUsed) - 0.5
                             && CGRectGetWidth(karlCell.actionBar.upLikedBadge.frame) > 40.0);

    BOOL rowTapNoReply = !self.tableView.allowsSelection;
    if (rowTapNoReply) {
        BNComment *savedReply = self.activeReply;
        BOOL savedEditing = self.composerEditing;
        [self tableView:self.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]];
        BOOL rowDidNotTriggerReply = (self.activeReply == savedReply) && (self.composerEditing == savedEditing);
        __block BOOL replyButtonFired = NO;
        void (^origReplyHandler)(BNComment *) = cell.replyHandler;
        cell.replyHandler = ^(BNComment *c) {
            (void)c;
            replyButtonFired = YES;
        };
        UIButton *replyBtn = (UIButton *)[cell.actionBar valueForKey:@"_replyButton"];
        [replyBtn sendActionsForControlEvents:UIControlEventTouchUpInside];
        cell.replyHandler = origReplyHandler;
        rowTapNoReply = rowDidNotTriggerReply && replyButtonFired;
    }

    BOOL bottomRowAligned58 = NO;
    BOOL metaNoTruncation = NO;
    {
        UILabel *cellMetaLbl = (UILabel *)[cell valueForKey:@"_metaLabel"];
        UILabel *cellNameLbl = (UILabel *)[cell valueForKey:@"_nameLabel"];
        UILabel *detailMetaLbl = detailHeader ? (UILabel *)[detailHeader valueForKey:@"_meta"] : nil;
        UIView *detailActionBar = detailHeader ? [detailHeader valueForKey:@"_actionBar"] : nil;
        CGFloat expectedX = BNCommentEdgeInset + BNContentX;
        BOOL cellAligned = ([cellMetaLbl isKindOfClass:UILabel.class]
                            && [cellNameLbl isKindOfClass:UILabel.class]
                            && fabs(CGRectGetMinX(cellMetaLbl.frame) - expectedX) <= 0.5
                            && fabs(CGRectGetMinX(cell.actionBar.frame) - expectedX) <= 0.5
                            && CGRectGetMinY(cellMetaLbl.frame) >= CGRectGetMaxY(cellNameLbl.frame));
        BOOL detailAligned = (!detailHeader
                              || ([detailMetaLbl isKindOfClass:UILabel.class]
                                  && detailActionBar != nil
                                  && fabs(CGRectGetMinX(detailMetaLbl.frame) - expectedX) <= 0.5
                                  && fabs(CGRectGetMinX(detailActionBar.frame) - expectedX) <= 0.5));
        bottomRowAligned58 = cellAligned && detailAligned;
        if ([cellMetaLbl isKindOfClass:UILabel.class] && cellMetaLbl.text.length > 0) {
            CGFloat fullW = [BNCommentActionBarView measureMetaWidth:cellMetaLbl.text];
            metaNoTruncation = (![cellMetaLbl.text containsString:@"IP属地"]
                                && CGRectGetWidth(cellMetaLbl.frame) >= fullW - 0.5
                                && CGRectGetMaxY(cellMetaLbl.frame) <= CGRectGetMinY(cell.actionBar.frame) + 0.5);
        }
    }

    BOOL actionBarNoOverlap = NO;
    {
        UIButton *likeBtn = (UIButton *)[cell.actionBar valueForKey:@"_likeButton"];
        UIButton *hateBtn = (UIButton *)[cell.actionBar valueForKey:@"_hateButton"];
        UIButton *shareBtn = (UIButton *)[cell.actionBar valueForKey:@"_shareButton"];
        UIButton *replyBtn = (UIButton *)[cell.actionBar valueForKey:@"_replyButton"];
        if ([likeBtn isKindOfClass:UIButton.class] &&
            [hateBtn isKindOfClass:UIButton.class] &&
            [shareBtn isKindOfClass:UIButton.class] &&
            [replyBtn isKindOfClass:UIButton.class] &&
            !CGRectIsEmpty(likeBtn.frame) &&
            !CGRectIsEmpty(shareBtn.frame) &&
            !CGRectIsEmpty(replyBtn.frame)) {
            UIEdgeInsets lo = [(NSValue *)[likeBtn valueForKey:@"hitOutsets"] UIEdgeInsetsValue];
            UIEdgeInsets ho = [(NSValue *)[hateBtn valueForKey:@"hitOutsets"] UIEdgeInsetsValue];
            UIEdgeInsets so = [(NSValue *)[shareBtn valueForKey:@"hitOutsets"] UIEdgeInsetsValue];
            UIEdgeInsets ro = [(NSValue *)[replyBtn valueForKey:@"hitOutsets"] UIEdgeInsetsValue];
            CGRect likeHit = UIEdgeInsetsInsetRect(likeBtn.frame, UIEdgeInsetsMake(-lo.top, -lo.left, -lo.bottom, -lo.right));
            CGRect hateHit = UIEdgeInsetsInsetRect(hateBtn.frame, UIEdgeInsetsMake(-ho.top, -ho.left, -ho.bottom, -ho.right));
            CGRect shareHit = UIEdgeInsetsInsetRect(shareBtn.frame, UIEdgeInsetsMake(-so.top, -so.left, -so.bottom, -so.right));
            CGRect replyHit = UIEdgeInsetsInsetRect(replyBtn.frame, UIEdgeInsetsMake(-ro.top, -ro.left, -ro.bottom, -ro.right));
            actionBarNoOverlap = !CGRectIntersectsRect(likeHit, hateHit)
                && !CGRectIntersectsRect(hateHit, replyHit)
                && !CGRectIntersectsRect(replyHit, shareHit);
        }
    }

    BOOL narrowTwoLineFallback = NO;
    {
        BNComment *narrowComment = [[BNComment alloc] initWithDictionary:@{
            @"rpid": @990070,
            @"oid": @(self.oid > 0 ? self.oid : 1),
            @"mid": @880070,
            @"uname": @"窄屏测试",
            @"message": @"窄屏双行降级验证",
            @"reply_body": @"窄屏双行降级验证",
            @"ctime": @(now - 86400 * 400),
            @"location": @"中国黑龙江省",
            @"like": @123456,
        }];
        CGFloat veryNarrowW = 280.0;
        CGFloat narrowH = [BNCommentCell heightForComment:narrowComment width:veryNarrowW showsPreview:NO expanded:NO];
        BNCommentCell *narrowCell = [[BNCommentCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ux_narrow_2line"];
        narrowCell.frame = CGRectMake(0.0, 0.0, veryNarrowW, narrowH);
        narrowCell.contentView.frame = narrowCell.bounds;
        [narrowCell configureWithComment:narrowComment width:veryNarrowW showsPreview:NO expanded:NO];
        [narrowCell setNeedsLayout];
        [narrowCell layoutIfNeeded];
        UILabel *narrowMetaLbl = (UILabel *)[narrowCell valueForKey:@"_metaLabel"];
        UIView *narrowActionLikeIcon = [narrowCell.actionBar valueForKey:@"_likeIcon"];
        CGFloat likeMinXInBar = narrowActionLikeIcon ? CGRectGetMinX(narrowActionLikeIcon.frame) : -1.0;
        narrowTwoLineFallback = (!narrowCell.actionBar.twoLineLayout
                                 && [narrowMetaLbl isKindOfClass:UILabel.class]
                                 && fabs(CGRectGetMinX(narrowMetaLbl.frame) - (BNCommentEdgeInset + BNContentX)) <= 0.5
                                 && fabs(likeMinXInBar) <= 0.5);
    }

    BOOL allPass = headerTapAvatarNameOnly && expandFullRow && replyTargetLink && searchSuperscript && upLikedVisibleInit && upLikedGray
        && scrollbarClearance && previewRowTarget && moreTopOpen && targetJumpOk && previewTwoLineOk
        && rowTapNoReply && bottomRowAligned58 && metaNoTruncation && actionBarNoOverlap && narrowTwoLineFallback;
    BNTrace(@"comment_ux_selftest HEADER_TAP_AVATAR_NAME_ONLY=%d EXPAND_FULL_ROW=%d REPLY_TARGET_LINK=%d SEARCH_SUPERSCRIPT=%d UP_LIKED_VISIBLE_INIT=%d UP_LIKED_GRAY=%d SCROLLBAR_CLEARANCE=%d PREVIEW_ROW_TARGET=%d MORE_TOP_OPEN=%d TARGET_JUMP_OK=%d PREVIEW_TWO_LINE_OK=%d ROW_TAP_NO_REPLY=%d BOTTOM_ROW_58=%d META_NO_TRUNC=%d ACTIONBAR_NO_OVERLAP=%d NARROW_2LINE=%d ALL_PASS=%d",
            headerTapAvatarNameOnly ? 1 : 0,
            expandFullRow ? 1 : 0,
            replyTargetLink ? 1 : 0,
            searchSuperscript ? 1 : 0,
            upLikedVisibleInit ? 1 : 0,
            upLikedGray ? 1 : 0,
            scrollbarClearance ? 1 : 0,
            previewRowTarget ? 1 : 0,
            moreTopOpen ? 1 : 0,
            targetJumpOk ? 1 : 0,
            previewTwoLineOk ? 1 : 0,
            rowTapNoReply ? 1 : 0,
            bottomRowAligned58 ? 1 : 0,
            metaNoTruncation ? 1 : 0,
            actionBarNoOverlap ? 1 : 0,
            narrowTwoLineFallback ? 1 : 0,
            allPass ? 1 : 0);
    BNTraceMemorySnapshot(@"comment_ux_selftest");
}

+ (CGFloat)velocityForScrollPerfMode:(NSString *)mode {
    if ([mode isEqualToString:@"us12"]) return 12.0;
    if ([mode isEqualToString:@"us15"]) return 15.0;
    if ([mode isEqualToString:@"us24"]) return 24.0;
    if ([mode isEqualToString:@"us30"]) return 30.0;
    if ([mode isEqualToString:@"us36"]) return 36.0;
    if ([mode isEqualToString:@"us60"]) return 60.0;
    if ([mode isEqualToString:@"vslow"]) return 60.0;
    if ([mode isEqualToString:@"fast"]) return 1400.0;
    return 180.0;
}

- (NSArray<NSString *> *)resolvedScrollPerfModes {
    NSString *raw = BNAutomationValue(@"BN_SCROLL_PERF_MODE");
    if (!raw.length || [raw isEqualToString:@"all"]) {
        if ([BNAutomationValue(@"BN_SCROLL_PERF") isEqualToString:@"ultraslow"]) {
            return @[@"us15", @"us30", @"us60"];
        }
        return @[@"vslow", @"slow", @"fast"];
    }
    NSSet<NSString *> *allowed = [NSSet setWithObjects:@"us12", @"us15", @"us24", @"us30", @"us36", @"us60", @"vslow", @"slow", @"fast", nil];
    NSMutableArray<NSString *> *modes = [NSMutableArray array];
    for (NSString *part in [raw componentsSeparatedByString:@","]) {
        NSString *clean = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
        if ([allowed containsObject:clean]) {
            [modes addObject:clean];
        }
    }
    return modes.count > 0 ? modes : @[@"slow"];
}

- (void)triggerScrollPerfSuiteIfReadyWithDelay:(NSTimeInterval)delay {
    if (self.didRunScrollPerf || self.comments.count == 0) return;
    NSString *perfVal = BNAutomationValue(@"BN_SCROLL_PERF");
    BOOL ultraslow = [perfVal isEqualToString:@"ultraslow"];
    if (![perfVal isEqualToString:@"suite"] && !ultraslow) return;
    self.didRunScrollPerf = YES;
    if (self.comments.count < 20 && !self.isEnd && !self.limited && !self.loading) {
        [self loadMore];
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.view.window || self.view.hidden || self.showingThread || self.modalActive) return;
        if (ultraslow) {
            [self.tableView layoutIfNeeded];
            CGFloat originY = -self.tableView.contentInset.top;
            [self.tableView setContentOffset:CGPointMake(0.0, originY + 100.125) animated:NO];
            CGFloat got = self.tableView.contentOffset.y - originY;
            [self.tableView setContentOffset:CGPointMake(0.0, originY) animated:NO];
            BNTrace(@"scroll_subpixel_probe page=comments req=100.125 got=%.4f scale=%.1f", got, [UIScreen mainScreen].scale);
        }
        self.scrollPerfPendingModes = [[self resolvedScrollPerfModes] mutableCopy];
        [self startNextScrollPerfMode];
    });
}

- (void)startNextScrollPerfMode {
    if (!self.view.window || self.view.hidden || self.scrollPerfLink || self.scrollPerfPendingModes.count == 0) return;
    NSString *modeName = self.scrollPerfPendingModes.firstObject;
    [self.scrollPerfPendingModes removeObjectAtIndex:0];

    [self.tableView layoutIfNeeded];
    CGFloat originY = -self.tableView.contentInset.top;
    [self.tableView setContentOffset:CGPointMake(0.0, originY) animated:NO];
    CGFloat bottomOffsetY = MAX(originY, self.tableView.contentSize.height + self.tableView.contentInset.bottom - CGRectGetHeight(self.tableView.bounds));
    CGFloat velocity = [BNCommentsViewController velocityForScrollPerfMode:modeName];
    CGFloat maxCap = [modeName hasPrefix:@"us"] ? (velocity * 5.0) : 1800.0;
    CGFloat distance = MIN(maxCap, MAX(0.0, bottomOffsetY - originY));
    if (distance < 40.0) {
        BNTrace(@"perf_skip page=comments mode=%@ max_offset=%.1f items=%lu",
                modeName, bottomOffsetY - originY, (unsigned long)self.comments.count);
        if (self.scrollPerfPendingModes.count > 0) {
            [self startNextScrollPerfMode];
        }
        return;
    }

    self.scrollPerfModeName = modeName;
    self.scrollPerfVelocity = velocity;
    self.scrollPerfTargetDistance = distance;
    self.scrollPerfOriginY = originY;
    self.scrollPerfStartTs = 0.0;
    self.scrollPerfPrevTs = 0.0;
    self.scrollPerfDeltasMs = [NSMutableArray arrayWithCapacity:512];
    self.scrollPerfWorkMs = [NSMutableArray arrayWithCapacity:512];

    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(scrollPerfSuiteTick:)];
    link.preferredFramesPerSecond = 120;
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.scrollPerfLink = link;
}

- (void)scrollPerfSuiteTick:(CADisplayLink *)link {
    CFTimeInterval ts = link.timestamp;
    if (self.scrollPerfStartTs <= 0.0) {
        self.scrollPerfStartTs = ts;
        self.scrollPerfPrevTs = ts;
        return;
    }
    double deltaMs = (ts - self.scrollPerfPrevTs) * 1000.0;
    self.scrollPerfPrevTs = ts;
    [self.scrollPerfDeltasMs addObject:@(deltaMs)];

    CFTimeInterval elapsed = ts - self.scrollPerfStartTs;
    CGFloat traveled = (CGFloat)(elapsed * self.scrollPerfVelocity);
    if (traveled >= self.scrollPerfTargetDistance) {
        [link invalidate];
        self.scrollPerfLink = nil;
        [self.tableView setContentOffset:CGPointMake(0.0, self.scrollPerfOriginY) animated:NO];

        NSArray<NSNumber *> *sorted = [self.scrollPerfDeltasMs sortedArrayUsingSelector:@selector(compare:)];
        NSUInteger n = sorted.count;
        double sumMs = 0.0, maxMs = 0.0;
        NSInteger gt10 = 0, gt16 = 0;
        for (NSNumber *num in sorted) {
            double v = num.doubleValue;
            sumMs += v;
            if (v > maxMs) maxMs = v;
            if (v > 10.5) gt10 += 1;
            if (v > 16.7) gt16 += 1;
        }
        double avgMs = n > 0 ? (sumMs / (double)n) : 0.0;
        double fps = (sumMs > 0.0 && n > 0) ? ((double)n * 1000.0 / sumMs) : 0.0;
        NSUInteger p95Idx = n > 0 ? MIN(n - 1, (NSUInteger)floor((double)(n - 1) * 0.95)) : 0;
        double p95Ms = n > 0 ? sorted[p95Idx].doubleValue : 0.0;

        double workSum = 0.0, workMax = 0.0;
        for (NSNumber *w in self.scrollPerfWorkMs) {
            double wv = w.doubleValue;
            workSum += wv;
            if (wv > workMax) workMax = wv;
        }
        double workAvg = self.scrollPerfWorkMs.count > 0 ? (workSum / (double)self.scrollPerfWorkMs.count) : 0.0;

        BNTrace(@"perf_result page=comments mode=%@ frames=%lu fps=%.1f avg_ms=%.2f p95_ms=%.2f max_ms=%.2f work_avg=%.2f work_max=%.2f gt10=%ld gt16=%ld",
                self.scrollPerfModeName ?: @"slow",
                (unsigned long)n, fps, avgMs, p95Ms, maxMs, workAvg, workMax, (long)gt10, (long)gt16);
        self.scrollPerfDeltasMs = nil;
        self.scrollPerfWorkMs = nil;

        if (self.scrollPerfPendingModes.count > 0) {
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf startNextScrollPerfMode];
            });
        }
        return;
    }

    CFTimeInterval t0 = CACurrentMediaTime();
    CGFloat maxOffsetY = MAX(self.scrollPerfOriginY, self.tableView.contentSize.height + self.tableView.contentInset.bottom - CGRectGetHeight(self.tableView.bounds));
    CGFloat offsetY = MIN(maxOffsetY, self.scrollPerfOriginY + traveled);
    [self.tableView setContentOffset:CGPointMake(0.0, offsetY) animated:NO];
    double workMs = (CACurrentMediaTime() - t0) * 1000.0;
    [self.scrollPerfWorkMs addObject:@(workMs)];
}

- (void)triggerCommentScrollBenchIfNeeded {
    if (self.didRunCommentScrollBench || self.comments.count == 0) return;
    if (!BNAutomationFlag(@"BN_QA_COMMENT_SCROLL_BENCH")) return;
    self.didRunCommentScrollBench = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.view.window || self.view.hidden || self.showingThread || self.modalActive || self.scrollPerfLink) return;
        [self.tableView layoutIfNeeded];
        CGFloat originY = -self.tableView.contentInset.top;
        [self.tableView setContentOffset:CGPointMake(0.0, originY) animated:NO];
        CGFloat bottomOffsetY = MAX(originY, self.tableView.contentSize.height + self.tableView.contentInset.bottom - CGRectGetHeight(self.tableView.bounds));
        if (bottomOffsetY - originY < 60.0) return;
        self.scrollPerfModeName = @"comment_bench";
        self.scrollPerfVelocity = 1400.0;
        self.scrollPerfTargetDistance = MIN(2600.0, MAX(bottomOffsetY - originY, 1600.0));
        self.scrollPerfOriginY = originY;
        self.scrollPerfStartTs = 0.0;
        self.scrollPerfPrevTs = 0.0;
        self.scrollPerfDeltasMs = [NSMutableArray arrayWithCapacity:512];
        self.scrollPerfWorkMs = [NSMutableArray arrayWithCapacity:512];
        CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(scrollPerfSuiteTick:)];
        link.preferredFramesPerSecond = 120;
        [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        self.scrollPerfLink = link;
    });
}
#endif

- (void)loadMore {
    if (self.loading || self.isEnd || self.limited || self.skeleton || self.oid <= 0) return;
    self.loading = YES;
    [self updateFooter];
    [self fetchPageWithGeneration:self.generation first:NO];
}

- (void)updateHeader {
    self.countLabel.text = self.total > 0 ? BNFormatCount(self.total) : @"";
    [self updateSortButtons];
    [self.sectionHeaderView configureWithTotal:self.total
                                      sortMode:self.mode
                               backgroundColor:(self.appliedSurfaceBg ?: [self resolvedThreadBackgroundColor])];
    [self setNeedsStatusBarAppearanceUpdate];
    if (self.totalChangedHandler) self.totalChangedHandler(self.total);
}

- (void)updateSortButtons {
    BNTheme *theme = [BNTheme sharedTheme];
    self.hotButton.titleLabel.font = [theme font:(self.mode == 3 ? BNTextRoleCommentTabActive : BNTextRoleCommentTab)];
    self.latestButton.titleLabel.font = [theme font:(self.mode == 2 ? BNTextRoleCommentTabActive : BNTextRoleCommentTab)];
    [self.hotButton setTitleColor:self.mode == 3 ? [theme color:BNColorRoleTextPrimary] : [theme color:BNColorRoleTextTertiary] forState:UIControlStateNormal];
    [self.latestButton setTitleColor:self.mode == 2 ? [theme color:BNColorRoleTextPrimary] : [theme color:BNColorRoleTextTertiary] forState:UIControlStateNormal];
    [self layoutSortUnderline];
}

- (void)scrollCommentsAfterSortSwitchIfNeeded {
    if (!self.isViewLoaded) return;
    NSInteger bodyRows = self.bodySectionDataSource ? MAX(0, [self.bodySectionDataSource numberOfBodyRowsInCommentsController:self]) : 0;
    if (self.hideStandaloneTopBar || bodyRows > 0) {
        CGFloat sec1Y = [self section1TopOffsetY];
        if (self.tableView.contentOffset.y > sec1Y) {
            [self.tableView setContentOffset:CGPointMake(0.0, sec1Y) animated:NO];
        }
    } else {
        [self.tableView setContentOffset:CGPointZero animated:NO];
    }
}

- (void)hotTapped {
    if (self.mode == 3) return;
    self.mode = 3;
    [self scrollCommentsAfterSortSwitchIfNeeded];
    [self reloadFirstPage];
}

- (void)latestTapped {
    if (self.mode == 2) return;
    self.mode = 2;
    [self scrollCommentsAfterSortSwitchIfNeeded];
    [self reloadFirstPage];
}

- (void)accountDidChange {
    [self.emojiPicker reloadPackages];
    [self syncComposerAccountButton];
    if (self.limited && [BNAccountSession sharedSession].loggedIn) {
        [self reloadFirstPage];
        return;
    }
    [self updateFooter];
}

- (void)updateFooter {
    BNCommentFooterKind kind = BNCommentFooterKindHidden;
    NSString *text = @"";
    CGFloat height = 0;
    if (self.skeleton) {
        kind = BNCommentFooterKindHidden;
    } else if (self.oid <= 0 && self.bodySectionDataSource != nil) {
        kind = BNCommentFooterKindLoading;
        text = @"正在加载评论";
        height = 52;
    } else if (self.failed) {
        if (self.comments.count > 0) {
            kind = BNCommentFooterKindRetry;
            text = @"评论加载失败";
            height = 96;
        } else {
            kind = BNCommentFooterKindRetry;
            text = self.failureMessage.length ? self.failureMessage : @"评论加载失败";
            height = 112;
        }
    } else if (self.comments.count == 0) {
        kind = BNCommentFooterKindEmpty;
        text = @"还没有评论";
        height = 118;
    } else if (self.limited) {
        if ([BNAccountSession sharedSession].loggedIn) {
            kind = BNCommentFooterKindEnd;
            text = @"暂时没有更多评论";
            height = 52;
        } else {
            kind = BNCommentFooterKindLimited;
            text = [NSString stringWithFormat:@"登录后查看全部 %@ 条评论", BNFormatCount(self.total)];
            height = 96;
        }
    } else if (self.loading) {
        kind = BNCommentFooterKindLoading;
        text = @"正在加载";
        height = 52;
    } else if (self.isEnd) {
        kind = BNCommentFooterKindEnd;
        text = @"没有更多评论了";
        height = 52;
    } else {
        kind = BNCommentFooterKindHidden;
        height = 20;
    }
    if (!self.footer) {
        self.footer = [[BNCommentPanelFooter alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, height)];
        __weak typeof(self) weakSelf = self;
        self.footer.retryHandler = ^{ [weakSelf retryTapped]; };
        self.footer.loginHandler = ^{ if (weakSelf.loginHandler) weakSelf.loginHandler(); };
    }
    self.footer.frame = CGRectMake(0, 0, self.tableView.bounds.size.width, height);
    [self.footer configureKind:kind text:text];
    [self.footer applyTheme];
    self.tableView.tableFooterView = height > 0 ? self.footer : nil;
}

- (void)retryTapped {
    if (self.comments.count == 0) {
        [self reloadFirstPage];
    } else {
        self.failed = NO;
        self.loading = YES;
        [self updateFooter];
        [self fetchPageWithGeneration:self.generation first:NO];
    }
}

- (void)likeComment:(BNComment *)comment {
    if (!comment || comment.rpid <= 0) return;
    if ([self.likingRpids containsObject:@(comment.rpid)]) return;
    BNAccountSession *account = [BNAccountSession sharedSession];
    if (!account.loggedIn) {
        if (self.loginHandler) self.loginHandler();
        return;
    }
    [self.likingRpids addObject:@(comment.rpid)];
    BOOL desired = !comment.liked;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] toggleCommentLikeForOid:self.oid replyType:self.replyType rpid:comment.rpid desired:desired count:comment.like completion:^(NSDictionary *snapshot, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self.likingRpids removeObject:@(comment.rpid)];
        NSDictionary *state = snapshot[@"comments"][[NSString stringWithFormat:@"%lld", comment.rpid]];
        if ([state isKindOfClass:NSDictionary.class]) {
            comment.liked = [state[@"liked"] boolValue];
            comment.hated = [state[@"hated"] boolValue];
            comment.like = [state[@"count"] longLongValue];
            [self reloadComment:comment];
        }
        BNTrace(@"comments like rpid=%lld desired=%d error=%@", comment.rpid, desired, error.localizedDescription ?: @"");
        if (error) BNShowToast(error.localizedDescription, YES);
    }];
}

- (void)hateComment:(BNComment *)comment {
    if (!comment || comment.rpid <= 0) return;
    if ([self.hatingRpids containsObject:@(comment.rpid)]) return;
    BNAccountSession *account = [BNAccountSession sharedSession];
    if (!account.loggedIn) {
        if (self.loginHandler) self.loginHandler();
        return;
    }
    [self.hatingRpids addObject:@(comment.rpid)];
    BOOL desired = !comment.hated;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] toggleCommentHateForOid:self.oid replyType:self.replyType rpid:comment.rpid desired:desired liked:comment.liked count:comment.like completion:^(NSDictionary *snapshot, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self.hatingRpids removeObject:@(comment.rpid)];
        NSDictionary *state = snapshot[@"comments"][[NSString stringWithFormat:@"%lld", comment.rpid]];
        if ([state isKindOfClass:NSDictionary.class]) {
            comment.liked = [state[@"liked"] boolValue];
            comment.hated = [state[@"hated"] boolValue];
            comment.like = [state[@"count"] longLongValue];
            [self reloadComment:comment];
        }
        BNTrace(@"comments hate rpid=%lld desired=%d error=%@", comment.rpid, desired, error.localizedDescription ?: @"");
        if (error) BNShowToast(error.localizedDescription, YES);
    }];
}

- (NSUInteger)indexOfComment:(BNComment *)comment {
    NSUInteger index = [self.comments indexOfObjectIdenticalTo:comment];
    if (index != NSNotFound || !comment) return index;
    long long targetRpid = comment.rpid;
    return [self.comments indexOfObjectPassingTest:^BOOL(BNComment *item, NSUInteger idx, BOOL *stop) {
        return item.rpid == targetRpid;
    }];
}

- (void)reloadComment:(BNComment *)comment {
    if (self.skeleton) return;
    NSUInteger index = [self indexOfComment:comment];
    if (index == NSNotFound) return;
    if ([self.tableView numberOfSections] < 2) return;
    if ((NSInteger)index >= [self.tableView numberOfRowsInSection:1]) return;
    NSIndexPath *path = [NSIndexPath indexPathForRow:(NSInteger)index inSection:1];
    [self.tableView reloadRowsAtIndexPaths:@[path] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)resetComposerToDefault {
    self.activeReply = nil;
    [self.composer configureWithContext:nil placeholder:@"发一条友善的评论"];
    self.composerHeight.constant = self.composer.preferredHeight;
    if (!self.showingThread && !self.showingInlineSearch) self.composer.hidden = NO;
    [self evaluateAutoHideComposerAnimated:NO];
}

- (void)setEmojiDrawerOpen:(BOOL)open animated:(BOOL)animated {
    if (self.emojiOpen == open && (self.emojiHeight.constant > 0) == open) {
        [self updateComposerModalStateAnimated:animated];
        return;
    }
    self.emojiOpen = open;
    self.composer.emojiActive = open;
    if (open) {
        self.emojiPicker.hidden = NO;
        [self.emojiPicker loadPackagesIfNeeded];
    }
    self.emojiHeight.constant = open ? 256.0 : 0.0;
    if (open) {
        self.pickerBottom.constant = 0;
    }
    [self updateComposerModalStateAnimated:animated];
    [self evaluateAutoHideComposerAnimated:animated];
    void (^animations)(void) = ^{
        [self.view layoutIfNeeded];
    };
    void (^completion)(BOOL) = ^(BOOL finished) {
        (void)finished;
        if (!self.emojiOpen) self.emojiPicker.hidden = YES;
    };
    if (animated) {
        [UIView animateWithDuration:BNMotionPanel delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut animations:animations completion:completion];
    } else {
        animations();
        completion(YES);
    }
}

- (void)toggleEmojiPicker {
    if (self.emojiOpen) {
        self.composerEditing = YES;
        [self.composer focus];
        [self setEmojiDrawerOpen:NO animated:YES];
    } else {
        [self setEmojiDrawerOpen:YES animated:YES];
        [self.composer resign];
    }
}

- (void)closeInputAccessories {
    self.composerEditing = NO;
    [self.composer resign];
    [self setEmojiDrawerOpen:NO animated:NO];
    self.pickerBottom.constant = 0;
    [self updateComposerModalStateAnimated:NO];
    [self evaluateAutoHideComposerAnimated:NO];
    [self.view layoutIfNeeded];
}

- (BOOL)isHostedTopInPanelNav:(BNPanelNavigationController *)panelNav {
    UIViewController *cur = self;
    while (cur && cur.parentViewController != panelNav) {
        cur = cur.parentViewController;
    }
    return cur != nil && panelNav.topViewController == cur;
}

- (void)updateComposerModalStateAnimated:(BOOL)animated {
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    BOOL onTopOfPanel = (!panelNav || [self isHostedTopInPanelNav:panelNav]);
    BOOL active = onTopOfPanel && !self.showingThread && !self.showingInlineSearch && (self.composerEditing || self.emojiOpen);
    if (self.modalActive != active) {
        self.modalActive = active;
        self.tableView.scrollEnabled = !active;
        if (active) {
            self.modalScrim.hidden = NO;
            [self.view bringSubviewToFront:self.modalScrim];
            [self.view bringSubviewToFront:self.composer];
            [self.view bringSubviewToFront:self.emojiPicker];
            if (self.accountPopover) [self.view bringSubviewToFront:self.accountPopover];
        }
        void (^apply)(void) = ^{
            self.modalScrim.alpha = active ? 1.0 : 0.0;
        };
        void (^done)(BOOL) = ^(BOOL finished) {
            (void)finished;
            if (!self.modalActive) self.modalScrim.hidden = YES;
        };
        if (animated && ![BNTheme sharedTheme].reduceMotion) {
            [UIView animateWithDuration:BNMotionFade delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:apply completion:done];
        } else {
            apply();
            done(YES);
        }
    }
    [self updateReportedModalState];
}

- (void)updateReportedModalState {
    BOOL effective = self.showingInlineSearch ? NO : (self.showingThread ? self.threadModalActive : self.modalActive);
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && [self isHostedTopInPanelNav:panelNav]) {
        [panelNav setContentModalActive:effective];
    }
    if (self.reportedModalActive == effective) return;
    self.reportedModalActive = effective;
    if (self.composerModalStateChangedHandler) {
        self.composerModalStateChangedHandler(effective);
    }
}

- (void)modalScrimTapped {
    [self dismissActiveComposer];
}

- (void)modalScrimSwallowPan:(UIPanGestureRecognizer *)pan {
    (void)pan;
}

- (void)dismissActiveComposer {
    [self dismissInputsOnInlineViewController:self.inlineStack.lastObject];
    if (self.showingThread && self.threadController) {
        [self.threadController dismissActiveComposer];
        return;
    }
    self.composerEditing = NO;
    [self.composer resign];
    [self setEmojiDrawerOpen:NO animated:YES];
    [self updateComposerModalStateAnimated:YES];
    [self evaluateAutoHideComposerAnimated:YES];
}

- (void)openEmojiPickerForAutomation {
    [self resetComposerToDefault];
    [self.composer setText:@"[doge]"];
    [self.composer resign];
    [self setEmojiDrawerOpen:YES animated:NO];
    [self.view layoutIfNeeded];
    BNTrace(@"comments emoji_open_autotest");
}

- (NSInteger)resolvedCommentSlot {
    BNAccountSession *session = [BNAccountSession sharedSession];
    if (self.selectedCommentSlot >= 0) {
        return self.selectedCommentSlot;
    }
    BNAccountSlotInfo *defaultInfo = [session slotInfoAtIndex:session.defaultCommentSlot];
    if (defaultInfo.loggedIn && !defaultInfo.expired) {
        return defaultInfo.slot;
    }
    BNAccountSlotInfo *firstLive = [session loggedInSlots].firstObject;
    if (firstLive) return firstLive.slot;
    return session.mainSlot;
}

- (void)syncComposerAccountButton {
    BNAccountSession *session = [BNAccountSession sharedSession];
    NSInteger targetSlot = [self resolvedCommentSlot];
    BNAccountSlotInfo *info = [session slotInfoAtIndex:targetSlot];
    BOOL show = (session.loggedInCount > 0 || (self.selectedCommentSlot >= 0 && info.expired));
    [self.composer configureSenderAccount:info showAvatar:show];
}

- (void)openAccountSelectorPopover {
    if (self.accountPopover) {
        [self.accountPopover dismissAnimated:YES];
        self.accountPopover = nil;
        return;
    }
    CGRect anchor = [self.composer accountButtonFrameInView:self.view];
    if (CGRectIsEmpty(anchor)) return;
    [self.view bringSubviewToFront:self.composer];
    NSInteger currentSlot = [self resolvedCommentSlot];
    __weak typeof(self) weakSelf = self;
    self.accountPopover = [BNCommentAccountPopoverView presentInView:self.view
                                                          anchorRect:anchor
                                                        selectedSlot:currentSlot
                                                       selectHandler:^(NSInteger slot) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.selectedCommentSlot = slot;
        [self syncComposerAccountButton];
    } addAccountHandler:^(NSInteger targetSlot) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        UIViewController *host = self.view.window.rootViewController ?: self;
        [BNLoginViewController presentFromViewController:host targetSlot:targetSlot completion:^(BOOL loggedIn) {
            __strong typeof(weakSelf) innerSelf = weakSelf;
            if (!innerSelf) return;
            if (loggedIn) {
                innerSelf.selectedCommentSlot = targetSlot;
            }
            [innerSelf syncComposerAccountButton];
        }];
    } dismissHandler:^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self) self.accountPopover = nil;
    }];
}

- (void)removeLocalCommentWithRpid:(long long)rpid {
    if (rpid <= 0) return;
    NSMutableArray<BNComment *> *updated = [self.comments mutableCopy] ?: [NSMutableArray array];
    NSUInteger idx = [updated indexOfObjectPassingTest:^BOOL(BNComment *obj, NSUInteger i, BOOL *stop) {
        (void)i; (void)stop;
        return obj.rpid == rpid;
    }];
    if (idx == NSNotFound) return;
    [updated removeObjectAtIndex:idx];
    self.comments = updated.copy;
    self.total = MAX(0LL, self.total - 1);
    self.totalHint = MAX(0LL, self.totalHint - 1);
    [self updateHeader];
    [self updateFooter];
    if (!self.skeleton && [self.tableView numberOfSections] > 1 && (NSInteger)idx < [self.tableView numberOfRowsInSection:1]) {
        [self.tableView deleteRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:(NSInteger)idx inSection:1]]
                              withRowAnimation:UITableViewRowAnimationAutomatic];
    } else {
        [self.tableView reloadData];
    }
}

- (void)syncSubReplyDeletedForRoot:(long long)rootRpid replyRpid:(long long)replyRpid {
    if (rootRpid <= 0) return;
    NSUInteger idx = [self.comments indexOfObjectPassingTest:^BOOL(BNComment *obj, NSUInteger i, BOOL *stop) {
        (void)i; (void)stop;
        return obj.rpid == rootRpid;
    }];
    if (idx == NSNotFound) return;
    BNComment *root = self.comments[idx];
    root.replyCount = MAX(0LL, root.replyCount - 1);
    if (replyRpid > 0 && root.previewReplies.count > 0) {
        NSMutableArray<BNComment *> *filtered = [NSMutableArray arrayWithCapacity:root.previewReplies.count];
        for (BNComment *sub in root.previewReplies) {
            if (sub.rpid != replyRpid) [filtered addObject:sub];
        }
        root.previewReplies = filtered.copy;
    }
    [self reloadComment:root];
}

- (void)deleteComment:(BNComment *)comment usingSlot:(NSInteger)ownerSlot {
    if (!comment || comment.rpid <= 0) return;
    BNAccountSlotInfo *owner = [[BNAccountSession sharedSession] slotInfoAtIndex:ownerSlot];
    NSString *ownerName = owner.uname.length ? owner.uname : (owner.isMain ? @"主账号" : @"副账号");
    if (!owner || !owner.loggedIn || owner.expired) {
        BNShowToast([NSString stringWithFormat:@"「%@」登录已失效，请前往设置重新扫码", ownerName], YES);
        return;
    }
    long long targetRpid = comment.rpid;
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] deleteCommentOid:self.oid
                                        replyType:self.replyType
                                             rpid:targetRpid
                                      accountSlot:ownerSlot
                                       completion:^(long long rpid, NSError *error) {
        (void)rpid;
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (error) {
            BOOL risk = [error.userInfo[BNErrorRiskControlKey] boolValue];
            BOOL authExpired = [error.userInfo[BNErrorAuthExpiredKey] boolValue];
            NSString *msg = nil;
            if (authExpired) {
                msg = [NSString stringWithFormat:@"「%@」登录已失效，请前往设置重新扫码", ownerName];
            } else if (risk) {
                msg = [NSString stringWithFormat:@"「%@」%@（未自动切号）", ownerName, error.localizedDescription ?: @"操作受限"];
            } else {
                msg = error.localizedDescription ?: @"删除失败，请重试";
            }
            BNShowToast(msg, YES);
            return;
        }
        [self removeLocalCommentWithRpid:targetRpid];
        BNShowToast([NSString stringWithFormat:@"已使用「%@」删除评论", ownerName], NO);
    }];
}

- (void)beginReplyToComment:(BNComment *)comment {
    if (!comment || comment.rpid <= 0 || self.modalActive) return;
    if ([BNAccountSession sharedSession].loggedInCount == 0) {
        if (self.loginHandler) self.loginHandler();
        return;
    }
    self.activeReply = comment;
    NSString *context = [NSString stringWithFormat:@"回复 @%@", comment.uname.length ? comment.uname : @"用户"];
    [self.composer configureWithContext:context placeholder:@"写回复…"];
    self.composer.hidden = NO;
    self.composerHeight.constant = self.composer.preferredHeight;
    self.composerEditing = YES;
    [self evaluateAutoHideComposerAnimated:YES];
    [self setEmojiDrawerOpen:NO animated:YES];
    [self.view layoutIfNeeded];
    BNTrace(@"comments composer_show view=%@ composer=%@", NSStringFromCGRect(self.view.frame), NSStringFromCGRect(self.composer.frame));
    [self.composer focus];
}

- (void)cancelReplyTarget {
    [self.accountPopover dismissAnimated:NO];
    self.accountPopover = nil;
    [self.composer clear];
    [self resetComposerToDefault];
    [self closeInputAccessories];
}

- (void)sendReplyTextIfPossible {
    NSString *text = self.composer.text;
    if (text.length) [self sendMessage:text];
}

- (void)sendMessage:(NSString *)text {
    if (!text.length) return;
    BNAccountSession *session = [BNAccountSession sharedSession];
    if (session.loggedInCount == 0) {
        if (self.loginHandler) self.loginHandler();
        return;
    }
    NSInteger sendSlot = [self resolvedCommentSlot];
    BNAccountSlotInfo *sender = [session slotInfoAtIndex:sendSlot];
    if (!sender || !sender.loggedIn || sender.expired) {
        NSString *name = sender.uname.length ? sender.uname : (sender.isMain ? @"主账号" : @"副账号");
        BNShowToast([NSString stringWithFormat:@"「%@」登录已失效，请点击头像切换或重新扫码", name], YES);
        return;
    }
    long long senderMid = sender.mid;
    NSString *senderUname = sender.uname.length ? [sender.uname copy] : @"我";
    NSString *senderFace = [sender.face copy] ?: @"";

    BNComment *comment = self.activeReply;
    long long root = comment ? comment.rpid : 0;
    long long parent = comment ? comment.rpid : 0;
    [self.accountPopover dismissAnimated:YES];
    self.accountPopover = nil;
    [self.composer setSending:YES];
    BNTrace(@"comments send_begin slot=%ld root=%lld parent=%lld chars=%lu",
            (long)sendSlot, root, parent, (unsigned long)text.length);
    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] sendCommentReplyOid:self.oid
                                           replyType:self.replyType
                                                root:root
                                              parent:parent
                                             message:text
                                         accountSlot:sendSlot
                                          completion:^(long long rpid, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self.composer setSending:NO];
        if (error || rpid <= 0) {
            BNTrace(@"comments send_failed slot=%ld error=%@", (long)sendSlot, error.localizedDescription ?: @"");
            BOOL risk = [error.userInfo[BNErrorRiskControlKey] boolValue];
            BOOL authExpired = [error.userInfo[BNErrorAuthExpiredKey] boolValue];
            NSString *toastMsg = nil;
            if (authExpired) {
                toastMsg = [NSString stringWithFormat:@"「%@」登录已失效，请前往设置重新扫码", senderUname];
                [self syncComposerAccountButton];
            } else if (risk) {
                toastMsg = [NSString stringWithFormat:@"「%@」%@（未自动切号）",
                            senderUname, error.localizedDescription ?: @"触发风控限制"];
            } else {
                toastMsg = error.localizedDescription ?: @"发送失败，请重试";
            }
            BNShowToast(toastMsg, YES);
            return;
        }
        NSDictionary *dictionary = @{
            @"rpid": @(rpid), @"oid": @(self.oid), @"root": @(root),
            @"parent": @(parent), @"mid": @(senderMid),
            @"uname": senderUname, @"avatar": senderFace,
            @"message": text, @"reply_body": text, @"time_text": @"刚刚",
            @"ctime": @([[NSDate date] timeIntervalSince1970]),
            @"like": @0, @"reply_count": @0, @"level": @(-1), @"is_senior": @NO, @"is_up": @(self.upperMid > 0 && senderMid == self.upperMid), @"is_top": @NO,
            @"liked": @NO, @"hated": @NO, @"emojis": @[], @"pictures": @[], @"replies": @[],
        };
        BNComment *posted = [[BNComment alloc] initWithDictionary:dictionary];
        if (comment) {
            comment.replyCount += 1;
            if (posted) {
                NSMutableArray *previews = [comment.previewReplies mutableCopy] ?: [NSMutableArray array];
                if (previews.count < 3) [previews addObject:posted];
                comment.previewReplies = previews.copy;
            }
            [self reloadComment:comment];
        } else if (posted) {
            NSMutableArray<BNComment *> *updated = [NSMutableArray arrayWithObject:posted];
            [updated addObjectsFromArray:self.comments ?: @[]];
            self.comments = updated.copy;
            self.total += 1;
            self.totalHint = MAX(self.totalHint, self.total);
            self.failed = NO;
            [self updateHeader];
            [self updateFooter];
            if (!self.skeleton && [self.tableView numberOfRowsInSection:1] + 1 == (NSInteger)self.comments.count) {
                [self.tableView insertRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:1]]
                                      withRowAnimation:UITableViewRowAnimationAutomatic];
            } else {
                [self.tableView reloadData];
            }
            if (self.comments.count > 0) {
                [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]
                                      atScrollPosition:UITableViewScrollPositionTop
                                              animated:YES];
            }
        }
        self.selectedCommentSlot = -1;
        [self syncComposerAccountButton];
        [self.composer clear];
        [self resetComposerToDefault];
        [self closeInputAccessories];
        BNTrace(@"comments send_ok slot=%ld rpid=%lld root=%lld", (long)sendSlot, rpid, root);
    }];
}

- (NSArray<UIView *> *)mainPanelViews {
    return @[self.titleLabel, self.countLabel, self.hotButton, self.latestButton, self.sortUnderline, self.headerDivider, self.tableView, self.composer];
}

- (void)setMainPanelHidden:(BOOL)hidden {
    if (hidden) {
        self.titleLabel.hidden = YES;
        self.countLabel.hidden = YES;
        self.hotButton.hidden = YES;
        self.latestButton.hidden = YES;
        self.headerDivider.hidden = YES;
        self.sortUnderline.hidden = YES;
        self.tableView.hidden = YES;
        self.composer.hidden = YES;
    } else {
        self.tableView.hidden = NO;
        self.composer.hidden = NO;
        [self updateHeaderChromeMode];
        [self updateSortButtons];
        [self evaluateAutoHideComposerAnimated:NO];
    }
}

- (void)setMainPanelTransform:(CGAffineTransform)transform alpha:(CGFloat)alpha {
    for (UIView *v in [self mainPanelViews]) {
        if (v == self.composer && self.composerTucked) {
            continue;
        }
        v.transform = transform;
        v.alpha = alpha;
    }
}

- (UIColor *)resolvedThreadBackgroundColor {
    UIColor *hostBg = self.view.superview.backgroundColor;
    if (hostBg && ![hostBg isEqual:UIColor.clearColor]) {
        CGFloat alpha = 0.0;
        if ([hostBg getRed:NULL green:NULL blue:NULL alpha:&alpha] && alpha > 0.9) {
            return hostBg;
        }
    }
    return [[BNTheme sharedTheme] color:BNColorRoleBackground];
}

- (BOOL)showingInlineImage {
    return [self hasActiveImageViewer];
}

- (nullable UIViewController *)hostViewControllerInPanelNav:(nullable BNPanelNavigationController *)panelNav {
    if (!panelNav) return nil;
    UIViewController *cur = self;
    while (cur) {
        if ([panelNav.viewControllers containsObject:cur]) return cur;
        cur = cur.parentViewController;
    }
    return nil;
}

- (NSArray<UIViewController *> *)panelStackControllersAboveHost:(nullable BNPanelNavigationController *)panelNav {
    UIViewController *host = [self hostViewControllerInPanelNav:panelNav];
    if (!host) return @[];
    NSUInteger idx = [panelNav.viewControllers indexOfObject:host];
    if (idx == NSNotFound || idx + 1 >= panelNav.viewControllers.count) return @[];
    return [panelNav.viewControllers subarrayWithRange:NSMakeRange(idx + 1, panelNav.viewControllers.count - (idx + 1))];
}

- (BOOL)hasActiveImageViewer {
    for (UIViewController *child in self.childViewControllers) {
        if ([child isKindOfClass:[BNImageViewerViewController class]]) return YES;
    }
    for (UIViewController *child in self.threadController.childViewControllers) {
        if ([child isKindOfClass:[BNImageViewerViewController class]]) return YES;
    }
    for (UIViewController *vc in self.inlineStack) {
        for (UIViewController *child in vc.childViewControllers) {
            if ([child isKindOfClass:[BNImageViewerViewController class]]) return YES;
        }
    }
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav) {
        for (UIViewController *vc in [self panelStackControllersAboveHost:panelNav]) {
            for (UIViewController *child in vc.childViewControllers) {
                if ([child isKindOfClass:[BNImageViewerViewController class]]) return YES;
            }
        }
    }
    return NO;
}

- (BOOL)showingThread {
    if (_showingThread) return YES;
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (!panelNav) return NO;
    for (UIViewController *vc in [self panelStackControllersAboveHost:panelNav]) {
        if ([vc isKindOfClass:[BNCommentDetailViewController class]]) {
            return YES;
        }
    }
    return NO;
}

- (void)showRepliesForComment:(BNComment *)comment {
    [self showRepliesForComment:comment targetReply:nil];
}

- (void)showRepliesForComment:(BNComment *)comment targetReply:(nullable BNComment *)targetReply {
    BNTrace(@"comments thread_request rpid=%lld target=%lld showing=%d",
            comment.rpid, targetReply ? targetReply.rpid : 0, self.showingThread);
    if (!comment || comment.rpid <= 0 || self.modalActive) return;

    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav) {
        if (panelNav.animatingTransition) return;
        [self closeInputAccessories];
        BNCommentDetailViewController *thread = [[BNCommentDetailViewController alloc] initWithComment:comment
                                                                                                 oid:self.oid
                                                                                           replyType:self.replyType
                                                                                            upperMid:self.upperMid];
        thread.inlineMode = YES;
        if (targetReply && targetReply.rpid > 0) {
            thread.targetReply = targetReply;
        }
        self.pendingReloadThreadComment = comment;
        self.pushedThreadController = thread;
        __weak typeof(self) weakSelf = self;
        thread.inlineBackHandler = ^{
            BNPanelNavigationController *nav = weakSelf.bn_panelNavigationController;
            if (nav && nav.viewControllers.count > 1) {
                [nav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
            } else {
                [weakSelf closeReplyThread];
            }
        };
        thread.openUserSpaceHandler = ^(long long mid, NSString *uname, NSString * _Nullable avatar) {
            [weakSelf openUserSpaceMid:mid name:uname avatar:avatar];
        };
        thread.openSearchKeywordHandler = ^(NSString *keyword) {
            [weakSelf showInlineSearchWithKeyword:keyword];
        };
        thread.rootCommentDeletedHandler = ^(long long rpid) {
            [weakSelf removeLocalCommentWithRpid:rpid];
        };
        thread.subReplyDeletedHandler = ^(long long rootRpid, long long replyRpid) {
            [weakSelf syncSubReplyDeletedForRoot:rootRpid replyRpid:replyRpid];
        };
        BOOL animated = ![BNTheme sharedTheme].reduceMotion;
        [panelNav pushViewController:thread animated:animated];
        if (thread.isViewLoaded) {
            thread.view.backgroundColor = [self resolvedThreadBackgroundColor];
            thread.view.opaque = YES;
        }
        BNTrace(@"comments thread_open_panel rpid=%lld count=%lld offset=%.0f",
                comment.rpid, comment.replyCount, self.tableView.contentOffset.y);
        NSString *inlineReply = BNAutomationAction(@"BN_INLINE_REPLY_OPEN");
        if (inlineReply.length) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [thread autotestOpenComposerWithText:inlineReply];
            });
        }
        if ([BNAutomationAction(@"BN_INLINE_AUTO_BACK") isEqualToString:@"1"]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                [self closeReplyThread];
            });
        }
        return;
    }

    if (self.showingThread || self.showingInlineSearch || self.animatingThreadTransition) return;
    self.savedListOffset = self.tableView.contentOffset.y;
    self.showingThread = YES;
    [self closeInputAccessories];
    self.composerHeight.constant = 0;

    BNCommentDetailViewController *thread = [[BNCommentDetailViewController alloc] initWithComment:comment
                                                                                             oid:self.oid
                                                                                       replyType:self.replyType
                                                                                        upperMid:self.upperMid];
    thread.inlineMode = YES;
    if (targetReply && targetReply.rpid > 0) {
        thread.targetReply = targetReply;
    }
    __weak typeof(self) weakSelf = self;
    thread.inlineBackHandler = ^{ [weakSelf closeReplyThread]; };
    thread.composerModalStateChangedHandler = ^(BOOL active) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.threadModalActive = active;
        [self updateReportedModalState];
    };
    thread.openUserSpaceHandler = ^(long long mid, NSString *uname, NSString * _Nullable avatar) {
        [weakSelf openUserSpaceMid:mid name:uname avatar:avatar];
    };
    thread.openSearchKeywordHandler = ^(NSString *keyword) {
        [weakSelf showInlineSearchWithKeyword:keyword];
    };
    thread.rootCommentDeletedHandler = ^(long long rpid) {
        [weakSelf removeLocalCommentWithRpid:rpid];
    };
    thread.subReplyDeletedHandler = ^(long long rootRpid, long long replyRpid) {
        [weakSelf syncSubReplyDeletedForRoot:rootRpid replyRpid:replyRpid];
    };
    self.threadController = thread;
    self.threadRoot = comment;
    [self addChildViewController:thread];
    thread.view.translatesAutoresizingMaskIntoConstraints = NO;
    thread.view.backgroundColor = [self resolvedThreadBackgroundColor];
    [self.view addSubview:thread.view];
    [NSLayoutConstraint activateConstraints:@[
        [thread.view.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [thread.view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [thread.view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [thread.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
    [thread didMoveToParentViewController:self];
    [self.view layoutIfNeeded];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(threadPan:)];
    pan.delegate = self;
    [thread.view addGestureRecognizer:pan];
    self.threadPanGesture = pan;

    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    BOOL animated = ![BNTheme sharedTheme].reduceMotion;
    if (animated) {
        self.animatingThreadTransition = YES;
        thread.view.transform = CGAffineTransformMakeTranslation(width, 0);
        [UIView animateWithDuration:BNMotionPanel delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
            thread.view.transform = CGAffineTransformIdentity;
            [self setMainPanelTransform:CGAffineTransformMakeTranslation(-width * 0.12, 0) alpha:0.86];
        } completion:^(BOOL finished) {
            (void)finished;
            self.animatingThreadTransition = NO;
            [self setMainPanelTransform:CGAffineTransformIdentity alpha:1.0];
            [self setMainPanelHidden:YES];
        }];
    } else {
        [self setMainPanelHidden:YES];
    }
    BNTrace(@"comments thread_open rpid=%lld count=%lld offset=%.0f",
          comment.rpid, comment.replyCount, self.savedListOffset);
    NSString *inlineReply = BNAutomationAction(@"BN_INLINE_REPLY_OPEN");
    if (inlineReply.length) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [thread autotestOpenComposerWithText:inlineReply];
        });
    }
    if ([BNAutomationAction(@"BN_INLINE_AUTO_BACK") isEqualToString:@"1"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            [self closeReplyThread];
        });
    }
}

- (void)closeReplyThread {
    [self closeReplyThreadAnimated:![BNTheme sharedTheme].reduceMotion];
}

- (void)closeReplyThreadAnimated:(BOOL)animated {
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && !self.threadController) {
        UIViewController *host = [self hostViewControllerInPanelNav:panelNav];
        NSArray<UIViewController *> *above = [self panelStackControllersAboveHost:panelNav];
        if (above.count > 0 && host) {
            if (animated && above.count == 1 && [above.lastObject isKindOfClass:[BNCommentDetailViewController class]]) {
                [panelNav popViewControllerAnimated:YES];
            } else {
                for (UIViewController *vc in above) {
                    if ([vc isKindOfClass:[BNCommentDetailViewController class]]) {
                        while (panelNav.topViewController && panelNav.topViewController != host && [panelNav.viewControllers containsObject:host]) {
                            if (![panelNav popViewControllerAnimated:NO]) break;
                        }
                        break;
                    }
                }
            }
        }
        self.pushedThreadController = nil;
        return;
    }

    if (self.showingInlineSearch) {
        [self closeAllInlineViewControllersAnimated:NO];
    }
    if (!self.showingThread || !self.threadController) return;
    if (animated && self.animatingThreadTransition) return;
    BNCommentDetailViewController *thread = self.threadController;
    [thread.view.layer removeAllAnimations];
    for (UIView *v in [self mainPanelViews]) {
        [v.layer removeAllAnimations];
    }
    BNComment *threadRoot = self.threadRoot;
    for (UIViewController *child in [thread.childViewControllers copy]) {
        if ([child isKindOfClass:[BNImageViewerViewController class]]) {
            [(BNImageViewerViewController *)child dismissViewerAnimated:NO];
        }
    }
    [thread dismissActiveComposer];
    self.threadModalActive = NO;
    self.showingThread = NO;
    [self updateReportedModalState];

    [self setMainPanelHidden:NO];
    [self resetComposerToDefault];
    if (threadRoot) [self reloadComment:threadRoot];
    [self.view layoutIfNeeded];
    CGFloat maxOffset = MAX(0, self.tableView.contentSize.height - CGRectGetHeight(self.tableView.bounds));
    self.tableView.contentOffset = CGPointMake(0, MIN(MAX(0, self.savedListOffset), maxOffset));

    void (^finalize)(void) = ^{
        self.animatingThreadTransition = NO;
        self.threadController = nil;
        self.threadRoot = nil;
        self.threadPanGesture = nil;
        [self setMainPanelTransform:CGAffineTransformIdentity alpha:1.0];
        [thread willMoveToParentViewController:nil];
        [thread.view removeFromSuperview];
        [thread removeFromParentViewController];
        BNTrace(@"comments thread_close offset=%.0f", self.tableView.contentOffset.y);
    };

    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    if (animated && width > 1.0) {
        self.animatingThreadTransition = YES;
        CGFloat currentX = MAX(0, thread.view.transform.tx);
        CGFloat progress = MIN(1.0, currentX / width);
        [self setMainPanelTransform:CGAffineTransformMakeTranslation(-width * 0.12 * (1.0 - progress), 0)
                              alpha:(0.86 + 0.14 * progress)];
        [UIView animateWithDuration:BNMotionRelease delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
            thread.view.transform = CGAffineTransformMakeTranslation(width, 0);
            [self setMainPanelTransform:CGAffineTransformIdentity alpha:1.0];
        } completion:^(BOOL finished) {
            (void)finished;
            finalize();
        }];
    } else {
        finalize();
    }
}

#pragma mark - Inline mini-window navigation stack

- (BOOL)showingInlineSearch {
    if (self.inlineStack.count > 0) return YES;
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (!panelNav) return NO;
    for (UIViewController *vc in [self panelStackControllersAboveHost:panelNav]) {
        if (![vc isKindOfClass:[BNCommentDetailViewController class]]) {
            return YES;
        }
    }
    return NO;
}

- (NSUInteger)inlineStackCount {
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && self.inlineStack.count == 0) {
        return [self panelStackControllersAboveHost:panelNav].count;
    }
    return self.inlineStack.count;
}

- (BOOL)showingInlineVideo {
    for (UIViewController *vc in self.inlineStack) {
        if ([vc isKindOfClass:[BNVideoDetailViewController class]]) return YES;
    }
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav) {
        for (UIViewController *vc in [self panelStackControllersAboveHost:panelNav]) {
            if ([vc isKindOfClass:[BNVideoDetailViewController class]]) return YES;
        }
    }
    return NO;
}

- (BOOL)showingInlineFullscreen {
    for (UIViewController *vc in self.inlineStack) {
        if ([vc isKindOfClass:[BNVideoDetailViewController class]]) {
            BNVideoDetailViewController *detail = (BNVideoDetailViewController *)vc;
            if (detail.isFullscreen || detail.isTransitioningOrInteractiveFullscreen) return YES;
        }
    }
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav) {
        for (UIViewController *vc in [self panelStackControllersAboveHost:panelNav]) {
            if ([vc isKindOfClass:[BNVideoDetailViewController class]]) {
                BNVideoDetailViewController *detail = (BNVideoDetailViewController *)vc;
                if (detail.isFullscreen || detail.isTransitioningOrInteractiveFullscreen) return YES;
            }
        }
    }
    return NO;
}

- (void)pauseAllInlineVideos {
    for (UIViewController *vc in self.inlineStack) {
        if ([vc isKindOfClass:[BNVideoDetailViewController class]]) {
            [(BNVideoDetailViewController *)vc pausePlaybackForInlineStack];
        }
    }
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav) {
        for (UIViewController *vc in [self panelStackControllersAboveHost:panelNav]) {
            if ([vc isKindOfClass:[BNVideoDetailViewController class]]) {
                [(BNVideoDetailViewController *)vc pausePlaybackForInlineStack];
            }
        }
    }
}

- (void)dismissInputsOnInlineViewController:(nullable UIViewController *)vc {
    if (!vc) return;
    if ([vc isKindOfClass:[BNSearchViewController class]]) {
        [(BNSearchViewController *)vc dismissActiveInput];
    } else if ([vc isKindOfClass:[BNUserSpaceViewController class]]) {
        [(BNUserSpaceViewController *)vc dismissActiveInput];
    } else if ([vc isKindOfClass:[BNVideoDetailViewController class]]) {
        [(BNVideoDetailViewController *)vc dismissActiveInlineInputs];
    } else if ([vc isKindOfClass:[BNCommentDetailViewController class]]) {
        [(BNCommentDetailViewController *)vc dismissActiveComposer];
    } else if ([vc respondsToSelector:@selector(panelDismissActiveInputs)]) {
        [(id<BNPanelContentController>)vc panelDismissActiveInputs];
    } else if (vc.isViewLoaded) {
        [vc.view endEditing:YES];
    }
}

- (BOOL)inlineViewControllerHasBlocker:(nullable UIViewController *)vc atPointInWindow:(CGPoint)pointInWindow {
    if (!vc) return NO;
    if ([vc isKindOfClass:[BNSearchViewController class]]) {
        return [(BNSearchViewController *)vc hasHorizontalSwipeBlockerAtPointInWindow:pointInWindow];
    }
    if ([vc isKindOfClass:[BNUserSpaceViewController class]]) {
        return [(BNUserSpaceViewController *)vc hasHorizontalSwipeBlockerAtPointInWindow:pointInWindow];
    }
    if ([vc isKindOfClass:[BNVideoDetailViewController class]]) {
        return [(BNVideoDetailViewController *)vc hasInlineStackSwipeBlockerAtPointInWindow:pointInWindow];
    }
    return NO;
}

- (void)attachInlinePanGestureToViewController:(nullable UIViewController *)vc {
    if (self.inlineSearchPanGesture.view && self.inlineSearchPanGesture.view != vc.view) {
        [self.inlineSearchPanGesture.view removeGestureRecognizer:self.inlineSearchPanGesture];
    }
    if (!vc) return;
    if (!self.inlineSearchPanGesture) {
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(inlineSearchPan:)];
        pan.maximumNumberOfTouches = 1;
        pan.cancelsTouchesInView = YES;
        pan.delaysTouchesBegan = NO;
        pan.delegate = self;
        self.inlineSearchPanGesture = pan;
    }
    if (self.inlineSearchPanGesture.view != vc.view) {
        [vc.view addGestureRecognizer:self.inlineSearchPanGesture];
    }
}

- (void)setInlineUnderlyingHidden:(BOOL)hidden underViewController:(nullable UIViewController *)underVC {
    if (underVC) {
        underVC.view.hidden = hidden;
    } else if (self.showingThread && self.threadController) {
        self.threadController.view.hidden = hidden;
    } else {
        [self setMainPanelHidden:hidden];
    }
}

- (void)setInlineUnderlyingTransform:(CGAffineTransform)transform
                               alpha:(CGFloat)alpha
                 underViewController:(nullable UIViewController *)underVC {
    if (underVC) {
        underVC.view.transform = transform;
        underVC.view.alpha = alpha;
    } else if (self.showingThread && self.threadController) {
        self.threadController.view.transform = transform;
        self.threadController.view.alpha = alpha;
    } else {
        [self setMainPanelTransform:transform alpha:alpha];
    }
}

- (void)restoreMainListOffsetIfNeededForInlineSearch {
    if (self.showingThread || self.inlineStack.count > 0) return;
    [self setMainPanelHidden:NO];
    [self resetComposerToDefault];
    [self.view layoutIfNeeded];
    CGFloat maxOffset = MAX(0, self.tableView.contentSize.height - CGRectGetHeight(self.tableView.bounds));
    self.tableView.contentOffset = CGPointMake(0, MIN(MAX(0, self.savedSearchListOffset), maxOffset));
}

- (void)pushInlineViewController:(UIViewController *)vc animated:(BOOL)animated {
    if (!vc || self.animatingInlineSearchTransition) return;
    if (self.detachedFullscreenInlineVC &&
        [self.detachedFullscreenInlineVC isKindOfClass:[BNUserSpaceViewController class]] &&
        self.inlineSpaceFullscreenHandler) {
        self.inlineSpaceFullscreenHandler((BNUserSpaceViewController *)self.detachedFullscreenInlineVC, NO);
    }
    if (self.inlineStack.count >= 6) {
        UIViewController *evicted = self.inlineStack[1];
        [self dismissInputsOnInlineViewController:evicted];
        if ([evicted isKindOfClass:[BNVideoDetailViewController class]]) {
            [(BNVideoDetailViewController *)evicted teardownForInlineDismiss];
        }
        [self.inlineStack removeObjectAtIndex:1];
        [evicted willMoveToParentViewController:nil];
        [evicted.view removeFromSuperview];
        [evicted removeFromParentViewController];
    }

    UIViewController *prevVC = self.inlineStack.lastObject;
    if (!prevVC && !self.showingThread) {
        self.savedSearchListOffset = self.tableView.contentOffset.y;
        self.composerHeight.constant = 0;
    }
    if (prevVC) {
        [self dismissInputsOnInlineViewController:prevVC];
        if ([prevVC isKindOfClass:[BNVideoDetailViewController class]]) {
            [(BNVideoDetailViewController *)prevVC pausePlaybackForInlineStack];
        }
    } else {
        [self closeInputAccessories];
        [self.threadController dismissActiveComposer];
    }

    if ([vc isKindOfClass:[BNVideoDetailViewController class]]) {
        if (self.willPresentInlineVideoHandler) {
            self.willPresentInlineVideoHandler();
        }
        [self pauseAllInlineVideos];
        [(BNVideoDetailViewController *)vc beginDeferredInlinePushTransition];
    }

    self.inlineSearchInteractiveDismissing = NO;
    [self addChildViewController:vc];
    vc.view.translatesAutoresizingMaskIntoConstraints = NO;
    vc.view.backgroundColor = [self resolvedThreadBackgroundColor];
    [self.view addSubview:vc.view];
    [NSLayoutConstraint activateConstraints:@[
        [vc.view.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [vc.view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [vc.view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [vc.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
    [vc didMoveToParentViewController:self];
    [self.inlineStack addObject:vc];
    [self attachInlinePanGestureToViewController:vc];
    [self updateReportedModalState];
    [self.view layoutIfNeeded];

    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    BOOL doAnimate = animated && width > 1.0 && self.view.window != nil;
    if (doAnimate) {
        self.animatingInlineSearchTransition = YES;
        vc.view.transform = CGAffineTransformMakeTranslation(width, 0.0);
        vc.view.layer.shadowColor = UIColor.blackColor.CGColor;
        vc.view.layer.shadowOffset = CGSizeMake(-3.0, 0.0);
        vc.view.layer.shadowOpacity = 0.16f;
        vc.view.layer.shadowRadius = 10.0f;
        vc.view.layer.shadowPath = [UIBezierPath bezierPathWithRect:vc.view.bounds].CGPath;
        BNTrace(@"comments inline_push dur=%.2f damping=%.2f class=%@",
                BNMotionPage, BNMotionSpringDamping, NSStringFromClass(vc.class));
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [UIView animateWithDuration:BNMotionPage
                                  delay:0
                 usingSpringWithDamping:BNMotionSpringDamping
                  initialSpringVelocity:0.0
                                options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction
                             animations:^{
                vc.view.transform = CGAffineTransformIdentity;
                [self setInlineUnderlyingTransform:CGAffineTransformMakeTranslation(-width * BNMotionParallaxRatio, 0.0)
                                             alpha:1.0
                               underViewController:prevVC];
            } completion:^(BOOL finished) {
                (void)finished;
                vc.view.layer.shadowOpacity = 0.0f;
                vc.view.layer.shadowPath = NULL;
                self.animatingInlineSearchTransition = NO;
                [self setInlineUnderlyingTransform:CGAffineTransformIdentity alpha:1.0 underViewController:prevVC];
                if (self.inlineStack.lastObject == vc) {
                    [self setInlineUnderlyingHidden:YES underViewController:prevVC];
                }
                if ([vc isKindOfClass:[BNVideoDetailViewController class]]) {
                    [(BNVideoDetailViewController *)vc finishDeferredInlinePushTransition];
                }
            }];
        });
    } else {
        [self setInlineUnderlyingHidden:YES underViewController:prevVC];
        if ([vc isKindOfClass:[BNVideoDetailViewController class]]) {
            [(BNVideoDetailViewController *)vc finishDeferredInlinePushTransition];
        }
    }
}

- (void)showInlineSearchWithKeyword:(NSString *)keyword {
    NSString *cleanKW = [keyword ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!cleanKW.length) return;
    if (self.externalOpenSearchHandler) {
        self.externalOpenSearchHandler(cleanKW);
        return;
    }
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav) {
        if (panelNav.animatingTransition) return;
        [self closeInputAccessories];
        [self dismissInputsOnInlineViewController:panelNav.topViewController];
        if ([panelNav.topViewController isKindOfClass:[BNSearchViewController class]]) {
            [(BNSearchViewController *)panelNav.topViewController searchKeyword:cleanKW];
            return;
        }
        BNSearchViewController *search = [BNSearchViewController new];
        search.inlineMode = YES;
        __weak typeof(self) weakSelf = self;
        search.inlineBackgroundColorProvider = ^UIColor *{
            __strong typeof(weakSelf) self = weakSelf;
            return self ? [self resolvedThreadBackgroundColor] : [[BNTheme sharedTheme] color:BNColorRoleBackground];
        };
        search.inlineBackHandler = ^{
            BNPanelNavigationController *nav = weakSelf.bn_panelNavigationController;
            if (nav && nav.viewControllers.count > 1) {
                [nav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
            } else {
                [weakSelf popTopInlineViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
            }
        };
        search.userSelectionHandler = ^(long long mid, NSString *name, NSString * _Nullable avatar) {
            [weakSelf pushInlineUserSpaceWithMid:mid name:name avatar:avatar];
        };
        search.videoSelectionHandler = ^(BNVideo *video) {
            [weakSelf pushInlineVideoDetailWithVideo:video];
        };
        [panelNav pushViewController:search animated:![BNTheme sharedTheme].reduceMotion];
        if (search.isViewLoaded) {
            search.view.backgroundColor = [self resolvedThreadBackgroundColor];
            search.view.opaque = YES;
        }
        [search searchKeyword:cleanKW];
        BNTrace(@"comments panel_inline_search_open kw=%@ stack=%lu", cleanKW, (unsigned long)panelNav.viewControllers.count);
        return;
    }

    if (self.animatingInlineSearchTransition) return;
    [self closeInputAccessories];
    [self.threadController dismissActiveComposer];
    if ([self.inlineStack.lastObject isKindOfClass:[BNSearchViewController class]]) {
        [(BNSearchViewController *)self.inlineStack.lastObject searchKeyword:cleanKW];
        return;
    }

    BNSearchViewController *search = [BNSearchViewController new];
    search.inlineMode = YES;
    __weak typeof(self) weakSelf = self;
    search.inlineBackgroundColorProvider = ^UIColor *{
        __strong typeof(weakSelf) self = weakSelf;
        return self ? [self resolvedThreadBackgroundColor] : [[BNTheme sharedTheme] color:BNColorRoleBackground];
    };
    search.inlineBackHandler = ^{
        [weakSelf popTopInlineViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
    };
    search.userSelectionHandler = ^(long long mid, NSString *name, NSString * _Nullable avatar) {
        [weakSelf pushInlineUserSpaceWithMid:mid name:name avatar:avatar];
    };
    search.videoSelectionHandler = ^(BNVideo *video) {
        [weakSelf pushInlineVideoDetailWithVideo:video];
    };
    [self pushInlineViewController:search animated:![BNTheme sharedTheme].reduceMotion];
    [search searchKeyword:cleanKW];
    BNTrace(@"comments inline_search_open kw=%@ stack=%lu over_thread=%d width=%.0f",
            cleanKW, (unsigned long)self.inlineStack.count, self.showingThread ? 1 : 0, CGRectGetWidth(self.view.bounds));
}

- (void)pushInlineVideoDetailWithVideo:(BNVideo *)video {
    if (!video || !video.bvid.length) return;
    if (self.openVideoHandler) {
        [self closeInputAccessories];
        self.openVideoHandler(video);
        return;
    }
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav) {
        if (panelNav.animatingTransition) return;
        if ([panelNav.topViewController isKindOfClass:[BNVideoDetailViewController class]]) {
            BNVideo *curVideo = [panelNav.topViewController valueForKey:@"video"];
            if (curVideo && [curVideo.bvid isEqualToString:video.bvid]) {
                return;
            }
        }
        [self closeInputAccessories];
        if (self.willPresentInlineVideoHandler) {
            self.willPresentInlineVideoHandler();
        }
        self.didNotifyInlineVideoPresent = YES;
        [self pauseAllInlineVideos];
        BNVideoDetailViewController *detail = [[BNVideoDetailViewController alloc] initWithVideo:video];
        detail.inlineMode = YES;
        __weak typeof(self) weakSelf = self;
        detail.inlineBackHandler = ^{
            BNPanelNavigationController *nav = weakSelf.bn_panelNavigationController;
            if (nav && nav.viewControllers.count > 1) {
                [nav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
            } else {
                [weakSelf popTopInlineViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
            }
        };
        detail.inlineOpenUserSpaceHandler = ^(long long mid, NSString *name, NSString * _Nullable avatar) {
            [weakSelf pushInlineUserSpaceWithMid:mid name:name avatar:avatar];
        };
        detail.inlineOpenSearchHandler = ^(NSString *keyword) {
            [weakSelf showInlineSearchWithKeyword:keyword];
        };
        [panelNav pushViewController:detail animated:![BNTheme sharedTheme].reduceMotion];
        if (detail.isViewLoaded) {
            detail.view.backgroundColor = [self resolvedThreadBackgroundColor];
            detail.view.opaque = YES;
        }
        BNTrace(@"comments panel_inline_video_open bvid=%@ stack=%lu", video.bvid ?: @"", (unsigned long)panelNav.viewControllers.count);
        return;
    }

    if (self.animatingInlineSearchTransition) return;
    if ([self.inlineStack.lastObject isKindOfClass:[BNVideoDetailViewController class]]) {
        BNVideoDetailViewController *topDetail = (BNVideoDetailViewController *)self.inlineStack.lastObject;
        BNVideo *curVideo = [topDetail valueForKey:@"video"];
        if (curVideo && [curVideo.bvid isEqualToString:video.bvid]) {
            return;
        }
    }
    BNVideoDetailViewController *detail = [[BNVideoDetailViewController alloc] initWithVideo:video];
    detail.inlineMode = YES;
    __weak typeof(self) weakSelf = self;
    detail.inlineBackHandler = ^{
        [weakSelf popTopInlineViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
    };
    detail.inlineOpenUserSpaceHandler = ^(long long mid, NSString *name, NSString * _Nullable avatar) {
        [weakSelf pushInlineUserSpaceWithMid:mid name:name avatar:avatar];
    };
    detail.inlineOpenSearchHandler = ^(NSString *keyword) {
        [weakSelf showInlineSearchWithKeyword:keyword];
    };
    [self pushInlineViewController:detail animated:![BNTheme sharedTheme].reduceMotion];
    BNTrace(@"comments inline_video_open bvid=%@ stack=%lu width=%.0f",
            video.bvid ?: @"", (unsigned long)self.inlineStack.count, CGRectGetWidth(self.view.bounds));
}

- (void)pushInlineUserSpaceWithMid:(long long)mid name:(nullable NSString *)name avatar:(nullable NSString *)avatar {
    if (mid <= 0) return;
    if (self.suppressAuthorSpaceMid > 0 && mid == self.suppressAuthorSpaceMid) return;

    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav) {
        if (panelNav.animatingTransition) return;
        if ([panelNav.topViewController isKindOfClass:[BNUserSpaceViewController class]]) {
            BNUserSpaceViewController *existing = (BNUserSpaceViewController *)panelNav.topViewController;
            if (existing.mid == mid) {
                return;
            }
        }
        [self closeInputAccessories];
        BNUserSpaceViewController *space = [[BNUserSpaceViewController alloc] initWithMid:mid name:name avatar:avatar];
        space.inlineMode = YES;
        __weak typeof(self) weakSelf = self;
        space.inlineBackgroundColorProvider = ^UIColor *{
            __strong typeof(weakSelf) self = weakSelf;
            return self ? [self resolvedThreadBackgroundColor] : [[BNTheme sharedTheme] color:BNColorRoleBackground];
        };
        space.inlineBackHandler = ^{
            BNPanelNavigationController *nav = weakSelf.bn_panelNavigationController;
            if (nav && nav.viewControllers.count > 1) {
                [nav popViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
            } else {
                [weakSelf popTopInlineViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
            }
        };
        space.videoSelectionHandler = ^(BNVideo *video) {
            [weakSelf pushInlineVideoDetailWithVideo:video];
        };
        space.inlineOpenUserSpaceHandler = ^(long long targetMid, NSString *targetName, NSString * _Nullable targetAvatar) {
            [weakSelf pushInlineUserSpaceWithMid:targetMid name:targetName avatar:targetAvatar];
        };
        space.inlineToggleFullscreenHandler = ^(BNUserSpaceViewController *targetSpace, BOOL wantsFullscreen) {
            __strong typeof(weakSelf) self = weakSelf;
            if (self && self.inlineSpaceFullscreenHandler) {
                self.inlineSpaceFullscreenHandler(targetSpace, wantsFullscreen);
            }
        };
        space.fullscreenVideoSelectionHandler = ^(BNVideo *video) {
            __strong typeof(weakSelf) self = weakSelf;
            if (self && self.inlineSpaceVideoInFullscreenHandler) {
                self.inlineSpaceVideoInFullscreenHandler(video);
            }
        };
        [panelNav pushViewController:space animated:![BNTheme sharedTheme].reduceMotion];
        if (space.isViewLoaded) {
            space.view.backgroundColor = [self resolvedThreadBackgroundColor];
            space.view.opaque = YES;
        }
        BNTrace(@"comments panel_inline_space_open mid=%lld stack=%lu", mid, (unsigned long)panelNav.viewControllers.count);
        return;
    }

    if (self.animatingInlineSearchTransition) return;
    if ([self.inlineStack.lastObject isKindOfClass:[BNUserSpaceViewController class]]) {
        BNUserSpaceViewController *existing = (BNUserSpaceViewController *)self.inlineStack.lastObject;
        if (existing.mid == mid) {
            return;
        }
    }
    BNUserSpaceViewController *space = [[BNUserSpaceViewController alloc] initWithMid:mid name:name avatar:avatar];
    space.inlineMode = YES;
    __weak typeof(self) weakSelf = self;
    space.inlineBackgroundColorProvider = ^UIColor *{
        __strong typeof(weakSelf) self = weakSelf;
        return self ? [self resolvedThreadBackgroundColor] : [[BNTheme sharedTheme] color:BNColorRoleBackground];
    };
    space.inlineBackHandler = ^{
        [weakSelf popTopInlineViewControllerAnimated:![BNTheme sharedTheme].reduceMotion];
    };
    space.videoSelectionHandler = ^(BNVideo *video) {
        [weakSelf pushInlineVideoDetailWithVideo:video];
    };
    space.inlineOpenUserSpaceHandler = ^(long long targetMid, NSString *targetName, NSString * _Nullable targetAvatar) {
        [weakSelf pushInlineUserSpaceWithMid:targetMid name:targetName avatar:targetAvatar];
    };
    space.inlineToggleFullscreenHandler = ^(BNUserSpaceViewController *targetSpace, BOOL wantsFullscreen) {
        __strong typeof(weakSelf) self = weakSelf;
        if (self && self.inlineSpaceFullscreenHandler) {
            self.inlineSpaceFullscreenHandler(targetSpace, wantsFullscreen);
        }
    };
    space.fullscreenVideoSelectionHandler = ^(BNVideo *video) {
        __strong typeof(weakSelf) self = weakSelf;
        if (self && self.inlineSpaceVideoInFullscreenHandler) {
            self.inlineSpaceVideoInFullscreenHandler(video);
        }
    };
    [self pushInlineViewController:space animated:![BNTheme sharedTheme].reduceMotion];
    BNTrace(@"comments inline_space_open mid=%lld stack=%lu width=%.0f",
            mid, (unsigned long)self.inlineStack.count, CGRectGetWidth(self.view.bounds));
}

- (void)detachInlineViewControllerForFullscreen:(UIViewController *)vc {
    if (!vc) return;
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && [panelNav.viewControllers containsObject:vc]) {
        self.detachedFullscreenInlineVC = vc;
        [panelNav detachViewControllerForExternalPresentation:vc];
        return;
    }
    if (![self.inlineStack containsObject:vc]) return;
    [self dismissInputsOnInlineViewController:vc];
    if (self.inlineSearchPanGesture.view == vc.view) {
        [vc.view removeGestureRecognizer:self.inlineSearchPanGesture];
    }
    self.detachedFullscreenInlineVC = vc;
    if (vc.parentViewController == self) {
        [vc willMoveToParentViewController:nil];
        if (vc.view.superview == self.view) {
            [vc.view removeFromSuperview];
        }
        [vc removeFromParentViewController];
    } else if (vc.view.superview == self.view) {
        [vc.view removeFromSuperview];
    }
}

- (void)reattachInlineViewController:(UIViewController *)vc {
    if (!vc) return;
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && [panelNav.viewControllers containsObject:vc]) {
        if (self.detachedFullscreenInlineVC == vc) {
            self.detachedFullscreenInlineVC = nil;
        }
        [panelNav reattachExternalViewController:vc];
        return;
    }
    if (self.detachedFullscreenInlineVC == vc) {
        self.detachedFullscreenInlineVC = nil;
    }
    if (![self.inlineStack containsObject:vc]) return;
    BOOL needsParentAttach = (vc.parentViewController != self);
    if (needsParentAttach) {
        [self addChildViewController:vc];
    }
    vc.view.translatesAutoresizingMaskIntoConstraints = NO;
    vc.view.transform = CGAffineTransformIdentity;
    CGFloat zeroRadius = 0.0;
    vc.view.layer.cornerRadius = zeroRadius;
    vc.view.clipsToBounds = YES;
    vc.view.backgroundColor = [self resolvedThreadBackgroundColor];
    if (vc.view.superview != self.view) {
        [self.view addSubview:vc.view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [vc.view.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [vc.view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [vc.view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [vc.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
    if (needsParentAttach) {
        [vc didMoveToParentViewController:self];
    }
    if (self.inlineStack.lastObject == vc) {
        [self attachInlinePanGestureToViewController:vc];
    }
    [self.view layoutIfNeeded];
}

- (void)popTopInlineViewControllerAnimated:(BOOL)animated {
    if (self.inlineStack.count == 0) {
        BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
        if (panelNav) {
            UIViewController *host = [self hostViewControllerInPanelNav:panelNav];
            if (host && panelNav.topViewController && panelNav.topViewController != host) {
                [panelNav popViewControllerAnimated:animated];
            }
        }
        return;
    }
    if (animated && self.animatingInlineSearchTransition) return;
    UIViewController *topVC = self.inlineStack.lastObject;
    if (self.detachedFullscreenInlineVC == topVC) {
        self.detachedFullscreenInlineVC = nil;
    }
    [self dismissInputsOnInlineViewController:topVC];
    [topVC.view.layer removeAllAnimations];
    UIViewController *underVC = (self.inlineStack.count >= 2) ? self.inlineStack[self.inlineStack.count - 2] : nil;
    if (underVC) {
        [underVC.view.layer removeAllAnimations];
    } else if (self.showingThread && self.threadController) {
        [self.threadController.view.layer removeAllAnimations];
    } else {
        for (UIView *v in [self mainPanelViews]) {
            [v.layer removeAllAnimations];
        }
    }
    if (self.inlineSearchPanGesture.view == topVC.view) {
        [topVC.view removeGestureRecognizer:self.inlineSearchPanGesture];
    }
    BOOL fromInteractive = self.inlineSearchInteractiveDismissing;
    [self.inlineStack removeLastObject];
    self.inlineSearchInteractiveDismissing = NO;
    [self updateReportedModalState];

    [self setInlineUnderlyingHidden:NO underViewController:underVC];
    if (!underVC) {
        [self restoreMainListOffsetIfNeededForInlineSearch];
    } else {
        [self attachInlinePanGestureToViewController:underVC];
    }

    void (^finalize)(void) = ^{
        self.animatingInlineSearchTransition = NO;
        topVC.view.layer.shadowOpacity = 0.0f;
        topVC.view.layer.shadowPath = NULL;
        if ([topVC isKindOfClass:[BNVideoDetailViewController class]]) {
            [(BNVideoDetailViewController *)topVC teardownForInlineDismiss];
        }
        if (self.inlineStack.count == 0) {
            self.inlineSearchPanGesture = nil;
        }
        [self setInlineUnderlyingTransform:CGAffineTransformIdentity alpha:1.0 underViewController:underVC];
        if (topVC.parentViewController == self) {
            [topVC willMoveToParentViewController:nil];
            [topVC.view removeFromSuperview];
            [topVC removeFromParentViewController];
        } else {
            [topVC.view removeFromSuperview];
        }
        if (![self showingInlineVideo] && self.didDismissAllInlineVideosHandler) {
            self.didDismissAllInlineVideosHandler();
        }
        BNTrace(@"comments inline_pop remaining=%lu over_thread=%d",
                (unsigned long)self.inlineStack.count, self.showingThread ? 1 : 0);
    };

    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    if (animated && width > 1.0 && self.view.window != nil) {
        NSTimeInterval duration = fromInteractive ? BNMotionPanel : BNMotionPage;
        self.animatingInlineSearchTransition = YES;
        CGFloat currentX = MAX(0.0, topVC.view.transform.tx);
        CGFloat progress = MIN(1.0, currentX / width);
        topVC.view.layer.shadowColor = UIColor.blackColor.CGColor;
        topVC.view.layer.shadowOffset = CGSizeMake(-3.0, 0.0);
        topVC.view.layer.shadowOpacity = 0.16f;
        topVC.view.layer.shadowRadius = 10.0f;
        topVC.view.layer.shadowPath = [UIBezierPath bezierPathWithRect:topVC.view.bounds].CGPath;
        [self setInlineUnderlyingTransform:CGAffineTransformMakeTranslation(-width * BNMotionParallaxRatio * (1.0 - progress), 0.0)
                                     alpha:1.0
                       underViewController:underVC];
        [UIView animateWithDuration:duration
                              delay:0
             usingSpringWithDamping:BNMotionSpringDamping
              initialSpringVelocity:0.0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            topVC.view.transform = CGAffineTransformMakeTranslation(width, 0.0);
            [self setInlineUnderlyingTransform:CGAffineTransformIdentity alpha:1.0 underViewController:underVC];
        } completion:^(BOOL finished) {
            (void)finished;
            finalize();
        }];
    } else {
        finalize();
    }
}

- (void)closeAllInlineViewControllersAnimated:(BOOL)animated {
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && self.inlineStack.count == 0) {
        UIViewController *host = [self hostViewControllerInPanelNav:panelNav];
        NSArray<UIViewController *> *above = [self panelStackControllersAboveHost:panelNav];
        if (above.count > 0 && host) {
            BOOL hadInlineVideo = [self showingInlineVideo];
            self.detachedFullscreenInlineVC = nil;
            self.pushedThreadController = nil;
            if (animated && above.count == 1) {
                [panelNav popViewControllerAnimated:YES];
            } else {
                while (panelNav.topViewController && panelNav.topViewController != host && [panelNav.viewControllers containsObject:host]) {
                    if (![panelNav popViewControllerAnimated:NO]) break;
                }
            }
            if (hadInlineVideo && self.didDismissAllInlineVideosHandler) {
                self.didNotifyInlineVideoPresent = NO;
                self.didDismissAllInlineVideosHandler();
            }
        }
        return;
    }

    if (self.inlineStack.count == 0) return;
    if (animated && self.inlineStack.count == 1) {
        [self popTopInlineViewControllerAnimated:YES];
        return;
    }
    BOOL hadInlineVideo = [self showingInlineVideo];
    self.detachedFullscreenInlineVC = nil;
    self.animatingInlineSearchTransition = NO;
    self.inlineSearchInteractiveDismissing = NO;
    NSArray<UIViewController *> *snapshot = [self.inlineStack copy];
    [self.inlineStack removeAllObjects];
    for (UIViewController *vc in [snapshot reverseObjectEnumerator]) {
        [vc.view.layer removeAllAnimations];
        [self dismissInputsOnInlineViewController:vc];
        if (self.inlineSearchPanGesture.view == vc.view) {
            [vc.view removeGestureRecognizer:self.inlineSearchPanGesture];
        }
        if ([vc isKindOfClass:[BNVideoDetailViewController class]]) {
            [(BNVideoDetailViewController *)vc teardownForInlineDismiss];
        }
        if (vc.parentViewController == self) {
            [vc willMoveToParentViewController:nil];
            [vc.view removeFromSuperview];
            [vc removeFromParentViewController];
        } else {
            [vc.view removeFromSuperview];
        }
    }
    self.inlineSearchPanGesture = nil;
    [self updateReportedModalState];
    [self setInlineUnderlyingHidden:NO underViewController:nil];
    [self setInlineUnderlyingTransform:CGAffineTransformIdentity alpha:1.0 underViewController:nil];
    [self restoreMainListOffsetIfNeededForInlineSearch];
    if (hadInlineVideo && self.didDismissAllInlineVideosHandler) {
        self.didDismissAllInlineVideosHandler();
    }
}

- (void)closeInlineSearchAnimated:(BOOL)animated {
    if (animated) {
        [self popTopInlineViewControllerAnimated:YES];
    } else {
        [self closeAllInlineViewControllersAnimated:NO];
    }
}

- (BOOL)canAcceptExternalInlineDismissPan {
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && self.inlineStack.count == 0) {
        NSArray<UIViewController *> *above = [self panelStackControllersAboveHost:panelNav];
        if (above.count == 0 || panelNav.animatingTransition || [self hasActiveImageViewer] || [self showingInlineFullscreen]) {
            return NO;
        }
        UIViewController *topVC = above.lastObject;
        if ([topVC isKindOfClass:[BNVideoDetailViewController class]]) {
            BNVideoDetailViewController *detail = (BNVideoDetailViewController *)topVC;
            id activeSheet = [detail valueForKey:@"activeSheet"];
            BOOL composerModal = [[detail valueForKey:@"composerModalActive"] boolValue];
            BOOL compactSwiping = [[detail valueForKey:@"compactSwiping"] boolValue];
            if ((activeSheet && [activeSheet superview]) || composerModal || compactSwiping) return NO;
        }
        return YES;
    }

    if (self.inlineStack.count == 0 || self.detachedFullscreenInlineVC != nil || self.animatingInlineSearchTransition || [self hasActiveImageViewer] || [self showingInlineFullscreen]) {
        return NO;
    }
    UIViewController *topVC = self.inlineStack.lastObject;
    if ([topVC isKindOfClass:[BNVideoDetailViewController class]]) {
        BNVideoDetailViewController *detail = (BNVideoDetailViewController *)topVC;
        id activeSheet = [detail valueForKey:@"activeSheet"];
        BOOL composerModal = [[detail valueForKey:@"composerModalActive"] boolValue];
        BOOL compactSwiping = [[detail valueForKey:@"compactSwiping"] boolValue];
        if ((activeSheet && [activeSheet superview]) || composerModal || compactSwiping) return NO;
    }
    return YES;
}

- (BOOL)handleEscapeKeyInInlineStack {
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && self.inlineStack.count == 0) {
        NSArray<UIViewController *> *above = [self panelStackControllersAboveHost:panelNav];
        if (above.count == 0) return NO;
        UIViewController *topVC = above.lastObject;
        if ([topVC isKindOfClass:[BNVideoDetailViewController class]]) {
            BNVideoDetailViewController *detail = (BNVideoDetailViewController *)topVC;
            BOOL fsOpen = [[detail valueForKey:@"fullscreenCommentsOpen"] boolValue];
            if (fsOpen || detail.isFullscreen) {
                [detail handleInlineEscapeKey];
                return YES;
            }
        }
        [panelNav popViewControllerAnimated:YES];
        return YES;
    }

    if (self.inlineStack.count == 0) return NO;
    UIViewController *topVC = self.inlineStack.lastObject;
    if ([topVC isKindOfClass:[BNVideoDetailViewController class]]) {
        BNVideoDetailViewController *detail = (BNVideoDetailViewController *)topVC;
        BOOL fsOpen = [[detail valueForKey:@"fullscreenCommentsOpen"] boolValue];
        if (fsOpen || detail.isFullscreen) {
            [detail handleInlineEscapeKey];
            return YES;
        }
    }
    [self popTopInlineViewControllerAnimated:YES];
    return YES;
}

- (void)beginInlineSearchInteractiveDismiss {
    UIViewController *topVC = self.inlineStack.lastObject;
    if (!topVC || self.animatingInlineSearchTransition) return;
    UIViewController *underVC = (self.inlineStack.count >= 2) ? self.inlineStack[self.inlineStack.count - 2] : nil;
    self.inlineSearchInteractiveDismissing = YES;
    [topVC.view.layer removeAllAnimations];
    [self dismissInputsOnInlineViewController:topVC];
    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    topVC.view.layer.shadowColor = UIColor.blackColor.CGColor;
    topVC.view.layer.shadowOffset = CGSizeMake(-3.0, 0.0);
    topVC.view.layer.shadowOpacity = 0.16f;
    topVC.view.layer.shadowRadius = 10.0f;
    topVC.view.layer.shadowPath = [UIBezierPath bezierPathWithRect:topVC.view.bounds].CGPath;
    [self setInlineUnderlyingHidden:NO underViewController:underVC];
    if (!underVC) {
        [self restoreMainListOffsetIfNeededForInlineSearch];
    }
    [self setInlineUnderlyingTransform:CGAffineTransformMakeTranslation(-width * BNMotionParallaxRatio, 0.0)
                                 alpha:1.0
                   underViewController:underVC];
}

- (void)updateInlineSearchInteractiveDismissTranslationX:(CGFloat)translationX {
    UIViewController *topVC = self.inlineStack.lastObject;
    if (!self.inlineSearchInteractiveDismissing || !topVC || self.animatingInlineSearchTransition) return;
    UIViewController *underVC = (self.inlineStack.count >= 2) ? self.inlineStack[self.inlineStack.count - 2] : nil;
    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    CGFloat x = MAX(0.0, translationX);
    CGFloat progress = MIN(1.0, x / width);
    topVC.view.transform = CGAffineTransformMakeTranslation(x, 0.0);
    [self setInlineUnderlyingTransform:CGAffineTransformMakeTranslation(-width * BNMotionParallaxRatio * (1.0 - progress), 0.0)
                                 alpha:1.0
                   underViewController:underVC];
}

- (void)finishInlineSearchInteractiveDismissTranslationX:(CGFloat)translationX
                                               velocityX:(CGFloat)velocityX
                                               cancelled:(BOOL)cancelled {
    UIViewController *topVC = self.inlineStack.lastObject;
    if (!self.inlineSearchInteractiveDismissing || !topVC || self.animatingInlineSearchTransition) {
        self.inlineSearchInteractiveDismissing = NO;
        return;
    }
    UIViewController *underVC = (self.inlineStack.count >= 2) ? self.inlineStack[self.inlineStack.count - 2] : nil;
    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    CGFloat clampedTx = MAX(0.0, translationX);
    BOOL finish = !cancelled &&
                  ((clampedTx >= MIN(84.0, width * 0.25)) || (velocityX >= 420.0 && clampedTx >= 16.0)) &&
                  (velocityX >= -120.0);
    if (finish) {
        [self popTopInlineViewControllerAnimated:YES];
        return;
    }
    [UIView animateWithDuration:BNMotionPanel
                          delay:0
         usingSpringWithDamping:BNMotionSpringDamping
          initialSpringVelocity:0.0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        topVC.view.transform = CGAffineTransformIdentity;
        [self setInlineUnderlyingTransform:CGAffineTransformMakeTranslation(-width * BNMotionParallaxRatio, 0.0)
                                     alpha:1.0
                       underViewController:underVC];
    } completion:^(BOOL finished) {
        (void)finished;
        topVC.view.layer.shadowOpacity = 0.0f;
        topVC.view.layer.shadowPath = NULL;
        self.inlineSearchInteractiveDismissing = NO;
        if (self.inlineStack.lastObject == topVC) {
            [self setInlineUnderlyingTransform:CGAffineTransformIdentity alpha:1.0 underViewController:underVC];
            [self setInlineUnderlyingHidden:YES underViewController:underVC];
            if (!underVC && !self.showingThread) {
                self.composerHeight.constant = 0;
            }
        }
    }];
}

- (void)inlineSearchPan:(UIPanGestureRecognizer *)pan {
    if (self.inlineStack.count == 0 || self.animatingInlineSearchTransition) return;
    CGFloat tx = [pan translationInView:self.view].x;
    CGFloat vx = [pan velocityInView:self.view].x;
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self beginInlineSearchInteractiveDismiss];
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        [self updateInlineSearchInteractiveDismissTranslationX:tx];
    } else if (pan.state == UIGestureRecognizerStateEnded ||
               pan.state == UIGestureRecognizerStateCancelled ||
               pan.state == UIGestureRecognizerStateFailed) {
        [self finishInlineSearchInteractiveDismissTranslationX:tx
                                                     velocityX:vx
                                                     cancelled:(pan.state != UIGestureRecognizerStateEnded)];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer == self.inlineSearchPanGesture) {
        UIViewController *topVC = self.inlineStack.lastObject;
        if (!topVC || self.animatingInlineSearchTransition || [self hasActiveImageViewer]) {
            return NO;
        }
        return ![self inlineViewControllerHasBlocker:topVC atPointInWindow:[touch locationInView:nil]];
    }
    if (gestureRecognizer == self.threadPanGesture) {
        return self.showingThread && !self.showingInlineSearch && !self.animatingThreadTransition && !self.threadModalActive && ![self hasActiveImageViewer];
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer == self.inlineSearchPanGesture) {
        UIViewController *topVC = self.inlineStack.lastObject;
        if (!topVC || self.animatingInlineSearchTransition || [self hasActiveImageViewer]) {
            return NO;
        }
        UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gestureRecognizer;
        if (pan.numberOfTouches > 1) return NO;
        CGPoint velocity = [pan velocityInView:self.view];
        if (!(velocity.x > 14.0 && fabs(velocity.x) > fabs(velocity.y) * 1.2)) {
            return NO;
        }
        return ![self inlineViewControllerHasBlocker:topVC atPointInWindow:[pan locationInView:nil]];
    }
    if (!self.showingThread || self.showingInlineSearch || self.animatingThreadTransition || self.threadModalActive || [self hasActiveImageViewer]) {
        return NO;
    }
    if (![gestureRecognizer isKindOfClass:UIPanGestureRecognizer.class]) return NO;
    CGPoint velocity = [(UIPanGestureRecognizer *)gestureRecognizer velocityInView:self.view];
    return velocity.x > 0 && fabs(velocity.x) > fabs(velocity.y) * 1.2;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    UIViewController *topVC = self.inlineStack.lastObject;
    if (gestureRecognizer == self.inlineSearchPanGesture &&
        topVC &&
        otherGestureRecognizer != gestureRecognizer &&
        [otherGestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]] &&
        otherGestureRecognizer.view &&
        [otherGestureRecognizer.view isDescendantOfView:topVC.view]) {
        if ([otherGestureRecognizer.view isKindOfClass:[UIScrollView class]]) {
            UIScrollView *sv = (UIScrollView *)otherGestureRecognizer.view;
            if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 2.0) {
                return NO;
            }
        }
        return YES;
    }
    return NO;
}

- (void)threadPan:(UIPanGestureRecognizer *)pan {
    if (!self.threadController || self.animatingThreadTransition) return;
    UIView *threadView = self.threadController.view;
    CGPoint translation = [pan translationInView:self.view];
    CGPoint velocity = [pan velocityInView:self.view];
    CGFloat width = MAX(1.0, CGRectGetWidth(self.view.bounds));
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self setMainPanelHidden:NO];
        [self resetComposerToDefault];
        [self.view layoutIfNeeded];
        CGFloat maxOffset = MAX(0, self.tableView.contentSize.height - CGRectGetHeight(self.tableView.bounds));
        self.tableView.contentOffset = CGPointMake(0, MIN(MAX(0, self.savedListOffset), maxOffset));
        [self setMainPanelTransform:CGAffineTransformMakeTranslation(-width * 0.12, 0) alpha:0.86];
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat x = MAX(0, translation.x);
        CGFloat progress = MIN(1.0, x / width);
        threadView.transform = CGAffineTransformMakeTranslation(x, 0);
        [self setMainPanelTransform:CGAffineTransformMakeTranslation(-width * 0.12 * (1.0 - progress), 0)
                              alpha:(0.86 + 0.14 * progress)];
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        BOOL finish = translation.x > 84 || velocity.x > 520;
        if (finish) {
            [self closeReplyThreadAnimated:YES];
            return;
        }
        [UIView animateWithDuration:BNMotionRelease delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            threadView.transform = CGAffineTransformIdentity;
            [self setMainPanelTransform:CGAffineTransformMakeTranslation(-width * 0.12, 0) alpha:0.86];
        } completion:^(BOOL finished) {
            (void)finished;
            if (self.showingThread) {
                [self setMainPanelTransform:CGAffineTransformIdentity alpha:1.0];
                [self setMainPanelHidden:YES];
                self.composerHeight.constant = 0;
            }
        }];
    }
}

- (void)applyKeyboardOverlap:(CGFloat)overlap info:(nullable NSDictionary *)info {
    if (self.showingInlineSearch || self.showingThread || self.composer.hidden) return;
    if (overlap > 0 && self.emojiOpen) {
        self.emojiOpen = NO;
        self.composer.emojiActive = NO;
        self.emojiHeight.constant = 0;
        self.emojiPicker.hidden = YES;
    }
    self.pickerBottom.constant = -overlap;
    BNTrace(@"comments keyboard overlap=%.0f composer=%@ view=%@", overlap, NSStringFromCGRect(self.composer.frame), NSStringFromCGRect(self.view.frame));
    NSTimeInterval duration = info ? [info[UIKeyboardAnimationDurationUserInfoKey] doubleValue] : 0.25;
    NSInteger curveRaw = info ? [info[UIKeyboardAnimationCurveUserInfoKey] integerValue] : UIViewAnimationCurveEaseOut;
    UIViewAnimationOptions options = (UIViewAnimationOptions)(curveRaw << 16) | UIViewAnimationOptionBeginFromCurrentState;
    [UIView animateWithDuration:duration delay:0 options:options animations:^{
        [self.view layoutIfNeeded];
    } completion:nil];
}

- (void)keyboardWillChange:(NSNotification *)note {
    NSDictionary *info = note.userInfo;
    CGRect rawEnd = [info[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect endInView = [self.view convertRect:rawEnd fromView:nil];
    CGRect intersection = CGRectIntersection(self.view.bounds, endInView);
    CGFloat overlap = CGRectIsNull(intersection) ? 0 : MAX(0, CGRectGetHeight(intersection));
    [self applyKeyboardOverlap:overlap info:info];
}

- (void)keyboardWillHide:(NSNotification *)note {
    [self applyKeyboardOverlap:0 info:note.userInfo];
}

- (CGFloat)scrollOffset {
    return self.tableView.contentOffset.y;
}

#if BN_AUTOMATION
- (nullable BNSearchViewController *)qaInlineSearchController {
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && self.inlineStack.count == 0) {
        for (UIViewController *vc in [[self panelStackControllersAboveHost:panelNav] reverseObjectEnumerator]) {
            if ([vc isKindOfClass:[BNSearchViewController class]]) {
                return (BNSearchViewController *)vc;
            }
        }
    }
    for (UIViewController *vc in [self.inlineStack reverseObjectEnumerator]) {
        if ([vc isKindOfClass:[BNSearchViewController class]]) {
            return (BNSearchViewController *)vc;
        }
    }
    return nil;
}

- (nullable UIViewController *)qaTopInlineViewController {
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav && self.inlineStack.count == 0) {
        return [self panelStackControllersAboveHost:panelNav].lastObject;
    }
    return self.inlineStack.lastObject;
}

- (NSUInteger)qaInlineStackCount {
    return [self inlineStackCount];
}

- (void)qaPushInlineUserSpaceMid:(long long)mid name:(nullable NSString *)name {
    [self pushInlineUserSpaceWithMid:mid name:name avatar:nil];
}

- (nullable BNComment *)qaFirstComment {
    return self.comments.firstObject;
}

- (void)qaOpenURLThroughThread:(NSURL *)url {
    BNCommentDetailViewController *targetThread = self.threadController ?: self.pushedThreadController;
    [targetThread qaOpenURL:url];
}

- (nullable UITableView *)qaTableView {
    return self.tableView;
}

- (nullable UIView *)qaComposerView {
    return self.composer;
}

- (BOOL)qaComposerVisible {
    return self.isViewLoaded && !self.composer.hidden && !self.composerTucked && self.composer.alpha > 0.1;
}

- (NSInteger)qaBodyRowCount {
    if (!self.bodySectionDataSource) return 0;
    return [self.bodySectionDataSource numberOfBodyRowsInCommentsController:self];
}
#endif

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *surfaceBg = [self resolvedThreadBackgroundColor];
    self.appliedSurfaceBg = surfaceBg;
    self.view.backgroundColor = surfaceBg;
    self.view.opaque = YES;
    self.tableView.backgroundColor = surfaceBg;
    self.tableView.opaque = YES;
    self.titleLabel.font = [theme font:BNTextRoleCommentHeading];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.countLabel.font = [theme font:BNTextRoleDetailMeta];
    self.countLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.headerDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    self.sortUnderline.backgroundColor = [theme color:BNColorRoleAccent];
    self.modalScrim.backgroundColor = [theme color:BNColorRoleOverlay];
    self.hotButton.titleLabel.font = [theme font:(self.mode == 3 ? BNTextRoleCommentTabActive : BNTextRoleCommentTab)];
    self.latestButton.titleLabel.font = [theme font:(self.mode == 2 ? BNTextRoleCommentTabActive : BNTextRoleCommentTab)];
    self.tableView.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    [self.sectionHeaderView applyTheme];
    [self updateHeaderChromeMode];
    [self updateSortButtons];
    [self updateHeader];
    [self.footer applyTheme];
    [self.composer applyTheme];
    [self.emojiPicker applyTheme];
    if (self.threadController) {
        self.threadController.view.backgroundColor = surfaceBg;
        [self.threadController applyTheme];
    }
    if (self.pushedThreadController) {
        self.pushedThreadController.view.backgroundColor = surfaceBg;
        [self.pushedThreadController applyTheme];
    }
    BNPanelNavigationController *panelNav = self.bn_panelNavigationController;
    if (panelNav) {
        for (UIViewController *vc in [self panelStackControllersAboveHost:panelNav]) {
            if (vc.isViewLoaded) {
                vc.view.backgroundColor = surfaceBg;
            }
            if ([vc respondsToSelector:@selector(applyTheme)]) {
                [(id)vc applyTheme];
            }
        }
    }
    for (UIViewController *vc in self.inlineStack) {
        vc.view.backgroundColor = surfaceBg;
        if ([vc respondsToSelector:@selector(applyTheme)]) {
            [(id)vc applyTheme];
        }
    }
    for (UITableViewCell *cell in self.tableView.visibleCells) {
        if ([cell isKindOfClass:BNCommentCell.class]) {
            ((BNCommentCell *)cell).surfaceBackgroundColor = surfaceBg;
        }
        if ([cell respondsToSelector:@selector(applyTheme)]) [(id)cell applyTheme];
    }
}

- (void)openPictures:(NSArray<BNCommentPicture *> *)pictures initialIndex:(NSInteger)index sourceRect:(CGRect)sourceRect {
    if (pictures.count == 0 || self.modalActive) return;
    NSMutableArray<NSString *> *urls = [NSMutableArray arrayWithCapacity:pictures.count];
    for (BNCommentPicture *pic in pictures) {
        if (pic.url.length) [urls addObject:pic.url];
    }
    if (urls.count == 0) return;
    [BNImageViewerViewController presentInContainerViewController:self
                                                        imageURLs:urls
                                                     initialIndex:index
                                                       sourceRect:sourceRect];
}

- (BOOL)tryOpenUserSpaceURL:(NSURL *)url {
    NSString *host = url.host.lowercaseString ?: @"";
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    NSString *path = url.path ?: @"";
    NSString *midString = nil;
    NSRegularExpression *regex = nil;
    if ([host isEqualToString:@"space.bilibili.com"]) {
        regex = [NSRegularExpression regularExpressionWithPattern:@"^/([0-9]+)" options:0 error:nil];
    } else if ([scheme isEqualToString:@"bilibili"] && ([host isEqualToString:@"space"] || [host isEqualToString:@"author"])) {
        regex = [NSRegularExpression regularExpressionWithPattern:@"^/([0-9]+)" options:0 error:nil];
    } else if ([host isEqualToString:@"bilibili.com"] || [host hasSuffix:@".bilibili.com"]) {
        regex = [NSRegularExpression regularExpressionWithPattern:@"^/space/([0-9]+)" options:0 error:nil];
    }
    if (regex && path.length > 0) {
        NSTextCheckingResult *match = [regex firstMatchInString:path options:0 range:NSMakeRange(0, path.length)];
        if (match && match.numberOfRanges >= 2) {
            NSRange r = [match rangeAtIndex:1];
            if (r.location != NSNotFound && r.length > 0) {
                midString = [path substringWithRange:r];
            }
        }
    }
    long long mid = midString.length ? midString.longLongValue : 0;
    if (mid <= 0) return NO;
    NSString *name = nil;
    NSURLComponents *comps = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    for (NSURLQueryItem *item in comps.queryItems) {
        if ([item.name isEqualToString:@"name"] && item.value.length > 0) {
            name = item.value;
            break;
        }
    }
    [self openUserSpaceMid:mid name:name avatar:nil];
    return YES;
}

- (void)openCommentURL:(NSURL *)url {
    if (!url || self.modalActive) return;
    [self closeInputAccessories];
    if ([self tryOpenUserSpaceURL:url]) {
        return;
    }
    NSString *searchKeyword = [BNLinkRouter searchKeywordFromURL:url];
    if (searchKeyword.length) {
        [self showInlineSearchWithKeyword:searchKeyword];
        return;
    }
    if ([BNLinkRouter openURL:url fromViewController:self]) {
        return;
    }
    NSString *scheme = url.scheme.lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return;
    if ([[UIApplication sharedApplication] canOpenURL:url]) {
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }
}

- (void)openUserSpaceMid:(long long)mid name:(nullable NSString *)uname avatar:(nullable NSString *)avatar {
    if (self.modalActive || mid <= 0) return;
    if (self.suppressAuthorSpaceMid > 0 && mid == self.suppressAuthorSpaceMid) return;
    [self closeInputAccessories];
    if (self.openUserSpaceHandler) {
        self.openUserSpaceHandler(mid, uname ?: @"", avatar);
        return;
    }
    if (self.bn_panelNavigationController) {
        [self pushInlineUserSpaceWithMid:mid name:uname avatar:avatar];
        return;
    }
    if (!self.navigationController) return;
    BNUserSpaceViewController *space = [[BNUserSpaceViewController alloc] initWithMid:mid name:uname avatar:avatar];
    [self.navigationController pushViewController:space animated:YES];
}

- (void)toggleExpandComment:(BNComment *)comment {
    if (!comment || comment.rpid <= 0) return;
    NSNumber *key = @(comment.rpid);
    if ([self.expandedRpids containsObject:key]) {
        [self.expandedRpids removeObject:key];
    } else {
        [self.expandedRpids addObject:key];
    }
    [self reloadComment:comment];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    if (section == 0) {
        if (!self.bodySectionDataSource) return 0;
        return MAX(0, [self.bodySectionDataSource numberOfBodyRowsInCommentsController:self]);
    }
    return self.skeleton ? 3 : (NSInteger)self.comments.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        if (!self.bodySectionDataSource) return 0;
        return MAX(0, [self.bodySectionDataSource commentsController:self
                                         heightForBodyRowAtIndex:indexPath.row
                                                           width:CGRectGetWidth(tableView.bounds)]);
    }
    if (self.skeleton) return 92;
    if (indexPath.row >= (NSInteger)self.comments.count) return 0;
    BNComment *comment = self.comments[indexPath.row];
    BOOL expanded = [self.expandedRpids containsObject:@(comment.rpid)];
    return [BNCommentCell heightForComment:comment
                                     width:CGRectGetWidth(tableView.bounds)
                              showsPreview:YES
                                  expanded:expanded];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        if (self.bodySectionDataSource) {
            UITableViewCell *cell = [self.bodySectionDataSource commentsController:self
                                                             cellForBodyRowAtIndex:indexPath.row
                                                                         tableView:tableView];
            if (cell) {
                if ([cell respondsToSelector:@selector(applyTheme)]) {
                    [(id)cell applyTheme];
                }
                return cell;
            }
        }
        return [UITableViewCell new];
    }
    if (self.skeleton) {
        BNCommentSkeletonCell *cell = [tableView dequeueReusableCellWithIdentifier:@"skeleton" forIndexPath:indexPath];
        [cell applyTheme];
        return cell;
    }
    BNCommentCell *cell = [tableView dequeueReusableCellWithIdentifier:@"comment" forIndexPath:indexPath];
    cell.surfaceBackgroundColor = self.appliedSurfaceBg ?: [self resolvedThreadBackgroundColor];
    BNComment *comment = self.comments[indexPath.row];
    BOOL expanded = [self.expandedRpids containsObject:@(comment.rpid)];
    [cell configureWithComment:comment
                         width:CGRectGetWidth(tableView.bounds)
                  showsPreview:YES
                      expanded:expanded];
    __weak typeof(self) weakSelf = self;
    __weak BNCommentCell *weakCell = cell;
    cell.openRepliesHandler = ^(BNComment *selected) {
        if (!weakSelf.modalActive) [weakSelf showRepliesForComment:selected];
    };
    cell.openReplyTargetHandler = ^(BNComment *selected, BNComment *targetReply) {
        if (!weakSelf.modalActive) [weakSelf showRepliesForComment:selected targetReply:targetReply];
    };
    cell.likeHandler = ^(BNComment *selected) { [weakSelf likeComment:selected]; };
    cell.hateHandler = ^(BNComment *selected) { [weakSelf hateComment:selected]; };
    cell.shareHandler = ^(BNComment *selected, UIView *sourceView) {
        [BNCommentCell presentShareMenuForComment:selected
                                              oid:weakSelf.oid
                                        replyType:weakSelf.replyType
                               fromViewController:weakSelf
                                       sourceView:sourceView
                                    deleteHandler:^(BNComment *target, NSInteger ownerSlot) {
            [weakSelf deleteComment:target usingSlot:ownerSlot];
        }];
    };
    cell.replyHandler = ^(BNComment *selected) { [weakSelf beginReplyToComment:selected]; };
    cell.toggleExpandHandler = ^(BNComment *selected) { [weakSelf toggleExpandComment:selected]; };
    cell.openImageHandler = ^(BNComment *selected, NSInteger index) {
        CGRect rect = weakCell ? [weakCell imageRectAtIndex:index inView:weakSelf.view] : CGRectZero;
        [weakSelf openPictures:selected.pictures initialIndex:index sourceRect:rect];
    };
    cell.openURLHandler = ^(NSURL *url) { [weakSelf openCommentURL:url]; };
    cell.openUserSpaceHandler = ^(BNComment *selected) {
        [weakSelf openUserSpaceMid:selected.mid name:selected.uname avatar:selected.avatar];
    };
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    if (indexPath.section == 0) {
        if ([self.bodySectionDataSource respondsToSelector:@selector(commentsController:willDisplayBodyRowAtIndex:)]) {
            [self.bodySectionDataSource commentsController:self willDisplayBodyRowAtIndex:indexPath.row];
        }
        return;
    }
    if ([cell isKindOfClass:BNCommentCell.class]) {
        ((BNCommentCell *)cell).surfaceBackgroundColor = self.appliedSurfaceBg ?: [self resolvedThreadBackgroundColor];
    }
}

- (void)tableView:(UITableView *)tableView didEndDisplayingCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)cell;
    if (indexPath.section == 0 &&
        [self.bodySectionDataSource respondsToSelector:@selector(commentsController:didEndDisplayingBodyRowAtIndex:)]) {
        [self.bodySectionDataSource commentsController:self didEndDisplayingBodyRowAtIndex:indexPath.row];
    }
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    (void)tableView;
    if (section == 1 && self.hideStandaloneTopBar) {
        return 54.0;
    }
    return 0.0;
}

- (nullable UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    (void)tableView;
    if (section == 1 && self.hideStandaloneTopBar) {
        [self.sectionHeaderView applyTheme];
        [self.sectionHeaderView configureWithTotal:MAX(self.total, self.totalHint)
                                          sortMode:self.mode
                                   backgroundColor:(self.appliedSurfaceBg ?: [self resolvedThreadBackgroundColor])];
        return self.sectionHeaderView;
    }
    return nil;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if (scrollView == self.tableView) {
        self.composerForcedVisible = NO;
    }
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != self.tableView) return;
    [self evaluateAutoHideComposerAnimated:YES];
    if ([self.bodySectionDataSource respondsToSelector:@selector(commentsControllerDidScroll:)]) {
        [self.bodySectionDataSource commentsControllerDidScroll:self];
    }
    if (self.loading || self.isEnd || self.limited || self.skeleton || self.failed || self.comments.count == 0) return;
    CGFloat viewHeight = CGRectGetHeight(scrollView.bounds);
    if (viewHeight <= 0 || scrollView.contentSize.height <= 0) return;
    CGFloat remaining = scrollView.contentSize.height - (scrollView.contentOffset.y + viewHeight);
    if (remaining <= MAX(1200.0, viewHeight * 2.0)) [self loadMore];
}

@end
