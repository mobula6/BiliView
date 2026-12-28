#import "BNAudioDetailViewController.h"
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import "BNTheme.h"
#import "BNBackgroundManager.h"
#import "BNComponents.h"
#import "BNImageLoader.h"
#import "BNBiliClient.h"
#import "BNNavigationController.h"

static NSString * const BNAudioUserAgent = @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";

@interface BNAudioDetailViewController () <BNInteractivePopHandling>
@property (nonatomic, strong, nullable) BNBackdropView *backdropView;
@property (nonatomic, assign) long long sid;
@property (nonatomic, strong) BNSubpageHeaderView *headerView;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIView *scrollContentView;
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIImageView *coverView;
@property (nonatomic, strong) UIImageView *placeholderIcon;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *artistLabel;
@property (nonatomic, strong) UILabel *introLabel;
@property (nonatomic, strong) UISlider *scrubber;
@property (nonatomic, strong) UILabel *elapsedLabel;
@property (nonatomic, strong) UILabel *durationLabel;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIActivityIndicatorView *loadingSpinner;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) BNStateView *stateView;

@property (nonatomic, strong) NSLayoutConstraint *headerLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *headerFillConstraint;
@property (nonatomic, strong) NSLayoutConstraint *stateLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *stateTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *cardWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *coverSideConstraint;
@property (nonatomic, assign) CGFloat lastHorizontalEdge;

@property (nonatomic, strong, nullable) id coverToken;
@property (nonatomic, assign) NSInteger loadGeneration;
@property (nonatomic, assign) BOOL tornDown;
@property (nonatomic, assign) BOOL scrubbing;
@property (nonatomic, assign) BOOL playing;
@property (nonatomic, assign) BOOL playerReady;
@property (nonatomic, assign) BOOL interruptedWhilePlaying;
@property (nonatomic, assign) BOOL remoteCommandsRegistered;
@property (nonatomic, copy) NSString *nowPlayingTitle;
@property (nonatomic, copy) NSString *nowPlayingArtist;
@property (nonatomic, assign) long long lastNowPlayingSecond;
@property (nonatomic, assign) double totalSeconds;
@property (nonatomic, assign) double currentSeconds;
@property (nonatomic, strong, nullable) AVPlayer *player;
@property (nonatomic, strong, nullable) AVPlayerItem *playerItem;
@property (nonatomic, strong, nullable) id timeObserver;
@end

@implementation BNAudioDetailViewController

