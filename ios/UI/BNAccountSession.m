#import "BNAccountSession.h"
#import "BNKeychain.h"
#import "BNCore.h"
#import "BNTrace.h"
#import "BNAutomation.h"
#import "bili_core.h"

NSNotificationName const BNAccountDidChangeNotification = @"BNAccountDidChangeNotification";
NSNotificationName const BNAccountSlotsDidChangeNotification = @"BNAccountSlotsDidChangeNotification";

static NSString * const BNAccountService = @"com.dsh.bilinative.account";
static NSString * const BNAccountSlot0Key = @"bilibili";
static NSString * const BNAccountSlot1Key = @"bilibili_slot_1";

static NSString * const BNMainAccountSlotKey = @"BNMainAccountSlot";
static NSString * const BNDefaultCommentSlotKey = @"BNDefaultCommentSlot";
static NSString * const BNAccountProfileCachePrefix = @"BNAccountProfileCache_slot";

static const NSInteger kBNAccountSlotCount = 2;

@interface BNAccountSlotInfo ()
@property (nonatomic, readwrite) NSInteger slot;
@property (nonatomic, readwrite) BOOL loggedIn;
@property (nonatomic, readwrite) BOOL hasCSRF;
@property (nonatomic, readwrite) BOOL expired;
@property (nonatomic, readwrite) long long mid;
@property (nonatomic, copy, readwrite) NSString *uname;
@property (nonatomic, copy, readwrite) NSString *face;
@property (nonatomic, readwrite) BOOL isMain;
@property (nonatomic, readwrite) BOOL isDefaultComment;
@end

@implementation BNAccountSlotInfo
- (instancetype)initWithSlot:(NSInteger)slot {
    self = [super init];
    if (!self) return nil;
    _slot = slot;
    _uname = @"";
    _face = @"";
    return self;
}
@end

@interface BNAccountSession ()
@property (nonatomic, readwrite) BOOL loggedIn;
@property (nonatomic, readwrite) BOOL expired;
@property (nonatomic, copy, readwrite) NSString *uname;
@property (nonatomic, copy, readwrite) NSString *face;
@property (nonatomic, readwrite) long long mid;
@property (nonatomic, readwrite) double coinBalance;
@property (nonatomic, readwrite) BOOL hasCoinBalance;
@property (nonatomic, readwrite) NSInteger mainSlot;
@property (nonatomic, readwrite) NSInteger defaultCommentSlot;
@property (nonatomic, readwrite) NSInteger loggedInCount;
@property (nonatomic, readwrite) BOOL automationMockActive;
@property (nonatomic, copy) NSArray<BNAccountSlotInfo *> *slots;
@end

@implementation BNAccountSession

+ (instancetype)sharedSession {
    static BNAccountSession *session;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        session = [BNAccountSession new];
    });
    return session;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _uname = @"";
    _face = @"";
    _slots = @[
        [[BNAccountSlotInfo alloc] initWithSlot:0],
        [[BNAccountSlotInfo alloc] initWithSlot:1],
    ];
    return self;
}

- (NSString *)keychainAccountForSlot:(NSInteger)slot {
    return slot == 1 ? BNAccountSlot1Key : BNAccountSlot0Key;
}

- (NSString *)profileCacheKeyForSlot:(NSInteger)slot {
    return [NSString stringWithFormat:@"%@%ld", BNAccountProfileCachePrefix, (long)(slot == 1 ? 1 : 0)];
}

- (void)saveCachedProfileForSlot:(NSInteger)slot uname:(NSString *)uname mid:(long long)mid face:(NSString *)face {
    if (slot < 0 || slot >= kBNAccountSlotCount) return;
    if (mid <= 0 && !uname.length && !face.length) return;
    NSDictionary *dict = @{
        @"uname": uname ?: @"",
        @"mid": @(MAX(0LL, mid)),
        @"face": face ?: @"",
    };
    [[NSUserDefaults standardUserDefaults] setObject:dict forKey:[self profileCacheKeyForSlot:slot]];
}

- (NSDictionary *)cachedProfileForSlot:(NSInteger)slot {
    if (slot < 0 || slot >= kBNAccountSlotCount) return nil;
    id raw = [[NSUserDefaults standardUserDefaults] objectForKey:[self profileCacheKeyForSlot:slot]];
    return [raw isKindOfClass:NSDictionary.class] ? (NSDictionary *)raw : nil;
}

