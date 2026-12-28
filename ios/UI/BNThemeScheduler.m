#import "BNThemeScheduler.h"
#import <CoreLocation/CoreLocation.h>
#import <UIKit/UIKit.h>
#import "BNAutomation.h"
#import "BNTheme.h"
#import "BNTrace.h"
#import "bili_core.h"

NSNotificationName const BNThemeScheduleDidChangeNotification = @"BNThemeScheduleDidChangeNotification";

static NSString * const BNThemeScheduleModeKey = @"BNThemeScheduleMode";
static NSString * const BNThemeScheduleDarkStartKey = @"BNThemeScheduleDarkStartMinutes";
static NSString * const BNThemeScheduleLightStartKey = @"BNThemeScheduleLightStartMinutes";
static NSString * const BNThemeScheduleHasLocKey = @"BNThemeScheduleHasSavedLocation";
static NSString * const BNThemeScheduleLatKey = @"BNThemeScheduleSavedLatitude";
static NSString * const BNThemeScheduleLonKey = @"BNThemeScheduleSavedLongitude";
static NSString * const BNThemeScheduleLocUpdatedAtKey = @"BNThemeScheduleLocationUpdatedAt";
static NSString * const BNThemeScheduleOverrideUntilKey = @"BNThemeScheduleManualOverrideUntil";

static const NSInteger BNDefaultDarkStartMinutes = 22 * 60;
static const NSInteger BNDefaultLightStartMinutes = 7 * 60;
static const NSTimeInterval BNLocationAutoRefreshInterval = 86400.0;

static NSInteger BNNormalizeMinutes(NSInteger minutes) {
    NSInteger m = minutes % 1440;
    return m < 0 ? (m + 1440) : m;
}

static NSString *BNFormatMinutesHHMM(NSInteger minutes) {
    NSInteger m = BNNormalizeMinutes(minutes);
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)(m / 60), (long)(m % 60)];
}

@interface BNThemeScheduler () <CLLocationManagerDelegate>
@property (nonatomic, assign, readwrite) BOOL hasSavedLocation;
@property (nonatomic, assign, readwrite) double savedLatitude;
@property (nonatomic, assign, readwrite) double savedLongitude;
@property (nonatomic, assign) NSTimeInterval locationUpdatedAt;
@property (nonatomic, strong, nullable) CLLocationManager *locationManager;
@property (nonatomic, strong, nullable) NSTimer *transitionTimer;
@property (nonatomic, strong, nullable) NSDate *manualOverrideUntil;
@property (nonatomic, assign) BOOL applyingScheduledTheme;
@property (nonatomic, assign) BOOL monitoringStarted;
@property (nonatomic, assign) BOOL pendingLocationRequest;
@property (nonatomic, assign) BOOL locationFetching;
@property (nonatomic, assign) BOOL explicitRefreshInFlight;
@end

@implementation BNThemeScheduler

+ (instancetype)sharedScheduler {
    static BNThemeScheduler *scheduler;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        scheduler = [BNThemeScheduler new];
    });
    return scheduler;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSInteger rawMode = [defaults integerForKey:BNThemeScheduleModeKey];
    if (rawMode >= BNThemeScheduleModeManual && rawMode <= BNThemeScheduleModeSun) {
        _mode = (BNThemeScheduleMode)rawMode;
    } else {
        _mode = BNThemeScheduleModeManual;
    }

    id savedDark = [defaults objectForKey:BNThemeScheduleDarkStartKey];
    _darkStartMinutes = savedDark ? BNNormalizeMinutes([defaults integerForKey:BNThemeScheduleDarkStartKey]) : BNDefaultDarkStartMinutes;

    id savedLight = [defaults objectForKey:BNThemeScheduleLightStartKey];
    _lightStartMinutes = savedLight ? BNNormalizeMinutes([defaults integerForKey:BNThemeScheduleLightStartKey]) : BNDefaultLightStartMinutes;

    _hasSavedLocation = [defaults boolForKey:BNThemeScheduleHasLocKey];
    if (_hasSavedLocation) {
        double lat = [defaults doubleForKey:BNThemeScheduleLatKey];
        double lon = [defaults doubleForKey:BNThemeScheduleLonKey];
        if (isfinite(lat) && isfinite(lon) && lat >= -90.0 && lat <= 90.0 && lon >= -180.0 && lon <= 180.0) {
            _savedLatitude = lat;
            _savedLongitude = lon;
        } else {
            _hasSavedLocation = NO;
        }
    }
    _locationUpdatedAt = [defaults doubleForKey:BNThemeScheduleLocUpdatedAtKey];

    double overrideEpoch = [defaults doubleForKey:BNThemeScheduleOverrideUntilKey];
    if (overrideEpoch > 0.0) {
        NSDate *candidate = [NSDate dateWithTimeIntervalSince1970:overrideEpoch];
        if ([candidate timeIntervalSinceNow] > 0.0) {
            _manualOverrideUntil = candidate;
        } else {
            [defaults removeObjectForKey:BNThemeScheduleOverrideUntilKey];
        }
    }

    return self;
}

