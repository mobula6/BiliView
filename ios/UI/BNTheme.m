#import "BNTheme.h"
#import "BNAutomation.h"

NSNotificationName const BNThemeDidChangeNotification = @"BNThemeDidChangeNotification";
const CGFloat BNLayoutEdgeWide = 24.0;
const CGFloat BNLayoutEdgeCompact = 16.0;
const CGFloat BNLayoutPanelInset = 16.0;
const CGFloat BNLayoutGridGap = 16.0;
const CGFloat BNLayoutGridLineGap = 24.0;
const CGFloat BNTouchTargetMin = 44.0;

const NSTimeInterval BNMotionPress = 0.14;
const NSTimeInterval BNMotionRelease = 0.18;
const NSTimeInterval BNMotionFade = 0.20;
const NSTimeInterval BNMotionPanel = 0.28;
const NSTimeInterval BNMotionPage = 0.34;
const NSTimeInterval BNMotionFullscreen = 0.38;
const CGFloat BNMotionSpringDamping = 0.94;
const CGFloat BNMotionParallaxRatio = 0.24;

static UIColor *BNHexColor(uint32_t hex, CGFloat alpha) {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0
                           green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0
                           alpha:alpha];
}

@interface BNTheme ()
@property (nonatomic, readwrite, getter=isDark) BOOL dark;
@end

@implementation BNTheme

+ (instancetype)sharedTheme {
    static BNTheme *theme;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        theme = [BNTheme new];
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        NSString *envTheme = BNAutomationValue(@"BN_THEME");
        if (envTheme.length) {
            theme.dark = [envTheme isEqualToString:@"dark"];
        } else if ([defaults objectForKey:@"BNThemeDark"] != nil) {
            theme.dark = [defaults boolForKey:@"BNThemeDark"];
        } else {
            theme.dark = YES;
        }
    });
    return theme;
}

- (BOOL)reduceMotion {
    return UIAccessibilityIsReduceMotionEnabled();
}

- (void)setDark:(BOOL)dark notify:(BOOL)notify {
    if (_dark == dark) return;
    _dark = dark;
    [[NSUserDefaults standardUserDefaults] setBool:dark forKey:@"BNThemeDark"];
    if (notify) {
        [[NSNotificationCenter defaultCenter] postNotificationName:BNThemeDidChangeNotification object:self];
    }
}

- (void)toggle {
    [self setDark:!self.dark notify:YES];
}

- (UIColor *)color:(BNColorRole)role {
    return [self color:role forDark:self.dark];
}

- (UIColor *)color:(BNColorRole)role forDark:(BOOL)dark {
    static NSArray<UIColor *> *darkPalette;
    static NSArray<UIColor *> *lightPalette;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        const NSInteger roleCount = (NSInteger)BNColorRolePlayerMenuSelectedText + 1;
        NSMutableArray<UIColor *> *darkColors = [NSMutableArray arrayWithCapacity:(NSUInteger)roleCount];
        NSMutableArray<UIColor *> *lightColors = [NSMutableArray arrayWithCapacity:(NSUInteger)roleCount];
        for (NSInteger r = 0; r < roleCount; r++) {
            [darkColors addObject:[self uncachedColor:(BNColorRole)r forDark:YES]];
            [lightColors addObject:[self uncachedColor:(BNColorRole)r forDark:NO]];
        }
        darkPalette = [darkColors copy];
        lightPalette = [lightColors copy];
    });
    NSInteger idx = (NSInteger)role;
    NSArray<UIColor *> *palette = dark ? darkPalette : lightPalette;
    if (idx >= 0 && idx < (NSInteger)palette.count) {
        return palette[(NSUInteger)idx];
    }
    return [self uncachedColor:role forDark:dark];
}

