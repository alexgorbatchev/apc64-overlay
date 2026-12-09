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
    case target
    case state
    case status
    case events(sinceSeq: Int?)
    case activity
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
    case project(slot: UInt8)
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
            guard args.count == 1, let color = UInt8(args[0]), color <= 127 else {
                return .failure(CmdError("usage: oled-color <0..127>"))
            }
            return .success(.oledColor(color))
        case "led":
            guard args.count >= 2, args.count <= 3, let color = UInt8(args[1]), color <= 127 else {
                return .failure(CmdError("usage: led <control-id> <color 0..127> [behavior 0..15]"))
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
                return .failure(CmdError("usage: strip-led <1..8> <mode 0..4> [color 0..127] [value 0..16383]"))
            }
            var color: UInt8?
            var value: UInt16?
            if args.count >= 3 {
                guard let c = UInt8(args[2]), c <= 127 else { return .failure(CmdError("color must be 0..127")) }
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
        case "project":
            guard args.count == 1, let slot = UInt8(args[0]), slot <= 24 else {
                return .failure(CmdError("usage: project <0..24>"))
            }
            return .success(.project(slot: slot))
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
    case error(String)

    func text() -> String {
        switch self {
        case .ok:
            return "ok"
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
    @Published private(set) var stripValues: [Int: Double] = [:]
    @Published private(set) var stripLEDModes: [Int: UInt8] = [:]
    @Published private(set) var stripLEDColors: [Int: UInt8] = [:]
    @Published private(set) var oledLines: [Int: String] = [:]
    @Published private(set) var inputPorts: [String] = []
    @Published private(set) var outputPorts: [String] = []
    @Published private(set) var events: [APC64Event] = []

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
    private let autoClaimDAW: Bool
    private var server: SocketServer?
    private var midi: MIDIObserver?
    var transport: APC64Transport?

    private var nextSeq = 1
    private var identityWaiters: [CheckedContinuation<APC64Identity?, Never>] = []
    private var globalWaiters: [CheckedContinuation<APC64GlobalSettings?, Never>] = []
    private var projectWaiters: [UInt8: [CheckedContinuation<APC64Project?, Never>]] = [:]

    init(startServices: Bool = true, autoClaimDAW: Bool = true) {
        self.runtimeDirectory = RuntimePaths.directory()
        self.autoClaimDAW = autoClaimDAW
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

        server = SocketServer(path: runtimeDirectory.appendingPathComponent("control.sock")) { [weak self] line in
            guard let self else { return .error("overlay unavailable") }
            return await self.handleAsync(line)
        }
        server?.start()
    }

    var socketPath: String {
        runtimeDirectory.appendingPathComponent("control.sock").path
    }

    func shutdown() {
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
        appendEvent(source: "Proxy", kind: "ownership", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "Released DAW host mode")
        return ok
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
            appendEvent(source: src, kind: "note-on", controlId: nil, channel: Int(ch), note: Int(note), controller: nil, value: Int(vel), mode: nil, message: "Note On \(noteLabel) (\(note)) ch\(ch) v\(vel)")

        case .noteOff(let ch, let note, let vel):
            let noteLabel = APC64Protocol.noteName(note)
            appendEvent(source: src, kind: "note-off", controlId: nil, channel: Int(ch), note: Int(note), controller: nil, value: Int(vel), mode: nil, message: "Note Off \(noteLabel) (\(note)) ch\(ch)")

        case .polyAftertouch(let ch, let note, let pressure):
            let noteLabel = APC64Protocol.noteName(note)
            appendEvent(source: src, kind: "aftertouch", controlId: nil, channel: Int(ch), note: Int(note), controller: nil, value: Int(pressure), mode: nil, message: "AT \(noteLabel) ch\(ch) p\(pressure)")

        case .controlChange(let ch, let cc, let val):
            appendEvent(source: src, kind: "cc", controlId: nil, channel: Int(ch), note: nil, controller: Int(cc), value: Int(val), mode: nil, message: "CC \(cc)=\(val) ch\(ch)")

        case .pitchBend(let ch, let val):
            appendEvent(source: src, kind: "pitch-bend", controlId: nil, channel: Int(ch), note: nil, controller: nil, value: Int(val), mode: nil, message: "Bend ch\(ch) \(val)")

        case .padModeReport(let mode):
            deviceMode = mode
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
            case .project(let slot):
                return await queryProject(slot: slot)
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
            return .ok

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
            deviceMode = mode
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
            return .ok

        case .ledClear:
            guard let transport else { return .error("no APC64 DAW destination connected") }
            var sentAny = false
            for note: UInt8 in 0...126 {
                if transport.sendChannelMIDI([0x90, note, 0x00], portHint: "DAW") {
                    sentAny = true
                }
            }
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

        case .identity, .globalSettings, .project:
            return .error("async query required")
        }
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
            "heldControls": Array(heldControls).sorted(),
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
        if let sequence {
            obj["sequence"] = sequence.jsonObject()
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
        if let frame = NSScreen.main?.visibleFrame {
            window.setFrame(NSRect(x: frame.maxX - width - 20, y: frame.maxY - height - 20, width: width, height: height), display: true)
        }
        window.orderFrontRegardless()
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
          clear                                  Clear active highlight or sequence
          target                                 Read active HUD target JSON
          state | status                         Read full proxy, sequence & device state JSON
          events [since-seq]                     Read structured decoded events since seq
          activity                               Read recent decoded events JSON

        APC64 Proxy & Hardware Control:
          claim                                  Enable APC64 DAW host mode
          release                                Disable DAW host mode (passive observe)
          mode <session|overview|note|chord|drum|step-seq|project|custom>
          oled <0|1> <text>                      Write text (<=14 ASCII) to hardware OLED
          oled-color <0..127>                    Set OLED backlight palette index
          led <control-id> <color> [behavior]    Set physical pad/button LED
          led-clear                              Clear host-drawn LEDs
          strip-led <1..8> <mode> [color] [val]  Set touch strip LED mode/color/value
          identity                               Query firmware version & serial via SysEx
          global                                 Read Global Settings via SysEx (0x17)
          project <0..24>                        Read Project slot via SysEx (0x13)
          write-global <56 hex bytes>            Write Global Settings via SysEx (0x18)
          write-project <0..24> <880 hex bytes>  Write Project slot via SysEx (0x14)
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
