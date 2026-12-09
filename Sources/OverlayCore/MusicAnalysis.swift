import Foundation

public struct ChordMatch: Codable, Equatable {
    public let symbol: String
    public let root: String
    public let bass: String
    public let quality: String
    public let notes: [Int]

    public func jsonObject() -> [String: Any] {
        [
            "symbol": symbol,
            "root": root,
            "bass": bass,
            "quality": quality,
            "notes": notes,
        ]
    }
}

/// Deterministic chord recognizer for held MIDI notes.
public enum ChordRecognizer {
    private static let pitchNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    private struct Template {
        let intervals: Set<Int>
        let suffix: String
        let quality: String
        let priority: Int
    }

    private static let templates: [Template] = [
        // Triads
        Template(intervals: [0, 4, 7], suffix: "", quality: "major", priority: 100),
        Template(intervals: [0, 3, 7], suffix: "m", quality: "minor", priority: 99),
        Template(intervals: [0, 3, 6], suffix: "dim", quality: "diminished", priority: 95),
        Template(intervals: [0, 4, 8], suffix: "aug", quality: "augmented", priority: 94),
        Template(intervals: [0, 5, 7], suffix: "sus4", quality: "sus4", priority: 92),
        Template(intervals: [0, 2, 7], suffix: "sus2", quality: "sus2", priority: 91),
        // Sevenths
        Template(intervals: [0, 4, 7, 11], suffix: "maj7", quality: "major7", priority: 98),
        Template(intervals: [0, 3, 7, 10], suffix: "m7", quality: "minor7", priority: 97),
        Template(intervals: [0, 4, 7, 10], suffix: "7", quality: "dominant7", priority: 96),
        Template(intervals: [0, 3, 6, 10], suffix: "m7b5", quality: "half-dim7", priority: 93),
        Template(intervals: [0, 3, 6, 9], suffix: "dim7", quality: "dim7", priority: 93),
        Template(intervals: [0, 3, 7, 11], suffix: "mMaj7", quality: "minor-major7", priority: 90),
        Template(intervals: [0, 4, 7, 9], suffix: "6", quality: "major6", priority: 89),
        Template(intervals: [0, 3, 7, 9], suffix: "m6", quality: "minor6", priority: 88),
        // Add9 / 9ths
        Template(intervals: [0, 2, 4, 7], suffix: "add9", quality: "add9", priority: 87),
        Template(intervals: [0, 2, 3, 7], suffix: "madd9", quality: "madd9", priority: 86),
        Template(intervals: [0, 2, 4, 7, 11], suffix: "maj9", quality: "major9", priority: 85),
        Template(intervals: [0, 2, 3, 7, 10], suffix: "m9", quality: "minor9", priority: 85),
        Template(intervals: [0, 2, 4, 7, 10], suffix: "9", quality: "dominant9", priority: 84),
        // Power chord (2 pitch classes)
        Template(intervals: [0, 7], suffix: "5", quality: "power", priority: 70),
    ]

    public static func recognize(_ heldNotes: Set<UInt8>) -> ChordMatch? {
        let sorted = heldNotes.map(Int.init).sorted()
        guard let bassNote = sorted.first else { return nil }
        let pitchClasses = Set(sorted.map { $0 % 12 })
        guard pitchClasses.count >= 2 else { return nil }

        let bassPC = bassNote % 12
        var best: (score: Int, rootPC: Int, template: Template)?

        for rootPC in pitchClasses.sorted() {
            let intervals = Set(pitchClasses.map { ($0 - rootPC + 12) % 12 })
            for template in templates where template.intervals == intervals {
                // Prefer root-position matches strongly over inversions
                let score = template.priority + (rootPC == bassPC ? 20 : 0)
                if best == nil || score > best!.score {
                    best = (score, rootPC, template)
                }
            }
        }

        guard let winner = best else { return nil }
        let rootName = pitchNames[winner.rootPC]
        let bassName = pitchNames[bassPC]
        let baseSymbol = "\(rootName)\(winner.template.suffix)"
        let symbol = winner.rootPC == bassPC ? baseSymbol : "\(baseSymbol)/\(bassName)"
        return ChordMatch(
            symbol: symbol,
            root: rootName,
            bass: bassName,
            quality: winner.template.quality,
            notes: sorted
        )
    }

