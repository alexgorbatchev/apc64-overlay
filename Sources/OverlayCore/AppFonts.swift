import AppKit
import SwiftUI

/// The app's typeface: Maple Mono when installed, else the system monospaced font.
public enum AppFonts {
    /// Installed Maple Mono family ("Maple Mono", or a variant such as "Maple Mono Normal NF").
    public static let mapleFamily: String? = {
        let families = NSFontManager.shared.availableFontFamilies
        return families.first { $0 == "Maple Mono" } ?? families.first { $0.hasPrefix("Maple Mono") }
    }()

    /// NSFontManager weight (0–15) for a SwiftUI weight.
    public static func managerWeight(_ weight: Font.Weight) -> Int {
        switch weight {
        case .ultraLight: return 2
        case .thin: return 3
        case .light: return 4
        case .medium: return 6
        case .semibold: return 8
        case .bold: return 9
        case .heavy: return 10
        case .black: return 11
        default: return 5
        }
    }

    public static func nsFont(size: CGFloat, weight: Font.Weight = .regular) -> NSFont {
        if let family = mapleFamily,
           let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: managerWeight(weight), size: size) {
            return font
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: nsWeight(weight))
    }

    public static func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        Font(nsFont(size: size, weight: weight))
    }

    public static func nsWeight(_ weight: Font.Weight) -> NSFont.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }
}
