import Foundation
import OverlayCore

public enum APC64PadMode: UInt8, Codable, CaseIterable, Equatable {
    case session = 0
    case overview = 1
    case note = 2
    case chord = 3
    case noteConfig = 4
    case drum = 5
    case stepSeq = 6
    case stepSeqConfig = 7
    case project = 8
    case custom = 9
    case global = 10

    public var cliName: String {
        switch self {
        case .session: return "session"
        case .overview: return "overview"
        case .note: return "note"
        case .chord: return "chord"
        case .noteConfig: return "note-config"
        case .drum: return "drum"
        case .stepSeq: return "step-seq"
        case .stepSeqConfig: return "step-seq-config"
        case .project: return "project"
        case .custom: return "custom"
        case .global: return "global"
        }
    }

    public var displayName: String {
        switch self {
        case .session: return "SESSION"
        case .overview: return "OVERVIEW"
        case .note: return "NOTE"
        case .chord: return "CHORD"
        case .noteConfig: return "NOTE CONFIG"
        case .drum: return "DRUM"
        case .stepSeq: return "STEP SEQ"
        case .stepSeqConfig: return "STEP SEQ CONFIG"
        case .project: return "PROJECT"
        case .custom: return "CUSTOM"
        case .global: return "GLOBAL"
        }
    }

    public var controlID: String? {
        switch self {
        case .session, .overview: return "session"
        case .note, .noteConfig, .drum: return "note"
        case .chord: return "chord"
        case .stepSeq, .stepSeqConfig: return "step-seq"
        case .project: return "project"
        case .custom, .global: return "custom"
        }
    }

    public static func parse(_ raw: String) -> APC64PadMode? {
        switch raw.lowercased() {
        case "session": return .session
        case "overview": return .overview
        case "note": return .note
        case "chord": return .chord
        case "drum": return .drum
        case "step-seq", "step", "stepseq": return .stepSeq
        case "project": return .project
        case "custom": return .custom
        default: return nil
        }
    }
}

public struct APC64Identity: Codable, Equatable {
    public let firmware: String
    public let serial: String
}

public struct APC64GlobalSettings: Codable, Equatable {
    public var rawBytes: [UInt8]

    public init(rawBytes: [UInt8]) {
        self.rawBytes = rawBytes
    }

    public var deviceMode: UInt8 {
        get { rawBytes.count > 20 ? rawBytes[20] : 0 }
        set { if rawBytes.count > 20 { rawBytes[20] = newValue } }
    }
    public var deviceModeName: String { deviceMode == 0 ? "ableton-live" : "standalone" }

    public var standaloneSync: UInt8 {
        get { rawBytes.count > 21 ? rawBytes[21] : 0 }
        set { if rawBytes.count > 21 { rawBytes[21] = newValue } }
    }
    public var standaloneSyncName: String {
        switch standaloneSync {
        case 0: return "internal"
        case 1: return "usb"
        case 2: return "din"
        default: return "unknown(\(standaloneSync))"
        }
    }

    public var syncOutMask: UInt8 {
        get { rawBytes.count > 22 ? rawBytes[22] : 0 }
        set { if rawBytes.count > 22 { rawBytes[22] = newValue } }
    }

    public var ledLevel: UInt8 {
        get { rawBytes.count > 55 ? rawBytes[55] : 3 }
        set { if rawBytes.count > 55 { rawBytes[55] = min(3, newValue) } }
    }
    public var ledPercent: Int {
        switch ledLevel {
        case 0: return 25
        case 1: return 50
        case 2: return 75
        default: return 100
        }
    }

    public var cvSources: [UInt8] { rawBytes.count >= 31 ? Array(rawBytes[23..<31]) : [] }
    public var cvChannels: [UInt8] { rawBytes.count >= 39 ? Array(rawBytes[31..<39]) : [] }
    public var drumNotes: [UInt8] { rawBytes.count >= 55 ? Array(rawBytes[39..<55]) : [] }

    public func jsonObject() -> [String: Any] {
        [
            "deviceMode": deviceModeName,
            "deviceModeRaw": Int(deviceMode),
            "standaloneSync": standaloneSyncName,
            "syncOutMask": Int(syncOutMask),
            "syncOutUSB": (syncOutMask & 0x01) != 0,
            "syncOutMIDI": (syncOutMask & 0x02) != 0,
            "ledLevel": Int(ledLevel),
            "ledPercent": ledPercent,
            "cvSources": cvSources.map(Int.init),
            "cvChannels": cvChannels.map(Int.init),
            "drumNotes": drumNotes.map(Int.init),
            "rawHex": APC64Protocol.hexString(rawBytes),
        ]
    }

