import Foundation
import OverlayCore

public enum ControlID {
    public static let modes = ["session", "note", "chord", "step-seq", "project", "custom"]
    public static let transports = ["play", "stop", "record"]
    public static let tracks = (1...8).map { "track:\($0)" }
    public static let outer = [
        "device", "volume", "pan", "send", "channel-strip", "off",
        "tempo", "clear", "duplicate", "fixed-length", "quantize", "undo", "shift",
        "track-record", "track-mute", "track-solo", "track-stop",
        "left", "right", "up", "down", "encoder", "oled",
    ]

    public static func normalizePadAxis(_ value: Int) -> Int? {
        if (1...8).contains(value) { return value }
        if (-8 ... -1).contains(value) { return 9 + value }
        return nil
    }

    public static func normalizePad(_ id: String) -> String? {
        guard id.hasPrefix("pad:") else { return nil }
        let parts = id.dropFirst(4).split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let rawRow = Int(parts[0]),
              let rawCol = Int(parts[1]),
              let row = normalizePadAxis(rawRow),
              let col = normalizePadAxis(rawCol) else {
            return nil
        }
        return "pad:\(row),\(col)"
    }

    public static func pad(_ id: String) -> Bool {
        normalizePad(id) != nil
    }

    public static func numbered(_ id: String, prefix: String, range: ClosedRange<Int>) -> Bool {
        guard id.hasPrefix(prefix), let value = Int(id.dropFirst(prefix.count)) else { return false }
        return range.contains(value)
    }

    public static func normalize(_ id: String) -> String? {
        if let normalizedPad = normalizePad(id) {
            return normalizedPad
        }
        let isValid = id == "none"
            || modes.contains(id)
            || transports.contains(id)
            || tracks.contains(id)
            || numbered(id, prefix: "track-control:", range: 1...8)
            || outer.contains(id)
            || numbered(id, prefix: "strip:left:", range: 1...4)
            || numbered(id, prefix: "strip:right:", range: 1...4)
            || numbered(id, prefix: "scene:", range: 1...8)
        return isValid ? id : nil
    }

    public static func valid(_ id: String) -> Bool {
        normalize(id) != nil
    }

    public static func instruction(_ id: String) -> String {
        if id == "none" { return "No control selected" }
        if id.hasPrefix("pad:") { return "Press the highlighted pad" }
        return "Press the highlighted \(id.replacingOccurrences(of: "-", with: " ")) button"
    }
}