    public static func parseNoteNumber(_ raw: String) -> UInt8? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = UInt8(trimmed), direct <= 127 {
            return direct
        }
        let upper = trimmed.uppercased()
        guard !upper.isEmpty else { return nil }
        let chars = Array(upper)
        let base: Int
        switch chars[0] {
        case "C": base = 0
        case "D": base = 2
        case "E": base = 4
        case "F": base = 5
        case "G": base = 7
        case "A": base = 9
        case "B": base = 11
        default: return nil
        }
        var idx = 1
        var accidental = 0
        if idx < chars.count {
            if chars[idx] == "#" {
                accidental = 1
                idx += 1
            } else if chars[idx] == "B" {
                accidental = -1
                idx += 1
            }
        }
        guard idx < chars.count, let octave = Int(String(chars[idx...])) else { return nil }
        let note = (octave + 1) * 12 + base + accidental
        guard (0...127).contains(note) else { return nil }
        return UInt8(note)
    }
}

public enum CalibrationPhase: Equatable {
    case idle
    case waitingBottomLeft
    case waitingTopRight(bottomLeftNote: UInt8)
}

/// Calibrated mapping from incoming Note-mode MIDI notes to the pads of an 8x8 grid.
public struct NoteCalibration: Codable, Equatable {
    public let bottomLeftNote: UInt8
    public let topRightNote: UInt8
    public let colStep: Int
    public let rowStep: Int
    public let layoutGuess: String

    public init(bottomLeftNote: UInt8, topRightNote: UInt8) {
        self.bottomLeftNote = bottomLeftNote
        self.topRightNote = topRightNote
        let span = Int(topRightNote) - Int(bottomLeftNote)
        // Common grid Note layouts across 7 column steps + 7 row steps:
        // Chromatic 4ths: 7*1 + 7*5 = 42
        // Chromatic 3rds: 7*1 + 7*3 = 28 (minor 3rds) or 7*1 + 7*4 = 35 (major 3rds)
        // Sequential chromatic: 7*1 + 7*8 = 63
        // Chromatic octave rows: 7*1 + 7*12 = 91
        switch span {
        case 42:
            self.colStep = 1; self.rowStep = 5; self.layoutGuess = "chromatic-4ths"
        case 35:
            self.colStep = 1; self.rowStep = 4; self.layoutGuess = "chromatic-maj3rds"
        case 28:
            self.colStep = 1; self.rowStep = 3; self.layoutGuess = "chromatic-min3rds"
        case 63:
            self.colStep = 1; self.rowStep = 8; self.layoutGuess = "chromatic-sequential"
        case 91:
            self.colStep = 1; self.rowStep = 12; self.layoutGuess = "chromatic-octaves"
        default:
            // Approximate uniform grid stride for custom/diatonic scales
            self.colStep = max(1, Int((Double(max(7, span)) / 42.0).rounded()))
            let remaining = max(7, span - 7 * self.colStep)
            self.rowStep = max(1, Int((Double(remaining) / 7.0).rounded()))
            self.layoutGuess = "linear-assumed"
        }
    }

    public func noteForPad(rowFromTop: Int, col: Int) -> Int {
        let rowFromBottom = 8 - rowFromTop
        return Int(bottomLeftNote) + rowFromBottom * rowStep + (col - 1) * colStep
    }

    public func pads(forNote note: UInt8) -> [String] {
        let target = Int(note)
        var matches: [String] = []
        for row in 1...8 {
            for col in 1...8 {
                if noteForPad(rowFromTop: row, col: col) == target {
                    matches.append("pad:\(row),\(col)")
                }
            }
        }
        return matches
    }

    public func jsonObject() -> [String: Any] {
        [
            "bottomLeftNote": Int(bottomLeftNote),
            "bottomLeftName": MIDINote.name(bottomLeftNote),
            "topRightNote": Int(topRightNote),
            "topRightName": MIDINote.name(topRightNote),
            "colStep": colStep,
            "rowStep": rowStep,
            "layoutGuess": layoutGuess,
            "assumed": true,
        ]
    }
}
