import Foundation
import Observation

@Observable
@MainActor
final class TempCacheManager {
    static let shared = TempCacheManager()

    private(set) var totalCacheBytes: Int64 = 0

    let rootDirectory: URL

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.rootDirectory = caches.appendingPathComponent("VeloxTemp", isDirectory: true)
        try? FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        refreshCacheSize()
    }

    var formattedCacheSize: String {
        let mb = Double(totalCacheBytes) / (1024.0 * 1024.0)
        return String(format: "%.1f MB", mb)
    }

    func makeTempURL(filename: String) -> URL {
        try? FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        let prefix = UUID().uuidString.prefix(8)
        let sanitized = (filename as NSString).lastPathComponent
        return rootDirectory.appendingPathComponent("\(prefix)_\(sanitized)")
    }

    func copyIntoTempCache(from externalURL: URL) throws -> URL {
        let access = externalURL.startAccessingSecurityScopedResource()
        defer {
            if access {
                externalURL.stopAccessingSecurityScopedResource()
            }
        }
        let target = makeTempURL(filename: externalURL.lastPathComponent)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        try FileManager.default.copyItem(at: externalURL, to: target)
        refreshCacheSize()
        return target
    }

    func purge(urls: [URL]) {
        let fm = FileManager.default
        for url in urls where url.path.hasPrefix(rootDirectory.path) {
            try? fm.removeItem(at: url)
        }
        refreshCacheSize()
    }

    func purgeAll() {
        let fm = FileManager.default
        if let contents = try? fm.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil) {
            for item in contents {
                try? fm.removeItem(at: item)
            }
        }
        refreshCacheSize()
    }

    func refreshCacheSize() {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: rootDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
        ) else {
            totalCacheBytes = 0
            return
        }

        var sum: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                sum += Int64(size)
            }
        }
        totalCacheBytes = sum
    }
}
