import Foundation

struct GoProEndpointConfig: Codable, Equatable {
    var host: String
    var port: Int

    static let wifiDefault = GoProEndpointConfig(host: "10.5.5.9", port: 8080)

    var baseURL: URL {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHost = trimmed.isEmpty ? "10.5.5.9" : trimmed
        return URL(string: "http://\(cleanHost):\(port)") ?? URL(string: "http://10.5.5.9:8080")!
    }
}

struct GoProMediaListResponse: Decodable {
    let id: String?
    let media: [GoProMediaDirectory]
}

struct GoProMediaDirectory: Decodable {
    let d: String
    let fs: [GoProMediaFile]
}

struct GoProMediaFile: Decodable {
    let n: String
    let cre: TimeInterval?
    let mod: TimeInterval?
    let s: Int64?
    let hasRaw: Bool
    let dur: TimeInterval?
    let profileHint: String?

    enum CodingKeys: String, CodingKey {
        case n, cre, mod, s, raw, dur, profile
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.n = try container.decode(String.self, forKey: .n)
        self.cre = Self.decodeTimeInterval(container, forKey: .cre)
        self.mod = Self.decodeTimeInterval(container, forKey: .mod)
        self.s = Self.decodeInt64(container, forKey: .s)
        self.dur = Self.decodeTimeInterval(container, forKey: .dur)
        self.profileHint = try? container.decodeIfPresent(String.self, forKey: .profile)

        if let rawStr = try? container.decodeIfPresent(String.self, forKey: .raw) {
            self.hasRaw = (rawStr == "1" || rawStr.lowercased() == "true")
        } else if let rawInt = try? container.decodeIfPresent(Int.self, forKey: .raw) {
            self.hasRaw = rawInt == 1
        } else if let rawBool = try? container.decodeIfPresent(Bool.self, forKey: .raw) {
            self.hasRaw = rawBool
        } else {
            self.hasRaw = false
        }
    }

    private static func decodeTimeInterval(
        _ container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> TimeInterval? {
        if let str = try? container.decodeIfPresent(String.self, forKey: key),
           let val = TimeInterval(str) {
            return val
        }
        if let val = try? container.decodeIfPresent(TimeInterval.self, forKey: key) {
            return val
        }
        return nil
    }

    private static func decodeInt64(
        _ container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> Int64? {
        if let str = try? container.decodeIfPresent(String.self, forKey: key),
           let val = Int64(str) {
            return val
        }
        if let val = try? container.decodeIfPresent(Int64.self, forKey: key) {
            return val
        }
        return nil
    }
}

enum MediaKind: String, Codable, CaseIterable {
    case rawPhoto
    case photo
    case video

    var badgeText: String? {
        switch self {
        case .rawPhoto: return "RAW"
        case .photo: return nil
        case .video: return "LOG"
        }
    }
}

struct CameraMediaItem: Identifiable, Hashable {
    let id: String
    let directory: String
    let filename: String
    let rawFilename: String?
    let previewFilename: String
    let kind: MediaKind
    let fileSizeBytes: Int64
    let createdAt: Date
    let durationSeconds: TimeInterval?

    var preferredDownloadFilename: String {
        rawFilename ?? filename
    }

    var isVideo: Bool {
        kind == .video
    }

    var isRAW: Bool {
        kind == .rawPhoto
    }

    var formattedSize: String {
        guard fileSizeBytes > 0 else { return "—" }
        let mb = Double(fileSizeBytes) / (1024.0 * 1024.0)
        if mb >= 1024.0 {
            return String(format: "%.1f GB", mb / 1024.0)
        }
        return String(format: "%.1f MB", mb)
    }

    var formattedDuration: String? {
        guard let dur = durationSeconds, dur > 0 else { return nil }
        let total = Int(dur.rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }

    static func buildItems(from response: GoProMediaListResponse) -> [CameraMediaItem] {
        var keyed: [String: CameraMediaItem] = [:]

        for dir in response.media {
            for file in dir.fs {
                let upper = file.n.uppercased()
                let ext = (file.n as NSString).pathExtension.uppercased()
                let stem = (file.n as NSString).deletingPathExtension
                let dedupKey = "\(dir.d)/\(stem.uppercased())"
                let created = Date(timeIntervalSince1970: file.cre ?? file.mod ?? 0)
                let size = file.s ?? 0

                if ext == "MP4" || ext == "MOV" {
                    let item = CameraMediaItem(
                        id: "\(dir.d)/\(file.n)",
                        directory: dir.d,
                        filename: file.n,
                        rawFilename: nil,
                        previewFilename: file.n,
                        kind: .video,
                        fileSizeBytes: size,
                        createdAt: created,
                        durationSeconds: file.dur
                    )
                    keyed[dedupKey] = item
                } else if ext == "GPR" || ext == "DNG" {
                    let previewJPG = "\(stem).JPG"
                    let existing = keyed[dedupKey]
                    let item = CameraMediaItem(
                        id: "\(dir.d)/\(file.n)",
                        directory: dir.d,
                        filename: file.n,
                        rawFilename: file.n,
                        previewFilename: existing?.previewFilename ?? previewJPG,
                        kind: .rawPhoto,
                        fileSizeBytes: size > 0 ? size : (existing?.fileSizeBytes ?? 0),
                        createdAt: created,
                        durationSeconds: nil
                    )
                    keyed[dedupKey] = item
                } else if ext == "JPG" || ext == "JPEG" || ext == "HEIC" {
                    if let existing = keyed[dedupKey], existing.kind == .rawPhoto {
                        keyed[dedupKey] = CameraMediaItem(
                            id: existing.id,
                            directory: existing.directory,
                            filename: existing.filename,
                            rawFilename: existing.rawFilename,
                            previewFilename: file.n,
                            kind: .rawPhoto,
                            fileSizeBytes: existing.fileSizeBytes,
                            createdAt: existing.createdAt,
                            durationSeconds: nil
                        )
                    } else if file.hasRaw {
                        let gprName = "\(stem).GPR"
                        let item = CameraMediaItem(
                            id: "\(dir.d)/\(gprName)",
                            directory: dir.d,
                            filename: file.n,
                            rawFilename: gprName,
                            previewFilename: file.n,
                            kind: .rawPhoto,
                            fileSizeBytes: size,
                            createdAt: created,
                            durationSeconds: nil
                        )
                        keyed[dedupKey] = item
                    } else if !upper.hasPrefix(".") {
                        let item = CameraMediaItem(
                            id: "\(dir.d)/\(file.n)",
                            directory: dir.d,
                            filename: file.n,
                            rawFilename: nil,
                            previewFilename: file.n,
                            kind: .photo,
                            fileSizeBytes: size,
                            createdAt: created,
                            durationSeconds: nil
                        )
                        keyed[dedupKey] = item
                    }
                }
            }
        }

        return keyed.values.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.filename > rhs.filename
        }
    }
}