    public mutating func applySetting(key: String, value: String) -> Result<Void, Error> {
        guard rawBytes.count == 56 else {
            return .failure(CmdError("global settings block must be 56 bytes"))
        }
        let k = key.lowercased()
        let v = value.lowercased()
        switch k {
        case "device-mode", "devicemode", "mode":
            if v == "ableton" || v == "ableton-live" || v == "0" { deviceMode = 0 }
            else if v == "standalone" || v == "1" { deviceMode = 1 }
            else { return .failure(CmdError("device-mode must be ableton|standalone")) }
        case "sync", "standalone-sync":
            if v == "internal" || v == "int" || v == "0" { standaloneSync = 0 }
            else if v == "usb" || v == "1" { standaloneSync = 1 }
            else if v == "din" || v == "midi" || v == "2" { standaloneSync = 2 }
            else { return .failure(CmdError("sync must be internal|usb|din")) }
        case "sync-out-usb":
            guard let flag = Self.parseBool(v) else { return .failure(CmdError("sync-out-usb must be on|off|0|1")) }
            syncOutMask = flag ? (syncOutMask | 0x01) : (syncOutMask & ~0x01)
        case "sync-out-midi":
            guard let flag = Self.parseBool(v) else { return .failure(CmdError("sync-out-midi must be on|off|0|1")) }
            syncOutMask = flag ? (syncOutMask | 0x02) : (syncOutMask & ~0x02)
        case "led-level", "led", "brightness":
            switch v {
            case "0", "25", "25%": ledLevel = 0
            case "1", "50", "50%": ledLevel = 1
            case "2", "75", "75%": ledLevel = 2
            case "3", "100", "100%": ledLevel = 3
            default: return .failure(CmdError("led-level must be 25|50|75|100 or 0..3"))
            }
        default:
            if k.hasPrefix("drum:"), let idx = Int(k.dropFirst(5)), (1...16).contains(idx) {
                guard let note = ChordRecognizer.parseNoteNumber(value) else {
                    return .failure(CmdError("invalid MIDI note for \(key): \(value)"))
                }
                rawBytes[39 + idx - 1] = note
            } else if k.hasPrefix("cv-source:"), let idx = Int(k.dropFirst(10)), (1...8).contains(idx) {
                guard let src = UInt8(value), src <= 31 else {
                    return .failure(CmdError("invalid cv-source for \(key): \(value)"))
                }
                rawBytes[23 + idx - 1] = src
            } else if k.hasPrefix("cv-channel:"), let idx = Int(k.dropFirst(11)), (1...8).contains(idx) {
                guard let ch = UInt8(value), (1...16).contains(ch) else {
                    return .failure(CmdError("cv-channel must be 1..16"))
                }
                rawBytes[31 + idx - 1] = ch
            } else {
                return .failure(CmdError("unknown global setting key: \(key)"))
            }
        }
        return .success(())
    }

    private static func parseBool(_ value: String) -> Bool? {
        switch value {
        case "1", "true", "on", "yes": return true
        case "0", "false", "off", "no": return false
        default: return nil
        }
    }
}

public struct APC64ProjectPad: Equatable {
    public let index: Int // 0 = bottom-left .. 63 = top-right
    public var noteInOctave: UInt8
    public var polyAftertouch: Bool
    public var channel: UInt8
    public var octave: UInt8
    public var restRGB: [UInt8]
    public var pressedRGB: [UInt8]
    public var outputMask: UInt8
    public var reserved: UInt8

    public var midiNote: Int { Int(octave) * 12 + Int(noteInOctave) }
    public var controlID: String { APC64Protocol.padControlID(forHardwareIndex: index) }

    public func jsonObject() -> [String: Any] {
        [
            "index": index,
            "controlId": controlID,
            "noteInOctave": Int(noteInOctave),
            "octave": Int(octave),
            "midiNote": midiNote,
            "channel": Int(channel),
            "polyAftertouch": polyAftertouch,
            "restRGB": restRGB.map(Int.init),
            "pressedRGB": pressedRGB.map(Int.init),
            "outputMask": Int(outputMask),
        ]
    }
}

