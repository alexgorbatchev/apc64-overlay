import Foundation
import OverlayCore

/// Launchpad Pro [MK3] layouts as numbered by the select-layout command (Programmer's
/// Reference p7). The device reports a layout change whenever the view changes.
public enum LaunchpadLayout: UInt8, CaseIterable, Equatable {
    case session = 0x00
    case fader = 0x01
    case chord = 0x02
    case custom = 0x03
    case note = 0x04
    case scaleSettings = 0x05
    case sequencerSettings = 0x06
    case sequencerSteps = 0x07
    case sequencerVelocity = 0x08
    case sequencerPatternSettings = 0x09
    case sequencerProbability = 0x0A
    case sequencerMutation = 0x0B
    case sequencerMicroStep = 0x0C
    case sequencerProjects = 0x0D
    case sequencerPatterns = 0x0E
    case sequencerTempo = 0x0F
    case sequencerSwing = 0x10
    case programmer = 0x11
    case settings = 0x12
    case customSettings = 0x13

    /// CLI and `state` name, e.g. `sequencer-steps`.
    public var cliName: String {
        switch self {
        case .session: return "session"
        case .fader: return "fader"
        case .chord: return "chord"
        case .custom: return "custom"
        case .note: return "note"
        case .scaleSettings: return "scale-settings"
        case .sequencerSettings: return "sequencer-settings"
        case .sequencerSteps: return "sequencer"
        case .sequencerVelocity: return "sequencer-velocity"
        case .sequencerPatternSettings: return "sequencer-pattern-settings"
        case .sequencerProbability: return "sequencer-probability"
        case .sequencerMutation: return "sequencer-mutation"
        case .sequencerMicroStep: return "sequencer-micro-step"
        case .sequencerProjects: return "projects"
        case .sequencerPatterns: return "sequencer-patterns"
        case .sequencerTempo: return "sequencer-tempo"
        case .sequencerSwing: return "sequencer-swing"
        case .programmer: return "programmer"
        case .settings: return "settings"
        case .customSettings: return "custom-settings"
        }
    }

    public static func parse(_ raw: String) -> LaunchpadLayout? {
        allCases.first { $0.cliName == raw.lowercased() }
    }

    /// The front-panel mode button lit while this layout shows (none for menus).
    public var modeButton: String? {
        switch self {
        case .session, .fader: return "session"
        case .note: return "note"
        case .chord: return "chord"
        case .custom, .customSettings: return "custom"
        case .sequencerProjects: return "projects"
        case .sequencerSettings, .sequencerSteps, .sequencerVelocity, .sequencerPatternSettings, .sequencerProbability,
             .sequencerMutation, .sequencerMicroStep, .sequencerPatterns, .sequencerTempo, .sequencerSwing:
            return "sequencer"
        case .scaleSettings, .programmer, .settings: return nil
        }
    }

    /// Whether pads in this layout report their position (Programmer on the MIDI port,
    /// Session on the DAW port) rather than playing musical notes.
    public var padsReportPositions: Bool {
        self == .programmer || self == .session
    }
}

/// How a palette-lit LED behaves (Programmer's Reference p8, p11): note/CC channel 1, 2 or 3.
public enum LaunchpadLightBehavior: UInt8, Equatable {
    case steady = 0
    case flash = 1
    case pulse = 2

    public static func parse(_ raw: String) -> LaunchpadLightBehavior? {
        switch raw.lowercased() {
        case "steady", "static", "solid", "0": return .steady
        case "flash", "flashing", "1": return .flash
        case "pulse", "pulsing", "2": return .pulse
        default: return nil
        }
    }
}

/// A decoded message from one of the Launchpad's USB MIDI ports.
public enum LaunchpadMessage: Equatable {
    case identity(firmware: String, bootloader: Bool)
    case layout(LaunchpadLayout, page: UInt8)
    case noteOn(channel: UInt8, note: UInt8, velocity: UInt8)
    case noteOff(channel: UInt8, note: UInt8)
    case controlChange(channel: UInt8, controller: UInt8, value: UInt8)
    case polyAftertouch(channel: UInt8, note: UInt8, pressure: UInt8)
    case channelPressure(channel: UInt8, pressure: UInt8)
    case sysEx([UInt8])
}

