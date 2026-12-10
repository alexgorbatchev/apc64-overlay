import Foundation
import LaunchpadKit
import OverlayCore

/// Device commands available while the Launchpad Pro [MK3] is the active device.
enum LaunchpadCommand: Equatable {
    case claim
    case release
    case mode(LaunchpadModeRequest)
    case led(controlID: String, color: UInt8, behavior: LaunchpadLightBehavior)
    case rgb(controlID: String, rgb: [UInt8])
    case ledClear
    case identity
    case rawMIDI([UInt8], portHint: String?)
    case rawSysEx([UInt8])

    /// Commands that exist only on the APC64 and are refused while the Launchpad is active.
    static let apc64Only: Set<String> = [
        "oled", "oled-color", "strip-led", "global", "global-set", "project", "project-pad", "project-strip",
        "backup", "write-global", "write-project",
    ]

    /// Parses a Launchpad device command, or returns `nil` when `arguments` is not one (shared
    /// commands such as `show` or `manual` are handled by the session).
    static func parse(_ arguments: [String]) -> Result<LaunchpadCommand, Error>? {
        guard let name = arguments.first else { return nil }
        let args = Array(arguments.dropFirst())
        switch name {
        case "claim":
            return .success(.claim)
        case "release":
            return .success(.release)
        case "identity":
            return .success(.identity)
        case "led-clear":
            return .success(.ledClear)
        case "mode":
            guard args.count == 1, let request = LaunchpadModeRequest.parse(args[0]) else {
                let names = (["live", "programmer"] + LaunchpadLayout.allCases.map(\.cliName)).joined(separator: "|")
                return .failure(CmdError("usage: mode <\(names)>"))
            }
            return .success(.mode(request))
        case "led":
            guard (2...3).contains(args.count) else {
                return .failure(CmdError("usage: led <ctrl> <0..127|name|#hex> [steady|flash|pulse]"))
            }
            guard let id = LaunchpadControls.normalize(args[0]), LaunchpadControls.index(for: id) != nil else {
                return .failure(CmdError("control has no LED: \(args[0])"))
            }
            guard let color = LaunchpadPalette.parseIndex(args[1]) else {
                return .failure(CmdError("invalid color: \(args[1])"))
            }
            let behavior = args.count == 3 ? LaunchpadLightBehavior.parse(args[2]) : .steady
            guard let behavior else { return .failure(CmdError("behavior must be steady, flash or pulse")) }
            return .success(.led(controlID: id, color: color, behavior: behavior))
        case "rgb":
            guard args.count == 2 else { return .failure(CmdError("usage: rgb <ctrl> <#RRGGBB|name|0..127>")) }
            guard let id = LaunchpadControls.normalize(args[0]), LaunchpadControls.index(for: id) != nil else {
                return .failure(CmdError("control has no LED: \(args[0])"))
            }
            guard let rgb = LaunchpadPalette.parseRGBBytes(args[1]) else { return .failure(CmdError("invalid color: \(args[1])")) }
            return .success(.rgb(controlID: id, rgb: rgb))
        case "raw-midi":
            let hex = args.filter { !$0.hasPrefix("--") }
            guard let bytes = parseHex(hex.joined(separator: " ")), (1...3).contains(bytes.count) else {
                return .failure(CmdError("usage: raw-midi <1..3 hex bytes>"))
            }
            return .success(.rawMIDI(bytes, portHint: nil))
        case "raw-sysex":
            guard let bytes = parseHex(args.joined(separator: " ")), bytes.first == 0xF0, bytes.last == 0xF7 else {
                return .failure(CmdError("usage: raw-sysex <F0 ... F7 hex bytes>"))
            }
            return .success(.rawSysEx(bytes))
        default:
            return nil
        }
    }

    static func parseHex(_ raw: String) -> [UInt8]? {
        let tokens = raw.replacingOccurrences(of: ",", with: " ").split(whereSeparator: \.isWhitespace)
        guard !tokens.isEmpty else { return nil }
        var bytes: [UInt8] = []
        for token in tokens {
            let clean = token.hasPrefix("0x") || token.hasPrefix("0X") ? String(token.dropFirst(2)) : String(token)
            guard let value = UInt8(clean, radix: 16) else { return nil }
            bytes.append(value)
        }
        return bytes
    }
}

/// `mode` targets: a layout, Programmer mode, or back to Live mode.
enum LaunchpadModeRequest: Equatable {
    case live
    case programmer
    case layout(LaunchpadLayout)

    static func parse(_ raw: String) -> LaunchpadModeRequest? {
        switch raw.lowercased() {
        case "live", "standalone": return .live
        case "programmer": return .programmer
        default: return LaunchpadLayout.parse(raw).map { .layout($0) }
        }
    }
}