public struct APC64ProjectStrip: Equatable {
    public let index: Int // 0..7 -> hardware strips 1..8
    public var resolution: UInt8 // 1 = 7-bit, 2 = 14-bit
    public var ccMSB: UInt8
    public var ccLSB: UInt8
    public var reserved3: UInt8
    public var channel: UInt8
    public var reserved5: UInt8
    public var barRGB: [UInt8]
    public var indicatorRGB: [UInt8]
    public var outputMask: UInt8
    public var bipolar: Bool

    public var controlID: String { APC64Protocol.stripControlID(forHardwareIndex: index) }

    public func jsonObject() -> [String: Any] {
        [
            "index": index + 1,
            "controlId": controlID,
            "resolution": resolution == 2 ? "14-bit" : "7-bit",
            "ccMSB": Int(ccMSB),
            "ccLSB": Int(ccLSB),
            "channel": Int(channel),
            "barRGB": barRGB.map(Int.init),
            "indicatorRGB": indicatorRGB.map(Int.init),
            "outputMask": Int(outputMask),
            "bipolar": bipolar,
        ]
    }
}

public struct APC64Project: Equatable {
    public let slot: UInt8
    public var rawBytes: [UInt8] // 880 bytes: 64*12 pads + 8*14 strips

    public init(slot: UInt8, rawBytes: [UInt8]) {
        self.slot = slot
        self.rawBytes = rawBytes
    }

    public var pads: [APC64ProjectPad] {
        guard rawBytes.count >= 64 * 12 else { return [] }
        return (0..<64).map { i in
            let o = i * 12
            return APC64ProjectPad(
                index: i,
                noteInOctave: rawBytes[o],
                polyAftertouch: rawBytes[o + 1] != 0,
                channel: rawBytes[o + 2],
                octave: rawBytes[o + 3],
                restRGB: [rawBytes[o + 4], rawBytes[o + 5], rawBytes[o + 6]],
                pressedRGB: [rawBytes[o + 7], rawBytes[o + 8], rawBytes[o + 9]],
                outputMask: rawBytes[o + 10],
                reserved: rawBytes[o + 11]
            )
        }
    }

    public var strips: [APC64ProjectStrip] {
        let base = 64 * 12
        guard rawBytes.count >= base + 8 * 14 else { return [] }
        return (0..<8).map { i in
            let o = base + i * 14
            return APC64ProjectStrip(
                index: i,
                resolution: rawBytes[o],
                ccMSB: rawBytes[o + 1],
                ccLSB: rawBytes[o + 2],
                reserved3: rawBytes[o + 3],
                channel: rawBytes[o + 4],
                reserved5: rawBytes[o + 5],
                barRGB: [rawBytes[o + 6], rawBytes[o + 7], rawBytes[o + 8]],
                indicatorRGB: [rawBytes[o + 9], rawBytes[o + 10], rawBytes[o + 11]],
                outputMask: rawBytes[o + 12],
                bipolar: rawBytes[o + 13] != 0
            )
        }
    }

    public func jsonObject() -> [String: Any] {
        [
            "slot": Int(slot),
            "isLiveEditBuffer": slot == 0,
            "pads": pads.map { $0.jsonObject() },
            "strips": strips.map { $0.jsonObject() },
            "rawHex": APC64Protocol.hexString(rawBytes),
        ]
    }

    /// Patches only the requested fields on a single pad record (0..63), preserving unknown byte b11 and all other controls.
    public mutating func patchPad(hardwareIndex: Int, patch: ProjectPadPatch) {
        guard (0..<64).contains(hardwareIndex), rawBytes.count >= 880 else { return }
        let o = hardwareIndex * 12
        if let note = patch.midiNote {
            rawBytes[o] = note % 12
            rawBytes[o + 3] = note / 12
        }
        if let aftertouch = patch.polyAftertouch {
            rawBytes[o + 1] = aftertouch ? 1 : 0
        }
        if let channel = patch.channel {
            rawBytes[o + 2] = channel
        }
        if let rgb = patch.restRGB, rgb.count == 3 {
            rawBytes[o + 4] = rgb[0]
            rawBytes[o + 5] = rgb[1]
            rawBytes[o + 6] = rgb[2]
        }
        if let rgb = patch.pressedRGB, rgb.count == 3 {
            rawBytes[o + 7] = rgb[0]
            rawBytes[o + 8] = rgb[1]
            rawBytes[o + 9] = rgb[2]
        }
        if let outputs = patch.outputMask {
            rawBytes[o + 10] = outputs
        }
    }