- (UIColor *)uncachedColor:(BNColorRole)role forDark:(BOOL)dark {
    if (dark) {
        switch (role) {
            case BNColorRoleBackground: return BNHexColor(0x11131C, 1);
            case BNColorRoleBackgroundElevated: return BNHexColor(0x181B27, 1);
            case BNColorRoleSurface: return BNHexColor(0x1E2230, 1);
            case BNColorRoleTextPrimary: return BNHexColor(0xF4F3F8, 1);
            case BNColorRoleTextSecondary: return BNHexColor(0xAEB4C6, 1);
            case BNColorRoleTextTertiary: return BNHexColor(0x848BA0, 1);
            case BNColorRoleSeparator: return BNHexColor(0x2A2F40, 1);
            case BNColorRoleAccent: return BNHexColor(0xFB7299, 1);
            case BNColorRoleAccentText: return BNHexColor(0xFF8CB0, 1);
            case BNColorRoleAccentSoft: return BNHexColor(0x38202C, 1);
            case BNColorRoleOnAccent: return BNHexColor(0xFFFFFF, 1);
            case BNColorRoleSkeleton: return BNHexColor(0x252A3A, 1);
            case BNColorRoleControlFill: return BNHexColor(0x262B3B, 1);
            case BNColorRoleOverlay: return BNHexColor(0x000000, 0.64);
            case BNColorRoleDanger: return BNHexColor(0xFF7373, 1);
            case BNColorRoleSuccess: return BNHexColor(0x72D6A0, 1);
            case BNColorRoleMediaScrim: return BNHexColor(0x000000, 0.66);
            case BNColorRoleOnMedia: return BNHexColor(0xFFFFFF, 1);
            case BNColorRoleCardBorder: return BNHexColor(0x2E3447, 1);
            case BNColorRoleReplyAuthor: return BNHexColor(0x8DA7C9, 1);
            case BNColorRoleReplyBox: return BNHexColor(0x212634, 1);
            case BNColorRoleCoinGold: return BNHexColor(0xFFC947, 1);
            case BNColorRoleCoinGoldDeep: return BNHexColor(0xD48B16, 1);
            case BNColorRoleMascot22Primary: return BNHexColor(0x8D5A44, 1);
            case BNColorRoleMascot22Accent: return BNHexColor(0xFF6B8B, 1);
            case BNColorRoleMascot33Primary: return BNHexColor(0x88A8CC, 1);
            case BNColorRoleMascot33Accent: return BNHexColor(0x59B3F5, 1);
            case BNColorRoleMascotSkin: return BNHexColor(0xFCE2D0, 1);
            case BNColorRoleMascotBlush: return BNHexColor(0xFF9EB3, 1);
            case BNColorRoleRank1: return BNHexColor(0xFF6B8B, 1);
            case BNColorRoleRank2: return BNHexColor(0xFF9F5A, 1);
            case BNColorRoleRank3: return BNHexColor(0xFFC947, 1);
            case BNColorRoleVipPink: return BNHexColor(0xFB7299, 1);
            case BNColorRoleReplyLink: return BNHexColor(0x38BDF8, 1);
            case BNColorRoleCoinWoodLight: return BNHexColor(0xD29A6A, 1);
            case BNColorRoleCoinWoodDark: return BNHexColor(0x8E5D36, 1);
            case BNColorRoleCoinSilver: return BNHexColor(0xEAEFF5, 1);
            case BNColorRoleCoinSilverEdge: return BNHexColor(0x9099A6, 1);
            case BNColorRoleMascot22Hair: return BNHexColor(0x53B9F6, 1);
            case BNColorRoleMascot22RedTop: return BNHexColor(0xF2535A, 1);
            case BNColorRoleMascot22Overalls: return BNHexColor(0x3E74D8, 1);
            case BNColorRoleMascot22Vest: return BNHexColor(0xBA947A, 1);
            case BNColorRoleMascot22Skirt: return BNHexColor(0x7A6C70, 1);
            case BNColorRoleRcmdBadgeBg: return BNHexColor(0x3B2316, 1);
            case BNColorRoleRcmdBadgeText: return BNHexColor(0xFF8A4C, 1);
            case BNColorRolePopularBadgeFill: return BNHexColor(0xE85812, 1);
            case BNColorRoleCoverStatScrim: return BNHexColor(0x000000, 0.44);
            case BNColorRoleCoverStatForeground: return BNHexColor(0xFFFFFF, 0.86);
            case BNColorRoleCoverStatShadow: return BNHexColor(0x000000, 0.36);
            case BNColorRoleDockGlassTint: return BNHexColor(0x181B27, 0.48);
            case BNColorRoleDockGlassBorder: return BNHexColor(0xFFFFFF, 0.14);
            case BNColorRoleSurfaceTranslucent: return BNHexColor(0x1E2230, 0.88);
            case BNColorRoleBackgroundVeil: return BNHexColor(0x11131C, 1.0);
            case BNColorRoleDockLiquidLensFill: return BNHexColor(0xFFFFFF, 0.20);
            case BNColorRoleDockLiquidLensBorder: return BNHexColor(0xFFFFFF, 0.38);
            case BNColorRoleCommentAux: return BNHexColor(0x82899E, 1);
            case BNColorRolePlayerMenuScrim: return BNHexColor(0x14161F, 0.56);
            case BNColorRolePlayerMenuScrimOpaque: return BNHexColor(0x1B1E2A, 0.94);
            case BNColorRolePlayerMenuBorder: return BNHexColor(0xFFFFFF, 0.14);
            case BNColorRolePlayerMenuText: return BNHexColor(0xFFFFFF, 0.92);
            case BNColorRolePlayerMenuMutedText: return BNHexColor(0xFFFFFF, 0.50);
            case BNColorRolePlayerMenuSelectedBg: return BNHexColor(0xFB7299, 0.22);
            case BNColorRolePlayerMenuSelectedText: return BNHexColor(0xFB7299, 1);
        }
    }
    switch (role) {
        case BNColorRoleBackground: return BNHexColor(0xFBF8FA, 1);
        case BNColorRoleBackgroundElevated: return BNHexColor(0xFFFFFF, 1);
        case BNColorRoleSurface: return BNHexColor(0xFFFFFF, 1);
        case BNColorRoleTextPrimary: return BNHexColor(0x22243A, 1);
        case BNColorRoleTextSecondary: return BNHexColor(0x545A70, 1);
        case BNColorRoleTextTertiary: return BNHexColor(0x646A80, 1);
        case BNColorRoleSeparator: return BNHexColor(0xECE7EF, 1);
        case BNColorRoleAccent: return BNHexColor(0xFB7299, 1);
        case BNColorRoleAccentText: return BNHexColor(0xBE2E5E, 1);
        case BNColorRoleAccentSoft: return BNHexColor(0xFFF0F5, 1);
        case BNColorRoleOnAccent: return BNHexColor(0xFFFFFF, 1);
        case BNColorRoleSkeleton: return BNHexColor(0xEFEAF2, 1);
        case BNColorRoleControlFill: return BNHexColor(0xF2EEF5, 1);
        case BNColorRoleOverlay: return BNHexColor(0x000000, 0.48);
        case BNColorRoleDanger: return BNHexColor(0xC62832, 1);
        case BNColorRoleSuccess: return BNHexColor(0x1B7A4A, 1);
        case BNColorRoleMediaScrim: return BNHexColor(0x000000, 0.64);
        case BNColorRoleOnMedia: return BNHexColor(0xFFFFFF, 1);
        case BNColorRoleCardBorder: return BNHexColor(0xEAE4EE, 1);
        case BNColorRoleReplyAuthor: return BNHexColor(0x4A546E, 1);
        case BNColorRoleReplyBox: return BNHexColor(0xF7F5FA, 1);
        case BNColorRoleCoinGold: return BNHexColor(0xF5A623, 1);
        case BNColorRoleCoinGoldDeep: return BNHexColor(0xC87B0E, 1);
        case BNColorRoleMascot22Primary: return BNHexColor(0x7A4B36, 1);
        case BNColorRoleMascot22Accent: return BNHexColor(0xFB7299, 1);
        case BNColorRoleMascot33Primary: return BNHexColor(0x6E92BC, 1);
        case BNColorRoleMascot33Accent: return BNHexColor(0x00AEEC, 1);
        case BNColorRoleMascotSkin: return BNHexColor(0xFFE7D6, 1);
        case BNColorRoleMascotBlush: return BNHexColor(0xFF99AE, 1);
        case BNColorRoleRank1: return BNHexColor(0xFB7299, 1);
        case BNColorRoleRank2: return BNHexColor(0xEA6A1A, 1);
        case BNColorRoleRank3: return BNHexColor(0xD98B14, 1);
        case BNColorRoleVipPink: return BNHexColor(0xFB7299, 1);
        case BNColorRoleReplyLink: return BNHexColor(0x0071A5, 1);
        case BNColorRoleCoinWoodLight: return BNHexColor(0xCE9565, 1);
        case BNColorRoleCoinWoodDark: return BNHexColor(0x906038, 1);
        case BNColorRoleCoinSilver: return BNHexColor(0xEBF0F5, 1);
        case BNColorRoleCoinSilverEdge: return BNHexColor(0x969FAB, 1);
        case BNColorRoleMascot22Hair: return BNHexColor(0x53B9F6, 1);
        case BNColorRoleMascot22RedTop: return BNHexColor(0xF2535A, 1);
        case BNColorRoleMascot22Overalls: return BNHexColor(0x3E74D8, 1);
        case BNColorRoleMascot22Vest: return BNHexColor(0xBA947A, 1);
        case BNColorRoleMascot22Skirt: return BNHexColor(0x786A6D, 1);
        case BNColorRoleRcmdBadgeBg: return BNHexColor(0xFFF0E6, 1);
        case BNColorRoleRcmdBadgeText: return BNHexColor(0xD85012, 1);
        case BNColorRolePopularBadgeFill: return BNHexColor(0xFF661A, 1);
        case BNColorRoleCoverStatScrim: return BNHexColor(0x000000, 0.44);
        case BNColorRoleCoverStatForeground: return BNHexColor(0xFFFFFF, 0.86);
        case BNColorRoleCoverStatShadow: return BNHexColor(0x000000, 0.36);
        case BNColorRoleDockGlassTint: return BNHexColor(0xFFF7FA, 0.56);
        case BNColorRoleDockGlassBorder: return BNHexColor(0x2B2D4B, 0.10);
        case BNColorRoleSurfaceTranslucent: return BNHexColor(0xFFFFFF, 0.90);
        case BNColorRoleBackgroundVeil: return BNHexColor(0xFBF8FA, 1.0);
        case BNColorRoleDockLiquidLensFill: return BNHexColor(0xFFF7FA, 0.72);
        case BNColorRoleDockLiquidLensBorder: return BNHexColor(0xFFFFFF, 0.90);
        case BNColorRoleCommentAux: return BNHexColor(0x6C7288, 1);
        case BNColorRolePlayerMenuScrim: return BNHexColor(0x161923, 0.52);
        case BNColorRolePlayerMenuScrimOpaque: return BNHexColor(0x202432, 0.94);
        case BNColorRolePlayerMenuBorder: return BNHexColor(0xFFFFFF, 0.14);
        case BNColorRolePlayerMenuText: return BNHexColor(0xFFFFFF, 0.92);
        case BNColorRolePlayerMenuMutedText: return BNHexColor(0xFFFFFF, 0.50);
        case BNColorRolePlayerMenuSelectedBg: return BNHexColor(0xFB7299, 0.22);
        case BNColorRolePlayerMenuSelectedText: return BNHexColor(0xFB7299, 1);
    }
    return UIColor.blackColor;
}

