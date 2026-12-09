import AppKit
import Foundation
import SwiftUI

struct Target: Codable, Equatable {
    var id = "none"
    var instruction = "No control selected"
}

enum ProxyOwnership: String, Codable, Equatable {
    case activeDAW = "daw-host"
    case passive = "passive"
    case offline = "offline"

    var badgeLabel: String {
        switch self {
        case .activeDAW: return "DAW HOST"
        case .passive: return "PASSIVE"
        case .offline: return "OFFLINE"
        }
    }
}

struct APC64Event: Codable, Identifiable, Equatable {
    let seq: Int
    let time: Date
    let source: String
    let kind: String
    let controlId: String?
    let channel: Int?
    let note: Int?
    let controller: Int?
    let value: Int?
    let mode: String?
    let message: String

    var id: Int { seq }

    func jsonObject() -> [String: Any] {
        var obj: [String: Any] = [
            "seq": seq,
            "timestamp": ISO8601DateFormatter().string(from: time),
            "source": source,
            "kind": kind,
            "message": message,
        ]
        if let controlId { obj["controlId"] = controlId }
        if let channel { obj["channel"] = channel }
        if let note { obj["note"] = note }
        if let controller { obj["controller"] = controller }
        if let value { obj["value"] = value }
        if let mode { obj["mode"] = mode }
        return obj
    }
}

enum ControlID {
    static let modes = ["session", "note", "chord", "step-seq", "project", "custom"]
    static let transports = ["play", "stop", "record"]
    static let tracks = (1...8).map { "track:\($0)" }
    static let outer = [
        "device", "volume", "pan", "send", "channel-strip", "off",
        "tempo", "clear", "duplicate", "fixed-length", "quantize", "undo", "shift",
        "track-record", "track-mute", "track-solo", "track-stop",
        "left", "right", "up", "down", "encoder", "oled",
    ]

    static func normalizePadAxis(_ value: Int) -> Int? {
        if (1...8).contains(value) { return value }
        if (-8 ... -1).contains(value) { return 9 + value }
        return nil
    }