    /// Patches only the requested fields on a single touch strip record (1..8), preserving reserved bytes b3 and b5.
    public mutating func patchStrip(stripNumber: Int, patch: ProjectStripPatch) {
        let idx = stripNumber - 1
        guard (0..<8).contains(idx), rawBytes.count >= 880 else { return }
        let o = 64 * 12 + idx * 14
        if let res = patch.resolution { rawBytes[o] = res }
        if let cc = patch.ccMSB { rawBytes[o + 1] = cc }
        if let lsb = patch.ccLSB { rawBytes[o + 2] = lsb }
        if let ch = patch.channel { rawBytes[o + 4] = ch }
        if let rgb = patch.barRGB, rgb.count == 3 {
            rawBytes[o + 6] = rgb[0]; rawBytes[o + 7] = rgb[1]; rawBytes[o + 8] = rgb[2]
        }
        if let rgb = patch.indicatorRGB, rgb.count == 3 {
            rawBytes[o + 9] = rgb[0]; rawBytes[o + 10] = rgb[1]; rawBytes[o + 11] = rgb[2]
        }
        if let outputs = patch.outputMask { rawBytes[o + 12] = outputs }
        if let bipolar = patch.bipolar { rawBytes[o + 13] = bipolar ? 1 : 0 }
    }
}

public struct ProjectPadPatch: Equatable {
    public var midiNote: UInt8?
    public var polyAftertouch: Bool?
    public var channel: UInt8?
    public var restRGB: [UInt8]?
    public var pressedRGB: [UInt8]?
    public var outputMask: UInt8?

    public static func parseFlags(_ args: [String]) -> Result<ProjectPadPatch, Error> {
        var patch = ProjectPadPatch()
        var i = 0
        while i < args.count {
            let arg = args[i]
            guard i + 1 < args.count else { return .failure(CmdError("missing value for \(arg)")) }
            let val = args[i + 1]
            switch arg {
            case "--note":
                guard let n = ChordRecognizer.parseNoteNumber(val) else { return .failure(CmdError("invalid --note: \(val)")) }
                patch.midiNote = n
            case "--channel":
                guard let ch = UInt8(val), (1...16).contains(ch) else { return .failure(CmdError("--channel must be 1..16")) }
                patch.channel = ch
            case "--aftertouch":
                let lower = val.lowercased()
                if ["1", "on", "true", "yes"].contains(lower) { patch.polyAftertouch = true }
                else if ["0", "off", "false", "no"].contains(lower) { patch.polyAftertouch = false }
                else { return .failure(CmdError("--aftertouch must be on|off")) }
            case "--rest-color", "--color":
                guard let rgb = APC64Palette.parseRGBBytes(val) else { return .failure(CmdError("invalid color: \(val)")) }
                patch.restRGB = rgb
            case "--pressed-color":
                guard let rgb = APC64Palette.parseRGBBytes(val) else { return .failure(CmdError("invalid color: \(val)")) }
                patch.pressedRGB = rgb
            case "--outputs":
                guard let m = UInt8(val), m <= 7 else { return .failure(CmdError("--outputs must be 0..7")) }
                patch.outputMask = m
            default:
                return .failure(CmdError("unknown option: \(arg)"))
            }
            i += 2
        }
        return .success(patch)
    }
}

public struct ProjectStripPatch: Equatable {
    public var resolution: UInt8?
    public var ccMSB: UInt8?
    public var ccLSB: UInt8?
    public var channel: UInt8?
    public var barRGB: [UInt8]?
    public var indicatorRGB: [UInt8]?
    public var outputMask: UInt8?
    public var bipolar: Bool?