- (UIColor *)commentLevelBackgroundColorForLevel:(NSInteger)level isSenior:(BOOL)isSenior {
    if (isSenior && level >= 6) {
        return self.dark ? BNHexColor(0x461E18, 1) : BNHexColor(0xFFE5DC, 1);
    }
    NSInteger clamped = MAX(0, MIN(6, level));
    if (self.dark) {
        switch (clamped) {
            case 0:
            case 1: return BNHexColor(0x2B303A, 1);
            case 2: return BNHexColor(0x1C3629, 1);
            case 3: return BNHexColor(0x193145, 1);
            case 4: return BNHexColor(0x3C2816, 1);
            case 5: return BNHexColor(0x3F1F1B, 1);
            case 6: return BNHexColor(0x3D1C28, 1);
            default: return BNHexColor(0x2B303A, 1);
        }
    }
    switch (clamped) {
        case 0:
        case 1: return BNHexColor(0xECEDF0, 1);
        case 2: return BNHexColor(0xE4F5EC, 1);
        case 3: return BNHexColor(0xE3F2FD, 1);
        case 4: return BNHexColor(0xFFF0DE, 1);
        case 5: return BNHexColor(0xFDEBE8, 1);
        case 6: return BNHexColor(0xFCE8EF, 1);
        default: return BNHexColor(0xECEDF0, 1);
    }
}

- (UIColor *)commentLevelForegroundColorForLevel:(NSInteger)level isSenior:(BOOL)isSenior {
    if (isSenior && level >= 6) {
        return self.dark ? BNHexColor(0xFF8B5E, 1) : BNHexColor(0xCE3212, 1);
    }
    NSInteger clamped = MAX(0, MIN(6, level));
    if (self.dark) {
        switch (clamped) {
            case 0:
            case 1: return BNHexColor(0xA4ACB8, 1);
            case 2: return BNHexColor(0x6ED49D, 1);
            case 3: return BNHexColor(0x6BB9F5, 1);
            case 4: return BNHexColor(0xF5AB56, 1);
            case 5: return BNHexColor(0xFF8470, 1);
            case 6: return BNHexColor(0xFF7094, 1);
            default: return BNHexColor(0xA4ACB8, 1);
        }
    }
    switch (clamped) {
        case 0:
        case 1: return BNHexColor(0x747C87, 1);
        case 2: return BNHexColor(0x1D854E, 1);
        case 3: return BNHexColor(0x1A76BF, 1);
        case 4: return BNHexColor(0xC26612, 1);
        case 5: return BNHexColor(0xCF3B23, 1);
        case 6: return BNHexColor(0xC92650, 1);
        default: return BNHexColor(0x747C87, 1);
    }
}

- (UIKeyboardAppearance)keyboardAppearance {
    return UIKeyboardAppearanceDark;
}

- (UIFont *)font:(BNTextRole)role {
    static NSArray<UIFont *> *cachedFonts;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        const NSInteger count = (NSInteger)BNTextRolePlayerControlCompact + 1;
        NSMutableArray<UIFont *> *arr = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
        for (NSInteger r = 0; r < count; r++) {
            [arr addObject:[self uncachedFont:(BNTextRole)r]];
        }
        cachedFonts = [arr copy];
    });
    NSInteger idx = (NSInteger)role;
    if (idx >= 0 && idx < (NSInteger)cachedFonts.count) {
        return cachedFonts[(NSUInteger)idx];
    }
    return [self uncachedFont:role];
}

