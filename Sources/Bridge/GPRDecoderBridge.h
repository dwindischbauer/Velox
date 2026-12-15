#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GPRDecoderBridge : NSObject

+ (BOOL)isNativeGPRSupported;

+ (BOOL)convertGPRAtPath:(NSString *)gprPath
               toDNGAtPath:(NSString *)dngPath
                     error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