    public static func parseFlags(_ args: [String]) -> Result<ProjectStripPatch, Error> {
        var patch = ProjectStripPatch()
        var i = 0
        while i < args.count {
            let arg = args[i]
            guard i + 1 < args.count else { return .failure(CmdError("missing value for \(arg)")) }
            let val = args[i + 1]
            switch arg {
            case "--resolution":
                if val == "7" || val == "7-bit" || val == "1" { patch.resolution = 1 }
                else if val == "14" || val == "14-bit" || val == "2" { patch.resolution = 2 }
                else { return .failure(CmdError("--resolution must be 7|14")) }
            case "--cc":
                guard let c = UInt8(val), c <= 127 else { return .failure(CmdError("--cc must be 0..127")) }
                patch.ccMSB = c
            case "--lsb":
                guard let c = UInt8(val), c <= 127 else { return .failure(CmdError("--lsb must be 0..127")) }
                patch.ccLSB = c
            case "--channel":
                guard let ch = UInt8(val), (1...16).contains(ch) else { return .failure(CmdError("--channel must be 1..16")) }
                patch.channel = ch
            case "--bar-color", "--color":
                guard let rgb = APC64Palette.parseRGBBytes(val) else { return .failure(CmdError("invalid color: \(val)")) }
                patch.barRGB = rgb
            case "--indicator-color":
                guard let rgb = APC64Palette.parseRGBBytes(val) else { return .failure(CmdError("invalid color: \(val)")) }
                patch.indicatorRGB = rgb
            case "--outputs":
                guard let m = UInt8(val), m <= 7 else { return .failure(CmdError("--outputs must be 0..7")) }
                patch.outputMask = m
            case "--bipolar":
                let lower = val.lowercased()
                if ["1", "on", "true", "yes"].contains(lower) { patch.bipolar = true }
                else if ["0", "off", "false", "no"].contains(lower) { patch.bipolar = false }
                else { return .failure(CmdError("--bipolar must be on|off")) }
            default:
                return .failure(CmdError("unknown option: \(arg)"))
            }
            i += 2
        }
        return .success(patch)
    }
}

public enum DecodedHardwareMessage: Equatable {
    case controlPress(controlID: String, velocity: UInt8)
    case controlRelease(controlID: String)
    case stripValue(stripIndex: Int, controlID: String, value14Bit: UInt16)
    case encoderTurn(delta: Int)
    case noteOn(channel: UInt8, note: UInt8, velocity: UInt8)
    case noteOff(channel: UInt8, note: UInt8, velocity: UInt8)
    case polyAftertouch(channel: UInt8, note: UInt8, pressure: UInt8)
    case controlChange(channel: UInt8, controller: UInt8, value: UInt8)
    case pitchBend(channel: UInt8, value14Bit: UInt16)
    case padModeReport(APC64PadMode)
    case identityReply(APC64Identity)
    case globalSettingsReply(APC64GlobalSettings)
    case projectReply(APC64Project)
    case rawSysEx(bytes: [UInt8])
    case otherMIDI(status: UInt8, data1: UInt8, data2: UInt8)
}

/// Akai APC64 MIDI & SysEx protocol codec (verified against firmware 1.2.1.6 spec).
public enum APC64Protocol {
    public static let manufacturerID: UInt8 = 0x47
    public static let deviceID: UInt8 = 0x00
    public static let productID: UInt8 = 0x53

    // MARK: - 7-bit packing (Projects 0x13/0x14 & Global Settings 0x17/0x18)

    public static func pack7(_ raw: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(raw.count + (raw.count + 6) / 7)
        var i = 0
        while i < raw.count {
            let groupEnd = min(i + 7, raw.count)
            var highBits: UInt8 = 0
            var chunk: [UInt8] = []
            chunk.reserveCapacity(groupEnd - i)
            for j in 0..<(groupEnd - i) {
                let byte = raw[i + j]
                if (byte & 0x80) != 0 {
                    highBits |= (1 << UInt8(j))
                }
                chunk.append(byte & 0x7F)
            }
            out.append(highBits)
            out.append(contentsOf: chunk)
            i = groupEnd
        }
        return out
    }

    public static func unpack7(_ packed: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity((packed.count * 7) / 8 + 1)
        var i = 0
        while i < packed.count {
            let highBits = packed[i]
            i += 1
            for j in 0..<7 {
                guard i < packed.count else { break }
                let low = packed[i] & 0x7F
                let msb: UInt8 = ((highBits >> UInt8(j)) & 0x01) != 0 ? 0x80 : 0x00
                out.append(low | msb)
                i += 1
            }
        }
        return out
    }

    // MARK: - SysEx Framing