- (void)dealloc {
    [self invalidateTimer];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Calendar & Coordinates

- (NSCalendar *)gregorianCalendar {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone localTimeZone];
    return calendar;
}

- (void)effectiveLatitude:(double *)outLat longitude:(double *)outLon isFallback:(BOOL *)outFallback {
    if (self.hasSavedLocation) {
        if (outLat) *outLat = self.savedLatitude;
        if (outLon) *outLon = self.savedLongitude;
        if (outFallback) *outFallback = NO;
        return;
    }
    double fallbackLon = ([NSTimeZone localTimeZone].secondsFromGMT / 3600.0) * 15.0;
    if (fallbackLon > 180.0) fallbackLon = 180.0;
    if (fallbackLon < -180.0) fallbackLon = -180.0;
    if (outLat) *outLat = 35.0;
    if (outLon) *outLon = fallbackLon;
    if (outFallback) *outFallback = YES;
}

- (NSInteger)computeSunTimesForDate:(NSDate *)date
                            sunrise:(NSInteger *)outSunrise
                             sunset:(NSInteger *)outSunset {
    NSCalendar *calendar = [self gregorianCalendar];
    NSDateComponents *comps = [calendar components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay)
                                          fromDate:date];
    double lat = 35.0;
    double lon = 120.0;
    [self effectiveLatitude:&lat longitude:&lon isFallback:NULL];
    int32_t tzSec = (int32_t)[calendar.timeZone secondsFromGMTForDate:date];
    int32_t sr = 0;
    int32_t ss = 0;
    int32_t status = bili_theme_compute_sun_times((int32_t)comps.year,
                                                  (int32_t)comps.month,
                                                  (int32_t)comps.day,
                                                  lat,
                                                  lon,
                                                  tzSec,
                                                  &sr,
                                                  &ss);
    if (status < 0) {
        sr = 360;
        ss = 1080;
        status = 0;
    }
    if (outSunrise) *outSunrise = sr;
    if (outSunset) *outSunset = ss;
    return status;
}

- (NSInteger)todaySunriseMinutes {
    NSInteger sr = 360;
    [self computeSunTimesForDate:[NSDate date] sunrise:&sr sunset:NULL];
    return sr;
}

- (NSInteger)todaySunsetMinutes {
    NSInteger ss = 1080;
    [self computeSunTimesForDate:[NSDate date] sunrise:NULL sunset:&ss];
    return ss;
}

#pragma mark - Properties

