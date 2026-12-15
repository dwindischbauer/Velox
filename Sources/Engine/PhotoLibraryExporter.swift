import CoreImage
import Foundation
import ImageIO
import Photos

enum ExportImageFormat: String, CaseIterable, Identifiable {
    case jpeg = "JPG"
    case heic = "HEIC"

    var id: String { rawValue }
}

enum PhotoExportError: LocalizedError {
    case photoLibraryDenied
    case encodeFailed

    var errorDescription: String? {
        switch self {
        case .photoLibraryDenied:
            return "Zugriff auf die Fotos-Mediathek verweigert."
        case .encodeFailed:
            return "Exportiertes Bild konnte nicht kodiert werden."
        }
    }
}

final class PhotoLibraryExporter {
    static let shared = PhotoLibraryExporter()
    private init() {}

    @MainActor
    func exportPhoto(
        sourceURL: URL,
        parameters: EditParameters,
        luts: [CubeLUTAsset],
        format: ExportImageFormat,
        tempCache: TempCacheManager,
        purgeSourceAfterExport: Bool = true
    ) async throws {
        let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard auth == .authorized || auth == .limited else {
            throw PhotoExportError.photoLibraryDenied
        }

        let loaded = try ImageProcessingPipeline.shared.loadSourceImage(
            from: sourceURL,
            draftMode: false,
            tempCache: tempCache
        )
        let rendered = ImageProcessingPipeline.shared.render(
            source: loaded.ciImage,
            parameters: parameters,
            luts: luts,
            includeCrop: true
        )

        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = ImageProcessingPipeline.shared.ciContext
        let qualityKey = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        let data: Data?
        switch format {
        case .jpeg:
            data = context.jpegRepresentation(
                of: rendered,
                colorSpace: srgb,
                options: [qualityKey: 0.95]
            )
        case .heic:
            data = context.heifRepresentation(
                of: rendered,
                format: .RGBA8,
                colorSpace: srgb,
                options: [qualityKey: 0.92]
            )
        }

        guard let encodedData = data else {
            if let dng = loaded.temporaryConvertedDNGURL {
                tempCache.purge(urls: [dng])
            }
            throw PhotoExportError.encodeFailed
        }

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: encodedData, options: nil)
        }

        var toPurge: [URL] = []
        if let dng = loaded.temporaryConvertedDNGURL {
            toPurge.append(dng)
        }
        if purgeSourceAfterExport {
            toPurge.append(sourceURL)
        }
        tempCache.purge(urls: toPurge)
    }
}
