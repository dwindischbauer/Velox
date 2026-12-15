import Foundation

enum HSLBand: Int, CaseIterable, Codable, Identifiable {
    case red = 0
    case orange = 1
    case yellow = 2
    case green = 3
    case aqua = 4
    case blue = 5
    case purple = 6
    case magenta = 7

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .red: return "Rot"
        case .orange: return "Orange"
        case .yellow: return "Gelb"
        case .green: return "Grün"
        case .aqua: return "Cyan"
        case .blue: return "Blau"
        case .purple: return "Violett"
        case .magenta: return "Magenta"
        }
    }

    var swatchHex: String {
        switch self {
        case .red: return "#EF4444"
        case .orange: return "#F97316"
        case .yellow: return "#EAB308"
        case .green: return "#22C55E"
        case .aqua: return "#06B6D4"
        case .blue: return "#3B82F6"
        case .purple: return "#8B5CF6"
        case .magenta: return "#EC4899"
        }
    }
}

struct HSLChannelAdjustment: Codable, Equatable {
    var hue: Double = 0         // -100 ... +100
    var saturation: Double = 0  // -100 ... +100
    var luminance: Double = 0   // -100 ... +100

    static let zero = HSLChannelAdjustment()
}

struct HSLAdjustments: Codable, Equatable {
    var red: HSLChannelAdjustment = .zero
    var orange: HSLChannelAdjustment = .zero
    var yellow: HSLChannelAdjustment = .zero
    var green: HSLChannelAdjustment = .zero
    var aqua: HSLChannelAdjustment = .zero
    var blue: HSLChannelAdjustment = .zero
    var purple: HSLChannelAdjustment = .zero
    var magenta: HSLChannelAdjustment = .zero

    static let zero = HSLAdjustments()

    subscript(band: HSLBand) -> HSLChannelAdjustment {
        get {
            switch band {
            case .red: return red
            case .orange: return orange
            case .yellow: return yellow
            case .green: return green
            case .aqua: return aqua
            case .blue: return blue
            case .purple: return purple
            case .magenta: return magenta
            }
        }
        set {
            switch band {
            case .red: red = newValue
            case .orange: orange = newValue
            case .yellow: yellow = newValue
            case .green: green = newValue
            case .aqua: aqua = newValue
            case .blue: blue = newValue
            case .purple: purple = newValue
            case .magenta: magenta = newValue
            }
        }
    }

    var isZero: Bool {
        self == .zero
    }
}

struct ColorGrading: Codable, Equatable {
    var shadowHue: Double = 0          // 0 ... 360
    var shadowSaturation: Double = 0   // 0 ... 100
    var highlightHue: Double = 0       // 0 ... 360
    var highlightSaturation: Double = 0 // 0 ... 100
    var balance: Double = 0            // -100 ... +100

    static let zero = ColorGrading()

    var isZero: Bool {
        shadowSaturation == 0 && highlightSaturation == 0
    }
}

struct CurvePoint: Codable, Equatable, Identifiable {
    var id: Int
    var x: Double // 0 ... 1
    var y: Double // 0 ... 1

    static let defaultPoints: [CurvePoint] = [
        CurvePoint(id: 0, x: 0.0, y: 0.0),
        CurvePoint(id: 1, x: 0.25, y: 0.25),
        CurvePoint(id: 2, x: 0.50, y: 0.50),
        CurvePoint(id: 3, x: 0.75, y: 0.75),
        CurvePoint(id: 4, x: 1.0, y: 1.0)
    ]
}

enum CropAspectRatio: String, Codable, CaseIterable, Identifiable {
    case original = "Original"
    case ratio4x3 = "4:3"
    case ratio3x2 = "3:2"
    case ratio16x9 = "16:9"
    case ratio1x1 = "1:1"
    case ratio9x16 = "9:16"

    var id: String { rawValue }

    var numericRatio: CGFloat? {
        switch self {
        case .original: return nil
        case .ratio4x3: return 4.0 / 3.0
        case .ratio3x2: return 3.0 / 2.0
        case .ratio16x9: return 16.0 / 9.0
        case .ratio1x1: return 1.0
        case .ratio9x16: return 9.0 / 16.0
        }
    }
}

struct EditParameters: Codable, Equatable {
    // Light
    var exposure: Double = 0            // -4.0 ... +4.0 EV
    var contrast: Double = 0            // -100 ... +100
    var highlights: Double = 0          // -100 ... +100
    var shadows: Double = 0             // -100 ... +100
    var whites: Double = 0              // -100 ... +100
    var blacks: Double = 0              // -100 ... +100
    var toneCurve: [CurvePoint] = CurvePoint.defaultPoints

    // Color
    var temperature: Double = 6500      // 2500 ... 10500 K (6500 = neutral relative)
    var tint: Double = 0                // -100 ... +100
    var vibrance: Double = 0            // -100 ... +100
    var saturation: Double = 0          // -100 ... +100
    var hsl: HSLAdjustments = .zero
    var colorGrading: ColorGrading = .zero

    // Effects
    var clarity: Double = 0             // -100 ... +100
    var dehaze: Double = 0              // -100 ... +100
    var vignette: Double = 0            // -100 ... +100
    var grainAmount: Double = 0         // 0 ... 100
    var grainSize: Double = 35          // 10 ... 100
    var sharpness: Double = 0           // 0 ... 100

    // LUTs
    var baseLUTID: UUID? = nil          // e.g. GP-Log2 -> Rec.709 conversion LUT
    var creativeLUTID: UUID? = nil      // e.g. Fuji simulation .cube LUT
    var lutIntensity: Double = 1.0      // 0.0 ... 1.0

    // Crop
    var aspectRatio: CropAspectRatio = .original
    var straightenDegrees: Double = 0   // -45 ... +45

    static let neutral = EditParameters()

    var isToneCurveNeutral: Bool {
        toneCurve == CurvePoint.defaultPoints
    }

    var isModified: Bool {
        self != .neutral
    }
}
