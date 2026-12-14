import AppKit
import SwiftUI

enum AppearanceMode: String, CaseIterable {
    case system, light, dark

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum Palette: String, CaseIterable {
    case clay, rose, plum, indigo, ocean, teal, moss, mono

    var color: Color {
        switch self {
        case .clay: Color(hex: 0xD97757)
        case .rose: Color(hex: 0xCF6688)
        case .plum: Color(hex: 0xA06CB0)
        case .indigo: Color(hex: 0x7079C9)
        case .ocean: Color(hex: 0x6A9BCC)
        case .teal: Color(hex: 0x3D9690)
        case .moss: Color(hex: 0x788C5D)
        case .mono: Color(hex: 0x8A887F)
        }
    }
}

enum Theme {
    static let surface = Color(light: 0xFAF9F5, dark: 0x1D1C1A)
    static let raised = Color(light: 0xF1EFE7, dark: 0x2A2926)
    static let ink = Color(light: 0x141413, dark: 0xFAF9F5)
    static let muted = Color(light: 0x66645C, dark: 0xB0AEA5)
    static let line = Color(light: 0xDEDBD0, dark: 0x3A3935)
    static let online = Color(light: 0x788C5D, dark: 0x94AA76)

    static func color(_ level: Level) -> Color {
        switch level {
        case .ok: Color(light: 0x587035, dark: 0xA5BF82)
        case .warn: Color(light: 0x946000, dark: 0xE3B04B)
        case .high: Color(light: 0xC22F30, dark: 0xF5807D)
        }
    }
}

extension Font {
    enum PoppinsWeight: String { case regular = "Regular", medium = "Medium", semibold = "SemiBold" }

    static func poppins(_ size: CGFloat, _ weight: PoppinsWeight = .regular) -> Font {
        .custom("Poppins-\(weight.rawValue)", fixedSize: size)
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }

    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            NSColor(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }
}

private extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
