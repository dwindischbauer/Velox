import AVFoundation
import CoreImage
import Foundation
import Photos

enum VideoExportError: LocalizedError {
    case exporterUnavailable
    case failed(String)
    case cancelled
    case photoLibraryDenied

    var errorDescription: String? {
        switch self {
        case .exporterUnavailable:
            return "Video-Export-Session konnte nicht erstellt werden."
        case .failed(let msg):
            return "Video-Export fehlgeschlagen (\(msg))."
        case .cancelled:
            return "Video-Export abgebrochen."
        case .photoLibraryDenied:
            return "Zugriff auf die Fotos-Mediathek nicht erlaubt."
        }
    }
}

final class VideoRenderState: @unchecked Sendable {
    private let lock = NSLock()
    private var _parameters: EditParameters
    private var _luts: [CubeLUTAsset]

    init(parameters: EditParameters, luts: [CubeLUTAsset]) {
        self._parameters = parameters
        self._luts = luts
    }

    func update(parameters: EditParameters, luts: [CubeLUTAsset]) {
        lock.lock()
        _parameters = parameters
        _luts = luts
        lock.unlock()
    }

    func snapshot() -> (EditParameters, [CubeLUTAsset]) {
        lock.lock()
        let result = (_parameters, _luts)
        lock.unlock()
        return result
    }
}

final class VideoExportPipeline {
    static let shared = VideoExportPipeline()
    private init() {}

    func makeLivePreviewPlayerItem(
        asset: AVAsset,
        renderState: VideoRenderState
    ) async throws -> AVPlayerItem {
        let composition = try await AVVideoComposition.videoComposition(
            with: asset,
            applyingCIFiltersWithHandler: { request in
                let source = request.sourceImage.clampedToExtent()
                let (params, luts) = renderState.snapshot()
                let rendered = ImageProcessingPipeline.shared.render(
                    source: source,
                    parameters: params,
                    luts: luts,
                    includeCrop: false
                )
                request.finish(
                    with: rendered.cropped(to: request.sourceImage.extent),
                    context: ImageProcessingPipeline.shared.ciContext
                )
            }
        )
        let item = AVPlayerItem(asset: asset)
        item.videoComposition = composition
        return item
    }

    @MainActor
    func exportVideo(
        sourceURL: URL,
        parameters: EditParameters,
        luts: [CubeLUTAsset],
        tempCache: TempCacheManager,
        purgeInputAfterExport: Bool = true,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard auth == .authorized || auth == .limited else {
            throw VideoExportError.photoLibraryDenied
        }

        let asset = AVURLAsset(url: sourceURL)
        let snapshotParams = parameters
        let snapshotLuts = luts

        let composition = try await AVVideoComposition.videoComposition(
            with: asset,
            applyingCIFiltersWithHandler: { request in
                let source = request.sourceImage.clampedToExtent()
                let rendered = ImageProcessingPipeline.shared.render(
                    source: source,
                    parameters: snapshotParams,
                    luts: snapshotLuts,
                    includeCrop: false
                )
                request.finish(
                    with: rendered.cropped(to: request.sourceImage.extent),
                    context: ImageProcessingPipeline.shared.ciContext
                )
            }
        )

        guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw VideoExportError.exporterUnavailable
        }

        let outURL = tempCache.makeTempURL(filename: "export_\(UUID().uuidString.prefix(6)).mp4")
        exportSession.outputURL = outURL
        exportSession.outputFileType = .mp4
        exportSession.videoComposition = composition
        exportSession.shouldOptimizeForNetworkUse = true

        let progressTask = Task {
            while !Task.isCancelled {
                onProgress(Double(exportSession.progress))
                try? await Task.sleep(for: .milliseconds(150))
            }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            exportSession.exportAsynchronously {
                continuation.resume()
            }
        }
        progressTask.cancel()

        switch exportSession.status {
        case .completed:
            onProgress(1.0)
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: outURL)
            }
            var toPurge = [outURL]
            if purgeInputAfterExport {
                toPurge.append(sourceURL)
            }
            tempCache.purge(urls: toPurge)
        case .cancelled:
            tempCache.purge(urls: [outURL])
            throw VideoExportError.cancelled
        default:
            tempCache.purge(urls: [outURL])
            throw VideoExportError.failed(exportSession.error?.localizedDescription ?? "Unbekannter Fehler")
        }
    }
}
