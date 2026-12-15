import SwiftUI

enum DarkroomColor {
    static let canvas = Color(hex: 0x0D0E10)
    static let surface = Color(hex: 0x16181C)
    static let surfaceElevated = Color(hex: 0x1F2228)
    static let hairline = Color(hex: 0x2A2E36)

    static let textPrimary = Color(hex: 0xF2F4F7)
    static let textSecondary = Color(hex: 0x98A0AD)
    static let textTertiary = Color(hex: 0x676F7D)

    static let accent = Color(hex: 0x00A3FF)
    static let statusConnected = Color(hex: 0x22C55E)
    static let statusRaw = Color(hex: 0xF59E0B)
    static let statusDestructive = Color(hex: 0xEF4444)
}

enum DarkroomSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let gridGutter: CGFloat = 2
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    init(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt32(cleaned, radix: 16) ?? 0x98A0AD
        self.init(hex: value)
    }
}

struct DarkroomSurfaceModifier: ViewModifier {
    var cornerRadius: CGFloat = 10

    func body(content: Content) -> some View {
        content
            .background(DarkroomColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(DarkroomColor.hairline, lineWidth: 1)
            )
    }
}

extension View {
    func darkroomSurface(cornerRadius: CGFloat = 10) -> some View {
        modifier(DarkroomSurfaceModifier(cornerRadius: cornerRadius))
    }
}
