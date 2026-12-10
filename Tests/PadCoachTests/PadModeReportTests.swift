import XCTest
@testable import APC64Kit
@testable import OverlayCore
@testable import PadCoach

/// The APC64 reports every pad view it enters, including the configuration views that pressing
/// NOTE or STEP SEQ again toggles into, and the Global menu.
final class PadModeReportTests: XCTestCase {
    private func report(_ value: UInt8) -> DecodedHardwareMessage {
        APC64Protocol.decodeSysEx(APC64Protocol.akaiSysEx(command: 0x19, payload: [value]))
    }

    func testConfigurationViewsAndGlobalDecode() {
        XCTAssertEqual(report(4), .padModeReport(.noteConfig))
        XCTAssertEqual(report(7), .padModeReport(.stepSeqConfig))
        XCTAssertEqual(report(10), .padModeReport(.global))
    }

    func testConfigurationViewsHighlightTheButtonThatOpenedThem() {
        XCTAssertEqual(APC64PadMode.noteConfig.controlID, "note")
        XCTAssertEqual(APC64PadMode.stepSeqConfig.controlID, "step-seq")
        XCTAssertEqual(APC64PadMode.global.controlID, "custom")
        XCTAssertEqual(APC64PadMode.noteConfig.cliName, "note-config")
        XCTAssertEqual(APC64PadMode.noteConfig.displayName, "NOTE CONFIG")
    }

    func testConfigurationViewsCannotBeRequestedFromTheCLI() {
        XCTAssertNil(APC64PadMode.parse("note-config"))
        XCTAssertNil(APC64PadMode.parse("global"))
    }

    @MainActor
    func testModelTracksTheNoteConfigView() {
        let model = OverlayModel(startServices: false, autoClaimDAW: true, uiState: .memory())
        model.transport = MockAPC64Transport()
        let ports = ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]
        model.updatePorts(sources: ports, destinations: ports)
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .padModeReport(.noteConfig)))
        XCTAssertEqual(model.deviceMode, .noteConfig)
        XCTAssertEqual(model.stateJSON()["currentMode"] as? String, "note-config")
    }
}
