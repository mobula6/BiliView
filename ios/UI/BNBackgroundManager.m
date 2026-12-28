#import "BNBackgroundManager.h"
#import <Accelerate/Accelerate.h>
#import <ImageIO/ImageIO.h>
#import "BNTheme.h"
#import "BNComponents.h"
#import "BNAutomation.h"
#import "BNNavigationController.h"
#import "BNTrace.h"

NSNotificationName const BNBackgroundDidChangeNotification = @"BNBackgroundDidChangeNotification";

static NSString * const BNBackgroundModeKey = @"BNBackgroundMode";
static NSString * const BNBackgroundDimLevelKey = @"BNBackgroundDimLevel";
static NSString * const BNBackgroundBlurEnabledKey = @"BNBackgroundBlurEnabled";
static NSString * const BNCustomBackgroundFilename = @"bn_custom_background.jpg";

static const CGFloat BNBackgroundMinDim = 0.45;
static const CGFloat BNBackgroundMaxDim = 0.92;
static const CGFloat BNBackgroundDefaultDim = 0.72;

@interface BNBackgroundManager ()
@property (nonatomic, strong, nullable) UIImage *cachedActiveImage;
@property (nonatomic, assign) BNBackgroundMode cachedImageMode;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *bakedBackdropCache;
@property (nonatomic, strong) NSMutableSet<NSString *> *inFlightPrewarmKeys;
@property (nonatomic, assign) NSUInteger bakeGeneration;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *dockGlassCache;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, UIImage *> *thumbnailCache;
@property (nonatomic, assign) BOOL reduceTransparencyEnabled;
#if BN_AUTOMATION
@property (nonatomic, assign, readwrite) NSUInteger qaBackdropBakeCount;
@property (nonatomic, assign, readwrite) NSUInteger qaBackdropCacheHitCount;
#endif
@end

@implementation BNBackgroundManager

+ (instancetype)sharedManager {
    static BNBackgroundManager *manager;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [BNBackgroundManager new];
    });
    return manager;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _thumbnailCache = [NSMutableDictionary dictionary];
    _bakedBackdropCache = [NSMutableDictionary dictionaryWithCapacity:4];
    _inFlightPrewarmKeys = [NSMutableSet set];
    _dockGlassCache = [NSCache new];
    _dockGlassCache.countLimit = 8;
    _cachedImageMode = (BNBackgroundMode)-1;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *savedMode = [defaults stringForKey:BNBackgroundModeKey];
    NSString *envMode = BNAutomationValue(@"BN_BG_MODE");
    if (envMode.length) savedMode = envMode;
    if (savedMode.length) {
        _mode = [self modeFromKeyString:savedMode];
        if (_mode == BNBackgroundModeCustom && !self.hasCustomImage) {
            _mode = BNBackgroundModePresetMist;
        }
    } else {
        // First launch ships with the curated minimalist misty ridge preset enabled.
        _mode = BNBackgroundModePresetMist;
    }

    NSNumber *savedDim = [defaults objectForKey:BNBackgroundDimLevelKey];
    NSString *envDim = BNAutomationValue(@"BN_BG_DIM");
    CGFloat rawDim = envDim.length ? envDim.doubleValue : (savedDim ? savedDim.doubleValue : BNBackgroundDefaultDim);
    _dimLevel = MIN(BNBackgroundMaxDim, MAX(BNBackgroundMinDim, rawDim));

    NSNumber *savedBlur = [defaults objectForKey:BNBackgroundBlurEnabledKey];
    NSString *envBlur = BNAutomationValue(@"BN_BG_BLUR");
    _blurEnabled = envBlur.length ? [envBlur isEqualToString:@"1"] : (savedBlur ? savedBlur.boolValue : NO);
    _reduceTransparencyEnabled = UIAccessibilityIsReduceTransparencyEnabled();
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleMemoryWarning:)
                                                 name:UIApplicationDidReceiveMemoryWarningNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleReduceTransparencyChanged:)
                                                 name:UIAccessibilityReduceTransparencyStatusDidChangeNotification
                                               object:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)handleReduceTransparencyChanged:(NSNotification *)notification {
    (void)notification;
    self.reduceTransparencyEnabled = UIAccessibilityIsReduceTransparencyEnabled();
}

- (void)handleMemoryWarning:(NSNotification *)notification {
    (void)notification;
    void (^purge)(void) = ^{
        [self invalidateBakedCaches];
        [self.thumbnailCache removeAllObjects];
        self.cachedActiveImage = nil;
        self.cachedImageMode = (BNBackgroundMode)-1;
    };
    if ([NSThread isMainThread]) {
        purge();
    } else {
        dispatch_async(dispatch_get_main_queue(), purge);
    }
}

