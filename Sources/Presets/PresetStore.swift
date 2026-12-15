import Foundation
import Observation

enum RecipeSource: String, Codable {
    case builtIn
    case importedXMP
    case custom
}

struct StudioRecipe: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var subtitle: String
    var source: RecipeSource
    var parameters: EditParameters
    var createdAt: Date

    var isRemovable: Bool {
        source != .builtIn
    }
}

struct CubeLUTAsset: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var filename: String
    var dimension: Int
    var isBaseLogLUT: Bool
    var createdAt: Date

    var fileURL: URL {
        PresetStore.lutsDirectory.appendingPathComponent(filename)
    }
}

@Observable
@MainActor
final class PresetStore {
    static let shared = PresetStore()

    var recipes: [StudioRecipe] = []
    var luts: [CubeLUTAsset] = []

    nonisolated static var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Velox", isDirectory: true)
    }

    nonisolated static var lutsDirectory: URL {
        appSupportDirectory.appendingPathComponent("LUTs", isDirectory: true)
    }

    private var recipesFileURL: URL {
        Self.appSupportDirectory.appendingPathComponent("recipes.json")
    }

    private var lutsFileURL: URL {
        Self.appSupportDirectory.appendingPathComponent("luts.json")
    }

    private init() {
        try? FileManager.default.createDirectory(at: Self.appSupportDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: Self.lutsDirectory, withIntermediateDirectories: true)
        loadAll()
    }

    func loadAll() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: recipesFileURL),
           let decoded = try? decoder.decode([StudioRecipe].self, from: data),
           !decoded.isEmpty {
            recipes = decoded
        } else {
            recipes = Self.builtInRecipes()
            saveRecipes()
        }

        if let data = try? Data(contentsOf: lutsFileURL),
           let decoded = try? decoder.decode([CubeLUTAsset].self, from: data) {
            luts = decoded.filter { FileManager.default.fileExists(atPath: $0.fileURL.path) }
        }
    }

    func lut(for id: UUID?) -> CubeLUTAsset? {
        guard let id else { return nil }
        return luts.first(where: { $0.id == id })
    }

    @discardableResult
    func importXMP(from url: URL) throws -> StudioRecipe {
        let parsed = try XMPPresetParser.parse(url: url)
        let recipe = StudioRecipe(
            id: UUID(),
            name: parsed.title,
            subtitle: "XMP Preset",
            source: .importedXMP,
            parameters: parsed.parameters,
            createdAt: Date()
        )
        recipes.insert(recipe, at: 0)
        saveRecipes()
        return recipe
    }

    @discardableResult
    func importCubeLUT(from url: URL, isBaseLogLUT: Bool = false) throws -> CubeLUTAsset {
        let parsed = try CubeLUTParser.parse(url: url)
        let id = UUID()
        let storedFilename = "\(id.uuidString).cube"
        let destination = Self.lutsDirectory.appendingPathComponent(storedFilename)

        let access = url.startAccessingSecurityScopedResource()
        defer {
            if access { url.stopAccessingSecurityScopedResource() }
        }
        try FileManager.default.copyItem(at: url, to: destination)

        let asset = CubeLUTAsset(
            id: id,
            name: parsed.title,
            filename: storedFilename,
            dimension: parsed.dimension,
            isBaseLogLUT: isBaseLogLUT,
            createdAt: Date()
        )
        luts.insert(asset, at: 0)
        saveLUTs()
        return asset
    }

    func saveCustomRecipe(name: String, subtitle: String = "Eigenes Rezept", parameters: EditParameters) -> StudioRecipe {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let recipe = StudioRecipe(
            id: UUID(),
            name: cleanName.isEmpty ? "Mein Rezept" : cleanName,
            subtitle: subtitle,
            source: .custom,
            parameters: parameters,
            createdAt: Date()
        )
        recipes.insert(recipe, at: 0)
        saveRecipes()
        return recipe
    }

    func duplicateRecipe(_ recipe: StudioRecipe) {
        let copy = StudioRecipe(
            id: UUID(),
            name: "\(recipe.name) Kopie",
            subtitle: recipe.subtitle,
            source: .custom,
            parameters: recipe.parameters,
            createdAt: Date()
        )
        recipes.insert(copy, at: 0)
        saveRecipes()
    }

    func renameRecipe(_ recipe: StudioRecipe, to newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = recipes.firstIndex(where: { $0.id == recipe.id }) else { return }
        recipes[idx].name = clean
        saveRecipes()
    }

    func deleteRecipe(_ recipe: StudioRecipe) {
        guard recipe.isRemovable else { return }
        recipes.removeAll { $0.id == recipe.id }
        saveRecipes()
    }

    func deleteLUT(_ asset: CubeLUTAsset) {
        try? FileManager.default.removeItem(at: asset.fileURL)
        LUTTextureCache.shared.invalidate(id: asset.id)
        luts.removeAll { $0.id == asset.id }
        saveLUTs()
    }

    func toggleBaseLogFlag(for asset: CubeLUTAsset) {
        guard let idx = luts.firstIndex(where: { $0.id == asset.id }) else { return }
        luts[idx].isBaseLogLUT.toggle()
        saveLUTs()
    }

    private func saveRecipes() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(recipes) {
            try? data.write(to: recipesFileURL, options: .atomic)
        }
    }

    private func saveLUTs() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(luts) {
            try? data.write(to: lutsFileURL, options: .atomic)
        }
    }

    private static func builtInRecipes() -> [StudioRecipe] {
        var chrome = EditParameters.neutral
        chrome.exposure = -0.1
        chrome.contrast = 16
        chrome.highlights = -35
        chrome.shadows = 18
        chrome.blacks = -12
        chrome.temperature = 6350
        chrome.vibrance = -12
        chrome.saturation = -14
        chrome.hsl.green = HSLChannelAdjustment(hue: -18, saturation: -28, luminance: -8)
        chrome.hsl.blue = HSLChannelAdjustment(hue: -12, saturation: -22, luminance: -10)
        chrome.hsl.red = HSLChannelAdjustment(hue: 4, saturation: -8, luminance: 0)
        chrome.colorGrading = ColorGrading(shadowHue: 210, shadowSaturation: 10, highlightHue: 42, highlightSaturation: 12, balance: 10)
        chrome.grainAmount = 18
        chrome.grainSize = 30
        chrome.toneCurve = [
            CurvePoint(id: 0, x: 0.0, y: 0.03),
            CurvePoint(id: 1, x: 0.25, y: 0.22),
            CurvePoint(id: 2, x: 0.50, y: 0.50),
            CurvePoint(id: 3, x: 0.75, y: 0.78),
            CurvePoint(id: 4, x: 1.0, y: 0.96)
        ]

        var portra = EditParameters.neutral
        portra.exposure = 0.15
        portra.contrast = -6
        portra.highlights = -25
        portra.shadows = 32
        portra.temperature = 6850
        portra.tint = 6
        portra.vibrance = 10
        portra.saturation = -4
        portra.hsl.orange = HSLChannelAdjustment(hue: 6, saturation: 8, luminance: 10)
        portra.hsl.yellow = HSLChannelAdjustment(hue: -8, saturation: -14, luminance: 4)
        portra.hsl.green = HSLChannelAdjustment(hue: 10, saturation: -18, luminance: 6)
        portra.colorGrading = ColorGrading(shadowHue: 38, shadowSaturation: 8, highlightHue: 45, highlightSaturation: 16, balance: 20)
        portra.grainAmount = 14
        portra.grainSize = 28

        var acros = EditParameters.neutral
        acros.contrast = 28
        acros.highlights = -20
        acros.shadows = -10
        acros.whites = 16
        acros.blacks = -18
        acros.saturation = -100
        acros.clarity = 22
        acros.grainAmount = 26
        acros.grainSize = 32
        acros.toneCurve = [
            CurvePoint(id: 0, x: 0.0, y: 0.01),
            CurvePoint(id: 1, x: 0.25, y: 0.19),
            CurvePoint(id: 2, x: 0.50, y: 0.51),
            CurvePoint(id: 3, x: 0.75, y: 0.81),
            CurvePoint(id: 4, x: 1.0, y: 0.98)
        ]

        var cinestill = EditParameters.neutral
        cinestill.contrast = 18
        cinestill.highlights = -18
        cinestill.shadows = 14
        cinestill.temperature = 5400
        cinestill.tint = -6
        cinestill.hsl.aqua = HSLChannelAdjustment(hue: 12, saturation: 18, luminance: 0)
        cinestill.hsl.blue = HSLChannelAdjustment(hue: -14, saturation: 14, luminance: -8)
        cinestill.hsl.red = HSLChannelAdjustment(hue: -6, saturation: 16, luminance: 6)
        cinestill.colorGrading = ColorGrading(shadowHue: 195, shadowSaturation: 22, highlightHue: 28, highlightSaturation: 18, balance: -10)
        cinestill.grainAmount = 24
        cinestill.grainSize = 40
        cinestill.vignette = -18

        var gplogNatural = EditParameters.neutral
        gplogNatural.contrast = 24
        gplogNatural.highlights = -18
        gplogNatural.shadows = -8
        gplogNatural.whites = 14
        gplogNatural.blacks = -16
        gplogNatural.vibrance = 18
        gplogNatural.saturation = 8
        gplogNatural.clarity = 10
        gplogNatural.sharpness = 18

        return [
            StudioRecipe(id: UUID(uuidString: "10000000-0000-0000-0000-000000000001")!, name: "Classic Chrome", subtitle: "Fuji Film-Look", source: .builtIn, parameters: chrome, createdAt: .distantPast),
            StudioRecipe(id: UUID(uuidString: "10000000-0000-0000-0000-000000000002")!, name: "Portra 400", subtitle: "Warmes Tageslicht", source: .builtIn, parameters: portra, createdAt: .distantPast),
            StudioRecipe(id: UUID(uuidString: "10000000-0000-0000-0000-000000000003")!, name: "Acros B&W", subtitle: "Monochrom-Korn", source: .builtIn, parameters: acros, createdAt: .distantPast),
            StudioRecipe(id: UUID(uuidString: "10000000-0000-0000-0000-000000000004")!, name: "CineStill 800T", subtitle: "Nacht & Neon", source: .builtIn, parameters: cinestill, createdAt: .distantPast),
            StudioRecipe(id: UUID(uuidString: "10000000-0000-0000-0000-000000000005")!, name: "GP-Log2 Natural", subtitle: "Log-Startkurve", source: .builtIn, parameters: gplogNatural, createdAt: .distantPast)
        ]
    }
}