- (void)setMode:(BNThemeScheduleMode)mode {
    BNThemeScheduleMode sanitized = (mode >= BNThemeScheduleModeManual && mode <= BNThemeScheduleModeSun)
        ? mode
        : BNThemeScheduleModeManual;
    if (_mode == sanitized) return;
    _mode = sanitized;
    [[NSUserDefaults standardUserDefaults] setInteger:(NSInteger)sanitized forKey:BNThemeScheduleModeKey];
    [self clearManualOverride];

    if (sanitized == BNThemeScheduleModeSun) {
        CLAuthorizationStatus auth = [CLLocationManager authorizationStatus];
        if (auth == kCLAuthorizationStatusNotDetermined ||
            ((auth == kCLAuthorizationStatusAuthorizedWhenInUse || auth == kCLAuthorizationStatusAuthorizedAlways) &&
             (!self.hasSavedLocation || [self isLocationStale]))) {
            [self requestLocationInternalPromptingIfNotDetermined:(auth == kCLAuthorizationStatusNotDetermined)
                                                   explicitRefresh:YES];
        }
    }

    [self evaluateScheduleIfNeeded];
    [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
}

- (void)setDarkStartMinutes:(NSInteger)darkStartMinutes {
    NSInteger clamped = BNNormalizeMinutes(darkStartMinutes);
    if (_darkStartMinutes == clamped) return;
    _darkStartMinutes = clamped;
    [[NSUserDefaults standardUserDefaults] setInteger:clamped forKey:BNThemeScheduleDarkStartKey];
    [self clearManualOverride];
    if (self.mode == BNThemeScheduleModeCustom) {
        [self evaluateScheduleIfNeeded];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
}

- (void)setLightStartMinutes:(NSInteger)lightStartMinutes {
    NSInteger clamped = BNNormalizeMinutes(lightStartMinutes);
    if (_lightStartMinutes == clamped) return;
    _lightStartMinutes = clamped;
    [[NSUserDefaults standardUserDefaults] setInteger:clamped forKey:BNThemeScheduleLightStartKey];
    [self clearManualOverride];
    if (self.mode == BNThemeScheduleModeCustom) {
        [self evaluateScheduleIfNeeded];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
}

- (void)clearManualOverride {
    self.manualOverrideUntil = nil;
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:BNThemeScheduleOverrideUntilKey];
}

#pragma mark - Monitoring & Lifecycle

- (void)startMonitoring {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self startMonitoring];
        });
        return;
    }
    if (!self.monitoringStarted) {
        self.monitoringStarted = YES;
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self
               selector:@selector(handleAppForeground:)
                   name:UIApplicationWillEnterForegroundNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(handleSignificantTimeOrZoneChange:)
                   name:UIApplicationSignificantTimeChangeNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(handleSignificantTimeOrZoneChange:)
                   name:NSSystemTimeZoneDidChangeNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(handleThemeDidChange:)
                   name:BNThemeDidChangeNotification
                 object:nil];
    }
    [self refreshLocationIfAuthorizedAndStale];
    [self evaluateScheduleIfNeeded];
}

- (void)handleAppForeground:(NSNotification *)note {
    (void)note;
    [self refreshLocationIfAuthorizedAndStale];
    [self evaluateScheduleIfNeeded];
}

