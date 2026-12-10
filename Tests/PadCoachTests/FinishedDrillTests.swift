import XCTest
@testable import APC64Kit
@testable import OverlayCore
@testable import PadCoach

/// A finished drill must look finished: no control stays highlighted and the HUD says so.
@MainActor
final class FinishedDrillTests: XCTestCase {
    func testFinishingADrillClearsTheHighlights() {
        let model = OverlayModel(startServices: false, autoClaimDAW: true, uiState: .memory())
        model.transport = MockAPC64Transport()
        let ports = ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]
        model.updatePorts(sources: ports, destinations: ports)

        _ = model.handle("seq start Check --auto-advance")
        _ = model.handle("seq add track:1 --color red")
        _ = model.handle("seq add shift --hold track:2")
        XCTAssertEqual(model.activePrimaryControls, ["track:1"])

        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: "track:1", velocity: 127)))
        XCTAssertEqual(model.activePrimaryControls, ["shift"])
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: "track:2", velocity: 127)))
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: "shift", velocity: 127)))

        XCTAssertEqual(model.sequence?.isFinished, true)
        XCTAssertEqual(model.activePrimaryControls, [])
        XCTAssertEqual(model.activeHoldControls, [])
        XCTAssertNil(model.activeExpectedColor)
        XCTAssertEqual(model.target.id, "none")
        XCTAssertEqual(model.target.instruction, "Done: Check")
    }

    func testASatisfyingPressFlashesBriefly() async throws {
        let model = OverlayModel(startServices: false, autoClaimDAW: true, uiState: .memory())
        model.transport = MockAPC64Transport()
        let ports = ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]
        model.updatePorts(sources: ports, destinations: ports)
        model.acknowledgementSeconds = 0.1

        _ = model.handle("seq start Check --auto-advance")
        _ = model.handle("seq add track:1")
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: "track:2", velocity: 127)))
        XCTAssertNil(model.acknowledgedControl, "a wrong press gets no check")
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: "track:1", velocity: 127)))
        XCTAssertEqual(model.acknowledgedControl, "track:1", "the last step's press is acknowledged too")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNil(model.acknowledgedControl)
    }
}
