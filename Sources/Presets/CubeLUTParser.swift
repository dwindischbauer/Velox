import Foundation

enum CubeLUTError: LocalizedError {
    case unreadableFile
    case unsupported1D
    case invalidSize
    case entryCountMismatch(expected: Int, actual: Int)

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return "CUBE-LUT konnte nicht gelesen werden."
        case .unsupported1D:
            return "Nur 3D-CUBE-LUTs werden unterstützt."
        case .invalidSize:
            return "Ungültige LUT_3D_SIZE in der CUBE-Datei."
        case .entryCountMismatch(let expected, let actual):
            return "CUBE-LUT beschädigt (erwartet \(expected) Werte, gefunden \(actual))."
        }
    }
}

struct ParsedCubeLUT {
    let title: String
    let dimension: Int
    let cubeData: Data
}

final class CubeLUTParser {
    static func parse(url: URL) throws -> ParsedCubeLUT {
        let access = url.startAccessingSecurityScopedResource()
        defer {
            if access { url.stopAccessingSecurityScopedResource() }
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw CubeLUTError.unreadableFile
        }
        let fallback = url.deletingPathExtension().lastPathComponent
        return try parse(text: text, fallbackTitle: fallback)
    }

    static func parse(text: String, fallbackTitle: String = "Custom LUT") throws -> ParsedCubeLUT {
        var title = fallbackTitle
        var dimension = 0
        var domainMin: (Float, Float, Float) = (0, 0, 0)
        var domainMax: (Float, Float, Float) = (1, 1, 1)
        var floats: [Float] = []

        let lines = text.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }

            if line.hasPrefix("TITLE") {
                let rawTitle = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                let cleaned = rawTitle.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if !cleaned.isEmpty {
                    title = cleaned
                }
                continue
            }

            if line.hasPrefix("LUT_1D_SIZE") {
                throw CubeLUTError.unsupported1D
            }

            if line.hasPrefix("LUT_3D_SIZE") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 2, let n = Int(parts[1]), n >= 2, n <= 128 {
                    dimension = n
                    floats.reserveCapacity(n * n * n * 4)
                } else {
                    throw CubeLUTError.invalidSize
                }
                continue
            }

            if line.hasPrefix("DOMAIN_MIN") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 4,
                   let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                    domainMin = (r, g, b)
                }
                continue
            }

            if line.hasPrefix("DOMAIN_MAX") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 4,
                   let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                    domainMax = (r, g, b)
                }
                continue
            }

            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.count == 3,
               let r = Float(parts[0]),
               let g = Float(parts[1]),
               let b = Float(parts[2]) {
                let nr = normalize(r, minV: domainMin.0, maxV: domainMax.0)
                let ng = normalize(g, minV: domainMin.1, maxV: domainMax.1)
                let nb = normalize(b, minV: domainMin.2, maxV: domainMax.2)
                floats.append(nr)
                floats.append(ng)
                floats.append(nb)
                floats.append(1.0)
            }
        }

        guard dimension > 0 else {
            throw CubeLUTError.invalidSize
        }

        let expectedEntries = dimension * dimension * dimension
        let actualEntries = floats.count / 4
        guard actualEntries == expectedEntries else {
            throw CubeLUTError.entryCountMismatch(expected: expectedEntries, actual: actualEntries)
        }

        let data = floats.withUnsafeBytes { Data($0) }
        return ParsedCubeLUT(title: title, dimension: dimension, cubeData: data)
    }

    private static func normalize(_ value: Float, minV: Float, maxV: Float) -> Float {
        let span = maxV - minV
        guard abs(span) > 0.00001 else { return value }
        return min(1.0, max(0.0, (value - minV) / span))
    }
}

final class LUTTextureCache {
    static let shared = LUTTextureCache()

    private var cache: [UUID: ParsedCubeLUT] = [:]
    private let lock = NSLock()

    private init() {}

    func parsedLUT(for asset: CubeLUTAsset) -> ParsedCubeLUT? {
        lock.lock()
        if let existing = cache[asset.id] {
            lock.unlock()
            return existing
        }
        lock.unlock()

        guard let parsed = try? CubeLUTParser.parse(url: asset.fileURL) else {
            return nil
        }

        lock.lock()
        cache[asset.id] = parsed
        lock.unlock()
        return parsed
    }

    func invalidate(id: UUID) {
        lock.lock()
        cache.removeValue(forKey: id)
        lock.unlock()
    }
}