- (instancetype)initWithAudioSid:(long long)sid {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    _sid = sid;
    _lastNowPlayingSecond = -1;
    self.title = [NSString stringWithFormat:@"au%lld", sid];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self teardownPlayer];
    if (_coverToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:_coverToken];
        _coverToken = nil;
    }
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [[BNTheme sharedTheme] color:BNColorRoleBackground];
    _backdropView = BNAttachBackdropToView(self.view);

    _headerView = [BNSubpageHeaderView new];
    _headerView.title = @"音频播放";
    _headerView.detail = [NSString stringWithFormat:@"au%lld", self.sid];
    __weak typeof(self) weakSelf = self;
    _headerView.backHandler = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self teardownPlayer];
        if (self.navigationController) {
            [self.navigationController popViewControllerAnimated:YES];
        } else {
            [self dismissViewControllerAnimated:YES completion:nil];
        }
    };
    [self.view addSubview:_headerView];

    _scrollView = [UIScrollView new];
    _scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _scrollView.backgroundColor = UIColor.clearColor;
    _scrollView.alwaysBounceVertical = NO;
    _scrollView.alwaysBounceHorizontal = NO;
    _scrollView.showsHorizontalScrollIndicator = NO;
    [self.view addSubview:_scrollView];

    _scrollContentView = [UIView new];
    _scrollContentView.translatesAutoresizingMaskIntoConstraints = NO;
    _scrollContentView.backgroundColor = UIColor.clearColor;
    [_scrollView addSubview:_scrollContentView];

    _cardView = [UIView new];
    _cardView.translatesAutoresizingMaskIntoConstraints = NO;
    [_scrollContentView addSubview:_cardView];

    _coverView = [UIImageView new];
    _coverView.translatesAutoresizingMaskIntoConstraints = NO;
    _coverView.contentMode = UIViewContentModeScaleAspectFill;
    _coverView.clipsToBounds = YES;
    [_cardView addSubview:_coverView];

    _placeholderIcon = [UIImageView new];
    _placeholderIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _placeholderIcon.contentMode = UIViewContentModeScaleAspectFit;
    [_coverView addSubview:_placeholderIcon];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.numberOfLines = 2;
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.text = @"正在加载音频…";
    [_cardView addSubview:_titleLabel];

    _artistLabel = [UILabel new];
    _artistLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _artistLabel.numberOfLines = 1;
    _artistLabel.textAlignment = NSTextAlignmentCenter;
    [_cardView addSubview:_artistLabel];

    _introLabel = [UILabel new];
    _introLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _introLabel.numberOfLines = 2;
    _introLabel.textAlignment = NSTextAlignmentCenter;
    [_cardView addSubview:_introLabel];

    _scrubber = [UISlider new];
    _scrubber.translatesAutoresizingMaskIntoConstraints = NO;
    _scrubber.minimumValue = 0.0;
    _scrubber.maximumValue = 1.0;
    _scrubber.value = 0.0;
    _scrubber.enabled = NO;
    [_scrubber addTarget:self action:@selector(scrubberDown) forControlEvents:UIControlEventTouchDown];
    [_scrubber addTarget:self action:@selector(scrubberChanged) forControlEvents:UIControlEventValueChanged];
    [_scrubber addTarget:self action:@selector(scrubberReleased) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [_cardView addSubview:_scrubber];

    _elapsedLabel = [UILabel new];
    _elapsedLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _elapsedLabel.text = @"00:00";
    [_cardView addSubview:_elapsedLabel];

    _durationLabel = [UILabel new];
    _durationLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _durationLabel.textAlignment = NSTextAlignmentRight;
    _durationLabel.text = @"00:00";
    [_cardView addSubview:_durationLabel];

    _playButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _playButton.translatesAutoresizingMaskIntoConstraints = NO;
    _playButton.accessibilityLabel = @"播放或暂停";
    _playButton.enabled = NO;
    [_playButton addTarget:self action:@selector(playButtonTouchDown) forControlEvents:UIControlEventTouchDown];
    [_playButton addTarget:self action:@selector(playButtonTouchUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [_playButton addTarget:self action:@selector(playTapped) forControlEvents:UIControlEventTouchUpInside];
    [_cardView addSubview:_playButton];

    _loadingSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _loadingSpinner.translatesAutoresizingMaskIntoConstraints = NO;
    _loadingSpinner.hidesWhenStopped = YES;
    [_loadingSpinner startAnimating];
    [_cardView addSubview:_loadingSpinner];

    _statusLabel = [UILabel new];
    _statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    _statusLabel.text = @"准备音频流…";
    [_cardView addSubview:_statusLabel];

    _stateView = [BNStateView new];
    _stateView.hidden = YES;
    _stateView.retryHandler = ^{
        [weakSelf loadAudioContent];
    };
    [self.view addSubview:_stateView];

    _headerFillConstraint = [_headerView.widthAnchor constraintEqualToAnchor:self.view.widthAnchor constant:-BNLayoutEdgeWide * 2.0];
    _headerFillConstraint.priority = 750;
    _headerLeadingConstraint = [_headerView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _headerTrailingConstraint = [_headerView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _stateLeadingConstraint = [_stateView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:BNLayoutEdgeWide];
    _stateTrailingConstraint = [_stateView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-BNLayoutEdgeWide];
    _lastHorizontalEdge = BNLayoutEdgeWide;

    _cardWidthConstraint = [_cardView.widthAnchor constraintEqualToConstant:440];
    _coverSideConstraint = [_coverView.widthAnchor constraintEqualToConstant:196];
    NSLayoutConstraint *contentMinHeight = [_scrollContentView.heightAnchor constraintGreaterThanOrEqualToAnchor:_scrollView.heightAnchor];
    contentMinHeight.priority = UILayoutPriorityDefaultLow;

    [NSLayoutConstraint activateConstraints:@[
        [_headerView.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:BNSpace8],
        [_headerView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_headerView.widthAnchor constraintLessThanOrEqualToConstant:920],
        _headerLeadingConstraint,
        _headerTrailingConstraint,
        _headerFillConstraint,
        [_headerView.heightAnchor constraintEqualToConstant:48],

        [_scrollView.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor],
        [_scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_scrollContentView.topAnchor constraintEqualToAnchor:_scrollView.topAnchor],
        [_scrollContentView.leadingAnchor constraintEqualToAnchor:_scrollView.leadingAnchor],
        [_scrollContentView.trailingAnchor constraintEqualToAnchor:_scrollView.trailingAnchor],
        [_scrollContentView.bottomAnchor constraintEqualToAnchor:_scrollView.bottomAnchor],
        [_scrollContentView.widthAnchor constraintEqualToAnchor:_scrollView.widthAnchor],
        contentMinHeight,

        [_cardView.centerXAnchor constraintEqualToAnchor:_scrollContentView.centerXAnchor],
        [_cardView.centerYAnchor constraintEqualToAnchor:_scrollContentView.centerYAnchor],
        _cardWidthConstraint,
        [_cardView.topAnchor constraintGreaterThanOrEqualToAnchor:_scrollContentView.topAnchor constant:BNSpace12],
        [_cardView.bottomAnchor constraintLessThanOrEqualToAnchor:_scrollContentView.bottomAnchor constant:-BNSpace24],

        [_coverView.topAnchor constraintEqualToAnchor:_cardView.topAnchor constant:BNSpace24],
        [_coverView.centerXAnchor constraintEqualToAnchor:_cardView.centerXAnchor],
        _coverSideConstraint,
        [_coverView.heightAnchor constraintEqualToAnchor:_coverView.widthAnchor],

        [_placeholderIcon.centerXAnchor constraintEqualToAnchor:_coverView.centerXAnchor],
        [_placeholderIcon.centerYAnchor constraintEqualToAnchor:_coverView.centerYAnchor],
        [_placeholderIcon.widthAnchor constraintEqualToConstant:48],
        [_placeholderIcon.heightAnchor constraintEqualToConstant:48],

        [_titleLabel.topAnchor constraintEqualToAnchor:_coverView.bottomAnchor constant:BNSpace16],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:_cardView.leadingAnchor constant:BNSpace24],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:_cardView.trailingAnchor constant:-BNSpace24],

        [_artistLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:BNSpace4],
        [_artistLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_artistLabel.trailingAnchor constraintEqualToAnchor:_titleLabel.trailingAnchor],

        [_introLabel.topAnchor constraintEqualToAnchor:_artistLabel.bottomAnchor constant:BNSpace4],
        [_introLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_introLabel.trailingAnchor constraintEqualToAnchor:_titleLabel.trailingAnchor],

        [_scrubber.topAnchor constraintEqualToAnchor:_introLabel.bottomAnchor constant:BNSpace16],
        [_scrubber.leadingAnchor constraintEqualToAnchor:_cardView.leadingAnchor constant:BNSpace24],
        [_scrubber.trailingAnchor constraintEqualToAnchor:_cardView.trailingAnchor constant:-BNSpace24],
        [_scrubber.heightAnchor constraintGreaterThanOrEqualToConstant:36],

        [_elapsedLabel.topAnchor constraintEqualToAnchor:_scrubber.bottomAnchor constant:BNSpace4],
        [_elapsedLabel.leadingAnchor constraintEqualToAnchor:_scrubber.leadingAnchor],

        [_durationLabel.topAnchor constraintEqualToAnchor:_scrubber.bottomAnchor constant:BNSpace4],
        [_durationLabel.trailingAnchor constraintEqualToAnchor:_scrubber.trailingAnchor],

        [_playButton.topAnchor constraintEqualToAnchor:_elapsedLabel.bottomAnchor constant:BNSpace16],
        [_playButton.centerXAnchor constraintEqualToAnchor:_cardView.centerXAnchor],
        [_playButton.widthAnchor constraintEqualToConstant:56],
        [_playButton.heightAnchor constraintEqualToConstant:56],

        [_loadingSpinner.centerXAnchor constraintEqualToAnchor:_playButton.centerXAnchor],
        [_loadingSpinner.centerYAnchor constraintEqualToAnchor:_playButton.centerYAnchor],

        [_statusLabel.topAnchor constraintEqualToAnchor:_playButton.bottomAnchor constant:BNSpace12],
        [_statusLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_statusLabel.trailingAnchor constraintEqualToAnchor:_titleLabel.trailingAnchor],
        [_statusLabel.bottomAnchor constraintEqualToAnchor:_cardView.bottomAnchor constant:-BNSpace24],

        [_stateView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_stateView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:BNSpace16],
        [_stateView.widthAnchor constraintLessThanOrEqualToConstant:440],
        _stateLeadingConstraint,
        _stateTrailingConstraint,
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:) name:BNBackgroundDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(audioSessionInterrupted:) name:AVAudioSessionInterruptionNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(audioSessionRouteChanged:) name:AVAudioSessionRouteChangeNotification object:nil];
    [self applyTheme];
    [self loadAudioContent];
}

- (BOOL)bn_shouldAllowInteractivePopAtPoint:(CGPoint)point {
    if (!self.isViewLoaded || self.scrubber.hidden) return YES;
    CGPoint scrubberPoint = [self.scrubber convertPoint:point fromView:nil];
    if (CGRectContainsPoint(CGRectInset(self.scrubber.bounds, -BNSpace12, -BNSpace16), scrubberPoint)) {
        return NO;
    }
    return YES;
}

- (void)playButtonTouchDown {
    if ([BNTheme sharedTheme].reduceMotion) return;
    [UIView animateWithDuration:BNMotionPress delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.playButton.alpha = 0.78;
    } completion:nil];
}

- (void)playButtonTouchUp {
    [UIView animateWithDuration:BNMotionRelease delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.playButton.alpha = 1.0;
    } completion:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (!self.tornDown && self.player && self.playerReady) {
        [self registerRemoteCommands];
        [self updateNowPlayingInfo];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.isMovingFromParentViewController || self.isBeingDismissed) {
        if (self.playing && self.player) {
            [self.player pause];
            self.playing = NO;
            self.statusLabel.text = @"已暂停";
            [self updatePlayButtonIcon];
        }
        [self unregisterRemoteCommands];
    }
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    BOOL removedFromNav = (self.navigationController != nil && ![self.navigationController.viewControllers containsObject:self]);
    BOOL dismissed = (!self.navigationController && !self.presentingViewController);
    if (self.isMovingFromParentViewController || self.isBeingDismissed || !self.parentViewController || removedFromNav || dismissed) {
        [self teardownPlayer];
    }
}

- (void)didMoveToParentViewController:(UIViewController *)parent {
    [super didMoveToParentViewController:parent];
    if (!parent) {
        [self teardownPlayer];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = CGRectGetWidth(self.view.bounds);
    CGFloat h = CGRectGetHeight(self.view.bounds);
    if (w <= 0 || h <= 0) return;
    CGFloat edge = (w < 420.0) ? BNLayoutEdgeCompact : BNLayoutEdgeWide;
    if (fabs(edge - self.lastHorizontalEdge) > 0.5) {
        self.lastHorizontalEdge = edge;
        self.headerLeadingConstraint.constant = edge;
        self.headerTrailingConstraint.constant = -edge;
        self.headerFillConstraint.constant = -edge * 2.0;
        self.stateLeadingConstraint.constant = edge;
        self.stateTrailingConstraint.constant = -edge;
    }
    CGFloat cardW = MIN(460.0, MAX(240.0, w - edge * 2.0));
    self.cardWidthConstraint.constant = cardW;
    CGFloat coverSide = (h < 500.0) ? 124.0 : ((h < 580.0 || w < 380.0) ? 148.0 : 196.0);
    self.coverSideConstraint.constant = coverSide;
    CGFloat btnSide = CGRectGetHeight(self.playButton.bounds);
    if (btnSide > 0) {
        self.playButton.layer.cornerRadius = btnSide * 0.5;
    }
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.view.backgroundColor = [theme color:BNColorRoleBackground];
    [self.backdropView refreshAppearance];
    self.scrollView.indicatorStyle = theme.isDark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    [self.headerView applyTheme];
    BNStyleSurfaceCard(self.cardView, BNRadiusPanel);
    self.coverView.backgroundColor = [theme color:BNColorRoleControlFill];
    self.coverView.layer.cornerRadius = [theme radius:BNRadiusSurface];
    BNStyleAvatarRing(self.coverView);
    self.placeholderIcon.image = [theme iconNamed:@"play" size:32 filled:YES];
    self.placeholderIcon.tintColor = [theme color:BNColorRoleTextTertiary];

    self.titleLabel.font = [theme font:BNTextRoleSectionTitle];
    self.titleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.artistLabel.font = [theme font:BNTextRoleBody];
    self.artistLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.introLabel.font = [theme font:BNTextRoleMeta];
    self.introLabel.textColor = [theme color:BNColorRoleTextTertiary];

    self.scrubber.minimumTrackTintColor = [theme color:BNColorRoleAccent];
    self.scrubber.maximumTrackTintColor = [theme color:BNColorRoleControlFill];
    self.scrubber.thumbTintColor = [theme color:BNColorRoleAccent];
    self.elapsedLabel.font = [theme monospacedFont:BNTextRoleMicro];
    self.elapsedLabel.textColor = [theme color:BNColorRoleTextTertiary];
    self.durationLabel.font = [theme monospacedFont:BNTextRoleMicro];
    self.durationLabel.textColor = [theme color:BNColorRoleTextTertiary];

    self.playButton.backgroundColor = [theme color:BNColorRoleAccent];
    self.playButton.tintColor = [theme color:BNColorRoleOnAccent];
    [self updatePlayButtonIcon];

    self.loadingSpinner.color = [theme color:BNColorRoleOnAccent];
    self.statusLabel.font = [theme font:BNTextRoleMeta];
    self.statusLabel.textColor = [theme color:BNColorRoleTextTertiary];
    [self.stateView applyTheme];
}

- (void)themeChanged:(NSNotification *)note {
    [self applyTheme];
}

- (void)updatePlayButtonIcon {
    BNTheme *theme = [BNTheme sharedTheme];
    if (self.loadingSpinner.isAnimating) {
        [self.playButton setImage:nil forState:UIControlStateNormal];
        return;
    }
    NSString *icon = self.playing ? @"pause" : @"play";
    [self.playButton setImage:[theme iconNamed:icon size:24 filled:YES] forState:UIControlStateNormal];
}

#pragma mark - Load & Audio Playback

- (void)loadAudioContent {
    self.loadGeneration += 1;
    NSInteger gen = self.loadGeneration;
    [self teardownPlayer];
    self.tornDown = NO;
    self.stateView.hidden = YES;
    self.cardView.hidden = NO;
    self.playButton.enabled = NO;
    self.scrubber.enabled = NO;
    [self.loadingSpinner startAnimating];
    [self updatePlayButtonIcon];
    self.statusLabel.text = @"正在加载音频信息…";

    __weak typeof(self) weakSelf = self;
    [[BNBiliClient sharedClient] fetchAudioInfoForSid:self.sid completion:^(NSDictionary *info, NSError *infoError) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || gen != self.loadGeneration || self.tornDown) return;
        if (info) {
            NSString *title = [info[@"title"] isKindOfClass:NSString.class] ? info[@"title"] : @"";
            NSString *author = [info[@"author"] isKindOfClass:NSString.class] ? info[@"author"] : @"";
            NSString *uname = [info[@"uname"] isKindOfClass:NSString.class] ? info[@"uname"] : @"";
            NSString *intro = [info[@"intro"] isKindOfClass:NSString.class] ? info[@"intro"] : @"";
            NSString *cover = [info[@"cover"] isKindOfClass:NSString.class] ? info[@"cover"] : @"";
            double dur = [info[@"duration"] doubleValue];

            if (title.length) {
                self.titleLabel.text = title;
                self.nowPlayingTitle = title;
            }
            NSString *artist = author.length ? author : (uname.length ? uname : @"UP主音频");
            self.artistLabel.text = artist;
            self.nowPlayingArtist = artist;
            [self updateNowPlayingInfo];
            self.introLabel.text = intro.length ? intro : [NSString stringWithFormat:@"音频编号 au%lld", self.sid];
            if (dur > 0) {
                self.totalSeconds = dur;
                self.scrubber.maximumValue = (float)dur;
                self.durationLabel.text = BNFormatDuration((long long)llround(dur));
            }
            if (cover.length) {
                if (self.coverToken) [[BNImageLoader sharedLoader] cancelImageLoad:self.coverToken];
                self.coverToken = [[BNImageLoader sharedLoader] loadImageAtURL:cover targetWidth:360 completion:^(UIImage *image) {
                    __strong typeof(weakSelf) inner = weakSelf;
                    if (!inner) return;
                    inner.coverToken = nil;
                    if (image) {
                        inner.coverView.image = image;
                        inner.placeholderIcon.hidden = YES;
                    }
                }];
            }
        }

        [[BNBiliClient sharedClient] fetchAudioStreamURLForSid:self.sid completion:^(NSString *streamURL, NSError *streamError) {
            __strong typeof(weakSelf) inner = weakSelf;
            if (!inner || gen != inner.loadGeneration || inner.tornDown) return;
            if (streamError || !streamURL.length) {
                [inner.loadingSpinner stopAnimating];
                [inner updatePlayButtonIcon];
                if (!info) {
                    inner.cardView.hidden = YES;
                    [inner.stateView configureKind:BNStateKindError
                                             title:@"音频加载失败"
                                           message:streamError.localizedDescription ?: infoError.localizedDescription ?: @"请稍后重试"
                                        retryTitle:@"重试"];
                    inner.stateView.hidden = NO;
                } else {
                    inner.statusLabel.text = streamError.localizedDescription ?: @"暂无可播放音频源";
                }
                return;
            }
            [inner startAudioPlaybackWithURLString:streamURL];
        }];
    }];
}

