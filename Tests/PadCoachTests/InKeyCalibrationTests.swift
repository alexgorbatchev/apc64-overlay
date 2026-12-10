import XCTest
@testable import APC64Kit
@testable import OverlayCore
@testable import PadCoach

/// In-key (scale) Note layouts skip out-of-scale notes, so the two corner taps cannot describe
/// them. Calibration then measures the bottom row and the row offset.
final class InKeyCalibrationTests: XCTestCase {
    /// C major from C2, each row starting a 4th (three scale steps) above the one below.
    private let cMajorRow: [UInt8] = [36, 38, 40, 41, 43, 45, 47, 48]
    private let cMajorDegrees = [0, 2, 4, 5, 7, 9, 11]

    private func cMajor(_ k: Int) -> Int { 36 + cMajorDegrees[k % 7] + 12 * (k / 7) }

    func testMeasuredScaleLayoutMapsEveryPad() throws {
        let topRight = UInt8(cMajor(7 + 7 * 3))
        let cal = try XCTUnwrap(NoteCalibration(bottomRow: cMajorRow, aboveBottomLeftNote: 41, topRightNote: topRight))
        XCTAssertEqual(cal.layoutGuess, "in-key")
        XCTAssertEqual(cal.rowShift, 3)
        for rowFromBottom in 0..<8 {
            for col in 1...8 {
                XCTAssertEqual(cal.noteForPad(rowFromTop: 8 - rowFromBottom, col: col), cMajor(col - 1 + rowFromBottom * 3))
            }
        }
        // A note on several pads lights all of them; F2 sits at the bottom row and the row above.
        XCTAssertEqual(cal.pads(forNote: 41), ["pad:7,1", "pad:8,4"])
        XCTAssertEqual(cal.jsonObject()["assumed"] as? Bool, false)
    }

    func testPentatonicRepeatsEveryFiveNotes() throws {
        let degrees = [0, 3, 5, 7, 10]
        func minorPenta(_ k: Int) -> Int { 45 + degrees[k % 5] + 12 * (k / 5) }
        let row = (0..<8).map { UInt8(minorPenta($0)) }
        let cal = try XCTUnwrap(NoteCalibration(bottomRow: row, aboveBottomLeftNote: UInt8(minorPenta(5)), topRightNote: UInt8(minorPenta(7 + 35))))
        XCTAssertEqual(cal.rowShift, 5, "octave row start")
        XCTAssertEqual(cal.noteForPad(rowFromTop: 1, col: 1), minorPenta(35))
    }

    func testChromaticRowWithAnUnusualRowStartIsMeasuredToo() throws {
        let row = (0..<8).map { UInt8(48 + $0) }
        let cal = try XCTUnwrap(NoteCalibration(bottomRow: row, aboveBottomLeftNote: 57, topRightNote: UInt8(48 + 7 + 7 * 9)))
        XCTAssertEqual(cal.layoutGuess, "measured-grid")
        XCTAssertEqual(cal.colStep, 1)
        XCTAssertEqual(cal.rowStep, 9)
    }

    func testTapsThatFitNoLayoutAreRejected() {
        XCTAssertNil(NoteCalibration(bottomRow: cMajorRow, aboveBottomLeftNote: 41, topRightNote: 99), "top-right check fails")
        XCTAssertNil(NoteCalibration(bottomRow: [36, 37, 39, 40, 43, 44, 50, 51], aboveBottomLeftNote: 41, topRightNote: 90), "no repeating pattern")
        XCTAssertNil(NoteCalibration(bottomRow: [36, 38, 38, 41, 43, 45, 47, 48], aboveBottomLeftNote: 41, topRightNote: 89), "not rising")
    }

