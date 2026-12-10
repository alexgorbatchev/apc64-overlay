import AppKit
import SwiftUI
import XCTest
@testable import APC64Kit
@testable import APC64Overlay
@testable import LaunchpadKit
@testable import OverlayCore

/// Renders the README screenshots (`just readme-images`): one tutoring scene per controller.
@MainActor
final class ReadmeImageTests: XCTestCase {
    private let apcPorts = ["APC64 DAW", "APC64 Notes", "APC64 MIDI", "APC64 Custom"]
    private let lpPorts = ["LPProMK3 MIDI", "LPProMK3 DAW", "LPProMK3 DIN"]

    func testRenderReadmeImagesWhenRequested() throws {
        guard let dir = ProcessInfo.processInfo.environment["APC64_README_IMAGE_DIR"], !dir.isEmpty else { return }
        _ = NSApplication.shared
        let outputURL = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
        let resources = AppResourceMonitor(autoStart: false)

        func render(_ model: OverlayModel, width: CGFloat, _ name: String) throws {
            let size = NSSize(width: width, height: 506)
            let hosting = NSHostingView(rootView: FaceplateView(model: model, resources: resources))
            hosting.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: outputURL.appendingPathComponent(name))
        }

        // APC64: Step Sequencer drill on a combo step, with touch-strip and Session lights.
        let apc = OverlayModel(startServices: false, autoClaimDAW: true, uiState: .memory(), launchpad: LaunchpadDriver(startServices: false))
        apc.transport = MockAPC64Transport()
        apc.updatePorts(sources: apcPorts, destinations: apcPorts)
        apc.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .identityReply(APC64Identity(firmware: "1.2.1.6", serial: "SN001"))))
        apc.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .padModeReport(.session)))
        apc.ingest(MIDIIncoming(source: "APC64 DAW", isDAWPort: true, message: .stripValue(stripIndex: 1, controlID: "strip:left:1", value14Bit: 11800)))
        _ = apc.handle("strip-led 1 1 cyan 11800")
        for (i, color) in ["red", "orange", "yellow", "green", "cyan", "blue", "purple", "magenta"].enumerated() {
            _ = apc.handle("led pad:-1,\(i + 1) \(color)")
        }
        _ = apc.handle(#"seq start "Step Seq Beat""#)
        _ = apc.handle(#"seq add step-seq --text "Press Step Seq" --oled "STEP SEQ""#)
        _ = apc.handle(#"seq add quantize --hold shift --text "Hold Shift and press Quantize" --oled "RECORD QUANT" --expect "Quantize menu opens on display""#)
        _ = apc.handle(#"seq add play --text "Press Play to audition the loop""#)
        _ = apc.handle("step 2")
        try render(apc, width: 952, "apc64-hud.png")

        // Launchpad Pro MK3: Programmer mode with lit pads and a combo step.
        let driver = LaunchpadDriver(startServices: false)
        driver.transport = MockAPC64Transport()
        let lp = OverlayModel(startServices: false, autoClaimDAW: false, uiState: .memory(), launchpad: driver)
        driver.updatePorts(sources: lpPorts, destinations: lpPorts)
        driver.ingest(source: "LPProMK3 MIDI", isDAWPort: false, message: .identity(firmware: "0458", bootloader: false))
        _ = lp.handle("mode programmer")
        for (i, color) in ["red", "orange", "yellow", "green", "cyan", "blue", "purple", "magenta"].enumerated() {
            _ = lp.handle("led pad:-1,\(i + 1) \(color)")
            _ = lp.handle("led pad:-2,\(i + 1) \(color) pulse")
        }
        _ = lp.handle("led scene:8 green")
        _ = lp.handle(#"seq start "Programmer drill""#)
        _ = lp.handle(#"seq add pad:-3,1 --text "Tap the pad above the red row""#)
        _ = lp.handle(#"seq add pad:-3,8 --hold shift --text "Hold SHIFT and tap the far-right pad""#)
        _ = lp.handle("step 2")
        try render(lp, width: 808, "launchpad-hud.png")
    }
}