- (void)handleSignificantTimeOrZoneChange:(NSNotification *)note {
    (void)note;
    [self evaluateScheduleIfNeeded];
    [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
}

- (void)handleThemeDidChange:(NSNotification *)note {
    (void)note;
    if (self.applyingScheduledTheme) return;
    if (self.mode == BNThemeScheduleModeManual) return;
#if BN_AUTOMATION
    if (BNAutomationValue(@"BN_THEME").length > 0) return;
#endif
    NSDate *now = [NSDate date];
    BOOL scheduledDark = [self scheduledDarkForDate:now];
    if ([BNTheme sharedTheme].isDark != scheduledDark) {
        NSDate *nextBoundary = [self nextTransitionDateAfter:now targetDark:NULL];
        self.manualOverrideUntil = nextBoundary;
        if (nextBoundary) {
            [[NSUserDefaults standardUserDefaults] setDouble:nextBoundary.timeIntervalSince1970
                                                      forKey:BNThemeScheduleOverrideUntilKey];
        }
        BNTrace(@"theme_schedule manual_override dark=%d until=%.0f",
                [BNTheme sharedTheme].isDark ? 1 : 0,
                nextBoundary ? nextBoundary.timeIntervalSince1970 : 0.0);
    } else if (self.manualOverrideUntil != nil) {
        [self clearManualOverride];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
}

#pragma mark - Schedule Evaluation & Timer

- (BOOL)isAutomationThemeForced {
#if BN_AUTOMATION
    return BNAutomationValue(@"BN_THEME").length > 0;
#else
    return NO;
#endif
}

- (NSInteger)localMinuteOfDayForDate:(NSDate *)date {
    NSCalendar *calendar = [self gregorianCalendar];
    NSDateComponents *comps = [calendar components:(NSCalendarUnitHour | NSCalendarUnitMinute) fromDate:date];
    return BNNormalizeMinutes(comps.hour * 60 + comps.minute);
}

- (BOOL)scheduledDarkForDate:(NSDate *)date {
    NSInteger nowMin = [self localMinuteOfDayForDate:date];
    if (self.mode == BNThemeScheduleModeCustom) {
        return bili_theme_should_be_dark_for_window((int32_t)nowMin,
                                                    (int32_t)self.darkStartMinutes,
                                                    (int32_t)self.lightStartMinutes) == 1;
    }
    if (self.mode == BNThemeScheduleModeSun) {
        NSInteger sr = 360, ss = 1080;
        NSInteger status = [self computeSunTimesForDate:date sunrise:&sr sunset:&ss];
        if (status == 1) return NO;
        if (status == 2) return YES;
        return bili_theme_should_be_dark_for_window((int32_t)nowMin, (int32_t)ss, (int32_t)sr) == 1;
    }
    return [BNTheme sharedTheme].isDark;
}

- (nullable NSDate *)dateOnDay:(NSDate *)dayReference minuteOfDay:(NSInteger)minuteOfDay {
    NSCalendar *calendar = [self gregorianCalendar];
    NSInteger m = BNNormalizeMinutes(minuteOfDay);
    return [calendar dateBySettingHour:(m / 60) minute:(m % 60) second:0 ofDate:dayReference options:0];
}

- (nullable NSDate *)nextTransitionDateAfter:(NSDate *)now targetDark:(nullable BOOL *)outTargetDark {
    if (self.mode == BNThemeScheduleModeManual) return nil;

    NSCalendar *calendar = [self gregorianCalendar];
    NSDate *startOfToday = [calendar startOfDayForDate:now];

    if (self.mode == BNThemeScheduleModeCustom) {
        if (self.darkStartMinutes == self.lightStartMinutes) return nil;
        NSDate *bestDate = nil;
        BOOL bestDark = NO;
        for (NSInteger dayOffset = 0; dayOffset <= 1; dayOffset++) {
            NSDate *dayBase = [calendar dateByAddingUnit:NSCalendarUnitDay value:dayOffset toDate:startOfToday options:0];
            if (!dayBase) continue;
            NSDate *darkDate = [self dateOnDay:dayBase minuteOfDay:self.darkStartMinutes];
            NSDate *lightDate = [self dateOnDay:dayBase minuteOfDay:self.lightStartMinutes];
            if (darkDate && [darkDate compare:now] == NSOrderedDescending) {
                if (!bestDate || [darkDate compare:bestDate] == NSOrderedAscending) {
                    bestDate = darkDate;
                    bestDark = YES;
                }
            }
            if (lightDate && [lightDate compare:now] == NSOrderedDescending) {
                if (!bestDate || [lightDate compare:bestDate] == NSOrderedAscending) {
                    bestDate = lightDate;
                    bestDark = NO;
                }
            }
        }
        if (outTargetDark) *outTargetDark = bestDark;
        return bestDate;
    }

    // BNThemeScheduleModeSun: inspect today and upcoming days (handles polar cusp cleanly).
    NSDate *bestDate = nil;
    BOOL bestDark = NO;
    for (NSInteger dayOffset = 0; dayOffset <= 30; dayOffset++) {
        NSDate *dayBase = [calendar dateByAddingUnit:NSCalendarUnitDay value:dayOffset toDate:startOfToday options:0];
        if (!dayBase) continue;
        NSInteger sr = 0, ss = 0;
        NSInteger status = [self computeSunTimesForDate:dayBase sunrise:&sr sunset:&ss];
        if (status != 0) continue;

        NSDate *sunriseDate = [self dateOnDay:dayBase minuteOfDay:sr];
        NSDate *sunsetDate = [self dateOnDay:dayBase minuteOfDay:ss];
        if (sunriseDate && [sunriseDate compare:now] == NSOrderedDescending) {
            if (!bestDate || [sunriseDate compare:bestDate] == NSOrderedAscending) {
                bestDate = sunriseDate;
                bestDark = NO;
            }
        }
        if (sunsetDate && [sunsetDate compare:now] == NSOrderedDescending) {
            if (!bestDate || [sunsetDate compare:bestDate] == NSOrderedAscending) {
                bestDate = sunsetDate;
                bestDark = YES;
            }
        }
        if (bestDate) break;
    }
    if (!bestDate) {
        // Deep polar period: re-evaluate right after tomorrow midnight.
        bestDate = [calendar dateByAddingUnit:NSCalendarUnitDay value:1 toDate:startOfToday options:0];
        bestDark = [self scheduledDarkForDate:(bestDate ?: now)];
    }
    if (outTargetDark) *outTargetDark = bestDark;
    return bestDate;
}

- (void)invalidateTimer {
    if (self.transitionTimer) {
        [self.transitionTimer invalidate];
        self.transitionTimer = nil;
    }
}

- (void)scheduleNextTransitionTimerFromDate:(NSDate *)now {
    [self invalidateTimer];
    if (self.mode == BNThemeScheduleModeManual) return;

    NSDate *nextBoundary = [self nextTransitionDateAfter:now targetDark:NULL];
    if (!nextBoundary) return;

    // Fire 0.5s after the exact HH:mm:00 boundary so minute-of-day evaluation never lands on HH:mm-1.
    NSDate *fireDate = [nextBoundary dateByAddingTimeInterval:0.5];
    NSTimer *timer = [[NSTimer alloc] initWithFireDate:fireDate
                                              interval:0.0
                                                target:self
                                              selector:@selector(transitionTimerFired:)
                                              userInfo:nextBoundary
                                               repeats:NO];
    timer.tolerance = 0.25;
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.transitionTimer = timer;
}

- (void)transitionTimerFired:(NSTimer *)timer {
    NSDate *scheduledBoundary = [timer.userInfo isKindOfClass:[NSDate class]] ? (NSDate *)timer.userInfo : nil;
    NSDate *now = [NSDate date];
    if (scheduledBoundary && [now compare:scheduledBoundary] == NSOrderedAscending) {
        [self scheduleNextTransitionTimerFromDate:now];
        return;
    }
    [self evaluateScheduleAtDate:now];
    [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
}

- (void)evaluateScheduleIfNeeded {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self evaluateScheduleIfNeeded];
        });
        return;
    }
    [self evaluateScheduleAtDate:[NSDate date]];
}