public enum LaunchpadProtocol {
    /// Novation SysEx header for the Launchpad Pro [MK3].
    public static let header: [UInt8] = [0xF0, 0x00, 0x20, 0x29, 0x02, 0x0E]

    public static let identityRequest: [UInt8] = [0xF0, 0x7E, 0x7F, 0x06, 0x01, 0xF7]

    static func sysEx(_ body: [UInt8]) -> [UInt8] {
        header + body + [0xF7]
    }

    /// DAW mode on or off (`10 <0|1>`); software sends off on exit.
    public static func dawMode(_ on: Bool) -> [UInt8] { sysEx([0x10, on ? 1 : 0]) }

    /// Programmer mode on or off (`0E <0|1>`); off returns to Live mode.
    public static func programmerMode(_ on: Bool) -> [UInt8] { sysEx([0x0E, on ? 1 : 0]) }

    /// Select a layout and page (`00 <layout> <page> 00`).
    public static func selectLayout(_ layout: LaunchpadLayout, page: UInt8 = 0) -> [UInt8] {
        sysEx([0x00, layout.rawValue, page & 0x7F, 0x00])
    }

    public static let layoutRequest: [UInt8] = header + [0x00, 0xF7]

    /// Palette lighting: pads by note, buttons by CC, on channel 1–3 for steady, flash, pulse.
    public static func paletteLight(index: UInt8, isPad: Bool, color: UInt8, behavior: LaunchpadLightBehavior) -> [UInt8] {
        let status: UInt8 = (isPad ? 0x90 : 0xB0) | behavior.rawValue
        return [status, index & 0x7F, color & 0x7F]
    }

    /// Direct RGB lighting via SysEx (`03 03 <index> <r> <g> <b>`), each channel 0–127.
    /// Accepts 8-bit colour values and halves them.
    public static func rgbLights(_ lights: [(index: UInt8, rgb: [UInt8])]) -> [UInt8] {
        var body: [UInt8] = [0x03]
        for light in lights.prefix(106) {
            body += [0x03, light.index & 0x7F] + light.rgb.prefix(3).map { $0 >> 1 }
        }
        return sysEx(body)
    }

    public static func decode(_ message: [UInt8]) -> LaunchpadMessage? {
        guard let status = message.first else { return nil }
        if status == 0xF0 {
            return decodeSysEx(message)
        }
        let channel = (status & 0x0F) + 1
        switch status & 0xF0 {
        case 0x90 where message.count >= 3:
            return message[2] == 0 ? .noteOff(channel: channel, note: message[1]) : .noteOn(channel: channel, note: message[1], velocity: message[2])
        case 0x80 where message.count >= 3:
            return .noteOff(channel: channel, note: message[1])
        case 0xB0 where message.count >= 3:
            return .controlChange(channel: channel, controller: message[1], value: message[2])
        case 0xA0 where message.count >= 3:
            return .polyAftertouch(channel: channel, note: message[1], pressure: message[2])
        case 0xD0 where message.count >= 2:
            return .channelPressure(channel: channel, pressure: message[1])
        default:
            return nil
        }
    }

    static func decodeSysEx(_ bytes: [UInt8]) -> LaunchpadMessage {
        // Universal Device Inquiry reply: F0 7E <id> 06 02 00 20 29 13 <01|11> 00 00 <v1 v2 v3 v4> F7
        if bytes.count >= 17, bytes[1] == 0x7E, bytes[3] == 0x06, bytes[4] == 0x02,
           Array(bytes[5...7]) == [0x00, 0x20, 0x29], bytes[8] == 0x13 {
            let version = bytes[12...15].map { String($0) }.joined()
            return .identity(firmware: version, bootloader: bytes[9] == 0x11)
        }
        // Layout report: header 00 <layout> [<page> [00]] F7. The report's exact bytes are not
        // documented; the select-layout form is assumed.
        if bytes.count >= 9, Array(bytes.prefix(6)) == header, bytes[6] == 0x00,
           let layout = LaunchpadLayout(rawValue: bytes[7]) {
            let page = bytes.count >= 10 && bytes[8] != 0xF7 ? bytes[8] : 0
            return .layout(layout, page: page)
        }
        return .sysEx(bytes)
    }
}
