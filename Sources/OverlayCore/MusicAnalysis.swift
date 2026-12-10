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
    /// The two corners fit no even grid: collect the rest of the bottom row, left to right.
    case waitingBottomRow(topRightNote: UInt8, notes: [UInt8])
    /// Then the pad directly above the bottom-left one, which gives the row offset.
    case waitingAboveBottomLeft(topRightNote: UInt8, bottomRow: [UInt8])
}

/// Calibrated mapping from incoming Note-mode MIDI notes to the pads of an 8x8 grid.
public struct NoteCalibration: Codable, Equatable {
    public let bottomLeftNote: UInt8
    public let topRightNote: UInt8
    public let colStep: Int
    public let rowStep: Int
    public let layoutGuess: String
    /// Measured layouts: the eight bottom-row notes, left to right. Every row repeats this
    /// note sequence shifted by `rowShift` positions (in-key layouts skip out-of-scale notes).
    public let bottomRow: [Int]?
    public let rowShift: Int?

    /// Layouts the two corner taps identify on their own.
    static let evenGrids: [Int: (rowStep: Int, name: String)] = [
        42: (5, "chromatic-4ths"),
        35: (4, "chromatic-maj3rds"),
        28: (3, "chromatic-min3rds"),
        63: (8, "chromatic-sequential"),
        91: (12, "chromatic-octaves"),
    ]

    public init(bottomLeftNote: UInt8, topRightNote: UInt8) {
        self.bottomLeftNote = bottomLeftNote
        self.topRightNote = topRightNote
        self.bottomRow = nil
        self.rowShift = nil
        let span = Int(topRightNote) - Int(bottomLeftNote)
        if let grid = Self.evenGrids[span] {
            self.colStep = 1; self.rowStep = grid.rowStep; self.layoutGuess = grid.name
        } else {
            // Approximate uniform grid stride; `calibrate start` measures these layouts instead.
            self.colStep = max(1, Int((Double(max(7, span)) / 42.0).rounded()))
            let remaining = max(7, span - 7 * self.colStep)
            self.rowStep = max(1, Int((Double(remaining) / 7.0).rounded()))
            self.layoutGuess = "linear-assumed"
        }
    }

    /// A layout measured from the whole bottom row, the pad above the bottom-left one and the
    /// top-right pad. Returns nil when the taps fit no repeating layout or the top-right check
    /// fails, which means a pad was missed or tapped out of order.
    public init?(bottomRow: [UInt8], aboveBottomLeftNote: UInt8, topRightNote: UInt8) {
        guard bottomRow.count == 8, zip(bottomRow, bottomRow.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        let row = bottomRow.map(Int.init)
        guard let sequence = Self.noteSequence(bottomRow: row),
              let shift = (1...64).first(where: { sequence($0) == Int(aboveBottomLeftNote) }),
              sequence(7 + 7 * shift) == Int(topRightNote) else { return nil }
        self.bottomLeftNote = bottomRow[0]
        self.topRightNote = topRightNote
        self.bottomRow = row
        self.rowShift = shift
        let steps = Set(zip(row, row.dropFirst()).map { $1 - $0 })
        self.colStep = steps.count == 1 ? steps.first! : 0
        self.rowStep = Int(aboveBottomLeftNote) - row[0]
        self.layoutGuess = steps.count == 1 ? "measured-grid" : "in-key"
    }

    /// The note at position `k` of the bottom row's sequence, extended to the right: either an
    /// even step, or a scale that repeats every octave.
    static func noteSequence(bottomRow row: [Int]) -> ((Int) -> Int)? {
        if let period = (2...7).first(where: { p in (0..<(8 - p)).allSatisfy { row[$0 + p] - row[$0] == 12 } }) {
            return { k in row[k % period] + 12 * (k / period) }
        }
        let steps = Set(zip(row, row.dropFirst()).map { $1 - $0 })
        if steps.count == 1, let step = steps.first {
            return { k in row[0] + k * step }
        }
        return nil
    }

    public func noteForPad(rowFromTop: Int, col: Int) -> Int {
        let rowFromBottom = 8 - rowFromTop
        if let bottomRow, let rowShift, let sequence = Self.noteSequence(bottomRow: bottomRow) {
            return sequence((col - 1) + rowFromBottom * rowShift)
        }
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
        var obj: [String: Any] = [
            "bottomLeftNote": Int(bottomLeftNote),
            "bottomLeftName": MIDINote.name(bottomLeftNote),
            "topRightNote": Int(topRightNote),
            "topRightName": MIDINote.name(topRightNote),
            "colStep": colStep,
            "rowStep": rowStep,
            "layoutGuess": layoutGuess,
            // Two-tap layouts are inferred from the corners; measured layouts are exact.
            "assumed": bottomRow == nil,
        ]
        if let bottomRow { obj["bottomRow"] = bottomRow }
        if let rowShift { obj["rowShift"] = rowShift }
        return obj
    }
}
