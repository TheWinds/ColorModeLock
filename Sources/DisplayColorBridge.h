#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface CMLColorModeInfo : NSObject
@property (nonatomic, assign) NSInteger width;
@property (nonatomic, assign) NSInteger height;
@property (nonatomic, assign) double refreshRate;
@property (nonatomic, assign) NSInteger bitDepth;
@property (nonatomic, copy) NSString *colorMode;
@property (nonatomic, copy) NSString *hdrMode;
@property (nonatomic, copy) NSString *colorGamut;
@property (nonatomic, assign) BOOL isYCbCr;
@property (nonatomic, assign) BOOL isCurrent;
@property (nonatomic, assign) BOOL isPreferred;
@end

@interface CMLDisplayInfo : NSObject
@property (nonatomic, assign) uint32_t displayId;
@property (nonatomic, copy) NSString *uniqueId;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *transportType;
@property (nonatomic, assign) BOOL isExternal;
@property (nonatomic, strong, nullable) CMLColorModeInfo *currentMode;
@property (nonatomic, copy) NSArray<CMLColorModeInfo *> *currentResolutionModes;
@property (nonatomic, assign) NSInteger extraColorModeCountAtOtherRefreshRates;
@end

@interface CMLDisplayBridge : NSObject

+ (NSArray<CMLDisplayInfo *> *)activeDisplays;

+ (BOOL)applyColorMode:(NSString *)colorMode
              bitDepth:(NSInteger)bitDepth
               hdrMode:(nullable NSString *)hdrMode
     toDisplayUniqueId:(NSString *)uniqueId
         alreadyActive:(nullable BOOL *)alreadyActive
                 error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