- (BNBackgroundMode)modeFromKeyString:(NSString *)raw {
    NSString *clean = [raw.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([clean isEqualToString:@"none"] || [clean isEqualToString:@"solid"] || [clean isEqualToString:@"off"]) {
        return BNBackgroundModeNone;
    }
    if ([clean isEqualToString:@"preset_arch"] || [clean isEqualToString:@"arch"]) {
        return BNBackgroundModePresetArch;
    }
    if ([clean isEqualToString:@"custom"]) {
        return BNBackgroundModeCustom;
    }
    return BNBackgroundModePresetMist;
}

- (NSString *)keyStringForMode:(BNBackgroundMode)mode {
    switch (mode) {
        case BNBackgroundModeNone: return @"none";
        case BNBackgroundModePresetArch: return @"preset_arch";
        case BNBackgroundModeCustom: return @"custom";
        case BNBackgroundModePresetMist:
        default: return @"preset_mist";
    }
}

- (NSString *)titleForMode:(BNBackgroundMode)mode {
    switch (mode) {
        case BNBackgroundModeNone: return @"纯色默认";
        case BNBackgroundModePresetArch: return @"静谧光影";
        case BNBackgroundModeCustom: return @"相册自选";
        case BNBackgroundModePresetMist:
        default: return @"云雾远山";
    }
}

- (NSString *)currentModeTitle {
    return [self titleForMode:self.mode];
}

- (BOOL)hasActiveBackground {
    return self.mode != BNBackgroundModeNone && [self activeImage] != nil;
}

- (NSString *)customImagePath {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [docs stringByAppendingPathComponent:BNCustomBackgroundFilename];
}

- (BOOL)hasCustomImage {
    NSString *path = [self customImagePath];
    return path.length && [[NSFileManager defaultManager] fileExistsAtPath:path];
}

- (nullable NSString *)bundledResourcePathForMode:(BNBackgroundMode)mode {
    NSString *name = nil;
    if (mode == BNBackgroundModePresetMist) name = @"bg_preset_mist";
    else if (mode == BNBackgroundModePresetArch) name = @"bg_preset_arch";
    if (!name.length) return nil;
    return [[NSBundle mainBundle] pathForResource:name ofType:@"jpg"];
}

- (nullable UIImage *)decodeImageAtPath:(NSString *)path maxPixelSize:(NSInteger)maxPixels {
    if (!path.length) return nil;
    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return [UIImage imageWithContentsOfFile:path];
    NSDictionary *options = @{
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(MAX(256, maxPixels)),
    };
    CGImageRef ref = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    if (!ref) {
        ref = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    }
    CFRelease(source);
    if (!ref) return nil;
    UIImage *image = [UIImage imageWithCGImage:ref scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(ref);
    return image;
}

- (nullable UIImage *)activeImage {
    if (self.mode == BNBackgroundModeNone) return nil;
    if (self.cachedImageMode == self.mode && self.cachedActiveImage) {
        return self.cachedActiveImage;
    }
    NSString *path = (self.mode == BNBackgroundModeCustom)
        ? [self customImagePath]
        : [self bundledResourcePathForMode:self.mode];
    UIImage *decoded = [self decodeImageAtPath:path maxPixelSize:2048];
    if (!decoded && self.mode == BNBackgroundModeCustom) {
        path = [self bundledResourcePathForMode:BNBackgroundModePresetMist];
        decoded = [self decodeImageAtPath:path maxPixelSize:2048];
    }
    self.cachedActiveImage = decoded;
    self.cachedImageMode = self.mode;
    return decoded;
}

- (nullable UIImage *)previewThumbnailForMode:(BNBackgroundMode)mode {
    if (mode == BNBackgroundModeNone) return nil;
    UIImage *cached = self.thumbnailCache[@(mode)];
    if (cached) return cached;
    NSString *path = (mode == BNBackgroundModeCustom)
        ? [self customImagePath]
        : [self bundledResourcePathForMode:mode];
    if (!path.length || ![[NSFileManager defaultManager] fileExistsAtPath:path]) return nil;
    UIImage *thumb = [self decodeImageAtPath:path maxPixelSize:320];
    if (thumb) self.thumbnailCache[@(mode)] = thumb;
    return thumb;
}

- (CGFloat)effectiveVeilAlphaForDark:(BOOL)dark {
    // Light surfaces need slightly stronger veil so monochrome imagery preserves crisp ink contrast.
    if (dark) return self.dimLevel;
    return MIN(0.94, self.dimLevel + 0.08);
}

- (void)invalidateBakedCaches {
    self.bakeGeneration += 1;
    [self.bakedBackdropCache removeAllObjects];
    [self.inFlightPrewarmKeys removeAllObjects];
    [self.dockGlassCache removeAllObjects];
}

#if BN_AUTOMATION
- (void)qaResetBackdropCounters {
    self.qaBackdropBakeCount = 0;
    self.qaBackdropCacheHitCount = 0;
}
#endif

static void BNApplyVImageBoxBlur(uint8_t *data, size_t width, size_t height, size_t bytesPerRow, CGFloat radiusPx) {
    if (!data || width < 4 || height < 4 || radiusPx <= 0.5) return;
    uint32_t kernel = (uint32_t)floor(radiusPx * 3.0 * sqrt(2.0 * M_PI) / 4.0 + 0.5);
    if ((kernel % 2u) == 0u) kernel += 1u;
    kernel = MAX(3u, MIN(99u, kernel));

    size_t bufferBytes = bytesPerRow * height;
    void *scratch = malloc(bufferBytes);
    if (!scratch) return;

    vImage_Buffer bufA = { data, (vImagePixelCount)height, (vImagePixelCount)width, bytesPerRow };
    vImage_Buffer bufB = { scratch, (vImagePixelCount)height, (vImagePixelCount)width, bytesPerRow };
    vImage_Error tempSize = vImageBoxConvolve_ARGB8888(&bufA, &bufB, NULL, 0, 0, kernel, kernel, NULL, kvImageEdgeExtend | kvImageGetTempBufferSize);
    void *temp = (tempSize > 0) ? malloc((size_t)tempSize) : NULL;

    vImageBoxConvolve_ARGB8888(&bufA, &bufB, temp, 0, 0, kernel, kernel, NULL, kvImageEdgeExtend);
    vImageBoxConvolve_ARGB8888(&bufB, &bufA, temp, 0, 0, kernel, kernel, NULL, kvImageEdgeExtend);
    vImageBoxConvolve_ARGB8888(&bufA, &bufB, temp, 0, 0, kernel, kernel, NULL, kvImageEdgeExtend);
    memcpy(data, scratch, bufferBytes);

    if (temp) free(temp);
    free(scratch);
}

static UIImage * _Nullable BNBakeOpaqueImage(UIImage *source,
                                           CGSize outSize,
                                           CGRect drawRect,
                                           BOOL applyBlur,
                                           CGFloat blurRadiusPx,
                                           UIColor *veilColor,
                                           CGFloat veilAlpha,
                                           UIColor * _Nullable glassTint) {
    if (!source || outSize.width < 1.0 || outSize.height < 1.0) return nil;
    size_t pxW = (size_t)ceil(outSize.width);
    size_t pxH = (size_t)ceil(outSize.height);
    size_t bytesPerRow = pxW * 4;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo bitmapInfo = kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little;
    CGContextRef ctx = CGBitmapContextCreate(NULL, pxW, pxH, 8, bytesPerRow, cs, bitmapInfo);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;

    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, 0.0, (CGFloat)pxH);
    CGContextScaleCTM(ctx, 1.0, -1.0);
    UIGraphicsPushContext(ctx);
    [source drawInRect:drawRect];
    UIGraphicsPopContext();
    CGContextRestoreGState(ctx);

    if (applyBlur) {
        uint8_t *raw = (uint8_t *)CGBitmapContextGetData(ctx);
        BNApplyVImageBoxBlur(raw, pxW, pxH, bytesPerRow, blurRadiusPx);
    }

    CGRect fullBounds = CGRectMake(0.0, 0.0, (CGFloat)pxW, (CGFloat)pxH);
    if (veilColor && veilAlpha > 0.0) {
        CGContextSetFillColorWithColor(ctx, [[veilColor colorWithAlphaComponent:veilAlpha] CGColor]);
        CGContextFillRect(ctx, fullBounds);
    }
    if (glassTint) {
        CGContextSetFillColorWithColor(ctx, [glassTint CGColor]);
        CGContextFillRect(ctx, fullBounds);
    }

    CGImageRef cgImg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!cgImg) return nil;
    UIImage *baked = [UIImage imageWithCGImage:cgImg scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(cgImg);
    return baked;
}

- (NSString *)bakedCacheKeyForMode:(BNBackgroundMode)mode dark:(BOOL)dark dimPct:(NSInteger)dimPct applyBlur:(BOOL)applyBlur {
    return [NSString stringWithFormat:@"%ld_%d_%ld_%d",
            (long)mode, dark ? 1 : 0, (long)dimPct, applyBlur ? 1 : 0];
}

- (void)prewarmBakedBackdropForDark:(BOOL)dark {
    if (self.mode == BNBackgroundModeNone) return;
    UIImage *source = [self activeImage];
    if (!source || source.size.width < 1.0 || source.size.height < 1.0) return;

    BOOL applyBlur = self.blurEnabled && !self.reduceTransparencyEnabled;
    NSInteger dimPct = (NSInteger)llround(self.dimLevel * 100.0);
    NSString *key = [self bakedCacheKeyForMode:self.mode dark:dark dimPct:dimPct applyBlur:applyBlur];
    if (self.bakedBackdropCache[key] || [self.inFlightPrewarmKeys containsObject:key]) {
        return;
    }

    [self.inFlightPrewarmKeys addObject:key];
    NSUInteger gen = self.bakeGeneration;
    CGSize outSize = applyBlur ? CGSizeMake(556.0, 417.0) : CGSizeMake(1112.0, 834.0);
    CGFloat fillScale = MAX(outSize.width / source.size.width, outSize.height / source.size.height);
    CGFloat drawW = source.size.width * fillScale;
    CGFloat drawH = source.size.height * fillScale;
    CGRect drawRect = CGRectMake((outSize.width - drawW) * 0.5, (outSize.height - drawH) * 0.5, drawW, drawH);

    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *veilColor = [theme color:BNColorRoleBackgroundVeil forDark:dark];
    CGFloat veilAlpha = [self effectiveVeilAlphaForDark:dark];

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        UIImage *baked = BNBakeOpaqueImage(source, outSize, drawRect, applyBlur, 12.0, veilColor, veilAlpha, nil);
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [self.inFlightPrewarmKeys removeObject:key];
            if (self.bakeGeneration != gen || !baked) return;
            if (!self.bakedBackdropCache[key]) {
                self.bakedBackdropCache[key] = baked;
            }
        });
    });
}

- (nullable UIImage *)bakedBackdropImageForDark:(BOOL)dark {
    if (self.mode == BNBackgroundModeNone) return nil;
    UIImage *source = [self activeImage];
    if (!source || source.size.width < 1.0 || source.size.height < 1.0) return nil;

    BOOL applyBlur = self.blurEnabled && !self.reduceTransparencyEnabled;
    NSInteger dimPct = (NSInteger)llround(self.dimLevel * 100.0);
    NSString *key = [self bakedCacheKeyForMode:self.mode dark:dark dimPct:dimPct applyBlur:applyBlur];
    UIImage *cached = self.bakedBackdropCache[key];
    if (cached) {
#if BN_AUTOMATION
        self.qaBackdropCacheHitCount += 1;
#endif
        [self prewarmBakedBackdropForDark:!dark];
        return cached;
    }

    CGSize outSize = applyBlur ? CGSizeMake(556.0, 417.0) : CGSizeMake(1112.0, 834.0);
    CGFloat fillScale = MAX(outSize.width / source.size.width, outSize.height / source.size.height);
    CGFloat drawW = source.size.width * fillScale;
    CGFloat drawH = source.size.height * fillScale;
    CGRect drawRect = CGRectMake((outSize.width - drawW) * 0.5, (outSize.height - drawH) * 0.5, drawW, drawH);

    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *veilColor = [theme color:BNColorRoleBackgroundVeil forDark:dark];
    CGFloat veilAlpha = [self effectiveVeilAlphaForDark:dark];
    UIImage *baked = BNBakeOpaqueImage(source, outSize, drawRect, applyBlur, 12.0, veilColor, veilAlpha, nil);
    if (baked) {
        self.bakedBackdropCache[key] = baked;
#if BN_AUTOMATION
        self.qaBackdropBakeCount += 1;
#endif
    }
    [self prewarmBakedBackdropForDark:!dark];
    return baked;
}

