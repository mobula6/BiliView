#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Posted ONLY when the browsing main account changes (login/logout/expiry/swap/nav update).
FOUNDATION_EXPORT NSNotificationName const BNAccountDidChangeNotification;
/// Posted when any account slot (including the secondary comment account) or
/// the default comment account changes. Listeners must update lightweight UI
/// (e.g. composer avatar, account manager) without reloading feeds or comments.
FOUNDATION_EXPORT NSNotificationName const BNAccountSlotsDidChangeNotification;

/// Public display snapshot for one account slot (never stores credentials).
@interface BNAccountSlotInfo : NSObject
@property (nonatomic, readonly) NSInteger slot;
@property (nonatomic, readonly) BOOL loggedIn;
@property (nonatomic, readonly) BOOL hasCSRF;
@property (nonatomic, readonly) BOOL expired;
@property (nonatomic, readonly) long long mid;
@property (nonatomic, copy, readonly) NSString *uname;
@property (nonatomic, copy, readonly) NSString *face;
@property (nonatomic, readonly) BOOL isMain;
@property (nonatomic, readonly) BOOL isDefaultComment;
@end

/// Objective-C facade over the Rust dual-slot account state + Keychain persistence.
/// Cookie values never leave this class except through Rust's per-slot cookie header.
@interface BNAccountSession : NSObject

@property (class, nonatomic, readonly) BNAccountSession *sharedSession;

/// Main account compatibility properties (backed strictly by `mainSlot`).
@property (nonatomic, readonly) BOOL loggedIn;
@property (nonatomic, readonly) BOOL expired;
@property (nonatomic, copy, readonly) NSString *uname;
@property (nonatomic, copy, readonly) NSString *face;
@property (nonatomic, readonly) long long mid;
@property (nonatomic, readonly) double coinBalance;
@property (nonatomic, readonly) BOOL hasCoinBalance;

/// Dual-account state properties.
@property (nonatomic, readonly) NSInteger mainSlot;
@property (nonatomic, readonly) NSInteger defaultCommentSlot;
@property (nonatomic, readonly) NSInteger loggedInCount;
@property (nonatomic, readonly) BOOL hasDualAccounts;
@property (nonatomic, readonly) BOOL automationMockActive;

- (BNAccountSlotInfo *)slotInfoAtIndex:(NSInteger)slot;
/// Active logged-in slots, main account ordered first.
- (NSArray<BNAccountSlotInfo *> *)loggedInSlots;
/// Slots that are currently logged in or showing an expired session reminder, main first.
- (NSArray<BNAccountSlotInfo *> *)displaySlots;
/// Matches an author UID against both slots (active slots first, then expired slots).
- (nullable BNAccountSlotInfo *)slotInfoForAuthorMid:(long long)mid;
/// First empty or expired slot suitable for adding a new account (or `mainSlot` if both are active).
- (NSInteger)firstAvailableSlotForNewLogin;
- (NSInteger)otherSlotForSlot:(NSInteger)slot;

- (void)restoreFromKeychain;
/// Saves the credential object returned by `bili_login_parse_poll` for an explicit slot.
- (BOOL)saveCredentialObject:(NSDictionary *)credential forSlot:(NSInteger)slot error:(NSError **)error;
- (BOOL)saveCredentialObject:(NSDictionary *)credential error:(NSError **)error;

- (BOOL)switchMainSlot:(NSInteger)slot;
- (BOOL)selectDefaultCommentSlot:(NSInteger)slot;

- (void)logoutSlot:(NSInteger)slot promotedToSlot:(NSInteger * _Nullable)promotedOut;
- (void)logout;
- (void)markSlotExpired:(NSInteger)slot;

- (void)refreshFromRust;
- (BOOL)ingestNavBody:(NSString *)body forSlot:(NSInteger)slot validated:(BOOL)validated;
/// Called by BNBiliClient after nav. `validated` is YES for a fresh request.
- (void)ingestNavBody:(NSString *)body validated:(BOOL)validated;
- (void)updateCoinBalanceFromNavBody:(NSString *)body;
- (void)updateCoinBalance:(double)balance;
- (void)adjustCoinBalanceBy:(double)delta;
- (void)applyAccountSnapshot:(NSDictionary *)snapshot;

#if BN_AUTOMATION
- (void)installAutomationMockDualAccountsSingle:(BOOL)singleAccount;
#endif

@end

NS_ASSUME_NONNULL_END
