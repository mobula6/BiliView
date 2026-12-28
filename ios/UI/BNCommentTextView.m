#import "BNCommentTextView.h"
#import "BNCommentText.h"

@interface BNCommentTextView ()
@property (nonatomic, copy) NSSet<NSString *> *pendingEmojiURLs;
@property (nonatomic, strong) UITapGestureRecognizer *linkTapGesture;
@property (nonatomic, strong, nullable) NSAttributedString *lastBuiltText;
@end

@implementation BNCommentTextView
@synthesize maximumLines = _maximumLines;

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.editable = NO;
    self.selectable = NO;
    self.scrollEnabled = NO;
    self.userInteractionEnabled = NO;
    self.clipsToBounds = YES;
    self.backgroundColor = UIColor.clearColor;
    self.textContainerInset = UIEdgeInsetsMake(1.0, 0.0, 1.0, 0.0);
    self.textContainer.lineFragmentPadding = 0;
    self.textContainer.lineBreakMode = NSLineBreakByWordWrapping;
    self.textContainer.heightTracksTextView = NO;
    self.textContainer.widthTracksTextView = NO;
    _pendingEmojiURLs = [NSSet set];

    _linkTapGesture = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleLinkTap:)];
    _linkTapGesture.enabled = NO;
    [self addGestureRecognizer:_linkTapGesture];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(emojiDidLoad:)
                                                 name:BNCommentEmojiDidLoadNotification
                                               object:nil];
    return self;
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(rebuildFromCoalescedEmojiLoad) object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setLinksEnabled:(BOOL)linksEnabled {
    _linksEnabled = linksEnabled;
    self.userInteractionEnabled = linksEnabled;
    self.linkTapGesture.enabled = linksEnabled;
}

- (void)setBodyBuilder:(NSAttributedString *(^)(void))builder {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(rebuildFromCoalescedEmojiLoad) object:nil];
    _bodyBuilder = [builder copy];
    if (!builder) {
        self.pendingEmojiURLs = [NSSet set];
        self.lastBuiltText = nil;
        if (self.attributedText.length > 0) self.attributedText = nil;
        return;
    }
    [self rebuild];
}

- (void)setContentOffset:(CGPoint)contentOffset {
    if (!self.scrollEnabled) {
        [super setContentOffset:CGPointZero];
        return;
    }
    [super setContentOffset:contentOffset];
}

- (void)layoutSubviews {
    CGFloat width = CGRectGetWidth(self.bounds);
    if (width > 0.0) {
        self.textContainer.heightTracksTextView = NO;
        self.textContainer.widthTracksTextView = NO;
        CGSize curSize = self.textContainer.size;
        if (fabs(curSize.width - width) > 0.5 || curSize.height < 10000.0) {
            self.textContainer.size = CGSizeMake(width, CGFLOAT_MAX);
            if (self.textStorage.length > 0) {
                [self.layoutManager invalidateLayoutForCharacterRange:NSMakeRange(0, self.textStorage.length)
                                                 actualCharacterRange:NULL];
                [self.layoutManager ensureLayoutForTextContainer:self.textContainer];
            }
        }
    }
    [super layoutSubviews];
    if (!self.scrollEnabled && !CGPointEqualToPoint(self.contentOffset, CGPointZero)) {
        [super setContentOffset:CGPointZero];
    }
}

- (void)setMaximumLines:(NSInteger)maximumLines {
    NSUInteger targetMax = (NSUInteger)MAX(maximumLines, 0);
    NSLineBreakMode targetMode = maximumLines > 0
        ? NSLineBreakByTruncatingTail
        : NSLineBreakByWordWrapping;
    if (_maximumLines == maximumLines &&
        self.textContainer.maximumNumberOfLines == targetMax &&
        self.textContainer.lineBreakMode == targetMode) {
        return;
    }
    _maximumLines = maximumLines;
    self.textContainer.heightTracksTextView = NO;
    self.textContainer.widthTracksTextView = NO;
    self.textContainer.maximumNumberOfLines = targetMax;
    self.textContainer.lineBreakMode = targetMode;
    CGFloat width = CGRectGetWidth(self.bounds);
    if (width > 0.0) {
        self.textContainer.size = CGSizeMake(width, CGFLOAT_MAX);
    }
    if (self.textStorage.length > 0) {
        [self.layoutManager ensureLayoutForTextContainer:self.textContainer];
        [self setNeedsLayout];
        [self setNeedsDisplay];
    }
}