- (nullable UIImage *)frostedGlassImageForRect:(CGRect)dockFrame
                               inContainerSize:(CGSize)containerSize
                                          dark:(BOOL)dark {
    if (self.mode == BNBackgroundModeNone ||
        dockFrame.size.width < 1.0 || dockFrame.size.height < 1.0 ||
        containerSize.width < 1.0 || containerSize.height < 1.0) {
        return nil;
    }
    UIImage *source = [self activeImage];
    if (!source || source.size.width < 1.0 || source.size.height < 1.0) return nil;

    NSInteger dimPct = (NSInteger)llround(self.dimLevel * 100.0);
    NSString *key = [NSString stringWithFormat:@"%ld_%d_%ld_%.0f_%.0f_%.0f_%.0f_%.0f_%.0f",
                     (long)self.mode, dark ? 1 : 0, (long)dimPct,
                     round(dockFrame.origin.x), round(dockFrame.origin.y),
                     round(dockFrame.size.width), round(dockFrame.size.height),
                     round(containerSize.width), round(containerSize.height)];
    UIImage *cached = [self.dockGlassCache objectForKey:key];
    if (cached) return cached;

    CGSize outSize = CGSizeMake(MAX(16.0, ceil(dockFrame.size.width)), MAX(16.0, ceil(dockFrame.size.height)));
    CGFloat fillScale = MAX(containerSize.width / source.size.width, containerSize.height / source.size.height);
    CGFloat scaledW = source.size.width * fillScale;
    CGFloat scaledH = source.size.height * fillScale;
    CGFloat originX = (containerSize.width - scaledW) * 0.5;
    CGFloat originY = (containerSize.height - scaledH) * 0.5;
    CGRect drawRect = CGRectMake(originX - dockFrame.origin.x,
                                 originY - dockFrame.origin.y,
                                 scaledW,
                                 scaledH);

    BNTheme *theme = [BNTheme sharedTheme];
    UIColor *veilColor = [theme color:BNColorRoleBackgroundVeil];
    CGFloat veilAlpha = [self effectiveVeilAlphaForDark:dark];
    UIColor *glassTint = [theme color:BNColorRoleDockGlassTint];
    UIImage *frosted = BNBakeOpaqueImage(source, outSize, drawRect, YES, 20.0, veilColor, veilAlpha, glassTint);
    if (frosted) {
        [self.dockGlassCache setObject:frosted forKey:key];
    }
    return frosted;
}

- (void)setMode:(BNBackgroundMode)mode {
    if (mode == BNBackgroundModeCustom && !self.hasCustomImage) {
        return;
    }
    if (_mode == mode) return;
    _mode = mode;
    self.cachedActiveImage = nil;
    self.cachedImageMode = (BNBackgroundMode)-1;
    [self invalidateBakedCaches];
    [[NSUserDefaults standardUserDefaults] setObject:[self keyStringForMode:mode] forKey:BNBackgroundModeKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:BNBackgroundDidChangeNotification object:self];
    BNTrace(@"bg changed mode=%@ dim=%.2f blur=%d", [self keyStringForMode:mode], self.dimLevel, self.blurEnabled ? 1 : 0);
}

- (void)setDimLevel:(CGFloat)dimLevel {
    CGFloat clamped = MIN(BNBackgroundMaxDim, MAX(BNBackgroundMinDim, dimLevel));
    if (fabs(_dimLevel - clamped) < 0.005) return;
    _dimLevel = clamped;
    [self invalidateBakedCaches];
    [[NSUserDefaults standardUserDefaults] setDouble:clamped forKey:BNBackgroundDimLevelKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:BNBackgroundDidChangeNotification object:self];
}

- (void)setBlurEnabled:(BOOL)blurEnabled {
    if (_blurEnabled == blurEnabled) return;
    _blurEnabled = blurEnabled;
    [self invalidateBakedCaches];
    [[NSUserDefaults standardUserDefaults] setBool:blurEnabled forKey:BNBackgroundBlurEnabledKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:BNBackgroundDidChangeNotification object:self];
}

- (void)setCustomBackgroundImage:(UIImage *)image completion:(nullable void (^)(BOOL saved))completion {
    if (!image) {
        if (completion) completion(NO);
        return;
    }
    NSString *destPath = [self customImagePath];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        CGSize srcSize = image.size;
        CGFloat maxDim = MAX(srcSize.width, srcSize.height);
        CGFloat scale = (maxDim > 2048.0 && maxDim > 0.0) ? (2048.0 / maxDim) : 1.0;
        CGSize targetSize = CGSizeMake(MAX(1.0, floor(srcSize.width * scale)),
                                       MAX(1.0, floor(srcSize.height * scale)));
        UIGraphicsBeginImageContextWithOptions(targetSize, YES, 1.0);
        [image drawInRect:CGRectMake(0, 0, targetSize.width, targetSize.height)];
        UIImage *normalized = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        NSData *jpeg = normalized ? UIImageJPEGRepresentation(normalized, 0.84) : nil;
        BOOL ok = (jpeg.length > 0 && [jpeg writeToFile:destPath atomically:YES]);
        UIImage *decodedThumb = ok ? [self decodeImageAtPath:destPath maxPixelSize:320] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ok) {
                if (decodedThumb) {
                    self.thumbnailCache[@(BNBackgroundModeCustom)] = decodedThumb;
                } else {
                    [self.thumbnailCache removeObjectForKey:@(BNBackgroundModeCustom)];
                }
                self.cachedActiveImage = normalized;
                self.cachedImageMode = BNBackgroundModeCustom;
                self->_mode = BNBackgroundModeCustom;
                [self invalidateBakedCaches];
                [[NSUserDefaults standardUserDefaults] setObject:@"custom" forKey:BNBackgroundModeKey];
                [[NSNotificationCenter defaultCenter] postNotificationName:BNBackgroundDidChangeNotification object:self];
                BNTrace(@"bg custom_saved bytes=%lu", (unsigned long)jpeg.length);
            }
            if (completion) completion(ok);
        });
    });
}

- (void)resetToDefaultMinimalist {
    _dimLevel = BNBackgroundDefaultDim;
    _blurEnabled = NO;
    [[NSUserDefaults standardUserDefaults] setDouble:BNBackgroundDefaultDim forKey:BNBackgroundDimLevelKey];
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:BNBackgroundBlurEnabledKey];
    _mode = BNBackgroundModePresetMist;
    self.cachedActiveImage = nil;
    self.cachedImageMode = (BNBackgroundMode)-1;
    [self invalidateBakedCaches];
    [[NSUserDefaults standardUserDefaults] setObject:@"preset_mist" forKey:BNBackgroundModeKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:BNBackgroundDidChangeNotification object:self];
}

@end

#pragma mark - Backdrop View

@interface BNBackdropView ()
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) UIImageView *transitionImageView;
@property (nonatomic, assign) NSUInteger fadeToken;
@property (nonatomic, assign) BOOL hasAppliedAppearance;
@property (nonatomic, assign) BOOL appliedDark;
@property (nonatomic, assign) BNBackgroundMode appliedMode;
@property (nonatomic, assign) CGFloat appliedDimLevel;
@property (nonatomic, assign) BOOL appliedBlurEnabled;
@property (nonatomic, assign) NSUInteger appliedBakeGeneration;
@end