- (void)clearCachedProfileForSlot:(NSInteger)slot {
    if (slot < 0 || slot >= kBNAccountSlotCount) return;
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:[self profileCacheKeyForSlot:slot]];
}

- (void)persistSlotPreferences {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setInteger:self.mainSlot forKey:BNMainAccountSlotKey];
    [defaults setInteger:self.defaultCommentSlot forKey:BNDefaultCommentSlotKey];
}

- (BOOL)hasDualAccounts {
    return self.loggedInCount >= 2;
}

- (NSInteger)otherSlotForSlot:(NSInteger)slot {
    return slot == 0 ? 1 : 0;
}

- (BNAccountSlotInfo *)slotInfoAtIndex:(NSInteger)slot {
    if (slot >= 0 && slot < (NSInteger)self.slots.count) {
        return self.slots[slot];
    }
    return [[BNAccountSlotInfo alloc] initWithSlot:0];
}

- (NSArray<BNAccountSlotInfo *> *)loggedInSlots {
    NSMutableArray<BNAccountSlotInfo *> *result = [NSMutableArray arrayWithCapacity:2];
    NSInteger order[2] = { self.mainSlot, [self otherSlotForSlot:self.mainSlot] };
    for (NSInteger i = 0; i < 2; i++) {
        BNAccountSlotInfo *info = [self slotInfoAtIndex:order[i]];
        if (info.loggedIn) [result addObject:info];
    }
    return result.copy;
}

- (NSArray<BNAccountSlotInfo *> *)displaySlots {
    NSMutableArray<BNAccountSlotInfo *> *result = [NSMutableArray arrayWithCapacity:2];
    NSInteger order[2] = { self.mainSlot, [self otherSlotForSlot:self.mainSlot] };
    for (NSInteger i = 0; i < 2; i++) {
        BNAccountSlotInfo *info = [self slotInfoAtIndex:order[i]];
        if (info.loggedIn || info.expired) [result addObject:info];
    }
    return result.copy;
}

- (nullable BNAccountSlotInfo *)slotInfoForAuthorMid:(long long)mid {
    if (mid <= 0) return nil;
    NSInteger order[2] = { self.mainSlot, [self otherSlotForSlot:self.mainSlot] };
    for (NSInteger i = 0; i < 2; i++) {
        BNAccountSlotInfo *info = [self slotInfoAtIndex:order[i]];
        if (info.loggedIn && info.mid == mid) return info;
    }
    for (NSInteger i = 0; i < 2; i++) {
        BNAccountSlotInfo *info = [self slotInfoAtIndex:order[i]];
        if (info.expired && info.mid == mid) return info;
    }
    return nil;
}

- (NSInteger)firstAvailableSlotForNewLogin {
    for (NSInteger idx = 0; idx < kBNAccountSlotCount; idx++) {
        BNAccountSlotInfo *info = [self slotInfoAtIndex:idx];
        if (!info.loggedIn) return idx;
    }
    return self.mainSlot;
}

