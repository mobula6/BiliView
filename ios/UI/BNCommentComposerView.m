#import "BNCommentComposerView.h"
#import "BNTheme.h"
#import "BNAccountSession.h"
#import "BNImageLoader.h"

@interface BNComposerHitButton : UIButton
@property (nonatomic, assign) UIEdgeInsets hitOutsets;
@end

@implementation BNComposerHitButton
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    (void)event;
    if (self.hidden || !self.userInteractionEnabled || self.alpha <= 0.01) return NO;
    CGRect expanded = CGRectMake(CGRectGetMinX(self.bounds) - self.hitOutsets.left,
                                 CGRectGetMinY(self.bounds) - self.hitOutsets.top,
                                 CGRectGetWidth(self.bounds) + self.hitOutsets.left + self.hitOutsets.right,
                                 CGRectGetHeight(self.bounds) + self.hitOutsets.top + self.hitOutsets.bottom);
    return CGRectContainsPoint(expanded, point);
}
@end

@interface BNCommentComposerView () <UITextFieldDelegate>
@property (nonatomic, strong) UIView *topDivider;
@property (nonatomic, strong) UILabel *contextLabel;
@property (nonatomic, strong) BNComposerHitButton *cancelButton;
@property (nonatomic, strong) UITextField *textField;
@property (nonatomic, strong) BNComposerHitButton *emojiButton;
@property (nonatomic, strong) BNComposerHitButton *accountButton;
@property (nonatomic, strong) UIImageView *accountAvatarView;
@property (nonatomic, strong) UILabel *accountInitialLabel;
@property (nonatomic, strong) BNComposerHitButton *sendButton;
@property (nonatomic, copy) NSString *placeholderText;
@property (nonatomic, copy) NSString *accountFaceURL;
@property (nonatomic, copy) NSString *accountDisplayName;
@property (nonatomic, assign) NSInteger avatarGeneration;
@property (nonatomic, assign) BOOL showsAccountAvatar;
@property (nonatomic, assign) BOOL senderIsSecondary;
@property (nonatomic, assign) NSRange savedCursorRange;
@property (nonatomic, assign) BOOL sending;
@end

