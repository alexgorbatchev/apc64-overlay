import Foundation
import SwiftUI

/// Verified 128-entry Ableton/APC64 LED color palette (approximate sRGB values).
public enum APC64Palette {
    public static let rgbHexTable: [UInt32] = [
        0x000000, 0x1E1E1E, 0x7F7F7F, 0xFFFFFF, 0xFF4C4C, 0xFF0000, 0x590000, 0x190000,
        0xFFBD6C, 0xFF5400, 0x591D00, 0x271B00, 0xFFFF4C, 0xFFFF00, 0x595900, 0x191900,
        0x88FF4C, 0x54FF00, 0x1D5900, 0x142B00, 0x4CFF4C, 0x00FF00, 0x005900, 0x001900,
        0x4CFF5E, 0x00FF19, 0x00590D, 0x001902, 0x4CFF88, 0x00FF55, 0x00591D, 0x001F12,
        0x4CFFB7, 0x00FF99, 0x005935, 0x001912, 0x4CC3FF, 0x00A9FF, 0x004152, 0x001019,
        0x4C88FF, 0x0055FF, 0x001D59, 0x000819, 0x4C4CFF, 0x0000FF, 0x000059, 0x000019,
        0x874CFF, 0x5400FF, 0x190064, 0x0F0030, 0xFF4CFF, 0xFF00FF, 0x590059, 0x190019,
        0xFF4C87, 0xFF0054, 0x59001D, 0x220013, 0xFF1500, 0x993500, 0x795100, 0x436400,
        0x033900, 0x005735, 0x00547F, 0x0000FF, 0x00454F, 0x2500CC, 0x7F7F7F, 0x202020,
        0xFF0000, 0xBDFF2D, 0xAFED06, 0x64FF09, 0x108B00, 0x00FF87, 0x00A9FF, 0x002AFF,
        0x3F00FF, 0x7A00FF, 0xB21A7D, 0x402100, 0xFF4A00, 0x88E106, 0x72FF15, 0x00FF00,
        0x3BFF26, 0x59FF71, 0x38FFCC, 0x5B8AFF, 0x3151C6, 0x877FE9, 0xD31DFF, 0xFF005D,
        0xFF7F00, 0xB9B000, 0x90FF00, 0x835D07, 0x392B00, 0x144C10, 0x0D5038, 0x15152A,
        0x16205A, 0x693C1C, 0xA8000A, 0xDE513D, 0xD86A1C, 0xFFE126, 0x9EE12F, 0x67B50F,
        0x1E1E30, 0xDCFF6B, 0x80FFBD, 0x9A99FF, 0x8E66FF, 0x404040, 0x757575, 0xE0FFFF,
        0xA00000, 0x350000, 0x1AD000, 0x074200, 0xB9B000, 0x3F3100, 0xB35F00, 0x4B1502,
    ]

    public static let namedIndices: [String: UInt8] = [
        "off": 0, "black": 0,
        "dimwhite": 1, "dim": 1,
        "grey": 2, "gray": 2,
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

    public static func rgb(for index: UInt8) -> (r: UInt8, g: UInt8, b: UInt8) {
        let hex = rgbHexTable[Int(min(127, index))]
        return (UInt8((hex >> 16) & 0xFF), UInt8((hex >> 8) & 0xFF), UInt8(hex & 0xFF))
    }

    public static func swiftUIColor(for index: UInt8) -> Color {
        if index == 0 {
            return Color(white: 0.25)
        }
        let (r, g, b) = rgb(for: index)
        return Color(red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0)
    }

    public static func nearestIndex(r: UInt8, g: UInt8, b: UInt8) -> UInt8 {
        if r == 0 && g == 0 && b == 0 { return 0 }
        var bestIdx: UInt8 = 3
        var bestDist = Int.max
        for i in 1..<128 {
            let (pr, pg, pb) = rgb(for: UInt8(i))
            let dr = Int(r) - Int(pr)
            let dg = Int(g) - Int(pg)
            let db = Int(b) - Int(pb)
            // Weighted perceptual RGB distance
            let dist = dr * dr * 2 + dg * dg * 4 + db * db * 3
            if dist < bestDist {
                bestDist = dist
                bestIdx = UInt8(i)
            }
        }
        return bestIdx
    }

    public static func parseRGBBytes(_ raw: String) -> [UInt8]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let idx = UInt8(trimmed), idx <= 127 {
            let (r, g, b) = rgb(for: idx)
            return [r, g, b]
        }
        let normalized = trimmed.lowercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
        if let idx = namedIndices[normalized] {
            let (r, g, b) = rgb(for: idx)
            return [r, g, b]
        }
        let hex = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        if hex.count == 6, let value = UInt32(hex, radix: 16) {
            return [UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
        }
        return nil
    }

    /// Parses a palette index (0..127), a named color (e.g. "green", "dim white"), or a "#RRGGBB" hex string.
    public static func parseIndex(_ raw: String) -> UInt8? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let num = UInt8(trimmed), num <= 127 {
            return num
        }
        let key = trimmed.lowercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
        if let named = namedIndices[key] {
            return named
        }
        let hex = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        if hex.count == 6, let value = UInt32(hex, radix: 16) {
            let r = UInt8((value >> 16) & 0xFF)
            let g = UInt8((value >> 8) & 0xFF)
            let b = UInt8(value & 0xFF)
            return nearestIndex(r: r, g: g, b: b)
        }
        return nil
    }
}