@implementation BNBackdropView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.userInteractionEnabled = NO;
    self.clipsToBounds = YES;
    self.opaque = YES;

    _imageView = [UIImageView new];
    _imageView.translatesAutoresizingMaskIntoConstraints = NO;
    _imageView.contentMode = UIViewContentModeScaleAspectFill;
    _imageView.clipsToBounds = YES;
    _imageView.opaque = YES;
    [self addSubview:_imageView];

    _transitionImageView = [UIImageView new];
    _transitionImageView.translatesAutoresizingMaskIntoConstraints = NO;
    _transitionImageView.contentMode = UIViewContentModeScaleAspectFill;
    _transitionImageView.clipsToBounds = YES;
    _transitionImageView.opaque = YES;
    _transitionImageView.userInteractionEnabled = NO;
    _transitionImageView.hidden = YES;
    [self addSubview:_transitionImageView];

    [NSLayoutConstraint activateConstraints:@[
        [_imageView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_imageView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_imageView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_imageView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],

        [_transitionImageView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_transitionImageView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_transitionImageView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_transitionImageView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refreshAppearance)
                                                 name:BNThemeDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refreshAppearance)
                                                 name:BNBackgroundDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refreshAppearance)
                                                 name:UIAccessibilityReduceTransparencyStatusDidChangeNotification
                                               object:nil];
    [self refreshAppearance];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)refreshAppearance {
    BNTheme *theme = [BNTheme sharedTheme];
    BNBackgroundManager *manager = [BNBackgroundManager sharedManager];
    if (self.hasAppliedAppearance &&
        self.appliedDark == theme.isDark &&
        self.appliedMode == manager.mode &&
        fabs(self.appliedDimLevel - manager.dimLevel) < 0.004 &&
        self.appliedBlurEnabled == manager.blurEnabled &&
        self.appliedBakeGeneration == manager.bakeGeneration &&
        (manager.mode == BNBackgroundModeNone || self.imageView.image != nil)) {
        return;
    }
    UIImage *baked = [manager bakedBackdropImageForDark:theme.isDark];
    if (self.hasAppliedAppearance &&
        self.appliedDark == theme.isDark &&
        self.appliedMode == manager.mode &&
        fabs(self.appliedDimLevel - manager.dimLevel) < 0.004 &&
        self.appliedBlurEnabled == manager.blurEnabled &&
        self.appliedBakeGeneration == manager.bakeGeneration &&
        self.imageView.image == baked &&
        self.imageView.hidden == (baked == nil)) {
        return;
    }
    UIImage *previousImage = (!self.imageView.hidden ? self.imageView.image : nil);
    UIColor *previousBg = self.backgroundColor;
    BOOL hadPreviousAppearance = self.hasAppliedAppearance;
    self.hasAppliedAppearance = YES;
    self.appliedDark = theme.isDark;
    self.appliedMode = manager.mode;
    self.appliedDimLevel = manager.dimLevel;
    self.appliedBlurEnabled = manager.blurEnabled;
    self.appliedBakeGeneration = manager.bakeGeneration;
    UIColor *targetBg = [theme color:BNColorRoleBackground];
    if (!baked) {
        self.imageView.image = nil;
        self.imageView.hidden = YES;
        self.backgroundColor = targetBg;
        if (hadPreviousAppearance && self.window != nil && ![theme reduceMotion] &&
            (previousImage != nil || (previousBg != nil && ![previousBg isEqual:targetBg]))) {
            NSUInteger token = ++self.fadeToken;
            [self.transitionImageView.layer removeAllAnimations];
            self.transitionImageView.image = previousImage;
            self.transitionImageView.backgroundColor = previousImage ? UIColor.clearColor : previousBg;
            self.transitionImageView.alpha = 1.0;
            self.transitionImageView.hidden = NO;
            __weak typeof(self) weakSelf = self;
            [UIView animateWithDuration:0.16
                                  delay:0
                                options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                             animations:^{
                weakSelf.transitionImageView.alpha = 0.0;
            } completion:^(BOOL finished) {
                (void)finished;
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || self.fadeToken != token) return;
                self.transitionImageView.hidden = YES;
                self.transitionImageView.image = nil;
                self.transitionImageView.backgroundColor = UIColor.clearColor;
            }];
        } else {
            self.fadeToken += 1;
            [self.transitionImageView.layer removeAllAnimations];
            self.transitionImageView.hidden = YES;
            self.transitionImageView.image = nil;
            self.transitionImageView.backgroundColor = UIColor.clearColor;
        }
        return;
    }
    self.backgroundColor = targetBg;
    if (previousImage && previousImage != baked && self.window != nil && ![BNTheme sharedTheme].reduceMotion) {
        NSUInteger token = ++self.fadeToken;
        [self.transitionImageView.layer removeAllAnimations];
        self.transitionImageView.backgroundColor = UIColor.clearColor;
        self.transitionImageView.image = previousImage;
        self.transitionImageView.alpha = 1.0;
        self.transitionImageView.hidden = NO;
        self.imageView.hidden = NO;
        self.imageView.image = baked;
        __weak typeof(self) weakSelf = self;
        [UIView animateWithDuration:0.18
                              delay:0
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            weakSelf.transitionImageView.alpha = 0.0;
        } completion:^(BOOL finished) {
            (void)finished;
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.fadeToken != token) return;
            self.transitionImageView.hidden = YES;
            self.transitionImageView.image = nil;
            self.transitionImageView.backgroundColor = UIColor.clearColor;
        }];
        return;
    }
    self.fadeToken += 1;
    [self.transitionImageView.layer removeAllAnimations];
    self.transitionImageView.hidden = YES;
    self.transitionImageView.image = nil;
    self.transitionImageView.backgroundColor = UIColor.clearColor;
    self.imageView.hidden = NO;
    if (self.imageView.image != baked) {
        self.imageView.image = baked;
    }
}

@end

BNBackdropView *BNAttachBackdropToView(UIView *view) {
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:[BNBackdropView class]]) {
            BNBackdropView *existing = (BNBackdropView *)sub;
            [view sendSubviewToBack:existing];
            [existing refreshAppearance];
            return existing;
        }
    }
    BNBackdropView *backdrop = [BNBackdropView new];
    [view insertSubview:backdrop atIndex:0];
    [NSLayoutConstraint activateConstraints:@[
        [backdrop.topAnchor constraintEqualToAnchor:view.topAnchor],
        [backdrop.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
    ]];
    return backdrop;
}

#pragma mark - Background Preset Tile

@interface BNBackgroundPresetTile : UIControl
@property (nonatomic, assign) BNBackgroundMode presetMode;
@property (nonatomic, strong) UIView *thumbContainer;
@property (nonatomic, strong) UIImageView *thumbImageView;
@property (nonatomic, strong) UIView *thumbOverlay;
@property (nonatomic, strong) UIImageView *placeholderIcon;
@property (nonatomic, strong) UIView *checkBadge;
@property (nonatomic, strong) UIImageView *checkIcon;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, assign) BOOL presetSelected;
- (instancetype)initWithMode:(BNBackgroundMode)mode title:(NSString *)title subtitle:(NSString *)subtitle;
- (void)applyTheme;
@end

@implementation BNBackgroundPresetTile

- (instancetype)initWithMode:(BNBackgroundMode)mode title:(NSString *)title subtitle:(NSString *)subtitle {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _presetMode = mode;

    _thumbContainer = [UIView new];
    _thumbContainer.translatesAutoresizingMaskIntoConstraints = NO;
    _thumbContainer.clipsToBounds = YES;
    _thumbContainer.userInteractionEnabled = NO;
    [self addSubview:_thumbContainer];

    _thumbImageView = [UIImageView new];
    _thumbImageView.translatesAutoresizingMaskIntoConstraints = NO;
    _thumbImageView.contentMode = UIViewContentModeScaleAspectFill;
    _thumbImageView.clipsToBounds = YES;
    [_thumbContainer addSubview:_thumbImageView];

    _thumbOverlay = [UIView new];
    _thumbOverlay.translatesAutoresizingMaskIntoConstraints = NO;
    [_thumbContainer addSubview:_thumbOverlay];

    _placeholderIcon = [UIImageView new];
    _placeholderIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _placeholderIcon.contentMode = UIViewContentModeScaleAspectFit;
    _placeholderIcon.hidden = YES;
    [_thumbContainer addSubview:_placeholderIcon];

    _checkBadge = [UIView new];
    _checkBadge.translatesAutoresizingMaskIntoConstraints = NO;
    _checkBadge.hidden = YES;
    _checkBadge.clipsToBounds = YES;
    [_thumbContainer addSubview:_checkBadge];

    _checkIcon = [UIImageView new];
    _checkIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _checkIcon.contentMode = UIViewContentModeScaleAspectFit;
    [_checkBadge addSubview:_checkIcon];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.text = title;
    _titleLabel.numberOfLines = 1;
    _titleLabel.userInteractionEnabled = NO;
    [self addSubview:_titleLabel];

    _subtitleLabel = [UILabel new];
    _subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _subtitleLabel.text = subtitle;
    _subtitleLabel.numberOfLines = 1;
    _subtitleLabel.userInteractionEnabled = NO;
    [self addSubview:_subtitleLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_thumbContainer.topAnchor constraintEqualToAnchor:self.topAnchor constant:8],
        [_thumbContainer.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:8],
        [_thumbContainer.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
        [_thumbContainer.heightAnchor constraintEqualToAnchor:_thumbContainer.widthAnchor multiplier:0.62],

        [_thumbImageView.topAnchor constraintEqualToAnchor:_thumbContainer.topAnchor],
        [_thumbImageView.leadingAnchor constraintEqualToAnchor:_thumbContainer.leadingAnchor],
        [_thumbImageView.trailingAnchor constraintEqualToAnchor:_thumbContainer.trailingAnchor],
        [_thumbImageView.bottomAnchor constraintEqualToAnchor:_thumbContainer.bottomAnchor],

        [_thumbOverlay.topAnchor constraintEqualToAnchor:_thumbContainer.topAnchor],
        [_thumbOverlay.leadingAnchor constraintEqualToAnchor:_thumbContainer.leadingAnchor],
        [_thumbOverlay.trailingAnchor constraintEqualToAnchor:_thumbContainer.trailingAnchor],
        [_thumbOverlay.bottomAnchor constraintEqualToAnchor:_thumbContainer.bottomAnchor],

        [_placeholderIcon.centerXAnchor constraintEqualToAnchor:_thumbContainer.centerXAnchor],
        [_placeholderIcon.centerYAnchor constraintEqualToAnchor:_thumbContainer.centerYAnchor],
        [_placeholderIcon.widthAnchor constraintEqualToConstant:26],
        [_placeholderIcon.heightAnchor constraintEqualToConstant:26],

        [_checkBadge.trailingAnchor constraintEqualToAnchor:_thumbContainer.trailingAnchor constant:-8],
        [_checkBadge.topAnchor constraintEqualToAnchor:_thumbContainer.topAnchor constant:8],
        [_checkBadge.widthAnchor constraintEqualToConstant:22],
        [_checkBadge.heightAnchor constraintEqualToConstant:22],
        [_checkIcon.centerXAnchor constraintEqualToAnchor:_checkBadge.centerXAnchor],
        [_checkIcon.centerYAnchor constraintEqualToAnchor:_checkBadge.centerYAnchor],
        [_checkIcon.widthAnchor constraintEqualToConstant:13],
        [_checkIcon.heightAnchor constraintEqualToConstant:13],

        [_titleLabel.topAnchor constraintEqualToAnchor:_thumbContainer.bottomAnchor constant:8],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-10],
        [_titleLabel.heightAnchor constraintEqualToConstant:20],

        [_subtitleLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:2],
        [_subtitleLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_subtitleLabel.trailingAnchor constraintEqualToAnchor:_titleLabel.trailingAnchor],
        [_subtitleLabel.heightAnchor constraintEqualToConstant:16],
        [_subtitleLabel.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-10],
    ]];

    [self applyTheme];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.checkBadge.layer.cornerRadius = CGRectGetHeight(self.checkBadge.bounds) / 2.0;
}

