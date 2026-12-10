import AppKit
import APC64Kit
import Foundation
import OverlayCore
import SwiftUI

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

    /// Splits a socket line into arguments: the lossless JSON argv framing sent by `CLI.run`,
    /// or shell-like tokens for hand-typed lines.
    static func arguments(from line: String) -> [String] {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["),
           let data = trimmed.data(using: .utf8),
           let argv = try? JSONSerialization.jsonObject(with: data) as? [String] {
            return argv
        }
        return tokenize(trimmed)
    }

    /// Parses a command; control IDs and colours are checked against `catalog` (the active device).
    static func parse(_ line: String, catalog: DeviceCatalog = APC64Device.catalog) -> Result<Command, Error> {
        parse(arguments: arguments(from: line), catalog: catalog)
    }

    static func parse(arguments: [String], catalog: DeviceCatalog = APC64Device.catalog) -> Result<Command, Error> {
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
            switch SequenceStep.parseFlags(args, stepIndex: 1, catalog: catalog) {
            case .success(let step): return .success(.show(step))
            case .failure(let err): return .failure(err)
            }
        case "seq":
            return parseSeq(args, catalog: catalog)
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
            return PointRequest.parse(args, catalog: catalog).map { .point($0) }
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
            guard let rowStr = args.first, let row = UInt8(rowStr), row <= 2 else {
                return .failure(CmdError("usage: oled <0|1|2> <text>"))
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

    private static func parseSeq(_ args: [String], catalog: DeviceCatalog) -> Result<Command, Error> {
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
            switch SequenceStep.parseFlags(subArgs, catalog: catalog) {
            case .success(let step): return .success(.seqAdd(step))
            case .failure(let err): return .failure(err)
            }
        case "replace":
            guard let idxStr = subArgs.first, let idx = Int(idxStr), idx >= 1, subArgs.count > 1 else {
                return .failure(CmdError("usage: seq replace <1..N> <control...> [--hold ...] [--color ...] [--oled ...] [--text ...] [--expect ...]"))
            }
            switch SequenceStep.parseFlags(Array(subArgs.dropFirst()), stepIndex: idx, catalog: catalog) {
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

