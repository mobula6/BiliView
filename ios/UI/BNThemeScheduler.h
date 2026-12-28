#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const BNThemeScheduleDidChangeNotification;

typedef NS_ENUM(NSInteger, BNThemeScheduleMode) {
    BNThemeScheduleModeManual = 0,
    BNThemeScheduleModeCustom = 1,
    BNThemeScheduleModeSun = 2,
};

@interface BNThemeScheduler : NSObject

+ (instancetype)sharedScheduler;

@property (nonatomic, assign) BNThemeScheduleMode mode;
@property (nonatomic, assign) NSInteger darkStartMinutes;  // default 22*60 (1320)
@property (nonatomic, assign) NSInteger lightStartMinutes; // default 7*60 (420)
@property (nonatomic, readonly) BOOL hasSavedLocation;
@property (nonatomic, readonly) double savedLatitude;
@property (nonatomic, readonly) double savedLongitude;
@property (nonatomic, readonly) NSInteger todaySunriseMinutes;
@property (nonatomic, readonly) NSInteger todaySunsetMinutes;

- (void)startMonitoring;
- (void)evaluateScheduleIfNeeded;
- (void)requestLocationRefresh;
- (NSString *)currentSummaryTitle; // "关闭", "22:00 - 07:00", or "日落到日出"
- (NSString *)locationStatusSummary;
- (NSString *)nextTransitionSummary;

@end

NS_ASSUME_NONNULL_END