- (void)setPresetSelected:(BOOL)presetSelected {
    _presetSelected = presetSelected;
    [self applyTheme];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.72 : 1.0;
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    BNBackgroundManager *manager = [BNBackgroundManager sharedManager];
    BNStyleSurfaceCard(self, BNRadiusPanel);
    self.layer.borderWidth = self.presetSelected ? 2.0 : (1.0 / [UIScreen mainScreen].scale);
    self.layer.borderColor = [[theme color:(self.presetSelected ? BNColorRoleAccent : BNColorRoleCardBorder)] CGColor];

    self.thumbContainer.layer.cornerRadius = [theme radius:BNRadiusCover];
    self.thumbContainer.backgroundColor = [theme color:BNColorRoleBackground];

    UIImage *thumb = [manager previewThumbnailForMode:self.presetMode];
    if (self.presetMode == BNBackgroundModeNone) {
        self.thumbImageView.hidden = YES;
        self.thumbOverlay.hidden = YES;
        self.placeholderIcon.hidden = NO;
        self.placeholderIcon.image = [theme iconNamed:(theme.isDark ? @"moon" : @"sun") size:24 filled:NO];
        self.placeholderIcon.tintColor = [theme color:BNColorRoleTextSecondary];
    } else if (thumb) {
        self.thumbImageView.hidden = NO;
        self.thumbImageView.image = thumb;
        self.thumbOverlay.hidden = NO;
        self.thumbOverlay.backgroundColor = [theme color:BNColorRoleBackgroundVeil];
        self.thumbOverlay.alpha = 0.28;
        self.placeholderIcon.hidden = YES;
    } else {
        self.thumbImageView.hidden = YES;
        self.thumbOverlay.hidden = YES;
        self.placeholderIcon.hidden = NO;
        self.placeholderIcon.image = [theme iconNamed:@"photo" size:24 filled:NO];
        self.placeholderIcon.tintColor = [theme color:BNColorRoleTextSecondary];
    }

    self.checkBadge.hidden = !self.presetSelected;
    self.checkBadge.backgroundColor = [theme color:BNColorRoleAccent];
    self.checkIcon.image = [theme iconNamed:@"check" size:14 filled:NO];
    self.checkIcon.tintColor = [theme color:BNColorRoleOnAccent];

    self.titleLabel.font = [theme font:BNTextRoleButton];
    self.titleLabel.textColor = self.presetSelected ? [theme color:BNColorRoleAccentText] : [theme color:BNColorRoleTextPrimary];
    self.subtitleLabel.font = [theme font:BNTextRoleMicro];
    self.subtitleLabel.textColor = [theme color:BNColorRoleTextTertiary];
}

@end

#pragma mark - Background Settings Page

@interface BNBackgroundSettingsViewController () <UINavigationControllerDelegate, UIImagePickerControllerDelegate>
@property (nonatomic, strong) BNBackdropView *backdropView;
@property (nonatomic, strong) BNSubpageHeaderView *headerView;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIView *contentView;

@property (nonatomic, strong) UIView *previewCard;
@property (nonatomic, strong) BNBackdropView *previewBackdrop;
@property (nonatomic, strong) UIView *previewDockPill;
@property (nonatomic, strong) UIView *previewDockDot;
@property (nonatomic, strong) NSArray<UIView *> *previewVideoCards;
@property (nonatomic, strong) NSArray<UIView *> *previewVideoThumbs;
@property (nonatomic, strong) UILabel *previewCaption;

@property (nonatomic, strong) UILabel *presetsSectionLabel;
@property (nonatomic, strong) UIStackView *presetsRowStack;
@property (nonatomic, strong) NSMutableArray<BNBackgroundPresetTile *> *presetTiles;

@property (nonatomic, strong) UILabel *adjustSectionLabel;
@property (nonatomic, strong) UIView *adjustCard;
@property (nonatomic, strong) BNIconBadgeView *dimBadge;
@property (nonatomic, strong) UILabel *dimTitleLabel;
@property (nonatomic, strong) UILabel *dimValueLabel;
@property (nonatomic, strong) UISlider *dimSlider;
@property (nonatomic, strong) UIView *dimDivider;

@property (nonatomic, strong) BNIconBadgeView *blurBadge;
@property (nonatomic, strong) UILabel *blurTitleLabel;
@property (nonatomic, strong) UISwitch *blurSwitch;
@property (nonatomic, strong) UIView *blurDivider;

@property (nonatomic, strong) UIControl *pickPhotoRow;
@property (nonatomic, strong) BNIconBadgeView *pickPhotoBadge;
@property (nonatomic, strong) UILabel *pickPhotoTitle;
@property (nonatomic, strong) UIImageView *pickPhotoChevron;
@property (nonatomic, strong) UIView *pickDivider;

@property (nonatomic, strong) UIControl *resetRow;
@property (nonatomic, strong) BNIconBadgeView *resetBadge;
@property (nonatomic, strong) UILabel *resetTitle;

@property (nonatomic, strong) NSLayoutConstraint *headerLeading;
@property (nonatomic, strong) NSLayoutConstraint *headerTrailing;
@property (nonatomic, strong) NSLayoutConstraint *contentLeading;
@property (nonatomic, strong) NSLayoutConstraint *contentTrailing;
@property (nonatomic, strong) NSLayoutConstraint *contentFill;
@end

@implementation BNBackgroundSettingsViewController

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (!self) return nil;
    self.title = @"自定义背景";
    return self;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    BNTheme *theme = [BNTheme sharedTheme];
    self.view.backgroundColor = [theme color:BNColorRoleBackground];
    _backdropView = BNAttachBackdropToView(self.view);

    _headerView = [BNSubpageHeaderView new];
    _headerView.title = @"自定义背景";
    _headerView.detail = @"仅作用于浏览页面，不影响播放";
    __weak typeof(self) weakSelf = self;
    _headerView.backHandler = ^{
        [weakSelf.navigationController popViewControllerAnimated:YES];
    };
    [self.view addSubview:_headerView];

    _scrollView = [UIScrollView new];
    _scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _scrollView.alwaysBounceVertical = YES;
    _scrollView.backgroundColor = UIColor.clearColor;
    BNInstallHorizontalSwipeGuard(_scrollView);
    [self.view addSubview:_scrollView];

    _contentView = [UIView new];
    _contentView.translatesAutoresizingMaskIntoConstraints = NO;
    [_scrollView addSubview:_contentView];

    _headerLeading = [_headerView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:20];
    _headerTrailing = [_headerView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-20];
    _contentLeading = [_contentView.leadingAnchor constraintGreaterThanOrEqualToAnchor:_scrollView.leadingAnchor constant:20];
    _contentTrailing = [_contentView.trailingAnchor constraintLessThanOrEqualToAnchor:_scrollView.trailingAnchor constant:-20];
    _contentFill = [_contentView.widthAnchor constraintEqualToAnchor:_scrollView.widthAnchor constant:-40];
    _contentFill.priority = 750;

    [NSLayoutConstraint activateConstraints:@[
        [_headerView.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:8],
        _headerLeading,
        _headerTrailing,
        [_headerView.heightAnchor constraintEqualToConstant:58],

        [_scrollView.topAnchor constraintEqualToAnchor:_headerView.bottomAnchor constant:6],
        [_scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_contentView.topAnchor constraintEqualToAnchor:_scrollView.topAnchor],
        [_contentView.bottomAnchor constraintEqualToAnchor:_scrollView.bottomAnchor],
        [_contentView.centerXAnchor constraintEqualToAnchor:_scrollView.centerXAnchor],
        _contentLeading,
        _contentTrailing,
        [_contentView.widthAnchor constraintLessThanOrEqualToConstant:960],
        _contentFill,
    ]];

    [self buildPreviewSection];
    [self buildPresetsSection];
    [self buildAdjustSection];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(backgroundOrThemeChanged:)
                                                 name:BNThemeDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(backgroundOrThemeChanged:)
                                                 name:BNBackgroundDidChangeNotification
                                               object:nil];

    [self applyTheme];
    [self syncFromManagerAnimated:NO];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = CGRectGetWidth(self.view.bounds);
    CGFloat side = (w < 420.0) ? 12.0 : 20.0;
    if (fabs(self.headerLeading.constant - side) > 0.5) {
        self.headerLeading.constant = side;
        self.headerTrailing.constant = -side;
        self.contentLeading.constant = side;
        self.contentTrailing.constant = -side;
        self.contentFill.constant = -(side * 2.0);
    }
    BOOL verticalTiles = (w < 680.0);
    UILayoutConstraintAxis targetAxis = verticalTiles ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    if (self.presetsRowStack.axis != targetAxis) {
        self.presetsRowStack.axis = targetAxis;
    }
    self.previewDockDot.layer.cornerRadius = CGRectGetHeight(self.previewDockDot.bounds) / 2.0;
}

