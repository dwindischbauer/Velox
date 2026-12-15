import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Metal
import UIKit

struct HistogramData: Equatable {
    let red: [Float]
    let green: [Float]
    let blue: [Float]

    static let empty = HistogramData(
        red: Array(repeating: 0, count: 64),
        green: Array(repeating: 0, count: 64),
        blue: Array(repeating: 0, count: 64)
    )
}

enum ImagePipelineError: LocalizedError {
    case loadFailed(String)
    case renderFailed

    var errorDescription: String? {
        switch self {
        case .loadFailed(let msg):
            return "Bild konnte nicht geladen werden (\(msg))."
        case .renderFailed:
            return "Bildverarbeitung fehlgeschlagen."
        }
    }
}

struct LoadedSourceImage: @unchecked Sendable {
    let ciImage: CIImage
    let temporaryConvertedDNGURL: URL?
    let isRAW: Bool
    let originalPixelSize: CGSize
}

final class ImageProcessingPipeline {
    static let shared = ImageProcessingPipeline()

    let ciContext: CIContext

    private let tonalKernel: CIColorKernel?
    private let hslKernel: CIColorKernel?
    private let colorGradeKernel: CIColorKernel?
    private let grainKernel: CIColorKernel?
    private let lutBlendKernel: CIColorKernel?

    private init() {
        let options: [CIContextOption: Any] = [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
            .cacheIntermediates: true
        ]
        if let device = MTLCreateSystemDefaultDevice() {
            self.ciContext = CIContext(mtlDevice: device, options: options)
        } else {
            self.ciContext = CIContext(options: options)
        }

        if let url = Bundle.main.url(forResource: "default", withExtension: "metallib"),
           let data = try? Data(contentsOf: url) {
            self.tonalKernel = try? CIColorKernel(functionName: "darkroom_tonal_shaping", fromMetalLibraryData: data)
            self.hslKernel = try? CIColorKernel(functionName: "darkroom_hsl_mixer", fromMetalLibraryData: data)
            self.colorGradeKernel = try? CIColorKernel(functionName: "darkroom_color_grade", fromMetalLibraryData: data)
            self.grainKernel = try? CIColorKernel(functionName: "darkroom_film_grain", fromMetalLibraryData: data)
            self.lutBlendKernel = try? CIColorKernel(functionName: "darkroom_lut_blend", fromMetalLibraryData: data)
        } else {
            self.tonalKernel = nil
            self.hslKernel = nil
            self.colorGradeKernel = nil
            self.grainKernel = nil
            self.lutBlendKernel = nil
        }
    }

    @MainActor
    func loadSourceImage(
        from url: URL,
        draftMode: Bool,
        tempCache: TempCacheManager
    ) throws -> LoadedSourceImage {
        let dngURL = url.pathExtension.lowercased() == "gpr"
            ? tempCache.makeTempURL(filename: "\(url.deletingPathExtension().lastPathComponent).dng")
            : nil
        let loaded = try loadSourceImage(from: url, dngOutputURL: dngURL, draftMode: draftMode)
        tempCache.refreshCacheSize()
        return loaded
    }

    func loadSourceImage(
        from url: URL,
        dngOutputURL: URL?,
        draftMode: Bool
    ) throws -> LoadedSourceImage {
        let ext = url.pathExtension.lowercased()
        var workingURL = url
        var tempDNG: URL? = nil
        var isRAW = false

        if ext == "gpr" {
            guard let dngURL = dngOutputURL else {
                throw ImagePipelineError.loadFailed("Kein DNG-Zielpfad angegeben")
            }
            isRAW = true
            try GPRDecoderBridge.convertGPR(atPath: url.path, toDNGAtPath: dngURL.path)
            workingURL = dngURL
            tempDNG = dngURL
        } else if ext == "dng" {
            isRAW = true
        }

        if isRAW {
            guard let rawFilter = CIRAWFilter(imageURL: workingURL) else {
                throw ImagePipelineError.loadFailed("CIRAWFilter konnte Datei nicht öffnen")
            }
            rawFilter.isDraftModeEnabled = draftMode
            guard let output = rawFilter.outputImage else {
                throw ImagePipelineError.loadFailed("Keine RAW-Bilddaten erhalten")
            }
            return LoadedSourceImage(
                ciImage: output,
                temporaryConvertedDNGURL: tempDNG,
                isRAW: true,
                originalPixelSize: output.extent.size
            )
        } else {
            guard let image = CIImage(contentsOf: workingURL, options: [.applyOrientationProperty: true]) else {
                throw ImagePipelineError.loadFailed("Format wird nicht unterstützt")
            }
            return LoadedSourceImage(
                ciImage: image,
                temporaryConvertedDNGURL: nil,
                isRAW: false,
                originalPixelSize: image.extent.size
            )
        }
    }