    public static func akaiSysEx(command: UInt8, payload: [UInt8]) -> [UInt8] {
        let lenHi = UInt8((payload.count >> 7) & 0x7F)
        let lenLo = UInt8(payload.count & 0x7F)
        var bytes: [UInt8] = [0xF0, manufacturerID, deviceID, productID, command, lenHi, lenLo]
        bytes.append(contentsOf: payload)
        bytes.append(0xF7)
        return bytes
    }

    public static let identityRequest: [UInt8] = [0xF0, 0x7E, 0x7F, 0x06, 0x01, 0xF7]
    public static let dawModeEnable: [UInt8] = akaiSysEx(command: 0x1C, payload: [0x01])
    public static let dawModeDisable: [UInt8] = akaiSysEx(command: 0x1C, payload: [0x00])
    public static let drumModeDisable: [UInt8] = akaiSysEx(command: 0x1B, payload: [0x00])

    public static func padModeRequest(_ mode: APC64PadMode) -> [UInt8] {
        akaiSysEx(command: 0x19, payload: [mode.rawValue])
    }

    public static func oledText(row: UInt8, text: String) -> [UInt8] {
        let ascii = text.prefix(14).unicodeScalars.map { scalar -> UInt8 in
            let v = scalar.value
            return (v >= 0x20 && v <= 0x7E) ? UInt8(v) : 0x20
        }
        var payload: [UInt8] = [row & 0x7F]
        payload.append(contentsOf: ascii)
        payload.append(0x00)
        return akaiSysEx(command: 0x10, payload: payload)
    }

    public static func oledBacklight(color: UInt8) -> [UInt8] {
        [0xB0, 0x59, color & 0x7F]
    }

    public static func globalSettingsReadRequest() -> [UInt8] {
        akaiSysEx(command: 0x17, payload: [])
    }

    public static func encodeGlobalSettings(_ settings: APC64GlobalSettings) -> [UInt8] {
        akaiSysEx(command: 0x18, payload: pack7(settings.rawBytes))
    }

    public static func projectReadRequest(slot: UInt8) -> [UInt8] {
        akaiSysEx(command: 0x13, payload: [min(24, slot)])
    }

    public static func encodeProject(_ project: APC64Project) -> [UInt8] {
        var payload: [UInt8] = [min(24, project.slot)]
        payload.append(contentsOf: pack7(project.rawBytes))
        return akaiSysEx(command: 0x14, payload: payload)
    }

    // MARK: - Control <-> MIDI Note/CC Mapping

    /// Hardware pad index 0 = bottom-left (pad:8,1), 63 = top-right (pad:1,8).
    public static func padControlID(forHardwareIndex index: Int) -> String {
        let clamped = max(0, min(63, index))
        let rowFromBottom = clamped / 8
        let col = (clamped % 8) + 1
        let rowFromTop = 8 - rowFromBottom
        return "pad:\(rowFromTop),\(col)"
    }

    public static func hardwarePadIndex(row: Int, column: Int) -> UInt8? {
        guard (1...8).contains(row), (1...8).contains(column) else { return nil }
        let rowFromBottom = 8 - row
        return UInt8(rowFromBottom * 8 + (column - 1))
    }

    public static func stripControlID(forHardwareIndex index: Int) -> String {
        let clamped = max(0, min(7, index))
        return clamped < 4 ? "strip:left:\(clamped + 1)" : "strip:right:\(clamped - 3)"
    }

    public static func dawNoteToControlID(_ note: UInt8) -> String? {
        switch note {
        case 0...63:
            return padControlID(forHardwareIndex: Int(note))
        case 64...71:
            return "track-control:\(Int(note) - 63)"
        case 72: return "tempo"
        case 73: return "clear"
        case 74: return "duplicate"
        case 75: return "quantize"
        case 76: return "fixed-length"
        case 77: return "undo"
        case 82...89:
            return stripControlID(forHardwareIndex: Int(note) - 82)
        case 90: return "encoder"
        case 91: return "play"
        case 92: return "record"
        case 93: return "stop"
        case 94: return "down"
        case 95: return "up"
        case 96: return "left"
        case 97: return "right"
        case 100...107:
            return "track:\(Int(note) - 99)"
        case 108: return "track-record"
        case 109: return "track-mute"
        case 110: return "track-solo"
        case 111: return "track-stop"
        case 112...119:
            return "scene:\(Int(note) - 111)"
        case 120: return "shift"
        case 121: return "device"
        case 122: return "volume"
        case 123: return "pan"
        case 124: return "send"
        case 125: return "channel-strip"
        case 126: return "off"
        default:
            return nil
        }
    }