- (UIFont *)uncachedFont:(BNTextRole)role {
    switch (role) {
        case BNTextRolePageTitle: return [UIFont systemFontOfSize:22 weight:UIFontWeightSemibold];
        case BNTextRoleSectionTitle: return [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        case BNTextRoleCardTitle: return [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
        case BNTextRoleBody: return [UIFont systemFontOfSize:14 weight:UIFontWeightRegular];
        case BNTextRoleMeta: return [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
        case BNTextRoleMicro: return [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
        case BNTextRoleDockLabel: return [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium];
        case BNTextRoleButton: return [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        case BNTextRoleStatistic: return [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold];
        case BNTextRoleCommentBody: return [UIFont systemFontOfSize:16 weight:UIFontWeightRegular];
        case BNTextRoleCommentMeta: return [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
        case BNTextRoleCommentPreview: return [UIFont systemFontOfSize:14.5 weight:UIFontWeightRegular];
        case BNTextRoleCommentName: return [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        case BNTextRoleCommentTime: return [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
        case BNTextRoleBadge: return [UIFont systemFontOfSize:9.5 weight:UIFontWeightSemibold];
        case BNTextRoleDetailTitle: return [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
        case BNTextRoleDetailAuthor: return [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        case BNTextRoleDetailMeta: return [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
        case BNTextRoleRelatedTitle: return [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        case BNTextRoleCommentHeading: return [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        case BNTextRoleCommentTab: return [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
        case BNTextRoleCommentTabActive: return [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        case BNTextRoleCommentInput: return [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
        case BNTextRoleSettingTitle: return [UIFont systemFontOfSize:16 weight:UIFontWeightRegular];
        case BNTextRolePlayerMenu: return [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        case BNTextRolePlayerTitle: return [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        case BNTextRolePlayerControl: return [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
        case BNTextRolePlayerControlCompact: return [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    }
    return [UIFont systemFontOfSize:14];
}

- (CGFloat)lineHeight:(BNTextRole)role {
    switch (role) {
        case BNTextRolePageTitle: return 28.0;
        case BNTextRoleSectionTitle: return 22.0;
        case BNTextRoleCardTitle: return 20.0;
        case BNTextRoleBody: return 21.0;
        case BNTextRoleMeta: return 16.0;
        case BNTextRoleMicro: return 14.0;
        case BNTextRoleDockLabel: return 13.0;
        case BNTextRoleButton: return 18.0;
        case BNTextRoleStatistic: return 24.0;
        case BNTextRoleCommentBody: return 26.0;
        case BNTextRoleCommentMeta: return 18.0;
        case BNTextRoleCommentPreview: return 22.0;
        case BNTextRoleCommentName: return 20.0;
        case BNTextRoleCommentTime: return 16.0;
        case BNTextRoleBadge: return 12.0;
        case BNTextRoleDetailTitle: return 26.0;
        case BNTextRoleDetailAuthor: return 20.0;
        case BNTextRoleDetailMeta: return 18.0;
        case BNTextRoleRelatedTitle: return 21.0;
        case BNTextRoleCommentHeading: return 22.0;
        case BNTextRoleCommentTab: return 20.0;
        case BNTextRoleCommentTabActive: return 20.0;
        case BNTextRoleCommentInput: return 20.0;
        case BNTextRoleSettingTitle: return 22.0;
        case BNTextRolePlayerMenu: return 20.0;
        case BNTextRolePlayerTitle: return 20.0;
        case BNTextRolePlayerControl: return 18.0;
        case BNTextRolePlayerControlCompact: return 16.0;
    }
    return 20.0;
}

- (CGFloat)lineSpacing:(BNTextRole)role {
    switch (role) {
        case BNTextRolePageTitle: return 2.0;
        case BNTextRoleSectionTitle: return 2.0;
        case BNTextRoleCardTitle: return 2.0;
        case BNTextRoleBody: return 3.5;
        case BNTextRoleCommentBody: return 4.5;
        case BNTextRoleCommentPreview: return 2.5;
        case BNTextRoleDetailTitle: return 2.5;
        case BNTextRoleRelatedTitle: return 1.5;
        case BNTextRoleMeta:
        case BNTextRoleMicro:
        case BNTextRoleDockLabel:
        case BNTextRoleButton:
        case BNTextRoleStatistic:
        case BNTextRoleCommentMeta:
        case BNTextRoleCommentName:
        case BNTextRoleCommentTime:
        case BNTextRoleBadge:
        case BNTextRoleDetailAuthor:
        case BNTextRoleDetailMeta:
        case BNTextRoleCommentHeading:
        case BNTextRoleCommentTab:
        case BNTextRoleCommentTabActive:
        case BNTextRoleCommentInput:
        case BNTextRoleSettingTitle:
        case BNTextRolePlayerMenu:
        case BNTextRolePlayerTitle:
        case BNTextRolePlayerControl:
        case BNTextRolePlayerControlCompact:
            return 0.0;
    }
    return 0.0;
}

- (UIFont *)monospacedFont:(BNTextRole)role {
    static NSArray<UIFont *> *cachedMonoFonts;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        const NSInteger count = (NSInteger)BNTextRolePlayerControlCompact + 1;
        NSMutableArray<UIFont *> *arr = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
        for (NSInteger r = 0; r < count; r++) {
            UIFont *base = [self font:(BNTextRole)r];
            [arr addObject:[UIFont monospacedDigitSystemFontOfSize:base.pointSize weight:UIFontWeightSemibold]];
        }
        cachedMonoFonts = [arr copy];
    });
    NSInteger idx = (NSInteger)role;
    if (idx >= 0 && idx < (NSInteger)cachedMonoFonts.count) {
        return cachedMonoFonts[(NSUInteger)idx];
    }
    UIFont *base = [self font:role];
    return [UIFont monospacedDigitSystemFontOfSize:base.pointSize weight:UIFontWeightSemibold];
}

- (UIFont *)danmakuFontOfSize:(CGFloat)size {
    return [UIFont systemFontOfSize:size weight:UIFontWeightMedium];
}

- (CGFloat)radius:(BNRadius)radius {
    return (CGFloat)radius;
}

- (UIImage *)iconNamed:(NSString *)name size:(NSInteger)size filled:(BOOL)filled {
    static NSCache<NSString *, UIImage *> *iconCache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        iconCache = [NSCache new];
        iconCache.countLimit = 160;
    });
    NSString *base = filled ? [name stringByAppendingString:@"-filled"] : name;
    NSString *cacheKey = [NSString stringWithFormat:@"%@_%ld", base, (long)size];
    UIImage *cached = [iconCache objectForKey:cacheKey];
    if (cached) return cached;

    UIImage *image = [UIImage imageNamed:cacheKey];
    if (!image && filled) {
        image = [UIImage imageNamed:[NSString stringWithFormat:@"%@_%ld", name, (long)size]];
    }
    if (!image) {
        image = [self vectorTemplateIconNamed:name size:size filled:filled];
    }
    UIImage *templated = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    if (templated) {
        [iconCache setObject:templated forKey:cacheKey];
    }
    return templated;
}

- (nullable UIImage *)vectorTemplateIconNamed:(NSString *)name size:(NSInteger)size filled:(BOOL)filled {
    static NSCache<NSString *, UIImage *> *vectorCache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        vectorCache = [NSCache new];
        vectorCache.countLimit = 64;
    });
    if (!name.length) return nil;
    static NSSet<NSString *> *supported;
    static dispatch_once_t supToken;
    dispatch_once(&supToken, ^{
        supported = [NSSet setWithArray:@[@"thumb-down", @"mood-smile", @"keyboard", @"backspace", @"eye", @"eye-off", @"chevron-right", @"sort-bars", @"check", @"list", @"photo", @"dots", @"headphones"]];
    });
    if (![supported containsObject:name]) return nil;

    NSInteger clampedSize = MAX(12, size);
    NSString *cacheKey = [NSString stringWithFormat:@"%@_%ld_%d", name, (long)clampedSize, filled ? 1 : 0];
    UIImage *cached = [vectorCache objectForKey:cacheKey];
    if (cached) return cached;

    CGFloat side = (CGFloat)clampedSize;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) {
        UIGraphicsEndImageContext();
        return nil;
    }
    CGFloat scaleFactor = side / 24.0;
    CGContextScaleCTM(ctx, scaleFactor, scaleFactor);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    [[UIColor blackColor] setStroke];
    [[UIColor blackColor] setFill];

    const CGFloat strokeWidth = 1.65;

    if ([name isEqualToString:@"thumb-down"]) {
        UIBezierPath *cuff = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(3.0, 4.0, 3.6, 10.0) cornerRadius:1.2];
        cuff.lineWidth = strokeWidth;
        cuff.lineCapStyle = kCGLineCapRound;
        cuff.lineJoinStyle = kCGLineJoinRound;

        UIBezierPath *hand = [UIBezierPath bezierPath];
        [hand moveToPoint:CGPointMake(7.2, 4.0)];
        [hand addLineToPoint:CGPointMake(15.6, 4.0)];
        [hand addCurveToPoint:CGPointMake(18.5, 6.4) controlPoint1:CGPointMake(17.1, 4.0) controlPoint2:CGPointMake(18.1, 5.0)];
        [hand addLineToPoint:CGPointMake(19.7, 11.4)];
        [hand addCurveToPoint:CGPointMake(17.2, 14.0) controlPoint1:CGPointMake(20.1, 12.9) controlPoint2:CGPointMake(18.9, 14.0)];
        [hand addLineToPoint:CGPointMake(14.0, 14.0)];
        [hand addLineToPoint:CGPointMake(14.0, 18.0)];
        [hand addCurveToPoint:CGPointMake(11.6, 20.4) controlPoint1:CGPointMake(14.0, 19.6) controlPoint2:CGPointMake(12.8, 20.4)];
        [hand addCurveToPoint:CGPointMake(10.6, 18.6) controlPoint1:CGPointMake(10.8, 20.4) controlPoint2:CGPointMake(10.6, 19.6)];
        [hand addLineToPoint:CGPointMake(10.6, 14.0)];
        [hand addLineToPoint:CGPointMake(7.2, 14.0)];
        [hand closePath];
        hand.lineWidth = strokeWidth;
        hand.lineCapStyle = kCGLineCapRound;
        hand.lineJoinStyle = kCGLineJoinRound;

        if (filled) {
            [cuff fill];
            [hand fill];
        }
        [cuff stroke];
        [hand stroke];
    } else if ([name isEqualToString:@"mood-smile"]) {
        UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(3.0, 3.0, 18.0, 18.0)];
        circle.lineWidth = strokeWidth;
        if (filled) {
            [circle fill];
            [circle stroke];
            CGContextSaveGState(ctx);
            CGContextSetBlendMode(ctx, kCGBlendModeClear);
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(7.9, 8.8, 2.2, 2.2)] fill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(13.9, 8.8, 2.2, 2.2)] fill];
            UIBezierPath *mouth = [UIBezierPath bezierPath];
            [mouth moveToPoint:CGPointMake(8.8, 14.4)];
            [mouth addQuadCurveToPoint:CGPointMake(15.2, 14.4) controlPoint:CGPointMake(12.0, 17.6)];
            mouth.lineWidth = strokeWidth;
            mouth.lineCapStyle = kCGLineCapRound;
            [mouth stroke];
            CGContextRestoreGState(ctx);
        } else {
            [circle stroke];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(8.1, 9.0, 1.9, 1.9)] fill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(14.0, 9.0, 1.9, 1.9)] fill];
            UIBezierPath *mouth = [UIBezierPath bezierPath];
            [mouth moveToPoint:CGPointMake(8.9, 14.4)];
            [mouth addQuadCurveToPoint:CGPointMake(15.1, 14.4) controlPoint:CGPointMake(12.0, 17.5)];
            mouth.lineWidth = strokeWidth;
            mouth.lineCapStyle = kCGLineCapRound;
            [mouth stroke];
        }
    } else if ([name isEqualToString:@"keyboard"]) {
        UIBezierPath *frame = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(2.2, 5.4, 19.6, 13.2) cornerRadius:2.2];
        frame.lineWidth = strokeWidth;
        if (filled) {
            [frame fill];
            [frame stroke];
            CGContextSaveGState(ctx);
            CGContextSetBlendMode(ctx, kCGBlendModeClear);
        } else {
            [frame stroke];
        }
        CGFloat xs[5] = {6.0, 9.0, 12.0, 15.0, 18.0};
        for (NSInteger r = 0; r < 2; r++) {
            CGFloat y = (r == 0) ? 9.2 : 12.2;
            for (NSInteger i = 0; i < 5; i++) {
                [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(xs[i] - 0.8, y - 0.8, 1.6, 1.6)] fill];
            }
        }
        UIBezierPath *space = [UIBezierPath bezierPath];
        [space moveToPoint:CGPointMake(8.0, 15.2)];
        [space addLineToPoint:CGPointMake(16.0, 15.2)];
        space.lineWidth = strokeWidth;
        space.lineCapStyle = kCGLineCapRound;
        [space stroke];
        if (filled) {
            CGContextRestoreGState(ctx);
        }
    } else if ([name isEqualToString:@"backspace"]) {
        UIBezierPath *tag = [UIBezierPath bezierPath];
        [tag moveToPoint:CGPointMake(20.5, 6.2)];
        [tag addLineToPoint:CGPointMake(9.5, 6.2)];
        [tag addLineToPoint:CGPointMake(3.2, 12.0)];
        [tag addLineToPoint:CGPointMake(9.5, 17.8)];
        [tag addLineToPoint:CGPointMake(20.5, 17.8)];
        [tag closePath];
        tag.lineWidth = strokeWidth;
        tag.lineCapStyle = kCGLineCapRound;
        tag.lineJoinStyle = kCGLineJoinRound;

        UIBezierPath *cross = [UIBezierPath bezierPath];
        [cross moveToPoint:CGPointMake(12.4, 9.8)];
        [cross addLineToPoint:CGPointMake(16.8, 14.2)];
        [cross moveToPoint:CGPointMake(16.8, 9.8)];
        [cross addLineToPoint:CGPointMake(12.4, 14.2)];
        cross.lineWidth = strokeWidth;
        cross.lineCapStyle = kCGLineCapRound;

        if (filled) {
            [tag fill];
            [tag stroke];
            CGContextSaveGState(ctx);
            CGContextSetBlendMode(ctx, kCGBlendModeClear);
            [cross stroke];
            CGContextRestoreGState(ctx);
        } else {
            [tag stroke];
            [cross stroke];
        }
    } else if ([name isEqualToString:@"eye"] || [name isEqualToString:@"eye-off"]) {
        UIBezierPath *lids = [UIBezierPath bezierPath];
        [lids moveToPoint:CGPointMake(2.2, 12.0)];
        [lids addCurveToPoint:CGPointMake(21.8, 12.0) controlPoint1:CGPointMake(5.8, 5.8) controlPoint2:CGPointMake(18.2, 5.8)];
        [lids addCurveToPoint:CGPointMake(2.2, 12.0) controlPoint1:CGPointMake(18.2, 18.2) controlPoint2:CGPointMake(5.8, 18.2)];
        [lids closePath];
        lids.lineWidth = strokeWidth;
        lids.lineCapStyle = kCGLineCapRound;
        lids.lineJoinStyle = kCGLineJoinRound;
        [lids stroke];

        UIBezierPath *pupil = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(9.4, 9.4, 5.2, 5.2)];
        pupil.lineWidth = strokeWidth;
        if (filled) [pupil fill];
        [pupil stroke];

        if ([name isEqualToString:@"eye-off"]) {
            UIBezierPath *slash = [UIBezierPath bezierPath];
            [slash moveToPoint:CGPointMake(3.4, 3.4)];
            [slash addLineToPoint:CGPointMake(20.6, 20.6)];
            slash.lineCapStyle = kCGLineCapRound;

            CGContextSaveGState(ctx);
            CGContextSetBlendMode(ctx, kCGBlendModeClear);
            slash.lineWidth = strokeWidth + 1.8;
            [slash stroke];
            CGContextRestoreGState(ctx);

            slash.lineWidth = strokeWidth;
            [slash stroke];
        }
    } else if ([name isEqualToString:@"chevron-right"]) {
        UIBezierPath *chev = [UIBezierPath bezierPath];
        [chev moveToPoint:CGPointMake(9.0, 5.5)];
        [chev addLineToPoint:CGPointMake(15.5, 12.0)];
        [chev addLineToPoint:CGPointMake(9.0, 18.5)];
        chev.lineWidth = strokeWidth + 0.4;
        chev.lineCapStyle = kCGLineCapRound;
        chev.lineJoinStyle = kCGLineJoinRound;
        [chev stroke];
    } else if ([name isEqualToString:@"sort-bars"]) {
        CGFloat ys[3] = {6.5, 12.0, 17.5};
        for (NSInteger i = 0; i < 3; i++) {
            UIBezierPath *bar = [UIBezierPath bezierPath];
            [bar moveToPoint:CGPointMake(4.0, ys[i])];
            [bar addLineToPoint:CGPointMake(20.0, ys[i])];
            bar.lineWidth = filled ? 2.0 : 1.75;
            bar.lineCapStyle = kCGLineCapRound;
            [bar stroke];
        }
    } else if ([name isEqualToString:@"check"]) {
        UIBezierPath *tick = [UIBezierPath bezierPath];
        [tick moveToPoint:CGPointMake(4.8, 12.6)];
        [tick addLineToPoint:CGPointMake(9.8, 17.6)];
        [tick addLineToPoint:CGPointMake(19.4, 7.2)];
        tick.lineWidth = filled ? 3.2 : 2.8;
        tick.lineCapStyle = kCGLineCapRound;
        tick.lineJoinStyle = kCGLineJoinRound;
        [tick stroke];
    } else if ([name isEqualToString:@"list"]) {
        CGFloat ys[3] = {6.5, 12.0, 17.5};
        for (NSInteger i = 0; i < 3; i++) {
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3.6, ys[i] - 1.1, 2.2, 2.2)] fill];
            UIBezierPath *bar = [UIBezierPath bezierPath];
            [bar moveToPoint:CGPointMake(8.5, ys[i])];
            [bar addLineToPoint:CGPointMake(20.0, ys[i])];
            bar.lineWidth = strokeWidth;
            bar.lineCapStyle = kCGLineCapRound;
            [bar stroke];
        }
    } else if ([name isEqualToString:@"photo"]) {
        UIBezierPath *frame = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(3.0, 4.0, 18.0, 16.0) cornerRadius:2.5];
        frame.lineWidth = strokeWidth;
        [frame stroke];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(14.0, 7.2, 2.6, 2.6)] fill];
        UIBezierPath *mountain = [UIBezierPath bezierPath];
        [mountain moveToPoint:CGPointMake(3.4, 17.2)];
        [mountain addLineToPoint:CGPointMake(9.2, 11.4)];
        [mountain addLineToPoint:CGPointMake(13.4, 15.2)];
        [mountain addLineToPoint:CGPointMake(16.2, 12.6)];
        [mountain addLineToPoint:CGPointMake(20.6, 17.2)];
        mountain.lineWidth = strokeWidth;
        mountain.lineCapStyle = kCGLineCapRound;
        mountain.lineJoinStyle = kCGLineJoinRound;
        [mountain stroke];
    } else if ([name isEqualToString:@"dots"]) {
        const CGFloat unit = 24.0;
        CGFloat r = unit * 0.09;
        CGFloat cy = unit * 0.50;
        CGFloat xs[3] = {unit * 0.22, unit * 0.50, unit * 0.78};
        for (NSInteger i = 0; i < 3; i++) {
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(xs[i] - r, cy - r, r * 2.0, r * 2.0)] fill];
        }
    } else if ([name isEqualToString:@"headphones"]) {
        CGFloat hpStroke = 1.6 / MAX(0.5, scaleFactor);
        UIBezierPath *arch = [UIBezierPath bezierPath];
        [arch moveToPoint:CGPointMake(4.0, 15.0)];
        [arch addLineToPoint:CGPointMake(4.0, 12.0)];
        [arch addArcWithCenter:CGPointMake(12.0, 12.0)
                        radius:8.0
                    startAngle:(CGFloat)M_PI
                      endAngle:0.0
                     clockwise:YES];
        [arch addLineToPoint:CGPointMake(20.0, 15.0)];
        arch.lineWidth = hpStroke;
        arch.lineCapStyle = kCGLineCapRound;
        arch.lineJoinStyle = kCGLineJoinRound;

        UIBezierPath *leftCup = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(4.0, 13.0, 4.6, 6.8) cornerRadius:1.9];
        leftCup.lineWidth = hpStroke;
        leftCup.lineJoinStyle = kCGLineJoinRound;

        UIBezierPath *rightCup = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(15.4, 13.0, 4.6, 6.8) cornerRadius:1.9];
        rightCup.lineWidth = hpStroke;
        rightCup.lineJoinStyle = kCGLineJoinRound;

        if (filled) {
            [leftCup fill];
            [rightCup fill];
        }
        [arch stroke];
        [leftCup stroke];
        [rightCup stroke];
    }

    UIImage *rendered = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (!rendered) return nil;
    UIImage *templateImage = [rendered imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    [vectorCache setObject:templateImage forKey:cacheKey];
    return templateImage;
}

