import Foundation

/// An LED command the app sent on the DAW port and therefore knows the device shows
/// (while the device is in Session view, where the host draws the lights).
public struct LEDCommand: Equatable {
    public var color: UInt8
    public var behavior: UInt8

    public init(color: UInt8, behavior: UInt8) {
        self.color = color
        self.behavior = behavior
    }
}

/// A light the HUD mirrors because it is certain the device shows it: host-drawn Session
/// lights the app sent, or Custom-mode pad colours from the loaded project (slot 0).
public struct DeviceLight: Equatable {
    public enum Source: String {
        case host
        case project
    }

    public enum Animation: Equatable {
        case steady
        /// Smooth brightness pulse with the given period in seconds.
        case pulse(Double)
        /// On/off blink with the given period in seconds.
        case blink(Double)
    }

    public var rgb: [UInt8]
    public var behavior: UInt8
    public var source: Source

    public init(rgb: [UInt8], behavior: UInt8, source: Source) {
        self.rgb = rgb
        self.behavior = behavior
        self.source = source
    }

    /// Brightness of behaviour codes 0–6 (10%, 25%, 50%, 60%, 75%, 90%, full); pulse and blink
    /// codes run at full brightness.
    public var level: Double {
        let steps = [0.10, 0.25, 0.50, 0.60, 0.75, 0.90, 1.0]
        return behavior < 7 ? steps[Int(behavior)] : 1.0
    }

    /// Codes 7–10 pulse at 1/16, 1/8, 1/4, 1/2 notes and 11–15 blink at 1/24, 1/16, 1/8, 1/4,
    /// 1/2 notes. The device syncs them to tempo; the HUD assumes 120 BPM (a half note = 1 s).
    public var animation: Animation {
        switch behavior {
        case 7...10:
            let notes = [1.0 / 16, 1.0 / 8, 1.0 / 4, 1.0 / 2]
            return .pulse(notes[Int(behavior) - 7] * 2)
        case 11...15:
            let notes = [1.0 / 24, 1.0 / 16, 1.0 / 8, 1.0 / 4, 1.0 / 2]
            return .blink(notes[Int(behavior) - 11] * 2)
        default:
            return .steady
        }
    }

    public var hex: String {
        String(format: "#%02X%02X%02X", rgb[0], rgb[1], rgb[2])
    }

    /// Single-colour buttons have no RGB; the HUD draws them in a neutral lit white.
    public static let singleLEDColor: [UInt8] = [255, 236, 200]
}