- (void)buildPreviewSection {
    _previewCard = [UIView new];
    _previewCard.translatesAutoresizingMaskIntoConstraints = NO;
    _previewCard.clipsToBounds = YES;
    [_contentView addSubview:_previewCard];

    _previewBackdrop = [BNBackdropView new];
    [_previewCard addSubview:_previewBackdrop];

    _previewDockPill = [UIView new];
    _previewDockPill.translatesAutoresizingMaskIntoConstraints = NO;
    _previewDockPill.clipsToBounds = YES;
    [_previewCard addSubview:_previewDockPill];

    _previewDockDot = [UIView new];
    _previewDockDot.translatesAutoresizingMaskIntoConstraints = NO;
    [_previewDockPill addSubview:_previewDockDot];

    UIStackView *miniGrid = [UIStackView new];
    miniGrid.translatesAutoresizingMaskIntoConstraints = NO;
    miniGrid.axis = UILayoutConstraintAxisHorizontal;
    miniGrid.distribution = UIStackViewDistributionFillEqually;
    miniGrid.spacing = 12;
    [_previewCard addSubview:miniGrid];

    NSMutableArray *cards = [NSMutableArray array];
    NSMutableArray *thumbs = [NSMutableArray array];
    for (NSInteger i = 0; i < 3; i++) {
        UIView *mini = [UIView new];
        mini.translatesAutoresizingMaskIntoConstraints = NO;
        mini.clipsToBounds = YES;
        UIView *thumb = [UIView new];
        thumb.translatesAutoresizingMaskIntoConstraints = NO;
        [mini addSubview:thumb];
        [NSLayoutConstraint activateConstraints:@[
            [thumb.topAnchor constraintEqualToAnchor:mini.topAnchor],
            [thumb.leadingAnchor constraintEqualToAnchor:mini.leadingAnchor],
            [thumb.trailingAnchor constraintEqualToAnchor:mini.trailingAnchor],
            [thumb.heightAnchor constraintEqualToAnchor:thumb.widthAnchor multiplier:9.0 / 16.0],
        ]];
        [miniGrid addArrangedSubview:mini];
        [cards addObject:mini];
        [thumbs addObject:thumb];
    }
    _previewVideoCards = cards.copy;
    _previewVideoThumbs = thumbs.copy;

    _previewCaption = [UILabel new];
    _previewCaption.translatesAutoresizingMaskIntoConstraints = NO;
    _previewCaption.text = @"浏览效果预览 · 主体画布与高斯模糊导航";
    [_previewCard addSubview:_previewCaption];

    [NSLayoutConstraint activateConstraints:@[
        [_previewCard.topAnchor constraintEqualToAnchor:_contentView.topAnchor constant:6],
        [_previewCard.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor],
        [_previewCard.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor],
        [_previewCard.heightAnchor constraintEqualToConstant:176],

        [_previewBackdrop.topAnchor constraintEqualToAnchor:_previewCard.topAnchor],
        [_previewBackdrop.leadingAnchor constraintEqualToAnchor:_previewCard.leadingAnchor],
        [_previewBackdrop.trailingAnchor constraintEqualToAnchor:_previewCard.trailingAnchor],
        [_previewBackdrop.bottomAnchor constraintEqualToAnchor:_previewCard.bottomAnchor],

        [_previewDockPill.leadingAnchor constraintEqualToAnchor:_previewCard.leadingAnchor constant:16],
        [_previewDockPill.centerYAnchor constraintEqualToAnchor:_previewCard.centerYAnchor],
        [_previewDockPill.widthAnchor constraintEqualToConstant:28],
        [_previewDockPill.heightAnchor constraintEqualToConstant:124],

        [_previewDockDot.topAnchor constraintEqualToAnchor:_previewDockPill.topAnchor constant:18],
        [_previewDockDot.centerXAnchor constraintEqualToAnchor:_previewDockPill.centerXAnchor],
        [_previewDockDot.widthAnchor constraintEqualToConstant:14],
        [_previewDockDot.heightAnchor constraintEqualToConstant:14],

        [miniGrid.leadingAnchor constraintEqualToAnchor:_previewDockPill.trailingAnchor constant:16],
        [miniGrid.trailingAnchor constraintEqualToAnchor:_previewCard.trailingAnchor constant:-18],
        [miniGrid.topAnchor constraintEqualToAnchor:_previewCard.topAnchor constant:24],
        [miniGrid.heightAnchor constraintEqualToConstant:106],

        [_previewCaption.leadingAnchor constraintEqualToAnchor:miniGrid.leadingAnchor],
        [_previewCaption.bottomAnchor constraintEqualToAnchor:_previewCard.bottomAnchor constant:-12],
    ]];
}

