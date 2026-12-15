#import "GPRDecoderBridge.h"
#include <stdlib.h>

#if __has_include("gpr.h") && __has_include("gpr_buffer.h")
#define VELOX_HAS_GPR_SDK 1
#include "gpr.h"
#include "gpr_buffer.h"
#else
#define VELOX_HAS_GPR_SDK 0
#endif

static NSError *VeloxGPRError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"com.velox.gpr"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@implementation GPRDecoderBridge

+ (BOOL)isNativeGPRSupported {
#if VELOX_HAS_GPR_SDK
    return YES;
#else
    return NO;
#endif
}

+ (BOOL)convertGPRAtPath:(NSString *)gprPath
               toDNGAtPath:(NSString *)dngPath
                     error:(NSError * _Nullable * _Nullable)error {
#if VELOX_HAS_GPR_SDK
    const char *inPath = [gprPath fileSystemRepresentation];
    const char *outPath = [dngPath fileSystemRepresentation];

    if (inPath == NULL || outPath == NULL) {
        if (error) {
            *error = VeloxGPRError(1001, @"Ungültiger Dateipfad für die GPR-Konvertierung.");
        }
        return NO;
    }

    gpr_allocator allocator;
    allocator.Alloc = malloc;
    allocator.Free = free;

    gpr_parameters params;
    gpr_parameters_set_defaults(&params);

    gpr_buffer inputBuffer = { NULL, 0 };
    gpr_buffer outputBuffer = { NULL, 0 };

    if (read_from_file(&inputBuffer, inPath, allocator.Alloc, allocator.Free) != 0 || inputBuffer.buffer == NULL) {
        gpr_parameters_destroy(&params, allocator.Free);
        if (error) {
            *error = VeloxGPRError(1002, @"GPR-Datei konnte nicht gelesen werden.");
        }
        return NO;
    }

    bool metadataParsed = gpr_parse_metadata(&allocator, &inputBuffer, &params);
    if (!metadataParsed) {
        allocator.Free(inputBuffer.buffer);
        gpr_parameters_destroy(&params, allocator.Free);
        if (error) {
            *error = VeloxGPRError(1003, @"GPR-Metadaten konnten nicht geparst werden.");
        }
        return NO;
    }

    bool converted = gpr_convert_gpr_to_dng(&allocator, &params, &inputBuffer, &outputBuffer);
    if (!converted || outputBuffer.buffer == NULL || outputBuffer.size == 0) {
        allocator.Free(inputBuffer.buffer);
        if (outputBuffer.buffer != NULL) {
            allocator.Free(outputBuffer.buffer);
        }
        gpr_parameters_destroy(&params, allocator.Free);
        if (error) {
            *error = VeloxGPRError(1004, @"GPR-zu-DNG-Konvertierung fehlgeschlagen.");
        }
        return NO;
    }

    int writeResult = write_to_file(&outputBuffer, outPath);

    allocator.Free(inputBuffer.buffer);
    allocator.Free(outputBuffer.buffer);
    gpr_parameters_destroy(&params, allocator.Free);

    if (writeResult != 0) {
        if (error) {
            *error = VeloxGPRError(1005, @"Konvertierte DNG-Datei konnte nicht in den Cache geschrieben werden.");
        }
        return NO;
    }

    return YES;
#else
    (void)gprPath;
    (void)dngPath;
    if (error) {
        *error = VeloxGPRError(1000, @"GPR SDK ist in diesem Build nicht eingebunden. Führe scripts/build_gpr_ios.sh aus.");
    }
    return NO;
#endif
}

@end