- (UIImage *)commentLevelBadgeImageForLevel:(NSInteger)level isSenior:(BOOL)isSenior {
    static NSCache<NSString *, UIImage *> *badgeCache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        badgeCache = [NSCache new];
        badgeCache.countLimit = 32;
    });
    NSInteger clamped = MAX(0, MIN(6, level));
    BOOL senior = (isSenior && clamped >= 6);
    BOOL dark = self.dark;
    NSString *assetName = senior ? @"badge_level_6_plus" : [NSString stringWithFormat:@"badge_level_%ld", (long)clamped];
    NSString *cacheKey = [NSString stringWithFormat:@"%@_%@", assetName, dark ? @"d" : @"l"];
    UIImage *cached = [badgeCache objectForKey:cacheKey];
    if (cached) return cached;

    UIImage *img = [UIImage imageNamed:assetName];
    if (!img) return [UIImage new];

    CGSize srcSize = img.size;
    CGFloat targetH = (CGFloat)BNIconSizeMicro;
    CGFloat ratio = (srcSize.height > 0.0) ? (targetH / srcSize.height) : 1.0;
    CGFloat targetW = MAX(16.0, ceil(srcSize.width * ratio * 2.0) * 0.5);
    CGSize dstSize = CGSizeMake(targetW, targetH);

    UIGraphicsBeginImageContextWithOptions(dstSize, NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
        [img drawInRect:CGRectMake(0.0, 0.0, targetW, targetH)
              blendMode:kCGBlendModeNormal
                  alpha:(dark ? 0.80 : 0.84)];
        UIColor *glaze = [[self color:BNColorRoleBackground forDark:dark] colorWithAlphaComponent:(dark ? 0.14 : 0.10)];
        CGContextSetBlendMode(ctx, kCGBlendModeSourceAtop);
        [glaze setFill];
        CGContextFillRect(ctx, CGRectMake(0.0, 0.0, targetW, targetH));
    }
    UIImage *softened = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    UIImage *original = [(softened ?: img) imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    [badgeCache setObject:original forKey:cacheKey];
    return original;
}