- (void)restoreFromKeychain {
    for (NSInteger slot = 0; slot < kBNAccountSlotCount; slot++) {
        NSError *error = nil;
        NSData *data = [BNKeychain dataForService:BNAccountService
                                          account:[self keychainAccountForSlot:slot]
                                            error:&error];
        if (!data.length) {
            BNTrace(@"account slot=%ld restore=0 no_keychain", (long)slot);
            continue;
        }
        NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!json.length) continue;
        // Inject cached public profile (uname/face/mid) into restore JSON if missing so cold start renders cleanly.
        NSDictionary *cached = [self cachedProfileForSlot:slot];
        id parsed = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil];
        if ([parsed isKindOfClass:NSMutableDictionary.class] && cached) {
            NSMutableDictionary *mutableCred = (NSMutableDictionary *)parsed;
            if (![mutableCred[@"uname"] isKindOfClass:NSString.class] || ![mutableCred[@"uname"] length]) {
                if ([cached[@"uname"] isKindOfClass:NSString.class]) mutableCred[@"uname"] = cached[@"uname"];
            }
            if (![mutableCred[@"face"] isKindOfClass:NSString.class] || ![mutableCred[@"face"] length]) {
                if ([cached[@"face"] isKindOfClass:NSString.class]) mutableCred[@"face"] = cached[@"face"];
            }
            if ([mutableCred[@"mid"] longLongValue] <= 0 && [cached[@"mid"] longLongValue] > 0) {
                mutableCred[@"mid"] = cached[@"mid"];
            }
            NSData *enriched = [NSJSONSerialization dataWithJSONObject:mutableCred options:0 error:nil];
            if (enriched) {
                NSString *enrichedJson = [[NSString alloc] initWithData:enriched encoding:NSUTF8StringEncoding];
                if (enrichedJson.length) json = enrichedJson;
            }
        }
        char *snapshot = bili_login_restore_slot((int32_t)slot, json.UTF8String);
        if (snapshot) {
            bili_string_free(snapshot);
            BNTrace(@"account slot=%ld restore=1", (long)slot);
        } else {
            BNTrace(@"account slot=%ld restore=0 err=%@ code=%ld", (long)slot, BNCoreLastError(), (long)error.code);
        }
    }

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:BNMainAccountSlotKey] != nil) {
        NSInteger savedMain = [defaults integerForKey:BNMainAccountSlotKey];
        if (savedMain == 0 || savedMain == 1) {
            bili_account_set_main_slot((int32_t)savedMain);
        }
    }
    if ([defaults objectForKey:BNDefaultCommentSlotKey] != nil) {
        NSInteger savedComment = [defaults integerForKey:BNDefaultCommentSlotKey];
        if (savedComment == 0 || savedComment == 1) {
            bili_account_set_default_comment_slot((int32_t)savedComment);
        }
    }
    [self refreshFromRustPostingMainNotification:YES];
    BNTrace(@"account restored count=%ld main=%ld comment=%ld",
            (long)self.loggedInCount, (long)self.mainSlot, (long)self.defaultCommentSlot);
}

- (BOOL)saveCredentialObject:(NSDictionary *)credential error:(NSError **)error {
    return [self saveCredentialObject:credential forSlot:self.mainSlot error:error];
}

- (BOOL)saveCredentialObject:(NSDictionary *)credential forSlot:(NSInteger)slot error:(NSError **)error {
    if (slot < 0 || slot >= kBNAccountSlotCount) slot = 0;
    if (![NSJSONSerialization isValidJSONObject:credential]) {
        if (error) *error = [NSError errorWithDomain:@"BiliNativeRS.Account" code:1
                                            userInfo:@{NSLocalizedDescriptionKey: @"登录信息格式异常"}];
        return NO;
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:credential options:0 error:error];
    if (!data) return NO;
    NSString *kcAccount = [self keychainAccountForSlot:slot];
    if (![BNKeychain saveData:data service:BNAccountService account:kcAccount error:error]) {
        return NO;
    }
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    char *snapshot = bili_login_restore_slot((int32_t)slot, json.UTF8String);
    if (!snapshot) {
        if (error) *error = [NSError errorWithDomain:@"BiliNativeRS.Account" code:2
                                            userInfo:@{NSLocalizedDescriptionKey: BNCoreLastError()}];
        [BNKeychain deleteService:BNAccountService account:kcAccount error:nil];
        return NO;
    }
    bili_string_free(snapshot);
    [self refreshFromRust];
    [self persistSlotPreferences];
    BNTrace(@"account save slot=%ld logged_in_count=%ld main=%ld",
            (long)slot, (long)self.loggedInCount, (long)self.mainSlot);
    return YES;
}

- (BOOL)switchMainSlot:(NSInteger)slot {
    if (slot < 0 || slot >= kBNAccountSlotCount) return NO;
    if (slot == self.mainSlot && self.loggedIn) return YES;
    if (bili_account_set_main_slot((int32_t)slot) != 0) {
        BNTrace(@"account set_main_slot failed slot=%ld err=%@", (long)slot, BNCoreLastError());
        return NO;
    }
    self.coinBalance = 0.0;
    self.hasCoinBalance = NO;
    [self refreshFromRustPostingMainNotification:YES];
    [self persistSlotPreferences];
    BNTrace(@"account switched main=%ld comment=%ld", (long)self.mainSlot, (long)self.defaultCommentSlot);
    return YES;
}