    func testOldCalibrationFilesStillLoad() throws {
        let legacy = #"{"bottomLeftNote":36,"topRightNote":78,"colStep":1,"rowStep":5,"layoutGuess":"chromatic-4ths"}"#
        let cal = try JSONDecoder().decode(NoteCalibration.self, from: Data(legacy.utf8))
        XCTAssertNil(cal.bottomRow)
        XCTAssertEqual(cal.noteForPad(rowFromTop: 1, col: 8), 78)
    }

    @MainActor
    private func noteViewModel() -> OverlayModel {
        let model = OverlayModel(startServices: false, autoClaimDAW: true, uiState: .memory())
        model.transport = MockAPC64Transport()
        let ports = ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]
        model.updatePorts(sources: ports, destinations: ports)
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .padModeReport(.note)))
        return model
    }

    @MainActor
    private func tap(_ note: Int, on model: OverlayModel) {
        model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOn(channel: 1, note: UInt8(note), velocity: 90)))
        model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOff(channel: 1, note: UInt8(note), velocity: 0)))
    }

    @MainActor
    func testGuidedFlowWalksTheBottomRowOnTheHUD() throws {
        let model = noteViewModel()
        _ = model.handle("calibrate start")
        XCTAssertEqual(model.target.id, "pad:8,1")
        tap(36, on: model)
        XCTAssertEqual(model.target.id, "pad:1,8")
        tap(cMajor(7 + 21), on: model)

        // The corners fit no even grid, so the HUD walks the rest of the bottom row.
        for col in 2...8 {
            XCTAssertEqual(model.target.id, "pad:8,\(col)")
            XCTAssertTrue(model.target.instruction.contains("/10"), model.target.instruction)
            tap(cMajor(col - 1), on: model)
        }
        XCTAssertEqual(model.target.id, "pad:7,1")
        tap(41, on: model)

        XCTAssertEqual(model.calibrationPhase, .idle)
        XCTAssertEqual(model.noteCalibration?.layoutGuess, "in-key")
        XCTAssertNil(model.sequence)

        // Playing A2 now lights its pads.
        model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOn(channel: 1, note: 45, velocity: 90)))
        XCTAssertTrue(model.calibratedHeldPads.contains("pad:8,6"))
    }

    @MainActor
    func testARepeatedNoteAdvancesTheDrillOnEitherCopy() throws {
        let model = noteViewModel()
        _ = model.handle("calibrate start")
        tap(36, on: model)
        tap(cMajor(28), on: model)
        for col in 2...8 { tap(cMajor(col - 1), on: model) }
        tap(41, on: model)
        XCTAssertEqual(model.noteCalibration?.pads(forNote: 41), ["pad:7,1", "pad:8,4"])
        _ = model.handle("seq start Drill --auto-advance")
        _ = model.handle("seq add pad:8,4")
        _ = model.handle("seq add pad:7,1")
        tap(41, on: model)
        XCTAssertEqual(model.sequence?.currentIndex, 1, "F2 on the bottom row counts for pad 8,4")
        tap(41, on: model)
        XCTAssertEqual(model.sequence?.steps[1].observed, true, "and for its copy at 7,1")
    }

    @MainActor
    func testEvenGridsStillFinishAfterTwoTaps() {
        let model = noteViewModel()
        _ = model.handle("calibrate start")
        tap(36, on: model)
        tap(78, on: model)
        XCTAssertEqual(model.calibrationPhase, .idle)
        XCTAssertEqual(model.noteCalibration?.layoutGuess, "chromatic-4ths")
    }

    @MainActor
    func testAMissedTapStartsOver() {
        let model = noteViewModel()
        _ = model.handle("calibrate start")
        tap(36, on: model)
        tap(cMajor(28), on: model)
        for col in 2...8 { tap(cMajor(col - 1), on: model) }
        tap(43, on: model) // wrong pad above the bottom-left one: G2 instead of F2
        XCTAssertEqual(model.calibrationPhase, .waitingBottomLeft)
        XCTAssertEqual(model.target.id, "pad:8,1")
        XCTAssertTrue(model.events.contains { $0.message.contains("starting again") })
    }
}