    public static func controlIDToDAWNote(_ id: String) -> (note: UInt8, isRGB: Bool)? {
        let normalizedID = ControlID.normalize(id) ?? id
        if normalizedID.hasPrefix("pad:") {
            let parts = normalizedID.dropFirst(4).split(separator: ",")
            if parts.count == 2, let r = Int(parts[0]), let c = Int(parts[1]), let idx = hardwarePadIndex(row: r, column: c) {
                return (idx, true)
            }
            return nil
        }
        if normalizedID.hasPrefix("track-control:"), let n = Int(normalizedID.dropFirst(14)), (1...8).contains(n) {
            return (UInt8(63 + n), true)
        }
        if normalizedID.hasPrefix("track:"), let n = Int(normalizedID.dropFirst(6)), (1...8).contains(n) {
            return (UInt8(99 + n), true)
        }
        if normalizedID.hasPrefix("scene:"), let n = Int(normalizedID.dropFirst(6)), (1...8).contains(n) {
            return (UInt8(111 + n), false)
        }
        let table: [String: UInt8] = [
            "tempo": 72, "clear": 73, "duplicate": 74, "quantize": 75, "fixed-length": 76, "undo": 77,
            "encoder": 90, "play": 91, "record": 92, "stop": 93,
            "down": 94, "up": 95, "left": 96, "right": 97,
            "track-record": 108, "track-mute": 109, "track-solo": 110, "track-stop": 111,
            "shift": 120, "device": 121, "volume": 122, "pan": 123, "send": 124, "channel-strip": 125, "off": 126,
        ]
        if let note = table[normalizedID] {
            return (note, false)
        }
        return nil
    }

    public static func controlLEDMessage(id: String, color: UInt8, behavior: UInt8 = 6) -> [UInt8]? {
        guard let mapped = controlIDToDAWNote(id) else { return nil }
        if mapped.isRGB {
            return [0x90 | (behavior & 0x0F), mapped.note, color & 0x7F]
        } else {
            // Single-LED button: off = ch 0 vel 0; states 1..16 = ch (state-1) vel 1
            if color == 0 {
                return [0x90, mapped.note, 0x00]
            }
            let ch = min(15, behavior)
            return [0x90 | ch, mapped.note, 0x01]
        }
    }

    public static func stripLEDModeMessage(strip: Int, mode: UInt8) -> [UInt8]? {
        guard (1...8).contains(strip) else { return nil }
        return [0xB0, UInt8(103 + strip), min(4, mode)]
    }

    public static func stripLEDColorMessage(strip: Int, color: UInt8) -> [UInt8]? {
        guard (1...8).contains(strip) else { return nil }
        return [0xB0, UInt8(111 + strip), color & 0x7F]
    }

    public static func stripPositionMessage(strip: Int, value14Bit: UInt16) -> [UInt8]? {
        guard (1...8).contains(strip) else { return nil }
        let clamped = min(16383, value14Bit)
        let lsb = UInt8(clamped & 0x7F)
        let msb = UInt8((clamped >> 7) & 0x7F)
        return [0xE0 | UInt8(strip - 1), lsb, msb]
    }

    // MARK: - Incoming Message Decoders

