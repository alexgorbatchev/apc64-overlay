import XCTest
@testable import APC64Kit
@testable import OverlayCore
@testable import PadCoach

/// The APC64 lights the current drill step, and only that step, so the device never points
/// ahead of the HUD.
@MainActor
final class StepLightsTests: XCTestCase {
    private let ports = ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]

    private func hostModel() -> (OverlayModel, MockAPC64Transport) {
        let model = OverlayModel(startServices: false, autoClaimDAW: true, uiState: .memory())
        let mock = MockAPC64Transport()
        model.transport = mock
        model.updatePorts(sources: ports, destinations: ports)
        return (model, mock)
    }

    private func led(_ id: String, _ color: UInt8, _ behavior: UInt8) -> [UInt8] {
        APC64Protocol.controlLEDMessage(id: id, color: color, behavior: behavior)!
    }

    private func press(_ id: String, _ model: OverlayModel) {
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: id, velocity: 127)))
    }

    func testOnlyTheCurrentStepIsLitAndTheLightMovesOn() {
        let (model, mock) = hostModel()
        _ = model.handle("seq start Drill --auto-advance")
        _ = model.handle("seq add pad:1,1 --color red")
        _ = model.handle("seq add track:2 --hold shift")
        let red = APC64Palette.parseIndex("red")!
        XCTAssertEqual(model.stepLights, ["pad:1,1": LEDCommand(color: red, behavior: OverlayModel.stepPulse)])
        XCTAssertTrue(mock.sentChannel.contains { $0.0 == led("pad:1,1", red, OverlayModel.stepPulse) })
        XCTAssertFalse(mock.sentChannel.contains { $0.0.count == 3 && $0.0[1] == APC64Protocol.controlIDToDAWNote("track:2")!.note && $0.0[2] != 0 }, "step 2 is dark until it is current")

        mock.sentChannel.removeAll()
        press("pad:1,1", model)
        XCTAssertTrue(mock.sentChannel.contains { $0.0 == led("pad:1,1", 0, 6) }, "step 1 goes dark")
        XCTAssertTrue(mock.sentChannel.contains { $0.0 == led("track:2", OverlayModel.stepWhite, OverlayModel.stepPulse) })
        XCTAssertTrue(mock.sentChannel.contains { $0.0 == led("shift", OverlayModel.holdOrange, 6) })

        mock.sentChannel.removeAll()
        _ = model.handle("clear")
        XCTAssertTrue(model.stepLights.isEmpty)
        XCTAssertTrue(mock.sentChannel.contains { $0.0 == led("track:2", 0, 6) })
        XCTAssertTrue(mock.sentChannel.contains { $0.0 == led("shift", 0, 6) })
    }

    func testAgentLightsComeBackAfterTheStep() {
        let (model, mock) = hostModel()
        XCTAssertEqual(model.handle("led track:1 blue").text(), "ok")
        let blue = APC64Palette.parseIndex("blue")!
        _ = model.handle("seq start Drill --auto-advance")
        _ = model.handle("seq add track:1")
        mock.sentChannel.removeAll()
        press("track:1", model)
        XCTAssertTrue(mock.sentChannel.contains { $0.0 == led("track:1", blue, 6) }, "the agent's blue light returns")
    }

    func testNoStepLightsWithoutHostControl() {
        let model = OverlayModel(startServices: false, autoClaimDAW: false, uiState: .memory())
        let mock = MockAPC64Transport()
        model.transport = mock
        model.updatePorts(sources: ports, destinations: ports)
        _ = model.handle("show track:1")
        XCTAssertTrue(model.stepLights.isEmpty)
        XCTAssertTrue(mock.sentChannel.isEmpty)
    }
}
