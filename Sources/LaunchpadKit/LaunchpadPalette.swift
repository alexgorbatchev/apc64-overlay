import Foundation

/// Launchpad Pro [MK3] 128-entry colour palette. Novation publishes it only as a swatch chart
/// (Programmer's Reference p9–10); these values are the dominant colour of each swatch, so
/// they approximate on-screen appearance, not LED output. Index 0 is off.
public enum LaunchpadPalette {
    public static let rgbHexTable: [UInt32] = [
        0x616161, 0xB3B3B3, 0xDDDDDD, 0xFFFFFF, 0xFFB3B3, 0xFF6161, 0xDD6161, 0xB36161,
        0xFFF3D5, 0xFFB361, 0xDD8C61, 0xB37661, 0xFFEEA1, 0xFFFF61, 0xDDDD61, 0xB3B361,
        0xDDFFA1, 0xC2FF61, 0xA1DD61, 0x81B361, 0xC2FFB3, 0x61FF61, 0x61DD61, 0x61B361,
        0xC2FFC2, 0x61FF8C, 0x61DD76, 0x61B36B, 0xC2FFCC, 0x61FFCC, 0x61DDA1, 0x61B381,
        0xC2FFF3, 0x61FFE9, 0x61DDC2, 0x61B396, 0xC2F3FF, 0x61EEFF, 0x61C7DD, 0x61A1B3,
        0xC2DDFF, 0x61C7FF, 0x61A1DD, 0x6181B3, 0xA18CFF, 0x6161FF, 0x6161DD, 0x6161B3,
        0xCCB3FF, 0xA161FF, 0x8161DD, 0x7661B3, 0xFFB3FF, 0xFF61FF, 0xDD61DD, 0xB361B3,
        0xFFB3D5, 0xFF61C2, 0xDD61A1, 0xB3618C, 0xFF7661, 0xE9B361, 0xDDC261, 0xA1A161,
        0x61B361, 0x61B38C, 0x618CD5, 0x6161FF, 0x61B3B3, 0x8C61F3, 0xCCB3C2, 0x8C7681,
        0xFF6161, 0xF3FFA1, 0xEEFC61, 0xCCFF61, 0x76DD61, 0x61FFCC, 0x61E9FF, 0x61A1FF,
        0x8C61FF, 0xCC61FC, 0xEE8CDD, 0xA17661, 0xFFA161, 0xDDF961, 0xD5FF8C, 0x61FF61,
        0xB3FFA1, 0xCCFCD5, 0xB3FFF6, 0xCCE4FF, 0xA1C2F6, 0xD5C2F9, 0xF98CFF, 0xFF61CC,
        0xFFC261, 0xF3EE61, 0xE4FF61, 0xDDCC61, 0xB3A161, 0x61BA76, 0x76C28C, 0x8181A1,
        0x818CCC, 0xCCAA81, 0xDD6161, 0xF9B3A1, 0xF9BA76, 0xFFF38C, 0xE9F9A1, 0xD5EE76,
        0x8181A1, 0xF9F9D5, 0xDDFCE4, 0xE9E9FF, 0xE4D5FF, 0xB3B3B3, 0xD5D5D5, 0xF9FFFF,
        0xE96161, 0xAA6161, 0x81F661, 0x61B361, 0xF3EE61, 0xB3A161, 0xEEC261, 0xC27661,
    ]

    /// Colour names accepted by commands, mapped to palette entries.
    public static let namedIndices: [String: UInt8] = [
        "off": 0, "black": 0,
        "gray": 1, "grey": 1, "dim": 1, "dimwhite": 1,
        "white": 3,
        "red": 5,
        "orange": 9, "amber": 9,
        "yellow": 13,
        "lime": 17,
        "green": 21,
        "mint": 29,
        "teal": 33,
        "cyan": 37,
        "blue": 45,
        "purple": 49, "violet": 49,
        "magenta": 53,
        "pink": 57,
    ]

    public static func rgb(for index: UInt8) -> [UInt8] {
        guard index > 0 else { return [0, 0, 0] }
        let hex = rgbHexTable[Int(min(127, index))]
        return [UInt8((hex >> 16) & 0xFF), UInt8((hex >> 8) & 0xFF), UInt8(hex & 0xFF)]
    }

    /// Palette entry for an index (0–127), a colour name, or the entry nearest a `#RRGGBB` value.
    public static func parseIndex(_ raw: String) -> UInt8? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = UInt8(trimmed), index <= 127 { return index }
        let key = trimmed.lowercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
        if let named = namedIndices[key] { return named }
        guard let rgb = hexRGB(trimmed) else { return nil }
        return nearestIndex(rgb)
    }

    /// RGB for an index, a colour name, or an exact `#RRGGBB` value.
    public static func parseRGBBytes(_ raw: String) -> [UInt8]? {
        if let rgb = hexRGB(raw) { return rgb }
        return parseIndex(raw).map(rgb(for:))
    }

    static func hexRGB(_ raw: String) -> [UInt8]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let hex = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return [UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    public static func nearestIndex(_ rgb: [UInt8]) -> UInt8 {
        if rgb.allSatisfy({ $0 == 0 }) { return 0 }
        var best: UInt8 = 3
        var bestDistance = Int.max
        for index in 1..<128 {
            let candidate = Self.rgb(for: UInt8(index))
            let dr = Int(rgb[0]) - Int(candidate[0])
            let dg = Int(rgb[1]) - Int(candidate[1])
            let db = Int(rgb[2]) - Int(candidate[2])
            let distance = 2 * dr * dr + 4 * dg * dg + 3 * db * db
            if distance < bestDistance {
                bestDistance = distance
                best = UInt8(index)
            }
        }
        return best
    }
}
