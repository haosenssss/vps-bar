import AppKit
import Observation

@MainActor @Observable
final class Preferences {
    private let defaults: UserDefaults

    var language: Language { didSet { defaults.set(language.rawValue, forKey: "language") } }
    var palette: Palette { didSet { defaults.set(palette.rawValue, forKey: "palette") } }
    var appearance: AppearanceMode {
        didSet {
            defaults.set(appearance.rawValue, forKey: "appearance")
            applyAppearance()
        }
    }

    var strings: Strings { Strings(language) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        language = defaults.string(forKey: "language").flatMap(Language.init) ?? .english
        palette = defaults.string(forKey: "palette").flatMap(Palette.init) ?? .clay
        appearance = defaults.string(forKey: "appearance").flatMap(AppearanceMode.init) ?? .system
    }

    func applyAppearance() { NSApplication.shared.appearance = appearance.nsAppearance }
}
