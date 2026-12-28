#import <UIKit/UIKit.h>
#import "BNCommentModels.h"

NS_ASSUME_NONNULL_BEGIN

/// Non-scrolling TextKit view used for comment and reply bodies. It rebuilds
/// itself when an emoji image arrives; the fixed attachment box keeps row
/// heights stable, so the table never reloads because of an image.
/// When `linksEnabled` is YES, only taps directly hitting a URL are handled
/// by this view; taps on plain text pass straight through to the host cell.
@interface BNCommentTextView : UITextView
@property (nonatomic, assign) NSInteger maximumLines;
@property (nonatomic, assign) BOOL linksEnabled;
@property (nonatomic, copy, nullable) void (^openURLHandler)(NSURL *url);
@property (nonatomic, copy, nullable) NSAttributedString *(^bodyBuilder)(void);
- (void)setBodyBuilder:(nullable NSAttributedString *(^)(void))builder;
@end

NS_ASSUME_NONNULL_END