- (void)startAudioPlaybackWithURLString:(NSString *)urlString {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url || self.tornDown) return;

    NSError *sessionError = nil;
    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:&sessionError];
    [[AVAudioSession sharedInstance] setActive:YES error:&sessionError];

    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:@{
        @"AVURLAssetHTTPHeaderFieldsKey": @{
            @"Referer": @"https://www.bilibili.com/",
            @"User-Agent": BNAudioUserAgent,
        }
    }];
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];
    AVPlayer *player = [AVPlayer playerWithPlayerItem:item];

    self.playerItem = item;
    self.player = player;
    [item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(audioDidFinish:)
                                                 name:AVPlayerItemDidPlayToEndTimeNotification
                                               object:item];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(audioDidFail:)
                                                 name:AVPlayerItemFailedToPlayToEndTimeNotification
                                               object:item];

    __weak typeof(self) weakSelf = self;
    self.timeObserver = [player addPeriodicTimeObserverForInterval:CMTimeMakeWithSeconds(0.25, NSEC_PER_SEC)
                                                             queue:dispatch_get_main_queue()
                                                        usingBlock:^(CMTime time) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tornDown || self.scrubbing) return;
        double sec = CMTimeGetSeconds(time);
        if (isnan(sec) || sec < 0) sec = 0;
        self.currentSeconds = sec;
        self.elapsedLabel.text = BNFormatDuration((long long)llround(sec));
        if (self.totalSeconds > 0) {
            self.scrubber.value = (float)MIN(sec, self.totalSeconds);
        }
        long long roundedSec = (long long)llround(sec);
        if (roundedSec != self.lastNowPlayingSecond) {
            self.lastNowPlayingSecond = roundedSec;
            [self updateNowPlayingInfo];
        }
    }];

    self.playing = YES;
    self.statusLabel.text = @"正在缓冲…";
    [self registerRemoteCommands];
    [player play];
    [self updateNowPlayingInfo];
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey,id> *)change
                       context:(void *)context {
    if (object != self.playerItem || ![keyPath isEqualToString:@"status"]) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.tornDown || object != self.playerItem) return;
        if (self.playerItem.status == AVPlayerItemStatusReadyToPlay) {
            self.playerReady = YES;
            self.playButton.enabled = YES;
            [self.loadingSpinner stopAnimating];
            [self updatePlayButtonIcon];
            double itemDuration = CMTimeGetSeconds(self.playerItem.duration);
            if (!isnan(itemDuration) && itemDuration > 0) {
                self.totalSeconds = itemDuration;
                self.scrubber.maximumValue = (float)itemDuration;
                self.durationLabel.text = BNFormatDuration((long long)llround(itemDuration));
            }
            self.scrubber.enabled = self.totalSeconds > 0;
            self.statusLabel.text = self.playing ? @"正在播放" : @"已暂停";
            [self updateNowPlayingInfo];
        } else if (self.playerItem.status == AVPlayerItemStatusFailed) {
            self.playerReady = NO;
            self.playing = NO;
            [self.loadingSpinner stopAnimating];
            [self updatePlayButtonIcon];
            self.statusLabel.text = self.playerItem.error.localizedDescription ?: @"音频解码失败";
            [self updateNowPlayingInfo];
        }
    });
}

