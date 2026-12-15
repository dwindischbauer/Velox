import Foundation

enum XMPParserError: LocalizedError {
    case unreadableFile
    case invalidXML(String)

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return "XMP-Datei konnte nicht gelesen werden."
        case .invalidXML(let msg):
            return "Ungültige XMP-Preset-Datei (\(msg))."
        }
    }
}

struct ParsedXMPPreset {
    let title: String
    let parameters: EditParameters
}

final class XMPPresetParser: NSObject, XMLParserDelegate {
    private var parameters = EditParameters.neutral
    private var parsedTitle: String?
    private var elementStack: [String] = []
    private var currentText: String = ""
    private var rawCurvePairs: [(Double, Double)] = []
    private var parseError: Error?

    static func parse(url: URL) throws -> ParsedXMPPreset {
        let access = url.startAccessingSecurityScopedResource()
        defer {
            if access { url.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? Data(contentsOf: url) else {
            throw XMPParserError.unreadableFile
        }
        let fallbackName = url.deletingPathExtension().lastPathComponent
        return try parse(data: data, fallbackTitle: fallbackName)
    }

    static func parse(data: Data, fallbackTitle: String = "Importiertes Preset") throws -> ParsedXMPPreset {
        let parserDelegate = XMPPresetParser()
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = parserDelegate
        xmlParser.shouldProcessNamespaces = false

        let ok = xmlParser.parse()
        if !ok {
            let desc = xmlParser.parserError?.localizedDescription ?? parserDelegate.parseError?.localizedDescription ?? "XML-Fehler"
            throw XMPParserError.invalidXML(desc)
        }

        var params = parserDelegate.parameters
        if !parserDelegate.rawCurvePairs.isEmpty {
            params.toneCurve = Self.resampleCurve(pairs: parserDelegate.rawCurvePairs)
        }

        let title = (parserDelegate.parsedTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? fallbackTitle

        return ParsedXMPPreset(title: title, parameters: params)
    }

    // MARK: - XMLParserDelegate

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        elementStack.append(elementName)
        currentText = ""

        if elementName == "rdf:Description" {
            for (rawKey, value) in attributeDict {
                applyKeyValue(rawKey: rawKey, value: value)
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if !trimmed.isEmpty {
            if elementName == "rdf:li" {
                if elementStack.contains(where: { $0.hasSuffix("ToneCurvePV2012") || $0.hasSuffix("ToneCurve") }) {
                    let parts = trimmed.split(separator: ",").compactMap {
                        Double($0.trimmingCharacters(in: .whitespaces))
                    }
                    if parts.count == 2 {
                        rawCurvePairs.append((
                            min(1.0, max(0.0, parts[0] / 255.0)),
                            min(1.0, max(0.0, parts[1] / 255.0))
                        ))
                    }
                } else if elementStack.contains(where: { $0.hasSuffix("Name") }) && parsedTitle == nil {
                    parsedTitle = trimmed
                }
            } else if elementName.hasPrefix("crs:") {
                applyKeyValue(rawKey: elementName, value: trimmed)
            }
        }

        _ = elementStack.popLast()
        currentText = ""
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        self.parseError = parseError
    }

    // MARK: - Mapping

    private func applyKeyValue(rawKey: String, value: String) {
        let key = rawKey.replacingOccurrences(of: "crs:", with: "")
        guard let num = Double(value) else {
            if key == "Name", !value.isEmpty {
                parsedTitle = value
            }
            return
        }

        switch key {
        case "Exposure2012", "Exposure":
            parameters.exposure = clamp(num, -4.0, 4.0)
        case "Contrast2012", "Contrast":
            parameters.contrast = clamp(num, -100, 100)
        case "Highlights2012":
            parameters.highlights = clamp(num, -100, 100)
        case "Shadows2012":
            parameters.shadows = clamp(num, -100, 100)
        case "Whites2012":
            parameters.whites = clamp(num, -100, 100)
        case "Blacks2012":
            parameters.blacks = clamp(num, -100, 100)
        case "Temperature":
            if num >= 2000 && num <= 12000 {
                parameters.temperature = clamp(num, 2500, 10500)
            }
        case "IncrementalTemperature":
            parameters.temperature = clamp(6500.0 + num * 25.0, 2500, 10500)
        case "Tint", "IncrementalTint":
            parameters.tint = clamp(num, -100, 100)
        case "Vibrance":
            parameters.vibrance = clamp(num, -100, 100)
        case "Saturation":
            parameters.saturation = clamp(num, -100, 100)
        case "Clarity2012", "Clarity":
            parameters.clarity = clamp(num, -100, 100)
        case "Dehaze":
            parameters.dehaze = clamp(num, -100, 100)
        case "PostCropVignetteAmount":
            parameters.vignette = clamp(num, -100, 100)
        case "GrainAmount":
            parameters.grainAmount = clamp(num, 0, 100)
        case "GrainSize":
            parameters.grainSize = clamp(num, 10, 100)
        case "Sharpness":
            parameters.sharpness = clamp(num, 0, 100)

        // HSL Hue
        case "HueAdjustmentRed": parameters.hsl.red.hue = clamp(num, -100, 100)
        case "HueAdjustmentOrange": parameters.hsl.orange.hue = clamp(num, -100, 100)
        case "HueAdjustmentYellow": parameters.hsl.yellow.hue = clamp(num, -100, 100)
        case "HueAdjustmentGreen": parameters.hsl.green.hue = clamp(num, -100, 100)
        case "HueAdjustmentAqua": parameters.hsl.aqua.hue = clamp(num, -100, 100)
        case "HueAdjustmentBlue": parameters.hsl.blue.hue = clamp(num, -100, 100)
        case "HueAdjustmentPurple": parameters.hsl.purple.hue = clamp(num, -100, 100)
        case "HueAdjustmentMagenta": parameters.hsl.magenta.hue = clamp(num, -100, 100)

        // HSL Saturation
        case "SaturationAdjustmentRed": parameters.hsl.red.saturation = clamp(num, -100, 100)
        case "SaturationAdjustmentOrange": parameters.hsl.orange.saturation = clamp(num, -100, 100)
        case "SaturationAdjustmentYellow": parameters.hsl.yellow.saturation = clamp(num, -100, 100)
        case "SaturationAdjustmentGreen": parameters.hsl.green.saturation = clamp(num, -100, 100)
        case "SaturationAdjustmentAqua": parameters.hsl.aqua.saturation = clamp(num, -100, 100)
        case "SaturationAdjustmentBlue": parameters.hsl.blue.saturation = clamp(num, -100, 100)
        case "SaturationAdjustmentPurple": parameters.hsl.purple.saturation = clamp(num, -100, 100)
        case "SaturationAdjustmentMagenta": parameters.hsl.magenta.saturation = clamp(num, -100, 100)

        // HSL Luminance
        case "LuminanceAdjustmentRed": parameters.hsl.red.luminance = clamp(num, -100, 100)
        case "LuminanceAdjustmentOrange": parameters.hsl.orange.luminance = clamp(num, -100, 100)
        case "LuminanceAdjustmentYellow": parameters.hsl.yellow.luminance = clamp(num, -100, 100)
        case "LuminanceAdjustmentGreen": parameters.hsl.green.luminance = clamp(num, -100, 100)
        case "LuminanceAdjustmentAqua": parameters.hsl.aqua.luminance = clamp(num, -100, 100)
        case "LuminanceAdjustmentBlue": parameters.hsl.blue.luminance = clamp(num, -100, 100)
        case "LuminanceAdjustmentPurple": parameters.hsl.purple.luminance = clamp(num, -100, 100)
        case "LuminanceAdjustmentMagenta": parameters.hsl.magenta.luminance = clamp(num, -100, 100)

        // Color Grading / Split Toning
        case "ColorGradeShadowHue", "SplitToningShadowHue":
            parameters.colorGrading.shadowHue = clamp(num, 0, 360)
        case "ColorGradeShadowSat", "SplitToningShadowSaturation":
            parameters.colorGrading.shadowSaturation = clamp(num, 0, 100)
        case "ColorGradeHighlightHue", "SplitToningHighlightHue":
            parameters.colorGrading.highlightHue = clamp(num, 0, 360)
        case "ColorGradeHighlightSat", "SplitToningHighlightSaturation":
            parameters.colorGrading.highlightSaturation = clamp(num, 0, 100)
        case "ColorGradeBlending", "SplitToningBalance":
            parameters.colorGrading.balance = clamp(num, -100, 100)

        default:
            break
        }
    }

    private func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(upper, max(lower, value))
    }

    private static func resampleCurve(pairs: [(Double, Double)]) -> [CurvePoint] {
        let sorted = pairs.sorted { $0.0 < $1.0 }
        guard sorted.count >= 2 else { return CurvePoint.defaultPoints }

        let targetX = [0.0, 0.25, 0.5, 0.75, 1.0]
        return targetX.enumerated().map { idx, x in
            let y = interpolateY(at: x, sorted: sorted)
            return CurvePoint(id: idx, x: x, y: min(1.0, max(0.0, y)))
        }
    }

    private static func interpolateY(at x: Double, sorted: [(Double, Double)]) -> Double {
        if x <= sorted.first!.0 { return sorted.first!.1 }
        if x >= sorted.last!.0 { return sorted.last!.1 }
        for i in 0..<(sorted.count - 1) {
            let p0 = sorted[i]
            let p1 = sorted[i + 1]
            if x >= p0.0 && x <= p1.0 {
                let span = p1.0 - p0.0
                if span <= 0.0001 { return p0.1 }
                let t = (x - p0.0) / span
                return p0.1 + t * (p1.1 - p0.1)
            }
        }
        return x
    }
}