- (BOOL)selectDefaultCommentSlot:(NSInteger)slot {
    if (slot < 0 || slot >= kBNAccountSlotCount) return NO;
    if (bili_account_set_default_comment_slot((int32_t)slot) != 0) {
        BNTrace(@"account set_default_comment_slot failed slot=%ld err=%@", (long)slot, BNCoreLastError());
        return NO;
    }
    [self refreshFromRustPostingMainNotification:NO];
    [self persistSlotPreferences];
    BNTrace(@"account default_comment_slot=%ld main=%ld", (long)self.defaultCommentSlot, (long)self.mainSlot);
    return YES;
}

- (void)logout {
    [self logoutSlot:self.mainSlot promotedToSlot:NULL];
}

- (void)logoutSlot:(NSInteger)slot promotedToSlot:(NSInteger * _Nullable)promotedOut {
    if (promotedOut) *promotedOut = -1;
    if (slot < 0 || slot >= kBNAccountSlotCount) return;
    BOOL wasMain = (slot == self.mainSlot);
    NSInteger otherSlot = [self otherSlotForSlot:slot];
    BOOL otherLoggedIn = [self slotInfoAtIndex:otherSlot].loggedIn;

    char *snapshot = bili_login_logout_slot((int32_t)slot);
    if (snapshot) bili_string_free(snapshot);
    [BNKeychain deleteService:BNAccountService account:[self keychainAccountForSlot:slot] error:nil];
    [self clearCachedProfileForSlot:slot];
    if (wasMain) {
        self.coinBalance = 0.0;
        self.hasCoinBalance = NO;
    }
    [self refreshFromRustPostingMainNotification:wasMain];
    [self persistSlotPreferences];
    if (wasMain && otherLoggedIn && self.mainSlot == otherSlot && promotedOut) {
        *promotedOut = otherSlot;
    }
    BNTrace(@"account logout slot=%ld promoted=%ld main=%ld",
            (long)slot, (long)(promotedOut ? *promotedOut : -1), (long)self.mainSlot);
}

- (void)markSlotExpired:(NSInteger)slot {
    if (slot < 0 || slot >= kBNAccountSlotCount) return;
    if (bili_account_mark_slot_expired((int32_t)slot) != 0) return;
    [BNKeychain deleteService:BNAccountService account:[self keychainAccountForSlot:slot] error:nil];
    BOOL isMain = (slot == self.mainSlot);
    if (isMain) {
        self.coinBalance = 0.0;
        self.hasCoinBalance = NO;
    }
    [self refreshFromRustPostingMainNotification:isMain];
    BNTrace(@"account slot_expired slot=%ld is_main=%d", (long)slot, isMain);
}

- (void)ingestNavBody:(NSString *)body validated:(BOOL)validated {
    (void)[self ingestNavBody:body forSlot:self.mainSlot validated:validated];
}

- (BOOL)ingestNavBody:(NSString *)body forSlot:(NSInteger)slot validated:(BOOL)validated {
    if (!body.length || slot < 0 || slot >= kBNAccountSlotCount) return NO;
    int result = validated ? bili_ingest_nav_validated_for_slot((int32_t)slot, body.UTF8String)
                           : bili_ingest_nav(body.UTF8String);
    if (result != 0) return NO;
    BOOL isMain = (slot == self.mainSlot);
    if (isMain) {
        [self updateCoinBalanceFromNavBody:body];
    }
    [self refreshFromRustPostingMainNotification:isMain];
    BNAccountSlotInfo *info = [self slotInfoAtIndex:slot];
    if (info.loggedIn && !info.expired) {
        [self saveCachedProfileForSlot:slot uname:info.uname mid:info.mid face:info.face];
    } else if (validated && info.expired) {
        [BNKeychain deleteService:BNAccountService account:[self keychainAccountForSlot:slot] error:nil];
    }
    BNTrace(@"account nav slot=%ld validated=%d logged_in=%d expired=%d",
            (long)slot, validated, info.loggedIn, info.expired);
    return YES;
}

- (void)updateCoinBalanceFromNavBody:(NSString *)body {
    if (!body.length) return;
    NSData *data = [body dataUsingEncoding:NSUTF8StringEncoding];
    if (!data.length) return;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![root isKindOfClass:NSDictionary.class]) return;
    id payload = root[@"data"];
    if (![payload isKindOfClass:NSDictionary.class]) return;
    if (![payload[@"isLogin"] boolValue]) return;
    id money = payload[@"money"];
    if ([money respondsToSelector:@selector(doubleValue)]) {
        [self updateCoinBalance:[money doubleValue]];
    }
}

