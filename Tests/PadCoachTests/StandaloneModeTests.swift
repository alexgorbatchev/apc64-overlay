import XCTest
@testable import APC64Kit
@testable import OverlayCore
@testable import PadCoach

/// An APC64 whose Device Mode is Standalone accepts the host claim silently and ignores every
/// light, OLED and mode message, so the app must notice and guide the user to Ableton Live mode.
@MainActor
final class StandaloneModeTests: XCTestCase {
    private let ports = ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]

    private func connectedModel() -> (OverlayModel, MockAPC64Transport) {
        let model = OverlayModel(startServices: false, autoClaimDAW: true, uiState: .memory())
        let mock = MockAPC64Transport()
        model.transport = mock
        model.standalonePollSeconds = 0.05
        model.updatePorts(sources: ports, destinations: ports)
        return (model, mock)
    }

    private func reply(deviceMode: UInt8, to model: OverlayModel) {
        var settings = APC64GlobalSettings(rawBytes: [UInt8](repeating: 0, count: 56))
        settings.deviceMode = deviceMode
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .globalSettingsReply(settings)))
    }

    private func globalReads(_ mock: MockAPC64Transport) -> Int {
        mock.sentSysEx.filter { $0.0 == APC64Protocol.globalSettingsReadRequest() }.count
    }

    func testClaimAsksForTheDeviceMode() {
        let (model, mock) = connectedModel()
        XCTAssertEqual(model.ownership, .activeDAW)
        XCTAssertEqual(globalReads(mock), 1, "claiming reads Global Settings to learn the Device Mode")
    }

    func testAbletonLiveModeKeepsControlWithoutAGuide() {
        let (model, _) = connectedModel()
        reply(deviceMode: 0, to: model)
        XCTAssertEqual(model.ownership, .activeDAW)
        XCTAssertNil(model.sequence)
        XCTAssertEqual(model.handle("oled 0 HELLO").text(), "ok")
    }

    func testStandaloneShowsTheSwitchAndRefusesHardwareOutput() throws {
        let (model, mock) = connectedModel()
        reply(deviceMode: 1, to: model)

        XCTAssertEqual(model.ownership, .standalone)
        XCTAssertFalse(model.dawModeActive)
        XCTAssertEqual(model.hudDeviceInfo.ownershipLabel, "STANDALONE")
        let step = try XCTUnwrap(model.sequence?.currentStep)
        XCTAssertEqual(model.sequence?.title, OverlayModel.standaloneGuideTitle)
        XCTAssertEqual(step.hold, ["shift"])
        XCTAssertEqual(step.controls, ["custom", "pad:3,1"])
        XCTAssertTrue(model.events.contains { $0.message.contains("Standalone") })

        let sentBefore = mock.sentChannel.count + mock.sentSysEx.count
        for command in ["mode session", "oled 0 HELLO", "oled-color 13", "led pad:1,1 5", "led-clear", "strip-led 1 1"] {
            let text = model.handle(command).text()
            XCTAssertTrue(text.contains("Standalone mode"), "\(command) explains the Standalone block: \(text)")
        }
        XCTAssertEqual(mock.sentChannel.count + mock.sentSysEx.count, sentBefore, "nothing is sent while Standalone")
        XCTAssertNil(model.deviceMode)
        XCTAssertEqual(model.stateJSON()["ownership"] as? String, "standalone")
    }

    func testSwitchingToAbletonLiveClaimsAgainAndClearsTheGuide() async throws {
        let (model, mock) = connectedModel()
        reply(deviceMode: 1, to: model)
        let readsAtStandalone = globalReads(mock)

        // The app polls the Device Mode while waiting.
        for _ in 0..<40 where globalReads(mock) < readsAtStandalone + 2 {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertGreaterThanOrEqual(globalReads(mock), readsAtStandalone + 2)

        let claimsBefore = mock.sentSysEx.filter { $0.0 == APC64Protocol.dawModeEnable }.count
        reply(deviceMode: 0, to: model)
        XCTAssertEqual(model.ownership, .activeDAW)
        XCTAssertNil(model.sequence, "the switch guide goes away once the device is in Ableton Live mode")
        XCTAssertEqual(mock.sentSysEx.filter { $0.0 == APC64Protocol.dawModeEnable }.count, claimsBefore + 1)
        XCTAssertEqual(model.handle("oled 0 HELLO").text(), "ok")

        // Polling stops once control is back.
        let readsAfter = globalReads(mock)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(globalReads(mock), readsAfter, "no further polling after the claim's own read")
    }

    func testAnAgentSequenceSurvivesTheSwitchBack() {
        let (model, _) = connectedModel()
        reply(deviceMode: 1, to: model)
        XCTAssertEqual(model.handle("seq start Drill").text().contains("Drill"), true)
        reply(deviceMode: 0, to: model)
        XCTAssertEqual(model.sequence?.title, "Drill", "only the app's own guide is cleared")
    }

    func testDisconnectAndReleaseStopWaiting() async throws {
        let (model, mock) = connectedModel()
        reply(deviceMode: 1, to: model)
        model.updatePorts(sources: [], destinations: [])
        XCTAssertEqual(model.ownership, .offline)
        let reads = globalReads(mock)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(globalReads(mock), reads, "a disconnected device is not polled")

        let (released, releasedMock) = connectedModel()
        reply(deviceMode: 1, to: released)
        XCTAssertEqual(released.handle("release").text(), "ok")
        XCTAssertEqual(released.ownership, .passive)
        let releasedReads = globalReads(releasedMock)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(globalReads(releasedMock), releasedReads, "released devices are not polled")
    }

    func testPassiveLaunchIgnoresTheDeviceMode() {
        let model = OverlayModel(startServices: false, autoClaimDAW: false, uiState: .memory())
        let mock = MockAPC64Transport()
        model.transport = mock
        model.updatePorts(sources: ports, destinations: ports)
        reply(deviceMode: 1, to: model)
        XCTAssertEqual(model.ownership, .passive)
        XCTAssertNil(model.sequence)
    }
}