- (UIImage *)cachedOriginalBadgeNamed:(NSString *)assetName {
    static NSCache<NSString *, UIImage *> *vipCache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        vipCache = [NSCache new];
        vipCache.countLimit = 8;
    });
    UIImage *cached = [vipCache objectForKey:assetName];
    if (cached) return cached;
    UIImage *img = [UIImage imageNamed:assetName];
    UIImage *original = img ? [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] : [UIImage new];
    if (img) [vipCache setObject:original forKey:assetName];
    return original;
}

- (UIImage *)vipAvatarBadgeImageForDark:(BOOL)dark {
    return [self cachedOriginalBadgeNamed:(dark ? @"badge_big_vip_dark" : @"badge_big_vip")];
}

- (UIImage *)vipAvatarBadgeImage {
    return [self vipAvatarBadgeImageForDark:self.dark];
}

- (UIImage *)smallVipAvatarBadgeImage {
    return [self cachedOriginalBadgeNamed:(self.dark ? @"badge_small_vip_dark" : @"badge_small_vip")];
}

- (UIImage *)commentUpBadgeImage {
    return [self cachedOriginalBadgeNamed:@"badge_comment_up"];
}

- (UIImage *)commentTopBadgeImage {
    static NSCache<NSString *, UIImage *> *templateCache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        templateCache = [NSCache new];
        templateCache.countLimit = 4;
    });
    UIImage *cached = [templateCache objectForKey:@"badge_comment_top"];
    if (cached) return cached;
    UIImage *img = [UIImage imageNamed:@"badge_comment_top"];
    UIImage *tpl = img ? [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] : [UIImage new];
    if (img) [templateCache setObject:tpl forKey:@"badge_comment_top"];
    return tpl;
}