- (void)updateCoinBalance:(double)balance {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateCoinBalance:balance];
        });
        return;
    }
    self.coinBalance = MAX(0.0, balance);
    self.hasCoinBalance = YES;
}

- (void)adjustCoinBalanceBy:(double)delta {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self adjustCoinBalanceBy:delta];
        });
        return;
    }
    if (!self.hasCoinBalance) return;
    self.coinBalance = MAX(0.0, self.coinBalance + delta);
}

- (void)refreshFromRust {
    [self refreshFromRustPostingMainNotification:NO];
}

- (void)refreshFromRustPostingMainNotification:(BOOL)forceMainNotify {
    char *text = bili_accounts_snapshot();
    NSError *error = nil;
    id object = BNCoreTakeJSON(text, &error);
    if (![object isKindOfClass:NSDictionary.class]) return;
    [self applyAccountsSnapshot:object forceMainNotify:forceMainNotify];
}

- (void)applyAccountSnapshot:(NSDictionary *)snapshot {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self applyAccountSnapshot:snapshot];
        });
        return;
    }
    if ([snapshot[@"slots"] isKindOfClass:NSArray.class]) {
        [self applyAccountsSnapshot:snapshot forceMainNotify:YES];
        return;
    }
    // Legacy v1 single-account dictionary path.
    BOOL oldLogged = self.loggedIn;
    BOOL oldExp = self.expired;
    long long oldMid = self.mid;
    NSString *oldUname = self.uname ?: @"";
    NSString *oldFace = self.face ?: @"";

    self.loggedIn = [snapshot[@"logged_in"] boolValue];
    self.expired = [snapshot[@"expired"] boolValue];
    NSString *uname = snapshot[@"uname"];
    NSString *face = snapshot[@"face"];
    self.uname = [uname isKindOfClass:NSString.class] ? uname : @"";
    self.face = [face isKindOfClass:NSString.class] ? face : @"";
    self.mid = [snapshot[@"mid"] longLongValue];
    if (!self.loggedIn || self.expired) {
        self.coinBalance = 0.0;
        self.hasCoinBalance = NO;
    }
    if (self.expired) {
        [BNKeychain deleteService:BNAccountService account:[self keychainAccountForSlot:self.mainSlot] error:nil];
    }
    BOOL mainChanged = (oldLogged != self.loggedIn ||
                        oldExp != self.expired ||
                        oldMid != self.mid ||
                        ![oldUname isEqualToString:self.uname] ||
                        ![oldFace isEqualToString:self.face]);
    [[NSNotificationCenter defaultCenter] postNotificationName:BNAccountSlotsDidChangeNotification object:self];
    if (mainChanged) {
        [[NSNotificationCenter defaultCenter] postNotificationName:BNAccountDidChangeNotification object:self];
    }
}