- (void)buildPresetsSection {
    _presetsSectionLabel = [UILabel new];
    _presetsSectionLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _presetsSectionLabel.text = @"背景风格";
    [_contentView addSubview:_presetsSectionLabel];

    _presetsRowStack = [UIStackView new];
    _presetsRowStack.translatesAutoresizingMaskIntoConstraints = NO;
    _presetsRowStack.axis = UILayoutConstraintAxisHorizontal;
    _presetsRowStack.distribution = UIStackViewDistributionFillEqually;
    _presetsRowStack.spacing = 12;
    [_contentView addSubview:_presetsRowStack];

    _presetTiles = [NSMutableArray array];
    NSArray<NSDictionary *> *specs = @[
        @{@"mode": @(BNBackgroundModePresetMist), @"title": @"云雾远山", @"sub": @"极简水墨 · 推荐"},
        @{@"mode": @(BNBackgroundModePresetArch), @"title": @"静谧光影", @"sub": @"建筑素影 · 高级灰"},
        @{@"mode": @(BNBackgroundModeNone), @"title": @"纯色默认", @"sub": @"纯净无背景图"},
        @{@"mode": @(BNBackgroundModeCustom), @"title": @"相册自选", @"sub": @"导入 iPad 照片"},
    ];
    for (NSDictionary *spec in specs) {
        BNBackgroundMode mode = (BNBackgroundMode)[spec[@"mode"] integerValue];
        BNBackgroundPresetTile *tile = [[BNBackgroundPresetTile alloc] initWithMode:mode
                                                                              title:spec[@"title"]
                                                                           subtitle:spec[@"sub"]];
        tile.tag = (NSInteger)mode;
        [tile addTarget:self action:@selector(presetTileTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_presetsRowStack addArrangedSubview:tile];
        [_presetTiles addObject:tile];
    }

    [NSLayoutConstraint activateConstraints:@[
        [_presetsSectionLabel.topAnchor constraintEqualToAnchor:_previewCard.bottomAnchor constant:20],
        [_presetsSectionLabel.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor constant:2],

        [_presetsRowStack.topAnchor constraintEqualToAnchor:_presetsSectionLabel.bottomAnchor constant:10],
        [_presetsRowStack.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor],
        [_presetsRowStack.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor],
    ]];
}

- (void)buildAdjustSection {
    _adjustSectionLabel = [UILabel new];
    _adjustSectionLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _adjustSectionLabel.text = @"细节与操作";
    [_contentView addSubview:_adjustSectionLabel];

    _adjustCard = [UIView new];
    _adjustCard.translatesAutoresizingMaskIntoConstraints = NO;
    _adjustCard.clipsToBounds = YES;
    [_contentView addSubview:_adjustCard];

    _dimBadge = [[BNIconBadgeView alloc] initWithIcon:@"sun" iconSize:18 badgeSide:32];
    [_adjustCard addSubview:_dimBadge];

    _dimTitleLabel = [UILabel new];
    _dimTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _dimTitleLabel.text = @"护眼遮罩浓度";
    [_adjustCard addSubview:_dimTitleLabel];

    _dimValueLabel = [UILabel new];
    _dimValueLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _dimValueLabel.textAlignment = NSTextAlignmentRight;
    [_adjustCard addSubview:_dimValueLabel];

    _dimSlider = [UISlider new];
    _dimSlider.translatesAutoresizingMaskIntoConstraints = NO;
    _dimSlider.minimumValue = (float)BNBackgroundMinDim;
    _dimSlider.maximumValue = (float)BNBackgroundMaxDim;
    [_dimSlider addTarget:self action:@selector(dimSliderChanged:) forControlEvents:UIControlEventValueChanged];
    [_adjustCard addSubview:_dimSlider];

    _dimDivider = [UIView new];
    _dimDivider.translatesAutoresizingMaskIntoConstraints = NO;
    [_adjustCard addSubview:_dimDivider];

    _blurBadge = [[BNIconBadgeView alloc] initWithIcon:@"eye" iconSize:18 badgeSide:32];
    [_adjustCard addSubview:_blurBadge];

    _blurTitleLabel = [UILabel new];
    _blurTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _blurTitleLabel.text = @"背景柔和虚化";
    [_adjustCard addSubview:_blurTitleLabel];

    _blurSwitch = [UISwitch new];
    _blurSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    [_blurSwitch addTarget:self action:@selector(blurSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    [_adjustCard addSubview:_blurSwitch];

    _blurDivider = [UIView new];
    _blurDivider.translatesAutoresizingMaskIntoConstraints = NO;
    [_adjustCard addSubview:_blurDivider];

    _pickPhotoRow = [UIControl new];
    _pickPhotoRow.translatesAutoresizingMaskIntoConstraints = NO;
    [_pickPhotoRow addTarget:self action:@selector(pickPhotoTapped:) forControlEvents:UIControlEventTouchUpInside];
    [_adjustCard addSubview:_pickPhotoRow];

    _pickPhotoBadge = [[BNIconBadgeView alloc] initWithIcon:@"photo" iconSize:18 badgeSide:32];
    [_pickPhotoRow addSubview:_pickPhotoBadge];

    _pickPhotoTitle = [UILabel new];
    _pickPhotoTitle.translatesAutoresizingMaskIntoConstraints = NO;
    _pickPhotoTitle.text = @"从相册选择自定义背景图片";
    _pickPhotoTitle.userInteractionEnabled = NO;
    [_pickPhotoRow addSubview:_pickPhotoTitle];

    _pickPhotoChevron = [UIImageView new];
    _pickPhotoChevron.translatesAutoresizingMaskIntoConstraints = NO;
    _pickPhotoChevron.contentMode = UIViewContentModeScaleAspectFit;
    [_pickPhotoRow addSubview:_pickPhotoChevron];

    _pickDivider = [UIView new];
    _pickDivider.translatesAutoresizingMaskIntoConstraints = NO;
    [_adjustCard addSubview:_pickDivider];

    _resetRow = [UIControl new];
    _resetRow.translatesAutoresizingMaskIntoConstraints = NO;
    [_resetRow addTarget:self action:@selector(resetTapped) forControlEvents:UIControlEventTouchUpInside];
    [_adjustCard addSubview:_resetRow];

    _resetBadge = [[BNIconBadgeView alloc] initWithIcon:@"refresh" iconSize:18 badgeSide:32];
    [_resetRow addSubview:_resetBadge];

    _resetTitle = [UILabel new];
    _resetTitle.translatesAutoresizingMaskIntoConstraints = NO;
    _resetTitle.text = @"恢复默认极简推荐效果";
    _resetTitle.userInteractionEnabled = NO;
    [_resetRow addSubview:_resetTitle];

    CGFloat hairline = 1.0 / [UIScreen mainScreen].scale;
    [NSLayoutConstraint activateConstraints:@[
        [_adjustSectionLabel.topAnchor constraintEqualToAnchor:_presetsRowStack.bottomAnchor constant:20],
        [_adjustSectionLabel.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor constant:2],

        [_adjustCard.topAnchor constraintEqualToAnchor:_adjustSectionLabel.bottomAnchor constant:10],
        [_adjustCard.leadingAnchor constraintEqualToAnchor:_contentView.leadingAnchor],
        [_adjustCard.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor],
        [_adjustCard.bottomAnchor constraintEqualToAnchor:_contentView.bottomAnchor constant:-32],

        [_dimBadge.leadingAnchor constraintEqualToAnchor:_adjustCard.leadingAnchor constant:18],
        [_dimBadge.topAnchor constraintEqualToAnchor:_adjustCard.topAnchor constant:14],
        [_dimTitleLabel.leadingAnchor constraintEqualToAnchor:_dimBadge.trailingAnchor constant:14],
        [_dimTitleLabel.centerYAnchor constraintEqualToAnchor:_dimBadge.centerYAnchor],
        [_dimValueLabel.trailingAnchor constraintEqualToAnchor:_adjustCard.trailingAnchor constant:-18],
        [_dimValueLabel.centerYAnchor constraintEqualToAnchor:_dimBadge.centerYAnchor],
        [_dimSlider.leadingAnchor constraintEqualToAnchor:_dimTitleLabel.leadingAnchor],
        [_dimSlider.trailingAnchor constraintEqualToAnchor:_adjustCard.trailingAnchor constant:-18],
        [_dimSlider.topAnchor constraintEqualToAnchor:_dimBadge.bottomAnchor constant:8],
        [_dimDivider.leadingAnchor constraintEqualToAnchor:_dimTitleLabel.leadingAnchor],
        [_dimDivider.trailingAnchor constraintEqualToAnchor:_adjustCard.trailingAnchor],
        [_dimDivider.topAnchor constraintEqualToAnchor:_dimSlider.bottomAnchor constant:12],
        [_dimDivider.heightAnchor constraintEqualToConstant:hairline],

        [_blurBadge.leadingAnchor constraintEqualToAnchor:_adjustCard.leadingAnchor constant:18],
        [_blurBadge.topAnchor constraintEqualToAnchor:_dimDivider.bottomAnchor constant:12],
        [_blurTitleLabel.leadingAnchor constraintEqualToAnchor:_blurBadge.trailingAnchor constant:14],
        [_blurTitleLabel.centerYAnchor constraintEqualToAnchor:_blurBadge.centerYAnchor],
        [_blurSwitch.trailingAnchor constraintEqualToAnchor:_adjustCard.trailingAnchor constant:-18],
        [_blurSwitch.centerYAnchor constraintEqualToAnchor:_blurBadge.centerYAnchor],
        [_blurDivider.leadingAnchor constraintEqualToAnchor:_blurTitleLabel.leadingAnchor],
        [_blurDivider.trailingAnchor constraintEqualToAnchor:_adjustCard.trailingAnchor],
        [_blurDivider.topAnchor constraintEqualToAnchor:_blurBadge.bottomAnchor constant:12],
        [_blurDivider.heightAnchor constraintEqualToConstant:hairline],

        [_pickPhotoRow.topAnchor constraintEqualToAnchor:_blurDivider.bottomAnchor],
        [_pickPhotoRow.leadingAnchor constraintEqualToAnchor:_adjustCard.leadingAnchor],
        [_pickPhotoRow.trailingAnchor constraintEqualToAnchor:_adjustCard.trailingAnchor],
        [_pickPhotoRow.heightAnchor constraintEqualToConstant:54],
        [_pickPhotoBadge.leadingAnchor constraintEqualToAnchor:_pickPhotoRow.leadingAnchor constant:18],
        [_pickPhotoBadge.centerYAnchor constraintEqualToAnchor:_pickPhotoRow.centerYAnchor],
        [_pickPhotoTitle.leadingAnchor constraintEqualToAnchor:_pickPhotoBadge.trailingAnchor constant:14],
        [_pickPhotoTitle.centerYAnchor constraintEqualToAnchor:_pickPhotoRow.centerYAnchor],
        [_pickPhotoChevron.trailingAnchor constraintEqualToAnchor:_pickPhotoRow.trailingAnchor constant:-18],
        [_pickPhotoChevron.centerYAnchor constraintEqualToAnchor:_pickPhotoRow.centerYAnchor],
        [_pickPhotoChevron.widthAnchor constraintEqualToConstant:14],
        [_pickPhotoChevron.heightAnchor constraintEqualToConstant:14],

        [_pickDivider.leadingAnchor constraintEqualToAnchor:_pickPhotoTitle.leadingAnchor],
        [_pickDivider.trailingAnchor constraintEqualToAnchor:_adjustCard.trailingAnchor],
        [_pickDivider.topAnchor constraintEqualToAnchor:_pickPhotoRow.bottomAnchor],
        [_pickDivider.heightAnchor constraintEqualToConstant:hairline],

        [_resetRow.topAnchor constraintEqualToAnchor:_pickDivider.bottomAnchor],
        [_resetRow.leadingAnchor constraintEqualToAnchor:_adjustCard.leadingAnchor],
        [_resetRow.trailingAnchor constraintEqualToAnchor:_adjustCard.trailingAnchor],
        [_resetRow.heightAnchor constraintEqualToConstant:54],
        [_resetRow.bottomAnchor constraintEqualToAnchor:_adjustCard.bottomAnchor],
        [_resetBadge.leadingAnchor constraintEqualToAnchor:_resetRow.leadingAnchor constant:18],
        [_resetBadge.centerYAnchor constraintEqualToAnchor:_resetRow.centerYAnchor],
        [_resetTitle.leadingAnchor constraintEqualToAnchor:_resetBadge.trailingAnchor constant:14],
        [_resetTitle.centerYAnchor constraintEqualToAnchor:_resetRow.centerYAnchor],
    ]];
}

#pragma mark - Actions

- (void)presetTileTapped:(BNBackgroundPresetTile *)tile {
    BNBackgroundManager *manager = [BNBackgroundManager sharedManager];
    BNBackgroundMode target = (BNBackgroundMode)tile.tag;
    if (target == BNBackgroundModeCustom && !manager.hasCustomImage) {
        [self presentPhotoPickerFromSourceView:tile];
        return;
    }
    manager.mode = target;
    [self syncFromManagerAnimated:YES];
}

- (void)dimSliderChanged:(UISlider *)slider {
    NSInteger nextPct = (NSInteger)llround(slider.value * 100.0);
    self.dimValueLabel.text = [NSString stringWithFormat:@"%ld%%", (long)nextPct];
    NSInteger curPct = (NSInteger)llround([BNBackgroundManager sharedManager].dimLevel * 100.0);
    if (nextPct != curPct) {
        [BNBackgroundManager sharedManager].dimLevel = (CGFloat)nextPct / 100.0;
    }
}

- (void)blurSwitchChanged:(UISwitch *)sender {
    [BNBackgroundManager sharedManager].blurEnabled = sender.isOn;
}

- (void)pickPhotoTapped:(UIControl *)sender {
    [self presentPhotoPickerFromSourceView:sender];
}

- (void)resetTapped {
    [[BNBackgroundManager sharedManager] resetToDefaultMinimalist];
    [self syncFromManagerAnimated:YES];
    BNShowToastInView(self.view, @"已恢复默认云雾极简背景", NO);
}

- (void)presentPhotoPickerFromSourceView:(UIView *)sourceView {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) {
        BNShowToastInView(self.view, @"当前设备无法访问系统相册", YES);
        return;
    }
    UIImagePickerController *picker = [UIImagePickerController new];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.allowsEditing = NO;
    picker.delegate = self;
    picker.modalPresentationStyle = UIModalPresentationPopover;
    UIPopoverPresentationController *popover = picker.popoverPresentationController;
    if (popover) {
        UIView *anchor = sourceView ?: self.view;
        popover.sourceView = anchor;
        popover.sourceRect = anchor.bounds;
        popover.permittedArrowDirections = UIPopoverArrowDirectionAny;
    }
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<NSString *,id> *)info {
    UIImage *selected = info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!selected) {
        BNShowToastInView(self.view, @"未读取到所选图片", YES);
        return;
    }
    __weak typeof(self) weakSelf = self;
    [[BNBackgroundManager sharedManager] setCustomBackgroundImage:selected completion:^(BOOL saved) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (saved) {
            [self syncFromManagerAnimated:YES];
            BNShowToastInView(self.view, @"已应用自定义背景", NO);
        } else {
            BNShowToastInView(self.view, @"保存自定义背景失败", YES);
        }
    }];
}

