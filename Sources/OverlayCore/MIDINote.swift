import Foundation

public enum MIDINote {
    /// Scientific pitch name with middle C (60) as C4, e.g. 36 → "C2", 61 → "C#4".
    public static func name(_ note: UInt8) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let octave = Int(note) / 12 - 1
        return "\(names[Int(note) % 12])\(octave)"
    }
}
