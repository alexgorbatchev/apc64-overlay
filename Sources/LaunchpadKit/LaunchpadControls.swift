import Foundation
import OverlayCore

/// Launchpad Pro [MK3] control IDs and their MIDI indices.
///
/// Novation numbers every lightable control `10 × row + column`, with row 1 the bottom pad
/// row and row 9 the top button row, column 0 the left buttons and column 9 the right ones;
/// the two rows under the grid are 101–108 (Track Select) and 1–8 (Track Controls)
/// (Programmer's Reference p9, p19). Control IDs follow the APC64 convention instead: pads
/// are `pad:<row>,<col>` with row 1 at the top. Setup has no MIDI index.
public enum LaunchpadControls {
    /// Top row, left to right: Shift, ◄, ►, the five mode buttons, Projects, and the logo LED.
    public static let topRow: [(id: String, index: UInt8, name: String)] = [
        ("shift", 90, "SHIFT"),
        ("left", 91, "LEFT"),
        ("right", 92, "RIGHT"),
        ("session", 93, "SESSION"),
        ("note", 94, "NOTE"),
        ("chord", 95, "CHORD"),
        ("custom", 96, "CUSTOM"),
        ("sequencer", 97, "SEQUENCER"),
        ("projects", 98, "PROJECTS"),
        ("logo", 99, "LOGO"),
    ]

    /// Left column, top to bottom.
    public static let leftColumn: [(id: String, index: UInt8, name: String)] = [
        ("up", 80, "UP"),
        ("down", 70, "DOWN"),
        ("clear", 60, "CLEAR"),
        ("duplicate", 50, "DUPLICATE"),
        ("quantise", 40, "QUANTISE"),
        ("fixed-length", 30, "FIXED LENGTH"),
        ("play", 20, "PLAY"),
        ("record", 10, "RECORD"),
    ]

    /// Track Control row labels, left to right (CC 1–8).
    public static let trackControlNames = ["RECORD ARM", "MUTE", "SOLO", "VOLUME", "PAN", "SENDS", "DEVICE", "STOP CLIP"]

    /// Accepted spellings that normalize to a canonical ID.
    static let aliases = ["quantize": "quantise", "seq": "sequencer", "step-seq": "sequencer", "project": "projects"]

    public static func padIndex(row: Int, column: Int) -> UInt8? {
        guard (1...8).contains(row), (1...8).contains(column) else { return nil }
        return UInt8(10 * (9 - row) + column)
    }

    /// MIDI index of a control, or `nil` for Setup and unknown IDs.
    public static func index(for id: String) -> UInt8? {
        guard let normalized = normalize(id) else { return nil }
        if let (row, col) = padCoordinates(normalized) {
            return padIndex(row: row, column: col)
        }
        if let entry = (topRow + leftColumn).first(where: { $0.id == normalized }) {
            return entry.index
        }
        if let n = numbered(normalized, prefix: "scene:") { return UInt8(10 * (9 - n) + 9) }
        if let n = numbered(normalized, prefix: "track:") { return UInt8(100 + n) }
        if let n = numbered(normalized, prefix: "track-control:") { return UInt8(n) }
        return nil
    }

    /// Whether a control is a pad (lit and read as a note) rather than a button (a CC).
    public static func isPad(_ id: String) -> Bool {
        padCoordinates(normalize(id) ?? id) != nil
    }

    /// Control ID for a MIDI index, as pads send notes and buttons send CCs.
    public static func controlID(forIndex index: UInt8) -> String? {
        let row = Int(index) / 10
        let col = Int(index) % 10
        switch index {
        case 1...8: return "track-control:\(index)"
        case 101...108: return "track:\(Int(index) - 100)"
        default: break
        }
        if (1...8).contains(row), (1...8).contains(col) {
            return "pad:\(9 - row),\(col)"
        }
        if let entry = (topRow + leftColumn).first(where: { $0.index == index }) {
            return entry.id
        }
        if (1...8).contains(row), col == 9 {
            return "scene:\(9 - row)"
        }
        return nil
    }

    public static func normalize(_ id: String) -> String? {
        let lower = id.lowercased()
        let canonical = aliases[lower] ?? lower
        if canonical == "none" || canonical == "setup" { return canonical }
        if let (row, col) = padCoordinates(canonical) { return "pad:\(row),\(col)" }
        if (topRow + leftColumn).contains(where: { $0.id == canonical }) { return canonical }
        for prefix in ["scene:", "track:", "track-control:"] where numbered(canonical, prefix: prefix) != nil {
            return canonical
        }
        return nil
    }

    public static func displayName(for id: String) -> String? {
        guard let normalized = normalize(id) else { return nil }
        if let (row, col) = padCoordinates(normalized) { return "PAD \(row),\(col)" }
        if let entry = (topRow + leftColumn).first(where: { $0.id == normalized }) { return entry.name }
        if let n = numbered(normalized, prefix: "scene:") { return "SCENE \(n)" }
        if let n = numbered(normalized, prefix: "track:") { return "TRACK \(n)" }
        if let n = numbered(normalized, prefix: "track-control:") { return trackControlNames[n - 1] }
        if normalized == "setup" { return "SETUP" }
        return nil
    }

    /// Row and column of a pad ID; negative values count from the bottom or right (`pad:-1,1`
    /// is the bottom-left pad), as on the APC64.
    static func padCoordinates(_ id: String) -> (Int, Int)? {
        guard id.hasPrefix("pad:") else { return nil }
        let parts = id.dropFirst(4).split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2, let rawRow = Int(parts[0]), let rawCol = Int(parts[1]) else { return nil }
        func axis(_ v: Int) -> Int? {
            if (1...8).contains(v) { return v }
            if (-8 ... -1).contains(v) { return 9 + v }
            return nil
        }
        guard let row = axis(rawRow), let col = axis(rawCol) else { return nil }
        return (row, col)
    }

    static func numbered(_ id: String, prefix: String) -> Int? {
        guard id.hasPrefix(prefix), let n = Int(id.dropFirst(prefix.count)), (1...8).contains(n) else { return nil }
        return n
    }
}