- (void)evaluateScheduleAtDate:(NSDate *)now {
    [self scheduleNextTransitionTimerFromDate:now];
    if (self.mode == BNThemeScheduleModeManual) return;
    if ([self isAutomationThemeForced]) return;

    if (self.manualOverrideUntil != nil) {
        if ([now compare:self.manualOverrideUntil] == NSOrderedAscending) {
            return;
        }
        [self clearManualOverride];
    }

    BOOL targetDark = [self scheduledDarkForDate:now];
    BNTheme *theme = [BNTheme sharedTheme];
    bili_state_set_theme_dark(targetDark ? 1 : 0);
    if (theme.isDark != targetDark) {
        self.applyingScheduledTheme = YES;
        [theme setDark:targetDark notify:YES];
        self.applyingScheduledTheme = NO;
        BNTrace(@"theme_schedule applied dark=%d mode=%ld", targetDark ? 1 : 0, (long)self.mode);
    }
}

#pragma mark - CoreLocation

- (BOOL)isLocationStale {
    if (!self.hasSavedLocation || self.locationUpdatedAt <= 0.0) return YES;
    NSTimeInterval age = [[NSDate date] timeIntervalSince1970] - self.locationUpdatedAt;
    return age < 0.0 || age >= BNLocationAutoRefreshInterval;
}

- (void)refreshLocationIfAuthorizedAndStale {
    if (self.mode != BNThemeScheduleModeSun) return;
    if (![CLLocationManager locationServicesEnabled]) return;
    CLAuthorizationStatus status = [CLLocationManager authorizationStatus];
    if (status != kCLAuthorizationStatusAuthorizedWhenInUse &&
        status != kCLAuthorizationStatusAuthorizedAlways) {
        return;
    }
    if (!self.hasSavedLocation || [self isLocationStale]) {
        [self requestLocationInternalPromptingIfNotDetermined:NO explicitRefresh:NO];
    }
}

