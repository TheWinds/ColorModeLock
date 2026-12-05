#import "DisplayColorBridge.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

// Private QuartzCore interfaces verified on Apple Silicon macOS
@interface CADisplayMode : NSObject
@property (nonatomic, readonly) NSUInteger width;
@property (nonatomic, readonly) NSUInteger height;
@property (nonatomic, readonly) double refreshRate;
@property (nonatomic, readonly) NSUInteger bitDepth;
@property (nonatomic, readonly) NSString *colorMode;
@property (nonatomic, readonly) BOOL colorModeIsYCbCr;
@property (nonatomic, readonly) NSString *colorGamut;
@property (nonatomic, readonly) NSString *hdrMode;
@end

@interface CADisplayProperties : NSObject
@property (nonatomic, retain) CADisplayMode *currentMode;
@end

@interface CADisplay : NSObject
+ (NSArray<CADisplay *> *)displays;
+ (void)updateDisplays;
@property (nonatomic, readonly) uint32_t displayId;
@property (nonatomic, readonly, nullable) NSString *name;
@property (nonatomic, readonly, nullable) NSString *productName;
@property (nonatomic, readonly, nullable) NSString *uniqueId;
@property (nonatomic, readonly, nullable) NSString *transportType;
@property (nonatomic, readonly) BOOL isExternal;
@property (nonatomic, readonly) BOOL isSupported;
@property (nonatomic, readonly, nullable) CADisplayMode *currentMode;
@property (nonatomic, readonly, nullable) CADisplayMode *preferredMode;
@property (nonatomic, readonly, nullable) NSArray<CADisplayMode *> *availableModes;
- (BOOL)setDisplayProperties:(CADisplayProperties *)props;
- (void)update;
@end

@implementation CMLColorModeInfo
@end

@implementation CMLDisplayInfo
@end

static NSString *CMLStableUniqueIdForDisplay(CADisplay *display) {
    if (display.uniqueId.length > 0) {
        return display.uniqueId;
    }
    if (display.productName.length > 0) {
        return [NSString stringWithFormat:@"product:%@", display.productName];
    }
    if (display.name.length > 0) {
        return [NSString stringWithFormat:@"name:%@-%u", display.name, display.displayId];
    }
    return [NSString stringWithFormat:@"display:%u", display.displayId];
}

static NSString *CMLDisplayNameForDisplay(CADisplay *display) {
    if (display.productName.length > 0) {
        return display.productName;
    }
    if (display.name.length > 0) {
        return display.name;
    }
    return [NSString stringWithFormat:@"Display %u", display.displayId];
}

static BOOL CMLModesMatchColor(CADisplayMode *a, CADisplayMode *b) {
    if (!a || !b) return NO;
    return a.bitDepth == b.bitDepth &&
           [a.colorMode isEqualToString:b.colorMode] &&
           [a.hdrMode isEqualToString:b.hdrMode];
}

static BOOL CMLModesEqual(CADisplayMode *a, CADisplayMode *b) {
    if (!a || !b) return NO;
    return a.width == b.width &&
           a.height == b.height &&
           fabs(a.refreshRate - b.refreshRate) < 0.05 &&
           CMLModesMatchColor(a, b);
}

static CMLColorModeInfo *CMLBuildModeInfo(CADisplayMode *m,
                                          CADisplayMode * _Nullable currentMode,
                                          CADisplayMode * _Nullable preferredMode) {
    CMLColorModeInfo *info = [[CMLColorModeInfo alloc] init];
    info.width = (NSInteger)m.width;
    info.height = (NSInteger)m.height;
    info.refreshRate = m.refreshRate;
    info.bitDepth = (NSInteger)m.bitDepth;
    info.colorMode = m.colorMode ?: @"auto";
    info.hdrMode = m.hdrMode ?: @"SDR";
    info.colorGamut = m.colorGamut ?: @"";
    info.isYCbCr = m.colorModeIsYCbCr;
    info.isCurrent = CMLModesEqual(m, currentMode);
    info.isPreferred = CMLModesEqual(m, preferredMode);
    return info;
}

static NSString *CMLColorKey(CADisplayMode *m) {
    return [NSString stringWithFormat:@"%lu|%@|%@",
            (unsigned long)m.bitDepth,
            m.colorMode ?: @"",
            m.hdrMode ?: @""];
}

@implementation CMLDisplayBridge