    func render(
        source: CIImage,
        parameters: EditParameters,
        luts: [CubeLUTAsset],
        includeCrop: Bool = true
    ) -> CIImage {
        var image = source

        // 1. Optional Base Log LUT (e.g. GP-Log2 -> Rec.709)
        if let baseID = parameters.baseLUTID,
           let baseAsset = luts.first(where: { $0.id == baseID }),
           let parsed = LUTTextureCache.shared.parsedLUT(for: baseAsset) {
            image = applyCubeLUT(parsed, to: image, intensity: 1.0)
        }

        // 2. White Balance (Temperature & Tint)
        if abs(parameters.temperature - 6500) > 1 || abs(parameters.tint) > 0.5 {
            let filter = CIFilter.temperatureAndTint()
            filter.inputImage = image
            filter.neutral = CIVector(x: 6500, y: 0)
            filter.targetNeutral = CIVector(x: parameters.temperature, y: parameters.tint * 1.5)
            if let out = filter.outputImage { image = out }
        }

        // 3. Exposure
        if abs(parameters.exposure) > 0.005 {
            let filter = CIFilter.exposureAdjust()
            filter.inputImage = image
            filter.ev = Float(parameters.exposure)
            if let out = filter.outputImage { image = out }
        }

        // 4. Highlights & Shadows
        if abs(parameters.highlights) > 0.5 || abs(parameters.shadows) > 0.5 {
            let filter = CIFilter.highlightShadowAdjust()
            filter.inputImage = image
            // CoreImage highlightAmount: 1.0 is default, lower pulls highlights down
            let highlightAmount: Double = 1.0 + parameters.highlights / 100.0
            filter.highlightAmount = Float(min(max(highlightAmount, 0), 1))
            // CoreImage shadowAmount: 0 is neutral, positive lifts shadows
            filter.shadowAmount = Float(parameters.shadows / 100.0)
            if let out = filter.outputImage { image = out }
        }

        // 5. Whites, Blacks & Dehaze (Metal Kernel)
        if let tonalKernel,
           (abs(parameters.whites) > 0.5 || abs(parameters.blacks) > 0.5 || abs(parameters.dehaze) > 0.5) {
            if let out = tonalKernel.apply(
                extent: image.extent,
                arguments: [
                    image,
                    Float(parameters.whites / 100.0),
                    Float(parameters.blacks / 100.0),
                    Float(parameters.dehaze / 100.0)
                ]
            ) {
                image = out
            }
        }

        // 6. Contrast
        if abs(parameters.contrast) > 0.5 {
            let filter = CIFilter.colorControls()
            filter.inputImage = image
            filter.contrast = Float(1.0 + (parameters.contrast / 100.0) * 0.45)
            if let out = filter.outputImage { image = out }
        }

        // 7. 5-Point Tone Curve
        if !parameters.isToneCurveNeutral, parameters.toneCurve.count >= 5 {
            let filter = CIFilter.toneCurve()
            filter.inputImage = image
            let pts = parameters.toneCurve.sorted { $0.x < $1.x }
            filter.point0 = CGPoint(x: pts[0].x, y: pts[0].y)
            filter.point1 = CGPoint(x: pts[1].x, y: pts[1].y)
            filter.point2 = CGPoint(x: pts[2].x, y: pts[2].y)
            filter.point3 = CGPoint(x: pts[3].x, y: pts[3].y)
            filter.point4 = CGPoint(x: pts[4].x, y: pts[4].y)
            if let out = filter.outputImage { image = out }
        }

        // 8. Vibrance & Saturation
        if abs(parameters.vibrance) > 0.5 {
            let filter = CIFilter.vibrance()
            filter.inputImage = image
            filter.amount = Float(parameters.vibrance / 100.0)
            if let out = filter.outputImage { image = out }
        }

        if abs(parameters.saturation) > 0.5 {
            let filter = CIFilter.colorControls()
            filter.inputImage = image
            filter.saturation = Float(max(0.0, 1.0 + parameters.saturation / 100.0))
            if let out = filter.outputImage { image = out }
        }

        // 9. 8-Band HSL Mixer (Metal Kernel)
        if !parameters.hsl.isZero, let hslKernel {
            let h = parameters.hsl
            let h0_3 = percentVector(h.red.hue, h.orange.hue, h.yellow.hue, h.green.hue)
            let h4_7 = percentVector(h.aqua.hue, h.blue.hue, h.purple.hue, h.magenta.hue)
            let s0_3 = percentVector(h.red.saturation, h.orange.saturation, h.yellow.saturation, h.green.saturation)
            let s4_7 = percentVector(h.aqua.saturation, h.blue.saturation, h.purple.saturation, h.magenta.saturation)
            let l0_3 = percentVector(h.red.luminance, h.orange.luminance, h.yellow.luminance, h.green.luminance)
            let l4_7 = percentVector(h.aqua.luminance, h.blue.luminance, h.purple.luminance, h.magenta.luminance)

            if let out = hslKernel.apply(
                extent: image.extent,
                arguments: [image, h0_3, h4_7, s0_3, s4_7, l0_3, l4_7]
            ) {
                image = out
            }
        }

        // 10. Color Grading (Metal Kernel)
        if !parameters.colorGrading.isZero, let colorGradeKernel {
            let g = parameters.colorGrading
            let shadowRGB = hsbToRGB(hueDegrees: g.shadowHue)
            let hiRGB = hsbToRGB(hueDegrees: g.highlightHue)
            let shadowVec = CIVector(x: shadowRGB.r, y: shadowRGB.g, z: shadowRGB.b, w: g.shadowSaturation / 100.0)
            let hiVec = CIVector(x: hiRGB.r, y: hiRGB.g, z: hiRGB.b, w: g.highlightSaturation / 100.0)

            if let out = colorGradeKernel.apply(
                extent: image.extent,
                arguments: [image, shadowVec, hiVec, Float(g.balance / 100.0)]
            ) {
                image = out
            }
        }

        // 11. Clarity (unsharp luminance micro-contrast) & Sharpness
        if abs(parameters.clarity) > 0.5 {
            let filter = CIFilter.unsharpMask()
            filter.inputImage = image
            filter.radius = 22.0
            filter.intensity = Float((parameters.clarity / 100.0) * 0.65)
            if let out = filter.outputImage {
                image = out.cropped(to: image.extent)
            }
        }

        if parameters.sharpness > 0.5 {
            let filter = CIFilter.sharpenLuminance()
            filter.inputImage = image
            filter.sharpness = Float((parameters.sharpness / 100.0) * 0.9)
            filter.radius = 1.6
            if let out = filter.outputImage {
                image = out.cropped(to: image.extent)
            }
        }

        // 12. Creative 3D LUT + Blend
        if let creativeID = parameters.creativeLUTID,
           parameters.lutIntensity > 0.01,
           let creativeAsset = luts.first(where: { $0.id == creativeID }),
           let parsed = LUTTextureCache.shared.parsedLUT(for: creativeAsset) {
            image = applyCubeLUT(parsed, to: image, intensity: parameters.lutIntensity)
        }

        // 13. Vignette
        if abs(parameters.vignette) > 0.5 {
            let filter = CIFilter.vignette()
            filter.inputImage = image
            filter.intensity = Float((-parameters.vignette / 100.0) * 1.4)
            filter.radius = 1.35
            if let out = filter.outputImage { image = out }
        }

        // 14. Organic Film Grain (Metal Kernel)
        if parameters.grainAmount > 0.5, let grainKernel {
            let pixelSize = max(1.0, Float(parameters.grainSize) / 28.0)
            if let out = grainKernel.apply(
                extent: image.extent,
                arguments: [
                    image,
                    Float(parameters.grainAmount / 100.0),
                    pixelSize
                ]
            ) {
                image = out
            }
        }

        // 15. Straighten & Aspect Crop
        if includeCrop {
            image = applyCropAndStraighten(to: image, parameters: parameters)
        }

        return image
    }