- (UIImage *)coverScrimImage {
    static UIImage *cached;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        CGFloat r = [self radius:BNRadiusCover];
        CGSize size = CGSizeMake(r * 2.0 + 2.0, 30.0);
        UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
        CGContextRef ctx = UIGraphicsGetCurrentContext();
        if (ctx) {
            UIBezierPath *clip = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.0, 0.0, size.width, size.height)
                                                       byRoundingCorners:UIRectCornerBottomLeft | UIRectCornerBottomRight
                                                             cornerRadii:CGSizeMake(r, r)];
            [clip addClip];
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            NSArray *colors = @[(id)[UIColor.clearColor CGColor], (id)[[self color:BNColorRoleCoverStatScrim] CGColor]];
            CGFloat locs[2] = {0.0, 1.0};
            CGGradientRef grad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)colors, locs);
            CGContextDrawLinearGradient(ctx, grad, CGPointMake(0.0, 0.0), CGPointMake(0.0, size.height), 0);
            CGGradientRelease(grad);
            CGColorSpaceRelease(cs);
            UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
            cached = [img resizableImageWithCapInsets:UIEdgeInsetsMake(0.0, r, 0.0, r)
                                         resizingMode:UIImageResizingModeStretch];
        }
        UIGraphicsEndImageContext();
    });
    return cached;
}

@end

NSString *BNFormatCount(long long count) {
    if (count < 0) return @"";
    if (count >= 100000000) {
        double value = count / 100000000.0;
        return [NSString stringWithFormat:value >= 10 ? @"%.0f亿" : @"%.1f亿", value];
    }
    if (count >= 10000) {
        double value = count / 10000.0;
        return [NSString stringWithFormat:value >= 10 ? @"%.0f万" : @"%.1f万", value];
    }
    return [NSString stringWithFormat:@"%lld", count];
}

NSString *BNFormatDuration(long long seconds) {
    if (seconds <= 0) return @"";
    long long total = seconds;
    long long hours = total / 3600;
    long long minutes = (total % 3600) / 60;
    long long secs = total % 60;
    if (hours > 0) {
        return [NSString stringWithFormat:@"%lld:%02lld:%02lld", hours, minutes, secs];
    }
    return [NSString stringWithFormat:@"%02lld:%02lld", minutes, secs];
}

NSString *BNFormatDate(long long unixSeconds) {
    if (unixSeconds <= 0) return @"";
    static NSDateFormatter *formatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [NSDateFormatter new];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
        formatter.dateFormat = @"yyyy-MM-dd";
    });
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)unixSeconds];
    @synchronized (formatter) {
        return [formatter stringFromDate:date];
    }
}

NSString *BNFormatDateTime(long long unixSeconds) {
    if (unixSeconds <= 0) return @"";
    static NSDateFormatter *formatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [NSDateFormatter new];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm";
    });
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)unixSeconds];
    @synchronized (formatter) {
        return [formatter stringFromDate:date];
    }
}

