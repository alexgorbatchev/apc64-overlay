import AppKit
import SwiftUI
import XCTest
@testable import APC64Kit
@testable import APC64Overlay
@testable import LaunchpadKit
@testable import OverlayCore

@MainActor
final class LaunchpadDriverTests: XCTestCase {
    private let lpPorts = ["LPProMK3 MIDI", "LPProMK3 DAW", "LPProMK3 DIN"]
    private let apcPorts = ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]

    /// A model whose Launchpad is connected (and so active, with no APC64), recording traffic.
    private func connectedModel(state: UIStateStore? = nil) -> (OverlayModel, MockAPC64Transport, MockAPC64Transport) {
        let driver = LaunchpadDriver(startServices: false)
        let lpMock = MockAPC64Transport()
        driver.transport = lpMock
        let model = OverlayModel(startServices: false, autoClaimDAW: true, uiState: state ?? .memory(), launchpad: driver)
        let apcMock = MockAPC64Transport()
        model.transport = apcMock
        driver.updatePorts(sources: lpPorts, destinations: lpPorts)
        return (model, lpMock, apcMock)
    }

    private func midi(_ model: OverlayModel, _ bytes: [UInt8], daw: Bool = false) {
        guard let message = LaunchpadDevice.decode(bytes) else { return XCTFail("undecodable \(bytes)") }
        model.launchpad.ingest(source: daw ? "LPProMK3 DAW" : "LPProMK3 MIDI", isDAWPort: daw, message: message)
    }

    private func layout(_ model: OverlayModel, _ layout: LaunchpadLayout) {
        midi(model, LaunchpadProtocol.selectLayout(layout))
    }

    func testConnectingSelectsTheLaunchpadAndQueriesIt() {
        let (model, lp, _) = connectedModel()
        XCTAssertEqual(model.activeDevice, .launchpad, "the only connected device becomes active")
        XCTAssertEqual(model.launchpad.ownership, .passive, "observe-only by default")
        let sentSysEx = lp.sentSysEx.map(\.0)
        XCTAssertEqual(sentSysEx.filter { $0 == LaunchpadProtocol.identityRequest }.count, 2, "identity asked on both ports")
        XCTAssertTrue(sentSysEx.contains(LaunchpadProtocol.layoutRequest))
        XCTAssertEqual(Set(lp.sentSysEx.compactMap(\.1)), ["LPProMK3 MIDI", "LPProMK3 DAW"])
        XCTAssertEqual(model.events.first?.kind, "device")
        XCTAssertEqual(model.manual.source, LaunchpadDevice.userGuide, "the manual follows the device")

        midi(model, [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x00, 0x20, 0x29, 0x13, 0x01, 0x00, 0x00, 0x00, 0x04, 0x05, 0x08, 0xF7])
        XCTAssertEqual(model.launchpad.firmware, "0458")
        let state = model.stateJSON()
        XCTAssertEqual(state["device"] as? String, "launchpad")
        XCTAssertEqual(state["connected"] as? Bool, true)
        XCTAssertEqual(state["ownership"] as? String, "passive")
        XCTAssertEqual(state["firmware"] as? String, "0458")
        XCTAssertNil(state["stripValues"], "APC64-only fields are left out")

        model.launchpad.updatePorts(sources: [], destinations: [])
        XCTAssertEqual(model.launchpad.ownership, .offline)
        XCTAssertNil(model.launchpad.layout)
    }

    func testDeviceCommandSwitchingAndPersistence() throws {
        let store = UIStateStore.memory()
        let (model, _, apc) = connectedModel(state: store)
        let listing = try XCTUnwrap(model.handle("device"))
        guard case .json(let raw) = listing, let obj = raw as? [String: Any] else { return XCTFail("expected JSON") }
        XCTAssertEqual(obj["device"] as? String, "launchpad")
        XCTAssertEqual((obj["devices"] as? [[String: Any]])?.count, 2)
        XCTAssertNil(store.state.activeDevice, "automatic switches are not saved as a choice")

        // Connect the APC64 too; the Launchpad stays active and the APC64 is not taken over.
        model.updatePorts(sources: apcPorts, destinations: apcPorts)
        XCTAssertEqual(model.activeDevice, .launchpad)
        XCTAssertEqual(model.ownership, .passive)
        XCTAssertFalse(apc.sentSysEx.contains { $0.0 == APC64Protocol.dawModeEnable })

        XCTAssertTrue(model.handle("device apc64").text().contains("\"device\":\"apc64\""))
        XCTAssertEqual(model.activeDevice, .apc64)
        XCTAssertEqual(store.state.activeDevice, "apc64")
        XCTAssertEqual(model.ownership, .activeDAW, "the active APC64 is taken over")
        XCTAssertEqual(model.manual.source, APC64Device.userGuide)

        _ = model.handle("show play")
        XCTAssertNotNil(model.sequence)
        XCTAssertTrue(model.handle("device launchpad").text().contains("launchpad"))
        XCTAssertEqual(model.ownership, .passive, "switching away releases the APC64")
        XCTAssertNil(model.sequence, "device-specific cues close on switch")
        XCTAssertEqual(store.state.activeDevice, "launchpad")
        XCTAssertTrue(model.handle("device nokia").text().hasPrefix("error: usage: device"))
        XCTAssertEqual(model.handle("device launchpad").text(), "{\"connected\":true,\"device\":\"launchpad\"}")

        // A saved choice is restored at launch.
        let restored = OverlayModel(startServices: false, autoClaimDAW: false, uiState: store, launchpad: LaunchpadDriver(startServices: false))
        XCTAssertEqual(restored.activeDevice, .launchpad)
    }

    func testInactiveAPC64InputIsIgnored() {
        let (model, _, _) = connectedModel()
        let before = model.events.count
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .controlPress(controlID: "play", velocity: 127)))
        model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOn(channel: 1, note: 60, velocity: 100)))
        XCTAssertEqual(model.events.count, before)
        XCTAssertTrue(model.heldNotes.isEmpty)
        XCTAssertTrue(model.activeHeldControls.isEmpty)
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .identityReply(APC64Identity(firmware: "1.2.1.6", serial: "S"))))
        XCTAssertEqual(model.identity?.firmware, "1.2.1.6", "replies to APC64 requests still land")
    }

    func testAPC64OnlyCommandsAreRefusedAndLaunchpadCommandsParse() {
        let (model, _, _) = connectedModel()
        XCTAssertTrue(model.handle("oled 0 HI").text().contains("oled is an APC64 command"))
        XCTAssertTrue(model.handle("global").text().contains("APC64 command"))
        XCTAssertEqual(LaunchpadCommand.parse(["claim"])?.value, .claim)
        XCTAssertEqual(LaunchpadCommand.parse(["led", "pad:-1,1", "red", "pulse"])?.value, .led(controlID: "pad:8,1", color: 5, behavior: .pulse))
        XCTAssertEqual(LaunchpadCommand.parse(["rgb", "play", "#FF0000"])?.value, .rgb(controlID: "play", rgb: [255, 0, 0]))
        XCTAssertEqual(LaunchpadCommand.parse(["mode", "programmer"])?.value, .mode(.programmer))
        XCTAssertEqual(LaunchpadCommand.parse(["mode", "live"])?.value, .mode(.live))
        XCTAssertEqual(LaunchpadCommand.parse(["mode", "note"])?.value, .mode(.layout(.note)))
        XCTAssertEqual(LaunchpadCommand.parse(["raw-midi", "90", "0B", "05"])?.value, .rawMIDI([0x90, 0x0B, 0x05], portHint: nil))
        XCTAssertEqual(LaunchpadCommand.parse(["raw-sysex", "F0", "7E", "7F", "06", "01", "F7"])?.value, .rawSysEx(LaunchpadProtocol.identityRequest))
        XCTAssertNil(LaunchpadCommand.parse(["show", "play"]), "shared commands fall through")
        XCTAssertNil(LaunchpadCommand.parse([]))
        for (args, message) in [
            (["mode"], "usage: mode"), (["mode", "dance"], "usage: mode"),
            (["led", "pad:1,1"], "usage: led"), (["led", "setup", "red"], "has no LED"), (["led", "play", "nope"], "invalid color"),
            (["led", "play", "red", "strobe"], "behavior must be"), (["rgb", "play"], "usage: rgb"), (["rgb", "setup", "red"], "has no LED"),
            (["rgb", "play", "nope"], "invalid color"), (["raw-midi", "zz"], "usage: raw-midi"), (["raw-midi"], "usage: raw-midi"), (["raw-sysex", "90"], "usage: raw-sysex"),
        ] {
            guard case .failure(let error)? = LaunchpadCommand.parse(args) else {
                XCTFail("expected failure for \(args)")
                continue
            }
            XCTAssertTrue(error.localizedDescription.contains(message), "\(args): \(error.localizedDescription)")
        }
        XCTAssertEqual(LaunchpadModeRequest.parse("standalone"), .live)
        XCTAssertEqual(LaunchpadCommand.parseHex("0x90,0b 05"), [0x90, 0x0B, 0x05])
    }

    func testProgrammerModePadsButtonsLightsAndMirror() throws {
        let (model, lp, _) = connectedModel()
        XCTAssertTrue(model.handle("led pad:1,1 red").text().contains("needs DAW mode"), "nothing to light in Live mode")
        XCTAssertTrue(model.handle("rgb pad:1,1 red").text().contains("needs Programmer mode"))

        XCTAssertEqual(model.handle("mode programmer").text(), "ok")
        XCTAssertTrue(lp.sentSysEx.contains { $0.0 == LaunchpadProtocol.programmerMode(true) })
        XCTAssertEqual(model.launchpad.layout, .programmer)
        XCTAssertEqual(model.stateJSON()["ownership"] as? String, "programmer")

        lp.sentChannel.removeAll()
        XCTAssertEqual(model.handle("led pad:-1,1 red").text(), "ok")
        XCTAssertEqual(model.handle("led play green pulse").text(), "ok")
        XCTAssertEqual(lp.sentChannel.map(\.0), [[0x90, 11, 5], [0xB2, 20, 21]])
        XCTAssertEqual(Set(lp.sentChannel.compactMap(\.1)), ["LPProMK3 MIDI"], "Programmer lighting uses the MIDI port")
        XCTAssertEqual(model.handle("rgb shift #FF8000").text(), "ok")
        XCTAssertTrue(lp.sentSysEx.contains { $0.0 == LaunchpadProtocol.rgbLights([(index: 90, rgb: [255, 128, 0])]) })

        let lights = model.deviceLights
        XCTAssertEqual(lights["pad:8,1"]?.rgb, LaunchpadPalette.rgb(for: 5))
        XCTAssertEqual(lights["play"]?.animation, .pulse(1.0), "Launchpad pulse spans two beats")
        XCTAssertEqual(lights["shift"]?.rgb, [255, 128, 0])
        XCTAssertNotNil(model.stateJSON()["deviceLights"])

        // Pads arrive as notes 11–88 and buttons as CCs on the MIDI port.
        midi(model, [0x90, 11, 90])
        XCTAssertEqual(model.activeHeldControls, ["pad:8,1"])
        XCTAssertEqual(model.events.first?.kind, "press")
        XCTAssertEqual(model.events.first?.controlId, "pad:8,1")
        midi(model, [0x90, 11, 0])
        XCTAssertTrue(model.activeHeldControls.isEmpty)
        midi(model, [0xB0, 90, 127])
        XCTAssertTrue(model.stateJSON()["shiftHeld"] as? Bool == true)
        midi(model, [0xB0, 90, 0])
        XCTAssertEqual(model.events.first?.kind, "release")
        midi(model, [0xA0, 11, 40])
        XCTAssertEqual(model.events.first?.kind, "aftertouch")
        midi(model, [0xD0, 40])
        XCTAssertEqual(model.events.first?.kind, "pressure")

        // Turning one light off, then clearing everything.
        _ = model.handle("led play off")
        XCTAssertNil(model.deviceLights["play"])
        _ = model.handle("rgb shift #000000")
        XCTAssertNil(model.deviceLights["shift"])
        lp.sentChannel.removeAll()
        XCTAssertEqual(model.handle("led-clear").text(), "ok")
        XCTAssertEqual(lp.sentChannel.map(\.0), [[0x90, 11, 0]])
        XCTAssertTrue(model.deviceLights.isEmpty)

        // Leaving Programmer mode returns to Live and asks for the layout.
        _ = model.handle("led pad:1,1 blue")
        XCTAssertEqual(model.handle("mode live").text(), "ok")
        XCTAssertNil(model.launchpad.layout)
        XCTAssertTrue(model.deviceLights.isEmpty, "Live layouts draw their own pads")
    }

    func testDAWModeSessionViewAndRelease() {
        let (model, lp, _) = connectedModel()
        XCTAssertTrue(model.handle("mode session").text().contains("needs DAW mode"))
        XCTAssertEqual(model.handle("claim").text(), "ok")
        XCTAssertEqual(model.launchpad.ownership, .daw)
        XCTAssertTrue(lp.sentSysEx.contains { $0.0 == LaunchpadProtocol.dawMode(true) })
        XCTAssertEqual(model.handle("mode session").text(), "ok")
        XCTAssertTrue(lp.sentSysEx.contains { $0.0 == LaunchpadProtocol.selectLayout(.session) })

        lp.sentChannel.removeAll()
        XCTAssertEqual(model.handle("led pad:1,1 yellow flash").text(), "ok")
        XCTAssertEqual(lp.sentChannel.first?.0, [0x91, 81, 13])
        XCTAssertEqual(lp.sentChannel.first?.1, "LPProMK3 DAW", "Session lighting uses the DAW port")
        XCTAssertEqual(model.deviceLights["pad:1,1"]?.animation, .blink(0.5))

        // Session pads report positions on the DAW port; buttons arrive as DAW-port CCs.
        midi(model, [0x90, 81, 127], daw: true)
        XCTAssertEqual(model.activeHeldControls, ["pad:1,1"])
        midi(model, [0x80, 81, 0], daw: true)
        midi(model, [0xB0, 101, 127], daw: true)
        XCTAssertEqual(model.events.first?.controlId, "track:1")

        // Returning to Session view repaints the app's lights.
        layout(model, .note)
        XCTAssertTrue(model.deviceLights.isEmpty, "Note view is device-drawn")
        lp.sentChannel.removeAll()
        layout(model, .session)
        XCTAssertEqual(lp.sentChannel.map(\.0), [[0x91, 81, 13]])

        XCTAssertEqual(model.handle("release").text(), "ok")
        XCTAssertTrue(lp.sentSysEx.contains { $0.0 == LaunchpadProtocol.dawMode(false) })
        XCTAssertEqual(model.launchpad.ownership, .passive)
        XCTAssertTrue(model.launchpad.lights.isEmpty)
        XCTAssertTrue(model.handle("release").text().contains("not in DAW or Programmer mode"))
    }

    func testMusicalNotesChordsCalibrationAndGuidedSteps() {
        let (model, _, _) = connectedModel()
        layout(model, .note)
        XCTAssertEqual(model.stateJSON()["currentMode"] as? String, "note")
        XCTAssertEqual(model.events.first?.kind, "mode")

        for note: UInt8 in [60, 64, 67] {
            midi(model, [0x90, note, 100])
        }
        XCTAssertEqual(model.currentChord?.symbol, "C")
        XCTAssertTrue(model.activeHeldControls.isEmpty, "musical notes are not pad positions")
        for note: UInt8 in [60, 64, 67] {
            midi(model, [0x90, note, 0])
        }
        XCTAssertNil(model.currentChord)

        // With a calibrated Note layout, notes light their pads.
        _ = model.handle("calibrate set C2 F#5")
        midi(model, [0x90, 36, 100])
        XCTAssertTrue(model.allHeldControlsForHUD.contains("pad:8,1"))
        midi(model, [0x80, 36, 0])
        XCTAssertEqual(model.events.first?.controlId, "pad:8,1")
        XCTAssertTrue(model.calibratedHeldPads.isEmpty)

        // A guided step uses Launchpad control IDs and advances on the observed mode change.
        XCTAssertTrue(model.handle("show sequencer --text \"Open the sequencer\"").text().contains("sequencer"))
        XCTAssertTrue(model.handle("show volume").text().hasPrefix("error: unknown control ID"), "APC64-only control")
        _ = model.handle("seq start Drill --auto-advance")
        _ = model.handle("seq add sequencer")
        _ = model.handle("seq add chord")
        layout(model, .sequencerSteps)
        XCTAssertEqual(model.sequence?.currentIndex, 1, "entering the sequencer completes step 1")
        XCTAssertEqual(model.handle("highlight quantize").text(), "ok")
        XCTAssertEqual(model.target.id, "quantise")
        XCTAssertEqual(model.target.instruction, "Press QUANTISE")
        XCTAssertTrue(model.handle("point 10 10 --color red").text().contains("screenMarkers"), "colours come from the Launchpad palette")

        midi(model, [0xB0, 93, 127])
        XCTAssertEqual(model.events.first?.kind, "cc", "outside Programmer mode, MIDI-port CCs are not buttons")
        midi(model, [0xF0, 0x01, 0xF7])
        XCTAssertEqual(model.events.first?.kind, "sysex")
    }

    func testProgrammerReentryRepaintsAllLightsAndStopReleases() {
        let (model, lp, _) = connectedModel()
        _ = model.handle("mode programmer")
        _ = model.handle("led pad:1,1 red")
        _ = model.handle("led pad:1,2 green flash")
        _ = model.handle("rgb play #00FF00")
        lp.sentChannel.removeAll()
        lp.sentSysEx.removeAll()
        layout(model, .programmer)
        XCTAssertEqual(lp.sentChannel.map(\.0), [[0x90, 81, 5], [0x91, 82, 21]], "palette lights repainted in ID order")
        XCTAssertEqual(lp.sentSysEx.map(\.0), [LaunchpadProtocol.rgbLights([(index: 20, rgb: [0, 255, 0])])])

        model.launchpad.stop()
        XCTAssertTrue(lp.sentSysEx.contains { $0.0 == LaunchpadProtocol.programmerMode(false) })
        XCTAssertTrue(lp.sentSysEx.contains { $0.0 == LaunchpadProtocol.dawMode(false) })
        XCTAssertEqual(model.launchpad.ownership, .passive)
    }

    func testRenderLaunchpadHUDSnapshotsWhenRequested() throws {
        guard let dir = ProcessInfo.processInfo.environment["APC64_SNAPSHOT_DIR"], !dir.isEmpty else { return }
        _ = NSApplication.shared
        let outputURL = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
        let resources = AppResourceMonitor(autoStart: false)

        func render(_ model: OverlayModel, _ name: String) throws {
            let size = NSSize(width: 952, height: 506)
            let hosting = NSHostingView(rootView: FaceplateView(model: model, resources: resources))
            hosting.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: outputURL.appendingPathComponent(name))
        }

        // Observing Note layout with a guided step on the Sequencer button.
        let (note, _, _) = connectedModel()
        midi(note, [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x00, 0x20, 0x29, 0x13, 0x01, 0x00, 0x00, 0x00, 0x04, 0x05, 0x08, 0xF7])
        layout(note, .note)
        _ = note.handle("seq start \"First beat\"")
        _ = note.handle("seq add sequencer --text \"Press SEQUENCER\"")
        _ = note.handle("seq add pad:-1,1 --hold shift --color red --text \"Hold SHIFT and tap the bottom-left pad\"")
        try render(note, "11-launchpad-note.png")

        // Programmer mode with app-lit LEDs, a held pad and a combo step.
        let (programmer, _, _) = connectedModel()
        _ = programmer.handle("mode programmer")
        for (i, color) in ["red", "orange", "yellow", "green", "cyan", "blue", "purple", "magenta"].enumerated() {
            _ = programmer.handle("led pad:-1,\(i + 1) \(color)")
        }
        _ = programmer.handle("led scene:1 green pulse")
        _ = programmer.handle("rgb record #FF2020")
        midi(programmer, [0x90, 44, 100])
        _ = programmer.handle("show pad:5,4 --hold shift --text \"Hold SHIFT and press the lit pad\"")
        try render(programmer, "12-launchpad-programmer.png")
    }

    func testSavedManualPageIsPerDeviceWithLegacyFallback() {
        let store = UIStateStore.memory()
        store.update { $0.manualPage = 30 } // written before per-device pages existed
        let model = OverlayModel(startServices: false, autoClaimDAW: false, uiState: store, launchpad: LaunchpadDriver(startServices: false))
        XCTAssertEqual(model.savedManualPage, 30, "an old single page belongs to the APC64")
        model.switchDevice(to: .launchpad, byUser: true)
        XCTAssertNil(model.savedManualPage, "the Launchpad guide has no saved page yet")
        store.update { $0.manualPages = ["launchpad": 5, "apc64": 12] }
        XCTAssertEqual(model.savedManualPage, 5)
        model.switchDevice(to: .apc64, byUser: true)
        XCTAssertEqual(model.savedManualPage, 12, "a per-device page wins over the old single page")
    }

    func testControllerKindNamesAndAliases() {
        XCTAssertEqual(ControllerKind.parse("APC"), .apc64)
        XCTAssertEqual(ControllerKind.parse("lp"), .launchpad)
        XCTAssertEqual(ControllerKind.parse("LPProMK3"), .launchpad)
        XCTAssertNil(ControllerKind.parse("push"))
        XCTAssertEqual(ControllerKind.apc64.displayName, "Akai APC64")
        XCTAssertEqual(ControllerKind.launchpad.displayName, "Novation Launchpad Pro MK3")
        XCTAssertEqual(ControllerKind.apc64.shortName, "APC64")
        XCTAssertEqual(ControllerKind.launchpad.shortName, "Launchpad Pro")
    }

    func testHooksStayQuietWhileTheAPC64IsActive() {
        let model = OverlayModel(startServices: false, autoClaimDAW: false, launchpad: LaunchpadDriver(startServices: false))
        XCTAssertEqual(model.activeDevice, .apc64)
        let before = model.events.count
        model.recordEvent(source: "MIDI", kind: "press", controlId: "play", channel: nil, note: nil, controller: nil, value: 1, mode: nil, message: "x")
        XCTAssertEqual(model.events.count, before)
        XCTAssertNil(model.musicalNoteOn(60))
        XCTAssertNil(model.musicalNoteOff(60))
        model.observe(control: "play", modeControl: nil)
        model.recordEvent(source: "Proxy", kind: "ownership", controlId: nil, channel: nil, note: nil, controller: nil, value: nil, mode: nil, message: "ok")
        XCTAssertEqual(model.events.count, before + 1, "ownership changes are always logged")
        XCTAssertFalse(model.launchpad.claim(), "no Launchpad connected")
        XCTAssertTrue(model.launchpad.handle(.identity).text().contains("no Launchpad"))
        XCTAssertTrue(model.launchpad.handle(.mode(.programmer)).text().contains("no Launchpad"))
        XCTAssertTrue(model.launchpad.handle(.rawSysEx(LaunchpadProtocol.identityRequest)).text().contains("no Launchpad"))
        XCTAssertTrue(model.launchpad.handle(.ledClear).text().contains("no Launchpad"))
        XCTAssertTrue(model.launchpad.handle(.rawMIDI([0x90, 1, 1], portHint: nil)).text().contains("no Launchpad"))
    }
}

private extension Result {
    var value: Success? { try? get() }
}