#pragma mark - Theme & Sync

- (void)backgroundOrThemeChanged:(NSNotification *)note {
    [self applyTheme];
    [self syncFromManagerAnimated:NO];
}

- (void)updateDimValueText {
    NSInteger pct = (NSInteger)llround([BNBackgroundManager sharedManager].dimLevel * 100.0);
    self.dimValueLabel.text = [NSString stringWithFormat:@"%ld%%", (long)pct];
}

- (void)syncFromManagerAnimated:(BOOL)animated {
    BNBackgroundManager *manager = [BNBackgroundManager sharedManager];
    self.dimSlider.value = (float)manager.dimLevel;
    [self.blurSwitch setOn:manager.blurEnabled animated:animated];
    [self updateDimValueText];
    for (BNBackgroundPresetTile *tile in self.presetTiles) {
        tile.presetSelected = (tile.presetMode == manager.mode);
    }
    [self.backdropView refreshAppearance];
    [self.previewBackdrop refreshAppearance];
}

- (void)applyTheme {
    BNTheme *theme = [BNTheme sharedTheme];
    self.view.backgroundColor = [theme color:BNColorRoleBackground];
    [self.backdropView refreshAppearance];
    [self.headerView applyTheme];
    [self.previewBackdrop refreshAppearance];

    BNStyleSurfaceCard(self.previewCard, BNRadiusPanel);
    self.previewDockPill.backgroundColor = [theme color:BNColorRoleDockGlassTint];
    self.previewDockPill.layer.cornerRadius = [theme radius:BNRadiusSurface];
    self.previewDockPill.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    self.previewDockPill.layer.borderColor = [[theme color:BNColorRoleDockGlassBorder] CGColor];
    self.previewDockDot.backgroundColor = [theme color:BNColorRoleAccent];
    for (UIView *mini in self.previewVideoCards) {
        BNStyleSurfaceCard(mini, BNRadiusControl);
    }
    for (UIView *thumb in self.previewVideoThumbs) {
        thumb.backgroundColor = [theme color:BNColorRoleSkeleton];
    }
    self.previewCaption.font = [theme font:BNTextRoleMicro];
    self.previewCaption.textColor = [theme color:BNColorRoleTextSecondary];

    self.presetsSectionLabel.font = [theme font:BNTextRoleSectionTitle];
    self.presetsSectionLabel.textColor = [theme color:BNColorRoleTextPrimary];
    for (BNBackgroundPresetTile *tile in self.presetTiles) {
        [tile applyTheme];
    }

    self.adjustSectionLabel.font = [theme font:BNTextRoleSectionTitle];
    self.adjustSectionLabel.textColor = [theme color:BNColorRoleTextPrimary];
    BNStyleSurfaceCard(self.adjustCard, BNRadiusPanel);

    [self.dimBadge applyTheme];
    self.dimTitleLabel.font = [theme font:BNTextRoleBody];
    self.dimTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.dimValueLabel.font = [theme monospacedFont:BNTextRoleMeta];
    self.dimValueLabel.textColor = [theme color:BNColorRoleTextSecondary];
    self.dimSlider.minimumTrackTintColor = [theme color:BNColorRoleAccent];
    self.dimSlider.maximumTrackTintColor = [theme color:BNColorRoleControlFill];
    self.dimDivider.backgroundColor = [theme color:BNColorRoleSeparator];

    [self.blurBadge applyTheme];
    self.blurTitleLabel.font = [theme font:BNTextRoleBody];
    self.blurTitleLabel.textColor = [theme color:BNColorRoleTextPrimary];
    self.blurSwitch.onTintColor = [theme color:BNColorRoleAccent];
    self.blurSwitch.tintColor = [theme color:BNColorRoleControlFill];
    self.blurDivider.backgroundColor = [theme color:BNColorRoleSeparator];

    [self.pickPhotoBadge applyTheme];
    self.pickPhotoTitle.font = [theme font:BNTextRoleBody];
    self.pickPhotoTitle.textColor = [theme color:BNColorRoleTextPrimary];
    self.pickPhotoChevron.image = [theme iconNamed:@"chevron-right" size:16 filled:NO];
    self.pickPhotoChevron.tintColor = [theme color:BNColorRoleTextTertiary];
    self.pickDivider.backgroundColor = [theme color:BNColorRoleSeparator];

    [self.resetBadge applyTheme];
    self.resetTitle.font = [theme font:BNTextRoleBody];
    self.resetTitle.textColor = [theme color:BNColorRoleAccentText];
}

@end