- (void)requestLocationRefresh {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self requestLocationRefresh];
        });
        return;
    }
    [self requestLocationInternalPromptingIfNotDetermined:YES explicitRefresh:YES];
}

- (void)ensureLocationManager {
    if (self.locationManager) return;
    CLLocationManager *manager = [CLLocationManager new];
    manager.delegate = self;
    manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers;
    manager.distanceFilter = 3000.0;
    self.locationManager = manager;
}

- (void)requestLocationInternalPromptingIfNotDetermined:(BOOL)promptIfNeeded explicitRefresh:(BOOL)explicitRefresh {
    [self ensureLocationManager];
    self.explicitRefreshInFlight = explicitRefresh;
    CLAuthorizationStatus status = [CLLocationManager authorizationStatus];
    if (status == kCLAuthorizationStatusNotDetermined) {
        if (promptIfNeeded) {
            self.pendingLocationRequest = YES;
            [self.locationManager requestWhenInUseAuthorization];
        }
        return;
    }
    if (status == kCLAuthorizationStatusAuthorizedWhenInUse ||
        status == kCLAuthorizationStatusAuthorizedAlways) {
        if (![CLLocationManager locationServicesEnabled]) {
            self.locationFetching = NO;
            [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
            return;
        }
        self.pendingLocationRequest = NO;
        self.locationFetching = YES;
        [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
        [self.locationManager requestLocation];
        return;
    }
    self.pendingLocationRequest = NO;
    self.locationFetching = NO;
    [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
}

- (void)locationManager:(CLLocationManager *)manager didChangeAuthorizationStatus:(CLAuthorizationStatus)status {
    (void)manager;
    if (status == kCLAuthorizationStatusAuthorizedWhenInUse ||
        status == kCLAuthorizationStatusAuthorizedAlways) {
        if (self.pendingLocationRequest ||
            (self.mode == BNThemeScheduleModeSun && (!self.hasSavedLocation || [self isLocationStale]))) {
            self.pendingLocationRequest = NO;
            self.locationFetching = YES;
            [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
            [self.locationManager requestLocation];
        } else {
            [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
        }
    } else if (status == kCLAuthorizationStatusDenied || status == kCLAuthorizationStatusRestricted) {
        self.pendingLocationRequest = NO;
        self.locationFetching = NO;
        [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
    }
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
    (void)manager;
    self.locationFetching = NO;
    CLLocation *loc = locations.lastObject;
    if (!loc || !CLLocationCoordinate2DIsValid(loc.coordinate) || loc.horizontalAccuracy < 0.0) {
        [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
        return;
    }

    double lat = loc.coordinate.latitude;
    double lon = loc.coordinate.longitude;
    NSTimeInterval nowEpoch = [[NSDate date] timeIntervalSince1970];

    self.savedLatitude = lat;
    self.savedLongitude = lon;
    self.hasSavedLocation = YES;
    self.locationUpdatedAt = nowEpoch;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:YES forKey:BNThemeScheduleHasLocKey];
    [defaults setDouble:lat forKey:BNThemeScheduleLatKey];
    [defaults setDouble:lon forKey:BNThemeScheduleLonKey];
    [defaults setDouble:nowEpoch forKey:BNThemeScheduleLocUpdatedAtKey];

    BNTrace(@"theme_schedule location_ok lat=%.2f lon=%.2f acc=%.0f", lat, lon, loc.horizontalAccuracy);

    if (self.explicitRefreshInFlight) {
        self.explicitRefreshInFlight = NO;
        [self clearManualOverride];
    }
    [self evaluateScheduleIfNeeded];
    [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
    (void)manager;
    self.locationFetching = NO;
    self.explicitRefreshInFlight = NO;
    BNTrace(@"theme_schedule location_err code=%ld", (long)error.code);
    [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeScheduleDidChangeNotification object:self];
}

#pragma mark - Summaries

- (NSString *)currentSummaryTitle {
    switch (self.mode) {
        case BNThemeScheduleModeCustom:
            return [NSString stringWithFormat:@"%@ - %@",
                    BNFormatMinutesHHMM(self.darkStartMinutes),
                    BNFormatMinutesHHMM(self.lightStartMinutes)];
        case BNThemeScheduleModeSun:
            return @"日落到日出";
        case BNThemeScheduleModeManual:
        default:
            return @"关闭";
    }
}

- (NSString *)locationStatusSummary {
    if (self.locationFetching) {
        return @"正在获取位置…";
    }
    if (self.hasSavedLocation) {
        NSString *ns = self.savedLatitude >= 0.0 ? @"N" : @"S";
        NSString *ew = self.savedLongitude >= 0.0 ? @"E" : @"W";
        CLAuthorizationStatus auth = [CLLocationManager authorizationStatus];
        BOOL authorized = (auth == kCLAuthorizationStatusAuthorizedWhenInUse ||
                           auth == kCLAuthorizationStatusAuthorizedAlways);
        NSString *prefix = authorized ? @"已定位" : @"已缓存位置";
        return [NSString stringWithFormat:@"%@ (%.1f°%@, %.1f°%@)",
                prefix, fabs(self.savedLatitude), ns, fabs(self.savedLongitude), ew];
    }
    double fallbackLat = 35.0;
    double fallbackLon = 120.0;
    [self effectiveLatitude:&fallbackLat longitude:&fallbackLon isFallback:NULL];
    NSString *ew = fallbackLon >= 0.0 ? @"E" : @"W";
    CLAuthorizationStatus auth = [CLLocationManager authorizationStatus];
    if (![CLLocationManager locationServicesEnabled] ||
        auth == kCLAuthorizationStatusDenied ||
        auth == kCLAuthorizationStatusRestricted) {
        return [NSString stringWithFormat:@"未授权定位，按时区估算 (%.0f°%@)", fabs(fallbackLon), ew];
    }
    return [NSString stringWithFormat:@"按时区估算 (%.0f°%@)", fabs(fallbackLon), ew];
}

- (NSString *)nextTransitionSummary {
    if (self.mode == BNThemeScheduleModeManual) {
        return @"手动切换深色与浅色外观，不会定时自动变更。";
    }
    if ([self isAutomationThemeForced]) {
        return @"当前由测试环境变量固定外观。";
    }
    if (self.mode == BNThemeScheduleModeCustom && self.darkStartMinutes == self.lightStartMinutes) {
        return @"开启与恢复时间相同，当前不会自动切换。";
    }
    NSDate *now = [NSDate date];
    if (self.mode == BNThemeScheduleModeSun) {
        NSInteger status = [self computeSunTimesForDate:now sunrise:NULL sunset:NULL];
        if (status == 1) return @"当前所在地处于极昼，全天保持浅色外观。";
        if (status == 2) return @"当前所在地处于极夜，全天保持深色外观。";
    }

    BOOL nextTargetDark = NO;
    NSDate *nextDate = [self nextTransitionDateAfter:now targetDark:&nextTargetDark];
    if (!nextDate) {
        return @"暂无待执行的自动切换计划。";
    }

    NSCalendar *calendar = [self gregorianCalendar];
    NSString *dayText = @"";
    if ([calendar isDateInToday:nextDate]) {
        dayText = @"今天";
    } else if ([calendar isDateInTomorrow:nextDate]) {
        dayText = @"明天";
    } else {
        NSDateComponents *comps = [calendar components:(NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:nextDate];
        dayText = [NSString stringWithFormat:@"%ld月%ld日", (long)comps.month, (long)comps.day];
    }

    NSDateComponents *timeComps = [calendar components:(NSCalendarUnitHour | NSCalendarUnitMinute) fromDate:nextDate];
    NSString *timeText = [NSString stringWithFormat:@"%02ld:%02ld", (long)timeComps.hour, (long)timeComps.minute];
    NSString *actionText = nextTargetDark ? @"切换为深色" : @"恢复浅色";

    if (self.manualOverrideUntil && [now compare:self.manualOverrideUntil] == NSOrderedAscending) {
        return [NSString stringWithFormat:@"已手动切换，将于 %@ %@ %@后恢复自动", dayText, timeText, actionText];
    }
    return [NSString stringWithFormat:@"下次切换：%@ %@ %@", dayText, timeText, actionText];
}

@end