    static func normalizePad(_ id: String) -> String? {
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

    static func pad(_ id: String) -> Bool {
        normalizePad(id) != nil
    }

    static func numbered(_ id: String, prefix: String, range: ClosedRange<Int>) -> Bool {
        guard id.hasPrefix(prefix), let value = Int(id.dropFirst(prefix.count)) else { return false }
        return range.contains(value)
    }

    static func normalize(_ id: String) -> String? {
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

    static func valid(_ id: String) -> Bool {
        normalize(id) != nil
    }

    static func instruction(_ id: String) -> String {
        if id == "none" { return "No control selected" }
        if id.hasPrefix("pad:") { return "Press the highlighted pad" }
        return "Press the highlighted \(id.replacingOccurrences(of: "-", with: " ")) button"
    }
}

struct KeyValuePair: Equatable {
    let key: String
    let value: String
}

enum Command: Equatable {
    case highlight(String, String?)
    case show(SequenceStep)
    case seqStart(title: String, autoAdvance: Bool)
    case seqAdd(SequenceStep)
    case seqReplace(Int, SequenceStep)
    case seqRemove(Int)
    case step(Int)
    case nextStep
    case prevStep
    case clear
    case point(PointRequest)
    case pointClear
    case manual(ManualCommand)
    case windows(String?)
    case target
    case state
    case status
    case events(sinceSeq: Int?)
    case watch(sinceSeq: Int?, count: Int?)
    case activity
    case calibrateStart
    case calibrateSet(bottomLeft: UInt8, topRight: UInt8)
    case calibrateClear
    case claim
    case release
    case mode(APC64PadMode)
    case oled(row: UInt8, text: String)
    case oledColor(UInt8)
    case led(controlID: String, color: UInt8, behavior: UInt8)
    case ledClear
    case stripLED(strip: Int, mode: UInt8, color: UInt8?, value: UInt16?)
    case identity
    case globalSettings
    case globalSet([KeyValuePair])
    case project(slot: UInt8)
    case projectPad(slot: UInt8, padID: String, patch: ProjectPadPatch)
    case projectStrip(slot: UInt8, strip: Int, patch: ProjectStripPatch)
    case backup(allSlots: Bool)
    case writeGlobalHex([UInt8])
    case writeProjectHex(slot: UInt8, rawBytes: [UInt8])
    case rawMIDI([UInt8], portHint: String?)
    case rawSysEx([UInt8])

    static func parse(_ line: String) -> Result<Command, Error> {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(CmdError("empty command")) }

        // Lossless argv wire framing sent by CLI.run
        if trimmed.hasPrefix("["),
           let data = trimmed.data(using: .utf8),
           let argv = try? JSONSerialization.jsonObject(with: data) as? [String] {
            return parse(arguments: argv)
        }
        return parse(arguments: tokenize(trimmed))
    }

    static func parse(arguments: [String]) -> Result<Command, Error> {
        guard let name = arguments.first, !name.isEmpty else {
            return .failure(CmdError("empty command"))
        }
        let args = Array(arguments.dropFirst())
        let rest = args.joined(separator: " ").trimmingCharacters(in: .whitespaces)

        switch name {
        case "highlight":
            guard let id = args.first, !id.isEmpty else {
                return .failure(CmdError("usage: highlight <control-id> [instruction]"))
            }
            let instruction = args.count > 1 ? args.dropFirst().joined(separator: " ") : nil
            return .success(.highlight(id, instruction))
        case "show":
            guard !args.isEmpty else {
                return .failure(CmdError("usage: show <control...> [--hold <ctrl>] [--color <c>] [--oled <txt>] [--text <txt>] [--expect <txt>]"))
            }
            switch SequenceStep.parseFlags(args, stepIndex: 1) {
            case .success(let step): return .success(.show(step))
            case .failure(let err): return .failure(err)
            }
        case "seq":
            return parseSeq(args)
        case "step":
            guard args.count == 1, let idx = Int(args[0]), idx >= 1 else {
                return .failure(CmdError("usage: step <1-based-index>"))
            }
            return .success(.step(idx))
        case "next":
            return .success(.nextStep)
        case "prev":
            return .success(.prevStep)
        case "clear":
            return .success(.clear)
        case "point":
            if args == ["clear"] {
                return .success(.pointClear)
            }
            return PointRequest.parse(args).map { .point($0) }
        case "manual":
            return ManualCommand.parse(args).map { .manual($0) }
        case "windows":
            guard args.count <= 1 else { return .failure(CmdError("usage: windows [app|window-id]")) }
            return .success(.windows(args.first))
        case "target":
            return .success(.target)
        case "state":
            return .success(.state)
        case "status":
            return .success(.status)
        case "events":
            if args.isEmpty { return .success(.events(sinceSeq: nil)) }
            guard args.count == 1, let seq = Int(args[0]), seq >= 0 else {
                return .failure(CmdError("usage: events [since-seq]"))
            }
            return .success(.events(sinceSeq: seq))
        case "watch":
            var sinceSeq: Int?
            var count: Int?
            var i = 0
            while i < args.count {
                switch args[i] {
                case "--from":
                    guard i + 1 < args.count, let v = Int(args[i + 1]), v >= 0 else {
                        return .failure(CmdError("usage: watch [--from <seq>] [--count <N>]"))
                    }
                    sinceSeq = v; i += 2
                case "--count":
                    guard i + 1 < args.count, let v = Int(args[i + 1]), v >= 1 else {
                        return .failure(CmdError("usage: watch [--from <seq>] [--count <N>]"))
                    }
                    count = v; i += 2
                default:
                    return .failure(CmdError("unknown option: \(args[i])"))
                }
            }
            return .success(.watch(sinceSeq: sinceSeq, count: count))
        case "calibrate":
            guard let sub = args.first else {
                return .failure(CmdError("usage: calibrate <start|set <bottom-left-note> <top-right-note>|clear>"))
            }
            switch sub {
            case "start": return .success(.calibrateStart)
            case "clear": return .success(.calibrateClear)
            case "set":
                guard args.count == 3,
                      let bl = ChordRecognizer.parseNoteNumber(args[1]),
                      let tr = ChordRecognizer.parseNoteNumber(args[2]),
                      tr > bl else {
                    return .failure(CmdError("usage: calibrate set <bottom-left-note> <top-right-note>"))
                }
                return .success(.calibrateSet(bottomLeft: bl, topRight: tr))
            default:
                return .failure(CmdError("usage: calibrate <start|set <bl> <tr>|clear>"))
            }
        case "activity":
            return .success(.activity)
        case "claim":
            return .success(.claim)
        case "release":
            return .success(.release)
        case "mode":
            guard let parsed = APC64PadMode.parse(rest) else {
                return .failure(CmdError("usage: mode <session|overview|note|chord|drum|step-seq|project|custom>"))
            }
            return .success(.mode(parsed))
        case "oled":
            guard let rowStr = args.first, let row = UInt8(rowStr), row <= 1 else {
                return .failure(CmdError("usage: oled <0|1> <text>"))
            }
            let text = args.count > 1 ? args.dropFirst().joined(separator: " ") : ""
            return .success(.oled(row: row, text: text))
        case "oled-color":
            guard args.count == 1, let color = APC64Palette.parseIndex(args[0]) else {
                return .failure(CmdError("usage: oled-color <0..127|name|#RRGGBB>"))
            }
            return .success(.oledColor(color))
        case "led":
            guard args.count >= 2, args.count <= 3, let color = APC64Palette.parseIndex(args[1]) else {
                return .failure(CmdError("usage: led <control-id> <0..127|name|#RRGGBB> [behavior 0..15]"))
            }
            let behavior: UInt8
            if args.count == 3 {
                guard let b = UInt8(args[2]), b <= 15 else {
                    return .failure(CmdError("behavior must be 0..15"))
                }
                behavior = b
            } else {
                behavior = 6
            }
            return .success(.led(controlID: args[0], color: color, behavior: behavior))
        case "led-clear":
            return .success(.ledClear)
        case "strip-led":
            guard args.count >= 2, args.count <= 4,
                  let strip = Int(args[0]), (1...8).contains(strip),
                  let mode = UInt8(args[1]), mode <= 4 else {
                return .failure(CmdError("usage: strip-led <1..8> <mode 0..4> [color] [value 0..16383]"))
            }
            var color: UInt8?
            var value: UInt16?
            if args.count >= 3 {
                guard let c = APC64Palette.parseIndex(args[2]) else { return .failure(CmdError("invalid color: \(args[2])")) }
                color = c
            }
            if args.count == 4 {
                guard let v = UInt16(args[3]), v <= 16383 else { return .failure(CmdError("value must be 0..16383")) }
                value = v
            }
            return .success(.stripLED(strip: strip, mode: mode, color: color, value: value))
        case "identity":
            return .success(.identity)
        case "global":
            return .success(.globalSettings)
        case "global-set":
            guard !args.isEmpty else {
                return .failure(CmdError("usage: global-set <key=value> ... (e.g. led-level=100 sync=usb)"))
            }
            var pairs: [KeyValuePair] = []
            for item in args {
                let kv = item.split(separator: "=", maxSplits: 1).map(String.init)
                guard kv.count == 2, !kv[0].isEmpty, !kv[1].isEmpty else {
                    return .failure(CmdError("expected key=value pair, got: \(item)"))
                }
                pairs.append(KeyValuePair(key: kv[0], value: kv[1]))
            }
            return .success(.globalSet(pairs))
        case "project":
            guard args.count == 1, let slot = UInt8(args[0]), slot <= 24 else {
                return .failure(CmdError("usage: project <0..24>"))
            }
            return .success(.project(slot: slot))
        case "project-pad":
            guard args.count >= 3,
                  let slot = UInt8(args[0]), slot <= 24,
                  let padID = ControlID.normalizePad(args[1]) else {
                return .failure(CmdError("usage: project-pad <0..24> <pad:r,c> [--note <C4|60>] [--channel <1..16>] [--aftertouch <on|off>] [--color <c>] [--pressed-color <c>] [--outputs <0..7>]"))
            }
            switch ProjectPadPatch.parseFlags(Array(args.dropFirst(2))) {
            case .success(let patch): return .success(.projectPad(slot: slot, padID: padID, patch: patch))
            case .failure(let err): return .failure(err)
            }
        case "project-strip":
            guard args.count >= 3,
                  let slot = UInt8(args[0]), slot <= 24,
                  let strip = Int(args[1]), (1...8).contains(strip) else {
                return .failure(CmdError("usage: project-strip <0..24> <1..8> [--cc <0..127>] [--lsb <0..127>] [--channel <1..16>] [--resolution <7|14>] [--color <c>] [--indicator-color <c>] [--bipolar <on|off>]"))
            }
            switch ProjectStripPatch.parseFlags(Array(args.dropFirst(2))) {
            case .success(let patch): return .success(.projectStrip(slot: slot, strip: strip, patch: patch))
            case .failure(let err): return .failure(err)
            }
        case "backup":
            let allSlots = args.contains("--all")
            return .success(.backup(allSlots: allSlots))
        case "write-global":
            guard let bytes = APC64Protocol.parseHex(rest), bytes.count == 56 else {
                return .failure(CmdError("usage: write-global <56 raw hex bytes>"))
            }
            return .success(.writeGlobalHex(bytes))
        case "write-project":
            guard args.count >= 2,
                  let slot = UInt8(args[0]), slot <= 24,
                  let bytes = APC64Protocol.parseHex(args.dropFirst().joined(separator: " ")), bytes.count == 880 else {
                return .failure(CmdError("usage: write-project <0..24> <880 raw hex bytes>"))
            }
            return .success(.writeProjectHex(slot: slot, rawBytes: bytes))
        case "raw-midi":
            guard let bytes = APC64Protocol.parseHex(rest), (1...3).contains(bytes.count) else {
                return .failure(CmdError("usage: raw-midi <1..3 hex bytes>"))
            }
            return .success(.rawMIDI(bytes, portHint: nil))
        case "raw-sysex":
            guard let bytes = APC64Protocol.parseHex(rest), bytes.first == 0xF0, bytes.last == 0xF7 else {
                return .failure(CmdError("usage: raw-sysex <F0 ... F7 hex bytes>"))
            }
            return .success(.rawSysEx(bytes))
        default:
            return .failure(CmdError("unknown command: \(name)"))
        }
    }

    private static func parseSeq(_ args: [String]) -> Result<Command, Error> {
        guard let sub = args.first else {
            return .failure(CmdError("usage: seq <start|add|replace|remove> ..."))
        }
        let subArgs = Array(args.dropFirst())
        switch sub {
        case "start":
            var titleParts: [String] = []
            var autoAdvance = false
            for arg in subArgs {
                if arg == "--auto-advance" {
                    autoAdvance = true
                } else if arg.hasPrefix("--") {
                    return .failure(CmdError("unknown option: \(arg)"))
                } else {
                    titleParts.append(arg)
                }
            }
            let title = titleParts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            return .success(.seqStart(title: title.isEmpty ? "GUIDED SEQUENCE" : title, autoAdvance: autoAdvance))
        case "add":
            guard !subArgs.isEmpty else {
                return .failure(CmdError("usage: seq add <control...> [--hold <ctrl>] [--color <c>] [--oled <txt>] [--text <txt>] [--expect <txt>]"))
            }
            switch SequenceStep.parseFlags(subArgs) {
            case .success(let step): return .success(.seqAdd(step))
            case .failure(let err): return .failure(err)
            }
        case "replace":
            guard let idxStr = subArgs.first, let idx = Int(idxStr), idx >= 1, subArgs.count > 1 else {
                return .failure(CmdError("usage: seq replace <1..N> <control...> [--hold ...] [--color ...] [--oled ...] [--text ...] [--expect ...]"))
            }
            switch SequenceStep.parseFlags(Array(subArgs.dropFirst()), stepIndex: idx) {
            case .success(let step): return .success(.seqReplace(idx, step))
            case .failure(let err): return .failure(err)
            }
        case "remove":
            guard subArgs.count == 1, let idx = Int(subArgs[0]), idx >= 1 else {
                return .failure(CmdError("usage: seq remove <1..N>"))
            }
            return .success(.seqRemove(idx))
        default:
            return .failure(CmdError("unknown seq subcommand: \(sub) (expected start, add, replace, or remove)"))
        }
    }

    private static func tokenize(_ line: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quote: Character?
        var escaping = false

        for ch in line {
            if escaping {
                current.append(ch)
                escaping = false
                continue
            }
            if ch == "\\" && quote != "'" {
                escaping = true
                continue
            }
            if let q = quote {
                if ch == q {
                    quote = nil
                } else {
                    current.append(ch)
                }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                continue
            }
            if ch.isWhitespace {
                if !current.isEmpty {
                    tokens.append(current)
                    current.removeAll(keepingCapacity: true)
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }
}

struct CmdError: Error, LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Response {
    case ok
    case json(Any)
    /// Raw text for agents (e.g. manual pages), cheaper to read than JSON-escaped strings.
    case plain(String)
    case error(String)

    func text() -> String {
        switch self {
        case .ok:
            return "ok"
        case .plain(let text):
            return text
        case .error(let m):
            return "error: \(m)"
        case .json(let value):
            guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
                  let str = String(data: data, encoding: .utf8) else {
                return "{}"
            }
            return str
        }
    }
}

/// Transport abstraction so OverlayModel is 100% unit-testable without real CoreMIDI hardware.
protocol APC64Transport: AnyObject {
    @discardableResult func sendChannelMIDI(_ bytes: [UInt8], portHint: String?) -> Bool
    @discardableResult func sendSysEx(_ bytes: [UInt8], portHint: String?) -> Bool
}

extension MIDIObserver: APC64Transport {}

@MainActor
final class OverlayModel: ObservableObject {
    @Published private(set) var target = Target()
    @Published private(set) var sequence: TutorSequence?
    @Published private(set) var ownership: ProxyOwnership = .offline
    @Published private(set) var deviceMode: APC64PadMode?
    @Published private(set) var identity: APC64Identity?
    @Published private(set) var globalSettings: APC64GlobalSettings?
    @Published private(set) var cachedProjects: [UInt8: APC64Project] = [:]
    @Published private(set) var heldControls: Set<String> = []
    @Published private(set) var heldNotes: Set<UInt8> = []
    @Published private(set) var currentChord: ChordMatch?
    @Published private(set) var chordTrail: [String] = []
    @Published private(set) var noteCalibration: NoteCalibration?
    @Published private(set) var calibrationPhase: CalibrationPhase = .idle
    @Published private(set) var calibratedHeldPads: Set<String> = []
    @Published private(set) var stripValues: [Int: Double] = [:]
    @Published private(set) var stripLEDModes: [Int: UInt8] = [:]
    @Published private(set) var stripLEDColors: [Int: UInt8] = [:]
    @Published private(set) var oledLines: [Int: String] = [:]
    @Published private(set) var inputPorts: [String] = []
    @Published private(set) var outputPorts: [String] = []
    @Published private(set) var events: [APC64Event] = []
    @Published private(set) var screenMarkers: [ScreenMarker] = []
    @Published private(set) var manualView: ManualView?
    /// LEDs the app lit on the DAW port, by control ID; the device shows them in Session view.
    @Published private(set) var appLEDs: [String: LEDCommand] = [:]
    /// Slot 0 (the live edit buffer, i.e. the loaded project) read since entering Custom view.
    @Published private(set) var customProject: APC64Project?
    /// Custom-view pads held now, resolved from Custom-port notes through `customProject`.
    @Published private(set) var customHeldPads: Set<String> = []
    let screenEnvironment: ScreenEnvironment
    let manual: ManualLibrary
    let uiState: UIStateStore
    private var manualAnchor: (page: Int, highlights: [CGRect], caption: String?)?

    var allHeldControlsForHUD: Set<String> {
        heldControls.union(calibratedHeldPads).union(customHeldPads)
    }

    /// Lights the HUD can mirror with certainty, by control ID. In Session view the device
    /// shows exactly the LEDs the host (this app) sent; in Custom view it shows the loaded
    /// project's rest colours, and pressed colours while a pad is held. Every other view
    /// draws its own pads, which the device never reports, so nothing is mirrored there.
    var deviceLights: [String: DeviceLight] {
        switch deviceMode {
        case .session?:
            guard ownership == .activeDAW else { return [:] }
            var lights: [String: DeviceLight] = [:]
            for (id, led) in appLEDs {
                guard let mapped = APC64Protocol.controlIDToDAWNote(id) else { continue }
                let (r, g, b) = APC64Palette.rgb(for: led.color)
                let rgb = mapped.isRGB ? [r, g, b] : DeviceLight.singleLEDColor
                lights[id] = DeviceLight(rgb: rgb, behavior: led.behavior, source: .host)
            }
            return lights
        case .custom?:
            guard let project = customProject else { return [:] }
            var lights: [String: DeviceLight] = [:]
            for pad in project.pads {
                let rgb = customHeldPads.contains(pad.controlID) ? pad.pressedRGB : pad.restRGB
                guard rgb.contains(where: { $0 > 0 }) else { continue }
                lights[pad.controlID] = DeviceLight(rgb: rgb, behavior: 6, source: .project)
            }
            return lights
        default:
            return [:]
        }
    }

    /// Resends every LED the app lit. The device wipes host-drawn Session lights whenever it
    /// leaves Session view, so they are redrawn each time it comes back.
    private func repaintAppLEDs() {
        guard ownership == .activeDAW, let transport else { return }
        for (id, led) in appLEDs.sorted(by: { $0.key < $1.key }) {
            if let msg = APC64Protocol.controlLEDMessage(id: id, color: led.color, behavior: led.behavior) {
                _ = transport.sendChannelMIDI(msg, portHint: "DAW")
            }
        }
    }

    /// Applies a pad-view change, whether the device reported it or the app requested it.
    private func enterDeviceMode(_ mode: APC64PadMode, requestedByHost: Bool) {
        let previous = deviceMode
        deviceMode = mode
        if previous != mode {
            calibratedHeldPads.removeAll()
            customHeldPads.removeAll()
        }
        switch mode {
        case .session:
            repaintAppLEDs()
            if requestedByHost {
                // A requested view is not reported back, so repaint once more after the
                // device has finished switching.
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    self?.repaintAppLEDs()
                }
            }
        case .custom:
            customProject = nil
            if ownership == .activeDAW {
                Task { [weak self] in
                    guard let self else { return }
                    _ = await self.readProjectRaw(slot: 0)
                }
            }
        default:
            break
        }
    }

    /// Custom-view pads are identified by the note and channel their project record sends;
    /// a note matching more than one pad is not shown, since the pressed pad is unknowable.
    private func customPad(note: UInt8, channel: UInt8) -> String? {
        guard deviceMode == .custom, let project = customProject else { return nil }
        let matches = project.pads.filter { $0.midiNote == Int(note) && $0.channel == channel }
        return matches.count == 1 ? matches[0].controlID : nil
    }

    var activeHoldControls: [String] {
        sequence?.currentStep?.hold ?? []
    }

    var activePrimaryControls: [String] {
        if let step = sequence?.currentStep {
            return step.controls
        }
        return target.id == "none" ? [] : [target.id]
    }

    var activeExpectedColor: String? {
        sequence?.currentStep?.expectedColor
    }

    var activeExpectedOled: String? {
        sequence?.currentStep?.expectedOled
    }

    var activeExpectedText: String? {
        sequence?.currentStep?.expectedText
    }

    var sourceCount: Int { inputPorts.count }
    var destinationCount: Int { outputPorts.count }
    var isConnected: Bool { !inputPorts.isEmpty || !outputPorts.isEmpty }
    var dawModeActive: Bool { ownership == .activeDAW }

    let runtimeDirectory: URL
    let backupsDirectory: URL
    private let autoClaimDAW: Bool
    private var server: SocketServer?
    private var midi: MIDIObserver?
    var transport: APC64Transport?
    var sysexTimeoutSeconds: Double = 1.5

    private var nextSeq = 1
    private var streamSubscribers: [SocketStreamClient] = []
    private var identityWaiters: [CheckedContinuation<APC64Identity?, Never>] = []
    private var globalWaiters: [CheckedContinuation<APC64GlobalSettings?, Never>] = []
    private var projectWaiters: [UInt8: [CheckedContinuation<APC64Project?, Never>]] = [:]

    init(
        startServices: Bool = true,
        autoClaimDAW: Bool = true,
        runtimeDirectory: URL? = nil,
        backupsDirectory: URL? = nil,
        screenEnvironment: ScreenEnvironment? = nil,
        manual: ManualLibrary? = nil,
        uiState: UIStateStore? = nil
    ) {
        self.screenEnvironment = screenEnvironment ?? SystemScreenEnvironment()
        self.manual = manual ?? ManualLibrary(directory: RuntimePaths.manualDirectory())
        // Only the running app persists layout; models built for tests stay in memory.
        self.uiState = uiState ?? (startServices ? UIStateStore(url: UIStateStore.defaultURL()) : .memory())
        self.runtimeDirectory = runtimeDirectory ?? RuntimePaths.directory()
        self.backupsDirectory = backupsDirectory ?? RuntimePaths.backupsDirectory()
        self.autoClaimDAW = autoClaimDAW
        if startServices {
            loadSavedCalibration()
        }
        guard startServices else { return }

        let observer = MIDIObserver(
            onMessage: { [weak self] incoming in
                Task { @MainActor in
                    self?.ingest(incoming)
                }
            },
            onPortsChanged: { [weak self] sources, destinations in
                Task { @MainActor in
                    self?.updatePorts(sources: sources, destinations: destinations)
                }
            }
        )
        midi = observer
        transport = observer
        observer.start()

        server = SocketServer(path: self.runtimeDirectory.appendingPathComponent("control.sock")) { [weak self] line in
            guard let self else { return .once(.error("overlay unavailable")) }
            return await self.handleSocketLine(line)
        }
        server?.start()
    }

    var socketPath: String {
        runtimeDirectory.appendingPathComponent("control.sock").path
    }

    func shutdown() {
        for sub in streamSubscribers {
            sub.close()
        }
        streamSubscribers.removeAll()
        if ownership == .activeDAW {
            _ = transport?.sendSysEx(APC64Protocol.dawModeDisable, portHint: "DAW")
            ownership = isConnected ? .passive : .offline
        }
        server?.stop()
        midi?.stop()
    }

    func updatePorts(sources: [String], destinations: [String]) {
        let wasConnected = isConnected
        inputPorts = sources
        outputPorts = destinations

        if !isConnected {
            ownership = .offline
            heldControls.removeAll()
            forgetDeviceViewState()
            return
        }

        if !wasConnected {
            // Query identity on first connect (read-only, non-disruptive)
            _ = transport?.sendSysEx(APC64Protocol.identityRequest, portHint: "DAW")
            if autoClaimDAW && !destinations.isEmpty {
                claimDAWMode()
            } else {
                ownership = .passive
            }
        } else if ownership == .offline {
            ownership = .passive
        }
    }

    @discardableResult
    func claimDAWMode() -> Bool {
        guard let transport, isConnected || !(transport is MIDIObserver) else { return false }
        let ok = transport.sendSysEx(APC64Protocol.dawModeEnable, portHint: "DAW")
        if ok {
            ownership = .activeDAW
            _ = transport.sendSysEx(APC64Protocol.identityRequest, portHint: "DAW")
            appendEvent(source: "Proxy", kind: "ownership", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Claimed DAW host mode")
        }
        return ok
    }

    @discardableResult
    func releaseDAWMode() -> Bool {
        guard let transport else { return false }
        let ok = transport.sendSysEx(APC64Protocol.dawModeDisable, portHint: "DAW")
        ownership = isConnected ? .passive : .offline
        heldControls.removeAll()
        forgetDeviceViewState()
        appendEvent(source: "Proxy", kind: "ownership", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Released DAW host mode")
        return ok
    }

    /// Leaving DAW mode or losing the device drops every host-drawn light, and the loaded
    /// project may change before the next connection.
    private func forgetDeviceViewState() {
        appLEDs.removeAll()
        customProject = nil
        customHeldPads.removeAll()
        calibratedHeldPads.removeAll()
    }

    func ingest(_ incoming: MIDIIncoming) {
        let src = shortPortName(incoming.source)
        switch incoming.message {
        case .controlPress(let id, let velocity):
            heldControls.insert(id)
            let label = FaceplateLayout.control(for: id)?.displayName ?? id.uppercased()
            appendEvent(source: src, kind: "press", controlId: id, channel: nil, note: nil, controller: nil, value: Int(velocity), mode: nil, message: "\(label) pressed")
            checkSequenceObservation(triggeredControl: id, mode: nil)

        case .controlRelease(let id):
            heldControls.remove(id)
            let label = FaceplateLayout.control(for: id)?.displayName ?? id.uppercased()
            appendEvent(source: src, kind: "release", controlId: id, channel: nil, note: nil, controller: nil, value: 0, mode: nil, message: "\(label) released")

        case .stripValue(let stripIndex, let controlID, let value14Bit):
            let norm = Double(value14Bit) / 16383.0
            stripValues[stripIndex] = norm
            let pct = Int((norm * 100.0).rounded())
            appendEvent(source: src, kind: "strip", controlId: controlID, channel: stripIndex, note: nil, controller: nil, value: Int(value14Bit), mode: nil, message: "STRIP \(stripIndex) = \(pct)%")
            checkSequenceObservation(triggeredControl: controlID, mode: nil)

        case .encoderTurn(let delta):
            let dir = delta >= 0 ? "+\(delta)" : "\(delta)"
            appendEvent(source: src, kind: "encoder", controlId: "encoder", channel: nil, note: nil, controller: 90, value: delta, mode: nil, message: "ENCODER \(dir)")
            checkSequenceObservation(triggeredControl: "encoder", mode: nil)

        case .noteOn(let ch, let note, let vel):
            let noteLabel = APC64Protocol.noteName(note)
            heldNotes.insert(note)
            updateChordState()
            var mappedPad: String?
            if src == "Custom" {
                mappedPad = customPad(note: note, channel: ch)
                if let mappedPad { customHeldPads.insert(mappedPad) }
            } else {
                mappedPad = handleIncomingNoteOnForCalibrationAndPads(note)
            }
            appendEvent(source: src, kind: "note-on", controlId: mappedPad, channel: Int(ch), note: Int(note), controller: nil, value: Int(vel), mode: nil, message: "Note On \(noteLabel) (\(note)) ch\(ch) v\(vel)")
            if let mappedPad {
                checkSequenceObservation(triggeredControl: mappedPad, mode: nil)
            }

        case .noteOff(let ch, let note, let vel):
            let noteLabel = APC64Protocol.noteName(note)
            heldNotes.remove(note)
            updateChordState()
            var releasedPad: String?
            if src == "Custom" {
                releasedPad = customPad(note: note, channel: ch)
                if let releasedPad { customHeldPads.remove(releasedPad) }
            } else if let cal = noteCalibration {
                let pads = cal.pads(forNote: note)
                pads.forEach { calibratedHeldPads.remove($0) }
                releasedPad = deviceMode == .note ? pads.first : nil
            }
            appendEvent(source: src, kind: "note-off", controlId: releasedPad, channel: Int(ch), note: Int(note), controller: nil, value: Int(vel), mode: nil, message: "Note Off \(noteLabel) (\(note)) ch\(ch)")

        case .polyAftertouch(let ch, let note, let pressure):
            let noteLabel = APC64Protocol.noteName(note)
            appendEvent(source: src, kind: "aftertouch", controlId: nil, channel: Int(ch), note: Int(note), controller: nil, value: Int(pressure), mode: nil, message: "AT \(noteLabel) ch\(ch) p\(pressure)")

        case .controlChange(let ch, let cc, let val):
            appendEvent(source: src, kind: "cc", controlId: nil, channel: Int(ch), note: nil, controller: Int(cc), value: Int(val), mode: nil, message: "CC \(cc)=\(val) ch\(ch)")

        case .pitchBend(let ch, let val):
            appendEvent(source: src, kind: "pitch-bend", controlId: nil, channel: Int(ch), note: nil, controller: nil, value: Int(val), mode: nil, message: "Bend ch\(ch) \(val)")

        case .padModeReport(let mode):
            enterDeviceMode(mode, requestedByHost: false)
            appendEvent(source: src, kind: "mode", controlId: mode.controlID, channel: nil, note: nil, controller: nil, value: Int(mode.rawValue), mode: mode.cliName, message: "MODE → \(mode.displayName)")
            checkSequenceObservation(triggeredControl: mode.controlID, mode: mode)

        case .identityReply(let id):
            identity = id
            let waiters = identityWaiters
            identityWaiters.removeAll()
            waiters.forEach { $0.resume(returning: id) }
            appendEvent(source: src, kind: "identity", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Identity FW \(id.firmware)")

        case .globalSettingsReply(let settings):
            globalSettings = settings
            let waiters = globalWaiters
            globalWaiters.removeAll()
            waiters.forEach { $0.resume(returning: settings) }
            appendEvent(source: src, kind: "global", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Global settings (\(settings.deviceModeName), LED \(settings.ledPercent)%)")

        case .projectReply(let project):
            cachedProjects[project.slot] = project
            if project.slot == 0, deviceMode == .custom {
                customProject = project
            }
            let waiters = projectWaiters.removeValue(forKey: project.slot) ?? []
            waiters.forEach { $0.resume(returning: project) }
            appendEvent(source: src, kind: "project", controlId: nil, channel: nil, note: nil, controller: nil, value: Int(project.slot), mode: nil, message: "Project slot \(project.slot) loaded")

        case .rawSysEx(let bytes):
            appendEvent(source: src, kind: "sysex", controlId: nil, channel: nil, note: nil, controller: nil, value: bytes.count, mode: nil, message: "SysEx (\(bytes.count) B)")

        case .otherMIDI(let status, let d1, let d2):
            appendEvent(source: src, kind: "midi", controlId: nil, channel: nil, note: nil, controller: nil, value: Int(d2), mode: nil, message: String(format: "MIDI 0x%02X %d %d", status, d1, d2))
        }
    }

    private func shortPortName(_ name: String) -> String {
        if name.localizedCaseInsensitiveContains("DAW") { return "DAW" }
        if name.localizedCaseInsensitiveContains("Notes") { return "Notes" }
        if name.localizedCaseInsensitiveContains("Custom") { return "Custom" }
        if name.localizedCaseInsensitiveContains("MIDI") { return "MIDI" }
        return name
    }

    private func handleManual(_ command: ManualCommand) throws -> Response {
        switch command {
        case .status:
            var status = manual.statusJSON()
            if let manualView { status["showing"] = manualView.jsonObject() }
            return .json(status)
        case .fetch:
            return .error("manual fetch runs asynchronously")
        case .search(let query, let limit):
            let hits = try manual.search(query, limit: limit)
            guard !hits.isEmpty else { return .plain("no matches for \"\(query)\"") }
            return .plain(hits.map { "p.\($0.page) (\($0.matches)×): \($0.snippet)" }.joined(separator: "\n"))
        case .text(let page):
            return .plain(try manual.text(page: page))
        case .image(let page, let spec, let scale, let out):
            let boxes = try manual.highlights(spec, onPage: page)
            let image = try manual.render(page: page, scale: CGFloat(scale), highlights: boxes)
            let url = out.map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) }
                ?? manual.rendersDirectory.appendingPathComponent("page-\(page).png")
            try manual.writePNG(image, to: url)
            return .json([
                "page": page,
                "path": url.path,
                "width": image.width,
                "height": image.height,
                "scale": scale,
                "highlights": boxes.map(ScreenPointerJSON.rect),
            ])
        case .show(let page, let spec, let caption):
            let boxes = try manual.highlights(spec, onPage: page)
            manualAnchor = (page, boxes, caption)
            try presentManual(page: page)
            return .json(manualView?.jsonObject() ?? [:])
        case .hide:
            hideManual(byUser: false)
            return .ok
        }
    }

    /// Renders `page` into the viewer. The page an agent asked for (the anchor) keeps its
    /// highlights and caption when the user flips back to it.
    private func presentManual(page: Int) throws {
        let anchored = manualAnchor?.page == page
        let boxes = anchored ? manualAnchor?.highlights ?? [] : []
        manualView = ManualView(
            page: page,
            caption: anchored ? manualAnchor?.caption : nil,
            highlights: boxes,
            pageSize: try manual.pageSize(page),
            image: try manual.render(page: page, scale: 2, highlights: boxes)
        )
        uiState.update {
            $0.manualOpen = true
            $0.manualPage = page
        }
    }

    /// Flips the open viewer by `delta` pages (keyboard), clamped to the guide, and reports
    /// the new page to `events`/`watch`.
    func turnManualPage(by delta: Int) {
        guard let current = manualView?.page, let count = manual.document?.pageCount else { return }
        let next = min(max(current + delta, 1), count)
        guard next != current, (try? presentManual(page: next)) != nil else { return }
        appendEvent(source: "HUD", kind: "manual-page", controlId: nil, channel: nil, note: nil, controller: nil, value: next, mode: nil, message: "Manual turned to page \(next) by user")
    }

    /// HUD button: closes the viewer, or opens it at the last viewed page (page 1 the first
    /// time), downloading the guide first if needed.
    func toggleManualByUser() async {
        if manualView != nil {
            hideManual(byUser: true)
            return
        }
        if manual.document == nil {
            do {
                try await manual.fetch(from: nil)
            } catch {
                appendEvent(source: "HUD", kind: "manual-error", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Manual download failed: \(error.localizedDescription)")
                return
            }
        }
        let page = min(max(uiState.state.manualPage ?? 1, 1), manual.document?.pageCount ?? 1)
        guard (try? presentManual(page: page)) != nil else { return }
        appendEvent(source: "HUD", kind: "manual-opened", controlId: nil, channel: nil, note: nil, controller: nil, value: page, mode: nil, message: "Manual opened at page \(page) by user")
    }

    /// Reopens the viewer at the saved page when it was open at the last quit.
    func restoreSavedManual() {
        guard uiState.state.manualOpen, let page = uiState.state.manualPage, manual.document != nil else { return }
        if (try? presentManual(page: page)) == nil {
            uiState.update { $0.manualOpen = false }
        }
    }

    /// Closes the manual viewer. A close by the user is reported to `events`/`watch`.
    func hideManual(byUser: Bool) {
        guard let page = manualView?.page else { return }
        manualView = nil
        manualAnchor = nil
        uiState.update { $0.manualOpen = false }
        if byUser {
            appendEvent(
                source: "HUD",
                kind: "manual-closed",
                controlId: nil,
                channel: nil,
                note: nil,
                controller: nil,
                value: page,
                mode: nil,
                message: "Manual page \(page) closed by user"
            )
        }
    }

    /// Hides a whole screen marker (the user clicked it) and reports it to `events`/`watch`
    /// subscribers. The marker stays in `screenMarkers` with `hidden` set.
    func hideScreenMarker(number: Int) {
        guard let index = screenMarkers.firstIndex(where: { $0.number == number }),
              !screenMarkers[index].hidden else { return }
        screenMarkers[index].hidden = true
        appendEvent(
            source: "HUD",
            kind: "marker-hidden",
            controlId: nil,
            channel: nil,
            note: nil,
            controller: nil,
            value: number,
            mode: nil,
            message: "Screen marker \(number) hidden by click"
        )
    }

    private func appendEvent(
        source: String,
        kind: String,
        controlId: String?,
        channel: Int?,
        note: Int?,
        controller: Int?,
        value: Int?,
        mode: String?,
        message: String
    ) {
        let event = APC64Event(
            seq: nextSeq,
            time: Date(),
            source: source,
            kind: kind,
            controlId: controlId,
            channel: channel,
            note: note,
            controller: controller,
            value: value,
            mode: mode,
            message: message
        )
        nextSeq += 1
        events.insert(event, at: 0)
        if events.count > 200 {
            events = Array(events.prefix(200))
        }
        broadcastStreamEvent(event)
    }

    private func encodeEventLine(_ event: APC64Event) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: event.jsonObject(), options: [.sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    private func broadcastStreamEvent(_ event: APC64Event) {
        guard !streamSubscribers.isEmpty else { return }
        let line = encodeEventLine(event)
        streamSubscribers.removeAll { client in
            !client.sendLine(line)
        }
    }

    private func updateChordState() {
        let match = ChordRecognizer.recognize(heldNotes)
        currentChord = match
        if let symbol = match?.symbol, chordTrail.first != symbol {
            chordTrail.insert(symbol, at: 0)
            if chordTrail.count > 6 {
                chordTrail = Array(chordTrail.prefix(6))
            }
        }
    }

    private func handleIncomingNoteOnForCalibrationAndPads(_ note: UInt8) -> String? {
        switch calibrationPhase {
        case .waitingBottomLeft:
            calibrationPhase = .waitingTopRight(bottomLeftNote: note)
            let step = SequenceStep(
                index: 2,
                instruction: "Calibration 2/2: Tap top-right pad (1,8)",
                action: "press",
                hold: [],
                controls: ["pad:1,8"],
                expectedColor: "cyan",
                expectedOled: nil,
                expectedText: "Bottom-left captured: \(APC64Protocol.noteName(note)) (\(note))",
                completed: false,
                observed: false
            )
            sequence = TutorSequence(title: "Note Calibration", autoAdvance: false, currentIndex: 0, steps: [step])
            syncTargetFromSequence()
            return "pad:8,1"
        case .waitingTopRight(let bl):
            if note > bl {
                let cal = NoteCalibration(bottomLeftNote: bl, topRightNote: note)
                noteCalibration = cal
                saveCalibration(cal)
                calibrationPhase = .idle
                sequence = nil
                target = Target()
                appendEvent(source: "Proxy", kind: "calibration", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Calibrated Note view (\(cal.layoutGuess))")
                return "pad:1,8"
            }
            return nil
        case .idle:
            // The calibrated layout describes Note view only; Chord and Step notes, or notes
            // arriving while the view is unknown, cannot be placed on a pad with certainty.
            guard deviceMode == .note, let cal = noteCalibration else { return nil }
            let pads = cal.pads(forNote: note)
            for p in pads {
                calibratedHeldPads.insert(p)
            }
            return pads.first
        }
    }

    private var calibrationFileURL: URL {
        runtimeDirectory.appendingPathComponent("note-calibration.json")
    }

    private func loadSavedCalibration() {
        guard let data = try? Data(contentsOf: calibrationFileURL),
              let cal = try? JSONDecoder().decode(NoteCalibration.self, from: data) else {
            return
        }
        noteCalibration = cal
    }

    private func saveCalibration(_ cal: NoteCalibration) {
        if let data = try? JSONEncoder().encode(cal) {
            try? data.write(to: calibrationFileURL)
        }
    }

    private func clearSavedCalibration() {
        try? FileManager.default.removeItem(at: calibrationFileURL)
    }

    func handleSocketLine(_ line: String) async -> SocketReply {
        switch Command.parse(line) {
        case .failure(let error):
            return .once(.error(error.localizedDescription))
        case .success(.watch(let sinceSeq, let maxCount)):
            let backfill: [String]
            if let sinceSeq {
                backfill = events.filter { $0.seq > sinceSeq }.reversed().map { encodeEventLine($0) }
            } else {
                backfill = []
            }
            return .stream(initialLines: backfill, maxEvents: maxCount) { [weak self] client in
                self?.streamSubscribers.append(client)
            }
        case .success:
            return .once(await handleAsync(line))
        }
    }

    /// Synchronous handler for commands that don't require awaiting a hardware SysEx reply.
    func handle(_ line: String) -> Response {
        switch Command.parse(line) {
        case .failure(let error):
            return .error(error.localizedDescription)
        case .success(let command):
            return handleSync(command)
        }
    }

    func handleAsync(_ line: String) async -> Response {
        switch Command.parse(line) {
        case .failure(let error):
            return .error(error.localizedDescription)
        case .success(let command):
            switch command {
            case .identity:
                return await queryIdentity()
            case .globalSettings:
                return await queryGlobalSettings()
            case .globalSet(let pairs):
                return await guardedGlobalSet(pairs)
            case .project(let slot):
                return await queryProject(slot: slot)
            case .projectPad(let slot, let padID, let patch):
                return await guardedProjectPad(slot: slot, padID: padID, patch: patch)
            case .projectStrip(let slot, let strip, let patch):
                return await guardedProjectStrip(slot: slot, strip: strip, patch: patch)
            case .backup(let allSlots):
                return await runBackup(allSlots: allSlots)
            case .manual(.fetch(let path)):
                do {
                    try await manual.fetch(from: path)
                    return .json(manual.statusJSON())
                } catch {
                    return .error(error.localizedDescription)
                }
            default:
                return handleSync(command)
            }
        }
    }

    private func handleSync(_ command: Command) -> Response {
        switch command {
        case .highlight(let id, let instruction):
            guard let normalized = ControlID.normalize(id) else { return .error("unknown control ID: \(id)") }
            sequence = nil
            target = Target(id: normalized, instruction: instruction ?? ControlID.instruction(normalized))
            return .ok

        case .show(let step):
            let seq = TutorSequence(title: step.instruction, autoAdvance: false, currentIndex: 0, steps: [step])
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .seqStart(let title, let autoAdvance):
            let seq = TutorSequence(title: title, autoAdvance: autoAdvance, currentIndex: 0, steps: [])
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .seqAdd(var step):
            var seq = sequence ?? TutorSequence(title: "GUIDED SEQUENCE", autoAdvance: false, currentIndex: 0, steps: [])
            step.index = seq.steps.count + 1
            seq.steps.append(step)
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .seqReplace(let oneBasedIndex, var step):
            guard var seq = sequence else { return .error("no active sequence") }
            let idx = oneBasedIndex - 1
            guard seq.steps.indices.contains(idx) else {
                return .error("step out of range (1..\(seq.steps.count))")
            }
            step.index = oneBasedIndex
            step.completed = seq.steps[idx].completed
            seq.steps[idx] = step
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .seqRemove(let oneBasedIndex):
            guard var seq = sequence else { return .error("no active sequence") }
            let idx = oneBasedIndex - 1
            guard seq.steps.indices.contains(idx) else {
                return .error("step out of range (1..\(seq.steps.count))")
            }
            seq.steps.remove(at: idx)
            if seq.steps.isEmpty {
                sequence = nil
                syncTargetFromSequence()
                return .ok
            }
            seq.renumber()
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .step(let oneBasedIndex):
            guard var seq = sequence else { return .error("no active sequence") }
            let idx = oneBasedIndex - 1
            guard seq.steps.indices.contains(idx) else {
                return .error("step out of range (1..\(seq.steps.count))")
            }
            for i in 0..<idx {
                seq.steps[i].completed = true
            }
            seq.currentIndex = idx
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .nextStep:
            guard var seq = sequence else { return .error("no active sequence") }
            if seq.steps.indices.contains(seq.currentIndex) {
                seq.steps[seq.currentIndex].completed = true
            }
            if seq.currentIndex + 1 < seq.steps.count {
                seq.currentIndex += 1
            }
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .prevStep:
            guard var seq = sequence else { return .error("no active sequence") }
            if seq.currentIndex > 0 {
                seq.currentIndex -= 1
                seq.steps[seq.currentIndex].completed = false
            }
            sequence = seq
            syncTargetFromSequence()
            return .json(seq.jsonObject())

        case .clear:
            sequence = nil
            target = Target()
            screenMarkers = []
            hideManual(byUser: false)
            return .ok

        case .manual(let command):
            do {
                return try handleManual(command)
            } catch {
                return .error(error.localizedDescription)
            }

        case .point(let request):
            let number = request.add ? (screenMarkers.last?.number ?? 0) + 1 : 1
            if request.add && screenMarkers.count >= PointerResolution.maxMarkers {
                return .error("at most \(PointerResolution.maxMarkers) screen markers; run `point clear` first")
            }
            switch PointerResolution.resolve(request, number: number, environment: screenEnvironment) {
            case .failure(let err):
                return .error(err.localizedDescription)
            case .success(let marker):
                screenMarkers = request.add ? screenMarkers + [marker] : [marker]
                return .json(["screenMarkers": screenMarkers.map { $0.jsonObject() }])
            }

        case .pointClear:
            screenMarkers = []
            return .ok

        case .windows(let query):
            var list = screenEnvironment.windows()
            if let query {
                if let id = Int(query) {
                    list = list.filter { $0.id == id }
                } else {
                    list = list.filter { $0.owner.lowercased().contains(query.lowercased()) }
                }
            }
            return .json(list.map { $0.jsonObject(scale: screenEnvironment.screen(bestFor: $0.bounds)?.scale) })

        case .target:
            return .json(["id": target.id, "instruction": target.instruction])

        case .state, .status:
            return .json(stateJSON())

        case .events(let sinceSeq):
            let filtered: [APC64Event]
            if let sinceSeq {
                filtered = events.filter { $0.seq > sinceSeq }.reversed()
            } else {
                filtered = Array(events.prefix(50).reversed())
            }
            return .json([
                "latestSeq": nextSeq - 1,
                "events": filtered.map { $0.jsonObject() },
            ])

        case .activity:
            return .json(Array(events.prefix(20)).map { $0.jsonObject() })

        case .claim:
            guard claimDAWMode() else { return .error("no APC64 DAW destination connected") }
            return .ok

        case .release:
            _ = releaseDAWMode()
            return .ok

        case .mode(let mode):
            guard let transport, transport.sendSysEx(APC64Protocol.padModeRequest(mode), portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            // Hardware obeys pad-mode request without echoing it back, so update local state
            enterDeviceMode(mode, requestedByHost: true)
            appendEvent(source: "Proxy", kind: "mode", controlId: mode.controlID, channel: nil, note: nil, controller: nil, value: Int(mode.rawValue), mode: mode.cliName, message: "MODE → \(mode.displayName)")
            return .ok

        case .oled(let row, let text):
            guard let transport, transport.sendSysEx(APC64Protocol.oledText(row: row, text: text), portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            oledLines[Int(row)] = String(text.prefix(14))
            return .ok

        case .oledColor(let color):
            guard let transport, transport.sendChannelMIDI(APC64Protocol.oledBacklight(color: color), portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            return .ok

        case .led(let controlID, let color, let behavior):
            let resolvedID = ControlID.normalize(controlID) ?? controlID
            guard let msg = APC64Protocol.controlLEDMessage(id: resolvedID, color: color, behavior: behavior) else {
                return .error("control has no addressable DAW LED: \(controlID)")
            }
            guard let transport, transport.sendChannelMIDI(msg, portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            if color == 0 {
                appLEDs[resolvedID] = nil
            } else {
                appLEDs[resolvedID] = LEDCommand(color: color, behavior: behavior)
            }
            return .ok

        case .ledClear:
            guard let transport else { return .error("no APC64 DAW destination connected") }
            var sentAny = false
            for note: UInt8 in 0...126 {
                if transport.sendChannelMIDI([0x90, note, 0x00], portHint: "DAW") {
                    sentAny = true
                }
            }
            if sentAny { appLEDs.removeAll() }
            return sentAny ? .ok : .error("no APC64 DAW destination connected")

        case .stripLED(let strip, let mode, let color, let value):
            guard let transport else { return .error("no APC64 DAW destination connected") }
            guard let modeMsg = APC64Protocol.stripLEDModeMessage(strip: strip, mode: mode),
                  transport.sendChannelMIDI(modeMsg, portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            stripLEDModes[strip] = mode
            if let color, let colorMsg = APC64Protocol.stripLEDColorMessage(strip: strip, color: color) {
                _ = transport.sendChannelMIDI(colorMsg, portHint: "DAW")
                stripLEDColors[strip] = color
            }
            if let value, let posMsg = APC64Protocol.stripPositionMessage(strip: strip, value14Bit: value) {
                _ = transport.sendChannelMIDI(posMsg, portHint: "DAW")
                stripValues[strip] = Double(value) / 16383.0
            }
            return .ok

        case .writeGlobalHex(let rawBytes):
            let settings = APC64GlobalSettings(rawBytes: rawBytes)
            guard let transport, transport.sendSysEx(APC64Protocol.encodeGlobalSettings(settings), portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            globalSettings = settings
            return .ok

        case .writeProjectHex(let slot, let rawBytes):
            let project = APC64Project(slot: slot, rawBytes: rawBytes)
            guard let transport, transport.sendSysEx(APC64Protocol.encodeProject(project), portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            cachedProjects[slot] = project
            return .ok

        case .rawMIDI(let bytes, let portHint):
            guard let transport, transport.sendChannelMIDI(bytes, portHint: portHint) else {
                return .error("no APC64 destination connected")
            }
            return .ok

        case .rawSysEx(let bytes):
            guard let transport, transport.sendSysEx(bytes, portHint: "DAW") else {
                return .error("no APC64 DAW destination connected")
            }
            return .ok

        case .calibrateStart:
            calibrationPhase = .waitingBottomLeft
            calibratedHeldPads.removeAll()
            let step = SequenceStep(
                index: 1,
                instruction: "Calibration 1/2: Tap bottom-left pad (8,1)",
                action: "press",
                hold: [],
                controls: ["pad:8,1"],
                expectedColor: "cyan",
                expectedOled: nil,
                expectedText: "Tap bottom-left, then top-right pad in Note mode",
                completed: false,
                observed: false
            )
            sequence = TutorSequence(title: "Note Calibration", autoAdvance: false, currentIndex: 0, steps: [step])
            syncTargetFromSequence()
            return .json(["phase": "waiting-bottom-left"])

        case .calibrateSet(let bl, let tr):
            let cal = NoteCalibration(bottomLeftNote: bl, topRightNote: tr)
            noteCalibration = cal
            calibrationPhase = .idle
            saveCalibration(cal)
            return .json(cal.jsonObject())

        case .calibrateClear:
            noteCalibration = nil
            calibrationPhase = .idle
            calibratedHeldPads.removeAll()
            clearSavedCalibration()
            return .ok

        case .watch:
            return .error("watch requires streaming socket connection")

        case .identity, .globalSettings, .globalSet, .project, .projectPad, .projectStrip, .backup:
            return .error("async query required")
        }
    }

    private func writeBackupFile(label: String, bytes: [UInt8]) -> URL? {
        try? FileManager.default.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = backupsDirectory.appendingPathComponent("\(stamp)-\(label).bin")
        do {
            try Data(bytes).write(to: url)
            return url
        } catch {
            return nil
        }
    }

    private func readGlobalSettingsRaw() async -> APC64GlobalSettings? {
        guard let transport, transport.sendSysEx(APC64Protocol.globalSettingsReadRequest(), portHint: "DAW") else {
            return nil
        }
        return await awaitWithTimeout(seconds: sysexTimeoutSeconds) { continuation in
            self.globalWaiters.append(continuation)
        } onTimeout: {
            let pending = self.globalWaiters
            self.globalWaiters.removeAll()
            pending.forEach { $0.resume(returning: nil) }
        }
    }

    private func readProjectRaw(slot: UInt8) async -> APC64Project? {
        guard let transport, transport.sendSysEx(APC64Protocol.projectReadRequest(slot: slot), portHint: "DAW") else {
            return nil
        }
        return await awaitWithTimeout(seconds: sysexTimeoutSeconds) { continuation in
            self.projectWaiters[slot, default: []].append(continuation)
        } onTimeout: {
            let pending = self.projectWaiters.removeValue(forKey: slot) ?? []
            pending.forEach { $0.resume(returning: nil) }
        }
    }

    private func guardedGlobalSet(_ pairs: [KeyValuePair]) async -> Response {
        guard let transport else { return .error("no APC64 DAW destination connected") }
        guard let original = await readGlobalSettingsRaw() else {
            return .error("failed to read current global settings before write")
        }
        var updated = original
        for pair in pairs {
            if case .failure(let err) = updated.applySetting(key: pair.key, value: pair.value) {
                return .error(err.localizedDescription)
            }
        }
        guard let backupURL = writeBackupFile(label: "global", bytes: original.rawBytes) else {
            return .error("failed to write global settings backup before write")
        }

        guard transport.sendSysEx(APC64Protocol.encodeGlobalSettings(updated), portHint: "DAW") else {
            return .error("failed to send global settings SysEx")
        }
        guard let readBack = await readGlobalSettingsRaw() else {
            _ = transport.sendSysEx(APC64Protocol.encodeGlobalSettings(original), portHint: "DAW")
            return .error("read-back timed out; rolled back global settings from \(backupURL.path)")
        }
        guard readBack.rawBytes == updated.rawBytes else {
            _ = transport.sendSysEx(APC64Protocol.encodeGlobalSettings(original), portHint: "DAW")
            return .error("read-back verification mismatch; rolled back global settings from \(backupURL.path)")
        }

        globalSettings = readBack
        var obj = readBack.jsonObject()
        obj["backupPath"] = backupURL.path
        obj["verified"] = true
        return .json(obj)
    }

    private func guardedProjectPad(slot: UInt8, padID: String, patch: ProjectPadPatch) async -> Response {
        guard let mapped = APC64Protocol.controlIDToDAWNote(padID), mapped.note < 64 else {
            return .error("invalid pad ID: \(padID)")
        }
        return await guardedProjectMutation(slot: slot) { project in
            project.patchPad(hardwareIndex: Int(mapped.note), patch: patch)
        }
    }

    private func guardedProjectStrip(slot: UInt8, strip: Int, patch: ProjectStripPatch) async -> Response {
        await guardedProjectMutation(slot: slot) { project in
            project.patchStrip(stripNumber: strip, patch: patch)
        }
    }

    private func guardedProjectMutation(slot: UInt8, mutate: (inout APC64Project) -> Void) async -> Response {
        guard let transport else { return .error("no APC64 DAW destination connected") }
        guard let original = await readProjectRaw(slot: slot) else {
            return .error("failed to read project slot \(slot) before write")
        }
        guard let backupURL = writeBackupFile(label: "project-slot-\(slot)", bytes: original.rawBytes) else {
            return .error("failed to write project slot \(slot) backup before write")
        }

        var updated = original
        mutate(&updated)

        guard transport.sendSysEx(APC64Protocol.encodeProject(updated), portHint: "DAW") else {
            return .error("failed to send project slot \(slot) SysEx")
        }
        guard let readBack = await readProjectRaw(slot: slot) else {
            _ = transport.sendSysEx(APC64Protocol.encodeProject(original), portHint: "DAW")
            return .error("read-back timed out; rolled back project slot \(slot) from \(backupURL.path)")
        }
        guard readBack.rawBytes == updated.rawBytes else {
            _ = transport.sendSysEx(APC64Protocol.encodeProject(original), portHint: "DAW")
            return .error("read-back verification mismatch; rolled back project slot \(slot) from \(backupURL.path)")
        }

        cachedProjects[slot] = readBack
        var obj = readBack.jsonObject()
        obj["backupPath"] = backupURL.path
        obj["verified"] = true
        return .json(obj)
    }

    private func runBackup(allSlots: Bool) async -> Response {
        var saved: [String: String] = [:]
        if let gs = await readGlobalSettingsRaw(), let url = writeBackupFile(label: "global", bytes: gs.rawBytes) {
            saved["global"] = url.path
        }
        let slots: [UInt8] = allSlots ? Array(0...24) : [0]
        for slot in slots {
            if let proj = await readProjectRaw(slot: slot),
               let url = writeBackupFile(label: "project-slot-\(slot)", bytes: proj.rawBytes) {
                saved["slot:\(slot)"] = url.path
            }
        }
        guard !saved.isEmpty else {
            return .error("backup failed: no replies from APC64")
        }
        return .json(["backups": saved, "count": saved.count])
    }

    private func queryIdentity() async -> Response {
        guard let transport, transport.sendSysEx(APC64Protocol.identityRequest, portHint: "DAW") else {
            if let cached = identity {
                return .json(["firmware": cached.firmware, "serial": cached.serial, "cached": true])
            }
            return .error("no APC64 DAW destination connected")
        }
        let reply = await awaitWithTimeout(seconds: 1.5) { continuation in
            self.identityWaiters.append(continuation)
        } onTimeout: {
            let pending = self.identityWaiters
            self.identityWaiters.removeAll()
            pending.forEach { $0.resume(returning: nil) }
        }
        if let reply {
            return .json(["firmware": reply.firmware, "serial": reply.serial, "cached": false])
        }
        return .error("timed out waiting for APC64 identity reply")
    }

    private func queryGlobalSettings() async -> Response {
        guard let transport, transport.sendSysEx(APC64Protocol.globalSettingsReadRequest(), portHint: "DAW") else {
            if let cached = globalSettings {
                var obj = cached.jsonObject()
                obj["cached"] = true
                return .json(obj)
            }
            return .error("no APC64 DAW destination connected")
        }
        let reply = await awaitWithTimeout(seconds: 1.5) { continuation in
            self.globalWaiters.append(continuation)
        } onTimeout: {
            let pending = self.globalWaiters
            self.globalWaiters.removeAll()
            pending.forEach { $0.resume(returning: nil) }
        }
        if let reply {
            var obj = reply.jsonObject()
            obj["cached"] = false
            return .json(obj)
        }
        return .error("timed out waiting for APC64 global settings reply")
    }

    private func queryProject(slot: UInt8) async -> Response {
        guard let transport, transport.sendSysEx(APC64Protocol.projectReadRequest(slot: slot), portHint: "DAW") else {
            if let cached = cachedProjects[slot] {
                var obj = cached.jsonObject()
                obj["cached"] = true
                return .json(obj)
            }
            return .error("no APC64 DAW destination connected")
        }
        let reply = await awaitWithTimeout(seconds: 2.0) { continuation in
            self.projectWaiters[slot, default: []].append(continuation)
        } onTimeout: {
            let pending = self.projectWaiters.removeValue(forKey: slot) ?? []
            pending.forEach { $0.resume(returning: nil) }
        }
        if let reply {
            var obj = reply.jsonObject()
            obj["cached"] = false
            return .json(obj)
        }
        return .error("timed out waiting for APC64 project slot \(slot) reply")
    }

    private func awaitWithTimeout<T>(
        seconds: Double,
        register: @escaping (CheckedContinuation<T?, Never>) -> Void,
        onTimeout: @escaping @MainActor () -> Void
    ) async -> T? {
        await withCheckedContinuation { continuation in
            register(continuation)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                onTimeout()
            }
        }
    }

    private func syncTargetFromSequence() {
        guard let step = sequence?.currentStep else {
            target = Target()
            return
        }
        let primaryID = step.controls.first ?? step.hold.first ?? "none"
        target = Target(id: primaryID, instruction: step.instruction)
    }

    private func checkSequenceObservation(triggeredControl: String?, mode: APC64PadMode?) {
        guard var seq = sequence, seq.steps.indices.contains(seq.currentIndex) else { return }
        let step = seq.steps[seq.currentIndex]
        let holdsSatisfied = step.hold.allSatisfy { heldControls.contains($0) }
        guard holdsSatisfied else { return }

        let matched: Bool
        if step.controls.isEmpty {
            matched = !step.hold.isEmpty
        } else if let triggeredControl, step.controls.contains(triggeredControl) {
            matched = true
        } else if let modeControl = mode?.controlID, step.controls.contains(modeControl) {
            matched = true
        } else {
            matched = false
        }

        guard matched else { return }
        seq.steps[seq.currentIndex].observed = true
        if seq.autoAdvance {
            seq.steps[seq.currentIndex].completed = true
            if seq.currentIndex + 1 < seq.steps.count {
                seq.currentIndex += 1
            }
        }
        sequence = seq
        syncTargetFromSequence()
    }

    func stateJSON() -> [String: Any] {
        var stripDict: [String: Double] = [:]
        for (k, v) in stripValues {
            stripDict["\(k)"] = (v * 1000).rounded() / 1000
        }
        var oledDict: [String: String] = [:]
        for (k, v) in oledLines {
            oledDict["\(k)"] = v
        }
        var obj: [String: Any] = [
            "connected": isConnected,
            "ownership": ownership.rawValue,
            "dawModeActive": dawModeActive,
            "currentMode": deviceMode?.cliName ?? "unknown",
            "shiftHeld": heldControls.contains("shift"),
            "heldControls": Array(allHeldControlsForHUD).sorted(),
            "heldNotes": heldNotes.map(Int.init).sorted(),
            "chordTrail": chordTrail,
            "stripValues": stripDict,
            "oledLines": oledDict,
            "target": ["id": target.id, "instruction": target.instruction],
            "sourceCount": sourceCount,
            "destinationCount": destinationCount,
            "inputPorts": inputPorts,
            "outputPorts": outputPorts,
            "latestSeq": nextSeq - 1,
            "recentEvents": Array(events.prefix(20)).map { $0.jsonObject() },
        ]
        if let currentChord {
            obj["currentChord"] = currentChord.jsonObject()
        }
        if let noteCalibration {
            obj["noteCalibration"] = noteCalibration.jsonObject()
        }
        if let sequence {
            obj["sequence"] = sequence.jsonObject()
        }
        if !screenMarkers.isEmpty {
            obj["screenMarkers"] = screenMarkers.map { $0.jsonObject() }
        }
        if let manualView {
            obj["manualPage"] = manualView.jsonObject()
        }
        let lights = deviceLights
        if !lights.isEmpty {
            obj["deviceLights"] = lights.mapValues { light -> [String: Any] in
                ["rgb": light.hex, "behavior": Int(light.behavior), "source": light.source.rawValue]
            }
        }
        if let identity {
            obj["firmware"] = identity.firmware
            obj["serial"] = identity.serial
        }
        if let globalSettings {
            obj["globalSettings"] = globalSettings.jsonObject()
        }
        return obj
    }
}

final class FloatingOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var model: OverlayModel!
    private var screenPointer: ScreenPointerController?
    private var manualPanel: ManualPanelController?
    private var hudTracker: WindowFrameTracker?
    private let passiveOnly: Bool
    private var sigIntSource: DispatchSourceSignal?
    private var sigTermSource: DispatchSourceSignal?

    init(passiveOnly: Bool = false) {
        self.passiveOnly = passiveOnly
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = OverlayModel(startServices: true, autoClaimDAW: !passiveOnly)
        let resources = AppResourceMonitor()
        let width: CGFloat = 952
        let height: CGFloat = 506
        window = FloatingOverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "APC64 Overlay"
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 810, height: 418)
        let hostingView = NSHostingView(rootView: FaceplateView(model: model, resources: resources))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        window.contentView = hostingView
        let screens = NSScreen.screens.map(\.visibleFrame)
        if let saved = model.uiState.state.hudFrame?.usable(on: screens) {
            window.setFrame(saved, display: true)
        } else if let frame = NSScreen.main?.visibleFrame {
            window.setFrame(NSRect(x: frame.maxX - width - 20, y: frame.maxY - height - 20, width: width, height: height), display: true)
        }
        window.orderFrontRegardless()
        hudTracker = WindowFrameTracker(window: window) { [weak model] frame in
            model?.uiState.update { $0.hudFrame = StoredRect(frame) }
        }
        screenPointer = ScreenPointerController(model: model)
        manualPanel = ManualPanelController(model: model, anchor: { [weak window] in window?.frame })
        model.restoreSavedManual()
        installSignalHandlers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.shutdown()
    }

    private func installSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSource.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.model?.shutdown()
                NSApp.terminate(nil)
            }
        }
        intSource.resume()
        sigIntSource = intSource

        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.model?.shutdown()
                NSApp.terminate(nil)
            }
        }
        termSource.resume()
        sigTermSource = termSource
    }
}

let args = Array(CommandLine.arguments.dropFirst())
if args.isEmpty || args == ["--passive"] {
    let app = NSApplication.shared
    let delegate = AppDelegate(passiveOnly: args.contains("--passive"))
    app.delegate = delegate
    app.run()
} else {
    CLI.run(args)
}

struct CLI {
    static func run(_ arguments: [String]) {
        guard !arguments.isEmpty else {
            printUsage()
            exit(2)
        }
        if arguments[0] == "-h" || arguments[0] == "--help" || arguments[0] == "help" {
            printUsage()
            exit(0)
        }
        let path = RuntimePaths.directory().appendingPathComponent("control.sock").path
        guard FileManager.default.fileExists(atPath: path) else {
            fputs("error: overlay is not running\n", stderr)
            exit(2)
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        path.withCString { p in
            withUnsafeMutableBytes(of: &address.sun_path) {
                $0.copyBytes(from: UnsafeRawBufferPointer(start: p, count: min(path.pathCount(p), $0.count)))
            }
        }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            fputs("error: cannot connect to overlay\n", stderr)
            exit(2)
        }

        let encodedArgs = (try? JSONSerialization.data(withJSONObject: arguments))
            .flatMap { String(data: $0, encoding: .utf8) }
            ?? arguments.joined(separator: " ")
        let payload = Array((encodedArgs + "\n").utf8)
        var sent = 0
        while sent < payload.count {
            let written = payload.withUnsafeBytes { raw -> Int in
                write(fd, raw.baseAddress!.advanced(by: sent), payload.count - sent)
            }
            if written <= 0 { break }
            sent += written
        }

        let isStreaming = arguments.first == "watch"
        if isStreaming {
            var chunk = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(fd, &chunk, chunk.count)
                if count <= 0 { break }
                let str = String(decoding: chunk[..<count], as: UTF8.self)
                fputs(str, stdout)
                fflush(stdout)
            }
            close(fd)
            return
        }

        var responseBytes: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &chunk, chunk.count)
            if count <= 0 { break }
            responseBytes.append(contentsOf: chunk[..<count])
        }
        close(fd)

        let response = String(decoding: responseBytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        print(response)
        if response.hasPrefix("error:") {
            exit(2)
        }
    }

    static func printUsage() {
        print("""
        usage: apc64-overlay [--passive]
               apc64-overlay <command> [args...]

        HUD, Sequences & State:
          show <ctrl...> [--hold <c>] [--color <c>] [--oled <t>] [--text <t>] [--expect <t>]
          seq start [title] [--auto-advance]     Start a new incremental sequence
          seq add <ctrl...> [step flags...]      Append a step (existing steps stay intact on error)
          seq replace <1..N> <ctrl...> [flags]   Replace step N in place
          seq remove <1..N>                      Remove step N
          step <1..N>                            Jump to step N of active sequence
          next | prev                            Advance or rewind active sequence
          highlight <control-id> [instruction]   Quick single-control highlight
          clear                                  Clear highlight, sequence, screen markers and manual page
          target                                 Read active HUD target JSON
          state | status                         Read full proxy, chord, calibration & device state JSON
          events [since-seq]                     Read structured decoded events since seq
          watch [--from <seq>] [--count <N>]     Stream live events as newline-delimited JSON
          calibrate <start|set <bl> <tr>|clear>  Calibrate Note-view pad positions for HUD display

        Screen Pointer (arrows over any app, e.g. openDAW in Chrome; click a marker to hide it):
          point <x> <y> [--box <W>x<H>] [--window <app|id>] [--px] [--text <t>] [--color <c>] [--add]
                                                 Point at global screen points, or window-relative
                                                 points (--window) / screenshot pixels (--window --px);
                                                 --box outlines a rect whose top-left is x,y; --add keeps
                                                 earlier markers and numbers them
          point clear                            Remove all screen markers
          windows [app|id]                       List on-screen windows with id, bounds and scale

        User Guide (official PDF, cached outside the repo; pages are 1-based PDF pages):
          manual status | fetch [--from <pdf>]   Show install state / download and verify the guide
          manual search <query> [--limit N]      Pages containing a phrase, with the matching line
          manual text <page>                     Plain text of one page
          manual image <page> [--find <t>]... [--box x,y,w,h]... [--scale N] [--out <png>]
                                                 Render a page PNG (boxes in page points, top-left)
          manual show <page> [--find <t>]... [--box x,y,w,h]... [--text <caption>]
                                                 Show the page to the user with highlights
          manual hide                            Close the manual viewer

        APC64 Proxy & Hardware Control:
          claim | release                        Enable or disable APC64 DAW host mode
          mode <session|overview|note|chord|drum|step-seq|project|custom>
          oled <0|1> <text>                      Write text (<=14 ASCII) to hardware OLED
          oled-color <0..127|name|#RRGGBB>       Set OLED backlight color
          led <ctrl> <0..127|name|#hex> [0..15]  Set physical pad/button LED
          led-clear                              Clear host-drawn LEDs
          strip-led <1..8> <0..4> [color] [val]  Set touch strip LED mode/color/value
          identity                               Query firmware version & serial via SysEx
          global                                 Read Global Settings via SysEx (0x17)
          global-set <key=value> ...             Guarded write (backup + read-back verify + rollback)
          project <0..24>                        Read Project slot via SysEx (0x13)
          project-pad <0..24> <pad> [flags...]   Guarded pad patch (backup + verify + rollback)
          project-strip <0..24> <1..8> [flags]   Guarded strip patch (backup + verify + rollback)
          backup [--all]                         Save Global + Slot 0 (or all 0..24) backups
          write-global <56 hex bytes>            Raw Global Settings write (0x18)
          write-project <0..24> <880 hex bytes>  Raw Project slot write (0x14)
          raw-midi <1..3 hex bytes>              Send raw MIDI channel message
          raw-sysex <F0 ... F7 hex bytes>        Send raw SysEx message
        """)
    }
}

private extension String {
    func pathCount(_ cString: UnsafePointer<CChar>) -> Int {
        utf8.count + 1
    }
}