- (void)audioDidFinish:(NSNotification *)note {
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.tornDown) return;
        self.playing = NO;
        self.currentSeconds = 0;
        [self updatePlayButtonIcon];
        self.statusLabel.text = @"播放完成，点击重新播放";
        [self.player seekToTime:kCMTimeZero];
        self.scrubber.value = 0;
        self.elapsedLabel.text = @"00:00";
        [self updateNowPlayingInfo];
    });
}

- (void)audioDidFail:(NSNotification *)note {
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.tornDown) return;
        self.playing = NO;
        [self.loadingSpinner stopAnimating];
        [self updatePlayButtonIcon];
        self.statusLabel.text = @"音频流播放中断";
        [self updateNowPlayingInfo];
    });
}

- (void)playTapped {
    if (!self.player || !self.playerReady) return;
    if (self.playing) {
        [self.player pause];
        self.playing = NO;
        self.statusLabel.text = @"已暂停";
    } else {
        [[AVAudioSession sharedInstance] setActive:YES error:nil];
        [self.player play];
        self.playing = YES;
        self.statusLabel.text = @"正在播放";
    }
    [self updatePlayButtonIcon];
    [self updateNowPlayingInfo];
}

- (void)scrubberDown {
    self.scrubbing = YES;
}

- (void)scrubberChanged {
    self.elapsedLabel.text = BNFormatDuration((long long)llround(self.scrubber.value));
}

