import AppKit
import SwiftUI
import XCTest
@testable import APC64Overlay

final class APC64OverlayTests: XCTestCase {
    func testNeutralDefaultAndAllVisibleControlIDsValidate() {
        XCTAssertEqual(Target().id, "none")
        XCTAssertTrue(ControlID.valid("step-seq"))
        XCTAssertTrue(ControlID.valid("play"))
        XCTAssertTrue(ControlID.valid("track:8"))
        XCTAssertTrue(ControlID.valid("pad:8,8"))
        XCTAssertFalse(ControlID.valid("pad:9,1"))
        XCTAssertTrue(ControlID.valid("scene:8"))
        XCTAssertFalse(ControlID.valid("scene:9"))
        XCTAssertTrue(ControlID.valid("strip:left:4"))
        XCTAssertTrue(ControlID.valid("strip:right:4"))
        XCTAssertFalse(ControlID.valid("strip:left:5"))
        XCTAssertFalse(ControlID.valid("strip:right:0"))
        XCTAssertTrue(ControlID.valid("track-control:8"))
        XCTAssertFalse(ControlID.valid("track-control:9"))
    }

    func testFaceplateAssetAndCompleteHardwareGeometry() {
        XCTAssertNotNil(FaceplateAssets.faceplateImage, "Bundled APC64 faceplate background image must load")
        XCTAssertEqual(FaceplateLayout.controls.count, 128)
        XCTAssertEqual(FaceplateLayout.controlsByID.count, 128, "Every control ID must be unique")

        let canvas = CGRect(origin: .zero, size: FaceplateLayout.canvasSize)
        for control in FaceplateLayout.controls {
            XCTAssertTrue(ControlID.valid(control.id), "Layout control \(control.id) must be a valid ControlID")
            XCTAssertTrue(canvas.contains(control.rect), "Control \(control.id) rect \(control.rect) must stay within canvas \(canvas)")
            XCTAssertFalse(control.displayName.isEmpty)
            XCTAssertLessThanOrEqual(control.displayName.count, 10, "Badge name \(control.displayName) should stay compact")
        }

        // Verify all 64 pads align uniformly and center 4 pads use chamfered shapes
        let firstPad = FaceplateLayout.pad(0, 0)
        let lastPad = FaceplateLayout.pad(7, 7)
        XCTAssertEqual(firstPad.x, 138.557, accuracy: 0.05)
        XCTAssertEqual(firstPad.y, 58.913, accuracy: 0.05)
        XCTAssertEqual(lastPad.x, 366.316, accuracy: 0.05)
        XCTAssertEqual(lastPad.y, 286.672, accuracy: 0.05)
        XCTAssertEqual(FaceplateLayout.control(for: "pad:4,4")?.shape, .chamferedPad(.bottomRight))
        XCTAssertEqual(FaceplateLayout.control(for: "pad:4,5")?.shape, .chamferedPad(.bottomLeft))
        XCTAssertEqual(FaceplateLayout.control(for: "pad:5,4")?.shape, .chamferedPad(.topRight))
        XCTAssertEqual(FaceplateLayout.control(for: "pad:5,5")?.shape, .chamferedPad(.topLeft))

        // Verify special hardware shapes
        XCTAssertEqual(FaceplateLayout.control(for: "encoder")?.shape, .circle)
        XCTAssertEqual(FaceplateLayout.control(for: "left")?.shape, .cursor(.left))
        XCTAssertEqual(FaceplateLayout.control(for: "right")?.shape, .cursor(.right))
        XCTAssertEqual(FaceplateLayout.control(for: "up")?.shape, .cursor(.up))
        XCTAssertEqual(FaceplateLayout.control(for: "down")?.shape, .cursor(.down))
    }

    @MainActor
    func testHighlightResetsFeedbackAndStatusExposesIt() {
        let model = OverlayModel(startServices: false)
        XCTAssertEqual(model.handle("feedback done").text(), "ok")
        XCTAssertEqual(model.handle("highlight play Start playback").text(), "ok")
        XCTAssertTrue(model.handle("status").text().contains("Start playback"))
        XCTAssertTrue(model.handle("status").text().contains("Waiting for your response"))
        XCTAssertEqual(model.handle("target").text().contains("\"play\""), true)
        XCTAssertEqual(model.handle("clear").text(), "ok")
        XCTAssertEqual(model.target.id, "none")
        XCTAssertTrue(model.handle("highlight invalid-id").text().hasPrefix("error:"))
        XCTAssertTrue(model.handle("feedback invalid").text().hasPrefix("error:"))
        XCTAssertTrue(model.handle("bogus").text().hasPrefix("error:"))
        model.updateSourceCount(4)
        model.record(MIDIEvent(source: "APC64 Notes", message: "Note On ch 1 note 60 vel 100"))
        XCTAssertTrue(model.handle("activity").text().contains("Note On ch 1 note 60 vel 100"))
    }

    @MainActor
    func testResourceMonitorReadsLocalProcessStats() {
        let monitor = AppResourceMonitor(autoStart: false)
        monitor.sample()
        XCTAssertGreaterThan(monitor.memoryMB, 0)
        XCTAssertTrue(monitor.formattedReadout.hasPrefix("App CPU "))
        XCTAssertTrue(monitor.formattedReadout.contains("RAM "))
    }

    @MainActor
    func testRenderVisualSnapshotsWhenRequested() throws {
        guard let dir = ProcessInfo.processInfo.environment["APC64_SNAPSHOT_DIR"], !dir.isEmpty else {
            return
        }
        let outputURL = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)

        _ = NSApplication.shared
        let model = OverlayModel(startServices: false)
        let resources = AppResourceMonitor(autoStart: false)

        func render(_ name: String, size: NSSize = NSSize(width: 926, height: 544), alignment: Bool = false) throws {
            let view = FaceplateView(model: model, resources: resources, showAlignmentOverlay: alignment)
            let hosting = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = hosting
            hosting.frame = NSRect(origin: .zero, size: size)
            hosting.layoutSubtreeIfNeeded()

            let scale: CGFloat = 2.0
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(size.width * scale),
                pixelsHigh: Int(size.height * scale),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else {
                XCTFail("Failed to allocate bitmap rep")
                return
            }
            rep.size = size
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try data.write(to: outputURL.appendingPathComponent(name))
        }

        try render("01-neutral.png")
        try render("02-alignment-all-128.png", alignment: true)

        _ = model.handle("highlight pad:3,6 Add the snare on beat 2")
        try render("03-highlight-pad.png")

        _ = model.handle("highlight step-seq Switch to Step Sequencer")
        try render("04-highlight-mode.png")

        _ = model.handle("highlight scene:2 Trigger Probability launch row")
        try render("05-highlight-scene.png")

        _ = model.handle("highlight track:4 Select Track 4 (1 BAR)")
        try render("06-highlight-track.png")

        _ = model.handle("highlight encoder Turn to browse presets")
        try render("07-highlight-encoder.png")

        // Live connected MIDI + Done state + compact narrow width check
        model.updateSourceCount(4)
        model.record(MIDIEvent(source: "APC64 Notes", message: "Note On ch 1 note 60 vel 112"))
        model.record(MIDIEvent(source: "APC64 DAW", message: "CC ch 1 48=96"))
        _ = model.handle("highlight pad:4,4 Center chamfered pad")
        _ = model.handle("feedback done")
        try render("08-connected-activity.png")
        try render("09-compact-width.png", size: NSSize(width: 786, height: 452))
    }
}
