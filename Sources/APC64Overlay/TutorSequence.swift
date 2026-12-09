import Foundation
import SwiftUI

struct SequenceStep: Codable, Identifiable, Equatable {
    var index: Int // 1-based display index
    var instruction: String
    var action: String // press, hold, combo, turn, slide, observe
    var hold: [String]
    var controls: [String]
    var expectedColor: String?
    var expectedOled: String?
    var expectedText: String?
    var completed: Bool
    var observed: Bool

    var id: Int { index }

    var allControls: [String] {
        hold + controls
    }

    func jsonObject() -> [String: Any] {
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
}

struct TutorSequence: Equatable {
    var title: String
    var autoAdvance: Bool
    var currentIndex: Int // 0-based index into steps
    var steps: [SequenceStep]

    var currentStep: SequenceStep? {
        guard steps.indices.contains(currentIndex) else { return nil }
        return steps[currentIndex]
    }

    var isFinished: Bool {
        !steps.isEmpty && steps.allSatisfy(\.completed)
    }

    func jsonObject() -> [String: Any] {
        [
            "title": title,
            "autoAdvance": autoAdvance,
            "currentStep": currentIndex + 1,
            "totalSteps": steps.count,
            "finished": isFinished,
            "steps": steps.map { $0.jsonObject() },
        ]
    }

    static func parse(jsonString: String) -> Result<TutorSequence, Error> {
        guard let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(CmdError("usage: sequence <json with steps array>"))
        }
        guard let rawSteps = root["steps"] as? [[String: Any]], !rawSteps.isEmpty else {
            return .failure(CmdError("sequence requires a non-empty 'steps' array"))
        }

        let title = (root["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = (title?.isEmpty == false) ? title! : "GUIDED SEQUENCE"
        let autoAdvance = (root["autoAdvance"] as? Bool) ?? false

        var parsedSteps: [SequenceStep] = []
        for (idx, item) in rawSteps.enumerated() {
            let rawHold = (item["hold"] as? [String]) ?? []
            var rawControls = (item["controls"] as? [String]) ?? []
            if rawControls.isEmpty, let single = item["control"] as? String, !single.isEmpty {
                rawControls = [single]
            }

            var hold: [String] = []
            for id in rawHold {
                guard let normalized = ControlID.normalize(id), normalized != "none" else {
                    return .failure(CmdError("step \(idx + 1): unknown control ID: \(id)"))
                }
                hold.append(normalized)
            }

            var controls: [String] = []
            for id in rawControls {
                guard let normalized = ControlID.normalize(id), normalized != "none" else {
                    return .failure(CmdError("step \(idx + 1): unknown control ID: \(id)"))
                }
                controls.append(normalized)
            }

            let rawAction = (item["action"] as? String)?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let action: String
            if let rawAction, !rawAction.isEmpty {
                action = rawAction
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
            if let text = (item["instruction"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                instruction = text
            } else if !hold.isEmpty, let first = controls.first {
                let holdNames = hold.map { FaceplateLayout.control(for: $0)?.displayName ?? $0.uppercased() }.joined(separator: " + ")
                let pressName = FaceplateLayout.control(for: first)?.displayName ?? first.uppercased()
                instruction = "Hold \(holdNames) and press \(pressName)"
            } else if let first = controls.first {
                instruction = ControlID.instruction(first)
            } else {
                return .failure(CmdError("step \(idx + 1): requires instruction or controls"))
            }

            let expectedColor = (item["expectedColor"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let expectedOled = (item["expectedOled"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let expectedText = (item["expectedText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            parsedSteps.append(SequenceStep(
                index: idx + 1,
                instruction: instruction,
                action: action,
                hold: hold,
                controls: controls,
                expectedColor: expectedColor?.isEmpty == false ? expectedColor : nil,
                expectedOled: expectedOled?.isEmpty == false ? expectedOled : nil,
                expectedText: expectedText?.isEmpty == false ? expectedText : nil,
                completed: false,
                observed: false
            ))
        }

        return .success(TutorSequence(
            title: resolvedTitle,
            autoAdvance: autoAdvance,
            currentIndex: 0,
            steps: parsedSteps
        ))
    }
}

enum ExpectedColorPalette {
    static func resolve(_ raw: String) -> (color: Color, label: String) {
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

    /// Approximate Ableton/APC64 128-color palette lookup for LED feedback on the HUD.
    static func paletteColor(_ index: UInt8) -> Color {
        switch index {
        case 0: return Color(white: 0.30)
        case 1...3: return Color(white: 0.90)
        case 4...7: return Color(red: 1.0, green: 0.25, blue: 0.25) // red
        case 8...11: return Color(red: 1.0, green: 0.56, blue: 0.14) // orange
        case 12...15: return Color(red: 1.0, green: 0.86, blue: 0.14) // yellow
        case 16...27: return Color(red: 0.22, green: 0.90, blue: 0.45) // green
        case 28...39: return Color(red: 0.16, green: 0.86, blue: 0.98) // cyan/teal
        case 40...47: return Color(red: 0.26, green: 0.56, blue: 1.0) // blue
        case 48...55: return Color(red: 0.72, green: 0.42, blue: 1.0) // purple
        case 56...63: return Color(red: 1.0, green: 0.34, blue: 0.72) // pink/magenta
        default:
            let hue = Double(index % 64) / 64.0
            return Color(hue: hue, saturation: 0.85, brightness: 0.95)
        }
    }
}
