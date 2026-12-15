import UniformTypeIdentifiers

/// SwiftUI only honors one `.fileImporter` per view, so both preset formats share a
/// single importer and this value selects the format.
enum PresetImportKind {
    case xmp
    case cube

    var contentType: UTType {
        switch self {
        case .xmp: return UTType(filenameExtension: "xmp") ?? .xml
        case .cube: return UTType(filenameExtension: "cube") ?? .plainText
        }
    }
}