    public static func decodeSysEx(_ bytes: [UInt8]) -> DecodedHardwareMessage {
        guard bytes.first == 0xF0, bytes.last == 0xF7 else {
            return .rawSysEx(bytes: bytes)
        }

        // Universal Device Inquiry reply: F0 7E <dev> 06 02 47 53 00 19 <fw0..3> 00..00 <serial> F7
        if bytes.count >= 15,
           bytes[1] == 0x7E,
           bytes[3] == 0x06,
           bytes[4] == 0x02,
           bytes[5] == manufacturerID,
           bytes[6] == productID {
            let fw = "\(bytes[9]).\(bytes[10]).\(bytes[11]).\(bytes[12])"
            let serialSlice = bytes.count > 19 ? bytes[18..<(bytes.count - 1)] : bytes[13..<(bytes.count - 1)]
            let serialBytes = serialSlice.filter { $0 >= 0x20 && $0 <= 0x7E }
            let serial = String(bytes: serialBytes, encoding: .ascii) ?? ""
            return .identityReply(APC64Identity(firmware: fw, serial: serial))
        }

        // Akai APC64 SysEx: F0 47 00 53 <cmd> <len_hi> <len_lo> <payload...> F7
        if bytes.count >= 8,
           bytes[1] == manufacturerID,
           bytes[3] == productID {
            let cmd = bytes[4]
            let declaredLen = (Int(bytes[5]) << 7) | Int(bytes[6])
            let payload = Array(bytes[7..<(bytes.count - 1)])
            guard payload.count >= declaredLen || cmd == 0x19 else {
                return .rawSysEx(bytes: bytes)
            }
            switch cmd {
            case 0x19 where payload.count >= 1:
                if let mode = APC64PadMode(rawValue: payload[0]) {
                    return .padModeReport(mode)
                }
            case 0x18 where payload.count >= 1:
                let raw = unpack7(payload)
                return .globalSettingsReply(APC64GlobalSettings(rawBytes: raw))
            case 0x14 where payload.count >= 2:
                let slot = payload[0]
                let raw = unpack7(Array(payload.dropFirst()))
                return .projectReply(APC64Project(slot: slot, rawBytes: raw))
            default:
                break
            }
        }

        return .rawSysEx(bytes: bytes)
    }

    public static func decodeChannelMessage(bytes: [UInt8], isDAWPort: Bool) -> DecodedHardwareMessage? {
        guard !bytes.isEmpty else { return nil }
        let status = bytes[0]
        let kind = status & 0xF0
        let channel = (status & 0x0F) + 1
        let d1 = bytes.count > 1 ? bytes[1] : 0
        let d2 = bytes.count > 2 ? bytes[2] : 0

        if isDAWPort {
            switch kind {
            case 0x90:
                if let controlID = dawNoteToControlID(d1) {
                    return d2 == 0 ? .controlRelease(controlID: controlID) : .controlPress(controlID: controlID, velocity: d2)
                }
            case 0x80:
                if let controlID = dawNoteToControlID(d1) {
                    return .controlRelease(controlID: controlID)
                }
            case 0xB0:
                if d1 == 0x5A {
                    // Encoder turn: 1..63 clockwise, 127..65 counter-clockwise
                    let delta = d2 < 64 ? Int(d2) : Int(d2) - 128
                    return .encoderTurn(delta: delta)
                }
            case 0xE0:
                if (1...8).contains(channel) {
                    let val = UInt16(d1) | (UInt16(d2) << 7)
                    return .stripValue(stripIndex: Int(channel), controlID: stripControlID(forHardwareIndex: Int(channel) - 1), value14Bit: val)
                }
            default:
                break
            }
        }

        switch kind {
        case 0x80:
            return .noteOff(channel: channel, note: d1, velocity: d2)
        case 0x90:
            return d2 == 0 ? .noteOff(channel: channel, note: d1, velocity: 0) : .noteOn(channel: channel, note: d1, velocity: d2)
        case 0xA0:
            return .polyAftertouch(channel: channel, note: d1, pressure: d2)
        case 0xB0:
            return .controlChange(channel: channel, controller: d1, value: d2)
        case 0xE0:
            let val = UInt16(d1) | (UInt16(d2) << 7)
            return .pitchBend(channel: channel, value14Bit: val)
        default:
            return .otherMIDI(status: status, data1: d1, data2: d2)
        }
    }

    public static func parseHex(_ text: String) -> [UInt8]? {
        let tokens = text
            .replacingOccurrences(of: ",", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
        if tokens.count == 1, tokens[0].count > 2, tokens[0].count % 2 == 0 {
            let s = String(tokens[0])
            var out: [UInt8] = []
            var idx = s.startIndex
            while idx < s.endIndex {
                let next = s.index(idx, offsetBy: 2)
                guard let byte = UInt8(s[idx..<next], radix: 16) else { return nil }
                out.append(byte)
                idx = next
            }
            return out
        }
        var out: [UInt8] = []
        for token in tokens {
            let cleaned = token.hasPrefix("0x") || token.hasPrefix("0X") ? String(token.dropFirst(2)) : String(token)
            guard let byte = UInt8(cleaned, radix: 16) else { return nil }
            out.append(byte)
        }
        return out.isEmpty ? nil : out
    }

    public static func hexString(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