- (void)scrubberReleased {
    double target = self.scrubber.value;
    CMTime cmTarget = CMTimeMakeWithSeconds(target, NSEC_PER_SEC);
    __weak typeof(self) weakSelf = self;
    [self.player seekToTime:cmTarget completionHandler:^(BOOL finished) {
        (void)finished;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self.scrubbing = NO;
            self.currentSeconds = target;
            [self updateNowPlayingInfo];
        });
    }];
}

- (void)audioSessionInterrupted:(NSNotification *)note {
    NSNumber *typeNum = note.userInfo[AVAudioSessionInterruptionTypeKey];
    if (!typeNum) return;
    AVAudioSessionInterruptionType type = (AVAudioSessionInterruptionType)typeNum.unsignedIntegerValue;
    NSNumber *optsNum = note.userInfo[AVAudioSessionInterruptionOptionKey];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.tornDown || !self.player) return;
        if (type == AVAudioSessionInterruptionTypeBegan) {
            self.interruptedWhilePlaying = self.playing;
            if (self.playing) {
                [self.player pause];
                self.playing = NO;
                self.statusLabel.text = @"已暂停";
                [self updatePlayButtonIcon];
                [self updateNowPlayingInfo];
            }
        } else if (type == AVAudioSessionInterruptionTypeEnded) {
            AVAudioSessionInterruptionOptions options = (AVAudioSessionInterruptionOptions)optsNum.unsignedIntegerValue;
            BOOL shouldResume = (options & AVAudioSessionInterruptionOptionShouldResume) != 0;
            BOOL wasPlaying = self.interruptedWhilePlaying;
            self.interruptedWhilePlaying = NO;
            if (shouldResume && wasPlaying && self.playerReady) {
                [[AVAudioSession sharedInstance] setActive:YES error:nil];
                [self.player play];
                self.playing = YES;
                self.statusLabel.text = @"正在播放";
                [self updatePlayButtonIcon];
                [self updateNowPlayingInfo];
            }
        }
    });
}