+ (NSArray<CMLDisplayInfo *> *)activeDisplays {
    Class displayClass = NSClassFromString(@"CADisplay");
    if (!displayClass) {
        return @[];
    }
    if ([displayClass respondsToSelector:@selector(updateDisplays)]) {
        [displayClass updateDisplays];
    }

    NSArray<CADisplay *> *displays = [displayClass displays];
    NSMutableArray<CMLDisplayInfo *> *result = [NSMutableArray array];

    for (CADisplay *d in displays) {
        [d update];
        CADisplayMode *cur = d.currentMode;
        NSArray<CADisplayMode *> *allModes = d.availableModes;
        if (!cur || cur.width == 0 || cur.height == 0 || allModes.count == 0) {
            continue;
        }

        CADisplayMode *pref = d.preferredMode;

        CMLDisplayInfo *info = [[CMLDisplayInfo alloc] init];
        info.displayId = d.displayId;
        info.uniqueId = CMLStableUniqueIdForDisplay(d);
        info.name = CMLDisplayNameForDisplay(d);
        info.transportType = d.transportType ?: @"";
        info.isExternal = d.isExternal;
        info.currentMode = CMLBuildModeInfo(cur, cur, pref);

        NSMutableArray<CMLColorModeInfo *> *sameResModes = [NSMutableArray array];
        NSMutableSet<NSString *> *seenAtCurrentHz = [NSMutableSet set];
        NSMutableSet<NSString *> *seenAtOtherHz = [NSMutableSet set];

        for (CADisplayMode *m in allModes) {
            if (m.width != cur.width || m.height != cur.height) {
                continue;
            }
            NSString *key = CMLColorKey(m);
            if (fabs(m.refreshRate - cur.refreshRate) < 0.05) {
                if (![seenAtCurrentHz containsObject:key]) {
                    [seenAtCurrentHz addObject:key];
                    [sameResModes addObject:CMLBuildModeInfo(m, cur, pref)];
                }
            } else {
                [seenAtOtherHz addObject:key];
            }
        }

        // Count extra color modes available at other refresh rates (same resolution)
        [seenAtOtherHz minusSet:seenAtCurrentHz];
        info.extraColorModeCountAtOtherRefreshRates = (NSInteger)seenAtOtherHz.count;
        info.currentResolutionModes = sameResModes;

        [result addObject:info];
    }

    return result;
}

+ (BOOL)applyColorMode:(NSString *)colorMode
              bitDepth:(NSInteger)bitDepth
               hdrMode:(nullable NSString *)hdrMode
     toDisplayUniqueId:(NSString *)uniqueId
         alreadyActive:(nullable BOOL *)alreadyActive
                 error:(NSError * _Nullable * _Nullable)error {
    if (alreadyActive) {
        *alreadyActive = NO;
    }

    Class displayClass = NSClassFromString(@"CADisplay");
    Class propsClass = NSClassFromString(@"CADisplayProperties");
    if (!displayClass || !propsClass) {
        if (error) {
            *error = [NSError errorWithDomain:@"ColorModeLock"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"QuartzCore CADisplay API 不可用"}];
        }
        return NO;
    }

    if ([displayClass respondsToSelector:@selector(updateDisplays)]) {
        [displayClass updateDisplays];
    }

    CADisplay *targetDisplay = nil;
    for (CADisplay *d in [displayClass displays]) {
        [d update];
        CADisplayMode *cur = d.currentMode;
        if (!cur || cur.width == 0 || cur.height == 0 || d.availableModes.count == 0) {
            continue;
        }
        if ([CMLStableUniqueIdForDisplay(d) isEqualToString:uniqueId]) {
            targetDisplay = d;
            break;
        }
    }

    if (!targetDisplay) {
        if (error) {
            *error = [NSError errorWithDomain:@"ColorModeLock"
                                         code:2
                                     userInfo:@{NSLocalizedDescriptionKey: @"未找到对应的在线显示器"}];
        }
        return NO;
    }

    CADisplayMode *cur = targetDisplay.currentMode;
    BOOL hdrMatches = (hdrMode == nil || hdrMode.length == 0 || [cur.hdrMode isEqualToString:hdrMode]);
    if ((NSInteger)cur.bitDepth == bitDepth &&
        [cur.colorMode isEqualToString:colorMode] &&
        hdrMatches) {
        if (alreadyActive) {
            *alreadyActive = YES;
        }
        return YES;
    }

    // Find matching mode preserving current width, height, and refreshRate
    CADisplayMode *bestMatch = nil;
    double bestHzDiff = 1e9;
    for (CADisplayMode *m in targetDisplay.availableModes) {
        if (m.width != cur.width || m.height != cur.height) {
            continue;
        }
        if ((NSInteger)m.bitDepth != bitDepth) {
            continue;
        }
        if (![m.colorMode isEqualToString:colorMode]) {
            continue;
        }
        if (hdrMode.length > 0 && ![m.hdrMode isEqualToString:hdrMode]) {
            continue;
        }
        double hzDiff = fabs(m.refreshRate - cur.refreshRate);
        if (hzDiff < 0.5 && hzDiff < bestHzDiff) {
            bestHzDiff = hzDiff;
            bestMatch = m;
        }
    }

    if (!bestMatch) {
        if (error) {
            NSString *msg = [NSString stringWithFormat:@"当前分辨率 (%lux%lu @ %.2fHz) 不支持 %ld 位 %@",
                             (unsigned long)cur.width, (unsigned long)cur.height, cur.refreshRate,
                             (long)bitDepth, colorMode];
            *error = [NSError errorWithDomain:@"ColorModeLock"
                                         code:3
                                     userInfo:@{NSLocalizedDescriptionKey: msg}];
        }
        return NO;
    }

    CADisplayProperties *props = [[propsClass alloc] init];
    props.currentMode = bestMatch;
    BOOL ok = [targetDisplay setDisplayProperties:props];
    if (!ok) {
        if (error) {
            *error = [NSError errorWithDomain:@"ColorModeLock"
                                         code:4
                                     userInfo:@{NSLocalizedDescriptionKey: @"系统拒绝切换色彩模式"}];
        }
        return NO;
    }

    [targetDisplay update];
    return YES;
}

@end