- (void)rebuildFromCoalescedEmojiLoad {
    if (!self.bodyBuilder || self.pendingEmojiURLs.count == 0) return;
    [self rebuild];
}

- (void)emojiDidLoad:(NSNotification *)note {
    if (!self.bodyBuilder) return;
    if (self.pendingEmojiURLs.count == 0) return;
    NSString *url = [note.userInfo[@"url"] isKindOfClass:NSString.class] ? note.userInfo[@"url"] : nil;
    if (url.length && ![self.pendingEmojiURLs containsObject:url]) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(rebuildFromCoalescedEmojiLoad) object:nil];
    [self performSelector:@selector(rebuildFromCoalescedEmojiLoad)
               withObject:nil
               afterDelay:0.06
                  inModes:@[NSDefaultRunLoopMode]];
}

- (void)rebuild {
    if (!self.bodyBuilder) return;
    __block NSAttributedString *text = nil;
    NSSet<NSString *> *pending = [BNCommentText collectPendingURLsDuringBlock:^{
        text = self.bodyBuilder();
    }];
    self.pendingEmojiURLs = pending;
    if (!text) return;
    if (text == self.lastBuiltText) return;
    if (self.lastBuiltText && pending.count == 0 && [text isEqualToAttributedString:self.lastBuiltText]) {
        self.lastBuiltText = text;
        return;
    }
    self.lastBuiltText = text;
    self.textContainer.heightTracksTextView = NO;
    self.textContainer.widthTracksTextView = NO;
    CGFloat width = CGRectGetWidth(self.bounds);
    if (width > 0.0) {
        self.textContainer.size = CGSizeMake(width, CGFLOAT_MAX);
    }
    self.attributedText = text;
    [super setContentOffset:CGPointZero];
    if (width > 0.0) {
        [self.layoutManager ensureLayoutForTextContainer:self.textContainer];
    }
}

- (nullable NSURL *)linkURLAtPoint:(CGPoint)point {
    if (!self.attributedText.length) return nil;
    CGPoint adjusted = CGPointMake(point.x - self.textContainerInset.left,
                                   point.y - self.textContainerInset.top);
    CGFloat fraction = 0.0;
    NSUInteger charIndex = [self.layoutManager characterIndexForPoint:adjusted
                                                      inTextContainer:self.textContainer
                             fractionOfDistanceBetweenInsertionPoints:&fraction];
    if (charIndex >= self.attributedText.length) return nil;
    NSUInteger glyphIndex = [self.layoutManager glyphIndexForCharacterAtIndex:charIndex];
    CGRect lineRect = [self.layoutManager lineFragmentUsedRectForGlyphAtIndex:glyphIndex effectiveRange:NULL];
    if (!CGRectContainsPoint(CGRectInset(lineRect, -4, -4), adjusted)) return nil;
    id value = [self.attributedText attribute:BNCommentLinkURLAttribute atIndex:charIndex effectiveRange:NULL];
    return [value isKindOfClass:NSURL.class] ? value : nil;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.linksEnabled || !self.openURLHandler || self.hidden || self.alpha < 0.01) {
        return nil;
    }
    if (!CGRectContainsPoint(self.bounds, point)) return nil;
    return [self linkURLAtPoint:point] ? self : nil;
}

- (void)handleLinkTap:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateEnded || !self.openURLHandler) return;
    NSURL *url = [self linkURLAtPoint:[tap locationInView:self]];
    if (url) self.openURLHandler(url);
}

@end
