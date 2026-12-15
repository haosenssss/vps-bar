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
    static let surface = Color(light: 0xF7F9FD, dark: 0x171A21)
    static let raised = Color(light: 0xE9EDF5, dark: 0x2A303C)
    static let ink = Color(light: 0x14161C, dark: 0xF4F6FA)
    static let muted = Color(light: 0x566070, dark: 0xA7B0BF)
    static let line = Color(light: 0xDAE0EB, dark: 0x343B49)
    static let online = Color(light: 0x52B788, dark: 0x5CC596)

    /// The panel behind the cards.
    static let backdrop = LinearGradient(
        colors: [Color(light: 0xDDEDFC, dark: 0x141B27), Color(light: 0xE9E2FB, dark: 0x1D1A2C), Color(light: 0xE2F3EE, dark: 0x14211F)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let card = Color(light: 0xFAFBFE, dark: 0x20252F)
    static let track = Color(light: 0xDEE4EE, dark: 0x343B48)
    static let up = Color(light: 0x2E8B5E, dark: 0x3DAA78)
    static let down = Color(light: 0x2F62D0, dark: 0x5B8DEF)
    /// The red is darker than the green, otherwise the red bars seem to stand out of the row.
    static let answered = Color(light: 0x6CCB86, dark: 0x58B575)
    static let lost = Color(light: 0xC9525F, dark: 0xC25562)

    static func delay(_ milliseconds: Double) -> Color {
        switch milliseconds {
        case ..<100: Color(hex: 0x74D68A)
        case ..<160: Color(hex: 0xB0DF55)
        case ..<220: Color(hex: 0xF0CD4B)
        case ..<300: Color(hex: 0xF0994B)
        default: lost
        }
    }

    static func bar(_ level: Level) -> Color {
        switch level {
        case .ok: online
        case .warn: Color(hex: 0xEDA13A)
        case .high: lost
        }
    }

    static func color(_ level: Level) -> Color {
        switch level {
        case .ok: Color(light: 0x2E8B5E, dark: 0x6FD3A2)
        case .warn: Color(light: 0x9A5F00, dark: 0xEDB24F)
        case .high: Color(light: 0xC42F41, dark: 0xF5808C)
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