    func applyCubeLUT(_ parsed: ParsedCubeLUT, to image: CIImage, intensity: Double) -> CIImage {
        let filter = CIFilter.colorCubeWithColorSpace()
        filter.inputImage = image
        filter.cubeDimension = Float(parsed.dimension)
        filter.cubeData = parsed.cubeData
        filter.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)

        guard let graded = filter.outputImage else { return image }
        if intensity >= 0.995 {
            return graded
        }
        if let lutBlendKernel,
           let blended = lutBlendKernel.apply(
               extent: image.extent,
               arguments: [image, graded, Float(intensity)]
           ) {
            return blended
        }
        return graded
    }

    func renderCGImage(_ image: CIImage, maxDimension: CGFloat? = nil) -> CGImage? {
        var target = image
        if let maxDimension {
            let extent = image.extent
            let maxSide = max(extent.width, extent.height)
            if maxSide > maxDimension && maxSide > 0 {
                let scale = maxDimension / maxSide
                target = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
        }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        return ciContext.createCGImage(target, from: target.extent, format: .RGBA8, colorSpace: srgb)
    }

    func computeHistogram(for image: CIImage) -> HistogramData {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return .empty }

        let filter = CIFilter.areaHistogram()
        filter.inputImage = image
        filter.extent = extent
        filter.count = 64
        filter.scale = 1.0

        guard let histImage = filter.outputImage else { return .empty }

        var bitmap = [UInt8](repeating: 0, count: 64 * 4)
        ciContext.render(
            histImage,
            toBitmap: &bitmap,
            rowBytes: 64 * 4,
            bounds: CGRect(x: 0, y: 0, width: 64, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        )

        var r = [Float](repeating: 0, count: 64)
        var g = [Float](repeating: 0, count: 64)
        var b = [Float](repeating: 0, count: 64)

        var maxVal: Float = 1
        for i in 0..<64 {
            let rv = Float(bitmap[i * 4])
            let gv = Float(bitmap[i * 4 + 1])
            let bv = Float(bitmap[i * 4 + 2])
            r[i] = rv
            g[i] = gv
            b[i] = bv
            maxVal = max(maxVal, rv, gv, bv)
        }

        for i in 0..<64 {
            r[i] /= maxVal
            g[i] /= maxVal
            b[i] /= maxVal
        }

        return HistogramData(red: r, green: g, blue: b)
    }

    private func applyCropAndStraighten(to image: CIImage, parameters: EditParameters) -> CIImage {
        var result = image
        let originalExtent = result.extent

        if abs(parameters.straightenDegrees) > 0.05 {
            let radians = CGFloat(parameters.straightenDegrees * .pi / 180.0)
            let cx = originalExtent.midX
            let cy = originalExtent.midY
            var transform = CGAffineTransform(translationX: cx, y: cy)
            transform = transform.rotated(by: radians)
            let absCos = abs(cos(radians))
            let absSin = abs(sin(radians))
            let w = originalExtent.width
            let h = originalExtent.height
            let scaleX: CGFloat = (w * absCos + h * absSin) / max(w, 1)
            let scaleY: CGFloat = (w * absSin + h * absCos) / max(h, 1)
            let scale = max(scaleX, scaleY)
            transform = transform.scaledBy(x: scale, y: scale)
            transform = transform.translatedBy(x: -cx, y: -cy)
            result = result.transformed(by: transform).cropped(to: originalExtent)
        }

        if let targetRatio = parameters.aspectRatio.numericRatio {
            let extent = result.extent
            let currentRatio = extent.width / max(extent.height, 1)
            var cropRect = extent
            if currentRatio > targetRatio {
                let newWidth = extent.height * targetRatio
                cropRect = CGRect(
                    x: extent.midX - newWidth / 2,
                    y: extent.minY,
                    width: newWidth,
                    height: extent.height
                )
            } else {
                let newHeight = extent.width / targetRatio
                cropRect = CGRect(
                    x: extent.minX,
                    y: extent.midY - newHeight / 2,
                    width: extent.width,
                    height: newHeight
                )
            }
            result = result.cropped(to: cropRect)
        }

        return result
    }

    private func percentVector(_ x: Double, _ y: Double, _ z: Double, _ w: Double) -> CIVector {
        CIVector(x: CGFloat(x / 100), y: CGFloat(y / 100), z: CGFloat(z / 100), w: CGFloat(w / 100))
    }

    private func hsbToRGB(hueDegrees: Double) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        let color = UIColor(hue: CGFloat(hueDegrees / 360.0), saturation: 1.0, brightness: 1.0, alpha: 1.0)
        var r: CGFloat = 1
        var g: CGFloat = 1
        var b: CGFloat = 1
        var a: CGFloat = 1
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b)
    }
}