- (void)audioSessionRouteChanged:(NSNotification *)note {
    NSNumber *reasonNum = note.userInfo[AVAudioSessionRouteChangeReasonKey];
    if (!reasonNum) return;
    AVAudioSessionRouteChangeReason reason = (AVAudioSessionRouteChangeReason)reasonNum.unsignedIntegerValue;
    if (reason != AVAudioSessionRouteChangeReasonOldDeviceUnavailable) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.tornDown || !self.player || !self.playing) return;
        [self.player pause];
        self.playing = NO;
        self.interruptedWhilePlaying = NO;
        self.statusLabel.text = @"已暂停";
        [self updatePlayButtonIcon];
        [self updateNowPlayingInfo];
    });
}

- (void)updateNowPlayingInfo {
    if (self.tornDown || !self.remoteCommandsRegistered) return;
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    NSString *title = self.nowPlayingTitle.length ? self.nowPlayingTitle : self.titleLabel.text;
    if (title.length) info[MPMediaItemPropertyTitle] = title;
    if (self.nowPlayingArtist.length) info[MPMediaItemPropertyArtist] = self.nowPlayingArtist;
    if (self.totalSeconds > 0) info[MPMediaItemPropertyPlaybackDuration] = @(self.totalSeconds);
    double elapsed = self.player ? CMTimeGetSeconds([self.player currentTime]) : self.currentSeconds;
    if (!isfinite(elapsed) || elapsed < 0) elapsed = self.currentSeconds;
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(MAX(0.0, elapsed));
    info[MPNowPlayingInfoPropertyPlaybackRate] = @(self.playing ? 1.0 : 0.0);
    info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = @(1.0);
    [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = info;
}

- (void)registerRemoteCommands {
    if (self.remoteCommandsRegistered) return;
    self.remoteCommandsRegistered = YES;
    MPRemoteCommandCenter *center = [MPRemoteCommandCenter sharedCommandCenter];
    center.playCommand.enabled = YES;
    center.pauseCommand.enabled = YES;
    center.togglePlayPauseCommand.enabled = YES;
    center.changePlaybackPositionCommand.enabled = YES;
    [center.playCommand addTarget:self action:@selector(handleRemotePlay:)];
    [center.pauseCommand addTarget:self action:@selector(handleRemotePause:)];
    [center.togglePlayPauseCommand addTarget:self action:@selector(handleRemoteTogglePlayPause:)];
    [center.changePlaybackPositionCommand addTarget:self action:@selector(handleRemoteChangePosition:)];
}

- (void)unregisterRemoteCommands {
    if (!self.remoteCommandsRegistered) return;
    self.remoteCommandsRegistered = NO;
    MPRemoteCommandCenter *center = [MPRemoteCommandCenter sharedCommandCenter];
    [center.playCommand removeTarget:self];
    [center.pauseCommand removeTarget:self];
    [center.togglePlayPauseCommand removeTarget:self];
    [center.changePlaybackPositionCommand removeTarget:self];
    [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = nil;
}

- (MPRemoteCommandHandlerStatus)handleRemotePlay:(MPRemoteCommandEvent *)event {
    (void)event;
    if (self.tornDown || !self.player || !self.playerReady) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem;
    __weak typeof(self) weakSelf = self;
    void (^work)(void) = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tornDown || !self.player || !self.playerReady || self.playing) return;
        [[AVAudioSession sharedInstance] setActive:YES error:nil];
        [self.player play];
        self.playing = YES;
        self.statusLabel.text = @"正在播放";
        [self updatePlayButtonIcon];
        [self updateNowPlayingInfo];
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
    return MPRemoteCommandHandlerStatusSuccess;
}

- (MPRemoteCommandHandlerStatus)handleRemotePause:(MPRemoteCommandEvent *)event {
    (void)event;
    if (self.tornDown || !self.player) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem;
    __weak typeof(self) weakSelf = self;
    void (^work)(void) = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.tornDown || !self.player || !self.playing) return;
        [self.player pause];
        self.playing = NO;
        self.statusLabel.text = @"已暂停";
        [self updatePlayButtonIcon];
        [self updateNowPlayingInfo];
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
    return MPRemoteCommandHandlerStatusSuccess;
}

