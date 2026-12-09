import Foundation
import SwiftUI

/// Device knowledge the device-neutral parts need: which control IDs exist and how they
/// read, and what colours mean on the device.
public protocol DeviceCatalog {
    /// Canonical form of a control ID, or `nil` for an unknown one. `"none"` is the neutral target.
    func normalize(_ id: String) -> String?
    /// Name printed on the hardware, e.g. "STEP SEQ".
    func displayName(for id: String) -> String?
    /// Default instruction for pressing a control.
    func instruction(for id: String) -> String
    /// RGB for a colour argument (palette index, colour name or `#RRGGBB`), or `nil` when invalid.
    func rgb(forColor raw: String) -> [UInt8]?
}

public struct SequenceStep: Codable, Identifiable, Equatable {
    public var index: Int // 1-based display index
    public var instruction: String
    public var action: String // press, hold, combo, turn, slide, observe
    public var hold: [String]
    public var controls: [String]
    public var expectedColor: String?
    public var expectedOled: String?
    public var expectedText: String?
    public var completed: Bool
    public var observed: Bool

    public var id: Int { index }

    public init(index: Int, instruction: String, action: String, hold: [String], controls: [String], expectedColor: String?, expectedOled: String?, expectedText: String?, completed: Bool, observed: Bool) {
        self.index = index
        self.instruction = instruction
        self.action = action
        self.hold = hold
        self.controls = controls
        self.expectedColor = expectedColor
        self.expectedOled = expectedOled
        self.expectedText = expectedText
        self.completed = completed
        self.observed = observed
    }

    public var allControls: [String] {
        hold + controls
    }

    public func jsonObject() -> [String: Any] {
        var obj: [String: Any] = [
            "step": index,
            "instruction": instruction,
            "action": action,
            "hold": hold,
            "controls": controls,
            "completed": completed,
            "observed": observed,
        ]
        if let expectedColor { obj["expectedColor"] = expectedColor }
        if let expectedOled { obj["expectedOled"] = expectedOled }
        if let expectedText { obj["expectedText"] = expectedText }
        return obj
    }

    public static func parseFlags(_ args: [String], stepIndex: Int = 1, catalog: DeviceCatalog) -> Result<SequenceStep, Error> {
        var rawHold: [String] = []
        var rawControls: [String] = []
        var text: String?
        var color: String?
        var oled: String?
        var expect: String?
        var explicitAction: String?

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--hold":
                guard i + 1 < args.count else { return .failure(CmdError("missing value for --hold")) }
                rawHold.append(args[i + 1])
                i += 2
            case "--control":
                guard i + 1 < args.count else { return .failure(CmdError("missing value for --control")) }
                rawControls.append(args[i + 1])
                i += 2
            case "--text", "--instruction":
                guard i + 1 < args.count else { return .failure(CmdError("missing value for \(arg)")) }
                text = args[i + 1]
                i += 2
            case "--color":
                guard i + 1 < args.count else { return .failure(CmdError("missing value for --color")) }
                color = args[i + 1]
                i += 2
            case "--oled":
                guard i + 1 < args.count else { return .failure(CmdError("missing value for --oled")) }
                oled = args[i + 1]
                i += 2
            case "--expect":
                guard i + 1 < args.count else { return .failure(CmdError("missing value for --expect")) }
                expect = args[i + 1]
                i += 2
            case "--action":
                guard i + 1 < args.count else { return .failure(CmdError("missing value for --action")) }
                explicitAction = args[i + 1].lowercased()
                i += 2
            default:
                if arg.hasPrefix("--") {
                    return .failure(CmdError("unknown option: \(arg)"))
                }
                rawControls.append(arg)
                i += 1
            }
        }

        var hold: [String] = []
        for id in rawHold {
            guard let normalized = catalog.normalize(id), normalized != "none" else {
                return .failure(CmdError("unknown control ID: \(id)"))
            }
            hold.append(normalized)
        }

        var controls: [String] = []
        for id in rawControls {
            guard let normalized = catalog.normalize(id), normalized != "none" else {
                return .failure(CmdError("unknown control ID: \(id)"))
            }
            controls.append(normalized)
        }

        let trimmedText = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedColor = color?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedOled = oled?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedExpect = expect?.trimmingCharacters(in: .whitespacesAndNewlines)

        let action: String
        if let explicitAction, !explicitAction.isEmpty {
            action = explicitAction
        } else if !hold.isEmpty && !controls.isEmpty {
            action = "combo"
        } else if !hold.isEmpty {
            action = "hold"
        } else if controls.isEmpty {
            action = "observe"
        } else {
            action = "press"
        }

        let instruction: String
        if let trimmedText, !trimmedText.isEmpty {
            instruction = trimmedText
        } else if !hold.isEmpty, let first = controls.first {
            let holdNames = hold.map { catalog.displayName(for: $0) ?? $0.uppercased() }.joined(separator: " + ")
            let pressName = catalog.displayName(for: first) ?? first.uppercased()
            instruction = "Hold \(holdNames) and press \(pressName)"
        } else if let first = controls.first {
            instruction = catalog.instruction(for: first)
        } else if let trimmedExpect, !trimmedExpect.isEmpty {
            instruction = trimmedExpect
        } else {
            return .failure(CmdError("step requires at least one control or --text"))
        }

        return .success(SequenceStep(
            index: stepIndex,
            instruction: instruction,
            action: action,
            hold: hold,
            controls: controls,
            expectedColor: trimmedColor?.isEmpty == false ? trimmedColor : nil,
            expectedOled: trimmedOled?.isEmpty == false ? trimmedOled : nil,
            expectedText: trimmedExpect?.isEmpty == false ? trimmedExpect : nil,
            completed: false,
            observed: false
        ))
    }
}