@implementation BNCommentComposerView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    BNTheme *theme = [BNTheme sharedTheme];
    self.backgroundColor = [theme color:BNColorRoleBackgroundElevated];
    _savedCursorRange = NSMakeRange(NSNotFound, 0);

    _topDivider = [UIView new];
    [self addSubview:_topDivider];

    _contextLabel = [UILabel new];
    _contextLabel.font = [theme font:BNTextRoleMeta];
    _contextLabel.textColor = [theme color:BNColorRoleTextSecondary];
    _contextLabel.numberOfLines = 1;
    _contextLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _contextLabel.hidden = YES;
    [self addSubview:_contextLabel];

    _cancelButton = [BNComposerHitButton buttonWithType:UIButtonTypeCustom];
    _cancelButton.hitOutsets = UIEdgeInsetsMake(8.0, 8.0, 8.0, 8.0);
    _cancelButton.hidden = YES;
    _cancelButton.accessibilityLabel = @"关闭回复";
    [_cancelButton setImage:[theme iconNamed:@"close" size:BNIconSizeSmall filled:NO] forState:UIControlStateNormal];
    [_cancelButton addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_cancelButton];

    _textField = [UITextField new];
    _textField.font = [theme font:BNTextRoleCommentInput];
    _textField.returnKeyType = UIReturnKeySend;
    _textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _textField.keyboardAppearance = [theme keyboardAppearance];
    _textField.delegate = self;
    _textField.layer.cornerRadius = [theme radius:BNRadiusControl];
    _textField.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, BNSpace12, 10)];
    _textField.leftViewMode = UITextFieldViewModeAlways;
    [_textField addTarget:self action:@selector(textDidChange) forControlEvents:UIControlEventEditingChanged];
    [self addSubview:_textField];

    _emojiButton = [BNComposerHitButton buttonWithType:UIButtonTypeCustom];
    _emojiButton.hitOutsets = UIEdgeInsetsMake(4.0, 4.0, 4.0, 4.0);
    _emojiButton.accessibilityLabel = @"表情";
    [_emojiButton addTarget:self action:@selector(emojiTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_emojiButton];

    _accountButton = [BNComposerHitButton buttonWithType:UIButtonTypeCustom];
    _accountButton.hitOutsets = UIEdgeInsetsMake(4.0, 3.0, 4.0, 3.0);
    _accountButton.hidden = YES;
    _accountButton.accessibilityLabel = @"切换评论发送账号";
    [_accountButton addTarget:self action:@selector(accountTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_accountButton];

    _accountAvatarView = [UIImageView new];
    _accountAvatarView.contentMode = UIViewContentModeScaleAspectFill;
    _accountAvatarView.clipsToBounds = YES;
    _accountAvatarView.userInteractionEnabled = NO;
    [_accountButton addSubview:_accountAvatarView];

    _accountInitialLabel = [UILabel new];
    _accountInitialLabel.textAlignment = NSTextAlignmentCenter;
    _accountInitialLabel.userInteractionEnabled = NO;
    _accountInitialLabel.text = @"账";
    [_accountAvatarView addSubview:_accountInitialLabel];

    _sendButton = [BNComposerHitButton buttonWithType:UIButtonTypeSystem];
    _sendButton.hitOutsets = UIEdgeInsetsMake(4.0, 2.0, 4.0, 4.0);
    [_sendButton setTitle:@"发送" forState:UIControlStateNormal];
    _sendButton.titleLabel.font = [theme font:BNTextRoleButton];
    _sendButton.layer.cornerRadius = [theme radius:BNRadiusControl];
    [_sendButton addTarget:self action:@selector(sendTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_sendButton];

    _accountFaceURL = @"";
    _accountDisplayName = @"";
    [self applyTheme];
    [self updateSendButtonState];
    return self;
}

- (NSString *)text {
    return [self.textField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

- (CGFloat)preferredHeight {
    return self.contextLabel.hidden ? 64.0 : 90.0;
}

- (void)configureWithContext:(NSString *)context placeholder:(NSString *)placeholder {
    BOOL hasContext = context.length > 0;
    self.contextLabel.text = context ?: @"";
    self.contextLabel.hidden = !hasContext;
    self.cancelButton.hidden = !hasContext;
    self.placeholderText = placeholder.length ? placeholder : @"发一条友善的评论";
    [self updatePlaceholderAppearance];
    [self updateSendButtonState];
    [self setNeedsLayout];
}

- (void)configureSenderAccount:(nullable BNAccountSlotInfo *)slotInfo showAvatar:(BOOL)showAvatar {
    BOOL shouldShow = showAvatar && slotInfo != nil;
    BOOL visibilityChanged = (self.showsAccountAvatar != shouldShow);
    self.showsAccountAvatar = shouldShow;
    self.accountButton.hidden = !shouldShow;
    if (!shouldShow) {
        self.senderIsSecondary = NO;
        self.accountFaceURL = @"";
        self.accountDisplayName = @"";
        self.accountAvatarView.image = nil;
        if (visibilityChanged) [self setNeedsLayout];
        return;
    }

    self.senderIsSecondary = !slotInfo.isMain;
    NSString *name = slotInfo.uname.length ? slotInfo.uname : (slotInfo.isMain ? @"主号" : @"副号");
    NSString *face = slotInfo.face ?: @"";
    self.accountButton.accessibilityLabel = [NSString stringWithFormat:@"当前评论身份：%@，点击切换", name];
    self.accountInitialLabel.text = name.length ? [name substringToIndex:1] : @"账";

    BOOL faceChanged = ![self.accountFaceURL isEqualToString:face];
    self.accountFaceURL = face;
    self.accountDisplayName = name;
    if (faceChanged) {
        self.avatarGeneration += 1;
        NSInteger generation = self.avatarGeneration;
        self.accountAvatarView.image = nil;
        self.accountInitialLabel.hidden = NO;
        if (face.length) {
            __weak typeof(self) weakSelf = self;
            [[BNImageLoader sharedLoader] loadAvatarAtURL:face targetWidth:64 completion:^(UIImage *image) {
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || generation != self.avatarGeneration || !image) return;
                self.accountAvatarView.image = image;
                self.accountInitialLabel.hidden = YES;
            }];
        }
    } else if (self.accountAvatarView.image == nil) {
        self.accountInitialLabel.hidden = NO;
    }
    [self updateAccountAvatarAppearance];
    if (visibilityChanged) [self setNeedsLayout];
}

- (CGRect)accountButtonFrameInView:(nullable UIView *)targetView {
    UIView *dest = targetView ?: self;
    if (self.accountButton.hidden) return CGRectZero;
    return [self.accountButton convertRect:self.accountButton.bounds toView:dest];
}

- (void)focus {
    [self.textField becomeFirstResponder];
}

- (void)resign {
    [self captureCursorRange];
    [self.textField resignFirstResponder];
}

- (void)clear {
    self.textField.text = @"";
    self.savedCursorRange = NSMakeRange(0, 0);
    [self updateSendButtonState];
}

- (void)setText:(NSString *)text {
    self.textField.text = text;
    self.savedCursorRange = NSMakeRange(self.textField.text.length, 0);
    [self updateSendButtonState];
}

- (void)setEmojiActive:(BOOL)emojiActive {
    _emojiActive = emojiActive;
    [self updateEmojiButtonAppearance];
}

- (void)captureCursorRange {
    UITextRange *range = self.textField.selectedTextRange;
    if (!range) return;
    NSInteger loc = [self.textField offsetFromPosition:self.textField.beginningOfDocument toPosition:range.start];
    NSInteger len = [self.textField offsetFromPosition:range.start toPosition:range.end];
    if (loc >= 0 && len >= 0) {
        self.savedCursorRange = NSMakeRange((NSUInteger)loc, (NSUInteger)len);
    }
}

- (NSRange)activeNSRange {
    [self captureCursorRange];
    NSString *current = self.textField.text ?: @"";
    if (self.savedCursorRange.location == NSNotFound) {
        return NSMakeRange(current.length, 0);
    }
    NSUInteger loc = MIN(self.savedCursorRange.location, current.length);
    NSUInteger len = MIN(self.savedCursorRange.length, current.length - loc);
    return NSMakeRange(loc, len);
}

- (void)applyCursorOffset:(NSUInteger)offset {
    self.savedCursorRange = NSMakeRange(offset, 0);
    if (self.textField.isFirstResponder) {
        UITextPosition *pos = [self.textField positionFromPosition:self.textField.beginningOfDocument offset:(NSInteger)offset];
        if (pos) {
            self.textField.selectedTextRange = [self.textField textRangeFromPosition:pos toPosition:pos];
        }
    }
}

- (void)insertTextAtCursor:(NSString *)text {
    if (!text.length || self.sending) return;
    UITextRange *selected = self.textField.selectedTextRange;
    if (selected) {
        [self.textField replaceRange:selected withText:text];
        [self captureCursorRange];
    } else {
        NSString *current = self.textField.text ?: @"";
        NSRange range = [self activeNSRange];
        self.textField.text = [current stringByReplacingCharactersInRange:range withString:text];
        [self applyCursorOffset:(range.location + text.length)];
    }
    [self updateSendButtonState];
}

- (void)deleteBackwardSmartEmote {
    if (self.sending) return;
    NSString *current = self.textField.text ?: @"";
    if (!current.length) return;
    NSRange sel = [self activeNSRange];
    NSRange delRange = NSMakeRange(0, 0);
    if (sel.length > 0) {
        delRange = sel;
    } else {
        if (sel.location == 0) return;
        NSUInteger end = sel.location;
        if ([current characterAtIndex:end - 1] == ']') {
            NSUInteger minSearch = end > 24 ? (end - 24) : 0;
            for (NSUInteger idx = end - 1; idx > minSearch; ) {
                idx -= 1;
                unichar ch = [current characterAtIndex:idx];
                if (ch == '[') {
                    delRange = NSMakeRange(idx, end - idx);
                    break;
                }
                if (ch == ']' || ch == '\n' || ch == '\r') {
                    break;
                }
            }
        }
        if (delRange.length == 0) {
            delRange = [current rangeOfComposedCharacterSequenceAtIndex:end - 1];
        }
    }
    if (delRange.length == 0) return;
    self.textField.text = [current stringByReplacingCharactersInRange:delRange withString:@""];
    [self applyCursorOffset:delRange.location];
    [self updateSendButtonState];
}

- (void)setSending:(BOOL)sending {
    _sending = sending;
    self.sendButton.enabled = !sending;
    self.emojiButton.enabled = !sending;
    self.accountButton.enabled = !sending;
    self.textField.enabled = !sending;
    [self updateSendButtonState];
}

- (void)textDidChange {
    [self captureCursorRange];
    [self updateSendButtonState];
}

- (void)textFieldDidBeginEditing:(UITextField *)textField {
    if (self.textFieldFocusHandler) self.textFieldFocusHandler();
}

- (void)textFieldDidEndEditing:(UITextField *)textField {
    [self captureCursorRange];
    if (self.textFieldBlurHandler) self.textFieldBlurHandler();
}

- (void)emojiTapped {
    if (self.sending) return;
    [self captureCursorRange];
    if (self.emojiToggleHandler) self.emojiToggleHandler();
}

- (void)accountTapped {
    if (self.sending || self.accountButton.hidden) return;
    if (self.accountTapHandler) self.accountTapHandler(self.accountButton);
}

- (void)updateSendButtonState {
    BOOL hasText = self.text.length > 0;
    BOOL enabled = hasText && !self.sending;
    self.sendButton.enabled = enabled;
    BNTheme *theme = [BNTheme sharedTheme];
    self.sendButton.alpha = 1.0;
    self.sendButton.backgroundColor = enabled ? [theme color:BNColorRoleAccent] : [theme color:BNColorRoleControlFill];
    [self.sendButton setTitleColor:(enabled ? [theme color:BNColorRoleOnAccent] : [theme color:BNColorRoleTextTertiary])
                          forState:UIControlStateNormal];
}

- (void)updatePlaceholderAppearance {
    NSString *placeholder = self.placeholderText.length ? self.placeholderText : @"发一条友善的评论";
    BNTheme *theme = [BNTheme sharedTheme];
    NSDictionary *attrs = @{
        NSFontAttributeName: [theme font:BNTextRoleCommentInput],
        NSForegroundColorAttributeName: [theme color:BNColorRoleTextTertiary],
    };
    self.textField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder attributes:attrs];
}

- (void)cancelTapped {
    [self resign];
    if (self.cancelHandler) self.cancelHandler();
}

- (void)sendTapped {
    if (self.sending) return;
    NSString *text = self.text;
    if (!text.length) {
        [self.textField becomeFirstResponder];
        return;
    }
    if (self.sendHandler) self.sendHandler(text);
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self sendTapped];
    return NO;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat onePixel = 1.0 / [UIScreen mainScreen].scale;
    self.topDivider.frame = CGRectMake(0, 0, width, onePixel);

    CGFloat edge = (CGFloat)BNSpace16;
    CGFloat gap = (CGFloat)BNSpace8;
    BOOL hasContext = !self.contextLabel.hidden;
    if (hasContext) {
        self.contextLabel.frame = CGRectMake(edge, 8.0, MAX(40.0, width - edge * 2.0 - 36.0), 20.0);
        self.cancelButton.frame = CGRectMake(width - edge - 28.0, 4.0, 28.0, 28.0);
    } else {
        self.contextLabel.frame = CGRectZero;
        self.cancelButton.frame = CGRectZero;
    }
    CGFloat rowY = hasContext ? 38.0 : 12.0;
    CGFloat rowHeight = 40.0;
    CGFloat sendWidth = self.showsAccountAvatar ? 56.0 : 60.0;
    CGFloat emojiSide = self.showsAccountAvatar ? 36.0 : 40.0;
    CGFloat sendX = width - edge - sendWidth;
    CGFloat emojiX = 0.0;
    if (self.showsAccountAvatar) {
        CGFloat compactGap = 6.0;
        CGFloat accountSide = 34.0;
        CGFloat accountX = sendX - compactGap - accountSide;
        emojiX = accountX - compactGap - emojiSide;
        self.accountButton.frame = CGRectMake(accountX, rowY, accountSide, rowHeight);
        CGFloat avatarSide = 30.0;
        self.accountAvatarView.frame = CGRectMake(floor((accountSide - avatarSide) / 2.0),
                                                  floor((rowHeight - avatarSide) / 2.0),
                                                  avatarSide,
                                                  avatarSide);
        self.accountInitialLabel.frame = self.accountAvatarView.bounds;
        self.accountAvatarView.layer.cornerRadius = CGRectGetHeight(self.accountAvatarView.bounds) / 2.0;
        gap = compactGap;
    } else {
        self.accountButton.frame = CGRectZero;
        emojiX = sendX - gap - emojiSide;
    }
    CGFloat fieldWidth = MAX(80.0, emojiX - gap - edge);
    self.textField.frame = CGRectMake(edge, rowY, fieldWidth, rowHeight);
    self.emojiButton.frame = CGRectMake(emojiX, rowY, emojiSide, rowHeight);
    self.sendButton.frame = CGRectMake(sendX, rowY, sendWidth, rowHeight);
    self.textField.layer.cornerRadius = CGRectGetHeight(self.textField.bounds) / 2.0;
    self.sendButton.layer.cornerRadius = CGRectGetHeight(self.sendButton.bounds) / 2.0;
}

- (void)updateAccountAvatarAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    self.accountAvatarView.backgroundColor = self.senderIsSecondary
        ? [theme color:BNColorRoleAccentSoft]
        : [theme color:BNColorRoleControlFill];
    self.accountAvatarView.layer.borderWidth = self.senderIsSecondary ? 1.5 : (1.0 / [UIScreen mainScreen].scale);
    self.accountAvatarView.layer.borderColor = self.senderIsSecondary
        ? [theme color:BNColorRoleAccent].CGColor
        : [theme color:BNColorRoleCardBorder].CGColor;
    self.accountInitialLabel.font = [theme font:BNTextRoleMeta];
    self.accountInitialLabel.textColor = self.senderIsSecondary
        ? [theme color:BNColorRoleAccent]
        : [theme color:BNColorRoleTextSecondary];
}