- (MPRemoteCommandHandlerStatus)handleRemoteTogglePlayPause:(MPRemoteCommandEvent *)event {
    (void)event;
    if (self.tornDown || !self.player || !self.playerReady) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem;
    __weak typeof(self) weakSelf = self;
    if ([NSThread isMainThread]) [self playTapped];
    else dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf playTapped]; });
    return MPRemoteCommandHandlerStatusSuccess;
}

- (MPRemoteCommandHandlerStatus)handleRemoteChangePosition:(MPChangePlaybackPositionCommandEvent *)event {
    if (self.tornDown || !self.player || !self.playerReady) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem;
    double target = event.positionTime;
    if (!isfinite(target) || target < 0) target = 0;
    if (self.totalSeconds > 0) target = MIN(target, self.totalSeconds);
    CMTime cmTarget = CMTimeMakeWithSeconds(target, NSEC_PER_SEC);
    __weak typeof(self) weakSelf = self;
    void (^seekWork)(void) = ^{
        __strong typeof(weakSelf) outerSelf = weakSelf;
        if (!outerSelf || outerSelf.tornDown || !outerSelf.player) return;
        [outerSelf.player seekToTime:cmTarget completionHandler:^(BOOL finished) {
            (void)finished;
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || self.tornDown) return;
                self.currentSeconds = target;
                self.elapsedLabel.text = BNFormatDuration((long long)llround(target));
                if (self.totalSeconds > 0) self.scrubber.value = (float)MIN(target, self.totalSeconds);
                [self updateNowPlayingInfo];
            });
        }];
    };
    if ([NSThread isMainThread]) seekWork();
    else dispatch_async(dispatch_get_main_queue(), seekWork);
    return MPRemoteCommandHandlerStatusSuccess;
}

