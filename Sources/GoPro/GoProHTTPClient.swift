import Foundation

enum GoProHTTPError: LocalizedError {
    case invalidURL
    case unreachable(String)
    case httpStatus(Int)
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Ungültige Kamera-Adresse."
        case .unreachable(let detail):
            return "GoPro unter WLAN/USB nicht erreichbar (\(detail))."
        case .httpStatus(let code):
            return "GoPro antwortete mit HTTP-Status \(code)."
        case .decodingFailed:
            return "Medienliste der Kamera konnte nicht gelesen werden."
        }
    }
}

final class GoProHTTPClient: NSObject {
    var config: GoProEndpointConfig

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 300
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    init(config: GoProEndpointConfig = .wifiDefault) {
        self.config = config
    }

    func pingCamera() async -> Bool {
        guard let url = URL(string: "/gopro/camera/state", relativeTo: config.baseURL) else {
            return false
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3.0
        do {
            let (_, response) = try await session.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    func fetchMediaList() async throws -> [CameraMediaItem] {
        guard let url = URL(string: "/gopro/media/list", relativeTo: config.baseURL) else {
            throw GoProHTTPError.invalidURL
        }
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw GoProHTTPError.httpStatus(http.statusCode)
            }
            let decoded = try JSONDecoder().decode(GoProMediaListResponse.self, from: data)
            return CameraMediaItem.buildItems(from: decoded)
        } catch let err as GoProHTTPError {
            throw err
        } catch is DecodingError {
            throw GoProHTTPError.decodingFailed
        } catch {
            throw GoProHTTPError.unreachable(error.localizedDescription)
        }
    }

    func thumbnailURL(for item: CameraMediaItem) -> URL? {
        var components = URLComponents(url: config.baseURL.appendingPathComponent("gopro/media/thumbnail"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "path", value: "\(item.directory)/\(item.previewFilename)")
        ]
        return components?.url
    }

    func screennailURL(for item: CameraMediaItem) -> URL? {
        var components = URLComponents(url: config.baseURL.appendingPathComponent("gopro/media/screennail"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "path", value: "\(item.directory)/\(item.previewFilename)")
        ]
        return components?.url
    }

    func mediaFileURL(directory: String, filename: String) -> URL {
        config.baseURL
            .appendingPathComponent("videos")
            .appendingPathComponent("DCIM")
            .appendingPathComponent(directory)
            .appendingPathComponent(filename)
    }

    func sendKeepAlive() async {
        guard let url = URL(string: "/gopro/camera/keep_alive", relativeTo: config.baseURL) else { return }
        _ = try? await session.data(from: url)
    }

    func downloadFile(
        directory: String,
        filename: String,
        destinationURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let sourceURL = mediaFileURL(directory: directory, filename: filename)
        let delegate = StreamingDownloadDelegate(destinationURL: destinationURL, onProgress: onProgress)
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 600
        let dlSession = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        defer { dlSession.finishTasksAndInvalidate() }

        return try await withCheckedThrowingContinuation { continuation in
            delegate.continuation = continuation
            let task = dlSession.downloadTask(with: sourceURL)
            task.resume()
        }
    }
}

private final class StreamingDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let destinationURL: URL
    private let onProgress: @Sendable (Double) -> Void
    var continuation: CheckedContinuation<URL, Error>?
    private var hasResumed = false

    init(destinationURL: URL, onProgress: @escaping @Sendable (Double) -> Void) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress(fraction)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard !hasResumed else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            hasResumed = true
            continuation?.resume(throwing: GoProHTTPError.httpStatus(http.statusCode))
            return
        }
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            hasResumed = true
            onProgress(1.0)
            continuation?.resume(returning: destinationURL)
        } catch {
            hasResumed = true
            continuation?.resume(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, !hasResumed else { return }
        hasResumed = true
        continuation?.resume(throwing: GoProHTTPError.unreachable(error.localizedDescription))
    }
}