- (void)applyAccountsSnapshot:(NSDictionary *)snapshot forceMainNotify:(BOOL)forceMainNotify {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self applyAccountsSnapshot:snapshot forceMainNotify:forceMainNotify];
        });
        return;
    }
    NSInteger prevMainSlot = self.mainSlot;
    BOOL prevLoggedIn = self.loggedIn;
    BOOL prevExpired = self.expired;
    long long prevMid = self.mid;
    NSString *prevUname = self.uname ?: @"";
    NSString *prevFace = self.face ?: @"";

    NSInteger mainSlot = [snapshot[@"main_slot"] integerValue];
    if (mainSlot < 0 || mainSlot >= kBNAccountSlotCount) mainSlot = 0;
    NSInteger defaultCommentSlot = [snapshot[@"default_comment_slot"] integerValue];
    if (defaultCommentSlot < 0 || defaultCommentSlot >= kBNAccountSlotCount) defaultCommentSlot = mainSlot;

    NSArray *rawSlots = [snapshot[@"slots"] isKindOfClass:NSArray.class] ? snapshot[@"slots"] : @[];
    NSMutableArray<BNAccountSlotInfo *> *built = [NSMutableArray arrayWithCapacity:kBNAccountSlotCount];
    NSInteger activeCount = 0;
    for (NSInteger idx = 0; idx < kBNAccountSlotCount; idx++) {
        NSDictionary *dict = (idx < (NSInteger)rawSlots.count && [rawSlots[idx] isKindOfClass:NSDictionary.class])
            ? rawSlots[idx] : @{};
        BNAccountSlotInfo *info = [[BNAccountSlotInfo alloc] initWithSlot:idx];
        info.loggedIn = [dict[@"logged_in"] boolValue];
        info.hasCSRF = [dict[@"has_csrf"] boolValue];
        info.expired = [dict[@"expired"] boolValue];
        info.mid = [dict[@"mid"] longLongValue];
        NSString *uname = [dict[@"uname"] isKindOfClass:NSString.class] ? dict[@"uname"] : @"";
        NSString *face = [dict[@"face"] isKindOfClass:NSString.class] ? dict[@"face"] : @"";
        if ((info.loggedIn || info.expired) && (!uname.length || !face.length)) {
            NSDictionary *cached = [self cachedProfileForSlot:idx];
            if (cached) {
                long long cachedMid = [cached[@"mid"] longLongValue];
                if (info.mid <= 0 || cachedMid == info.mid) {
                    if (!uname.length && [cached[@"uname"] isKindOfClass:NSString.class]) uname = cached[@"uname"];
                    if (!face.length && [cached[@"face"] isKindOfClass:NSString.class]) face = cached[@"face"];
                }
            }
        }
        info.uname = uname;
        info.face = face;
        info.isMain = (idx == mainSlot);
        info.isDefaultComment = (idx == defaultCommentSlot);
        if (info.loggedIn) activeCount += 1;
        if (info.expired) {
            [BNKeychain deleteService:BNAccountService account:[self keychainAccountForSlot:idx] error:nil];
        }
        [built addObject:info];
    }

    self.slots = built.copy;
    self.mainSlot = mainSlot;
    self.defaultCommentSlot = defaultCommentSlot;
    self.loggedInCount = activeCount;

    BNAccountSlotInfo *mainInfo = [self slotInfoAtIndex:mainSlot];
    self.loggedIn = mainInfo.loggedIn;
    self.expired = mainInfo.expired;
    self.uname = mainInfo.uname;
    self.face = mainInfo.face;
    self.mid = mainInfo.mid;
    if (!self.loggedIn || self.expired) {
        self.coinBalance = 0.0;
        self.hasCoinBalance = NO;
    }

    BOOL mainChanged = forceMainNotify
        || (prevMainSlot != self.mainSlot)
        || (prevLoggedIn != self.loggedIn)
        || (prevExpired != self.expired)
        || (prevMid != self.mid)
        || ![prevUname isEqualToString:(self.uname ?: @"")]
        || ![prevFace isEqualToString:(self.face ?: @"")];

    [[NSNotificationCenter defaultCenter] postNotificationName:BNAccountSlotsDidChangeNotification object:self];
    if (mainChanged) {
        [[NSNotificationCenter defaultCenter] postNotificationName:BNAccountDidChangeNotification object:self];
    }
}

#if BN_AUTOMATION
- (void)installAutomationMockDualAccountsSingle:(BOOL)singleAccount {
    self.automationMockActive = YES;
    char *clear0 = bili_login_logout_slot(0);
    if (clear0) bili_string_free(clear0);
    char *clear1 = bili_login_logout_slot(1);
    if (clear1) bili_string_free(clear1);

    NSString *slot0Json = @"{\"sessdata\":\"mock_sess_0\",\"bili_jct\":\"mock_csrf_0\",\"dede_user_id\":\"10001\",\"uname\":\"主号测试\",\"mid\":10001,\"face\":\"\"}";
    char *r0 = bili_login_restore_slot(0, slot0Json.UTF8String);
    if (r0) bili_string_free(r0);

    if (!singleAccount) {
        NSString *slot1Json = @"{\"sessdata\":\"mock_sess_1\",\"bili_jct\":\"mock_csrf_1\",\"dede_user_id\":\"20002\",\"uname\":\"副号小号\",\"mid\":20002,\"face\":\"\"}";
        char *r1 = bili_login_restore_slot(1, slot1Json.UTF8String);
        if (r1) bili_string_free(r1);
    }

    bili_account_set_main_slot(0);
    bili_account_set_default_comment_slot(0);
    [self refreshFromRustPostingMainNotification:YES];
    BNTrace(@"account automation_mock single=%d count=%ld", singleAccount ? 1 : 0, (long)self.loggedInCount);
}
#endif

@end