- (void)teardownPlayer {
    self.loadGeneration += 1;
    if (self.coverToken) {
        [[BNImageLoader sharedLoader] cancelImageLoad:self.coverToken];
        self.coverToken = nil;
    }
    [self unregisterRemoteCommands];
    if (self.tornDown && !self.player && !self.playerItem) return;
    self.tornDown = YES;
    self.playing = NO;
    self.playerReady = NO;
    self.interruptedWhilePlaying = NO;
    if (self.player && self.timeObserver) {
        [self.player removeTimeObserver:self.timeObserver];
        self.timeObserver = nil;
    }
    if (self.playerItem) {
        [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:self.playerItem];
        [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemFailedToPlayToEndTimeNotification object:self.playerItem];
        @try {
            [self.playerItem removeObserver:self forKeyPath:@"status"];
        } @catch (NSException *exception) {
            (void)exception;
        }
        [self.playerItem cancelPendingSeeks];
        if ([self.playerItem.asset isKindOfClass:AVURLAsset.class]) {
            [(AVURLAsset *)self.playerItem.asset cancelLoading];
        }
        self.playerItem = nil;
    }
    if (self.player) {
        [self.player pause];
        [self.player replaceCurrentItemWithPlayerItem:nil];
        self.player = nil;
    }
}

@end