public struct TutorSequence: Equatable {
    public var title: String
    public var autoAdvance: Bool
    public var currentIndex: Int // 0-based index into steps
    public var steps: [SequenceStep]

    public init(title: String, autoAdvance: Bool, currentIndex: Int, steps: [SequenceStep]) {
        self.title = title
        self.autoAdvance = autoAdvance
        self.currentIndex = currentIndex
        self.steps = steps
    }

    public var currentStep: SequenceStep? {
        guard steps.indices.contains(currentIndex) else { return nil }
        return steps[currentIndex]
    }

    public var isFinished: Bool {
        !steps.isEmpty && steps.allSatisfy(\.completed)
    }

    public mutating func renumber() {
        for i in steps.indices {
            steps[i].index = i + 1
        }
        if steps.isEmpty {
            currentIndex = 0
        } else {
            currentIndex = min(max(0, currentIndex), steps.count - 1)
        }
    }

    public func jsonObject() -> [String: Any] {
        [
            "title": title,
            "autoAdvance": autoAdvance,
            "currentStep": steps.isEmpty ? 0 : currentIndex + 1,
            "totalSteps": steps.count,
            "finished": isFinished,
            "steps": steps.map { $0.jsonObject() },
        ]
    }
}

/// HUD colours for a step's expected-colour hint: friendly names or `#RRGGBB`.
public enum ExpectedColorPalette {
    public static func resolve(_ raw: String) -> (color: Color, label: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        switch lower {
        case "red": return (Color(red: 1.0, green: 0.27, blue: 0.27), "Red")
        case "orange": return (Color(red: 1.0, green: 0.58, blue: 0.12), "Orange")
        case "amber": return (Color(red: 1.0, green: 0.72, blue: 0.14), "Amber")
        case "yellow": return (Color(red: 1.0, green: 0.86, blue: 0.14), "Yellow")
        case "green": return (Color(red: 0.22, green: 0.86, blue: 0.45), "Green")
        case "cyan", "teal": return (Color(red: 0.16, green: 0.84, blue: 0.98), lower.capitalized)
        case "blue": return (Color(red: 0.26, green: 0.56, blue: 1.0), "Blue")
        case "purple", "violet": return (Color(red: 0.74, green: 0.44, blue: 1.0), lower.capitalized)
        case "pink", "magenta": return (Color(red: 1.0, green: 0.36, blue: 0.72), lower.capitalized)
        case "white": return (.white, "White")
        case "off", "dim": return (Color(white: 0.35), lower.capitalized)
        default:
            if let hexColor = parseHexColor(lower) {
                return (hexColor, trimmed.uppercased())
            }
            return (Color(red: 1.0, green: 0.84, blue: 0.08), trimmed)
        }
    }

    private static func parseHexColor(_ hex: String) -> Color? {
        let s = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard s.count == 6, let rgb = UInt32(s, radix: 16) else { return nil }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}