NSString *BNFormatVideoDateTime(long long unixSeconds) {
    if (unixSeconds <= 0) return @"";
    static NSDateFormatter *formatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [NSDateFormatter new];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
        formatter.dateFormat = @"yyyy年M月d日 HH:mm";
    });
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)unixSeconds];
    @synchronized (formatter) {
        return [formatter stringFromDate:date];
    }
}

NSString *BNFormatCommentDate(long long unixSeconds) {
    if (unixSeconds <= 0) return @"";
    static NSDateFormatter *sameYearFormatter;
    static NSDateFormatter *otherYearFormatter;
    static NSCalendar *calendar;
    static NSCache<NSString *, NSString *> *commentDateCache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSLocale *locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
        sameYearFormatter = [NSDateFormatter new];
        sameYearFormatter.locale = locale;
        sameYearFormatter.dateFormat = @"M月d日";
        otherYearFormatter = [NSDateFormatter new];
        otherYearFormatter.locale = locale;
        otherYearFormatter.dateFormat = @"yyyy年M月d日";
        calendar = [NSCalendar currentCalendar];
        commentDateCache = [NSCache new];
        commentDateCache.countLimit = 800;
        [[NSNotificationCenter defaultCenter] addObserverForName:NSSystemTimeZoneDidChangeNotification
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:^(NSNotification *note) {
            (void)note;
            [commentDateCache removeAllObjects];
        }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationSignificantTimeChangeNotification
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:^(NSNotification *note) {
            (void)note;
            [commentDateCache removeAllObjects];
        }];
    });
    NSTimeInterval nowSeconds = CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970;
    long long minuteBucket = (long long)(nowSeconds / 60.0);
    NSString *cacheKey = [NSString stringWithFormat:@"c3:%lld:%lld", unixSeconds, minuteBucket];
    NSString *cached = [commentDateCache objectForKey:cacheKey];
    if (cached) return cached;

    NSTimeInterval delta = nowSeconds - (NSTimeInterval)unixSeconds;
    NSString *result = nil;
    if (delta < 0.0 && -delta < 60.0) {
        result = @"刚刚";
    } else if (delta >= 0.0 && delta < 60.0) {
        result = @"刚刚";
    } else if (delta >= 0.0 && delta < 3600.0) {
        result = [NSString stringWithFormat:@"%ld分钟前", (long)(delta / 60.0)];
    } else if (delta >= 0.0 && delta < 86400.0) {
        result = [NSString stringWithFormat:@"%ld小时前", (long)(delta / 3600.0)];
    } else {
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)unixSeconds];
        NSDate *now = [NSDate dateWithTimeIntervalSince1970:nowSeconds];
        @synchronized (calendar) {
            NSInteger dateYear = [calendar component:NSCalendarUnitYear fromDate:date];
            NSInteger nowYear = [calendar component:NSCalendarUnitYear fromDate:now];
            NSDateFormatter *formatter = (dateYear == nowYear) ? sameYearFormatter : otherYearFormatter;
            result = [formatter stringFromDate:date];
        }
    }
    if (result) {
        [commentDateCache setObject:result forKey:cacheKey];
    }
    return result ?: @"";
}

NSString *BNFormatPublishTime(long long unixSeconds, NSString * _Nullable fallbackText) {
    if (unixSeconds <= 0) {
        NSString *trimmedFallback = [fallbackText isKindOfClass:NSString.class]
            ? [fallbackText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
            : @"";
        return trimmedFallback.length ? trimmedFallback : @"";
    }
    static NSDateFormatter *sameYearFormatter;
    static NSDateFormatter *otherYearFormatter;
    static NSCalendar *calendar;
    static NSCache<NSString *, NSString *> *publishTimeCache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSLocale *locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
        sameYearFormatter = [NSDateFormatter new];
        sameYearFormatter.locale = locale;
        sameYearFormatter.dateFormat = @"M月d日";
        otherYearFormatter = [NSDateFormatter new];
        otherYearFormatter.locale = locale;
        otherYearFormatter.dateFormat = @"yyyy-M-d";
        calendar = [NSCalendar currentCalendar];
        publishTimeCache = [NSCache new];
        publishTimeCache.countLimit = 800;
        [[NSNotificationCenter defaultCenter] addObserverForName:NSSystemTimeZoneDidChangeNotification
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:^(NSNotification *note) {
            (void)note;
            [publishTimeCache removeAllObjects];
        }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationSignificantTimeChangeNotification
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:^(NSNotification *note) {
            (void)note;
            [publishTimeCache removeAllObjects];
        }];
    });
    NSTimeInterval nowSeconds = CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970;
    NSTimeInterval delta = nowSeconds - (NSTimeInterval)unixSeconds;
    if (delta < 0.0) {
        NSString *trimmedFallback = [fallbackText isKindOfClass:NSString.class]
            ? [fallbackText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
            : @"";
        return trimmedFallback.length ? trimmedFallback : @"刚刚";
    }
    long long minuteBucket = (long long)(nowSeconds / 60.0);
    NSString *cacheKey = [NSString stringWithFormat:@"%lld:%lld", unixSeconds, minuteBucket];
    NSString *cached = [publishTimeCache objectForKey:cacheKey];
    if (cached) return cached;

    NSString *result = nil;
    if (delta < 60.0) {
        result = @"刚刚";
    } else if (delta < 3600.0) {
        result = [NSString stringWithFormat:@"%ld分钟前", (long)(delta / 60.0)];
    } else {
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)unixSeconds];
        NSDate *now = [NSDate dateWithTimeIntervalSince1970:nowSeconds];
        @synchronized (calendar) {
            if (delta < 86400.0) {
                result = [NSString stringWithFormat:@"%ld小时前", (long)(delta / 3600.0)];
            } else if ([calendar isDateInYesterday:date]) {
                result = @"昨天";
            } else {
                NSDate *dateStart = [calendar startOfDayForDate:date];
                NSDate *nowStart = [calendar startOfDayForDate:now];
                NSInteger dayDiff = [calendar components:NSCalendarUnitDay fromDate:dateStart toDate:nowStart options:0].day;
                if (dayDiff == 2) {
                    result = @"2天前";
                } else if (dayDiff == 3) {
                    result = @"3天前";
                } else {
                    NSInteger dateYear = [calendar component:NSCalendarUnitYear fromDate:date];
                    NSInteger nowYear = [calendar component:NSCalendarUnitYear fromDate:now];
                    NSDateFormatter *formatter = (dateYear == nowYear) ? sameYearFormatter : otherYearFormatter;
                    result = [formatter stringFromDate:date];
                }
            }
        }
    }
    if (result) {
        [publishTimeCache setObject:result forKey:cacheKey];
    }
    return result ?: @"";
}