- (void)updateEmojiButtonAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    NSString *iconName = self.emojiActive ? @"keyboard" : @"mood-smile";
    [self.emojiButton setImage:[theme iconNamed:iconName size:BNIconSizeLarge filled:NO] forState:UIControlStateNormal];
    self.emojiButton.tintColor = self.emojiActive
        ? [theme color:BNColorRoleAccent]
        : [theme color:BNColorRoleTextSecondary];
    self.emojiButton.accessibilityLabel = self.emojiActive ? @"切换到键盘" : @"表情";
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.backgroundColor = [theme color:BNColorRoleBackgroundElevated];
    self.topDivider.backgroundColor = [theme color:BNColorRoleSeparator];
    self.contextLabel.textColor = [theme color:BNColorRoleTextSecondary];
    [self.cancelButton setImage:[theme iconNamed:@"close" size:BNIconSizeSmall filled:NO] forState:UIControlStateNormal];
    self.cancelButton.tintColor = [theme color:BNColorRoleTextSecondary];
    self.textField.backgroundColor = [theme color:BNColorRoleControlFill];
    self.textField.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    self.textField.layer.borderColor = [[theme color:BNColorRoleCardBorder] CGColor];
    self.textField.font = [theme font:BNTextRoleCommentInput];
    self.textField.textColor = [theme color:BNColorRoleTextPrimary];
    self.textField.tintColor = [theme color:BNColorRoleAccent];
    self.textField.keyboardAppearance = [theme keyboardAppearance];
    if (self.textField.isFirstResponder) [self.textField reloadInputViews];
    [self updatePlaceholderAppearance];
    [self updateEmojiButtonAppearance];
    [self updateAccountAvatarAppearance];
    [self updateSendButtonState];
}

@end
