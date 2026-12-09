import AppKit
import SwiftUI
import XCTest
@testable import APC64Overlay
@testable import APC64Kit
@testable import OverlayCore

@MainActor
final class DeviceMirrorTests: XCTestCase {
    private let ports = ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]

    /// A connected model in DAW host mode with a recording transport.
    private func hostModel() -> (OverlayModel, MockAPC64Transport) {
        let model = OverlayModel(startServices: false, autoClaimDAW: true, uiState: .memory())
        let mock = MockAPC64Transport()
        model.transport = mock
        model.sysexTimeoutSeconds = 0.2
        model.updatePorts(sources: ports, destinations: ports)
        XCTAssertEqual(model.ownership, .activeDAW)
        return (model, mock)
    }

    private func report(_ mode: APC64PadMode, to model: OverlayModel) {
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .padModeReport(mode)))
    }

    /// Slot 0 with pad 0 (bottom-left) sending C1 on channel 1 in red/white, pad 1 sending D1 on
    /// channel 2 in blue/yellow, pads 2 and 3 both sending E1 on channel 1, the rest unlit.
    private func project() -> APC64Project {
        var project = APC64Project(slot: 0, rawBytes: [UInt8](repeating: 0, count: 880))
        project.patchPad(hardwareIndex: 0, patch: ProjectPadPatch(midiNote: 24, channel: 1, restRGB: [255, 0, 0], pressedRGB: [255, 255, 255]))
        project.patchPad(hardwareIndex: 1, patch: ProjectPadPatch(midiNote: 26, channel: 2, restRGB: [0, 0, 255], pressedRGB: [255, 255, 0]))
        project.patchPad(hardwareIndex: 2, patch: ProjectPadPatch(midiNote: 28, channel: 1, restRGB: [0, 255, 0]))
        project.patchPad(hardwareIndex: 3, patch: ProjectPadPatch(midiNote: 28, channel: 1, restRGB: [0, 255, 0]))
        return project
    }

    func testSessionViewMirrorsTheLEDsTheAppLitAndRepaintsOnReturn() {
        let (model, mock) = hostModel()
        XCTAssertEqual(model.handle("led pad:-1,1 red 6").text(), "ok")
        XCTAssertEqual(model.handle("led play green 9").text(), "ok")
        XCTAssertEqual(model.handle("led track:2 cyan 13").text(), "ok")
        XCTAssertTrue(model.deviceLights.isEmpty, "unknown view: nothing is certain")

        report(.session, to: model)
        let lights = model.deviceLights
        XCTAssertEqual(Set(lights.keys), ["pad:8,1", "play", "track:2"])
        XCTAssertEqual(lights["pad:8,1"]?.hex, "#FF0000")
        XCTAssertEqual(lights["pad:8,1"]?.animation, .steady)
        XCTAssertEqual(lights["play"]?.rgb, DeviceLight.singleLEDColor, "single-colour buttons have no RGB")
        XCTAssertEqual(lights["play"]?.animation, .pulse(0.5))
        XCTAssertEqual(lights["track:2"]?.animation, .blink(0.25))
        let deviceLightsJSON = model.stateJSON()["deviceLights"] as? [String: [String: Any]]
        XCTAssertEqual(deviceLightsJSON?["pad:8,1"]?["rgb"] as? String, "#FF0000")
        XCTAssertEqual(deviceLightsJSON?["pad:8,1"]?["source"] as? String, "host")

        // The device wipes host lights on every view change, so returning to Session repaints them.
        report(.note, to: model)
        XCTAssertTrue(model.deviceLights.isEmpty, "Note view draws its own pads")
        mock.sentChannel.removeAll()
        report(.session, to: model)
        XCTAssertEqual(Set(mock.sentChannel.map(\.0)), [[0x96, 0x00, 5], [0x99, 91, 1], [0x9D, 101, 37]])
        XCTAssertTrue(mock.sentChannel.allSatisfy { $0.1 == "DAW" })

        // Turning a light off or clearing everything stops mirroring it.
        _ = model.handle("led play off")
        XCTAssertNil(model.deviceLights["play"])
        _ = model.handle("led-clear")
        XCTAssertTrue(model.deviceLights.isEmpty)
    }

    func testHostRequestedSessionViewRepaintsImmediatelyAndAgainLater() async throws {
        let (model, mock) = hostModel()
        _ = model.handle("led pad:1,1 blue")
        report(.custom, to: model)
        mock.sentChannel.removeAll()
        XCTAssertEqual(model.handle("mode session").text(), "ok")
        XCTAssertEqual(mock.sentChannel.filter { $0.0 == [0x96, 56, 45] }.count, 1, "repainted at once")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(mock.sentChannel.filter { $0.0 == [0x96, 56, 45] }.count, 2, "and again after the switch settles")
    }

    func testNoMirrorWithoutOwningTheDAWPort() {
        let (model, _) = hostModel()
        _ = model.handle("led pad:1,1 red")
        report(.session, to: model)
        XCTAssertFalse(model.deviceLights.isEmpty)

        XCTAssertEqual(model.handle("release").text(), "ok")
        XCTAssertTrue(model.appLEDs.isEmpty, "leaving DAW mode drops host-drawn lights")
        XCTAssertTrue(model.deviceLights.isEmpty)

        _ = model.handle("claim")
        _ = model.handle("led pad:1,1 red")
        model.updatePorts(sources: [], destinations: [])
        XCTAssertTrue(model.appLEDs.isEmpty, "unplugging drops them too")
    }

    func testCustomViewMirrorsLoadedProjectColoursAndExactPresses() async throws {
        let (model, mock) = hostModel()
        report(.custom, to: model)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(mock.sentSysEx.contains { $0.0 == APC64Protocol.projectReadRequest(slot: 0) }, "entering Custom reads the live edit buffer")
        XCTAssertTrue(model.deviceLights.isEmpty, "nothing until slot 0 arrives")

        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .projectReply(project())))
        var lights = model.deviceLights
        XCTAssertEqual(lights.count, 4, "unlit (black) pads are skipped")
        XCTAssertEqual(lights["pad:8,1"]?.hex, "#FF0000")
        XCTAssertEqual(lights["pad:8,2"]?.hex, "#0000FF")
        XCTAssertEqual(lights["pad:8,1"]?.source, .project)

        // A Custom-port note maps to its pad by note and 1-based channel; held pads show their pressed colour.
        model.ingest(MIDIIncoming(source: "APC64 Custom", isDAWPort: false, message: .noteOn(channel: 1, note: 24, velocity: 90)))
        XCTAssertEqual(model.customHeldPads, ["pad:8,1"])
        XCTAssertTrue(model.allHeldControlsForHUD.contains("pad:8,1"))
        XCTAssertEqual(model.events.first?.controlId, "pad:8,1")
        lights = model.deviceLights
        XCTAssertEqual(lights["pad:8,1"]?.hex, "#FFFFFF")
        model.ingest(MIDIIncoming(source: "APC64 Custom", isDAWPort: false, message: .noteOff(channel: 1, note: 24, velocity: 0)))
        XCTAssertTrue(model.customHeldPads.isEmpty)
        XCTAssertEqual(model.events.first?.controlId, "pad:8,1")

        // Wrong channel, a note shared by two pads, or another port: no pad is claimed.
        model.ingest(MIDIIncoming(source: "APC64 Custom", isDAWPort: false, message: .noteOn(channel: 1, note: 26, velocity: 90)))
        model.ingest(MIDIIncoming(source: "APC64 Custom", isDAWPort: false, message: .noteOn(channel: 1, note: 28, velocity: 90)))
        model.ingest(MIDIIncoming(source: "APC64 Notes", isDAWPort: false, message: .noteOn(channel: 2, note: 26, velocity: 90)))
        XCTAssertTrue(model.customHeldPads.isEmpty)
        model.ingest(MIDIIncoming(source: "APC64 Custom", isDAWPort: false, message: .noteOn(channel: 2, note: 26, velocity: 90)))
        XCTAssertEqual(model.customHeldPads, ["pad:8,2"])

        // Leaving Custom forgets presses; coming back rereads slot 0 before showing colours.
        report(.session, to: model)
        XCTAssertTrue(model.customHeldPads.isEmpty)
        report(.custom, to: model)
        XCTAssertNil(model.customProject)
        XCTAssertTrue(model.deviceLights.isEmpty)

        // Slot 0 replies outside Custom view (e.g. an agent's `project 0`) are not mirrored.
        report(.note, to: model)
        model.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .projectReply(project())))
        XCTAssertNil(model.customProject)
    }

    func testLightLevelsAndAnimations() {
        let levels = (0...6).map { DeviceLight(rgb: [1, 2, 3], behavior: UInt8($0), source: .host).level }
        XCTAssertEqual(levels, [0.10, 0.25, 0.50, 0.60, 0.75, 0.90, 1.0])
        XCTAssertEqual(DeviceLight(rgb: [0, 0, 0], behavior: 7, source: .host).animation, .pulse(0.125))
        XCTAssertEqual(DeviceLight(rgb: [0, 0, 0], behavior: 10, source: .host).animation, .pulse(1.0))
        XCTAssertEqual(DeviceLight(rgb: [0, 0, 0], behavior: 11, source: .host).animation, .blink(1.0 / 12))
        XCTAssertEqual(DeviceLight(rgb: [0, 0, 0], behavior: 15, source: .host).animation, .blink(1.0))
        XCTAssertEqual(DeviceLight(rgb: [0, 0, 0], behavior: 9, source: .host).level, 1.0)
        XCTAssertEqual(DeviceLight(rgb: [1, 171, 255], behavior: 6, source: .project).hex, "#01ABFF")

        let steady = DeviceLight(rgb: [0, 0, 0], behavior: 2, source: .host)
        XCTAssertEqual(DeviceLightsLayer.intensity(steady, at: 12.3), 0.5)
        let pulse = DeviceLight(rgb: [0, 0, 0], behavior: 10, source: .host)
        XCTAssertEqual(DeviceLightsLayer.intensity(pulse, at: 0), 0.15, accuracy: 0.001)
        XCTAssertEqual(DeviceLightsLayer.intensity(pulse, at: 0.5), 1.0, accuracy: 0.001)
        let blink = DeviceLight(rgb: [0, 0, 0], behavior: 15, source: .host)
        XCTAssertEqual(DeviceLightsLayer.intensity(blink, at: 0.2), 1)
        XCTAssertEqual(DeviceLightsLayer.intensity(blink, at: 0.7), 0)
    }

    func testRenderDeviceMirrorSnapshotsWhenRequested() throws {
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

        let (session, _) = hostModel()
        for (i, color) in ["red", "orange", "yellow", "green", "cyan", "blue", "purple", "magenta"].enumerated() {
            _ = session.handle("led pad:-1,\(i + 1) \(color)")
            _ = session.handle("led pad:-2,\(i + 1) \(color) \(i % 7)")
        }
        _ = session.handle("led play green 9")
        _ = session.handle("led track:1 cyan")
        report(.session, to: session)
        try render(session, "09-mirror-session.png")

        let (custom, _) = hostModel()
        report(.custom, to: custom)
        var colourful = APC64Project(slot: 0, rawBytes: [UInt8](repeating: 0, count: 880))
        for i in 0..<64 {
            let hue = Double(i) / 64
            let color = NSColor(hue: hue, saturation: 0.85, brightness: 1, alpha: 1)
            let rgb = [color.redComponent, color.greenComponent, color.blueComponent].map { UInt8($0 * 255) }
            colourful.patchPad(hardwareIndex: i, patch: ProjectPadPatch(midiNote: UInt8(36 + i), channel: 1, restRGB: rgb, pressedRGB: [255, 255, 255]))
        }
        custom.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .projectReply(colourful)))
        custom.ingest(MIDIIncoming(source: "APC64 Custom", isDAWPort: false, message: .noteOn(channel: 1, note: 36 + 27, velocity: 100)))
        try render(custom, "10-mirror-custom.png")
    }
}
